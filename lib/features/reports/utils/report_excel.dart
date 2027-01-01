import 'dart:typed_data';

import 'package:excel/excel.dart';

import '../../loading/controller/quarry_repository.dart';
import '../model/daily_report.dart';
import '../model/product_report.dart';
import '../model/report_range.dart';

/// Builds a three-sheet Excel (.xlsx) workbook for a loaded report.
///
/// Sheets:
///   1. Summary   — the aggregate totals row.
///   2. Daily     — one row per IST calendar day.
///   3. Products  — one row per product (names resolved from [repo]).
class ReportExcel {
  const ReportExcel._();

  // ── Colours (ARGB hex strings, no '#') ───────────────────────────────────

  /// Deep slate #2B3036 — header background.
  static final _headerBg = ExcelColor.fromHexString('FF2B3036');

  /// Amber #F2A61E — accent / totals row background.
  static final _accentBg = ExcelColor.fromHexString('FFF2A61E');

  static final _white = ExcelColor.fromHexString('FFFFFFFF');
  static final _black = ExcelColor.fromHexString('FF000000');
  static final _lightGrey = ExcelColor.fromHexString('FFF5F5F5');

  // ── Entry point ───────────────────────────────────────────────────────────

  static Uint8List build({
    required DailyReport report,
    required ProductReport? products,
    required ReportRange range,
    required QuarryRepository repo,
  }) {
    final excel = Excel.createExcel();

    // The default sheet created by the library is named 'Sheet1'; we rename it
    // to 'Summary' and add the others.
    final summaryName = 'Summary';
    final dailyName = 'Daily';
    final productsName = 'Products';

    excel.rename('Sheet1', summaryName);
    excel.copy(summaryName, dailyName);
    excel.copy(summaryName, productsName);

    _buildSummary(excel[summaryName], report.totals, range);
    _buildDaily(excel[dailyName], report.days);
    if (products != null) _buildProducts(excel[productsName], products, repo);

    // Make Summary the active sheet on open.
    excel.setDefaultSheet(summaryName);

    final bytes = excel.encode();
    if (bytes == null) throw StateError('Excel encoding returned null');
    return Uint8List.fromList(bytes);
  }

  // ── Summary sheet ─────────────────────────────────────────────────────────

  static void _buildSummary(
    Sheet sheet,
    DailyReportTotals t,
    ReportRange range,
  ) {
    _headerRow(sheet, 0, ['Metric', 'Value']);
    sheet.setColumnWidth(0, 28);
    sheet.setColumnWidth(1, 20);

    final rows = [
      ['Range From', _fmtDate(range.from)],
      ['Range To', _fmtDate(range.to)],
      ['Total Loads', t.totalLoads],
      ['Total Sales', t.totalSales],
      ['Cash Collected', t.cashCollected],
      ['UPI Collected', t.upiCollected],
      ['Bank Collected', t.bankCollected],
      ['Cheque Collected', t.chequeCollected],
      ['Total Collected', t.totalCollected],
      ['Credit Outstanding', t.creditOutstanding],
      ['Total Expenses', t.totalExpenses],
      ['Net Profit', t.netProfit],
    ];

    for (var i = 0; i < rows.length; i++) {
      final row = rows[i];
      _cell(sheet, i + 1, 0, row[0], bold: false);
      _cell(sheet, i + 1, 1, row[1], bold: false);
    }

    // Totals accent row for Net Profit (last data row).
    final lastRow = rows.length;
    _accentCell(sheet, lastRow, 0, 'Net Profit');
    _accentCell(sheet, lastRow, 1, t.netProfit);
  }

  // ── Daily sheet ───────────────────────────────────────────────────────────

  static void _buildDaily(Sheet sheet, List<DailyReportDay> days) {
    const headers = [
      'Date',
      'Loads',
      'Total Sales',
      'Cash',
      'UPI',
      'Bank',
      'Cheque',
      'Total Collected',
      'Expenses',
      'Outstanding',
      'Net Profit',
    ];
    _headerRow(sheet, 0, headers);
    sheet.setColumnWidth(0, 14);
    for (var c = 1; c < headers.length; c++) {
      sheet.setColumnWidth(c, 16);
    }

    for (var i = 0; i < days.length; i++) {
      final d = days[i];
      final bg = i.isEven ? _lightGrey : _white;
      _dataRow(sheet, i + 1, [
        _fmtDate(d.day),
        d.totalLoads,
        d.totalSales,
        d.cashCollected,
        d.upiCollected,
        d.bankCollected,
        d.chequeCollected,
        d.totalCollected,
        d.totalExpenses,
        d.creditOutstanding,
        d.netProfit,
      ], bg: bg);
    }
  }

  // ── Products sheet ────────────────────────────────────────────────────────

  static void _buildProducts(
    Sheet sheet,
    ProductReport products,
    QuarryRepository repo,
  ) {
    const headers = ['Product', 'Loads', 'Quantity', 'Unit', 'Amount'];
    _headerRow(sheet, 0, headers);
    sheet.setColumnWidth(0, 28);
    sheet.setColumnWidth(1, 10);
    sheet.setColumnWidth(2, 14);
    sheet.setColumnWidth(3, 12);
    sheet.setColumnWidth(4, 16);

    for (var i = 0; i < products.rows.length; i++) {
      final r = products.rows[i];
      final bg = i.isEven ? _lightGrey : _white;
      _dataRow(sheet, i + 1, [
        _productName(r.productId, repo),
        r.loads,
        r.quantity,
        r.quantityUnit,
        r.amount,
      ], bg: bg);
    }
  }

  // ── Cell helpers ──────────────────────────────────────────────────────────

  static void _headerRow(Sheet sheet, int row, List<String> labels) {
    for (var col = 0; col < labels.length; col++) {
      final c = sheet.cell(
        CellIndex.indexByColumnRow(columnIndex: col, rowIndex: row),
      );
      c.value = TextCellValue(labels[col]);
      c.cellStyle = CellStyle(
        backgroundColorHex: _headerBg,
        fontColorHex: _white,
        bold: true,
        fontSize: 10,
      );
    }
  }

  static void _cell(
    Sheet sheet,
    int row,
    int col,
    Object? value, {
    bool bold = false,
    ExcelColor? bg,
    ExcelColor? fg,
  }) {
    final c = sheet.cell(
      CellIndex.indexByColumnRow(columnIndex: col, rowIndex: row),
    );
    c.value = _cellValue(value);
    c.cellStyle = CellStyle(
      backgroundColorHex: bg ?? _white,
      fontColorHex: fg ?? _black,
      bold: bold,
      fontSize: 10,
    );
  }

  static void _accentCell(Sheet sheet, int row, int col, Object? value) =>
      _cell(sheet, row, col, value, bold: true, bg: _accentBg, fg: _black);

  static void _dataRow(
    Sheet sheet,
    int row,
    List<Object?> values, {
    ExcelColor? bg,
  }) {
    for (var col = 0; col < values.length; col++) {
      _cell(sheet, row, col, values[col], bg: bg);
    }
  }

  static CellValue _cellValue(Object? v) {
    if (v is int) return IntCellValue(v);
    if (v is double) return DoubleCellValue(v);
    return TextCellValue(v?.toString() ?? '');
  }

  // ── Formatting helpers ────────────────────────────────────────────────────

  static String _fmtDate(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';

  static String _productName(String id, QuarryRepository repo) {
    try {
      return repo.products.firstWhere((p) => p.id == id).name;
    } catch (_) {
      return id;
    }
  }
}
