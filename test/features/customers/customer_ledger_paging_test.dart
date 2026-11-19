import 'package:flutter_test/flutter_test.dart';

import 'package:laterite_app/core/data/quarry_data_source.dart';
import 'package:laterite_app/core/enums/enums.dart';
import 'package:laterite_app/core/widgets/paged_list_controller.dart';
import 'package:laterite_app/features/customers/model/customer.dart';
import 'package:laterite_app/features/customers/model/ledger_entry.dart';
import 'package:laterite_app/features/loading/controller/quarry_controller.dart';
import 'package:laterite_app/features/payments/model/payment.dart';
import 'package:laterite_app/features/products/model/product.dart';

import '../../helpers/fake_data_source.dart';

/// The customer ledger (Batch F step 4): one customer's loads and payments
/// merged, ordered and paged.
///
/// These run against the real [QuarryRepository] over a LocalDataSource, whose
/// ledger mirrors `customer_ledger()` row for row. Tenant isolation and the
/// SQL itself are proved against real Postgres in scripts/test-security.mjs;
/// what is checked here is the ordering rule, the paging arithmetic and the
/// running balance as the app consumes them.
void main() {
  const opening = 250.0;

  /// What the ledger rule says the order is, written independently of any data
  /// source: newest first, a payment above a load at the same instant, then
  /// id descending.
  int expectedOrder(
    ({LedgerEntryType type, String id, DateTime at}) a,
    ({LedgerEntryType type, String id, DateTime at}) b,
  ) {
    final byTime = b.at.compareTo(a.at);
    if (byTime != 0) return byTime;
    final byType = kLedgerTypeRank[a.type.name]!.compareTo(
      kLedgerTypeRank[b.type.name]!,
    );
    if (byType != 0) return byType;
    return b.id.compareTo(a.id);
  }

  Future<QuarryRepository> newRepo({bool seedCustomers = true}) async {
    final repo = await buildTestRepository(canWrite: true);
    if (seedCustomers) {
      await repo.saveCustomer(
        Customer(
          id: 'c1',
          name: 'Alpha',
          openingBalance: opening,
          createdAt: DateTime(2026, 1, 1),
        ),
      );
      await repo.saveCustomer(
        Customer(id: 'c2', name: 'Beta', createdAt: DateTime(2026, 1, 1)),
      );
      await repo.saveProduct(
        Product(
          id: 'p1',
          name: 'Laterite',
          unit: MeasurementUnit.truckLoad,
          defaultRate: 100,
          createdAt: DateTime(2026, 1, 1),
        ),
      );
    }
    return repo;
  }

  Future<String> addLoad(
    QuarryRepository repo, {
    String customerId = 'c1',
    required DateTime at,
    double total = 1000,
    double paid = 0,
  }) async {
    final load = await repo.createLoad(
      customerId: customerId,
      truckId: 't1',
      productId: 'p1',
      driverName: '',
      driverPhone: '',
      quantity: 1,
      unit: 'truckLoad',
      rate: total,
      totalAmount: total,
      paymentStatus: paid > 0 ? PaymentStatus.partial : PaymentStatus.credit,
      paymentMethod: PaymentMethod.cash,
      paidAmount: paid,
      loadedAt: at,
    );
    return load.id;
  }

  Future<String> addPayment(
    QuarryRepository repo, {
    String customerId = 'c1',
    required DateTime at,
    double amount = 100,
    String loadId = '',
  }) async {
    final id = repo.newId();
    await repo.recordPayment(
      Payment(
        id: id,
        customerId: customerId,
        loadId: loadId,
        amount: amount,
        method: PaymentMethod.cash,
        paidAt: at,
      ),
    );
    return id;
  }

  /// Walks every page the way the UI does: limit+1 per read, keep the first
  /// [kPageSize], stop when the sentinel row is missing.
  Future<({List<LedgerEntry> rows, List<int> sizes})> walk(
    QuarryRepository repo, {
    String customerId = 'c1',
    LedgerEntryType? type,
    DateTime? dateFrom,
    DateTime? dateTo,
  }) async {
    final rows = <LedgerEntry>[];
    final sizes = <int>[];
    var offset = 0;
    for (var guard = 0; guard < 50; guard++) {
      final raw = await repo.fetchCustomerLedgerPage(
        customerId: customerId,
        offset: offset,
        limit: kPageSize,
        type: type,
        dateFrom: dateFrom,
        dateTo: dateTo,
      );
      final hasMore = raw.length > kPageSize;
      final page = hasMore ? raw.sublist(0, kPageSize) : raw;
      sizes.add(page.length);
      rows.addAll(page);
      offset += page.length;
      if (!hasMore) break;
    }
    return (rows: rows, sizes: sizes);
  }

  List<String> idsInExpectedOrder(
    List<({LedgerEntryType type, String id, DateTime at})> made,
  ) => (made.toList()..sort(expectedOrder))
      .map((e) => '${e.type.name}:${e.id}')
      .toList();

  group('page boundaries', () {
    // n entries, alternating load / payment, one a day: no ties, so the only
    // thing being tested is the paging arithmetic.
    for (final n in [20, 21, 22, 40, 41]) {
      test('$n entries: every row exactly once, in order, with the right '
          'page sizes', () async {
        final repo = await newRepo();
        final made = <({LedgerEntryType type, String id, DateTime at})>[];
        for (var i = 0; i < n; i++) {
          final at = DateTime(2026, 4, 1).add(Duration(days: i));
          if (i.isEven) {
            made.add((
              type: LedgerEntryType.load,
              id: await addLoad(repo, at: at, total: 1000 + i.toDouble()),
              at: at,
            ));
          } else {
            made.add((
              type: LedgerEntryType.payment,
              id: await addPayment(repo, at: at, amount: 100 + i.toDouble()),
              at: at,
            ));
          }
        }

        // The first read asks for limit+1 so the end can be detected.
        final first = await repo.fetchCustomerLedgerPage(
          customerId: 'c1',
          offset: 0,
          limit: kPageSize,
        );
        expect(first.length, n >= kPageSize + 1 ? kPageSize + 1 : n);

        final got = await walk(repo);
        expect(got.rows.map((e) => e.key).toList(), idsInExpectedOrder(made));
        expect(got.rows.map((e) => e.key).toSet(), hasLength(n));

        // 20 -> [20], 21 -> [20,1], 22 -> [20,2], 40 -> [20,20], 41 -> [20,20,1]
        final expectedSizes = <int>[];
        var left = n;
        while (left > 0) {
          final take = left > kPageSize ? kPageSize : left;
          expectedSizes.add(take);
          left -= take;
        }
        expect(got.sizes, expectedSizes);
      });
    }

    test('an empty ledger is a single empty page', () async {
      final repo = await newRepo();
      final got = await walk(repo);
      expect(got.rows, isEmpty);
      expect(got.sizes, [0]);
    });
  });

  group('rows that share an instant', () {
    test('two loads and two payments at one instant straddle a page boundary '
        'without a skip or a repeat', () async {
      final repo = await newRepo();
      final made = <({LedgerEntryType type, String id, DateTime at})>[];
      final t = DateTime(2026, 5, 10, 6);

      // 17 entries newer than the cluster, 4 in the cluster, 6 older: the
      // cluster fills positions 17..20, so the page boundary (after 20 rows)
      // falls between its second and third... fourth rows.
      for (var i = 0; i < 17; i++) {
        final at = t.add(Duration(days: i + 1));
        made.add((
          type: LedgerEntryType.load,
          id: await addLoad(repo, at: at),
          at: at,
        ));
      }
      for (final total in [2000.0, 2100.0]) {
        made.add((
          type: LedgerEntryType.load,
          id: await addLoad(repo, at: t, total: total),
          at: t,
        ));
      }
      for (final amount in [300.0, 310.0]) {
        made.add((
          type: LedgerEntryType.payment,
          id: await addPayment(repo, at: t, amount: amount),
          at: t,
        ));
      }
      for (var i = 0; i < 6; i++) {
        final at = t.subtract(Duration(days: i + 1));
        made.add((
          type: LedgerEntryType.payment,
          id: await addPayment(repo, at: at),
          at: at,
        ));
      }

      final got = await walk(repo);
      expect(got.sizes, [20, 7]);
      expect(got.rows.map((e) => e.key).toList(), idsInExpectedOrder(made));
      expect(got.rows.map((e) => e.key).toSet(), hasLength(27));

      // The cluster itself: payments first, then loads, ids descending within
      // each type.
      final cluster = got.rows.where((e) => e.at == t).toList();
      expect(cluster.map((e) => e.type).toList(), [
        LedgerEntryType.payment,
        LedgerEntryType.payment,
        LedgerEntryType.load,
        LedgerEntryType.load,
      ]);
      expect(cluster[0].entryId.compareTo(cluster[1].entryId) > 0, isTrue);
      expect(cluster[2].entryId.compareTo(cluster[3].entryId) > 0, isTrue);
    });

    test('a load and its own weighbridge payment at the same instant keep '
        'their order across the page boundary', () async {
      final repo = await newRepo();
      final t = DateTime(2026, 5, 10, 6);

      // 19 newer loads, then a load with money taken at loading (the data
      // source records a payment at the load's own instant), then 3 older.
      for (var i = 0; i < 19; i++) {
        await addLoad(repo, at: t.add(Duration(days: i + 1)));
      }
      final pairedLoadId = await addLoad(repo, at: t, total: 2200, paid: 500);
      for (var i = 0; i < 3; i++) {
        await addLoad(repo, at: t.subtract(Duration(days: i + 1)));
      }

      // Page 0 ends on the payment; page 1 starts with its load.
      final page0 = await repo.fetchCustomerLedgerPage(
        customerId: 'c1',
        offset: 0,
        limit: kPageSize,
      );
      expect(page0.length, kPageSize + 1);
      final lastOnPage0 = page0[kPageSize - 1];
      final sentinel = page0[kPageSize];
      expect(lastOnPage0.type, LedgerEntryType.payment);
      expect(sentinel.type, LedgerEntryType.load);
      expect(sentinel.entryId, pairedLoadId);
      expect(lastOnPage0.at, sentinel.at);

      // The payment names the load it was recorded against, and carries its
      // challan.
      final load = repo.loads.firstWhere((l) => l.id == pairedLoadId);
      expect(lastOnPage0.loadId, pairedLoadId);
      expect(lastOnPage0.challanNumber, load.challanNumber);
      expect(sentinel.challanNumber, load.challanNumber);

      final got = await walk(repo);
      expect(got.rows.map((e) => e.key).toSet(), hasLength(got.rows.length));
      expect(got.rows[19].key, lastOnPage0.key);
      expect(got.rows[20].key, sentinel.key);
    });
  });

  group('running balance', () {
    test('the newest row holds the customer\'s full balance, the same number '
        'the balances view reports', () async {
      final repo = await newRepo();
      await addLoad(repo, at: DateTime(2026, 4, 1), total: 1000);
      await addLoad(repo, at: DateTime(2026, 4, 3), total: 2000);
      await addPayment(repo, at: DateTime(2026, 4, 2), amount: 300);

      final got = await walk(repo);
      expect(got.rows.first.balanceAfter, opening + 1000 + 2000 - 300);

      final view = await repo.fetchCustomerBalance('c1');
      expect(view!['outstanding'], got.rows.first.balanceAfter);
      expect(view['total_billed'], 3000);
      expect(view['total_collected'], 300);
      expect(view['opening_balance'], opening);
    });

    test('each row steps the balance by exactly its own amount, across '
        'pages', () async {
      final repo = await newRepo();
      for (var i = 0; i < 45; i++) {
        final at = DateTime(2026, 4, 1).add(Duration(hours: i * 7));
        if (i % 3 == 2) {
          await addPayment(repo, at: at, amount: 90 + i.toDouble());
        } else {
          await addLoad(repo, at: at, total: 500 + i.toDouble());
        }
      }

      final rows = (await walk(repo)).rows;
      expect(rows, hasLength(45));
      for (var i = 0; i < rows.length; i++) {
        final older = i + 1 < rows.length ? rows[i + 1].balanceAfter : opening;
        final delta = rows[i].isDebit ? rows[i].amount : -rows[i].amount;
        expect(
          rows[i].balanceAfter - older,
          closeTo(delta, 0.001),
          reason: 'row $i (${rows[i].key})',
        );
      }
    });

    test('a filtered row keeps its real, whole-ledger balance', () async {
      final repo = await newRepo();
      await addLoad(repo, at: DateTime(2026, 4, 1), total: 1000);
      await addPayment(repo, at: DateTime(2026, 4, 2), amount: 400);
      await addLoad(repo, at: DateTime(2026, 4, 3), total: 2000);

      final all = (await walk(repo)).rows;
      final loadsOnly = (await walk(repo, type: LedgerEntryType.load)).rows;
      expect(loadsOnly, hasLength(2));
      for (final row in loadsOnly) {
        final same = all.firstWhere((e) => e.key == row.key);
        expect(row.balanceAfter, same.balanceAfter);
      }
      // The newest load's balance still includes the payment it is not
      // showing next to.
      expect(loadsOnly.first.balanceAfter, opening + 1000 - 400 + 2000);
    });
  });

  group('filters', () {
    test('the type filter selects one kind', () async {
      final repo = await newRepo();
      await addLoad(repo, at: DateTime(2026, 4, 1));
      await addLoad(repo, at: DateTime(2026, 4, 2));
      await addPayment(repo, at: DateTime(2026, 4, 3));

      final loads = (await walk(repo, type: LedgerEntryType.load)).rows;
      final pays = (await walk(repo, type: LedgerEntryType.payment)).rows;
      expect(loads.every((e) => e.isLoad), isTrue);
      expect(loads, hasLength(2));
      expect(pays.every((e) => e.isPayment), isTrue);
      expect(pays, hasLength(1));
    });

    test('a 23:50 entry belongs to its own day, not the next', () async {
      final repo = await newRepo();
      final late = await addLoad(
        repo,
        at: DateTime(2026, 3, 5, 23, 50),
        total: 1234,
      );
      final early = await addPayment(
        repo,
        at: DateTime(2026, 3, 6, 0, 10),
        amount: 77,
      );

      Future<List<String>> idsFor(DateTime from, DateTime to) async =>
          (await walk(
            repo,
            dateFrom: from,
            dateTo: to,
          )).rows.map((e) => e.entryId).toList();

      expect(await idsFor(DateTime(2026, 3, 5), DateTime(2026, 3, 5)), [late]);
      expect(await idsFor(DateTime(2026, 3, 6), DateTime(2026, 3, 6)), [early]);
      expect(await idsFor(DateTime(2026, 3, 5), DateTime(2026, 3, 6)), [
        early,
        late,
      ]);
      expect(await idsFor(DateTime(2026, 3, 4), DateTime(2026, 3, 4)), isEmpty);
    });
  });

  group('live rows and isolation', () {
    test('a deleted load takes its payments out of the ledger and the '
        'balance together', () async {
      final repo = await newRepo();
      final loadId = await addLoad(
        repo,
        at: DateTime(2026, 4, 1),
        total: 2200,
        paid: 500,
      );
      await addLoad(repo, at: DateTime(2026, 4, 2), total: 1000);
      expect((await walk(repo)).rows, hasLength(3));

      await repo.deleteLoad(loadId);

      final got = await walk(repo);
      expect(got.rows, hasLength(1));
      expect(got.rows.any((e) => e.entryId == loadId), isFalse);
      expect(got.rows.first.balanceAfter, opening + 1000);
      final view = await repo.fetchCustomerBalance('c1');
      expect(view!['outstanding'], got.rows.first.balanceAfter);
    });

    test(
      'a deleted payment leaves the ledger and raises the balance',
      () async {
        final repo = await newRepo();
        await addLoad(repo, at: DateTime(2026, 4, 1), total: 1000);
        final payId = await addPayment(
          repo,
          at: DateTime(2026, 4, 2),
          amount: 400,
        );
        expect((await walk(repo)).rows.first.balanceAfter, opening + 600);

        await repo.deletePayment(payId);

        final got = await walk(repo);
        expect(got.rows.any((e) => e.entryId == payId), isFalse);
        expect(got.rows.first.balanceAfter, opening + 1000);
      },
    );

    test('another customer\'s entries never appear', () async {
      final repo = await newRepo();
      await addLoad(repo, at: DateTime(2026, 4, 1));
      final otherLoad = await addLoad(
        repo,
        customerId: 'c2',
        at: DateTime(2026, 4, 2),
      );
      final otherPay = await addPayment(
        repo,
        customerId: 'c2',
        at: DateTime(2026, 4, 3),
      );

      final c1 = (await walk(repo)).rows.map((e) => e.entryId).toList();
      expect(c1, hasLength(1));
      expect(c1.contains(otherLoad), isFalse);
      expect(c1.contains(otherPay), isFalse);

      final c2 = (await walk(repo, customerId: 'c2')).rows;
      expect(c2.map((e) => e.entryId).toSet(), {otherLoad, otherPay});
    });

    test('an unknown or deleted customer has an empty ledger and no '
        'balance', () async {
      final repo = await newRepo();
      await addPayment(repo, customerId: 'c2', at: DateTime(2026, 4, 1));
      expect((await walk(repo, customerId: 'c2')).rows, hasLength(1));

      await repo.deleteCustomer('c2');
      expect((await walk(repo, customerId: 'c2')).rows, isEmpty);
      expect(await repo.fetchCustomerBalance('c2'), isNull);

      expect((await walk(repo, customerId: 'nobody')).rows, isEmpty);
      expect(await repo.fetchCustomerBalance('nobody'), isNull);
    });
  });

  group('read-only sessions', () {
    test('can read the ledger and the balance but never write', () async {
      final seeder = await newRepo();
      await addLoad(seeder, at: DateTime(2026, 4, 1), total: 1000);
      await addPayment(seeder, at: DateTime(2026, 4, 2), amount: 300);

      final reader = await buildTestRepository(
        canWrite: false,
        resetPrefs: false,
      );
      final got = await walk(reader);
      expect(got.rows, hasLength(2));
      expect(got.rows.first.balanceAfter, opening + 700);
      expect((await reader.fetchCustomerBalance('c1'))!['outstanding'], 950);

      await expectLater(
        reader.recordPayment(
          Payment(
            id: 'nope',
            customerId: 'c1',
            amount: 10,
            method: PaymentMethod.cash,
            paidAt: DateTime(2026, 4, 3),
          ),
        ),
        throwsA(isA<Exception>()),
      );
    });
  });
}
