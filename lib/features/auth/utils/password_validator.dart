/// Minimum length required for a new password — the client-side rule
/// `change_password_page.dart` enforces before ever calling the server.
/// Independent of (and stricter than) whatever GoTrue's own server-side
/// password policy requires; a server-side rejection still surfaces its own
/// message if it's ever stricter than this.
const int kMinPasswordLength = 8;

/// Validates a password-change form's three fields together, returning the
/// first applicable error message, or null if the combination is valid.
/// Pure and Flutter-free on purpose — this is exercised directly by unit
/// tests, with no `BuildContext`/widget needed.
///
/// Checked in this order: something was typed for the current password;
/// the new password meets the minimum length; the new password actually
/// differs from the current one; the confirmation matches the new password.
/// Order matters for which single message a half-filled form shows first.
String? passwordChangeError({
  required String currentPassword,
  required String newPassword,
  required String confirmPassword,
}) {
  if (currentPassword.isEmpty) {
    return 'Enter your current password.';
  }
  if (newPassword.length < kMinPasswordLength) {
    return 'New password must be at least $kMinPasswordLength characters.';
  }
  if (newPassword == currentPassword) {
    return 'New password must be different from your current password.';
  }
  if (confirmPassword != newPassword) {
    return 'Passwords do not match.';
  }
  return null;
}
