import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/widgets/app_widgets.dart';
import '../../auth/controller/auth_scope.dart';
import '../../auth/view/change_password_page.dart';
import '../../auth/view/login_page.dart' show LoginPage;

/// Placeholder landing page for the `admin` role.
///
/// An admin has no quarry and no access to operational data (RLS gives them
/// zero rows on every table, by design — docs/backend.md §5), so this screen
/// deliberately never touches `RepositoryScope`. The real admin screens
/// (quarry list, user management, all via the Edge Functions) are phase 4;
/// this exists now only so splash routing has a real destination for the
/// role and the account is immediately usable for signing in and out.
class AdminShellPage extends StatelessWidget {
  const AdminShellPage({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final session = AuthScope.of(context).session;

    return Scaffold(
      appBar: AppBar(title: const Text('Admin')),
      body: Center(
        child: Padding(
          padding: EdgeInsets.all(Dimensions.width10 * 2),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              InitialsAvatar(
                name: session?.name ?? 'Admin',
                size: Dimensions.radius30 * 2.2,
              ),
              SizedBox(height: Dimensions.height15),
              Text(
                session?.name ?? 'Admin',
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: Dimensions.font20,
                  color: colors.textPrimary,
                ),
              ),
              SizedBox(height: (Dimensions.height10 * 0.3)),
              Text(
                session?.phone ?? '',
                style: TextStyle(color: colors.textSecondary),
              ),
              SizedBox(height: Dimensions.height20),
              Text(
                'Quarry and user management are coming to this screen in a '
                'later update. For now, use the dashboard or the Edge '
                'Functions directly.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: colors.textSecondary,
                  fontSize: (Dimensions.font16 * 0.9),
                ),
              ),
              SizedBox(height: (Dimensions.height20 * 1.2)),
              OutlinedButton(
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const ChangePasswordPage()),
                ),
                child: const Text('Change password'),
              ),
              SizedBox(height: (Dimensions.height10 * 0.8)),
              OutlinedButton(
                onPressed: () => _logout(context),
                child: const Text('Log out'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _logout(BuildContext context) async {
    await AuthScope.read(context).logout();
    if (!context.mounted) return;
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const LoginPage()),
      (route) => false,
    );
  }
}
