import 'dart:ffi' as ffi;
import 'dart:io';

/// C ABI signatures matching `native/src/lib.rs` (`liblumis_dsp`).
typedef _NativeVersionC = ffi.Uint32 Function();
typedef _NativeVersionDart = int Function();

/// Thin `dart:ffi` loader stub for the optional native Rust DSP crate.
///
/// Falls back cleanly to pure-Dart DSP rendering when the shared library is
/// not compiled or bundled yet.
class NativeDspBridge {
  NativeDspBridge._(this._lib, this._version);

  final ffi.DynamicLibrary? _lib;
  final int _version;

  bool get isLoaded => _lib != null;
  int get abiVersion => _version;

  static NativeDspBridge tryLoad() {
    try {
      final path = switch (Platform.operatingSystem) {
        'linux' => 'liblumis_dsp.so',
        'android' => 'liblumis_dsp.so',
        _ => '',
      };
      if (path.isEmpty) return NativeDspBridge._(null, 0);
      final lib = ffi.DynamicLibrary.open(path);
      final versionFn = lib.lookupFunction<_NativeVersionC, _NativeVersionDart>(
        'lumis_dsp_abi_version',
      );
      return NativeDspBridge._(lib, versionFn());
    } catch (_) {
      return NativeDspBridge._(null, 0);
    }
  }
}
