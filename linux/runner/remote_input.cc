#include "remote_input.h"

#include <gio/gio.h>

#include <atomic>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <mutex>
#include <string>

namespace {

constexpr char kChannelName[] = "uk.encrustace.lumis/remote_input";
constexpr char kPortalBus[] = "org.freedesktop.portal.Desktop";
constexpr char kPortalPath[] = "/org/freedesktop/portal/desktop";
constexpr char kRequestIface[] = "org.freedesktop.portal.Request";
constexpr char kRemoteIface[] = "org.freedesktop.portal.RemoteDesktop";
constexpr char kSessionIface[] = "org.freedesktop.portal.Session";

// Standard Linux evdev mouse button codes.
constexpr int32_t kBtnLeft = 272;
constexpr int32_t kBtnRight = 273;
constexpr int32_t kBtnMiddle = 274;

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
  return base + "/remote_input_token";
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
                           GVariant* params) {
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
      bus, kPortalBus, kPortalPath, kRemoteIface, method, params,
      G_VARIANT_TYPE("(o)"), G_DBUS_CALL_FLAGS_NONE, -1, nullptr, &error);

  if (call_ret == nullptr) {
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
    if (ctx.results != nullptr) g_variant_unref(ctx.results);
    return nullptr;
  }
  return ctx.results;
}

struct RemoteInputState {
  FlMethodChannel* channel = nullptr;
  std::mutex mutex;
  GDBusConnection* bus = nullptr;
  std::string session_handle;
  guint closed_sub = 0;
  GDBusConnection* mpris_bus = nullptr;
  guint mpris_sub = 0;
  guint mpris_debounce_id = 0;
  std::atomic<bool> session_ready{false};
  std::atomic<bool> session_starting{false};
};

RemoteInputState* g_input = nullptr;

void ensure_session_async();

void on_session_closed(GDBusConnection* /*conn*/,
                       const gchar* /*sender*/,
                       const gchar* object_path,
                       const gchar* /*iface*/,
                       const gchar* /*signal*/,
                       GVariant* /*parameters*/,
                       gpointer user_data) {
  auto* state = static_cast<RemoteInputState*>(user_data);
  if (state == nullptr) return;
  std::lock_guard<std::mutex> lock(state->mutex);
  if (object_path != nullptr && !state->session_handle.empty() &&
      state->session_handle != object_path) {
    return;
  }
  if (state->bus != nullptr && state->closed_sub != 0) {
    g_dbus_connection_signal_unsubscribe(state->bus, state->closed_sub);
    state->closed_sub = 0;
  }
  state->session_handle.clear();
  state->session_ready.store(false);
}

void on_portal_call_done(GObject* source, GAsyncResult* res, gpointer user_data) {
  auto* state = static_cast<RemoteInputState*>(user_data);
  GError* err = nullptr;
  GVariant* ret =
      g_dbus_connection_call_finish(G_DBUS_CONNECTION(source), res, &err);
  if (ret != nullptr) {
    g_variant_unref(ret);
  }
  if (err != nullptr) {
    g_error_free(err);
    if (state != nullptr) {
      {
        std::lock_guard<std::mutex> lock(state->mutex);
        if (state->bus != nullptr && state->closed_sub != 0) {
          g_dbus_connection_signal_unsubscribe(state->bus, state->closed_sub);
          state->closed_sub = 0;
        }
        state->session_handle.clear();
        state->session_ready.store(false);
      }
      ensure_session_async();
    }
  }
}

void close_session_locked(RemoteInputState* state) {
  if (state->bus != nullptr && state->closed_sub != 0) {
    g_dbus_connection_signal_unsubscribe(state->bus, state->closed_sub);
    state->closed_sub = 0;
  }
  if (state->bus != nullptr && !state->session_handle.empty()) {
    GError* err = nullptr;
    GVariant* ret = g_dbus_connection_call_sync(
        state->bus, kPortalBus, state->session_handle.c_str(), kSessionIface,
        "Close", nullptr, nullptr, G_DBUS_CALL_FLAGS_NONE, 1500, nullptr, &err);
    if (ret != nullptr) g_variant_unref(ret);
    if (err != nullptr) g_error_free(err);
  }
  state->session_handle.clear();
  state->session_ready.store(false);
}

gpointer start_session_worker(gpointer data) {
  auto* state = static_cast<RemoteInputState*>(data);

  GMainContext* main_ctx = g_main_context_new();
  g_main_context_push_thread_default(main_ctx);

  GError* error = nullptr;
  GDBusConnection* bus = g_bus_get_sync(G_BUS_TYPE_SESSION, nullptr, &error);
  if (bus == nullptr) {
    if (error != nullptr) g_error_free(error);
    g_main_context_pop_thread_default(main_ctx);
    g_main_context_unref(main_ctx);
    state->session_starting.store(false);
    return nullptr;
  }

  std::string ts = std::to_string(g_get_monotonic_time() / 1000);

  // 1. CreateSession
  GVariantBuilder create_opts;
  g_variant_builder_init(&create_opts, G_VARIANT_TYPE_VARDICT);
  g_variant_builder_add(&create_opts, "{sv}", "handle_token",
                        g_variant_new_string(("lumis_ri_h_" + ts).c_str()));
  g_variant_builder_add(&create_opts, "{sv}", "session_handle_token",
                        g_variant_new_string(("lumis_ri_s_" + ts).c_str()));

  GVariant* create_res = portal_call_wait(
      bus, main_ctx, "CreateSession", g_variant_new("(a{sv})", &create_opts));
  if (create_res == nullptr) {
    g_object_unref(bus);
    g_main_context_pop_thread_default(main_ctx);
    g_main_context_unref(main_ctx);
    state->session_starting.store(false);
    return nullptr;
  }

  gchar* session_handle = nullptr;
  g_variant_lookup(create_res, "session_handle", "s", &session_handle);
  g_variant_unref(create_res);
  if (session_handle == nullptr) {
    g_object_unref(bus);
    g_main_context_pop_thread_default(main_ctx);
    g_main_context_unref(main_ctx);
    state->session_starting.store(false);
    return nullptr;
  }

  // 2. SelectDevices (KEYBOARD=1 | POINTER=2 -> 3, persist_mode=2)
  GVariantBuilder select_opts;
  g_variant_builder_init(&select_opts, G_VARIANT_TYPE_VARDICT);
  g_variant_builder_add(&select_opts, "{sv}", "handle_token",
                        g_variant_new_string(("lumis_ri_sel_" + ts).c_str()));
  g_variant_builder_add(&select_opts, "{sv}", "types",
                        g_variant_new_uint32(3));
  g_variant_builder_add(&select_opts, "{sv}", "persist_mode",
                        g_variant_new_uint32(2));
  std::string saved_token = load_restore_token();
  if (!saved_token.empty()) {
    g_variant_builder_add(&select_opts, "{sv}", "restore_token",
                          g_variant_new_string(saved_token.c_str()));
  }

  GVariant* select_res = portal_call_wait(
      bus, main_ctx, "SelectDevices",
      g_variant_new("(oa{sv})", session_handle, &select_opts));
  if (select_res == nullptr) {
    g_free(session_handle);
    g_object_unref(bus);
    g_main_context_pop_thread_default(main_ctx);
    g_main_context_unref(main_ctx);
    state->session_starting.store(false);
    return nullptr;
  }
  g_variant_unref(select_res);

  // 3. Start
  GVariantBuilder start_opts;
  g_variant_builder_init(&start_opts, G_VARIANT_TYPE_VARDICT);
  g_variant_builder_add(&start_opts, "{sv}", "handle_token",
                        g_variant_new_string(("lumis_ri_st_" + ts).c_str()));

  GVariant* start_res = portal_call_wait(
      bus, main_ctx, "Start",
      g_variant_new("(osa{sv})", session_handle, "", &start_opts));
  if (start_res == nullptr) {
    g_free(session_handle);
    g_object_unref(bus);
    g_main_context_pop_thread_default(main_ctx);
    g_main_context_unref(main_ctx);
    state->session_starting.store(false);
    return nullptr;
  }

  gchar* new_token = nullptr;
  g_variant_lookup(start_res, "restore_token", "s", &new_token);
  if (new_token != nullptr) {
    save_restore_token(new_token);
    g_free(new_token);
  }
  g_variant_unref(start_res);

  {
    std::lock_guard<std::mutex> lock(state->mutex);
    if (state->bus != nullptr) {
      if (state->closed_sub != 0) {
        g_dbus_connection_signal_unsubscribe(state->bus, state->closed_sub);
        state->closed_sub = 0;
      }
      g_object_unref(state->bus);
    }
    state->bus = bus;
    state->session_handle = session_handle;
    state->closed_sub = g_dbus_connection_signal_subscribe(
        state->bus, kPortalBus, kSessionIface, "Closed",
        state->session_handle.c_str(), nullptr, G_DBUS_SIGNAL_FLAGS_NONE,
        on_session_closed, state, nullptr);
    state->session_ready.store(true);
  }
  g_free(session_handle);

  g_main_context_pop_thread_default(main_ctx);
  g_main_context_unref(main_ctx);
  state->session_starting.store(false);
  return nullptr;
}

void ensure_session_async() {
  if (g_input == nullptr || g_input->session_ready.load()) return;
  bool expected = false;
  if (g_input->session_starting.compare_exchange_strong(expected, true)) {
    GThread* t = g_thread_new("lumis-remote-input", start_session_worker, g_input);
    g_thread_unref(t);
  }
}

void send_pointer_move(double dx, double dy) {
  if (g_input == nullptr || !g_input->session_ready.load()) {
    ensure_session_async();
    return;
  }
  std::lock_guard<std::mutex> lock(g_input->mutex);
  if (g_input->bus == nullptr || g_input->session_handle.empty()) return;
  GVariantBuilder opts;
  g_variant_builder_init(&opts, G_VARIANT_TYPE_VARDICT);
  g_dbus_connection_call(
      g_input->bus, kPortalBus, kPortalPath, kRemoteIface,
      "NotifyPointerMotion",
      g_variant_new("(oa{sv}dd)", g_input->session_handle.c_str(), &opts, dx, dy),
      nullptr, G_DBUS_CALL_FLAGS_NONE, 1000, nullptr, on_portal_call_done,
      g_input);
}

void send_pointer_scroll(double dx, double dy) {
  if (g_input == nullptr || !g_input->session_ready.load()) {
    ensure_session_async();
    return;
  }
  std::lock_guard<std::mutex> lock(g_input->mutex);
  if (g_input->bus == nullptr || g_input->session_handle.empty()) return;
  GVariantBuilder opts;
  g_variant_builder_init(&opts, G_VARIANT_TYPE_VARDICT);
  g_dbus_connection_call(
      g_input->bus, kPortalBus, kPortalPath, kRemoteIface, "NotifyPointerAxis",
      g_variant_new("(oa{sv}dd)", g_input->session_handle.c_str(), &opts, dx, dy),
      nullptr, G_DBUS_CALL_FLAGS_NONE, 1000, nullptr, on_portal_call_done,
      g_input);
}

void send_pointer_click(int32_t button) {
  if (g_input == nullptr || !g_input->session_ready.load()) {
    ensure_session_async();
    return;
  }
  std::lock_guard<std::mutex> lock(g_input->mutex);
  if (g_input->bus == nullptr || g_input->session_handle.empty()) return;
  GVariantBuilder press_opts;
  g_variant_builder_init(&press_opts, G_VARIANT_TYPE_VARDICT);
  g_dbus_connection_call(
      g_input->bus, kPortalBus, kPortalPath, kRemoteIface,
      "NotifyPointerButton",
      g_variant_new("(oa{sv}iu)", g_input->session_handle.c_str(), &press_opts,
                    button, static_cast<uint32_t>(1)),
      nullptr, G_DBUS_CALL_FLAGS_NONE, 1000, nullptr, on_portal_call_done,
      g_input);

  GVariantBuilder rel_opts;
  g_variant_builder_init(&rel_opts, G_VARIANT_TYPE_VARDICT);
  g_dbus_connection_call(
      g_input->bus, kPortalBus, kPortalPath, kRemoteIface,
      "NotifyPointerButton",
      g_variant_new("(oa{sv}iu)", g_input->session_handle.c_str(), &rel_opts,
                    button, static_cast<uint32_t>(0)),
      nullptr, G_DBUS_CALL_FLAGS_NONE, 1000, nullptr, on_portal_call_done,
      g_input);
}

void send_keysym_tap(int32_t keysym) {
  if (g_input == nullptr || !g_input->session_ready.load()) {
    ensure_session_async();
    return;
  }
  std::lock_guard<std::mutex> lock(g_input->mutex);
  if (g_input->bus == nullptr || g_input->session_handle.empty()) return;
  GVariantBuilder press_opts;
  g_variant_builder_init(&press_opts, G_VARIANT_TYPE_VARDICT);
  g_dbus_connection_call(
      g_input->bus, kPortalBus, kPortalPath, kRemoteIface,
      "NotifyKeyboardKeysym",
      g_variant_new("(oa{sv}iu)", g_input->session_handle.c_str(), &press_opts,
                    keysym, static_cast<uint32_t>(1)),
      nullptr, G_DBUS_CALL_FLAGS_NONE, 1000, nullptr, on_portal_call_done,
      g_input);

  GVariantBuilder rel_opts;
  g_variant_builder_init(&rel_opts, G_VARIANT_TYPE_VARDICT);
  g_dbus_connection_call(
      g_input->bus, kPortalBus, kPortalPath, kRemoteIface,
      "NotifyKeyboardKeysym",
      g_variant_new("(oa{sv}iu)", g_input->session_handle.c_str(), &rel_opts,
                    keysym, static_cast<uint32_t>(0)),
      nullptr, G_DBUS_CALL_FLAGS_NONE, 1000, nullptr, on_portal_call_done,
      g_input);
}

// Uses Linux evdev keycodes so GNOME/KDE global shortcut handlers (volume,
// mute, media keys) react even with no focused window or media session.
void send_keycode_tap(int32_t keycode) {
  if (g_input == nullptr || !g_input->session_ready.load()) {
    ensure_session_async();
    return;
  }
  std::lock_guard<std::mutex> lock(g_input->mutex);
  if (g_input->bus == nullptr || g_input->session_handle.empty()) return;
  GVariantBuilder press_opts;
  g_variant_builder_init(&press_opts, G_VARIANT_TYPE_VARDICT);
  g_dbus_connection_call(
      g_input->bus, kPortalBus, kPortalPath, kRemoteIface,
      "NotifyKeyboardKeycode",
      g_variant_new("(oa{sv}iu)", g_input->session_handle.c_str(), &press_opts,
                    keycode, static_cast<uint32_t>(1)),
      nullptr, G_DBUS_CALL_FLAGS_NONE, 1000, nullptr, on_portal_call_done,
      g_input);

  GVariantBuilder rel_opts;
  g_variant_builder_init(&rel_opts, G_VARIANT_TYPE_VARDICT);
  g_dbus_connection_call(
      g_input->bus, kPortalBus, kPortalPath, kRemoteIface,
      "NotifyKeyboardKeycode",
      g_variant_new("(oa{sv}iu)", g_input->session_handle.c_str(), &rel_opts,
                    keycode, static_cast<uint32_t>(0)),
      nullptr, G_DBUS_CALL_FLAGS_NONE, 1000, nullptr, on_portal_call_done,
      g_input);
}

bool try_wpctl(const char* const argv[]) {
  g_autofree gchar* found = g_find_program_in_path("wpctl");
  if (found == nullptr) return false;
  GError* err = nullptr;
  gboolean ok = g_spawn_async(
      nullptr, const_cast<gchar**>(argv), nullptr,
      static_cast<GSpawnFlags>(G_SPAWN_SEARCH_PATH |
                               G_SPAWN_STDOUT_TO_DEV_NULL |
                               G_SPAWN_STDERR_TO_DEV_NULL),
      nullptr, nullptr, nullptr, &err);
  if (err != nullptr) g_error_free(err);
  return ok == TRUE;
}

void send_utf8_text(const char* utf8) {
  if (utf8 == nullptr || utf8[0] == '\0') return;
  if (g_input == nullptr || !g_input->session_ready.load()) {
    ensure_session_async();
    return;
  }
  const gchar* p = utf8;
  while (*p != '\0') {
    gunichar ch = g_utf8_get_char(p);
    p = g_utf8_next_char(p);
    int32_t keysym = 0;
    if (ch == '\n' || ch == '\r') {
      keysym = 0xFF0D;
    } else if (ch == '\t') {
      keysym = 0xFF09;
    } else if (ch >= 0x20 && ch <= 0x7E) {
      keysym = static_cast<int32_t>(ch);
    } else if (ch >= 0x80) {
      keysym = static_cast<int32_t>(0x01000000 | ch);
    }
    if (keysym != 0) send_keysym_tap(keysym);
  }
}

struct MediaStatus {
  bool has_media = false;
  bool is_playing = false;
  std::string title;
  std::string artist;
  std::string art_url;
};

void read_mpris_metadata(GDBusConnection* bus,
                         const gchar* name,
                         MediaStatus* out) {
  GError* err = nullptr;
  GVariant* prop = g_dbus_connection_call_sync(
      bus, name, "/org/mpris/MediaPlayer2", "org.freedesktop.DBus.Properties",
      "Get", g_variant_new("(ss)", "org.mpris.MediaPlayer2.Player", "Metadata"),
      G_VARIANT_TYPE("(v)"), G_DBUS_CALL_FLAGS_NONE, 500, nullptr, &err);
  if (prop == nullptr) {
    if (err != nullptr) g_error_free(err);
    return;
  }
  GVariant* val = nullptr;
  g_variant_get(prop, "(v)", &val);
  if (val != nullptr) {
    if (g_variant_is_of_type(val, G_VARIANT_TYPE("a{sv}"))) {
      GVariant* title_v =
          g_variant_lookup_value(val, "xesam:title", G_VARIANT_TYPE_STRING);
      if (title_v != nullptr) {
        out->title = g_variant_get_string(title_v, nullptr);
        g_variant_unref(title_v);
      }
      GVariant* art_v =
          g_variant_lookup_value(val, "mpris:artUrl", G_VARIANT_TYPE_STRING);
      if (art_v != nullptr) {
        out->art_url = g_variant_get_string(art_v, nullptr);
        g_variant_unref(art_v);
      }
      GVariant* artist_v = g_variant_lookup_value(
          val, "xesam:artist", G_VARIANT_TYPE_STRING_ARRAY);
      if (artist_v != nullptr) {
        GVariantIter* aiter = nullptr;
        g_variant_get(artist_v, "as", &aiter);
        const gchar* first_artist = nullptr;
        if (g_variant_iter_next(aiter, "&s", &first_artist) &&
            first_artist != nullptr) {
          out->artist = first_artist;
        }
        g_variant_iter_free(aiter);
        g_variant_unref(artist_v);
      }
    }
    g_variant_unref(val);
  }
  g_variant_unref(prop);
}

MediaStatus query_media_status() {
  MediaStatus result;
  GError* err = nullptr;
  GDBusConnection* bus = g_bus_get_sync(G_BUS_TYPE_SESSION, nullptr, &err);
  if (bus == nullptr) {
    if (err != nullptr) g_error_free(err);
    return result;
  }
  GVariant* ret = g_dbus_connection_call_sync(
      bus, "org.freedesktop.DBus", "/org/freedesktop/DBus",
      "org.freedesktop.DBus", "ListNames", nullptr, G_VARIANT_TYPE("(as)"),
      G_DBUS_CALL_FLAGS_NONE, 800, nullptr, &err);
  if (ret != nullptr) {
    GVariantIter* iter = nullptr;
    g_variant_get(ret, "(as)", &iter);
    const gchar* name = nullptr;
    while (g_variant_iter_next(iter, "&s", &name)) {
      if (name != nullptr &&
          g_str_has_prefix(name, "org.mpris.MediaPlayer2.")) {
        GError* prop_err = nullptr;
        GVariant* prop = g_dbus_connection_call_sync(
            bus, name, "/org/mpris/MediaPlayer2",
            "org.freedesktop.DBus.Properties", "Get",
            g_variant_new("(ss)", "org.mpris.MediaPlayer2.Player",
                          "PlaybackStatus"),
            G_VARIANT_TYPE("(v)"), G_DBUS_CALL_FLAGS_NONE, 500, nullptr,
            &prop_err);
        if (prop != nullptr) {
          GVariant* val = nullptr;
          g_variant_get(prop, "(v)", &val);
          if (val != nullptr) {
            if (g_variant_is_of_type(val, G_VARIANT_TYPE_STRING)) {
              const gchar* status = g_variant_get_string(val, nullptr);
              if (status != nullptr) {
                if (std::strcmp(status, "Playing") == 0) {
                  result.has_media = true;
                  result.is_playing = true;
                  result.title.clear();
                  result.artist.clear();
                  result.art_url.clear();
                  read_mpris_metadata(bus, name, &result);
                } else if (std::strcmp(status, "Paused") == 0) {
                  if (!result.has_media) {
                    result.has_media = true;
                    read_mpris_metadata(bus, name, &result);
                  }
                }
              }
            }
            g_variant_unref(val);
          }
          g_variant_unref(prop);
        } else if (prop_err != nullptr) {
          g_error_free(prop_err);
        }
        if (result.is_playing) break;
      }
    }
    g_variant_iter_free(iter);
    g_variant_unref(ret);
  } else if (err != nullptr) {
    g_error_free(err);
  }
  g_object_unref(bus);
  return result;
}

void on_method_call(FlMethodChannel* /*channel*/,
                    FlMethodCall* method_call,
                    gpointer /*user_data*/) {
  const gchar* method = fl_method_call_get_name(method_call);
  FlValue* args = fl_method_call_get_args(method_call);
  g_autoptr(FlMethodResponse) response = nullptr;

  if (std::strcmp(method, "hasMedia") == 0) {
    const auto status = query_media_status();
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(
        fl_value_new_bool(status.has_media ? TRUE : FALSE)));
  } else if (std::strcmp(method, "getMediaStatus") == 0) {
    const auto status = query_media_status();
    g_autoptr(FlValue) map = fl_value_new_map();
    fl_value_set_string_take(map, "hasMedia",
                             fl_value_new_bool(status.has_media ? TRUE : FALSE));
    fl_value_set_string_take(
        map, "isPlaying", fl_value_new_bool(status.is_playing ? TRUE : FALSE));
    fl_value_set_string_take(map, "title",
                             fl_value_new_string(status.title.c_str()));
    fl_value_set_string_take(map, "artist",
                             fl_value_new_string(status.artist.c_str()));
    fl_value_set_string_take(map, "artUrl",
                             fl_value_new_string(status.art_url.c_str()));
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(map));
  } else if (std::strcmp(method, "hasInputAccess") == 0) {
    const bool granted =
        (g_input != nullptr && g_input->session_ready.load()) ||
        !load_restore_token().empty();
    response = FL_METHOD_RESPONSE(
        fl_method_success_response_new(fl_value_new_bool(granted ? TRUE : FALSE)));
  } else if (std::strcmp(method, "startSession") == 0) {
    ensure_session_async();
    response = FL_METHOD_RESPONSE(
        fl_method_success_response_new(fl_value_new_bool(TRUE)));
  } else if (std::strcmp(method, "stopSession") == 0) {
    if (g_input != nullptr) {
      std::lock_guard<std::mutex> lock(g_input->mutex);
      close_session_locked(g_input);
    }
    response = FL_METHOD_RESPONSE(
        fl_method_success_response_new(fl_value_new_bool(TRUE)));
  } else if (std::strcmp(method, "move") == 0 && args != nullptr &&
             fl_value_get_type(args) == FL_VALUE_TYPE_MAP) {
    FlValue* dx = fl_value_lookup_string(args, "dx");
    FlValue* dy = fl_value_lookup_string(args, "dy");
    double vx = (dx != nullptr && fl_value_get_type(dx) == FL_VALUE_TYPE_FLOAT)
                    ? fl_value_get_float(dx)
                    : 0.0;
    double vy = (dy != nullptr && fl_value_get_type(dy) == FL_VALUE_TYPE_FLOAT)
                    ? fl_value_get_float(dy)
                    : 0.0;
    send_pointer_move(vx, vy);
    response = FL_METHOD_RESPONSE(
        fl_method_success_response_new(fl_value_new_bool(TRUE)));
  } else if (std::strcmp(method, "scroll") == 0 && args != nullptr &&
             fl_value_get_type(args) == FL_VALUE_TYPE_MAP) {
    FlValue* dx = fl_value_lookup_string(args, "dx");
    FlValue* dy = fl_value_lookup_string(args, "dy");
    double vx = (dx != nullptr && fl_value_get_type(dx) == FL_VALUE_TYPE_FLOAT)
                    ? fl_value_get_float(dx)
                    : 0.0;
    double vy = (dy != nullptr && fl_value_get_type(dy) == FL_VALUE_TYPE_FLOAT)
                    ? fl_value_get_float(dy)
                    : 0.0;
    send_pointer_scroll(vx, vy);
    response = FL_METHOD_RESPONSE(
        fl_method_success_response_new(fl_value_new_bool(TRUE)));
  } else if (std::strcmp(method, "click") == 0 && args != nullptr &&
             fl_value_get_type(args) == FL_VALUE_TYPE_MAP) {
    FlValue* b = fl_value_lookup_string(args, "button");
    const gchar* name =
        (b != nullptr && fl_value_get_type(b) == FL_VALUE_TYPE_STRING)
            ? fl_value_get_string(b)
            : "left";
    int32_t code = kBtnLeft;
    if (std::strcmp(name, "right") == 0) {
      code = kBtnRight;
    } else if (std::strcmp(name, "middle") == 0) {
      code = kBtnMiddle;
    }
    send_pointer_click(code);
    response = FL_METHOD_RESPONSE(
        fl_method_success_response_new(fl_value_new_bool(TRUE)));
  } else if (std::strcmp(method, "text") == 0 && args != nullptr &&
             fl_value_get_type(args) == FL_VALUE_TYPE_MAP) {
    FlValue* t = fl_value_lookup_string(args, "text");
    if (t != nullptr && fl_value_get_type(t) == FL_VALUE_TYPE_STRING) {
      send_utf8_text(fl_value_get_string(t));
    }
    response = FL_METHOD_RESPONSE(
        fl_method_success_response_new(fl_value_new_bool(TRUE)));
  } else if (std::strcmp(method, "key") == 0 && args != nullptr &&
             fl_value_get_type(args) == FL_VALUE_TYPE_MAP) {
    FlValue* k = fl_value_lookup_string(args, "key");
    const gchar* name =
        (k != nullptr && fl_value_get_type(k) == FL_VALUE_TYPE_STRING)
            ? fl_value_get_string(k)
            : "";
    int32_t sym = 0;
    if (std::strcmp(name, "enter") == 0) {
      sym = 0xFF0D;
    } else if (std::strcmp(name, "backspace") == 0) {
      sym = 0xFF08;
    } else if (std::strcmp(name, "tab") == 0) {
      sym = 0xFF09;
    } else if (std::strcmp(name, "esc") == 0) {
      sym = 0xFF1B;
    } else if (std::strcmp(name, "left") == 0) {
      sym = 0xFF51;
    } else if (std::strcmp(name, "up") == 0) {
      sym = 0xFF52;
    } else if (std::strcmp(name, "right") == 0) {
      sym = 0xFF53;
    } else if (std::strcmp(name, "down") == 0) {
      sym = 0xFF54;
    } else if (std::strcmp(name, "delete") == 0) {
      sym = 0xFFFF;
    } else if (std::strcmp(name, "vol_up") == 0) {
      const char* const args[] = {"wpctl", "set-volume", "-l", "1.0",
                                  "@DEFAULT_AUDIO_SINK@", "5%+", nullptr};
      if (!try_wpctl(args)) send_keycode_tap(115);  // KEY_VOLUMEUP
    } else if (std::strcmp(name, "vol_down") == 0) {
      const char* const args[] = {"wpctl", "set-volume",
                                  "@DEFAULT_AUDIO_SINK@", "5%-", nullptr};
      if (!try_wpctl(args)) send_keycode_tap(114);  // KEY_VOLUMEDOWN
    } else if (std::strcmp(name, "vol_mute") == 0) {
      const char* const args[] = {"wpctl", "set-mute",
                                  "@DEFAULT_AUDIO_SINK@", "toggle", nullptr};
      if (!try_wpctl(args)) send_keycode_tap(113);  // KEY_MUTE
    } else if (std::strcmp(name, "media_play") == 0) {
      send_keycode_tap(164);  // KEY_PLAYPAUSE
    } else if (std::strcmp(name, "media_prev") == 0) {
      send_keycode_tap(165);  // KEY_PREVIOUSSONG
    } else if (std::strcmp(name, "media_next") == 0) {
      send_keycode_tap(163);  // KEY_NEXTSONG
    }
    if (sym != 0) send_keysym_tap(sym);
    response = FL_METHOD_RESPONSE(
        fl_method_success_response_new(fl_value_new_bool(TRUE)));
  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }

  fl_method_call_respond(method_call, response, nullptr);
}

}  // namespace

gboolean push_media_status_idle(gpointer /*user_data*/) {
  if (g_input == nullptr || g_input->channel == nullptr) {
    return G_SOURCE_REMOVE;
  }
  g_input->mpris_debounce_id = 0;
  const auto status = query_media_status();
  g_autoptr(FlValue) map = fl_value_new_map();
  fl_value_set_string_take(map, "hasMedia",
                           fl_value_new_bool(status.has_media ? TRUE : FALSE));
  fl_value_set_string_take(
      map, "isPlaying", fl_value_new_bool(status.is_playing ? TRUE : FALSE));
  fl_value_set_string_take(map, "title",
                           fl_value_new_string(status.title.c_str()));
  fl_value_set_string_take(map, "artist",
                           fl_value_new_string(status.artist.c_str()));
  fl_value_set_string_take(map, "artUrl",
                           fl_value_new_string(status.art_url.c_str()));
  fl_method_channel_invoke_method(g_input->channel, "onMediaChanged", map,
                                  nullptr, nullptr, nullptr);
  return G_SOURCE_REMOVE;
}

void on_mpris_properties_changed(GDBusConnection* /*conn*/,
                                 const gchar* /*sender*/,
                                 const gchar* /*object_path*/,
                                 const gchar* /*iface*/,
                                 const gchar* /*signal*/,
                                 GVariant* /*parameters*/,
                                 gpointer /*user_data*/) {
  if (g_input == nullptr) return;
  if (g_input->mpris_debounce_id != 0) {
    g_source_remove(g_input->mpris_debounce_id);
  }
  g_input->mpris_debounce_id =
      g_timeout_add(60, push_media_status_idle, nullptr);
}

void remote_input_register(FlView* view) {
  if (g_input != nullptr) return;
  g_input = new RemoteInputState();

  FlEngine* engine = fl_view_get_engine(view);
  FlBinaryMessenger* messenger = fl_engine_get_binary_messenger(engine);

  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  g_input->channel =
      fl_method_channel_new(messenger, kChannelName, FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(g_input->channel, on_method_call,
                                            nullptr, nullptr);

  GError* err = nullptr;
  g_input->mpris_bus = g_bus_get_sync(G_BUS_TYPE_SESSION, nullptr, &err);
  if (g_input->mpris_bus != nullptr) {
    g_input->mpris_sub = g_dbus_connection_signal_subscribe(
        g_input->mpris_bus, nullptr, "org.freedesktop.DBus.Properties",
        "PropertiesChanged", "/org/mpris/MediaPlayer2",
        "org.mpris.MediaPlayer2.Player", G_DBUS_SIGNAL_FLAGS_NONE,
        on_mpris_properties_changed, nullptr, nullptr);
  } else if (err != nullptr) {
    g_error_free(err);
  }
}

void remote_input_shutdown() {
  if (g_input == nullptr) return;
  {
    std::lock_guard<std::mutex> lock(g_input->mutex);
    if (g_input->mpris_debounce_id != 0) {
      g_source_remove(g_input->mpris_debounce_id);
      g_input->mpris_debounce_id = 0;
    }
    if (g_input->mpris_bus != nullptr) {
      if (g_input->mpris_sub != 0) {
        g_dbus_connection_signal_unsubscribe(g_input->mpris_bus,
                                             g_input->mpris_sub);
        g_input->mpris_sub = 0;
      }
      g_object_unref(g_input->mpris_bus);
      g_input->mpris_bus = nullptr;
    }
    close_session_locked(g_input);
    if (g_input->bus != nullptr) {
      g_object_unref(g_input->bus);
      g_input->bus = nullptr;
    }
    if (g_input->channel != nullptr) {
      g_object_unref(g_input->channel);
      g_input->channel = nullptr;
    }
  }
  delete g_input;
  g_input = nullptr;
}
