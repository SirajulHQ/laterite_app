import 'dart:convert';
import 'dart:io';

import 'package:quarry_manager/core/enums/enums.dart';
import 'package:quarry_manager/core/utils/csv_writer.dart';
import 'package:quarry_manager/features/expenses/model/expense.dart';
import 'package:quarry_manager/features/loading/model/load_entry.dart';
import 'package:quarry_manager/features/payments/model/payment.dart';

/// Sample rows exercising CSV edge cases (quotes, commas, newlines, nulls).

final fixtureLoads = <LoadEntry>[
  LoadEntry(
    id: 'load-3',
    customerId: 'c1',
    truckId: 't1',
    productId: 'p1',
    quantity: 12.5,
    unit: 'cubicFeet',
    rate: 80,
    totalAmount: 1000,
    paymentStatus: PaymentStatus.partial,
    paymentMethod: PaymentMethod.upi,
    paidAmount: 400.25,
    loadedAt: DateTime(2026, 4, 3, 9, 30),
    challanNumber: 'LQ-2026-0003, "rev"\nB',
  ),
  LoadEntry(
    id: 'load-2',
    customerId: 'c2',
    truckId: 't2',
    productId: 'p1',
    quantity: 1,
    unit: 'truckLoad',
    rate: 5000,
    totalAmount: 5000,
    paymentStatus: PaymentStatus.credit,
    paymentMethod: PaymentMethod.credit,
    loadedAt: DateTime(2026, 4, 2, 23, 50),
    challanNumber: 'LQ-2026-0002',
  ),
  LoadEntry(
    id: 'load-1',
    customerId: 'c1',
    truckId: 't1',
    productId: 'p2',
    quantity: 3,
    unit: 'tonnes',
    rate: 1200,
    totalAmount: 3600,
    paymentStatus: PaymentStatus.paid,
    paymentMethod: PaymentMethod.cash,
    paidAmount: 3600,
    loadedAt: DateTime(2026, 4, 1, 6),
    challanNumber: 'LQ-2026-0001',
  ),
];

final fixturePayments = <Payment>[
  Payment(
    id: 'pay-3',
    customerId: 'c1',
    loadId: 'load-3',
    receiptNumber: 'LQ-2026-R0003',
    amount: 400.25,
    method: PaymentMethod.upi,
    reference: 'UPI, ref "88213"',
    notes: 'first line\nsecond line, with comma',
    paidAt: DateTime.utc(2026, 4, 3, 9, 31),
  ),
  Payment(
    id: 'pay-2',
    customerId: 'c2',
    receiptNumber: 'LQ-2026-R0002',
    amount: 100,
    method: PaymentMethod.cash,
    paidAt: DateTime.utc(2026, 4, 2, 12),
  ),
  Payment(
    id: 'pay-1',
    customerId: 'c1',
    loadId: 'load-1',
    receiptNumber: 'LQ-2026-R0001',
    amount: 3600,
    method: PaymentMethod.cheque,
    reference: 'CHQ 0042',
    paidAt: DateTime.utc(2026, 4, 1, 6, 5),
  ),
];

final fixtureExpenses = <Expense>[
  // Salary, with overtime.
  Expense(
    id: 'exp-3',
    category: ExpenseCategory.salary,
    title: 'Ramesh Kumar',
    amount: 12300,
    hourlyRate: 120,
    otHours: 2.5,
    labourId: 'lab1',
    notes: 'April, incl. OT',
    spentAt: DateTime(2026, 4, 3, 18),
    createdAt: DateTime(2026, 4, 3, 18),
  ),
  // Padhaar: quantity and rate, both present.
  Expense(
    id: 'exp-2',
    category: ExpenseCategory.padhaar,
    title: 'Laterite blocks',
    amount: 1000,
    quantity: 5,
    rate: 200,
    spentAt: DateTime(2026, 4, 2, 11),
    createdAt: DateTime(2026, 4, 2, 11),
  ),
  // Fuel: comma, quotes and a newline; quantity and rate are null.
  Expense(
    id: 'exp-1',
    category: ExpenseCategory.fuel,
    title: 'Diesel, "premium"',
    amount: 750.5,
    notes: 'line one\nline two',
    truckId: 't1',
    spentAt: DateTime(2026, 4, 1, 8),
    createdAt: DateTime(2026, 4, 1, 8),
  ),
];

// ── Baseline headers from the previous exporter ──────────────────────────────

const oldLoadsHeaders = [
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
  'labour_ids',
  'labour_names',
  'dispatcher_name',
  'loaded_at',
];

String oldLoadsCsv(List<LoadEntry> loads) => toCsv(oldLoadsHeaders, [
  for (final l in loads)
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
      jsonEncode(l.labourAssignments.map((item) => item.id).toList()),
      jsonEncode(l.labourAssignments.map((item) => item.name).toList()),
      l.dispatcherName,
      l.loadedAt.toIso8601String(),
    ],
]);

const oldPaymentsHeaders = [
  'id',
  'customer_id',
  'load_id',
  'receipt_number',
  'amount',
  'method',
  'reference',
  'notes',
  'paid_at',
];

String oldPaymentsCsv(List<Payment> payments) => toCsv(oldPaymentsHeaders, [
  for (final p in payments)
    [
      p.id,
      p.customerId,
      p.loadId,
      p.receiptNumber,
      p.amount,
      p.method.name,
      p.reference,
      p.notes,
      p.paidAt.toIso8601String(),
    ],
]);

const oldExpensesHeaders = [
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
  // Added with 0047; appended so every earlier column keeps its place.
  'truck_id',
];

String oldExpensesCsv(List<Expense> expenses) => toCsv(oldExpensesHeaders, [
  for (final e in expenses)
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
      e.truckId,
    ],
]);

/// The file in [dir] whose name starts with [prefix] (`loads` finds
/// `loads_1234.csv`), or null.
File? exportedFile(Directory dir, String prefix) {
  for (final f in dir.listSync().whereType<File>()) {
    final name = f.uri.pathSegments.last;
    if (name.startsWith('${prefix}_') && name.endsWith('.csv')) return f;
  }
  return null;
}

/// The names of the files in [dir], sorted.
List<String> filesIn(Directory dir) =>
    dir
        .listSync()
        .map((e) => e.uri.pathSegments.where((s) => s.isNotEmpty).last)
        .toList()
      ..sort();
