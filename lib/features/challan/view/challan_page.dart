import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';

import '../../../core/apptheme/apptheme.dart';
import '../../../core/constants/app_constants.dart';
import '../../../core/enums/enums.dart';
import '../../../core/utils/dimensions.dart';
import '../../../core/utils/formatters.dart';
import '../../../core/utils/toastification_helper.dart';
import '../../../core/widgets/slate_app_bar.dart';
import '../../../core/widgets/by_id_loader.dart';
import '../../auth/controller/auth_scope.dart';
import '../../customers/model/customer.dart';
import '../../loading/controller/repository_scope.dart';
import '../../loading/model/load_entry.dart';
import '../../trucks/model/truck.dart';
import '../utils/challan_pdf.dart';

/// Builds the printable PDF for a load.
typedef ChallanPdfBuilder =
    Future<Uint8List> Function({
      required LoadEntry load,
      Customer? customer,
      Truck? truck,
      String? quarryName,
      String? quarryAddress,
      String? quarryPhone,
      String? quarryGstin,
    });

/// Native Delivery Challan / Weigh Slip with PDF share and print actions.
class ChallanPage extends StatelessWidget {
  const ChallanPage({
    super.key,
    required this.loadId,
    this.initial,
    this.pdfBuilder = ChallanPdf.build,
  });

  final String loadId;
  final LoadEntry? initial;
  final ChallanPdfBuilder pdfBuilder;

  @override
  Widget build(BuildContext context) {
    return ByIdLoader<LoadEntry>(
      title: 'Delivery Challan',
      notFoundMessage: 'This load no longer exists',
      initial: initial,
      fetch: (repo) => repo.fetchLoad(loadId),
      equals: (a, b) => mapEquals(a.toJson(), b.toJson()),
      appBarBuilder: (context, title) => SlateAppBar(
        title: title,
        toolbarHeight: context.dimensions.touchHeight(56),
      ),
      builder: (context, load, handle) {
        final repo = RepositoryScope.of(context);
        final session = AuthScope.of(context).session;
        return _ChallanContent(
          load: load,
          customer: repo.customerById(load.customerId),
          truck: repo.truckById(load.truckId),
          quarryName: session?.quarryName ?? '',
          quarryAddress: session?.quarryAddress ?? '',
          quarryPhone: session?.quarryPhone ?? '',
          quarryGstin: session?.quarryGstin ?? '',
          pdfBuilder: pdfBuilder,
          onRefresh: handle.refresh,
        );
      },
    );
  }
}

class _ChallanContent extends StatefulWidget {
  const _ChallanContent({
    required this.load,
    required this.customer,
    required this.truck,
    required this.quarryName,
    required this.quarryAddress,
    required this.quarryPhone,
    required this.quarryGstin,
    required this.pdfBuilder,
    required this.onRefresh,
  });

  final LoadEntry load;
  final Customer? customer;
  final Truck? truck;
  final String quarryName;
  final String quarryAddress;
  final String quarryPhone;
  final String quarryGstin;
  final ChallanPdfBuilder pdfBuilder;
  final Future<void> Function() onRefresh;

  @override
  State<_ChallanContent> createState() => _ChallanContentState();
}

class _ChallanContentState extends State<_ChallanContent> {
  late Future<Uint8List> _pdf;

  @override
  void initState() {
    super.initState();
    _pdf = _buildPdf();
  }

  @override
  void didUpdateWidget(covariant _ChallanContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!mapEquals(oldWidget.load.toJson(), widget.load.toJson()) ||
        oldWidget.customer != widget.customer ||
        oldWidget.truck != widget.truck ||
        oldWidget.quarryName != widget.quarryName ||
        oldWidget.quarryAddress != widget.quarryAddress ||
        oldWidget.quarryPhone != widget.quarryPhone ||
        oldWidget.quarryGstin != widget.quarryGstin ||
        oldWidget.pdfBuilder != widget.pdfBuilder) {
      _pdf = _buildPdf();
    }
  }

  Future<Uint8List> _buildPdf() => widget.pdfBuilder(
    load: widget.load,
    customer: widget.customer,
    truck: widget.truck,
    quarryName: widget.quarryName,
    quarryAddress: widget.quarryAddress,
    quarryPhone: widget.quarryPhone,
    quarryGstin: widget.quarryGstin,
  );

  String get _filename => '${widget.load.challanNumber}.pdf';

  Future<void> _share() async {
    try {
      await Printing.sharePdf(bytes: await _pdf, filename: _filename);
    } catch (error) {
      if (mounted) {
        ToastificationHelper.showError(context, 'Could not share the challan.');
      }
    }
  }

  Future<void> _print() async {
    try {
      final bytes = await _pdf;
      await Printing.layoutPdf(
        name: _filename,
        onLayout: (PdfPageFormat _) async => bytes,
      );
    } catch (error) {
      if (mounted) {
        ToastificationHelper.showError(context, 'Could not print the challan.');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final dimensions = context.dimensions;
    final colors = context.colors;
    final load = widget.load;
    final unit = MeasurementUnit.fromName(load.unit);
    final balance = (load.totalAmount - load.paidAmount).clamp(
      0,
      double.infinity,
    );
    final quarryName = widget.quarryName.trim();

    return Scaffold(
      backgroundColor: colors.background,
      appBar: SlateAppBar(
        title: 'Delivery Challan',
        toolbarHeight: dimensions.touchHeight(56),
        actions: [
          Padding(
            padding: EdgeInsets.only(right: dimensions.width(16)),
            child: Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: dimensions.width(120)),
                child: Text(
                  _challanLabel(load.challanNumber),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: AppColors.accent,
                    fontSize: dimensions.font(14),
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: widget.onRefresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: dimensions.insets(left: 16, top: 17, right: 16, bottom: 24),
          children: [
            Container(
              key: const ValueKey('challan-document'),
              padding: dimensions.insets(
                left: 18,
                top: 16,
                right: 18,
                bottom: 18,
              ),
              decoration: BoxDecoration(
                color: colors.card,
                borderRadius: BorderRadius.circular(dimensions.scale(12)),
                border: Border.all(color: colors.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'DELIVERY CHALLAN / WEIGH SLIP',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: colors.textSecondary,
                      fontSize: dimensions.font(12),
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.35,
                    ),
                  ),
                  SizedBox(height: dimensions.height(6)),
                  Text(
                    quarryName.isEmpty ? AppInfo.businessName : quarryName,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: colors.textPrimary,
                      fontSize: dimensions.font(20),
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  if (widget.quarryAddress.isNotEmpty) ...[
                    SizedBox(height: dimensions.height(3)),
                    Text(
                      widget.quarryAddress,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: colors.textSecondary,
                        fontSize: dimensions.font(13.5),
                      ),
                    ),
                  ],
                  if (widget.quarryPhone.isNotEmpty ||
                      widget.quarryGstin.isNotEmpty) ...[
                    SizedBox(height: dimensions.height(3)),
                    Text(
                      [
                        if (widget.quarryGstin.isNotEmpty)
                          'GSTIN: ${widget.quarryGstin}',
                        if (widget.quarryPhone.isNotEmpty)
                          'Ph: ${widget.quarryPhone}',
                      ].join(' · '),
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: colors.textSecondary,
                        fontSize: dimensions.font(12.5),
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                  SizedBox(height: dimensions.height(13)),
                  const _DashedDivider(),
                  SizedBox(height: dimensions.height(12)),
                  _twoColumns(
                    context,
                    left: _DocumentValue(
                      label: 'Challan No.',
                      value: _challanLabel(load.challanNumber),
                      bold: true,
                      large: true,
                    ),
                    right: _DocumentValue(
                      label: 'Date & Time',
                      value: Fmt.istDateTime(load.loadedAt),
                      alignRight: true,
                    ),
                  ),
                  SizedBox(height: dimensions.height(16)),
                  _twoColumns(
                    context,
                    left: _DocumentValue(
                      label: 'Customer',
                      value: widget.customer?.name ?? '—',
                      bold: true,
                    ),
                    right: _DocumentValue(
                      label: 'Truck No.',
                      value: widget.truck?.number ?? '—',
                      bold: true,
                      alignRight: true,
                    ),
                  ),
                  SizedBox(height: dimensions.height(13)),
                  const _DashedDivider(),
                  SizedBox(height: dimensions.height(12)),
                  _materialTable(context, load, unit),
                  SizedBox(height: dimensions.height(12)),
                  const _DashedDivider(),
                  SizedBox(height: dimensions.height(12)),
                  _totalRow(
                    context,
                    label: 'Total Amount',
                    value: Fmt.money(load.totalAmount),
                    bold: true,
                  ),
                  SizedBox(height: dimensions.height(7)),
                  _totalRow(
                    context,
                    label: load.paidAmount > 0.5
                        ? 'Paid (${load.paymentMethod.label})'
                        : 'Paid',
                    value: Fmt.money(load.paidAmount),
                    valueColor: AppColors.success,
                  ),
                  SizedBox(height: dimensions.height(7)),
                  _totalRow(
                    context,
                    label: 'Balance Due',
                    value: Fmt.money(balance),
                    valueColor: balance > 0.5
                        ? AppColors.error
                        : AppColors.success,
                  ),
                  if (load.notes.isNotEmpty) ...[
                    SizedBox(height: dimensions.height(12)),
                    const _DashedDivider(),
                    SizedBox(height: dimensions.height(10)),
                    _DocumentValue(label: 'Notes', value: load.notes),
                  ],
                  SizedBox(height: dimensions.height(13)),
                  const _DashedDivider(),
                  SizedBox(height: dimensions.height(15)),
                  Row(
                    children: [
                      Expanded(
                        child: _signatureBox(
                          context,
                          label: 'Dispatcher Sign',
                          value: load.dispatcherName.isEmpty
                              ? '________________'
                              : load.dispatcherName,
                        ),
                      ),
                      SizedBox(width: dimensions.width(12)),
                      Expanded(
                        child: _signatureBox(
                          context,
                          label: 'Driver / Receiver',
                          value: load.driverName.isEmpty
                              ? '________________'
                              : load.driverName,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: Container(
        color: colors.background,
        padding: dimensions.insets(left: 16, top: 12, right: 16, bottom: 12),
        child: SafeArea(
          top: false,
          child: Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: dimensions.touchHeight(50),
                  child: OutlinedButton.icon(
                    onPressed: _share,
                    icon: Icon(
                      Icons.share_outlined,
                      size: dimensions.scale(19),
                    ),
                    label: const Text('Share PDF'),
                  ),
                ),
              ),
              SizedBox(width: dimensions.width(12)),
              Expanded(
                child: SizedBox(
                  height: dimensions.touchHeight(50),
                  child: ElevatedButton.icon(
                    onPressed: _print,
                    icon: Icon(
                      Icons.print_outlined,
                      size: dimensions.scale(19),
                    ),
                    label: const Text('Print'),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _twoColumns(
    BuildContext context, {
    required Widget left,
    required Widget right,
  }) {
    final dimensions = context.dimensions;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: left),
        SizedBox(width: dimensions.width(14)),
        Expanded(child: right),
      ],
    );
  }

  Widget _materialTable(
    BuildContext context,
    LoadEntry load,
    MeasurementUnit unit,
  ) {
    final dimensions = context.dimensions;
    final colors = context.colors;
    Widget column(
      String label,
      String value, {
      int flex = 1,
      bool bold = false,
    }) {
      return Expanded(
        flex: flex,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: TextStyle(
                color: colors.textSecondary,
                fontSize: dimensions.font(11.5),
                fontWeight: FontWeight.w700,
              ),
            ),
            SizedBox(height: dimensions.height(7)),
            Text(
              value,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: colors.textPrimary,
                fontSize: dimensions.font(13.5),
                fontWeight: bold ? FontWeight.w800 : FontWeight.w500,
              ),
            ),
          ],
        ),
      );
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        column('Material', load.productName, flex: 3),
        SizedBox(width: dimensions.width(8)),
        column(
          'Qty',
          '${Fmt.qty(load.quantity)} ${_quantityUnit(unit)}',
          flex: 2,
        ),
        SizedBox(width: dimensions.width(8)),
        column('Rate', Fmt.money(load.rate), flex: 2),
        SizedBox(width: dimensions.width(8)),
        column('Amount', Fmt.money(load.totalAmount), flex: 2, bold: true),
      ],
    );
  }

  Widget _totalRow(
    BuildContext context, {
    required String label,
    required String value,
    bool bold = false,
    Color? valueColor,
  }) {
    final dimensions = context.dimensions;
    final colors = context.colors;
    return Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: TextStyle(
              color: colors.textSecondary,
              fontSize: dimensions.font(bold ? 16 : 14.5),
              fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
            ),
          ),
        ),
        Flexible(
          child: Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.right,
            style: TextStyle(
              color: valueColor ?? colors.textPrimary,
              fontSize: dimensions.font(bold ? 18 : 15),
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
      ],
    );
  }

  Widget _signatureBox(
    BuildContext context, {
    required String label,
    required String value,
  }) {
    final dimensions = context.dimensions;
    final colors = context.colors;
    return Container(
      constraints: BoxConstraints(minHeight: dimensions.height(72)),
      padding: dimensions.insets(left: 13, top: 11, right: 13, bottom: 11),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(dimensions.scale(8)),
        border: Border.all(color: colors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              color: colors.textSecondary,
              fontSize: dimensions.font(11.5),
              fontWeight: FontWeight.w700,
            ),
          ),
          SizedBox(height: dimensions.height(12)),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: colors.textSecondary,
              fontSize: dimensions.font(13.5),
            ),
          ),
        ],
      ),
    );
  }

  static String _challanLabel(String value) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) return '#—';
    return trimmed.startsWith('#') ? trimmed : '#$trimmed';
  }

  static String _quantityUnit(MeasurementUnit unit) => switch (unit) {
    MeasurementUnit.tonnes => 't',
    MeasurementUnit.truckLoad => 'loads',
    _ => unit.shortLabel,
  };
}

class _DocumentValue extends StatelessWidget {
  const _DocumentValue({
    required this.label,
    required this.value,
    this.bold = false,
    this.large = false,
    this.alignRight = false,
  });

  final String label;
  final String value;
  final bool bold;
  final bool large;
  final bool alignRight;

  @override
  Widget build(BuildContext context) {
    final dimensions = context.dimensions;
    final colors = context.colors;
    final alignment = alignRight
        ? CrossAxisAlignment.end
        : CrossAxisAlignment.start;
    return Column(
      crossAxisAlignment: alignment,
      children: [
        Text(
          label,
          textAlign: alignRight ? TextAlign.right : TextAlign.left,
          style: TextStyle(
            color: colors.textSecondary,
            fontSize: dimensions.font(11.5),
            fontWeight: FontWeight.w700,
          ),
        ),
        SizedBox(height: dimensions.height(6)),
        Text(
          value,
          maxLines: large ? 1 : 3,
          overflow: TextOverflow.ellipsis,
          textAlign: alignRight ? TextAlign.right : TextAlign.left,
          style: TextStyle(
            color: colors.textPrimary,
            fontSize: dimensions.font(large ? 18 : 14.5),
            fontWeight: bold ? FontWeight.w800 : FontWeight.w500,
          ),
        ),
      ],
    );
  }
}

class _DashedDivider extends StatelessWidget {
  const _DashedDivider();

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      height: 1,
      child: CustomPaint(
        painter: _DashedDividerPainter(color: context.colors.border),
      ),
    );
  }
}

class _DashedDividerPainter extends CustomPainter {
  const _DashedDividerPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1;
    const dash = 4.0;
    const gap = 3.0;
    for (double x = 0; x < size.width; x += dash + gap) {
      canvas.drawLine(
        Offset(x, 0),
        Offset((x + dash).clamp(0, size.width), 0),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _DashedDividerPainter oldDelegate) =>
      oldDelegate.color != color;
}
