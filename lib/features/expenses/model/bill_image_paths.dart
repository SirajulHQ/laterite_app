/// What an expense's `billImagePath` refers to. Pure, so it is unit-testable.
///
/// * empty: no photo;
/// * a device path ("/data/…", "file:…", "C:\…"): a photo just picked on
///   this phone, or a row from before photos were uploaded (migration 0056);
/// * an http(s) URL: shown as is;
/// * anything else: an object in the `bill-images` storage bucket,
///   `<quarry_id>/<expense_id>/<file>`.
abstract final class BillImagePaths {
  static bool isEmpty(String path) => path.trim().isEmpty;

  static bool isNetwork(String path) =>
      path.startsWith('http://') || path.startsWith('https://');

  /// A file on this phone, which needs uploading before others can see it.
  static bool isDevicePath(String path) {
    if (isEmpty(path) || isNetwork(path)) return false;
    return path.startsWith('/') ||
        path.startsWith('file:') ||
        RegExp(r'^[A-Za-z]:[\\/]').hasMatch(path);
  }

  /// An object in the bill-images bucket.
  static bool isStored(String path) =>
      !isEmpty(path) && !isNetwork(path) && !isDevicePath(path);

  /// The file extension to store [devicePath] under, defaulting to jpg.
  static String extensionOf(String devicePath) {
    final name = devicePath.split(RegExp(r'[\\/]')).last;
    final dot = name.lastIndexOf('.');
    final ext = dot < 0 ? '' : name.substring(dot + 1).toLowerCase();
    return switch (ext) {
      'jpeg' || 'jpg' => 'jpg',
      'png' || 'webp' || 'heic' || 'heif' => ext,
      _ => 'jpg',
    };
  }

  static String contentTypeOf(String extension) => switch (extension) {
    'png' => 'image/png',
    'webp' => 'image/webp',
    'heic' => 'image/heic',
    'heif' => 'image/heif',
    _ => 'image/jpeg',
  };
}
