import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

/// Reads and streams live OS light/dark preference and accent color from:
/// - **Linux (GNOME/KDE/Wayland):** `org.freedesktop.portal.Settings`
/// - **Android (12+ / Pixel / One UI):** Material You `system_accent1_500`
class SystemThemeController extends ChangeNotifier {
  SystemThemeController();

  static const _methodChannel = MethodChannel('uk.encrustace.lumis/theme');
  static const _eventChannel =
      EventChannel('uk.encrustace.lumis/theme_changes');

  static const Color fallbackAccent = Color(0xFF5FB4FF);

  StreamSubscription<dynamic>? _sub;
  Color _accent = fallbackAccent;
  ThemeMode _themeMode = ThemeMode.system;

  Color get accent => _accent;
  ThemeMode get themeMode => _themeMode;

  Future<void> init() async {
    if (!Platform.isLinux && !Platform.isAndroid) return;
    try {
      final initial =
          await _methodChannel.invokeMapMethod<String, dynamic>('getTheme');
      if (initial != null) _apply(initial);
    } catch (_) {
      // Fallback safely to Flutter's ThemeMode.system + default accent.
    }

    // Live stream channel is only implemented on Linux (XDG Desktop Portal).
    if (!Platform.isLinux) return;
    try {
      _sub = _eventChannel.receiveBroadcastStream().listen(
        (event) {
          if (event is Map) {
            _apply(event.cast<String, dynamic>());
          }
        },
        onError: (_) {},
      );
    } catch (_) {}
  }

  void _apply(Map<String, dynamic> map) {
    var changed = false;
    final accentInt = map['accentColor'];
    if (accentInt is int && accentInt != 0) {
      final next = Color(accentInt | 0xFF000000);
      if (next != _accent) {
        _accent = next;
        changed = true;
      }
    }
    final scheme = map['colorScheme'];
    if (scheme is int) {
      // XDG portal spec: 1 = prefer-dark, 2 = prefer-light, 0 = no preference
      final nextMode = switch (scheme) {
        1 => ThemeMode.dark,
        2 => ThemeMode.light,
        _ => ThemeMode.system,
      };
      if (nextMode != _themeMode) {
        _themeMode = nextMode;
        changed = true;
      }
    }
    if (changed) notifyListeners();
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }
}
