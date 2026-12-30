import 'package:image_picker/image_picker.dart';

/// Picks bill photos. Showing them is `BillImageView`
/// (lib/features/expenses/widgets/bill_image_view.dart).
class ImageHelper {
  static final ImagePicker _picker = ImagePicker();

  /// Picks an image from [source] and returns its path, or `null` if cancelled.
  /// 1600 px wide at JPEG quality 70 keeps a receipt readable at about
  /// 0.2–0.5 MB, well under the bill-images bucket's 5 MiB limit.
  static Future<String?> pickImagePath(ImageSource source) async {
    final file = await _picker.pickImage(
      source: source,
      imageQuality: 70,
      maxWidth: 1600,
    );
    return file?.path;
  }
}
