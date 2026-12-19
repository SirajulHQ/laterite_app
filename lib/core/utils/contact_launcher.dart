import 'package:url_launcher/url_launcher.dart';

/// Thin wrapper over url_launcher for the two contact actions a customer card
/// offers. Each returns `true` when the platform accepted the launch, so the
/// caller can show a "could not open" toast on `false` without caring how the
/// URI is built.
abstract final class ContactLauncher {
  /// Opens the phone dialer pre-filled with [phone].
  static Future<bool> call(String phone) =>
      _launch(Uri(scheme: 'tel', path: _dialDigits(phone)));

  /// Opens a WhatsApp chat with [phone] via the wa.me deep link. The number
  /// must carry its country code for WhatsApp to resolve it.
  static Future<bool> whatsApp(String phone) {
    final digits = _waDigits(phone);
    if (digits.isEmpty) return Future.value(false);
    return _launch(
      Uri.parse('https://wa.me/$digits'),
      mode: LaunchMode.externalApplication,
    );
  }

  static Future<bool> _launch(
    Uri uri, {
    LaunchMode mode = LaunchMode.platformDefault,
  }) async {
    try {
      return await launchUrl(uri, mode: mode);
    } catch (_) {
      return false;
    }
  }

  /// Keeps a leading '+' and digits for the dialer (so an entered country code
  /// survives), dropping spaces, dashes and brackets.
  static String _dialDigits(String phone) {
    final trimmed = phone.trim();
    final plus = trimmed.startsWith('+') ? '+' : '';
    return '$plus${trimmed.replaceAll(RegExp(r'[^0-9]'), '')}';
  }

  /// wa.me wants digits only, country code included. An Indian 10-digit number
  /// with no country code is assumed to be +91.
  static String _waDigits(String phone) {
    final digits = phone.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.isEmpty) return '';
    if (!phone.trim().startsWith('+') && digits.length == 10) {
      return '91$digits';
    }
    return digits;
  }
}
