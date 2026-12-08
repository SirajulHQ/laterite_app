import 'package:flutter/material.dart';

import '../apptheme/apptheme.dart';
import '../utils/dimensions.dart';

/// Search field for the small in-memory lists (customers, trucks, products,
/// labour). Same look and padding as the Sales History search: a plain
/// `TextField` with a hint and a search icon, plus a clear button that appears
/// once there is text.
///
/// Pass a [controller] when the page needs to change the text itself (for
/// example to empty it from a "Clear filters" button); without one the field
/// keeps its own. Either way [onChanged] is called with every edit and with
/// `''` when the clear button is used.
class ListSearchField extends StatefulWidget {
  const ListSearchField({
    super.key,
    required this.hintText,
    required this.onChanged,
    this.controller,
    this.padding,
  });

  final String hintText;
  final ValueChanged<String> onChanged;
  final TextEditingController? controller;

  /// Defaults to the Sales History search padding.
  final EdgeInsetsGeometry? padding;

  @override
  State<ListSearchField> createState() => _ListSearchFieldState();
}

class _ListSearchFieldState extends State<ListSearchField> {
  TextEditingController? _own;

  TextEditingController get _controller =>
      widget.controller ?? (_own ??= TextEditingController());

  @override
  void dispose() {
    _own?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding:
          widget.padding ??
          EdgeInsets.fromLTRB(
            (Dimensions.width10 * 1.6),
            (Dimensions.height10 * 0.8),
            (Dimensions.width10 * 1.6),
            (Dimensions.height10 * 0.4),
          ),
      child: ValueListenableBuilder<TextEditingValue>(
        valueListenable: _controller,
        builder: (context, value, _) => TextField(
          controller: _controller,
          onChanged: widget.onChanged,
          decoration: InputDecoration(
            hintText: widget.hintText,
            prefixIcon: const Icon(Icons.search),
            suffixIcon: value.text.isEmpty
                ? null
                : IconButton(
                    key: const ValueKey('list-search-clear'),
                    tooltip: 'Clear search',
                    icon: const Icon(Icons.close),
                    onPressed: () {
                      _controller.clear();
                      widget.onChanged('');
                    },
                  ),
          ),
        ),
      ),
    );
  }
}

/// One choice in a [FilterChipRow].
class FilterOption<T> {
  const FilterOption({
    required this.value,
    required this.label,
    this.enabled = true,
    this.disabledTooltip,
    this.count,
  });

  final T value;
  final String label;

  /// A disabled option cannot be selected. Typically because the data it needs
  /// has not loaded yet, or failed to load.
  final bool enabled;

  /// Explains a disabled option ("Balances are loading"). Shown when the chip
  /// is tapped or long-pressed.
  final String? disabledTooltip;

  /// Shown after the label as "Label (3)" when set.
  final int? count;
}

/// A single-select row of chips, styled like the Sales History filter chips
/// (primary tint, same type size, same spacing and row height). Scrolls
/// sideways if the options do not fit.
class FilterChipRow<T> extends StatelessWidget {
  const FilterChipRow({
    super.key,
    required this.options,
    required this.selected,
    required this.onSelected,
  });

  final List<FilterOption<T>> options;
  final T selected;

  /// Called with the option the user picks. Picking the option that is already
  /// selected does nothing: a single-select row never ends up with no choice.
  final ValueChanged<T> onSelected;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: (Dimensions.height10 * 4.0)),
      child: Align(
        alignment: Alignment.centerLeft,
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: EdgeInsets.symmetric(horizontal: (Dimensions.width10 * 1.6)),
          child: Row(
            children: [
              for (final option in options)
                Padding(
                  padding: EdgeInsets.only(right: (Dimensions.width10 * 0.8)),
                  child: _buildChip(context, option),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildChip(BuildContext context, FilterOption<T> option) {
    final isSelected = option.value == selected;
    final label = option.count == null
        ? option.label
        : '${option.label} (${option.count})';

    final chip = FilterChip(
      label: Text(label),
      selected: isSelected,
      onSelected: option.enabled
          ? (_) {
              if (!isSelected) onSelected(option.value);
            }
          : null,
      selectedColor: AppColors.primary.withValues(alpha: 0.1),
      checkmarkColor: AppColors.primary,
      labelStyle: TextStyle(
        fontSize: (Dimensions.font16 * 0.8125),
        color: isSelected ? AppColors.primary : null,
      ),
    );

    final tooltip = option.disabledTooltip;
    if (option.enabled || tooltip == null) return chip;
    return Tooltip(
      message: tooltip,
      triggerMode: TooltipTriggerMode.tap,
      child: chip,
    );
  }
}

/// The search field and the chip row stacked, with an optional
/// "Showing X of N · Clear" line that appears only while a search or a filter
/// is active.
///
/// The page owns the state: [query] is the current search text and [selected]
/// the chosen option; [allValue] is the option that means "no filter". The bar
/// is active when the query is not blank or [selected] is not [allValue].
///
/// "Clear" empties the search field and then calls [onClear], where the page
/// resets its filter. Pass the page's own [searchController] if it also needs
/// to empty the field elsewhere (for a [NoMatchesState] button, say).
class ListFilterBar<T> extends StatefulWidget {
  const ListFilterBar({
    super.key,
    required this.searchHint,
    required this.query,
    required this.onSearchChanged,
    required this.options,
    required this.selected,
    required this.allValue,
    required this.onSelected,
    required this.onClear,
    this.searchController,
    this.shownCount,
    this.totalCount,
  });

  final String searchHint;
  final String query;
  final ValueChanged<String> onSearchChanged;
  final TextEditingController? searchController;

  final List<FilterOption<T>> options;
  final T selected;
  final T allValue;
  final ValueChanged<T> onSelected;

  /// Resets the page's search and filter state to "everything".
  final VoidCallback onClear;

  /// When both are set, the active line reads "Showing [shownCount] of
  /// [totalCount]". Without them the line has only the Clear button.
  final int? shownCount;
  final int? totalCount;

  @override
  State<ListFilterBar<T>> createState() => _ListFilterBarState<T>();
}

class _ListFilterBarState<T> extends State<ListFilterBar<T>> {
  TextEditingController? _own;

  TextEditingController get _controller =>
      widget.searchController ?? (_own ??= TextEditingController());

  @override
  void dispose() {
    _own?.dispose();
    super.dispose();
  }

  bool get _isActive =>
      widget.query.trim().isNotEmpty || widget.selected != widget.allValue;

  void _clear() {
    _controller.clear();
    widget.onClear();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final shown = widget.shownCount;
    final total = widget.totalCount;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListSearchField(
          hintText: widget.searchHint,
          controller: _controller,
          onChanged: widget.onSearchChanged,
        ),
        FilterChipRow<T>(
          options: widget.options,
          selected: widget.selected,
          onSelected: widget.onSelected,
        ),
        if (_isActive)
          Padding(
            key: const ValueKey('list-filter-active-line'),
            padding: EdgeInsets.symmetric(
              horizontal: (Dimensions.width10 * 1.6),
            ),
            child: Row(
              children: [
                if (shown != null && total != null) ...[
                  Text(
                    'Showing $shown of $total',
                    style: TextStyle(
                      color: colors.textSecondary,
                      fontSize: (Dimensions.font16 * 0.8125),
                    ),
                  ),
                  Text(' · ', style: TextStyle(color: colors.textTertiary)),
                ],
                TextButton(
                  key: const ValueKey('list-filter-clear'),
                  onPressed: _clear,
                  style: TextButton.styleFrom(
                    padding: EdgeInsets.symmetric(
                      vertical: (Dimensions.height10 * 0.6),
                    ),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: Text(
                    'Clear',
                    style: TextStyle(fontSize: (Dimensions.font16 * 0.8125)),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
