import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:printing/printing.dart';

import '../../loading/controllers/repository_provider.dart';
import '../controllers/challan_pdf.dart';

/// Delivery challan preview with print and share (PDF) actions.
class ChallanPage extends StatelessWidget {
  const ChallanPage({super.key, required this.loadId});

  final String loadId;

  @override
  Widget build(BuildContext context) {
    final repo = RepositoryScope.of(context);
    final load = repo.loadById(loadId);
    if (load == null) {
      return const Scaffold(body: Center(child: Text('Load not found')));
    }

    final customer = repo.customerById(load.customerId);
    final truck = repo.truckById(load.truckId);
    final product = repo.productById(load.productId);

    Future<Uint8List> buildPdf() => ChallanPdf.build(
      load: load,
      customer: customer,
      truck: truck,
      product: product,
    );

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
  }
}
