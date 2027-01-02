import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/widgets.dart' as pw;

/// Loads and caches the bundled Noto Sans fonts for PDF rendering.
///
/// NotoSans covers Latin, ₹ and common punctuation.
/// NotoSansMalayalam covers Malayalam script (variable font — one file for all
/// weights). Both are bundled so PDFs render correctly offline.
class PdfFonts {
  const PdfFonts._();

  static pw.Font? _regular;
  static pw.Font? _bold;
  static pw.Font? _malayalam;
  static pw.ThemeData? _theme;

  static const _regularAsset = 'assets/fonts/NotoSans-Regular.ttf';
  static const _boldAsset = 'assets/fonts/NotoSans-Bold.ttf';
  static const _malayalamAsset = 'assets/fonts/NotoSansMalayalam.ttf';

  static Future<pw.ThemeData> theme() async {
    final cached = _theme;
    if (cached != null) return cached;

    final regular = _regular ??= await _load(_regularAsset);
    final bold = _bold ??= await _load(_boldAsset);
    final malayalam = _malayalam ??= await _load(_malayalamAsset);

    return _theme = pw.ThemeData.withFont(
      base: regular,
      bold: bold,
      italic: regular,
      boldItalic: bold,
      fontFallback: [malayalam],
    );
  }

  static Future<pw.Font> _load(String asset) async {
    final data = await rootBundle.load(asset);
    return pw.Font.ttf(data);
  }
}
