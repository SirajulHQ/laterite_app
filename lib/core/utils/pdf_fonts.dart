import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/widgets.dart' as pw;

/// Loads and caches the fonts used when generating PDFs.
///
/// The PDF package's built-in Helvetica font has no glyph for the rupee sign
/// (₹) — and several other characters — so documents must supply a font that
/// does. Noto Sans is bundled as an app asset (see `pubspec.yaml`) rather than
/// downloaded at runtime, so PDFs render correctly offline and in release
/// builds. The parsed fonts are cached for the life of the process because
/// parsing a TTF is not free and the same theme is reused for every document.
class PdfFonts {
  const PdfFonts._();

  static pw.Font? _regular;
  static pw.Font? _bold;
  static pw.ThemeData? _theme;

  static const _regularAsset = 'assets/fonts/NotoSans-Regular.ttf';
  static const _boldAsset = 'assets/fonts/NotoSans-Bold.ttf';

  /// A [pw.ThemeData] whose base and bold fonts fully support the rupee sign.
  ///
  /// Loaded once and reused. Pass the result to `pw.Document(theme: ...)`.
  static Future<pw.ThemeData> theme() async {
    final cached = _theme;
    if (cached != null) return cached;

    final regular = _regular ??= await _load(_regularAsset);
    final bold = _bold ??= await _load(_boldAsset);

    return _theme = pw.ThemeData.withFont(
      base: regular,
      bold: bold,
      // Noto Sans ships no italic instance here; reuse the upright faces so
      // italic text still renders (just without a slant) instead of falling
      // back to a font that lacks the rupee glyph.
      italic: regular,
      boldItalic: bold,
    );
  }

  static Future<pw.Font> _load(String asset) async {
    final data = await rootBundle.load(asset);
    return pw.Font.ttf(data);
  }
}
