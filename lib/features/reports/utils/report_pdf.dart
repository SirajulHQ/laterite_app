import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../../core/constants/app_constants.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/pdf_fonts.dart';
import '../../loading/controller/quarry_repository.dart';
import '../model/daily_report.dart';
import '../model/product_report.dart';
import '../model/report_range.dart';

/// Builds a shareable / printable summary PDF for a loaded [DailyReport].
class ReportPdf {
  const ReportPdf._();

  static const _darkSlate = PdfColor(0.17, 0.19, 0.21); // #2B3036
  static const _amber = PdfColor(0.95, 0.65, 0.12); // AppColors.accent

  static Future<Uint8List> build({
    required DailyReport report,
    required ProductReport? products,
    required ReportRange range,
    required QuarryRepository repo,
    String quarryName = '',
  }) async {
    final doc = pw.Document(theme: await PdfFonts.theme());
    final identity = quarryName.trim().isEmpty
        ? AppInfo.businessName
        : quarryName.trim();

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(28),
        header: (_) => _header(identity, range),
        footer: (ctx) => _footer(ctx),
        build: (ctx) => [
          pw.SizedBox(height: 12),
          _totalsSection(report.totals),
          if (report.days.isNotEmpty) ...[
            pw.SizedBox(height: 20),
            _dailySection(report.days),
          ],
          if (products != null && products.rows.isNotEmpty) ...[
            pw.SizedBox(height: 20),
            _productsSection(products, repo),
          ],
        ],
      ),
    );

    return doc.save();
  }

  // ── Header ────────────────────────────────────────────────────────────────

  static pw.Widget _header(String name, ReportRange range) {
    return pw.Container(
      margin: const pw.EdgeInsets.only(bottom: 8),
      padding: const pw.EdgeInsets.only(bottom: 10),
      decoration: const pw.BoxDecoration(
        border: pw.Border(bottom: pw.BorderSide(color: _amber, width: 2)),
      ),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        crossAxisAlignment: pw.CrossAxisAlignment.end,
        children: [
          pw.Text(
            name,
            style: pw.TextStyle(
              fontSize: 18,
              fontWeight: pw.FontWeight.bold,
              color: _darkSlate,
            ),
          ),
          pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.end,
            children: [
              pw.Text(
                'Report',
                style: pw.TextStyle(
                  fontSize: 11,
                  fontWeight: pw.FontWeight.bold,
                  color: _darkSlate,
                ),
              ),
              pw.Text(
                '${_fmtDate(range.from)} – ${_fmtDate(range.to)}',
                style: const pw.TextStyle(fontSize: 10),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ── Footer ────────────────────────────────────────────────────────────────

  static pw.Widget _footer(pw.Context ctx) {
    return pw.Container(
      margin: const pw.EdgeInsets.only(top: 8),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [
          pw.Text(
            AppInfo.appName,
            style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey600),
          ),
          pw.Text(
            'Page ${ctx.pageNumber} of ${ctx.pagesCount}',
            style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey600),
          ),
        ],
      ),
    );
  }

  // ── Totals summary ────────────────────────────────────────────────────────

  static pw.Widget _totalsSection(DailyReportTotals t) {
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        _sectionTitle('Summary'),
        pw.SizedBox(height: 6),
        pw.Table(
          border: pw.TableBorder.all(color: PdfColors.grey300, width: 0.5),
          columnWidths: {
            0: const pw.FlexColumnWidth(2),
            1: const pw.FlexColumnWidth(1.5),
          },
          children: [
            _tableHeader(['Metric', 'Value']),
            _tableRow(['Total Loads', '${t.totalLoads}']),
            _tableRow(['Total Sales', Fmt.money(t.totalSales)]),
            _tableRow(['Cash Collected', Fmt.money(t.cashCollected)]),
            _tableRow(['UPI Collected', Fmt.money(t.upiCollected)]),
            _tableRow(['Bank Collected', Fmt.money(t.bankCollected)]),
            _tableRow(['Cheque Collected', Fmt.money(t.chequeCollected)]),
            _tableRow(['Total Collected', Fmt.money(t.totalCollected)]),
            _tableRow(['Credit Outstanding', Fmt.money(t.creditOutstanding)]),
            _tableRow(['Total Expenses', Fmt.money(t.totalExpenses)]),
            _tableRow(['Net Profit', Fmt.money(t.netProfit)]),
          ],
        ),
      ],
    );
  }

  // ── Daily breakdown ───────────────────────────────────────────────────────

  static pw.Widget _dailySection(List<DailyReportDay> days) {
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        _sectionTitle('Daily Breakdown'),
        pw.SizedBox(height: 6),
        pw.Table(
          border: pw.TableBorder.all(color: PdfColors.grey300, width: 0.5),
          columnWidths: {
            0: const pw.FlexColumnWidth(1.4),
            1: const pw.FixedColumnWidth(36),
            2: const pw.FlexColumnWidth(1.3),
            3: const pw.FlexColumnWidth(1.3),
            4: const pw.FlexColumnWidth(1.3),
            5: const pw.FlexColumnWidth(1.3),
          },
          children: [
            _tableHeader([
              'Date',
              'Loads',
              'Sales',
              'Collected',
              'Expenses',
              'Net Profit',
            ]),
            for (final d in days)
              _tableRow([
                _fmtDate(d.day),
                '${d.totalLoads}',
                Fmt.money(d.totalSales),
                Fmt.money(d.totalCollected),
                Fmt.money(d.totalExpenses),
                Fmt.money(d.netProfit),
              ]),
          ],
        ),
      ],
    );
  }

  // ── Product breakdown ─────────────────────────────────────────────────────

  static pw.Widget _productsSection(
    ProductReport products,
    QuarryRepository repo,
  ) {
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        _sectionTitle('Product Breakdown'),
        pw.SizedBox(height: 6),
        pw.Table(
          border: pw.TableBorder.all(color: PdfColors.grey300, width: 0.5),
          columnWidths: {
            0: const pw.FlexColumnWidth(2.5),
            1: const pw.FixedColumnWidth(36),
            2: const pw.FlexColumnWidth(1.5),
            3: const pw.FlexColumnWidth(1.5),
          },
          children: [
            _tableHeader(['Product', 'Loads', 'Quantity', 'Amount']),
            for (final r in products.rows)
              _tableRow([
                _productName(r.productId, repo),
                '${r.loads}',
                _qty(r.quantity, r.quantityUnit),
                Fmt.money(r.amount),
              ]),
          ],
        ),
      ],
    );
  }

  // ── Table helpers ─────────────────────────────────────────────────────────

  static pw.TableRow _tableHeader(List<String> labels) {
    return pw.TableRow(
      decoration: const pw.BoxDecoration(color: _darkSlate),
      children: [
        for (final l in labels)
          pw.Padding(
            padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 5),
            child: pw.Text(
              l,
              style: pw.TextStyle(
                fontSize: 9,
                fontWeight: pw.FontWeight.bold,
                color: PdfColors.white,
              ),
            ),
          ),
      ],
    );
  }

  static pw.TableRow _tableRow(List<String> cells) {
    return pw.TableRow(
      children: [
        for (final c in cells)
          pw.Padding(
            padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            child: pw.Text(c, style: const pw.TextStyle(fontSize: 9)),
          ),
      ],
    );
  }

  static pw.Widget _sectionTitle(String text) {
    return pw.Text(
      text,
      style: pw.TextStyle(
        fontSize: 12,
        fontWeight: pw.FontWeight.bold,
        color: _darkSlate,
      ),
    );
  }

  // ── Formatting helpers ────────────────────────────────────────────────────

  static String _fmtDate(DateTime d) =>
      '${d.day.toString().padLeft(2, '0')} '
      '${_months[d.month - 1]} '
      '${d.year}';

  static const _months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];

  static String _qty(double q, String unit) {
    final n = q == q.roundToDouble() ? q.toStringAsFixed(0) : q.toString();
    if (unit.isEmpty || unit == 'mixed') return n;
    return '$n $unit';
  }

  static String _productName(String id, QuarryRepository repo) {
    try {
      return repo.products.firstWhere((p) => p.id == id).name;
    } catch (_) {
      return id;
    }
  }
}
