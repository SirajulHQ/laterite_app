import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/dimensions.dart';

/// A single destination shown in the [FloatingNavBar].
class FloatingNavItem {
  const FloatingNavItem({
    required this.icon,
    required this.selectedIcon,
    required this.label,
    this.emphasized = false,
  });

  final IconData icon;
  final IconData selectedIcon;
  final String label;

  /// Center field action, styled as the amber Load button.
  final bool emphasized;
}

/// Fixed five-item navigation matching the Quarry Manager reference.
class FloatingNavBar extends StatelessWidget {
  const FloatingNavBar({
    super.key,
    required this.selectedIndex,
    required this.onDestinationSelected,
    required this.items,
  });

  final int selectedIndex;
  final ValueChanged<int> onDestinationSelected;
  final List<FloatingNavItem> items;

  @override
  Widget build(BuildContext context) {
    final dimensions = context.dimensions;
    final colors = context.colors;

    return Material(
      color: colors.background,
      child: SafeArea(
        top: false,
        minimum: EdgeInsets.zero,
        child: Container(
          height: dimensions.height(66, minScale: 0.94, maxScale: 1.12),
          decoration: BoxDecoration(
            color: colors.background,
            border: Border(top: BorderSide(color: colors.border)),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: items.indexed.map((entry) {
              final index = entry.$1;
              final item = entry.$2;
              return Expanded(
                child: item.emphasized
                    ? _LoadNavigationItem(
                        item: item,
                        onTap: () => onDestinationSelected(index),
                      )
                    : _StandardNavigationItem(
                        item: item,
                        selected: selectedIndex == index,
                        onTap: () => onDestinationSelected(index),
                      ),
              );
            }).toList(),
          ),
        ),
      ),
    );
  }
}

class _StandardNavigationItem extends StatelessWidget {
  const _StandardNavigationItem({
    required this.item,
    required this.selected,
    required this.onTap,
  });

  final FloatingNavItem item;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final dimensions = context.dimensions;
    final colors = context.colors;
    final foreground = selected ? AppColors.primary : colors.textSecondary;

    return Semantics(
      button: true,
      selected: selected,
      label: item.label,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.only(
            top: dimensions.height(7),
            bottom: dimensions.height(5),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: dimensions.width(34),
                height: dimensions.height(25),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: selected
                      ? const Color(0xFFE1E3E4)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(AppRadii.full),
                ),
                child: Icon(
                  selected ? item.selectedIcon : item.icon,
                  size: dimensions.scale(18),
                  color: foreground,
                ),
              ),
              SizedBox(height: dimensions.height(3)),
              Text(
                item.label,
                maxLines: 1,
                overflow: TextOverflow.visible,
                style: TextStyle(
                  color: foreground,
                  fontSize: dimensions.font(9.5),
                  height: 1,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LoadNavigationItem extends StatelessWidget {
  const _LoadNavigationItem({required this.item, required this.onTap});

  final FloatingNavItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final dimensions = context.dimensions;

    return Semantics(
      button: true,
      label: item.label,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.only(
            top: dimensions.height(7),
            bottom: dimensions.height(4),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.start,
            children: [
              Container(
                width: dimensions.scale(40),
                height: dimensions.scale(40),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: AppColors.accent,
                  borderRadius: BorderRadius.circular(dimensions.scale(12)),
                  boxShadow: [
                    BoxShadow(
                      color: AppColors.primary.withValues(alpha: 0.10),
                      blurRadius: dimensions.scale(4),
                      offset: Offset(0, dimensions.height(2)),
                    ),
                  ],
                ),
                child: Icon(
                  item.selectedIcon,
                  size: dimensions.scale(20),
                  color: AppColors.onAccent,
                ),
              ),
              SizedBox(height: dimensions.height(1)),
              Text(
                item.label,
                maxLines: 1,
                style: TextStyle(
                  color: AppColors.primary,
                  fontSize: dimensions.font(9.5),
                  height: 1,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
