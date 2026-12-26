#include "screen_capture.h"

#include <gio/gio.h>
#include <gio/gunixfdlist.h>
#include <gst/app/gstappsink.h>
#include <gst/gst.h>
#include <unistd.h>

#include <atomic>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <memory>
#include <mutex>
#include <string>
#include <vector>

namespace {

constexpr char kMethodChannelName[] = "uk.encrustace.lumis/screen_sync";
constexpr char kEventChannelName[] = "uk.encrustace.lumis/screen_sync_frames";
constexpr char kPortalBus[] = "org.freedesktop.portal.Desktop";
constexpr char kPortalPath[] = "/org/freedesktop/portal/desktop";
constexpr char kRequestIface[] = "org.freedesktop.portal.Request";
constexpr char kCastIface[] = "org.freedesktop.portal.ScreenCast";
constexpr char kSessionIface[] = "org.freedesktop.portal.Session";

std::string restore_token_path() {
  const char* xdg = std::getenv("XDG_DATA_HOME");
  std::string base;
  if (xdg != nullptr && xdg[0] != '\0') {
    base = std::string(xdg) + "/lumis";
  } else {
    const char* home = std::getenv("HOME");
    if (home == nullptr || home[0] == '\0') return "";
    base = std::string(home) + "/.local/share/lumis";
  }
  g_mkdir_with_parents(base.c_str(), 0700);
  return base + "/screencast_token";
}

std::string load_restore_token() {
  std::string path = restore_token_path();
  if (path.empty()) return "";
  std::ifstream in(path);
  std::string token;
  if (in.is_open()) {
    std::getline(in, token);
  }
  return token;
}

void save_restore_token(const std::string& token) {
  if (token.empty()) return;
  std::string path = restore_token_path();
  if (path.empty()) return;
  std::ofstream out(path, std::ios::trunc);
  if (out.is_open()) {
    out << token;
  }
}

struct FramePacket {
  std::vector<uint8_t> rgb;
  int width;
  int height;
};

struct CaptureState {
  FlMethodChannel* method_channel = nullptr;
  FlEventChannel* event_channel = nullptr;
  std::mutex channel_mutex;
  std::atomic<bool> running{false};
  std::atomic<bool> listening{false};
  std::atomic<bool> frame_pending{false};
  GThread* worker = nullptr;
  int width = 64;
  int height = 36;
  int fps = 25;
};

CaptureState* g_state = nullptr;

gboolean emit_frame_on_main(gpointer user_data) {
  std::unique_ptr<FramePacket> pkt(static_cast<FramePacket*>(user_data));
  if (g_state == nullptr) {
    return G_SOURCE_REMOVE;
  }
  if (!g_state->listening.load()) {
    g_state->frame_pending.store(false);
    return G_SOURCE_REMOVE;
  }
  std::lock_guard<std::mutex> lock(g_state->channel_mutex);
  if (g_state->event_channel == nullptr || !g_state->listening.load()) {
    g_state->frame_pending.store(false);
    return G_SOURCE_REMOVE;
  }
  g_autoptr(FlValue) bytes =
      fl_value_new_uint8_list(pkt->rgb.data(), pkt->rgb.size());
  fl_event_channel_send(g_state->event_channel, bytes, nullptr, nullptr);
  g_state->frame_pending.store(false);
  return G_SOURCE_REMOVE;
}

gboolean emit_error_on_main(gpointer user_data) {
  std::unique_ptr<std::string> msg(static_cast<std::string*>(user_data));
  if (g_state == nullptr || !g_state->listening.load()) {
    return G_SOURCE_REMOVE;
  }
  std::lock_guard<std::mutex> lock(g_state->channel_mutex);
  if (g_state->event_channel == nullptr || !g_state->listening.load()) {
    return G_SOURCE_REMOVE;
  }
  fl_event_channel_send_error(g_state->event_channel, "CAPTURE_ERROR",
                              msg->c_str(), nullptr, nullptr, nullptr);
  return G_SOURCE_REMOVE;
}

void post_error(const std::string& msg) {
  g_idle_add(emit_error_on_main, new std::string(msg));
}

struct PortalWaitCtx {
  GMainLoop* loop = nullptr;
  std::string expected_path;
  guint response = 1;
  GVariant* results = nullptr;
};

void on_portal_response(GDBusConnection* /*conn*/,
                        const gchar* /*sender*/,
                        const gchar* object_path,
                        const gchar* /*iface*/,
                        const gchar* /*signal*/,
                        GVariant* parameters,
                        gpointer user_data) {
  auto* ctx = static_cast<PortalWaitCtx*>(user_data);
  if (!ctx->expected_path.empty() && object_path != ctx->expected_path) {
    return;
  }
  guint response = 1;
  GVariant* results = nullptr;
  g_variant_get(parameters, "(u@a{sv})", &response, &results);
  ctx->response = response;
  if (ctx->results != nullptr) g_variant_unref(ctx->results);
  ctx->results = results;
  if (ctx->loop != nullptr && g_main_loop_is_running(ctx->loop)) {
    g_main_loop_quit(ctx->loop);
  }
}

gboolean on_portal_timeout(gpointer user_data) {
  auto* ctx = static_cast<PortalWaitCtx*>(user_data);
  ctx->response = 2;
  if (ctx->loop != nullptr && g_main_loop_is_running(ctx->loop)) {
    g_main_loop_quit(ctx->loop);
  }
  return G_SOURCE_REMOVE;
}

GVariant* portal_call_wait(GDBusConnection* bus,
                           GMainContext* main_ctx,
                           const char* method,
                           GVariant* params,
                           std::string* err_out) {
  PortalWaitCtx ctx;
  ctx.loop = g_main_loop_new(main_ctx, FALSE);

  guint sub_id = g_dbus_connection_signal_subscribe(
      bus, kPortalBus, kRequestIface, "Response", nullptr, nullptr,
      G_DBUS_SIGNAL_FLAGS_NONE, on_portal_response, &ctx, nullptr);

  GSource* timeout_src = g_timeout_source_new_seconds(60);
  g_source_set_callback(timeout_src, on_portal_timeout, &ctx, nullptr);
  g_source_attach(timeout_src, main_ctx);

  GError* error = nullptr;
  GVariant* call_ret = g_dbus_connection_call_sync(
      bus, kPortalBus, kPortalPath, kCastIface, method, params,
      G_VARIANT_TYPE("(o)"), G_DBUS_CALL_FLAGS_NONE, -1, nullptr, &error);

  if (call_ret == nullptr) {
    if (err_out != nullptr) {
      *err_out = error != nullptr ? error->message : "Portal call failed";
    }
    if (error != nullptr) g_error_free(error);
    g_source_destroy(timeout_src);
    g_source_unref(timeout_src);
    g_dbus_connection_signal_unsubscribe(bus, sub_id);
    g_main_loop_unref(ctx.loop);
    return nullptr;
  }

  const gchar* req_path = nullptr;
  g_variant_get(call_ret, "(&o)", &req_path);
  ctx.expected_path = req_path != nullptr ? req_path : "";
  g_variant_unref(call_ret);

  if (ctx.results == nullptr && ctx.response == 1) {
    g_main_loop_run(ctx.loop);
  }

  g_source_destroy(timeout_src);
  g_source_unref(timeout_src);
  g_dbus_connection_signal_unsubscribe(bus, sub_id);
  g_main_loop_unref(ctx.loop);

  if (ctx.response != 0 || ctx.results == nullptr) {
    if (err_out != nullptr) {
      *err_out = std::string("Portal ") + method + " cancelled or denied (code " +
                 std::to_string(ctx.response) + ")";
    }
    if (ctx.results != nullptr) g_variant_unref(ctx.results);
    return nullptr;
  }
  return ctx.results;
}

bool acquire_screencast(GDBusConnection** out_bus,
                        GUnixFDList** out_fd_list,
                        int* out_fd,
                        uint32_t* out_node_id,
                        std::string* out_session_handle,
                        std::string* err_out) {
  GMainContext* main_ctx = g_main_context_new();
  g_main_context_push_thread_default(main_ctx);

  GError* error = nullptr;
  GDBusConnection* bus = g_bus_get_sync(G_BUS_TYPE_SESSION, nullptr, &error);
  if (bus == nullptr) {
    *err_out = error != nullptr ? error->message : "Failed to connect to D-Bus";
    if (error != nullptr) g_error_free(error);
    g_main_context_pop_thread_default(main_ctx);
    g_main_context_unref(main_ctx);
    return false;
  }

  std::string ts = std::to_string(g_get_monotonic_time() / 1000);

  // 1. CreateSession
  GVariantBuilder create_opts;
  g_variant_builder_init(&create_opts, G_VARIANT_TYPE_VARDICT);
  g_variant_builder_add(&create_opts, "{sv}", "handle_token",
                        g_variant_new_string(("lumis_h_" + ts).c_str()));
  g_variant_builder_add(&create_opts, "{sv}", "session_handle_token",
                        g_variant_new_string(("lumis_s_" + ts).c_str()));

  GVariant* create_res =
      portal_call_wait(bus, main_ctx, "CreateSession",
                       g_variant_new("(a{sv})", &create_opts), err_out);
  if (create_res == nullptr) {
    g_object_unref(bus);
    g_main_context_pop_thread_default(main_ctx);
    g_main_context_unref(main_ctx);
    return false;
  }

  gchar* session_handle = nullptr;
  g_variant_lookup(create_res, "session_handle", "s", &session_handle);
  g_variant_unref(create_res);
  if (session_handle == nullptr) {
    *err_out = "Portal CreateSession returned no session_handle";
    g_object_unref(bus);
    g_main_context_pop_thread_default(main_ctx);
    g_main_context_unref(main_ctx);
    return false;
  }

  // 2. SelectSources (monitor, single source, embedded cursor hidden, persist)
  GVariantBuilder select_opts;
  g_variant_builder_init(&select_opts, G_VARIANT_TYPE_VARDICT);
  g_variant_builder_add(&select_opts, "{sv}", "handle_token",
                        g_variant_new_string(("lumis_sel_" + ts).c_str()));
  g_variant_builder_add(&select_opts, "{sv}", "types",
                        g_variant_new_uint32(1));
  g_variant_builder_add(&select_opts, "{sv}", "multiple",
                        g_variant_new_boolean(FALSE));
  g_variant_builder_add(&select_opts, "{sv}", "cursor_mode",
                        g_variant_new_uint32(2));
  // persist_mode = 2: remember selection permanently until revoked.
  g_variant_builder_add(&select_opts, "{sv}", "persist_mode",
                        g_variant_new_uint32(2));
  std::string saved_token = load_restore_token();
  if (!saved_token.empty()) {
    g_variant_builder_add(&select_opts, "{sv}", "restore_token",
                          g_variant_new_string(saved_token.c_str()));
  }

  GVariant* select_res = portal_call_wait(
      bus, main_ctx, "SelectSources",
      g_variant_new("(oa{sv})", session_handle, &select_opts), err_out);
  if (select_res == nullptr) {
    g_free(session_handle);
    g_object_unref(bus);
    g_main_context_pop_thread_default(main_ctx);
    g_main_context_unref(main_ctx);
    return false;
  }
  g_variant_unref(select_res);

  // 3. Start
  GVariantBuilder start_opts;
  g_variant_builder_init(&start_opts, G_VARIANT_TYPE_VARDICT);
  g_variant_builder_add(&start_opts, "{sv}", "handle_token",
                        g_variant_new_string(("lumis_start_" + ts).c_str()));

  GVariant* start_res = portal_call_wait(
      bus, main_ctx, "Start",
      g_variant_new("(osa{sv})", session_handle, "", &start_opts), err_out);
  if (start_res == nullptr) {
    g_free(session_handle);
    g_object_unref(bus);
    g_main_context_pop_thread_default(main_ctx);
    g_main_context_unref(main_ctx);
    return false;
  }

  GVariant* streams_var =
      g_variant_lookup_value(start_res, "streams", G_VARIANT_TYPE("a(ua{sv})"));
  gchar* new_token = nullptr;
  if (g_variant_lookup(start_res, "restore_token", "s", &new_token) &&
      new_token != nullptr) {
    save_restore_token(new_token);
    g_free(new_token);
  }
  g_variant_unref(start_res);
  if (streams_var == nullptr || g_variant_n_children(streams_var) == 0) {
    if (streams_var != nullptr) g_variant_unref(streams_var);
    *err_out = "Portal returned no PipeWire streams";
    g_free(session_handle);
    g_object_unref(bus);
    g_main_context_pop_thread_default(main_ctx);
    g_main_context_unref(main_ctx);
    return false;
  }

  uint32_t node_id = 0;
  GVariant* first_props = nullptr;
  g_variant_get_child(streams_var, 0, "(u@a{sv})", &node_id, &first_props);
  if (first_props != nullptr) g_variant_unref(first_props);
  g_variant_unref(streams_var);

  // 4. OpenPipeWireRemote
  GVariantBuilder empty_opts;
  g_variant_builder_init(&empty_opts, G_VARIANT_TYPE_VARDICT);
  GUnixFDList* fd_list = nullptr;
  GVariant* fd_ret = g_dbus_connection_call_with_unix_fd_list_sync(
      bus, kPortalBus, kPortalPath, kCastIface, "OpenPipeWireRemote",
      g_variant_new("(oa{sv})", session_handle, &empty_opts),
      G_VARIANT_TYPE("(h)"), G_DBUS_CALL_FLAGS_NONE, -1, nullptr, &fd_list,
      nullptr, &error);
  std::string session_handle_str = session_handle;
  g_free(session_handle);

  if (fd_ret == nullptr || fd_list == nullptr) {
    *err_out =
        error != nullptr ? error->message : "OpenPipeWireRemote failed";
    if (error != nullptr) g_error_free(error);
    if (fd_ret != nullptr) g_variant_unref(fd_ret);
    if (fd_list != nullptr) g_object_unref(fd_list);
    g_object_unref(bus);
    g_main_context_pop_thread_default(main_ctx);
    g_main_context_unref(main_ctx);
    return false;
  }

  gint32 fd_idx = 0;
  g_variant_get(fd_ret, "(h)", &fd_idx);
  g_variant_unref(fd_ret);

  int pw_fd = g_unix_fd_list_get(fd_list, fd_idx, &error);
  if (pw_fd < 0) {
    *err_out = error != nullptr ? error->message : "Failed to extract PipeWire fd";
    if (error != nullptr) g_error_free(error);
    g_object_unref(fd_list);
    g_object_unref(bus);
    g_main_context_pop_thread_default(main_ctx);
    g_main_context_unref(main_ctx);
    return false;
  }

  g_main_context_pop_thread_default(main_ctx);
  g_main_context_unref(main_ctx);

  *out_bus = bus;
  *out_fd_list = fd_list;
  *out_fd = pw_fd;
  *out_node_id = node_id;
  if (out_session_handle != nullptr) *out_session_handle = session_handle_str;
  return true;
}

void close_portal_session(GDBusConnection* bus,
                          const std::string& session_handle) {
  if (bus == nullptr || session_handle.empty()) return;
  GError* error = nullptr;
  GVariant* ret = g_dbus_connection_call_sync(
      bus, kPortalBus, session_handle.c_str(), kSessionIface, "Close", nullptr,
      nullptr, G_DBUS_CALL_FLAGS_NONE, 2000, nullptr, &error);
  if (ret != nullptr) g_variant_unref(ret);
  if (error != nullptr) g_error_free(error);
}

gpointer capture_worker(gpointer data) {
  auto* state = static_cast<CaptureState*>(data);
  const int w = state->width;
  const int h = state->height;
  const int fps = state->fps;

  gst_init(nullptr, nullptr);

  GDBusConnection* bus = nullptr;
  GUnixFDList* fd_list = nullptr;
  int pw_fd = -1;
  uint32_t node_id = 0;
  std::string session_handle;
  std::string err;

  if (!acquire_screencast(&bus, &fd_list, &pw_fd, &node_id, &session_handle,
                          &err)) {
    state->running.store(false);
    post_error(err);
    return nullptr;
  }

  if (!state->running.load()) {
    close(pw_fd);
    close_portal_session(bus, session_handle);
    g_object_unref(fd_list);
    g_object_unref(bus);
    return nullptr;
  }

  // Rate-limit BEFORE scaling/converting so full-res Wayland frames (60-144Hz)
  // are dropped cheaply, and use a leaky queue so the compositor is never
  // backpressured during video playback.
  std::string pipeline_str =
      "pipewiresrc do-timestamp=true keepalive-time=1000 fd=" +
      std::to_string(pw_fd) + " path=" + std::to_string(node_id) +
      " ! queue max-size-buffers=1 leaky=downstream"
      " ! videorate drop-only=true"
      " ! video/x-raw,framerate=" + std::to_string(fps) + "/1"
      " ! videoscale add-borders=false method=0"
      " ! video/x-raw,width=" + std::to_string(w) + ",height=" + std::to_string(h) +
      " ! videoconvert"
      " ! video/x-raw,format=RGB,width=" + std::to_string(w) + ",height=" + std::to_string(h) +
      " ! appsink name=sink emit-signals=false max-buffers=1 drop=true sync=false";

  GError* gst_err = nullptr;
  GstElement* pipeline = gst_parse_launch(pipeline_str.c_str(), &gst_err);
  if (pipeline == nullptr) {
    state->running.store(false);
    post_error(gst_err != nullptr ? gst_err->message : "gst_parse_launch failed");
    if (gst_err != nullptr) g_error_free(gst_err);
    close(pw_fd);
    g_object_unref(fd_list);
    g_object_unref(bus);
    return nullptr;
  }

  GstElement* sink = gst_bin_get_by_name(GST_BIN(pipeline), "sink");
  GstBus* gst_bus = gst_element_get_bus(pipeline);
  gst_element_set_state(pipeline, GST_STATE_PLAYING);

  const size_t expected_bytes = static_cast<size_t>(w) * static_cast<size_t>(h) * 3;

  while (state->running.load()) {
    GstMessage* msg = gst_bus_pop_filtered(
        gst_bus, static_cast<GstMessageType>(GST_MESSAGE_ERROR | GST_MESSAGE_EOS));
    if (msg != nullptr) {
      if (GST_MESSAGE_TYPE(msg) == GST_MESSAGE_ERROR) {
        GError* e = nullptr;
        gchar* dbg = nullptr;
        gst_message_parse_error(msg, &e, &dbg);
        post_error(e != nullptr ? e->message : "GStreamer error");
        if (e != nullptr) g_error_free(e);
        if (dbg != nullptr) g_free(dbg);
      }
      gst_message_unref(msg);
      break;
    }

    GstSample* sample = gst_app_sink_try_pull_sample(
        GST_APP_SINK(sink), 200 * GST_MSECOND);
    if (sample != nullptr) {
      // Never queue more than one frame onto the GTK/Flutter main loop.
      bool expected_pending = false;
      if (state->frame_pending.compare_exchange_strong(expected_pending, true)) {
        GstBuffer* buffer = gst_sample_get_buffer(sample);
        GstMapInfo map;
        bool queued = false;
        if (buffer != nullptr && gst_buffer_map(buffer, &map, GST_MAP_READ)) {
          if (map.size >= expected_bytes) {
            auto* pkt = new FramePacket();
            pkt->width = w;
            pkt->height = h;
            pkt->rgb.assign(map.data, map.data + expected_bytes);
            g_idle_add(emit_frame_on_main, pkt);
            queued = true;
          }
          gst_buffer_unmap(buffer, &map);
        }
        if (!queued) {
          state->frame_pending.store(false);
        }
      }
      gst_sample_unref(sample);
    }
  }

  gst_element_set_state(pipeline, GST_STATE_NULL);
  gst_object_unref(gst_bus);
  gst_object_unref(sink);
  gst_object_unref(pipeline);
  close(pw_fd);
  close_portal_session(bus, session_handle);
  g_object_unref(fd_list);
  g_object_unref(bus);
  state->running.store(false);
  return nullptr;
}

void stop_capture_internal() {
  if (g_state == nullptr) return;
  g_state->running.store(false);
  if (g_state->worker != nullptr) {
    g_thread_join(g_state->worker);
    g_state->worker = nullptr;
  }
  g_state->frame_pending.store(false);
}

void on_method_call(FlMethodChannel* /*channel*/,
                    FlMethodCall* method_call,
                    gpointer /*user_data*/) {
  const gchar* method = fl_method_call_get_name(method_call);
  g_autoptr(FlMethodResponse) response = nullptr;

  if (std::strcmp(method, "startCapture") == 0) {
    stop_capture_internal();
    FlValue* args = fl_method_call_get_args(method_call);
    if (args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_MAP) {
      FlValue* w = fl_value_lookup_string(args, "width");
      FlValue* h = fl_value_lookup_string(args, "height");
      FlValue* f = fl_value_lookup_string(args, "fps");
      if (w != nullptr && fl_value_get_type(w) == FL_VALUE_TYPE_INT) {
        g_state->width = static_cast<int>(fl_value_get_int(w));
      }
      if (h != nullptr && fl_value_get_type(h) == FL_VALUE_TYPE_INT) {
        g_state->height = static_cast<int>(fl_value_get_int(h));
      }
      if (f != nullptr && fl_value_get_type(f) == FL_VALUE_TYPE_INT) {
        g_state->fps = static_cast<int>(fl_value_get_int(f));
      }
    }
    g_state->running.store(true);
    g_state->worker = g_thread_new("lumis-screen-sync", capture_worker, g_state);
    response = FL_METHOD_RESPONSE(
        fl_method_success_response_new(fl_value_new_bool(TRUE)));
  } else if (std::strcmp(method, "stopCapture") == 0) {
    stop_capture_internal();
    response = FL_METHOD_RESPONSE(
        fl_method_success_response_new(fl_value_new_bool(TRUE)));
  } else if (std::strcmp(method, "isSupported") == 0) {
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
  if (g_state != nullptr) g_state->listening.store(true);
  return nullptr;
}

FlMethodErrorResponse* on_event_cancel(FlEventChannel* /*channel*/,
                                       FlValue* /*args*/,
                                       gpointer /*user_data*/) {
  if (g_state != nullptr) {
    g_state->listening.store(false);
    stop_capture_internal();
  }
  return nullptr;
}

}  // namespace

void screen_capture_register(FlView* view) {
  if (g_state != nullptr) return;
  g_state = new CaptureState();

  FlEngine* engine = fl_view_get_engine(view);
  FlBinaryMessenger* messenger = fl_engine_get_binary_messenger(engine);

  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  g_state->method_channel =
      fl_method_channel_new(messenger, kMethodChannelName, FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(
      g_state->method_channel, on_method_call, nullptr, nullptr);

  g_state->event_channel =
      fl_event_channel_new(messenger, kEventChannelName, FL_METHOD_CODEC(codec));
  fl_event_channel_set_stream_handlers(
      g_state->event_channel, on_event_listen, on_event_cancel, nullptr, nullptr);
}

void screen_capture_shutdown() {
  if (g_state == nullptr) return;
  g_state->listening.store(false);
  stop_capture_internal();
  {
    std::lock_guard<std::mutex> lock(g_state->channel_mutex);
    if (g_state->method_channel != nullptr) {
      g_object_unref(g_state->method_channel);
      g_state->method_channel = nullptr;
    }
    if (g_state->event_channel != nullptr) {
      g_object_unref(g_state->event_channel);
      g_state->event_channel = nullptr;
    }
  }
  delete g_state;
  g_state = nullptr;
}
