import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:quarry_manager/core/data/local_data_source.dart';
import 'package:quarry_manager/core/data/local_store.dart';
import 'package:quarry_manager/core/enums/enums.dart';
import 'package:quarry_manager/features/auth/model/permissions.dart';
import 'package:quarry_manager/features/loading/controller/quarry_repository.dart';
import 'package:quarry_manager/features/loading/model/load_entry.dart';

import '../../../helpers/load_seed.dart';

/// What the server does when a load's total is edited: the UPDATE answers with
/// the row as the statement built it, and a trigger then re-derives the
/// payment status. The answer to the UPDATE therefore still carries the OLD
/// status. This data source reproduces that: updateLoad saves the edit but
/// answers with the stale status, and the by-id read (which the local source
/// computes from the payments, like the trigger) has the new one.
class _StaleAnswerDataSource extends LocalDataSource {
  _StaleAnswerDataSource(super.store);

  final events = <String>[];
  Map<String, dynamic>? staleAnswer;

  bool failUpdate = false;
  bool failReread = false;
  bool rereadFindsNothing = false;

  @override
  Future<Map<String, dynamic>> updateLoad(Map<String, dynamic> row) async {
    events.add('update');
    if (failUpdate) throw StateError('simulated update failure');
    final saved = await super.updateLoad(row);
    // The answer a PATCH gives before the trigger has run.
    return staleAnswer = {
      ...saved,
      'paymentStatus': 'paid',
      'paidAmount': 1000.0,
    };
  }

  @override
  Future<Map<String, dynamic>?> fetchLoad(String id) async {
    events.add('fetch');
    if (failReread) throw StateError('simulated re-read failure');
    if (rereadFindsNothing) return null;
    return super.fetchLoad(id);
  }
}

void main() {
  late _StaleAnswerDataSource ds;
  late QuarryRepository repo;
  late LoadEntry paid;
  late List<String> events;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    ds = _StaleAnswerDataSource(await LocalStore.create());
    repo = QuarryRepository(ds, canWrite: true);
    await repo.init();
    await seedMasters(repo);
    // 1000 of 1000 collected at loading: paid.
    paid = await repo.createLoad(
      customerId: 'c1',
      truckId: 't1',
      productId: 'p1',
      driverName: '',
      driverPhone: '',
      quantity: 10,
      unit: 'truckLoad',
      rate: 100,
      totalAmount: 1000,
      paymentStatus: PaymentStatus.paid,
      paymentMethod: PaymentMethod.cash,
      paidAmount: 1000,
    );
    expect(paid.paymentStatus, PaymentStatus.paid);
    ds.events.clear();
    events = [];
    repo.addListener(() => events.add('notify'));
  });

  group('QuarryRepository.updateLoad', () {
    test('returns the re-read load, not the answer to the update', () async {
      final edited = paid.copyWith(quantity: 15, totalAmount: 1500);

      final result = await repo.updateLoad(edited);

      expect(
        ds.staleAnswer!['paymentStatus'],
        'paid',
        reason: 'the update itself answered with the old status',
      );
      expect(result.totalAmount, 1500);
      expect(
        result.paymentStatus,
        PaymentStatus.partial,
        reason: 'the re-read carries the status the server re-derived',
      );
      expect(result.paidAmount, 1000);
    });

    test('re-reads by id once, after the update, and notifies once after '
        'the re-read', () async {
      ds.events.clear();
      repo.addListener(() => ds.events.add('notify'));

      await repo.updateLoad(paid.copyWith(totalAmount: 1200));

      expect(ds.events, ['update', 'fetch', 'notify']);
    });

    test('keeps the frozen name and the rest of the row', () async {
      final result = await repo.updateLoad(
        paid.copyWith(notes: 'edited', totalAmount: 1000),
      );

      expect(result.productName, 'Laterite');
      expect(result.notes, 'edited');
      expect(result.challanNumber, paid.challanNumber);
    });

    test('a failed update notifies nothing and does not re-read', () async {
      ds.failUpdate = true;

      await expectLater(
        repo.updateLoad(paid.copyWith(totalAmount: 1500)),
        throwsA(isA<StateError>()),
      );

      expect(ds.events, ['update']);
      expect(events, isEmpty);
    });

    test(
      'a load that is gone after the update throws "no longer exists"',
      () async {
        ds.rereadFindsNothing = true;

        await expectLater(
          repo.updateLoad(paid.copyWith(totalAmount: 1500)),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              'This load no longer exists',
            ),
          ),
        );
        expect(events, ['notify'], reason: 'listeners refresh once');
      },
    );

    test('a failed re-read passes the error on, and screens still refresh '
        'once because the edit was saved', () async {
      ds.failReread = true;

      await expectLater(
        repo.updateLoad(paid.copyWith(totalAmount: 1500)),
        throwsA(isA<StateError>()),
      );

      expect(events, ['notify']);
    });

    test('a read-only session is refused before anything is sent', () async {
      final readOnly = QuarryRepository(ds, canWrite: false);
      ds.events.clear();

      await expectLater(
        readOnly.updateLoad(paid.copyWith(totalAmount: 1500)),
        throwsA(isA<PermissionDenied>()),
      );

      expect(ds.events, isEmpty);
    });
  });
}
