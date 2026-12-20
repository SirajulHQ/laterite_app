import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../apptheme/apptheme.dart';
import '../utils/dimensions.dart';

/// Shared deep-slate app bar used by the Quarry Manager reference screens.
class SlateAppBar extends StatelessWidget implements PreferredSizeWidget {
  const SlateAppBar({
    super.key,
    required this.title,
    this.subtitle,
    this.titleWidget,
    this.actions,
    this.leading,
    this.leadingWidth,
    this.automaticallyImplyLeading = true,
    this.onTitleTap,
    this.toolbarHeight = 56,
    this.titleSpacing = 4,
    this.titleFontSize = 18,
  });

  final String title;
  final String? subtitle;
  final Widget? titleWidget;
  final List<Widget>? actions;
  final Widget? leading;
  final double? leadingWidth;
  final bool automaticallyImplyLeading;
  final VoidCallback? onTitleTap;
  final double toolbarHeight;
  final double titleSpacing;

  /// Reference title size before responsive scaling. Most screens use 18.
  final double titleFontSize;

  @override
  Size get preferredSize => Size.fromHeight(toolbarHeight);

  @override
  Widget build(BuildContext context) {
    final dimensions = context.dimensions;
    final defaultTitle = subtitle == null
        ? Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: Colors.white,
              fontSize: dimensions.font(titleFontSize),
              fontWeight: FontWeight.w700,
            ),
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: dimensions.font(titleFontSize),
                  fontWeight: FontWeight.w700,
                ),
              ),
              SizedBox(height: dimensions.height(2)),
              Text(
                subtitle!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.7),
                  fontSize: dimensions.font(11.5),
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          );
    final content = titleWidget ?? defaultTitle;

    return AppBar(
      toolbarHeight: toolbarHeight,
      backgroundColor: AppColors.primary,
      surfaceTintColor: AppColors.primary,
      foregroundColor: Colors.white,
      elevation: 0,
      systemOverlayStyle: const SystemUiOverlayStyle(
        statusBarColor: AppColors.primary,
        statusBarIconBrightness: Brightness.light,
        statusBarBrightness: Brightness.dark,
      ),
      automaticallyImplyLeading: automaticallyImplyLeading,
      leading: leading,
      leadingWidth: leadingWidth,
      titleSpacing: titleSpacing,
      title: onTitleTap == null
          ? content
          : InkWell(
              borderRadius: BorderRadius.circular(dimensions.scale(6)),
              onTap: onTitleTap,
              child: Padding(
                padding: EdgeInsets.symmetric(vertical: dimensions.height(3)),
                child: content,
              ),
            ),
      actions: actions,
    );
  }
}
