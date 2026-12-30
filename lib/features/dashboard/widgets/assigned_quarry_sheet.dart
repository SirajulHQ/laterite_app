import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/dimensions.dart';
import '../../admin/utils/admin_validators.dart' show displayQuarryPhone;
import '../../auth/model/auth_session.dart';

/// Shows the quarries the signed-in user is assigned to. Every account belongs
/// to exactly one quarry (profiles.quarry_id), so today that is one row, shown
/// as selected. The admin console is where an account is moved.
Future<void> showAssignedQuarrySheet(
  BuildContext context, {
  required AuthSession session,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  backgroundColor: context.colors.card,
  barrierColor: Colors.black54,
  shape: const RoundedRectangleBorder(
    borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadii.xl)),
  ),
  clipBehavior: Clip.antiAlias,
  builder: (_) => _AssignedQuarrySheet(session: session),
);

class _AssignedQuarrySheet extends StatelessWidget {
  const _AssignedQuarrySheet({required this.session});

  final AuthSession session;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;
    final name = session.quarryName?.trim() ?? '';
    final details = [
      if (session.quarryAddress.trim().isNotEmpty) session.quarryAddress.trim(),
      if (session.quarryPhone.trim().isNotEmpty)
        displayQuarryPhone(session.quarryPhone),
    ].join(' · ');

    return SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(height: d.height(10)),
          Center(
            child: Container(
              width: d.width(40),
              height: d.height(4),
              decoration: BoxDecoration(
                color: colors.border,
                borderRadius: BorderRadius.circular(AppRadii.full),
              ),
            ),
          ),
          Padding(
            padding: d.insets(left: 16, top: 12, right: 6, bottom: 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Your Quarry',
                        style: TextStyle(
                          color: colors.textPrimary,
                          fontSize: d.font(17),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      SizedBox(height: d.height(2)),
                      Text(
                        'The quarry assigned to your account',
                        style: TextStyle(
                          color: colors.textSecondary,
                          fontSize: d.font(13),
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Close',
                  onPressed: () => Navigator.pop(context),
                  icon: Icon(Icons.close_rounded, color: colors.textPrimary),
                ),
              ],
            ),
          ),
          Padding(
            padding: d.insets(left: 16, right: 16),
            child: Container(
              key: const ValueKey('assigned-quarry-row'),
              padding: d.insets(left: 14, top: 14, right: 14, bottom: 14),
              decoration: BoxDecoration(
                color: colors.card,
                borderRadius: BorderRadius.circular(AppRadii.md),
                border: Border.all(color: AppColors.cardOutline),
              ),
              child: Row(
                children: [
                  Container(
                    width: d.scale(40),
                    height: d.scale(40),
                    decoration: BoxDecoration(
                      color: AppColors.primary,
                      borderRadius: BorderRadius.circular(AppRadii.sm),
                    ),
                    child: Icon(
                      Icons.landscape_outlined,
                      size: d.scale(21),
                      color: AppColors.accent,
                    ),
                  ),
                  SizedBox(width: d.width(12)),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          name.isEmpty ? 'Unnamed quarry' : name,
                          style: TextStyle(
                            color: colors.textPrimary,
                            fontSize: d.font(15.5),
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (details.isNotEmpty) ...[
                          SizedBox(height: d.height(2)),
                          Text(
                            details,
                            style: TextStyle(
                              color: colors.textSecondary,
                              fontSize: d.font(13),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  SizedBox(width: d.width(8)),
                  Icon(
                    Icons.check_circle,
                    size: d.scale(24),
                    color: AppColors.accent,
                  ),
                ],
              ),
            ),
          ),
          Padding(
            padding: d.insets(left: 20, top: 12, right: 20, bottom: 20),
            child: Text(
              'To work at a different quarry, ask your admin to move your '
              'account.',
              style: TextStyle(
                color: colors.textSecondary,
                fontSize: d.font(12.5),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
