import 'dart:io';

import 'package:flutter/services.dart';

/// Toggles Android's `FLAG_SECURE` on the activity window — while enabled,
/// the screen can't be captured by a screenshot or screen recording, and
/// shows as blank in the recent-apps switcher preview.
///
/// Backed by a tiny custom platform channel defined directly in
/// `MainActivity.kt` — not a plugin, no new dependency. iOS has no
/// equivalent flag that blocks a screenshot the same way (at most a
/// post-hoc notification that one was taken), so this is deliberately
/// Android-only; [enable]/[disable] are a no-op everywhere else.
class SecureScreen {
  const SecureScreen._();

  static const MethodChannel _channel = MethodChannel(
    'laterite_app/secure_screen',
  );

  static Future<void> enable() => _invoke('enable');
  static Future<void> disable() => _invoke('disable');

  static Future<void> _invoke(String method) async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<void>(method);
    } catch (_) {
      // Best-effort. A missing/failed platform handler (e.g. running on an
      // emulator image without it, or a future Android restriction) must
      // never block the credentials dialog itself from showing — screen
      // capture protection is a bonus here, not a requirement for the
      // feature to work.
    }
  }
}
