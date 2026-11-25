import '../../admin/utils/admin_validators.dart';

export '../../admin/utils/admin_validators.dart' show kMinPasswordLength;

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
