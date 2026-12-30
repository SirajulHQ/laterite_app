import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/dimensions.dart';
import '../../admin/utils/admin_validators.dart' show displayQuarryPhone;
import '../../admin/widgets/admin_user_widgets.dart' show AdminRolePill;
import '../../auth/controller/auth_scope.dart';
import '../../auth/model/auth_session.dart';
import '../../main_navigation/view/main_navigation_page.dart';

/// Lists the quarries the signed-in user belongs to, with their role in each,
/// and switches between them. The app works in one quarry at a time; picking
/// another reloads every screen for it. The admin console is where quarries
/// are added or removed.
Future<void> showAssignedQuarrySheet(
  BuildContext context, {
  required AuthSession session,
}) async {
  final auth = AuthScope.read(context);
  final navigator = Navigator.of(context);
  final picked = await showModalBottomSheet<String>(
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
  if (picked == null || picked == session.quarryId) return;

  await auth.selectQuarry(picked);
  // Every open screen read the previous quarry's repository; start fresh.
  navigator.pushAndRemoveUntil(
    MaterialPageRoute(builder: (_) => const MainNavigationPage()),
    (_) => false,
  );
}

class _AssignedQuarrySheet extends StatelessWidget {
  const _AssignedQuarrySheet({required this.session});

  final AuthSession session;

  List<QuarryMembership> get _rows => session.memberships.isNotEmpty
      ? session.memberships
      : [
          QuarryMembership(
            quarryId: session.quarryId ?? '',
            name: session.quarryName ?? '',
            role: session.role,
            address: session.quarryAddress,
            phone: session.quarryPhone,
          ),
        ];

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;
    final rows = _rows;
    final multiple = rows.length > 1;

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.85,
      ),
      child: SafeArea(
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
                          multiple ? 'Your Quarries' : 'Your Quarry',
                          style: TextStyle(
                            color: colors.textPrimary,
                            fontSize: d.font(17),
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        SizedBox(height: d.height(2)),
                        Text(
                          multiple
                              ? 'Choose the quarry to work in'
                              : 'The quarry assigned to your account',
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
            Flexible(
              child: SingleChildScrollView(
                padding: d.insets(left: 16, right: 16),
                child: Column(
                  children: [
                    for (final (i, m) in rows.indexed) ...[
                      if (i > 0) SizedBox(height: d.height(10)),
                      _QuarryRow(
                        membership: m,
                        selected: m.quarryId == session.quarryId,
                        showRole: multiple,
                        onTap: () => Navigator.pop(context, m.quarryId),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            Padding(
              padding: d.insets(left: 20, top: 12, right: 20, bottom: 20),
              child: Text(
                multiple
                    ? 'Sales, payments, expenses and reports show the selected '
                          'quarry. Your role can differ in each.'
                    : 'To work at another quarry, ask your admin to add you '
                          'to it.',
                style: TextStyle(
                  color: colors.textSecondary,
                  fontSize: d.font(12.5),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _QuarryRow extends StatelessWidget {
  const _QuarryRow({
    required this.membership,
    required this.selected,
    required this.showRole,
    required this.onTap,
  });

  final QuarryMembership membership;
  final bool selected;
  final bool showRole;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;
    final name = membership.name.trim();
    final details = [
      if (membership.address.trim().isNotEmpty) membership.address.trim(),
      if (membership.phone.trim().isNotEmpty)
        displayQuarryPhone(membership.phone),
    ].join(' · ');
    final radius = BorderRadius.circular(AppRadii.md);

    return Material(
      key: ValueKey('assigned-quarry-row-${membership.quarryId}'),
      color: colors.card,
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: BorderSide(
          color: selected ? AppColors.accent : AppColors.cardOutline,
          width: selected ? 1.5 : 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: d.insets(left: 14, top: 14, right: 14, bottom: 14),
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
                    if (showRole) ...[
                      SizedBox(height: d.height(6)),
                      AdminRolePill(role: membership.role),
                    ],
                  ],
                ),
              ),
              SizedBox(width: d.width(8)),
              selected
                  ? Icon(
                      Icons.check_circle,
                      size: d.scale(24),
                      color: AppColors.accent,
                    )
                  : Icon(
                      Icons.radio_button_unchecked,
                      size: d.scale(24),
                      color: colors.textSecondary,
                    ),
            ],
          ),
        ),
      ),
    );
  }
}
