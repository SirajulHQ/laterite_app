import 'package:flutter/material.dart';

import '../apptheme/apptheme.dart';
import '../utils/dimensions.dart';

/// Shared visual search field for the redesigned lists and filter sheets.
///
/// This widget owns only appearance and the clear action. Debouncing, local or
/// server filtering, draft/apply semantics and result state stay with callers.
class AppSearchField extends StatelessWidget {
  const AppSearchField({
    super.key,
    this.fieldKey,
    required this.controller,
    required this.onChanged,
    required this.hint,
    this.focusNode,
    this.autofocus = false,
    this.enabled = true,
    this.onSubmitted,
  });

  /// Key applied to the inner [TextField], useful when a test or focus action
  /// must target the editable control rather than this design wrapper.
  final Key? fieldKey;
  final TextEditingController controller;
  final ValueChanged<String> onChanged;
  final String hint;
  final FocusNode? focusNode;
  final bool autofocus;
  final bool enabled;
  final ValueChanged<String>? onSubmitted;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;

    // This outer Focus observes the TextField descendant, so every use gets the
    // same primary focus ring even when the caller supplies its own FocusNode.
    return Focus(
      child: Builder(
        builder: (context) {
          final hasFocus = Focus.of(context).hasFocus;
          return ValueListenableBuilder<TextEditingValue>(
            valueListenable: controller,
            builder: (context, value, _) => Container(
              constraints: BoxConstraints(
                minHeight: d.height(46, minScale: 1, maxScale: 1.05),
              ),
              decoration: BoxDecoration(
                color: enabled ? colors.card : colors.surfaceLight,
                borderRadius: BorderRadius.circular(AppRadii.full),
                border: Border.all(
                  color: hasFocus ? AppColors.primary : colors.border,
                  width: hasFocus ? 1.5 : 1,
                ),
              ),
              padding: EdgeInsets.only(left: d.width(14), right: d.width(4)),
              child: Row(
                children: [
                  Icon(
                    Icons.search_rounded,
                    size: d.scale(20),
                    color: colors.textTertiary,
                  ),
                  SizedBox(width: d.width(8)),
                  Expanded(
                    child: TextField(
                      key: fieldKey,
                      controller: controller,
                      focusNode: focusNode,
                      autofocus: autofocus,
                      enabled: enabled,
                      onChanged: onChanged,
                      onSubmitted: onSubmitted,
                      textInputAction: TextInputAction.search,
                      textAlignVertical: TextAlignVertical.center,
                      cursorColor: AppColors.primary,
                      style: TextStyle(
                        fontSize: d.font(14),
                        color: colors.textPrimary,
                      ),
                      // A collapsed decoration prevents the app-wide filled
                      // input theme from painting a second rounded field
                      // inside this widget's outlined search pill.
                      decoration: InputDecoration.collapsed(
                        hintText: hint,
                        hintStyle: TextStyle(
                          color: AppColors.placeholder,
                          fontSize: d.font(14),
                        ),
                        fillColor: Colors.transparent,
                      ).copyWith(filled: false),
                    ),
                  ),
                  if (value.text.isNotEmpty && enabled)
                    InkResponse(
                      key: const ValueKey('list-search-clear'),
                      radius: d.scale(20),
                      onTap: () {
                        controller.clear();
                        onChanged('');
                      },
                      child: Padding(
                        padding: EdgeInsets.all(d.scale(10)),
                        child: Icon(
                          Icons.close_rounded,
                          semanticLabel: 'Clear search',
                          size: d.scale(18),
                          color: colors.textTertiary,
                        ),
                      ),
                    )
                  else
                    SizedBox(width: d.width(10)),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
