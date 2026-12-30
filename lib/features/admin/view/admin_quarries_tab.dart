import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/widgets/app_outlined_card.dart';
import '../../../core/widgets/app_widgets.dart';
import '../model/admin_quarry.dart';
import '../model/admin_quarry_filters.dart';
import '../widgets/admin_user_widgets.dart';

/// The admin console's Quarries tab: searchable, filterable by status, with
/// each quarry's users, today's sales and currency, and an Add Quarry button.
/// The shell owns the list so the Overview and this tab stay in step.
class AdminQuarriesTab extends StatefulWidget {
  const AdminQuarriesTab({
    super.key,
    required this.quarries,
    required this.loadError,
    required this.onRefresh,
    required this.onOpen,
    required this.onAdd,
  });

  final List<AdminQuarry>? quarries;
  final String? loadError;
  final Future<void> Function() onRefresh;
  final ValueChanged<AdminQuarry> onOpen;
  final VoidCallback onAdd;

  @override
  State<AdminQuarriesTab> createState() => _AdminQuarriesTabState();
}

class _AdminQuarriesTabState extends State<AdminQuarriesTab> {
  final _search = TextEditingController();
  AdminQuarryFilter _filter = AdminQuarryFilter.all;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    return Scaffold(
      backgroundColor: Colors.transparent,
      floatingActionButton: FloatingActionButton(
        key: const ValueKey('admin-quarries-add'),
        tooltip: 'Add quarry',
        onPressed: widget.onAdd,
        backgroundColor: AppColors.accent,
        foregroundColor: AppColors.onAccent,
        elevation: 2,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.lg),
        ),
        child: Icon(Icons.add_business_outlined, size: d.scale(26)),
      ),
      body: RefreshIndicator(onRefresh: widget.onRefresh, child: _body()),
    );
  }

  Widget _body() {
    final d = context.dimensions;
    final quarries = widget.quarries;
    if (quarries == null && widget.loadError != null) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          SizedBox(height: d.height(40)),
          EmptyState(
            icon: Icons.error_outline,
            title: 'Could not load quarries',
            message: widget.loadError,
          ),
        ],
      );
    }
    if (quarries == null) {
      return const Center(child: CircularProgressIndicator());
    }
    final shown = AdminQuarryFilters.apply(
      quarries,
      filter: _filter,
      query: _search.text,
    );
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: d.insets(left: 16, top: 16, right: 16, bottom: 96),
      children: [
        _SearchField(controller: _search, onChanged: (_) => setState(() {})),
        SizedBox(height: d.height(14)),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final (i, f) in AdminQuarryFilter.values.indexed) ...[
                if (i > 0) SizedBox(width: d.width(8)),
                _FilterPill(
                  label:
                      '${AdminQuarryFilters.filterLabel(f)} '
                      '(${AdminQuarryFilters.count(quarries, f)})',
                  icon: f == AdminQuarryFilter.deactivated
                      ? Icons.pause_circle_outline
                      : null,
                  selected: _filter == f,
                  onTap: () => setState(() => _filter = f),
                ),
              ],
            ],
          ),
        ),
        SizedBox(height: d.height(16)),
        if (shown.isEmpty)
          Padding(
            padding: EdgeInsets.only(top: d.height(24)),
            child: EmptyState(
              icon: Icons.landscape_outlined,
              title: quarries.isEmpty ? 'No quarries yet' : 'No quarries match',
              message: quarries.isEmpty
                  ? 'Add the first one with the button below.'
                  : 'Try a different name or location.',
            ),
          )
        else
          for (final q in shown) ...[
            _QuarryCard(quarry: q, onTap: () => widget.onOpen(q)),
            SizedBox(height: d.height(12)),
          ],
      ],
    );
  }
}

class _SearchField extends StatelessWidget {
  const _SearchField({required this.controller, required this.onChanged});

  final TextEditingController controller;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(AppRadii.full),
      borderSide: BorderSide(color: colors.textSecondary),
    );
    return TextField(
      key: const ValueKey('admin-quarries-search'),
      controller: controller,
      onChanged: onChanged,
      textInputAction: TextInputAction.search,
      style: TextStyle(fontSize: d.font(14.5), color: colors.textPrimary),
      decoration: InputDecoration(
        hintText: 'Search quarry name or location…',
        hintStyle: TextStyle(
          color: colors.textTertiary,
          fontSize: d.font(14.5),
        ),
        prefixIcon: Icon(Icons.search, color: colors.textPrimary),
        filled: true,
        fillColor: colors.card,
        isDense: true,
        contentPadding: EdgeInsets.symmetric(vertical: d.height(14)),
        border: border,
        enabledBorder: border,
        focusedBorder: border.copyWith(
          borderSide: const BorderSide(color: AppColors.primary, width: 1.5),
        ),
      ),
    );
  }
}

class _FilterPill extends StatelessWidget {
  const _FilterPill({
    required this.label,
    required this.selected,
    required this.onTap,
    this.icon,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;
    final fg = selected ? Colors.white : colors.textPrimary;
    return Material(
      color: selected ? AppColors.primary : colors.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.full),
        side: BorderSide(
          color: selected ? AppColors.primary : colors.textSecondary,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadii.full),
        onTap: onTap,
        child: Padding(
          padding: d.insets(left: 14, top: 11, right: 14, bottom: 11),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: d.scale(15), color: fg),
                SizedBox(width: d.width(5)),
              ],
              Text(
                label,
                style: TextStyle(
                  color: fg,
                  fontSize: d.font(13),
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _QuarryCard extends StatelessWidget {
  const _QuarryCard({required this.quarry, required this.onTap});

  final AdminQuarry quarry;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;
    final active = quarry.isActive;
    final sales = quarry.todaySales;
    final card = AppOutlinedCard(
      onTap: onTap,
      child: Column(
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AdminQuarryIcon(size: 44, active: active),
              SizedBox(width: d.width(12)),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      quarry.name.isEmpty ? 'Unnamed quarry' : quarry.name,
                      style: TextStyle(
                        color: colors.textPrimary,
                        fontSize: d.font(16.5),
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (quarry.address.isNotEmpty) ...[
                      SizedBox(height: d.height(2)),
                      Text(
                        quarry.address,
                        style: TextStyle(
                          color: colors.textSecondary,
                          fontSize: d.font(13.5),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              SizedBox(width: d.width(8)),
              active
                  ? const AdminActivePill(active: true)
                  : const AdminDeactivatedPill(),
            ],
          ),
          Padding(
            padding: EdgeInsets.symmetric(vertical: d.height(12)),
            child: const AppOutlinedDivider(),
          ),
          IntrinsicHeight(
            child: Row(
              children: [
                _Stat(label: 'Users', value: '${quarry.userCount ?? 0}'),
                const _StatDivider(),
                _Stat(
                  label: 'Today Sales',
                  value: sales == null ? '—' : Fmt.rupees(sales),
                  valueColor: active && (sales ?? 0) > 0
                      ? AppColors.success
                      : null,
                ),
                const _StatDivider(),
                const _Stat(
                  label: 'Currency',
                  value: AdminQuarryFilters.currency,
                ),
              ],
            ),
          ),
        ],
      ),
    );
    // A switched-off quarry reads as faded, as in the reference.
    return active ? card : Opacity(opacity: 0.6, child: card);
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.label, required this.value, this.valueColor});

  final String label;
  final String value;
  final Color? valueColor;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;
    return Expanded(
      child: Column(
        children: [
          Text(
            label,
            style: TextStyle(
              color: colors.textPrimary,
              fontSize: d.font(12.5),
              fontWeight: FontWeight.w500,
            ),
          ),
          SizedBox(height: d.height(2)),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              value,
              maxLines: 1,
              style: TextStyle(
                color: valueColor ?? colors.textPrimary,
                fontSize: d.font(16.5),
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _StatDivider extends StatelessWidget {
  const _StatDivider();

  @override
  Widget build(BuildContext context) =>
      Container(width: 1, color: AppColors.cardDivider);
}
