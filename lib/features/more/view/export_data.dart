import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/utils/csv_writer.dart';
import '../../../core/utils/error_helper.dart';
import '../../../core/utils/toastification_helper.dart';
import '../../auth/controller/auth_scope.dart';
import '../../auth/model/permissions.dart';
import '../../loading/controller/quarry_repository.dart';
import '../../loading/controller/repository_scope.dart';
import '../utils/csv_exporter.dart';
import '../utils/export_tables.dart';
import '../widgets/export_progress_dialog.dart';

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

/// Superuser-only CSV export action from the More page.
Future<void> exportQuarryDataAsCsv(
  BuildContext context, {
  ExportEnvironment? environment,
}) async {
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
    for (final file in files) {
      try {
        if (await file.exists()) await file.delete();
      } catch (_) {}
    }
  }
}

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
  ['id', 'name', 'unit', 'default_rate', 'active', 'category', 'created_at'],
  [
    for (final p in repo.products)
      [
        p.id,
        p.name,
        p.unit.name,
        p.defaultRate,
        p.active,
        p.category?.name ?? '',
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
    'credit_limit',
    'notes',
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
        c.creditLimit,
        c.notes,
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
    'status',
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
        t.status.name,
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
