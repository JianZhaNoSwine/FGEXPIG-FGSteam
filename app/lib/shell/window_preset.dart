import 'package:flutter/services.dart';

/// The two supported window sizes. One block is 32 logical pixels.
const Size kWindowSmallSize = Size(33 * 32, 20 * 32);
const Size kWindowLargeSize = Size(43 * 32, 25 * 32);

/// Dart <-> native window channel. Native owns the fixed size animation and
/// asks Dart to paint the wallpaper one frame before presenting the frame.
const MethodChannel windowChannel = MethodChannel('fgsteam/window');

/// Reads the native preset. Falls back to the large preset if the platform
/// handler is not available (for example during a hot restart).
Future<bool> queryLargeWindow() async {
  try {
    return await windowChannel.invokeMethod<bool>('windowLarge') ?? true;
  } catch (_) {
    return true;
  }
}

/// Requests the fixed small or large window. Native animates the transition.
Future<void> requestWindowLarge(bool large) async {
  await windowChannel.invokeMethod<void>('setWindowLarge', large);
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
