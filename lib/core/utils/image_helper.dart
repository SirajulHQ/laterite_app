import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:laterite_app/core/apptheme/apptheme.dart';

class ImageHelper {
  static final ImagePicker _picker = ImagePicker();

  /// Picks a single image from the given [source] (camera or gallery) and
  /// returns its local file path, or `null` if the user cancelled.
  ///
  /// Images are compressed a little on the way in to keep local storage light.
  static Future<String?> pickImagePath(ImageSource source) async {
    final file = await _picker.pickImage(
      source: source,
      imageQuality: 70,
      maxWidth: 1600,
    );
    return file?.path;
  }

  /// Determines whether to use NetworkImage or AssetImage based on the image path
  static Widget buildImage(
    String imagePath, {
    BoxFit fit = BoxFit.cover,
    double? width,
    double? height,
    Widget? errorWidget,
    Widget? loadingWidget,
  }) {
    final errorBuilder = errorWidget != null
        ? (BuildContext ctx, Object err, StackTrace? st) => errorWidget
        : _defaultErrorBuilder(width, height);

    if (isNetworkImage(imagePath)) {
      return Image.network(
        imagePath,
        fit: fit,
        width: width,
        height: height,
        loadingBuilder: loadingWidget != null
            ? (context, child, loadingProgress) {
                if (loadingProgress == null) return child;
                return loadingWidget;
              }
            : null,
        errorBuilder: errorBuilder,
      );
    } else if (isLocalFile(imagePath)) {
      return Image.file(
        File(imagePath),
        fit: fit,
        width: width,
        height: height,
        errorBuilder: errorBuilder,
      );
    } else {
      return Image.asset(
        imagePath,
        fit: fit,
        width: width,
        height: height,
        errorBuilder: errorBuilder,
      );
    }
  }

  /// Returns the appropriate ImageProvider based on the image path
  static ImageProvider getImageProvider(String imagePath) {
    if (isNetworkImage(imagePath)) {
      return NetworkImage(imagePath);
    } else if (isLocalFile(imagePath)) {
      return FileImage(File(imagePath));
    } else {
      return AssetImage(imagePath);
    }
  }

  /// Checks if the image path is a network URL
  static bool isNetworkImage(String imagePath) {
    return imagePath.startsWith('http://') || imagePath.startsWith('https://');
  }

  /// Checks if the image path points to a file on the local filesystem
  /// (a camera/gallery capture) rather than a bundled asset or URL.
  static bool isLocalFile(String imagePath) {
    if (isNetworkImage(imagePath)) return false;
    // Picked images live outside the bundle; asset paths are relative and
    // typically start with "assets/".
    return imagePath.startsWith('/') ||
        imagePath.startsWith('file:') ||
        RegExp(r'^[A-Za-z]:[\\/]').hasMatch(imagePath);
  }

  /// Default error placeholder widget for failed image loads.
  static Widget Function(BuildContext, Object, StackTrace?)
  _defaultErrorBuilder(double? width, double? height) {
    return (context, error, stackTrace) {
      final colors = Theme.of(context).extension<AppThemeColors>()!;
      return Container(
        width: width,
        height: height,
        color: colors.surfaceLight,
        child: Icon(Icons.image_not_supported, color: colors.textTertiary),
      );
    };
  }
}
