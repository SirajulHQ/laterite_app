import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../../core/constants/app_constants.dart';
import '../../../core/enums/enums.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/pdf_fonts.dart';
import '../../customers/model/customer.dart';
import '../../loading/model/load_entry.dart';
import '../../trucks/model/truck.dart';

/// Builds a printable / shareable delivery challan PDF for a load.
class ChallanPdf {
  const ChallanPdf._();

  static Future<Uint8List> build({
    required LoadEntry load,
    Customer? customer,
    Truck? truck,
    String? quarryName,
    String? quarryAddress,
    String? quarryPhone,
    String? quarryGstin,
  }) async {
    final unit = MeasurementUnit.fromName(load.unit);
    final balance = load.totalAmount - load.paidAmount;
    final accent = PdfColor.fromInt(0xFF2B3036);
    final identityName = (quarryName ?? '').trim().isEmpty
        ? AppInfo.businessName
        : quarryName!.trim();

    final doc = pw.Document(theme: await PdfFonts.theme());

    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(28),
        build: (context) {
          return pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              // Header
              pw.Container(
                padding: const pw.EdgeInsets.only(bottom: 12),
                decoration: pw.BoxDecoration(
                  border: pw.Border(
                    bottom: pw.BorderSide(color: accent, width: 2),
                  ),
                ),
                child: pw.Row(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                  children: [
                    pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.Text(
                          identityName,
                          style: pw.TextStyle(
                            fontSize: 20,
                            fontWeight: pw.FontWeight.bold,
                            color: accent,
                          ),
                        ),
                        pw.SizedBox(height: 2),
                        if ((quarryAddress ?? '').trim().isNotEmpty)
                          pw.Text(
                            quarryAddress!.trim(),
                            style: const pw.TextStyle(fontSize: 10),
                          ),
                        if ((quarryGstin ?? '').trim().isNotEmpty ||
                            (quarryPhone ?? '').trim().isNotEmpty)
                          pw.Text(
                            [
                              if ((quarryGstin ?? '').trim().isNotEmpty)
                                'GSTIN: ${quarryGstin!.trim()}',
                              if ((quarryPhone ?? '').trim().isNotEmpty)
                                'Ph: ${quarryPhone!.trim()}',
                            ].join(' · '),
                            style: const pw.TextStyle(fontSize: 10),
                          ),
                      ],
                    ),
                    pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.end,
                      children: [
                        pw.Text(
                          'DELIVERY CHALLAN / WEIGH SLIP',
                          style: pw.TextStyle(
                            fontSize: 13,
                            fontWeight: pw.FontWeight.bold,
                          ),
                        ),
                        pw.SizedBox(height: 2),
                        pw.Text(
                          load.challanNumber,
                          style: const pw.TextStyle(fontSize: 11),
                        ),
                        pw.Text(
                          Fmt.quarryDate(load.loadedAt),
                          style: const pw.TextStyle(fontSize: 10),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              pw.SizedBox(height: 16),

              // Customer + truck
              pw.Row(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Expanded(
                    child: _panel('Billed To', [
                      customer?.name ?? '-',
                      if ((customer?.company ?? '').isNotEmpty)
                        customer!.company,
                      if ((customer?.phone ?? '').isNotEmpty) customer!.phone,
                      if ((customer?.address ?? '').isNotEmpty)
                        customer!.address,
                      if ((customer?.gstNumber ?? '').isNotEmpty)
                        'GST: ${customer!.gstNumber}',
                    ]),
                  ),
                  pw.SizedBox(width: 16),
                  pw.Expanded(
                    child: _panel('Transport', [
                      'Truck: ${truck?.number ?? '-'}',
                      if (load.driverName.isNotEmpty)
                        'Driver: ${load.driverName}',
                      if (load.driverPhone.isNotEmpty)
                        'Phone: ${load.driverPhone}',
                    ]),
                  ),
                ],
              ),
              pw.SizedBox(height: 16),

              // Line item table
              pw.Table(
                border: pw.TableBorder.all(
                  color: PdfColors.grey400,
                  width: 0.5,
                ),
                columnWidths: {
                  0: const pw.FlexColumnWidth(4),
                  1: const pw.FlexColumnWidth(2),
                  2: const pw.FlexColumnWidth(2),
                  3: const pw.FlexColumnWidth(2.5),
                },
                children: [
                  pw.TableRow(
                    decoration: pw.BoxDecoration(color: accent),
                    children: [
                      _cell('Material', header: true),
                      _cell(
                        'Quantity',
                        header: true,
                        align: pw.TextAlign.right,
                      ),
                      _cell('Rate', header: true, align: pw.TextAlign.right),
                      _cell('Amount', header: true, align: pw.TextAlign.right),
                    ],
                  ),
                  pw.TableRow(
                    children: [
                      // The name frozen on the load, so a reprint of an old
                      // challan never changes with the product's name.
                      _cell(load.productName.isEmpty ? '-' : load.productName),
                      _cell(
                        '${Fmt.qty(load.quantity)} ${_quantityUnit(unit)}',
                        align: pw.TextAlign.right,
                      ),
                      _cell(Fmt.money(load.rate), align: pw.TextAlign.right),
                      _cell(
                        Fmt.money(load.totalAmount),
                        align: pw.TextAlign.right,
                      ),
                    ],
                  ),
                ],
              ),
              pw.SizedBox(height: 12),

              // Totals
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.end,
                children: [
                  pw.SizedBox(
                    width: 220,
                    child: pw.Column(
                      children: [
                        _totalRow(
                          'Total',
                          Fmt.money(load.totalAmount),
                          bold: true,
                        ),
                        _totalRow('Paid', Fmt.money(load.paidAmount)),
                        _totalRow('Balance', Fmt.money(balance), bold: true),
                        _totalRow('Status', load.paymentStatus.label),
                        _totalRow('Method', load.paymentMethod.label),
                      ],
                    ),
                  ),
                ],
              ),

              if (load.notes.isNotEmpty) ...[
                pw.SizedBox(height: 12),
                pw.Text(
                  'Notes: ${load.notes}',
                  style: const pw.TextStyle(fontSize: 10),
                ),
              ],

              pw.Spacer(),
              pw.Divider(color: PdfColors.grey400),
              pw.Row(
                children: [
                  pw.Expanded(
                    child: _panel('Dispatcher Sign', [
                      load.dispatcherName.isEmpty
                          ? '________________'
                          : load.dispatcherName,
                    ]),
                  ),
                  pw.SizedBox(width: 16),
                  pw.Expanded(
                    child: _panel('Driver / Receiver', [
                      load.driverName.isEmpty
                          ? '________________'
                          : load.driverName,
                    ]),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );

    return doc.save();
  }

  static String _quantityUnit(MeasurementUnit unit) => switch (unit) {
    MeasurementUnit.tonnes => 't',
    MeasurementUnit.truckLoad => 'loads',
    _ => unit.shortLabel,
  };

  static pw.Widget _panel(String title, List<String> lines) {
    return pw.Container(
      padding: const pw.EdgeInsets.all(10),
      decoration: pw.BoxDecoration(
        color: PdfColors.grey100,
        borderRadius: pw.BorderRadius.circular(6),
      ),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Text(
            title.toUpperCase(),
            style: pw.TextStyle(
              fontSize: 9,
              fontWeight: pw.FontWeight.bold,
              color: PdfColors.grey700,
            ),
          ),
          pw.SizedBox(height: 4),
          ...lines.map(
            (l) => pw.Text(l, style: const pw.TextStyle(fontSize: 10.5)),
          ),
        ],
      ),
    );
  }

  static pw.Widget _cell(
    String text, {
    bool header = false,
    pw.TextAlign align = pw.TextAlign.left,
  }) {
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      child: pw.Text(
        text,
        textAlign: align,
        style: pw.TextStyle(
          fontSize: 10.5,
          fontWeight: header ? pw.FontWeight.bold : pw.FontWeight.normal,
          color: header ? PdfColors.white : PdfColors.black,
        ),
      ),
    );
  }

  static pw.Widget _totalRow(String label, String value, {bool bold = false}) {
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 2),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [
          pw.Text(
            label,
            style: pw.TextStyle(
              fontSize: 10.5,
              fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
            ),
          ),
          pw.Text(
            value,
            style: pw.TextStyle(
              fontSize: 10.5,
              fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
            ),
          ),
        ],
      ),
    );
  }
}
