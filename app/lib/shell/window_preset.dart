import 'package:flutter/services.dart';

/// The base window size: 33 x 20 blocks, one block = 32 logical pixels. It is
/// the default and minimum size; the native host restores the last saved size
/// (and maximized state) from %APPDATA%\FGSteam\window.txt on startup.
/// Interactive resizing keeps this aspect ratio; only maximized breaks it.
const Size kWindowBaseSize = Size(33 * 32, 20 * 32);

/// Dart <-> native window channel. Native owns the aspect-locked sizing.
const MethodChannel windowChannel = MethodChannel('fgsteam/window');

/// Current maximized state, read before the first frame when possible.
Future<bool> queryWindowMaximized() async {
  try {
    return await windowChannel.invokeMethod<bool>('windowMaximized') ?? false;
  } catch (_) {
    return false;
  }
}

/// Requests native maximize/restore. Native reports the resulting state back
/// through `windowMaximizedChanged` before Dart changes its layout.
Future<void> setWindowMaximized(bool maximized) async {
  await windowChannel.invokeMethod<void>('setWindowMaximized', maximized);
}

/// Native-readable OS label, e.g. "Windows 11 Home China Build 26200".
/// Win10 and Win11 share the 10.0 kernel; the native host derives the
/// generation from CurrentBuild so a Win11 machine is not labelled Win10.
Future<String> queryOsVersion() async {
  try {
    return await windowChannel.invokeMethod<String>('osVersion') ?? '';
  } catch (_) {
    return '';
  }
}
