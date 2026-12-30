import 'dart:io';

import 'package:flutter/material.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/utils/dimensions.dart';
import '../../loading/controller/repository_scope.dart';
import '../model/bill_image_paths.dart';

/// Shows an expense's bill photo, whatever [path] holds: a photo just picked
/// on this phone, a stored photo (fetched through a short-lived signed URL),
/// or an old row whose photo only ever lived on another phone.
class BillImageView extends StatefulWidget {
  const BillImageView({
    super.key,
    required this.path,
    this.fit = BoxFit.cover,
    this.width,
    this.height,
    this.dark = false,
  });

  final String path;
  final BoxFit fit;
  final double? width;
  final double? height;

  /// Light text for the black full-screen viewer.
  final bool dark;

  @override
  State<BillImageView> createState() => _BillImageViewState();
}

class _BillImageViewState extends State<BillImageView> {
  Future<String>? _url;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _url ??= _resolve();
  }

  @override
  void didUpdateWidget(BillImageView old) {
    super.didUpdateWidget(old);
    if (old.path != widget.path) setState(() => _url = _resolve());
  }

  Future<String>? _resolve() => BillImagePaths.isStored(widget.path)
      ? RepositoryScope.read(context).billImageUrl(widget.path)
      : null;

  void _retry() => setState(() => _url = _resolve());

  @override
  Widget build(BuildContext context) {
    final path = widget.path;
    if (BillImagePaths.isDevicePath(path)) {
      final file = File(
        path.startsWith('file:') ? Uri.parse(path).toFilePath() : path,
      );
      if (!file.existsSync()) {
        return _Message(
          icon: Icons.phonelink_off_outlined,
          text:
              'This photo was added before photos were uploaded, so it is '
              'only on the phone that took it.',
          width: widget.width,
          height: widget.height,
          dark: widget.dark,
        );
      }
      return Image.file(
        file,
        fit: widget.fit,
        width: widget.width,
        height: widget.height,
        errorBuilder: (_, _, _) => _failed(),
      );
    }
    if (BillImagePaths.isNetwork(path)) return _network(path);

    return FutureBuilder<String>(
      future: _url,
      builder: (context, snapshot) {
        if (snapshot.hasError) return _failed(onRetry: _retry);
        final url = snapshot.data;
        if (url == null) return _loading();
        return _network(url);
      },
    );
  }

  Widget _network(String url) => Image.network(
    url,
    fit: widget.fit,
    width: widget.width,
    height: widget.height,
    loadingBuilder: (_, child, progress) =>
        progress == null ? child : _loading(),
    errorBuilder: (_, _, _) => _failed(onRetry: _retry),
  );

  Widget _loading() => SizedBox(
    width: widget.width,
    height: widget.height,
    child: const Center(child: CircularProgressIndicator(strokeWidth: 2.2)),
  );

  Widget _failed({VoidCallback? onRetry}) => _Message(
    icon: Icons.image_not_supported_outlined,
    text: 'Could not load the photo.',
    width: widget.width,
    height: widget.height,
    dark: widget.dark,
    onRetry: onRetry,
  );
}

class _Message extends StatelessWidget {
  const _Message({
    required this.icon,
    required this.text,
    required this.width,
    required this.height,
    required this.dark,
    this.onRetry,
  });

  final IconData icon;
  final String text;
  final double? width;
  final double? height;
  final bool dark;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final d = context.dimensions;
    final colors = context.colors;
    final fg = dark ? Colors.white70 : colors.textSecondary;
    return Container(
      width: width,
      height: height,
      color: dark ? Colors.transparent : colors.surfaceLight,
      padding: d.insets(left: 20, top: 16, right: 20, bottom: 16),
      alignment: Alignment.center,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: d.scale(28), color: fg),
          SizedBox(height: d.height(8)),
          Text(
            text,
            textAlign: TextAlign.center,
            style: TextStyle(color: fg, fontSize: d.font(13)),
          ),
          if (onRetry != null)
            TextButton(
              onPressed: onRetry,
              style: TextButton.styleFrom(
                foregroundColor: dark ? Colors.white : AppColors.primary,
              ),
              child: const Text('Retry'),
            ),
        ],
      ),
    );
  }
}
