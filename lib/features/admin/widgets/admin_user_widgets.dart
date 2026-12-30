import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/widgets/app_widgets.dart';
import '../../auth/model/auth_session.dart';
import '../model/admin_quarry.dart';
import '../model/admin_user_filters.dart';

const Color _chipGrey = Color(0xFFE6E8EB);

/// Initials avatar: solid slate for admins, soft grey for everyone else.
class AdminUserAvatar extends StatelessWidget {
  const AdminUserAvatar({
    super.key,
    required this.name,
    required this.role,
    this.size = 44,
    this.solid = false,
  });

  final String name;
  final AppRole role;
  final double size;

  /// Force the slate style (the user detail header).
  final bool solid;

  @override
  Widget build(BuildContext context) {
    final dark = solid || role == AppRole.admin;
    return InitialsAvatar(
      name: name.trim().isEmpty ? '?' : name,
      size: context.dimensions.scale(size),
      background: dark ? AppColors.primary : _chipGrey,
      foreground: dark ? Colors.white : AppColors.primary,
    );
  }
}

/// "Admin" (peach) or "Manager" / "Operator" (grey) pill.
class AdminRolePill extends StatelessWidget {
  const AdminRolePill({super.key, required this.role});

  final AppRole role;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final admin = role == AppRole.admin;
    return Container(
      padding: d.insets(left: 10, top: 4, right: 10, bottom: 4),
      decoration: BoxDecoration(
        color: admin ? AppColors.accentContainer : _chipGrey,
        borderRadius: BorderRadius.circular(AppRadii.full),
      ),
      child: Text(
        AdminUserFilters.roleLabel(role),
        style: TextStyle(
          color: admin ? AppColors.onAccentContainer : AppColors.primary,
          fontSize: d.font(12),
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

/// Green "Active" / red "Inactive" pill, as on the detail header and the
/// assigned-quarry rows.
class AdminActivePill extends StatelessWidget {
  const AdminActivePill({super.key, required this.active});

  final bool active;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    return Container(
      padding: d.insets(left: 10, top: 4, right: 10, bottom: 4),
      decoration: BoxDecoration(
        color: active ? AppColors.successContainer : AppColors.errorContainer,
        borderRadius: BorderRadius.circular(AppRadii.full),
      ),
      child: Text(
        active ? 'Active' : 'Inactive',
        style: TextStyle(
          color: active
              ? AppColors.onSuccessContainer
              : AppColors.onErrorContainer,
          fontSize: d.font(12),
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

/// "✓ Active" in green or "⏸ Inactive" in red, the user card's status line.
class AdminUserStatus extends StatelessWidget {
  const AdminUserStatus({super.key, required this.active});

  final bool active;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final color = active ? AppColors.success : AppColors.warn;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          active ? Icons.check_circle_outline : Icons.pause_circle_outline,
          size: d.scale(16),
          color: color,
        ),
        SizedBox(width: d.width(4)),
        Text(
          active ? 'Active' : 'Inactive',
          style: TextStyle(
            color: color,
            fontSize: d.font(12.5),
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}

/// Slate rounded square with an amber quarry glyph.
class AdminQuarryIcon extends StatelessWidget {
  const AdminQuarryIcon({super.key});

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    return Container(
      width: d.scale(36),
      height: d.scale(36),
      decoration: BoxDecoration(
        color: AppColors.primary,
        borderRadius: BorderRadius.circular(AppRadii.sm),
      ),
      child: Icon(
        Icons.landscape_outlined,
        size: d.scale(19),
        color: AppColors.accent,
      ),
    );
  }
}

// ── Assign Quarry sheet ───────────────────────────────────────────────────────

/// Picks the quarry a user works at. Returns the chosen quarry id, or null
/// when cancelled.
Future<String?> showAssignQuarrySheet(
  BuildContext context, {
  required List<AdminQuarry> quarries,
  required String? selectedId,
}) => showModalBottomSheet<String>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  backgroundColor: context.colors.card,
  barrierColor: Colors.black54,
  shape: const RoundedRectangleBorder(
    borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadii.xl)),
  ),
  clipBehavior: Clip.antiAlias,
  builder: (_) =>
      _AssignQuarrySheet(quarries: quarries, selectedId: selectedId),
);

class _AssignQuarrySheet extends StatefulWidget {
  const _AssignQuarrySheet({required this.quarries, required this.selectedId});

  final List<AdminQuarry> quarries;
  final String? selectedId;

  @override
  State<_AssignQuarrySheet> createState() => _AssignQuarrySheetState();
}

class _AssignQuarrySheetState extends State<_AssignQuarrySheet> {
  late String? _selected = widget.selectedId;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(AppRadii.md),
    );
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.85,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(height: d.height(10)),
          Container(
            width: d.width(40),
            height: d.height(4),
            decoration: BoxDecoration(
              color: colors.border,
              borderRadius: BorderRadius.circular(AppRadii.full),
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
                        'Assign Quarry',
                        style: TextStyle(
                          color: colors.textPrimary,
                          fontSize: d.font(17),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      SizedBox(height: d.height(2)),
                      Text(
                        'Select the quarry this user works at',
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
              child: Container(
                decoration: BoxDecoration(
                  color: colors.card,
                  borderRadius: BorderRadius.circular(AppRadii.md),
                  border: Border.all(color: AppColors.cardOutline),
                ),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    for (final (i, q) in widget.quarries.indexed) ...[
                      if (i > 0)
                        Container(height: 1, color: AppColors.cardDivider),
                      _QuarryOption(
                        quarry: q,
                        selected: q.id == _selected,
                        onTap: () => setState(() => _selected = q.id),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
          SafeArea(
            top: false,
            minimum: d.insets(left: 16, top: 16, right: 16, bottom: 12),
            child: Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: d.touchHeight(48),
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(context),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: colors.textPrimary,
                        side: BorderSide(color: colors.textPrimary),
                        shape: shape,
                      ),
                      child: const Text(
                        'Cancel',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
                ),
                SizedBox(width: d.width(12)),
                Expanded(
                  child: SizedBox(
                    height: d.touchHeight(48),
                    child: ElevatedButton(
                      onPressed: _selected == null
                          ? null
                          : () => Navigator.pop(context, _selected),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.accent,
                        foregroundColor: AppColors.onAccent,
                        elevation: 0,
                        shape: shape,
                      ),
                      child: const Text(
                        'Done',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _QuarryOption extends StatelessWidget {
  const _QuarryOption({
    required this.quarry,
    required this.selected,
    required this.onTap,
  });

  final AdminQuarry quarry;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;
    final subtitle = [
      if (quarry.address.isNotEmpty) quarry.address,
      if (!quarry.isActive) 'Inactive',
    ].join(' · ');
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: d.insets(left: 16, top: 14, right: 14, bottom: 14),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    quarry.name.isEmpty ? 'Unnamed quarry' : quarry.name,
                    style: TextStyle(
                      color: colors.textPrimary,
                      fontSize: d.font(15.5),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (subtitle.isNotEmpty) ...[
                    SizedBox(height: d.height(2)),
                    Text(
                      subtitle,
                      style: TextStyle(
                        color: colors.textSecondary,
                        fontSize: d.font(13),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            SizedBox(width: d.width(12)),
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
    );
  }
}
