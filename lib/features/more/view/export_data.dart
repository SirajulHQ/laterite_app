import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/utils/csv_writer.dart';
import '../../../core/utils/toastification_helper.dart';
import '../../loading/controller/quarry_controller.dart';
import '../../loading/controller/repository_provider.dart';

/// Superuser-only "Export my data" action from the More page: writes one CSV
/// per collection to the temp directory, shares them all at once via
/// `share_plus`, then deletes the temp files regardless of how the share
/// sheet was dismissed.
///
/// Every column comes straight from this app's own domain models
/// (products/customers/trucks/loads/payments/expenses/labour/salary
/// payments) — none of them ever holds a password, a token, or any other
/// auth field, so there is nothing to scrub here beyond simply not writing
/// fields that aren't data (a bill photo's on-device file path is left out
/// for the same reason: not portable, not useful in a spreadsheet).
Future<void> exportQuarryDataAsCsv(BuildContext context) async {
  final repo = RepositoryScope.read(context);
  final files = <File>[];
  try {
    final dir = await getTemporaryDirectory();
    final stamp = DateTime.now().millisecondsSinceEpoch;

    for (final entry in _buildCsvFiles(repo).entries) {
      final file = File('${dir.path}/${entry.key}_$stamp.csv');
      await file.writeAsString(entry.value);
      files.add(file);
    }

    if (!context.mounted) return;
    await Share.shareXFiles(
      files.map((f) => XFile(f.path, mimeType: 'text/csv')).toList(),
      subject: 'Quarry data export',
    );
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

/// One CSV string per collection, keyed by the file's base name.
Map<String, String> _buildCsvFiles(QuarryRepository repo) {
  return {
    'products': toCsv(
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
    ),
    'customers': toCsv(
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
    ),
    'trucks': toCsv(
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
    ),
    'loads': toCsv(
      [
        'id',
        'challan_number',
        'customer_id',
        'truck_id',
        'product_id',
        'quantity',
        'unit',
        'rate',
        'total_amount',
        'payment_status',
        'payment_method',
        'paid_amount',
        'loaded_at',
      ],
      [
        for (final l in repo.loads)
          [
            l.id,
            l.challanNumber,
            l.customerId,
            l.truckId,
            l.productId,
            l.quantity,
            l.unit,
            l.rate,
            l.totalAmount,
            l.paymentStatus.name,
            l.paymentMethod.name,
            l.paidAmount,
            l.loadedAt.toIso8601String(),
          ],
      ],
    ),
    'payments': toCsv(
      [
        'id',
        'customer_id',
        'load_id',
        'amount',
        'method',
        'reference',
        'notes',
        'paid_at',
      ],
      [
        for (final p in repo.payments)
          [
            p.id,
            p.customerId,
            p.loadId,
            p.amount,
            p.method.name,
            p.reference,
            p.notes,
            p.paidAt.toIso8601String(),
          ],
      ],
    ),
    'expenses': toCsv(
      [
        'id',
        'category',
        'title',
        'amount',
        'hours',
        'hourly_rate',
        'notes',
        'spent_at',
        'labour_id',
        'ot_hours',
        'quantity',
        'rate',
      ],
      [
        for (final e in repo.expenses)
          [
            e.id,
            e.category.name,
            e.title,
            e.amount,
            e.hours,
            e.hourlyRate,
            e.notes,
            e.spentAt.toIso8601String(),
            e.labourId,
            e.otHours,
            e.quantity ?? '',
            e.rate ?? '',
          ],
      ],
    ),
    'labour': toCsv(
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
    ),
    'salary_payments': toCsv(
      ['labour_id', 'labour_name', 'id', 'amount', 'paid_at', 'note'],
      [
        for (final l in repo.labour)
          for (final p in l.payments)
            [l.id, l.name, p.id, p.amount, p.paidAt.toIso8601String(), p.note],
      ],
    ),
  };
}
