import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/utils/csv_writer.dart';
import '../../../core/utils/error_helper.dart';
import '../../../core/utils/toastification_helper.dart';
import '../../auth/controller/auth_scope.dart';
import '../../auth/model/permissions.dart';
import '../../loading/controller/quarry_controller.dart';
import '../../loading/controller/repository_provider.dart';
import '../controller/csv_exporter.dart';
import '../controller/export_tables.dart';
import 'export_progress_dialog.dart';

/// What an export needs from the device: somewhere to write its temporary
/// files, how to hand the finished files to the user, and how big a chunk is.
/// The defaults are the real thing; tests substitute their own.
class ExportEnvironment {
  const ExportEnvironment({
    required this.tempDirectory,
    required this.share,
    this.chunkSize = kExportChunkSize,
  });

  /// The real device: the app's temp directory and the system share sheet.
  factory ExportEnvironment.device() => ExportEnvironment(
    tempDirectory: getTemporaryDirectory,
    share: (files) => Share.shareXFiles(
      files.map((f) => XFile(f.path, mimeType: 'text/csv')).toList(),
      subject: 'Quarry data export',
    ),
  );

  final Future<Directory> Function() tempDirectory;
  final Future<void> Function(List<File> files) share;
  final int chunkSize;
}

/// Superuser-only "Export my data" action from the More page: writes one CSV
/// per collection to the temp directory, shares them all at once via
/// `share_plus`, then deletes the temp files regardless of how the share
/// sheet was dismissed.
///
/// Loads, payments and expenses grow with the business, so they are streamed:
/// read from the server a chunk at a time (keyset paged) and written to their
/// file as they arrive, behind a progress dialog with a Cancel button. The
/// small collections (products, customers, trucks, labour, salary payments)
/// still come from memory, one string each.
///
/// The files are shared only once every one of them is complete. A failure
/// (network, sign-in, disk) or a cancel deletes every partial file first; a
/// failure then shows ONE toast saying where it stopped, a cancel shows none.
///
/// Every column comes straight from this app's own domain models
/// (products/customers/trucks/loads/payments/expenses/labour/salary
/// payments) — none of them ever holds a password, a token, or any other
/// auth field, so there is nothing to scrub here beyond simply not writing
/// fields that aren't data (a bill photo's on-device file path is left out
/// for the same reason: not portable, not useful in a spreadsheet).
Future<void> exportQuarryDataAsCsv(
  BuildContext context, {
  ExportEnvironment? environment,
}) async {
  // The More page only offers this to a superuser. This is the second line of
  // defence if it is ever reached another way.
  if (!Permissions.fromSession(AuthScope.read(context).session).canWrite) {
    return;
  }

  final repo = RepositoryScope.read(context);
  final env = environment ?? ExportEnvironment.device();
  final navigator = Navigator.of(context, rootNavigator: true);

  final progress = ValueNotifier<ExportProgress>(
    const ExportProgress(label: 'data', rows: 0, countsRows: false),
  );
  final cancelling = ValueNotifier<bool>(false);
  final cancel = ExportCancelToken();

  var dialogOpen = true;
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    useRootNavigator: true,
    builder: (_) => ExportProgressDialog(
      progress: progress,
      cancelling: cancelling,
      onCancel: () {
        cancel.cancel();
        cancelling.value = true;
      },
    ),
  ).whenComplete(() => dialogOpen = false);

  var files = <File>[];
  Object? failure;
  var cancelled = false;
  try {
    final dir = await env.tempDirectory();
    files = await QuarryCsvExporter(
      repository: repo,
      directory: dir,
      steps: _exportSteps(repo),
      progress: progress,
      cancel: cancel,
      chunkSize: env.chunkSize,
    ).run();
  } on ExportCancelled {
    cancelled = true;
  } catch (error) {
    failure = error;
  }

  if (dialogOpen && navigator.mounted) navigator.pop();
  progress.dispose();
  cancelling.dispose();

  try {
    if (failure != null) {
      if (context.mounted) {
        ToastificationHelper.showError(
          context,
          failure is ExportFailure
              ? failure.message
              : 'Export failed: ${friendlyErrorMessage(failure)}. '
                    'Nothing was shared.',
        );
      }
      return;
    }
    if (cancelled || !context.mounted) return;
    await env.share(files);
  } catch (error) {
    if (context.mounted) {
      ToastificationHelper.showError(context, 'Could not export data: $error');
    }
  } finally {
    // Best-effort cleanup, whether the share sheet was completed, dismissed,
    // or never reached because writing the files itself failed — a leftover
    // temp file is never worth surfacing as a second error on top of
    // whatever the catch block above already showed.
    for (final file in files) {
      try {
        if (await file.exists()) await file.delete();
      } catch (_) {
        // Ignored — see above.
      }
    }
  }
}

/// The files of an export, in the order they are written and shared. Loads,
/// payments and expenses are streamed; the rest are built from memory.
List<ExportStep> _exportSteps(QuarryRepository repo) => [
  TextExportStep(
    fileName: 'products',
    label: 'products',
    build: () => _productsCsv(repo),
  ),
  TextExportStep(
    fileName: 'customers',
    label: 'customers',
    build: () => _customersCsv(repo),
  ),
  TextExportStep(
    fileName: 'trucks',
    label: 'trucks',
    build: () => _trucksCsv(repo),
  ),
  kLoadsExportStep,
  kPaymentsExportStep,
  kExpensesExportStep,
  TextExportStep(
    fileName: 'labour',
    label: 'labour',
    build: () => _labourCsv(repo),
  ),
  TextExportStep(
    fileName: 'salary_payments',
    label: 'salary payments',
    build: () => _salaryPaymentsCsv(repo),
  ),
];

String _productsCsv(QuarryRepository repo) => toCsv(
  ['id', 'name', 'unit', 'default_rate', 'active', 'created_at'],
  [
    for (final p in repo.products)
      [
        p.id,
        p.name,
        p.unit.name,
        p.defaultRate,
        p.active,
        p.createdAt.toIso8601String(),
      ],
  ],
);

String _customersCsv(QuarryRepository repo) => toCsv(
  [
    'id',
    'name',
    'phone',
    'address',
    'company',
    'gst_number',
    'opening_balance',
    'created_at',
  ],
  [
    for (final c in repo.customers)
      [
        c.id,
        c.name,
        c.phone,
        c.address,
        c.company,
        c.gstNumber,
        c.openingBalance,
        c.createdAt.toIso8601String(),
      ],
  ],
);

String _trucksCsv(QuarryRepository repo) => toCsv(
  [
    'id',
    'number',
    'owner_name',
    'driver_name',
    'driver_phone',
    'truck_type',
    'capacity',
    'created_at',
  ],
  [
    for (final t in repo.trucks)
      [
        t.id,
        t.number,
        t.ownerName,
        t.driverName,
        t.driverPhone,
        t.truckType,
        t.capacity,
        t.createdAt.toIso8601String(),
      ],
  ],
);

String _labourCsv(QuarryRepository repo) => toCsv(
  [
    'id',
    'name',
    'phone',
    'salary',
    'ot_hours',
    'ot_rate',
    'total_pay',
    'total_paid',
    'created_at',
  ],
  [
    for (final l in repo.labour)
      [
        l.id,
        l.name,
        l.phone,
        l.salary,
        l.otHours,
        l.otRate,
        l.totalPay,
        l.totalPaid,
        l.createdAt.toIso8601String(),
      ],
  ],
);

String _salaryPaymentsCsv(QuarryRepository repo) => toCsv(
  ['labour_id', 'labour_name', 'id', 'amount', 'paid_at', 'note'],
  [
    for (final l in repo.labour)
      for (final p in l.payments)
        [l.id, l.name, p.id, p.amount, p.paidAt.toIso8601String(), p.note],
  ],
);
