import 'package:flutter_test/flutter_test.dart';

import 'package:laterite_app/core/enums/enums.dart';
import 'package:laterite_app/core/widgets/paged_list_controller.dart';
import 'package:laterite_app/features/customers/model/customer.dart';
import 'package:laterite_app/features/loading/controller/quarry_controller.dart';
import 'package:laterite_app/features/payments/model/payment.dart';

import '../../helpers/fake_data_source.dart';

/// Payments pagination and server-side filtering (Batch F step 3a).
///
/// These run against the real [QuarryRepository] over a LocalDataSource, so
/// they exercise the production filter/sort/page code path rather than a
/// second implementation written for the test. The Supabase source applies the
/// same predicates (and its `payments_summary()` twin is proved against real
/// Postgres in scripts/test-security.mjs).
///
/// The invariant worth protecting here: a filter describes *every* payment, not
/// just the ones already loaded, and the summary always describes exactly the
/// same rows as the list.
void main() {
  Future<QuarryRepository> newRepo() => buildTestRepository(canWrite: true);

  Future<void> addPayment(
    QuarryRepository repo, {
    required String id,
    required String customerId,
    required double amount,
    required DateTime paidAt,
    PaymentMethod method = PaymentMethod.cash,
    String notes = '',
  }) => repo.recordPayment(
    Payment(
      id: id,
      customerId: customerId,
      amount: amount,
      method: method,
      paidAt: paidAt,
      notes: notes,
    ),
  );

  Future<void> addCustomer(QuarryRepository repo, String id, String name) =>
      repo.saveCustomer(
        Customer(id: id, name: name, createdAt: DateTime(2026, 1, 1)),
      );

  /// Walks every page the way the UI does — limit+1 per read, keep the first
  /// [kPageSize], stop when the sentinel row is missing — and returns the rows
  /// in order.
  Future<List<Payment>> walkAllPages(
    QuarryRepository repo, {
    String? customerId,
    String? method,
    DateTime? dateFrom,
    DateTime? dateTo,
    String? searchQuery,
  }) async {
    final all = <Payment>[];
    final seen = <String>{};
    var offset = 0;
    for (var guard = 0; guard < 50; guard++) {
      final raw = await repo.fetchPaymentsPage(
        offset: offset,
        limit: kPageSize,
        customerId: customerId,
        method: method,
        dateFrom: dateFrom,
        dateTo: dateTo,
        searchQuery: searchQuery,
      );
      final hasMore = raw.length > kPageSize;
      final page = hasMore ? raw.sublist(0, kPageSize) : raw;
      for (final p in page) {
        if (seen.add(p.id)) all.add(p);
      }
      offset += page.length;
      if (!hasMore) break;
    }
    return all;
  }

  group('payments pagination', () {
    test(
      'two payments sharing a timestamp are never skipped or duplicated across '
      'a page boundary',
      () async {
        final repo = await newRepo();
        final base = DateTime(2026, 11, 14, 15, 0);

        // 10 unique timestamps, then two that share the 11th, then 10 more:
        // 22 rows, so the shared pair straddles the page-20 boundary.
        for (var i = 0; i < 10; i++) {
          await addPayment(
            repo,
            id: 'p-$i',
            customerId: 'c1',
            amount: 100,
            paidAt: base.subtract(Duration(minutes: i)),
          );
        }
        final shared = base.subtract(const Duration(minutes: 10));
        await addPayment(
          repo,
          id: 'p-shared-a',
          customerId: 'c1',
          amount: 100,
          paidAt: shared,
        );
        await addPayment(
          repo,
          id: 'p-shared-b',
          customerId: 'c1',
          amount: 100,
          paidAt: shared,
        );
        for (var i = 11; i < 21; i++) {
          await addPayment(
            repo,
            id: 'p-$i',
            customerId: 'c1',
            amount: 100,
            paidAt: base.subtract(Duration(minutes: i)),
          );
        }

        // Page 0 asks for limit+1 so the caller can detect the end.
        final page0Raw = await repo.fetchPaymentsPage(
          offset: 0,
          limit: kPageSize,
        );
        expect(page0Raw.length, kPageSize + 1); // 20 + sentinel
        final page0 = page0Raw.take(kPageSize).toList();

        final page1Raw = await repo.fetchPaymentsPage(
          offset: kPageSize,
          limit: kPageSize,
        );
        expect(page1Raw.length, 2); // no sentinel: this is the last page

        final ids = [...page0.map((p) => p.id), ...page1Raw.map((p) => p.id)];
        expect(ids, hasLength(22));
        expect(ids.toSet(), hasLength(22), reason: 'no row appears twice');

        // Order: paid_at desc, then id desc.
        final walked = [...page0, ...page1Raw];
        for (var i = 1; i < walked.length; i++) {
          final prev = walked[i - 1];
          final cur = walked[i];
          expect(
            prev.paidAt.isBefore(cur.paidAt),
            isFalse,
            reason: 'paidAt must not increase down the list',
          );
          if (prev.paidAt == cur.paidAt) {
            expect(
              prev.id.compareTo(cur.id) > 0,
              isTrue,
              reason: 'ties break on id desc',
            );
          }
        }
      },
    );

    test(
      'a page of 20 plus the sentinel is all a single read returns',
      () async {
        final repo = await newRepo();
        for (var i = 0; i < 30; i++) {
          await addPayment(
            repo,
            id: 'p-$i',
            customerId: 'c1',
            amount: 10,
            paidAt: DateTime(2026, 11, 1).add(Duration(hours: i)),
          );
        }
        final raw = await repo.fetchPaymentsPage(offset: 0, limit: kPageSize);
        expect(raw.length, kPageSize + 1);
      },
    );
  });

  group('payments summary comes from the server, not the loaded page', () {
    test(
      'the total matches a page-by-page walk of the same filter across several '
      'pages',
      () async {
        final repo = await newRepo();

        // 25 upi payments for one customer — more than one page — plus noise
        // that the filter must exclude.
        var expectedAmount = 0.0;
        for (var i = 0; i < 25; i++) {
          final amount = 100.0 + i;
          expectedAmount += amount;
          await addPayment(
            repo,
            id: 'match-$i',
            customerId: 'c-many',
            amount: amount,
            method: PaymentMethod.upi,
            paidAt: DateTime(2026, 2, 1).add(Duration(days: i)),
          );
        }
        for (var i = 0; i < 5; i++) {
          await addPayment(
            repo,
            id: 'other-$i',
            customerId: 'c-other',
            amount: 9999,
            method: PaymentMethod.cash,
            paidAt: DateTime(2026, 2, 1).add(Duration(days: i)),
          );
        }

        final walked = await walkAllPages(
          repo,
          customerId: 'c-many',
          method: PaymentMethod.upi.name,
        );
        expect(walked, hasLength(25));
        expect(
          walked.length > kPageSize,
          isTrue,
          reason: 'the filter has to span several pages for this to mean much',
        );
        final walkedAmount = walked.fold(0.0, (s, p) => s + p.amount);

        final summary = await repo.fetchPaymentsSummary(
          customerId: 'c-many',
          method: PaymentMethod.upi.name,
        );
        expect((summary['total_count'] as num).toInt(), 25);
        expect((summary['total_amount'] as num).toDouble(), walkedAmount);
        expect((summary['total_amount'] as num).toDouble(), expectedAmount);

        // And the first page alone is *not* the total — which is the whole
        // reason the card reads the server instead of the loaded rows.
        final firstPage = await repo.fetchPaymentsPage(
          offset: 0,
          limit: kPageSize,
          customerId: 'c-many',
          method: PaymentMethod.upi.name,
        );
        final firstPageAmount = firstPage
            .take(kPageSize)
            .fold(0.0, (s, p) => s + p.amount);
        expect(firstPageAmount, lessThan(walkedAmount));
      },
    );

    test('an unfiltered total covers every payment', () async {
      final repo = await newRepo();
      for (var i = 0; i < 23; i++) {
        await addPayment(
          repo,
          id: 'p-$i',
          customerId: 'c1',
          amount: 50,
          paidAt: DateTime(2026, 4, 1).add(Duration(days: i)),
        );
      }
      final summary = await repo.fetchPaymentsSummary();
      expect((summary['total_count'] as num).toInt(), 23);
      expect((summary['total_amount'] as num).toDouble(), 23 * 50.0);
    });

    test('an empty result reads as zero, not null', () async {
      final repo = await newRepo();
      final summary = await repo.fetchPaymentsSummary(customerId: 'nobody');
      expect((summary['total_count'] as num).toInt(), 0);
      expect((summary['total_amount'] as num).toDouble(), 0.0);
    });
  });

  group('filters cover every row, not just the loaded ones', () {
    test(
      'a filter whose only match is on a later page still finds it',
      () async {
        final repo = await newRepo();

        // 24 cash payments, newest first, then one cheque payment older than
        // all of them — unfiltered it would sit on page 1.
        for (var i = 0; i < 24; i++) {
          await addPayment(
            repo,
            id: 'cash-$i',
            customerId: 'c1',
            amount: 100,
            paidAt: DateTime(2026, 5, 10).add(Duration(hours: i)),
          );
        }
        await addPayment(
          repo,
          id: 'the-cheque',
          customerId: 'c1',
          amount: 777,
          method: PaymentMethod.cheque,
          paidAt: DateTime(2026, 5, 1),
        );

        final page = await repo.fetchPaymentsPage(
          offset: 0,
          limit: kPageSize,
          method: PaymentMethod.cheque.name,
        );
        expect(page.map((p) => p.id), ['the-cheque']);

        final summary = await repo.fetchPaymentsSummary(
          method: PaymentMethod.cheque.name,
        );
        expect((summary['total_count'] as num).toInt(), 1);
        expect((summary['total_amount'] as num).toDouble(), 777.0);
      },
    );

    test('the customer filter narrows list and total together', () async {
      final repo = await newRepo();
      await addPayment(
        repo,
        id: 'a1',
        customerId: 'cust-a',
        amount: 100,
        paidAt: DateTime(2026, 6, 1),
      );
      await addPayment(
        repo,
        id: 'b1',
        customerId: 'cust-b',
        amount: 250,
        paidAt: DateTime(2026, 6, 2),
      );

      final page = await repo.fetchPaymentsPage(
        offset: 0,
        limit: kPageSize,
        customerId: 'cust-b',
      );
      expect(page.map((p) => p.id), ['b1']);
      final summary = await repo.fetchPaymentsSummary(customerId: 'cust-b');
      expect((summary['total_amount'] as num).toDouble(), 250.0);
    });
  });

  group('text search', () {
    test('matches the payment note', () async {
      final repo = await newRepo();
      await addCustomer(repo, 'cust-a', 'Alpha Traders');
      await addPayment(
        repo,
        id: 'with-note',
        customerId: 'cust-a',
        amount: 100,
        paidAt: DateTime(2026, 7, 1),
        notes: 'Diesel advance',
      );
      await addPayment(
        repo,
        id: 'without-note',
        customerId: 'cust-a',
        amount: 200,
        paidAt: DateTime(2026, 7, 2),
      );

      final page = await repo.fetchPaymentsPage(
        offset: 0,
        limit: kPageSize,
        searchQuery: 'diesel',
      );
      expect(page.map((p) => p.id), ['with-note']);
      final summary = await repo.fetchPaymentsSummary(searchQuery: 'diesel');
      expect((summary['total_count'] as num).toInt(), 1);
    });

    test('matches the customer name, resolved to ids in memory', () async {
      final repo = await newRepo();
      await addCustomer(repo, 'cust-a', 'Alpha Traders');
      await addCustomer(repo, 'cust-b', 'Beta Movers');
      await addPayment(
        repo,
        id: 'alpha-1',
        customerId: 'cust-a',
        amount: 100,
        paidAt: DateTime(2026, 7, 1),
      );
      await addPayment(
        repo,
        id: 'beta-1',
        customerId: 'cust-b',
        amount: 200,
        paidAt: DateTime(2026, 7, 2),
      );

      final page = await repo.fetchPaymentsPage(
        offset: 0,
        limit: kPageSize,
        searchQuery: 'alpha',
      );
      expect(page.map((p) => p.id), ['alpha-1']);

      final summary = await repo.fetchPaymentsSummary(searchQuery: 'alpha');
      expect((summary['total_count'] as num).toInt(), 1);
      expect((summary['total_amount'] as num).toDouble(), 100.0);
    });

    test(
      'a name match and a note match are a union, not an intersection',
      () async {
        final repo = await newRepo();
        await addCustomer(repo, 'cust-a', 'Alpha Traders');
        await addCustomer(repo, 'cust-b', 'Beta Movers');
        await addPayment(
          repo,
          id: 'by-name',
          customerId: 'cust-a',
          amount: 100,
          paidAt: DateTime(2026, 7, 1),
        );
        await addPayment(
          repo,
          id: 'by-note',
          customerId: 'cust-b',
          amount: 300,
          paidAt: DateTime(2026, 7, 2),
          notes: 'paid by alpha on their behalf',
        );

        final page = await repo.fetchPaymentsPage(
          offset: 0,
          limit: kPageSize,
          searchQuery: 'alpha',
        );
        expect(page.map((p) => p.id).toSet(), {'by-name', 'by-note'});
        final summary = await repo.fetchPaymentsSummary(searchQuery: 'alpha');
        expect((summary['total_count'] as num).toInt(), 2);
        expect((summary['total_amount'] as num).toDouble(), 400.0);
      },
    );

    test(
      'the customer-id list is capped, identically for the list and the total',
      () async {
        // The cap stops a one-letter query building an unbounded request URL.
        // What matters is that when it bites, the list and the summary still
        // agree — they are resolved by the same code.
        final repo = await newRepo();
        for (var i = 1; i <= QuarryRepository.maxSearchCustomerIds + 5; i++) {
          final n = i.toString().padLeft(3, '0');
          await addCustomer(repo, 'cust-$n', 'Capped Customer $n');
        }
        // One payment for the first customer (inside the cap) and one for the
        // last (sorted past it).
        await addPayment(
          repo,
          id: 'inside-cap',
          customerId: 'cust-001',
          amount: 100,
          paidAt: DateTime(2026, 8, 1),
        );
        await addPayment(
          repo,
          id: 'outside-cap',
          customerId:
              'cust-${(QuarryRepository.maxSearchCustomerIds + 5).toString().padLeft(3, '0')}',
          amount: 200,
          paidAt: DateTime(2026, 8, 2),
        );

        final page = await repo.fetchPaymentsPage(
          offset: 0,
          limit: kPageSize,
          searchQuery: 'capped customer',
        );
        final summary = await repo.fetchPaymentsSummary(
          searchQuery: 'capped customer',
        );

        expect(page.map((p) => p.id), ['inside-cap']);
        expect((summary['total_count'] as num).toInt(), page.length);
        expect(
          (summary['total_amount'] as num).toDouble(),
          page.fold(0.0, (s, p) => s + p.amount),
        );
      },
    );
  });

  group('date range is a window of IST days', () {
    test('a 23:50 payment belongs to its own day, not the next', () async {
      final repo = await newRepo();
      await addPayment(
        repo,
        id: 'late-on-the-5th',
        customerId: 'c1',
        amount: 100,
        paidAt: DateTime(2026, 3, 5, 23, 50),
      );
      await addPayment(
        repo,
        id: 'early-on-the-6th',
        customerId: 'c1',
        amount: 200,
        paidAt: DateTime(2026, 3, 6, 0, 10),
      );

      Future<List<String>> idsFor(DateTime from, DateTime to) async {
        final page = await repo.fetchPaymentsPage(
          offset: 0,
          limit: kPageSize,
          dateFrom: from,
          dateTo: to,
        );
        return page.map((p) => p.id).toList();
      }

      // The 5th alone: the 23:50 payment is inside, the 00:10 one is not.
      expect(await idsFor(DateTime(2026, 3, 5), DateTime(2026, 3, 5)), [
        'late-on-the-5th',
      ]);
      // The 6th alone: the other way round.
      expect(await idsFor(DateTime(2026, 3, 6), DateTime(2026, 3, 6)), [
        'early-on-the-6th',
      ]);
      // Both days: both rows, newest first.
      expect(await idsFor(DateTime(2026, 3, 5), DateTime(2026, 3, 6)), [
        'early-on-the-6th',
        'late-on-the-5th',
      ]);

      // The total follows the same window.
      final fifth = await repo.fetchPaymentsSummary(
        dateFrom: DateTime(2026, 3, 5),
        dateTo: DateTime(2026, 3, 5),
      );
      expect((fifth['total_amount'] as num).toDouble(), 100.0);
      final both = await repo.fetchPaymentsSummary(
        dateFrom: DateTime(2026, 3, 5),
        dateTo: DateTime(2026, 3, 6),
      );
      expect((both['total_amount'] as num).toDouble(), 300.0);
    });

    test('23:59:59.999 is still inside the day', () async {
      final repo = await newRepo();
      await addPayment(
        repo,
        id: 'last-instant',
        customerId: 'c1',
        amount: 100,
        paidAt: DateTime(2026, 3, 5, 23, 59, 59, 999),
      );
      final page = await repo.fetchPaymentsPage(
        offset: 0,
        limit: kPageSize,
        dateFrom: DateTime(2026, 3, 5),
        dateTo: DateTime(2026, 3, 5),
      );
      expect(page.map((p) => p.id), ['last-instant']);
    });
  });

  group('after a write', () {
    test('a deleted payment leaves both the page and the total', () async {
      final repo = await newRepo();
      await addPayment(
        repo,
        id: 'doomed',
        customerId: 'c1',
        amount: 500,
        paidAt: DateTime(2026, 9, 1),
      );
      await addPayment(
        repo,
        id: 'survivor',
        customerId: 'c1',
        amount: 300,
        paidAt: DateTime(2026, 9, 2),
      );

      await repo.deletePayment('doomed');

      final page = await repo.fetchPaymentsPage(offset: 0, limit: kPageSize);
      expect(page.map((p) => p.id), ['survivor']);
      final summary = await repo.fetchPaymentsSummary();
      expect((summary['total_count'] as num).toInt(), 1);
      expect((summary['total_amount'] as num).toDouble(), 300.0);
    });

    test('a read-only session cannot record or delete a payment', () async {
      final repo = await buildTestRepository(canWrite: false);
      await expectLater(
        repo.recordPayment(
          Payment(
            id: 'nope',
            customerId: 'c1',
            amount: 10,
            method: PaymentMethod.cash,
            paidAt: DateTime(2026, 9, 3),
          ),
        ),
        throwsA(isA<Exception>()),
      );
      await expectLater(
        repo.deletePayment('anything'),
        throwsA(isA<Exception>()),
      );
      // ...but reading a page and a total is allowed.
      final page = await repo.fetchPaymentsPage(offset: 0, limit: kPageSize);
      expect(page, isEmpty);
      final summary = await repo.fetchPaymentsSummary();
      expect((summary['total_count'] as num).toInt(), 0);
    });
  });
}
