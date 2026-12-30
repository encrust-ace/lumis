#include "audio_capture.h"

#include <gst/app/gstappsink.h>
#include <gst/gst.h>

#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <memory>
#include <mutex>
#include <string>
#include <vector>

namespace {

constexpr char kMethodChannelName[] = "uk.encrustace.lumis/audio";
constexpr char kEventChannelName[] = "uk.encrustace.lumis/audio_stream";
constexpr int kSampleRate = 16000;
constexpr int kFftSize = 256;
constexpr int kBandCount = 16;
constexpr double kPi = 3.14159265358979323846;

struct AudioPacket {
  double payload[kBandCount + 2];
};

struct AudioState {
  FlMethodChannel* method_channel = nullptr;
  FlEventChannel* event_channel = nullptr;
  std::mutex channel_mutex;
  std::atomic<bool> running{false};
  std::atomic<bool> listening{false};
  std::atomic<bool> frame_pending{false};
  GThread* worker = nullptr;
};

AudioState* g_audio = nullptr;

// Compact in-place radix-2 Cooley-Tukey FFT.
void fft_inplace(double* re, double* im, int n) {
  int j = 0;
  for (int i = 1; i < n; ++i) {
    int bit = n >> 1;
    while ((j & bit) != 0) {
      j ^= bit;
      bit >>= 1;
    }
    j ^= bit;
    if (i < j) {
      std::swap(re[i], re[j]);
      std::swap(im[i], im[j]);
    }
  }
  for (int len = 2; len <= n; len <<= 1) {
    double ang = -2.0 * kPi / len;
    double wlen_re = std::cos(ang);
    double wlen_im = std::sin(ang);
    for (int i = 0; i < n; i += len) {
      double w_re = 1.0;
      double w_im = 0.0;
      for (int k = 0; k < len / 2; ++k) {
        double u_re = re[i + k];
        double u_im = im[i + k];
        double v_re =
            re[i + k + len / 2] * w_re - im[i + k + len / 2] * w_im;
        double v_im =
            re[i + k + len / 2] * w_im + im[i + k + len / 2] * w_re;
        re[i + k] = u_re + v_re;
        im[i + k] = u_im + v_im;
        re[i + k + len / 2] = u_re - v_re;
        im[i + k + len / 2] = u_im - v_im;
        double next_re = w_re * wlen_re - w_im * wlen_im;
        w_im = w_re * wlen_im + w_im * wlen_re;
        w_re = next_re;
      }
    }
  }
}

bool has_real_mic_device() {
  gst_init(nullptr, nullptr);
  GstDeviceMonitor* monitor = gst_device_monitor_new();
  if (monitor == nullptr) return false;
  gst_device_monitor_add_filter(monitor, "Audio/Source", nullptr);
  bool found = false;
  if (gst_device_monitor_start(monitor)) {
    GList* devices = gst_device_monitor_get_devices(monitor);
    for (GList* l = devices; l != nullptr; l = l->next) {
      GstDevice* dev = GST_DEVICE(l->data);
      g_autofree gchar* name = gst_device_get_display_name(dev);
      GstStructure* props = gst_device_get_properties(dev);
      const gchar* node_name =
          props != nullptr ? gst_structure_get_string(props, "node.name")
                           : nullptr;
      bool is_monitor = false;
      if (name != nullptr && g_str_has_prefix(name, "Monitor of")) {
        is_monitor = true;
      }
      if (node_name != nullptr && g_str_has_suffix(node_name, ".monitor")) {
        is_monitor = true;
      }
      if (props != nullptr) gst_structure_free(props);
      if (!is_monitor) {
        found = true;
        break;
      }
    }
    g_list_free_full(devices, g_object_unref);
    gst_device_monitor_stop(monitor);
  }
  gst_object_unref(monitor);
  return found;
}

gboolean emit_audio_on_main(gpointer user_data) {
  std::unique_ptr<AudioPacket> pkt(static_cast<AudioPacket*>(user_data));
  if (g_audio == nullptr) return G_SOURCE_REMOVE;
  if (!g_audio->listening.load()) {
    g_audio->frame_pending.store(false);
    return G_SOURCE_REMOVE;
  }
  std::lock_guard<std::mutex> lock(g_audio->channel_mutex);
  if (g_audio->event_channel == nullptr || !g_audio->listening.load()) {
    g_audio->frame_pending.store(false);
    return G_SOURCE_REMOVE;
  }
  g_autoptr(FlValue) list = fl_value_new_list();
  for (int i = 0; i < kBandCount + 2; ++i) {
    fl_value_append_take(list, fl_value_new_float(pkt->payload[i]));
  }
  fl_event_channel_send(g_audio->event_channel, list, nullptr, nullptr);
  g_audio->frame_pending.store(false);
  return G_SOURCE_REMOVE;
}

gpointer audio_worker(gpointer data) {
  auto* state = static_cast<AudioState*>(data);
  gst_init(nullptr, nullptr);

  std::string pipeline_str =
      "autoaudiosrc ! audioconvert ! audioresample ! "
      "audio/x-raw,format=S16LE,rate=" +
      std::to_string(kSampleRate) +
      ",channels=1 ! appsink name=sink emit-signals=false max-buffers=2 "
      "drop=true sync=false";

  GError* err = nullptr;
  GstElement* pipeline = gst_parse_launch(pipeline_str.c_str(), &err);
  if (pipeline == nullptr) {
    if (err != nullptr) g_error_free(err);
    state->running.store(false);
    return nullptr;
  }

  GstElement* sink = gst_bin_get_by_name(GST_BIN(pipeline), "sink");
  GstBus* bus = gst_element_get_bus(pipeline);
  gst_element_set_state(pipeline, GST_STATE_PLAYING);

  std::vector<int16_t> accum;
  accum.reserve(kFftSize * 2);
  double re[kFftSize];
  double im[kFftSize];
  double hann[kFftSize];
  for (int i = 0; i < kFftSize; ++i) {
    hann[i] = 0.5 * (1.0 - std::cos(2.0 * kPi * i / (kFftSize - 1)));
  }

  double peak_bands[kBandCount] = {0.0};
  double peak_energy = 0.0;
  double peak_onset = 0.0;
  double prev_energy = 0.0;
  gint64 last_emit_us = g_get_monotonic_time();

  while (state->running.load()) {
    GstMessage* msg = gst_bus_pop_filtered(
        bus, static_cast<GstMessageType>(GST_MESSAGE_ERROR | GST_MESSAGE_EOS));
    if (msg != nullptr) {
      gst_message_unref(msg);
      break;
    }

    GstSample* sample =
        gst_app_sink_try_pull_sample(GST_APP_SINK(sink), 100 * GST_MSECOND);
    if (sample == nullptr) continue;

    GstBuffer* buffer = gst_sample_get_buffer(sample);
    GstMapInfo map;
    if (buffer != nullptr && gst_buffer_map(buffer, &map, GST_MAP_READ)) {
      const size_t n_samples = map.size / sizeof(int16_t);
      const auto* pcm = reinterpret_cast<const int16_t*>(map.data);
      accum.insert(accum.end(), pcm, pcm + n_samples);
      gst_buffer_unmap(buffer, &map);
    }
    gst_sample_unref(sample);

    while (accum.size() >= kFftSize) {
      double sum_sq = 0.0;
      for (int i = 0; i < kFftSize; ++i) {
        double s = accum[i] / 32768.0;
        sum_sq += s * s;
        re[i] = s * hann[i];
        im[i] = 0.0;
      }
      accum.erase(accum.begin(), accum.begin() + kFftSize);

      double rms = std::sqrt(sum_sq / kFftSize);
      double energy = std::clamp(rms * 4.5, 0.0, 1.0);

      fft_inplace(re, im, kFftSize);

      const int half = kFftSize / 2;
      double bass_sum = 0.0;
      for (int b = 0; b < kBandCount; ++b) {
        int start_bin = (b * b * half) / (kBandCount * kBandCount) + 1;
        int end_bin = std::min(
            half,
            std::max(start_bin + 1,
                     ((b + 1) * (b + 1) * half) / (kBandCount * kBandCount) +
                         1));
        double mag_sum = 0.0;
        int count = 0;
        for (int k = start_bin; k < end_bin; ++k) {
          mag_sum += std::sqrt(re[k] * re[k] + im[k] * im[k]);
          ++count;
        }
        double avg = count > 0 ? mag_sum / count : 0.0;
        double v = std::clamp(avg * 0.22, 0.0, 1.0);
        if (b < 4) bass_sum += v;
        if (v > peak_bands[b]) peak_bands[b] = v;
      }
      // Bass-band spectral flux detects kick drums cleanly even during loud
      // choruses with vocals/pads.
      double bass_energy = bass_sum / 4.0;
      double onset = std::clamp((bass_energy - prev_energy) * 4.5, 0.0, 1.0);
      prev_energy = prev_energy * 0.62 + bass_energy * 0.38;
      if (energy > peak_energy) peak_energy = energy;
      if (onset > peak_onset) peak_onset = onset;

      gint64 now_us = g_get_monotonic_time();
      if (now_us - last_emit_us >= 30000) {
        bool expected = false;
        if (state->frame_pending.compare_exchange_strong(expected, true)) {
          auto* pkt = new AudioPacket();
          for (int b = 0; b < kBandCount; ++b) {
            pkt->payload[b] = peak_bands[b];
            peak_bands[b] = 0.0;
          }
          pkt->payload[kBandCount] = peak_energy;
          pkt->payload[kBandCount + 1] = peak_onset;
          peak_energy = 0.0;
          peak_onset = 0.0;
          last_emit_us = now_us;
          g_idle_add(emit_audio_on_main, pkt);
        }
      }
    }
  }

  gst_element_set_state(pipeline, GST_STATE_NULL);
  gst_object_unref(bus);
  gst_object_unref(sink);
  gst_object_unref(pipeline);
  state->running.store(false);
  state->frame_pending.store(false);
  return nullptr;
}

void stop_audio_internal() {
  if (g_audio == nullptr) return;
  g_audio->running.store(false);
  if (g_audio->worker != nullptr) {
    g_thread_join(g_audio->worker);
    g_audio->worker = nullptr;
  }
  g_audio->frame_pending.store(false);
}

void on_method_call(FlMethodChannel* /*channel*/,
                    FlMethodCall* method_call,
                    gpointer /*user_data*/) {
  const gchar* method = fl_method_call_get_name(method_call);
  g_autoptr(FlMethodResponse) response = nullptr;

  if (std::strcmp(method, "hasMicDevice") == 0) {
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(
        fl_value_new_bool(has_real_mic_device() ? TRUE : FALSE)));
  } else if (std::strcmp(method, "hasMicPermission") == 0 ||
             std::strcmp(method, "requestMicPermission") == 0) {
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(
        fl_value_new_bool(has_real_mic_device() ? TRUE : FALSE)));
  } else if (std::strcmp(method, "startMicCapture") == 0) {
    stop_audio_internal();
    if (has_real_mic_device()) {
      g_audio->running.store(true);
      g_audio->worker = g_thread_new("lumis-audio-fft", audio_worker, g_audio);
      response = FL_METHOD_RESPONSE(
          fl_method_success_response_new(fl_value_new_bool(TRUE)));
    } else {
      response = FL_METHOD_RESPONSE(
          fl_method_success_response_new(fl_value_new_bool(FALSE)));
    }
  } else if (std::strcmp(method, "stopMicCapture") == 0) {
    stop_audio_internal();
    response = FL_METHOD_RESPONSE(
        fl_method_success_response_new(fl_value_new_bool(TRUE)));
  } else if (std::strcmp(method, "startStreamService") == 0 ||
             std::strcmp(method, "stopStreamService") == 0) {
    response = FL_METHOD_RESPONSE(
        fl_method_success_response_new(fl_value_new_bool(TRUE)));
  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }

  fl_method_call_respond(method_call, response, nullptr);
}

FlMethodErrorResponse* on_event_listen(FlEventChannel* /*channel*/,
                                       FlValue* /*args*/,
                                       gpointer /*user_data*/) {
  if (g_audio != nullptr) g_audio->listening.store(true);
  return nullptr;
}

FlMethodErrorResponse* on_event_cancel(FlEventChannel* /*channel*/,
                                       FlValue* /*args*/,
                                       gpointer /*user_data*/) {
  if (g_audio != nullptr) {
    g_audio->listening.store(false);
    stop_audio_internal();
  }
  return nullptr;
}

}  // namespace

void audio_capture_register(FlView* view) {
  if (g_audio != nullptr) return;
  g_audio = new AudioState();

  FlEngine* engine = fl_view_get_engine(view);
  FlBinaryMessenger* messenger = fl_engine_get_binary_messenger(engine);

  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  g_audio->method_channel =
      fl_method_channel_new(messenger, kMethodChannelName, FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(
      g_audio->method_channel, on_method_call, nullptr, nullptr);

  g_audio->event_channel =
      fl_event_channel_new(messenger, kEventChannelName, FL_METHOD_CODEC(codec));
  fl_event_channel_set_stream_handlers(
      g_audio->event_channel, on_event_listen, on_event_cancel, nullptr, nullptr);
}

void audio_capture_shutdown() {
  if (g_audio == nullptr) return;
  g_audio->listening.store(false);
  stop_audio_internal();
  {
    std::lock_guard<std::mutex> lock(g_audio->channel_mutex);
    if (g_audio->method_channel != nullptr) {
      g_object_unref(g_audio->method_channel);
      g_audio->method_channel = nullptr;
    }
    if (g_audio->event_channel != nullptr) {
      g_object_unref(g_audio->event_channel);
      g_audio->event_channel = nullptr;
    }
  }
  delete g_audio;
  g_audio = nullptr;
}
