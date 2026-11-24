import 'dart:typed_data';

import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/material.dart';
import 'package:printing/printing.dart';

import '../../../core/widgets/by_id_loader.dart';
import '../../loading/controller/repository_provider.dart';
import '../../loading/model/load_entry.dart';
import '../controller/challan_pdf.dart';

/// Delivery challan preview with print and share (PDF) actions.
///
/// The load is read by id from the server ([ByIdLoader]); pass [initial] when
/// the caller already has the row (the one a save just created) so the
/// preview starts at once and the load is re-read straight away. Customer,
/// truck and product names come from the repository's masters.
class ChallanPage extends StatelessWidget {
  const ChallanPage({super.key, required this.loadId, this.initial});

  final String loadId;
  final LoadEntry? initial;

  @override
  Widget build(BuildContext context) {
    return ByIdLoader<LoadEntry>(
      title: 'Delivery Challan',
      notFoundMessage: 'This load no longer exists',
      initial: initial,
      fetch: (repo) => repo.fetchLoad(loadId),
      // The preview re-renders the PDF whenever it is rebuilt, so an unchanged
      // reload must not rebuild it.
      equals: (a, b) => mapEquals(a.toJson(), b.toJson()),
      builder: (context, load, handle) {
        final repo = RepositoryScope.of(context);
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
      },
    );
  }
}
