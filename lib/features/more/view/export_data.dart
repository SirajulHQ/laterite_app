import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/utils/error_helper.dart';
import '../../../core/utils/toastification_helper.dart';
import '../../loading/controller/repository_scope.dart';
import '../utils/csv_exporter.dart';
import '../utils/export_tables.dart';
import '../widgets/export_progress_dialog.dart';

/// Triggers the full-data CSV export: loads, payments, expenses.
///
/// Shows a progress dialog with a Cancel button while the export runs.
/// Shares the resulting files via the OS share sheet on success.
/// Shows a toast on failure or if the export pipeline returns nothing.
///
/// Guard: caller must ensure the user has write access before calling this.
Future<void> exportQuarryDataAsCsv(BuildContext context) async {
  final repo = RepositoryScope.read(context);

  final progress = ValueNotifier<ExportProgress>(
    const ExportProgress(label: 'loads', rows: 0, countsRows: true),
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

  List<File> files = [];
  Object? failure;
  var cancelled = false;

  try {
    final dir = await getTemporaryDirectory();
    files = await QuarryCsvExporter(
      repository: repo,
      directory: dir,
      steps: [kLoadsExportStep, kPaymentsExportStep, kExpensesExportStep],
      progress: progress,
      cancel: cancel,
    ).run();
  } on ExportCancelled {
    cancelled = true;
  } on ExportFailure catch (e) {
    failure = e;
  } catch (error) {
    failure = error;
  }

  // Close the dialog before doing anything with context.
  if (dialogOpen && context.mounted) {
    Navigator.of(context, rootNavigator: true).pop();
  }
  progress.dispose();
  cancelling.dispose();

  if (!context.mounted) return;

  if (cancelled) return;

  if (failure != null) {
    final msg = failure is ExportFailure
        ? failure.message
        : 'Export failed: ${friendlyErrorMessage(failure)}';
    ToastificationHelper.showError(context, msg);
    return;
  }

  if (files.isEmpty) {
    ToastificationHelper.showError(context, 'Nothing to export.');
    return;
  }

  await Share.shareXFiles(
    files.map((f) => XFile(f.path, mimeType: 'text/csv')).toList(),
    subject: 'Quarry data export',
  );
}
