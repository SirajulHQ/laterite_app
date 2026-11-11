import '../../admin/utils/admin_validators.dart';

// Re-export so callers that import this file still compile unchanged.
export '../../admin/utils/admin_validators.dart' show kMinPasswordLength;

/// Validates a password-change form's three fields together, returning the
/// first applicable error message, or null if the combination is valid.
/// Pure and Flutter-free on purpose — this is exercised directly by unit
/// tests, with no `BuildContext`/widget needed.
///
/// Checked in this order: something was typed for the current password;
/// the new password satisfies [validateNewPassword] (strength rules — min 8
/// chars, no spaces, at least one letter, digit, symbol); the new password
/// actually differs from the current one; the confirmation matches the new
/// password. Order matters for which single message a half-filled form shows
/// first.
String? passwordChangeError({
  required String currentPassword,
  required String newPassword,
  required String confirmPassword,
}) {
  if (currentPassword.isEmpty) {
    return 'Enter your current password.';
  }
  final strengthError = validateNewPassword(newPassword);
  if (strengthError != null) return strengthError;
  if (newPassword == currentPassword) {
    return 'New password must be different from your current password.';
  }
  if (confirmPassword != newPassword) {
    return 'Passwords do not match.';
  }
  return null;
}
