import 'dart:typed_data';

import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/material.dart';
import 'package:printing/printing.dart';

import '../../../core/widgets/by_id_loader.dart';
import '../../customers/model/customer.dart';
import '../../loading/controller/repository_provider.dart';
import '../../loading/model/load_entry.dart';
import '../../trucks/model/truck.dart';
import '../controller/challan_pdf.dart';

/// Builds the challan PDF for a load. [ChallanPdf.build] in the app.
typedef ChallanPdfBuilder =
    Future<Uint8List> Function({
      required LoadEntry load,
      Customer? customer,
      Truck? truck,
    });

/// Delivery challan preview with print and share (PDF) actions.
///
/// Everything printed about the product comes from the load itself (its
/// frozen name, unit and rate), never from the live product list, so an old
/// challan reprints exactly as it was issued.
class ChallanPage extends StatelessWidget {
  const ChallanPage({
    super.key,
    required this.loadId,
    this.initial,
    this.pdfBuilder = ChallanPdf.build,
  });

  final String loadId;
  final LoadEntry? initial;

  /// Replaced in tests to see what the challan is built from.
  final ChallanPdfBuilder pdfBuilder;

  @override
  Widget build(BuildContext context) {
    return ByIdLoader<LoadEntry>(
      title: 'Delivery Challan',
      notFoundMessage: 'This load no longer exists',
      initial: initial,
      fetch: (repo) => repo.fetchLoad(loadId),
      equals: (a, b) => mapEquals(a.toJson(), b.toJson()),
      builder: (context, load, handle) {
        final repo = RepositoryScope.of(context);
        final customer = repo.customerById(load.customerId);
        final truck = repo.truckById(load.truckId);

        Future<Uint8List> buildPdf() =>
            pdfBuilder(load: load, customer: customer, truck: truck);

        return Scaffold(
          appBar: AppBar(
            title: const Text('Delivery Challan'),
            actions: [
              IconButton(
                tooltip: 'Share',
                icon: const Icon(Icons.share),
                onPressed: () async {
                  final bytes = await buildPdf();
                  await Printing.sharePdf(
                    bytes: bytes,
                    filename: '${load.challanNumber}.pdf',
                  );
                },
              ),
            ],
          ),
          body: PdfPreview(
            build: (format) => buildPdf(),
            canChangePageFormat: false,
            canChangeOrientation: false,
            canDebug: false,
            pdfFileName: '${load.challanNumber}.pdf',
          ),
        );
      },
    );
  }
}
