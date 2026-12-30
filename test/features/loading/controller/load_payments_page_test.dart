import 'package:flutter_test/flutter_test.dart';

import 'package:quarry_manager/core/enums/enums.dart';
import 'package:quarry_manager/features/loading/controller/quarry_repository.dart';
import 'package:quarry_manager/features/payments/model/payment.dart';

import '../../../helpers/failing_data_source.dart';

class _LoadPaymentsDataSource extends FailingDataSource {
  List<Map<String, dynamic>> result = [];
  Object? error;
  final calls = <({String loadId, int offset, int limit})>[];

  @override
  Future<List<Map<String, dynamic>>> readLoadPaymentsPage({
    required String loadId,
    required int offset,
    required int limit,
  }) async {
    calls.add((loadId: loadId, offset: offset, limit: limit));
    final failure = error;
    if (failure != null) throw failure;
    return result;
  }
}

Map<String, dynamic> _paymentRow(
  String id, {
  double amount = 100,
  String method = 'cash',
  String paidAt = '2026-04-01T09:00:00.000',
}) => {
  'id': id,
  'customerId': 'customer-1',
  'loadId': 'load-7',
  'amount': amount,
  'method': method,
  'reference': 'receipt-$id',
  'notes': 'payment $id',
  'paidAt': paidAt,
};

Future<(QuarryRepository, _LoadPaymentsDataSource)> _repository() async {
  final dataSource = _LoadPaymentsDataSource();
  final repository = QuarryRepository(dataSource, canWrite: true);
  await repository.init();
  return (repository, dataSource);
}

void main() {
  group('fetchLoadPaymentsPage', () {
    test(
      'forwards paging, maps every row, and preserves the sentinel',
      () async {
        final (repository, dataSource) = await _repository();
        dataSource.result = [
          _paymentRow('p3', amount: 300, method: 'upi'),
          _paymentRow('p2', amount: 200),
          _paymentRow('p1'),
        ];
        var notifications = 0;
        repository.addListener(() => notifications++);

        final payments = await repository.fetchLoadPaymentsPage(
          loadId: 'load-7',
          offset: 40,
          limit: 2,
        );

        expect(dataSource.calls, [(loadId: 'load-7', offset: 40, limit: 2)]);
        expect(payments, hasLength(3), reason: 'the third row is the sentinel');
        expect(payments, everyElement(isA<Payment>()));
        expect(payments.map((payment) => payment.id), ['p3', 'p2', 'p1']);
        expect(payments.first.amount, 300);
        expect(payments.first.method, PaymentMethod.upi);
        expect(payments.first.loadId, 'load-7');
        expect(payments.first.reference, 'receipt-p3');
        expect(notifications, 0);
      },
    );

    test('propagates the data-source error without notifying', () async {
      final (repository, dataSource) = await _repository();
      final failure = StateError('load payment history unavailable');
      dataSource.error = failure;
      var notifications = 0;
      repository.addListener(() => notifications++);

      await expectLater(
        repository.fetchLoadPaymentsPage(
          loadId: 'load-error',
          offset: 20,
          limit: 20,
        ),
        throwsA(same(failure)),
      );

      expect(dataSource.calls, [(loadId: 'load-error', offset: 20, limit: 20)]);
      expect(notifications, 0);
    });
  });
}
