#include "system_theme.h"

#include <gio/gio.h>

#include <cmath>
#include <cstdint>
#include <cstring>
#include <string>

namespace {

constexpr char kMethodChannelName[] = "uk.encrustace.lumis/theme";
constexpr char kEventChannelName[] = "uk.encrustace.lumis/theme_changes";
constexpr char kPortalBus[] = "org.freedesktop.portal.Desktop";
constexpr char kPortalPath[] = "/org/freedesktop/portal/desktop";
constexpr char kSettingsIface[] = "org.freedesktop.portal.Settings";
constexpr char kAppearanceNs[] = "org.freedesktop.appearance";

struct ThemeState {
  FlMethodChannel* method_channel = nullptr;
  FlEventChannel* event_channel = nullptr;
  GDBusConnection* bus = nullptr;
  guint signal_sub = 0;
  bool listening = false;
  int color_scheme = 0;    // 0=system, 1=dark, 2=light
  uint32_t accent_rgb = 0; // 0x00RRGGBB (0 = unset)
};

ThemeState* g_theme = nullptr;

uint32_t rgb_tuple_to_u32(GVariant* val) {
  if (val == nullptr) return 0;
  if (!g_variant_is_of_type(val, G_VARIANT_TYPE("(ddd)"))) return 0;
  double r = 0, g = 0, b = 0;
  g_variant_get(val, "(ddd)", &r, &g, &b);
  auto clamp255 = [](double v) -> uint32_t {
    if (v < 0.0) v = 0.0;
    if (v > 1.0) v = 1.0;
    return static_cast<uint32_t>(std::lround(v * 255.0));
  };
  return (clamp255(r) << 16) | (clamp255(g) << 8) | clamp255(b);
}

GVariant* read_portal_setting(GDBusConnection* bus, const char* key) {
  if (bus == nullptr) return nullptr;
  GError* error = nullptr;
  GVariant* ret = g_dbus_connection_call_sync(
      bus, kPortalBus, kPortalPath, kSettingsIface, "Read",
      g_variant_new("(ss)", kAppearanceNs, key), G_VARIANT_TYPE("(v)"),
      G_DBUS_CALL_FLAGS_NONE, 1000, nullptr, &error);
  if (ret == nullptr) {
    if (error != nullptr) g_error_free(error);
    return nullptr;
  }
  GVariant* outer = nullptr;
  g_variant_get(ret, "(v)", &outer);
  g_variant_unref(ret);
  if (outer == nullptr) return nullptr;
  if (g_variant_is_of_type(outer, G_VARIANT_TYPE_VARIANT)) {
    GVariant* inner = g_variant_get_variant(outer);
    g_variant_unref(outer);
    return inner;
  }
  return outer;
}

void refresh_settings(ThemeState* state) {
  if (state == nullptr || state->bus == nullptr) return;
  GVariant* cs = read_portal_setting(state->bus, "color-scheme");
  if (cs != nullptr) {
    if (g_variant_is_of_type(cs, G_VARIANT_TYPE_UINT32)) {
      state->color_scheme = static_cast<int>(g_variant_get_uint32(cs));
    }
    g_variant_unref(cs);
  }
  GVariant* ac = read_portal_setting(state->bus, "accent-color");
  if (ac != nullptr) {
    uint32_t rgb = rgb_tuple_to_u32(ac);
    if (rgb != 0) state->accent_rgb = rgb;
    g_variant_unref(ac);
  }
}

FlValue* make_theme_map(ThemeState* state) {
  FlValue* map = fl_value_new_map();
  fl_value_set_string_take(map, "colorScheme",
                           fl_value_new_int(state->color_scheme));
  fl_value_set_string_take(
      map, "accentColor",
      fl_value_new_int(static_cast<int64_t>(state->accent_rgb)));
  return map;
}

void emit_theme_change(ThemeState* state) {
  if (state == nullptr || !state->listening || state->event_channel == nullptr) {
    return;
  }
  g_autoptr(FlValue) payload = make_theme_map(state);
  fl_event_channel_send(state->event_channel, payload, nullptr, nullptr);
}

void on_setting_changed(GDBusConnection* /*conn*/,
                        const gchar* /*sender*/,
                        const gchar* /*path*/,
                        const gchar* /*iface*/,
                        const gchar* /*signal*/,
                        GVariant* parameters,
                        gpointer user_data) {
  auto* state = static_cast<ThemeState*>(user_data);
  if (state == nullptr) return;
  const gchar* ns = nullptr;
  const gchar* key = nullptr;
  GVariant* val = nullptr;
  g_variant_get(parameters, "(&s&sv)", &ns, &key, &val);
  if (ns != nullptr && std::strcmp(ns, kAppearanceNs) == 0 && key != nullptr) {
    bool changed = false;
    if (std::strcmp(key, "color-scheme") == 0 &&
        g_variant_is_of_type(val, G_VARIANT_TYPE_UINT32)) {
      int next = static_cast<int>(g_variant_get_uint32(val));
      if (next != state->color_scheme) {
        state->color_scheme = next;
        changed = true;
      }
    } else if (std::strcmp(key, "accent-color") == 0) {
      uint32_t next = rgb_tuple_to_u32(val);
      if (next != 0 && next != state->accent_rgb) {
        state->accent_rgb = next;
        changed = true;
      }
    }
    if (changed) emit_theme_change(state);
  }
  if (val != nullptr) g_variant_unref(val);
}

void on_method_call(FlMethodChannel* /*channel*/,
                    FlMethodCall* method_call,
                    gpointer /*user_data*/) {
  const gchar* method = fl_method_call_get_name(method_call);
  g_autoptr(FlMethodResponse) response = nullptr;
  if (std::strcmp(method, "getTheme") == 0 && g_theme != nullptr) {
    refresh_settings(g_theme);
    g_autoptr(FlValue) map = make_theme_map(g_theme);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(map));
  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }
  fl_method_call_respond(method_call, response, nullptr);
}

FlMethodErrorResponse* on_event_listen(FlEventChannel* /*channel*/,
                                       FlValue* /*args*/,
                                       gpointer /*user_data*/) {
  if (g_theme != nullptr) g_theme->listening = true;
  return nullptr;
}

FlMethodErrorResponse* on_event_cancel(FlEventChannel* /*channel*/,
                                       FlValue* /*args*/,
                                       gpointer /*user_data*/) {
  if (g_theme != nullptr) g_theme->listening = false;
  return nullptr;
}

}  // namespace

void system_theme_register(FlView* view) {
  if (g_theme != nullptr) return;
  g_theme = new ThemeState();

  GError* error = nullptr;
  g_theme->bus = g_bus_get_sync(G_BUS_TYPE_SESSION, nullptr, &error);
  if (g_theme->bus != nullptr) {
    refresh_settings(g_theme);
    g_theme->signal_sub = g_dbus_connection_signal_subscribe(
        g_theme->bus, kPortalBus, kSettingsIface, "SettingChanged", kPortalPath,
        kAppearanceNs, G_DBUS_SIGNAL_FLAGS_NONE, on_setting_changed, g_theme,
        nullptr);
  } else if (error != nullptr) {
    g_error_free(error);
  }

  FlEngine* engine = fl_view_get_engine(view);
  FlBinaryMessenger* messenger = fl_engine_get_binary_messenger(engine);

  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  g_theme->method_channel =
      fl_method_channel_new(messenger, kMethodChannelName, FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(
      g_theme->method_channel, on_method_call, nullptr, nullptr);

  g_theme->event_channel =
      fl_event_channel_new(messenger, kEventChannelName, FL_METHOD_CODEC(codec));
  fl_event_channel_set_stream_handlers(
      g_theme->event_channel, on_event_listen, on_event_cancel, nullptr, nullptr);
}

void system_theme_shutdown() {
  if (g_theme == nullptr) return;
  g_theme->listening = false;
  if (g_theme->bus != nullptr) {
    if (g_theme->signal_sub != 0) {
      g_dbus_connection_signal_unsubscribe(g_theme->bus, g_theme->signal_sub);
      g_theme->signal_sub = 0;
    }
    g_object_unref(g_theme->bus);
    g_theme->bus = nullptr;
  }
  if (g_theme->method_channel != nullptr) {
    g_object_unref(g_theme->method_channel);
    g_theme->method_channel = nullptr;
  }
  if (g_theme->event_channel != nullptr) {
    g_object_unref(g_theme->event_channel);
    g_theme->event_channel = nullptr;
  }
  delete g_theme;
  g_theme = nullptr;
}
