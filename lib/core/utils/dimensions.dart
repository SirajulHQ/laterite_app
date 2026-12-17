import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Legacy global dimensions used by existing screens.
///
/// New reference-driven screens should use [ResponsiveDimensions] through
/// `context.dimensions`. The legacy getters stay unchanged so migrating one
/// screen cannot unexpectedly resize the rest of the app.
class Dimensions {
  static late double screenHeight;
  static late double screenWidth;

  static void init(BuildContext context) {
    final mediaQuery = MediaQuery.of(context);
    screenHeight = mediaQuery.size.height;
    screenWidth = mediaQuery.size.width;
  }

  // Heights
  static double get height10 => screenHeight / 84.4;
  static double get height15 => screenHeight / 56.27;
  static double get height20 => screenHeight / 42.2;
  static double get height30 => screenHeight / 28.13;
  static double get height45 => screenHeight / 18.76;

  // Widths
  static double get width10 => screenWidth / 84.4;
  static double get width15 => screenWidth / 56.27;
  static double get width20 => screenWidth / 42.2;
  static double get width30 => screenWidth / 28.13;

  // Font sizes
  static double get font16 => screenHeight / 52.75;
  static double get font20 => screenHeight / 42.2;
  static double get font26 => screenHeight / 32.46;

  // Radius
  static double get radius15 => screenHeight / 56.27;
  static double get radius20 => screenHeight / 42.2;
  static double get radius30 => screenHeight / 28.13;

  // Icon sizes
  static double get iconSize16 => screenHeight / 52.75;
  static double get iconSize24 => screenHeight / 35.17;
}

/// Context-local dimensions for layouts authored against the 390×844 design.
///
/// Width and height scale independently so the composition keeps its original
/// proportions on common phone sizes. Geometric scale is bounded to avoid
/// unusably small controls on compact devices or oversized UI on tablets.
/// Flutter's own [TextScaler] remains active for accessibility.
@immutable
class ResponsiveDimensions {
  const ResponsiveDimensions._(this.mediaQuery);

  factory ResponsiveDimensions.of(BuildContext context) =>
      ResponsiveDimensions._(MediaQuery.of(context));

  static const Size portraitReference = Size(390, 844);
  static const Size landscapeReference = Size(844, 390);

  final MediaQueryData mediaQuery;

  Size get size => mediaQuery.size;
  EdgeInsets get safePadding => mediaQuery.padding;
  EdgeInsets get viewPadding => mediaQuery.viewPadding;
  EdgeInsets get keyboardInsets => mediaQuery.viewInsets;
  bool get isLandscape => size.width > size.height;

  /// These screens are portrait-first. Landscape keeps the same 390×844
  /// design baseline so vertical spacing compacts instead of growing and
  /// pushing actions below short landscape viewports.
  Size get reference => portraitReference;

  double get widthScale => size.width / reference.width;
  double get heightScale => size.height / reference.height;

  /// Horizontal reference pixels, bounded for compact phones and tablets.
  double width(
    double pixels, {
    double minScale = 0.82,
    double maxScale = 1.20,
  }) => pixels * widthScale.clamp(minScale, maxScale);

  /// Vertical reference pixels, bounded for compact phones and tablets.
  double height(
    double pixels, {
    double minScale = 0.82,
    double maxScale = 1.20,
  }) => pixels * heightScale.clamp(minScale, maxScale);

  /// Base text size. Accessibility scaling is still applied by Flutter.
  double font(
    double pixels, {
    double minScale = 0.90,
    double maxScale = 1.15,
  }) => pixels * math.min(widthScale, heightScale).clamp(minScale, maxScale);

  /// Radius/icon scale based on the smaller viewport axis.
  double scale(
    double pixels, {
    double minScale = 0.85,
    double maxScale = 1.20,
  }) => pixels * math.min(widthScale, heightScale).clamp(minScale, maxScale);

  /// A reference-scaled touch height that never drops below 48 logical pixels.
  double touchHeight(double pixels, {double maxScale = 1.20}) =>
      math.max(48, height(pixels, minScale: 0.82, maxScale: maxScale));

  EdgeInsets insets({
    double left = 0,
    double top = 0,
    double right = 0,
    double bottom = 0,
  }) => EdgeInsets.fromLTRB(
    width(left),
    height(top),
    width(right),
    height(bottom),
  );
}

extension ResponsiveDimensionsContext on BuildContext {
  ResponsiveDimensions get dimensions => ResponsiveDimensions.of(this);
}
