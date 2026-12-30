import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:quarry_manager/core/data/local_data_source.dart';
import 'package:quarry_manager/core/data/local_store.dart';
import 'package:quarry_manager/core/enums/enums.dart';
import 'package:quarry_manager/core/utils/formatters.dart';
import 'package:quarry_manager/features/loading/controller/quarry_repository.dart';
import 'package:quarry_manager/features/payments/model/payment.dart';
import 'package:quarry_manager/features/sales/view/load_detail_page.dart';

import '../../helpers/detail_host.dart';
import '../../helpers/load_seed.dart';

class _LoadPaymentHistoryDataSource extends LocalDataSource {
  _LoadPaymentHistoryDataSource(super.store);

  final calls = <({String loadId, int offset, int limit})>[];
  final failuresRemaining = <int, int>{};

  @override
  Future<List<Map<String, dynamic>>> readLoadPaymentsPage({
    required String loadId,
    required int offset,
    required int limit,
  }) async {
    calls.add((loadId: loadId, offset: offset, limit: limit));
    final failures = failuresRemaining[offset] ?? 0;
    if (failures > 0) {
      failuresRemaining[offset] = failures - 1;
      throw StateError('payment page $offset unavailable');
    }
    return super.readLoadPaymentsPage(
      loadId: loadId,
      offset: offset,
      limit: limit,
    );
  }
}

Future<(QuarryRepository, _LoadPaymentHistoryDataSource, String)> _seeded({
  int paymentCount = 0,
}) async {
  SharedPreferences.setMockInitialValues({});
  final dataSource = _LoadPaymentHistoryDataSource(await LocalStore.create());
  final repository = QuarryRepository(dataSource, canWrite: true);
  await repository.init();
  await seedMasters(repository);
  final load = (await seedTruckLoads(
    repository,
    count: 1,
    base: 100000,
  )).single;

  for (var index = 0; index < paymentCount; index++) {
    await dataSource.recordPayment(
      Payment(
        id: 'payment-$index',
        customerId: 'c1',
        loadId: load.id,
        amount: 100 + index.toDouble(),
        method: index == paymentCount - 1
            ? PaymentMethod.upi
            : PaymentMethod.cash,
        reference: index == paymentCount - 1 ? 'R-$index' : '',
        notes: index == paymentCount - 1
            ? 'Final instalment'
            : 'Payment $index',
        paidAt: DateTime(2026, 4, 1).add(Duration(hours: index)),
      ).toJson(),
    );
  }

  return (repository, dataSource, load.id);
}

Future<void> _openHistory(
  WidgetTester tester,
  QuarryRepository repository,
  String loadId,
) async {
  await pumpOpened(tester, repository, LoadDetailPage(loadId: loadId));
  await tester.pumpAndSettle();
  await tester.scrollUntilVisible(
    find.text('Payment History'),
    400,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pump();
}

Future<void> _scrollTo(WidgetTester tester, Finder target) async {
  await tester.scrollUntilVisible(
    target,
    400,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pump();
}

void main() {
  testWidgets('renders the first page and appends the final page', (
    tester,
  ) async {
    final (repository, dataSource, loadId) = await _seeded(paymentCount: 22);

    await _openHistory(tester, repository, loadId);

    final newestAt = DateTime(2026, 4, 1).add(const Duration(hours: 21));
    expect(find.text('Final instalment'), findsOneWidget);
    final receiptYear = DateTime.now().year;
    expect(
      find.text(
        '${Fmt.date(newestAt)} · UPI · '
        'Receipt #LQ-$receiptYear-R0022 · Ref #R-21',
      ),
      findsOneWidget,
    );
    expect(find.text('+ ${Fmt.money(121)}'), findsOneWidget);
    expect(find.text('Payment 0'), findsNothing);
    expect(find.widgetWithText(TextButton, 'Load more'), findsOneWidget);
    expect(dataSource.calls, [(loadId: loadId, offset: 0, limit: 20)]);

    final loadMore = find.widgetWithText(TextButton, 'Load more');
    await _scrollTo(tester, loadMore);
    await tester.tap(loadMore);
    await tester.pumpAndSettle();

    expect(find.text('Payment 1'), findsOneWidget);
    expect(find.text('Payment 0'), findsOneWidget);
    expect(find.widgetWithText(TextButton, 'Load more'), findsNothing);
    expect(dataSource.calls, [
      (loadId: loadId, offset: 0, limit: 20),
      (loadId: loadId, offset: 20, limit: 20),
    ]);
  });

  testWidgets('shows an empty state for a load with no payments', (
    tester,
  ) async {
    final (repository, dataSource, loadId) = await _seeded();

    await _openHistory(tester, repository, loadId);

    expect(find.text('No payments recorded'), findsOneWidget);
    expect(find.widgetWithText(TextButton, 'Load more'), findsNothing);
    expect(dataSource.calls, [(loadId: loadId, offset: 0, limit: 20)]);
  });

  testWidgets('first-page error retries and recovers', (tester) async {
    final (repository, dataSource, loadId) = await _seeded(paymentCount: 1);
    dataSource.failuresRemaining[0] = 1;

    await _openHistory(tester, repository, loadId);

    expect(find.text('Could not load payments'), findsOneWidget);
    expect(find.text('Final instalment'), findsNothing);
    final retry = find.widgetWithText(TextButton, 'Retry');
    await _scrollTo(tester, retry);
    await tester.tap(retry);
    await tester.pumpAndSettle();

    expect(find.text('Could not load payments'), findsNothing);
    expect(find.text('Final instalment'), findsOneWidget);
    expect(dataSource.calls, [
      (loadId: loadId, offset: 0, limit: 20),
      (loadId: loadId, offset: 0, limit: 20),
    ]);
  });

  testWidgets('later-page error keeps rows and retries that page', (
    tester,
  ) async {
    final (repository, dataSource, loadId) = await _seeded(paymentCount: 22);
    dataSource.failuresRemaining[20] = 1;

    await _openHistory(tester, repository, loadId);
    final loadMore = find.widgetWithText(TextButton, 'Load more');
    await _scrollTo(tester, loadMore);
    await tester.tap(loadMore);
    await tester.pumpAndSettle();

    expect(find.text('Final instalment'), findsOneWidget);
    expect(find.text('Payment 0'), findsNothing);
    final retry = find.widgetWithText(TextButton, 'Retry');
    expect(retry, findsOneWidget);
    await tester.tap(retry);
    await tester.pumpAndSettle();

    expect(find.text('Payment 0'), findsOneWidget);
    expect(find.widgetWithText(TextButton, 'Retry'), findsNothing);
    expect(dataSource.calls, [
      (loadId: loadId, offset: 0, limit: 20),
      (loadId: loadId, offset: 20, limit: 20),
      (loadId: loadId, offset: 20, limit: 20),
    ]);
  });
}
