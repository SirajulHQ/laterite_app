import 'package:flutter_test/flutter_test.dart';

import 'package:laterite_app/core/widgets/paged_list_controller.dart';
import 'package:laterite_app/features/expenses/model/expense.dart';
import 'package:laterite_app/features/labour/model/labour.dart';
import 'package:laterite_app/features/loading/controller/quarry_controller.dart';

import '../../helpers/fake_data_source.dart';

/// Expenses pagination and server-side filtering (Batch F step 3b).
///
/// These run against the real [QuarryRepository] over a LocalDataSource, so
/// they exercise the production filter/sort/page code path rather than a
/// second implementation written for the test. The Supabase source applies the
/// same predicates (and its `expenses_summary()` twin is proved against real
/// Postgres in scripts/test-security.mjs).
///
/// The invariant worth protecting: a filter describes *every* expense, not just
/// the ones already loaded, and the summary always describes exactly the same
/// rows as the list.
void main() {
  Future<QuarryRepository> newRepo() => buildTestRepository(canWrite: true);

  Expense expense(
    String id, {
    ExpenseCategory category = ExpenseCategory.fuel,
    String title = '',
    String notes = '',
    double amount = 100,
    required DateTime spentAt,
    String labourId = '',
    double otHours = 0,
    double? quantity,
    double? rate,
  }) => Expense(
    id: id,
    category: category,
    title: title,
    notes: notes,
    amount: amount,
    spentAt: spentAt,
    createdAt: DateTime(2026, 1, 1),
    labourId: labourId,
    otHours: otHours,
    quantity: quantity,
    rate: rate,
  );

  double amountOf(Map<String, dynamic> summary) =>
      (summary['total_amount'] as num).toDouble();
  int countOf(Map<String, dynamic> summary) =>
      (summary['total_count'] as num).toInt();

  /// Walks every page the way the UI does — limit+1 per read, keep the first
  /// [kPageSize], stop when the sentinel row is missing.
  Future<List<Expense>> walkAllPages(
    QuarryRepository repo, {
    String? category,
    DateTime? dateFrom,
    DateTime? dateTo,
    String? searchQuery,
  }) async {
    final all = <Expense>[];
    final seen = <String>{};
    var offset = 0;
    for (var guard = 0; guard < 50; guard++) {
      final raw = await repo.fetchExpensesPage(
        offset: offset,
        limit: kPageSize,
        category: category,
        dateFrom: dateFrom,
        dateTo: dateTo,
        searchQuery: searchQuery,
      );
      final hasMore = raw.length > kPageSize;
      final page = hasMore ? raw.sublist(0, kPageSize) : raw;
      for (final e in page) {
        if (seen.add(e.id)) all.add(e);
      }
      offset += page.length;
      if (!hasMore) break;
    }
    return all;
  }

  group('expenses pagination', () {
    test(
      'two expenses sharing a timestamp are never skipped or duplicated across '
      'a page boundary',
      () async {
        final repo = await newRepo();
        final base = DateTime(2026, 11, 14, 15, 0);

        // 10 unique timestamps, then two that share the 11th, then 10 more:
        // 22 rows, so the shared pair straddles the page-20 boundary.
        for (var i = 0; i < 10; i++) {
          await repo.saveExpense(
            expense('e-$i', spentAt: base.subtract(Duration(minutes: i))),
          );
        }
        final shared = base.subtract(const Duration(minutes: 10));
        await repo.saveExpense(expense('e-shared-a', spentAt: shared));
        await repo.saveExpense(expense('e-shared-b', spentAt: shared));
        for (var i = 11; i < 21; i++) {
          await repo.saveExpense(
            expense('e-$i', spentAt: base.subtract(Duration(minutes: i))),
          );
        }

        // Page 0 asks for limit+1 so the caller can detect the end.
        final page0Raw = await repo.fetchExpensesPage(
          offset: 0,
          limit: kPageSize,
        );
        expect(page0Raw.length, kPageSize + 1); // 20 + sentinel
        final page0 = page0Raw.take(kPageSize).toList();

        final page1Raw = await repo.fetchExpensesPage(
          offset: kPageSize,
          limit: kPageSize,
        );
        expect(page1Raw.length, 2); // no sentinel: this is the last page

        final walked = [...page0, ...page1Raw];
        final ids = walked.map((e) => e.id).toList();
        expect(ids, hasLength(22));
        expect(ids.toSet(), hasLength(22), reason: 'no row appears twice');

        // Order: spent_at desc, then id desc.
        for (var i = 1; i < walked.length; i++) {
          final prev = walked[i - 1];
          final cur = walked[i];
          expect(
            prev.spentAt.isBefore(cur.spentAt),
            isFalse,
            reason: 'spentAt must not increase down the list',
          );
          if (prev.spentAt == cur.spentAt) {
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
          await repo.saveExpense(
            expense(
              'e-$i',
              amount: 10,
              spentAt: DateTime(2026, 11, 1).add(Duration(hours: i)),
            ),
          );
        }
        final raw = await repo.fetchExpensesPage(offset: 0, limit: kPageSize);
        expect(raw.length, kPageSize + 1);
      },
    );
  });

  group('summary comes from the server, not the loaded page', () {
    test(
      'the total matches a page-by-page walk of the same filter across several '
      'pages',
      () async {
        final repo = await newRepo();

        // 25 fuel expenses — more than one page — plus noise the filter must
        // exclude.
        var expected = 0.0;
        for (var i = 0; i < 25; i++) {
          final amount = 100.0 + i;
          expected += amount;
          await repo.saveExpense(
            expense(
              'fuel-$i',
              amount: amount,
              spentAt: DateTime(2026, 2, 1).add(Duration(days: i)),
            ),
          );
        }
        for (var i = 0; i < 5; i++) {
          await repo.saveExpense(
            expense(
              'food-$i',
              category: ExpenseCategory.food,
              amount: 9999,
              spentAt: DateTime(2026, 2, 1).add(Duration(days: i)),
            ),
          );
        }

        final walked = await walkAllPages(repo, category: 'fuel');
        expect(walked, hasLength(25));
        expect(
          walked.length > kPageSize,
          isTrue,
          reason: 'the filter has to span several pages for this to mean much',
        );
        final walkedAmount = walked.fold(0.0, (s, e) => s + e.amount);

        final summary = await repo.fetchExpensesSummary(category: 'fuel');
        expect(countOf(summary), 25);
        expect(amountOf(summary), walkedAmount);
        expect(amountOf(summary), expected);

        // The first page alone is *not* the total — which is the whole reason
        // the card reads the server instead of the loaded rows.
        final firstPage = await repo.fetchExpensesPage(
          offset: 0,
          limit: kPageSize,
          category: 'fuel',
        );
        final firstPageAmount = firstPage
            .take(kPageSize)
            .fold(0.0, (s, e) => s + e.amount);
        expect(firstPageAmount, lessThan(walkedAmount));
      },
    );

    test('an unfiltered total covers every expense', () async {
      final repo = await newRepo();
      for (var i = 0; i < 23; i++) {
        await repo.saveExpense(
          expense(
            'e-$i',
            amount: 50,
            spentAt: DateTime(2026, 4, 1).add(Duration(days: i)),
          ),
        );
      }
      final summary = await repo.fetchExpensesSummary();
      expect(countOf(summary), 23);
      expect(amountOf(summary), 23 * 50.0);
    });

    test('an empty result reads as zero, not null', () async {
      final repo = await newRepo();
      final summary = await repo.fetchExpensesSummary(category: 'jcb');
      expect(countOf(summary), 0);
      expect(amountOf(summary), 0.0);
    });
  });

  group('category filter covers every row, including Padhaar', () {
    test(
      'a category whose only match is on a later page still finds it',
      () async {
        final repo = await newRepo();

        // 24 fuel expenses, newest first, then one older Padhaar — unfiltered it
        // would sit on page 1.
        for (var i = 0; i < 24; i++) {
          await repo.saveExpense(
            expense(
              'fuel-$i',
              spentAt: DateTime(2026, 5, 10).add(Duration(hours: i)),
            ),
          );
        }
        await repo.saveExpense(
          expense(
            'the-padhaar',
            category: ExpenseCategory.padhaar,
            amount: 1000,
            quantity: 4,
            rate: 250,
            spentAt: DateTime(2026, 5, 1),
          ),
        );

        final page = await repo.fetchExpensesPage(
          offset: 0,
          limit: kPageSize,
          category: ExpenseCategory.padhaar.name,
        );
        expect(page.map((e) => e.id), ['the-padhaar']);

        final summary = await repo.fetchExpensesSummary(
          category: ExpenseCategory.padhaar.name,
        );
        expect(countOf(summary), 1);
        expect(amountOf(summary), 1000.0);
      },
    );

    test('every category can be filtered on', () async {
      final repo = await newRepo();
      var day = 1;
      for (final category in ExpenseCategory.values) {
        await repo.saveExpense(
          expense(
            'x-${category.name}',
            category: category,
            amount: 10,
            spentAt: DateTime(2026, 6, day++),
          ),
        );
      }
      for (final category in ExpenseCategory.values) {
        final page = await repo.fetchExpensesPage(
          offset: 0,
          limit: kPageSize,
          category: category.name,
        );
        expect(page.map((e) => e.id), [
          'x-${category.name}',
        ], reason: '${category.name} filter');
      }
    });
  });

  group('Padhaar', () {
    test(
      'its amount is quantity x rate, and the total counts that amount once',
      () async {
        final repo = await newRepo();

        // Resolve the amount exactly as the form does, then save.
        const quantity = 4.0;
        const rate = 250.0;
        final amount = Expense.computeAmount(
          category: ExpenseCategory.padhaar,
          amount: 0,
          hours: 0,
          hourlyRate: 0,
          quantity: quantity,
          rate: rate,
        );
        expect(amount, quantity * rate);

        await repo.saveExpense(
          expense(
            'pad',
            category: ExpenseCategory.padhaar,
            amount: amount,
            quantity: quantity,
            rate: rate,
            spentAt: DateTime(2026, 7, 1),
          ),
        );
        await repo.saveExpense(
          expense('fuel', amount: 500, spentAt: DateTime(2026, 7, 2)),
        );

        final stored = (await repo.fetchExpensesPage(
          offset: 0,
          limit: kPageSize,
          category: 'padhaar',
        )).single;
        expect(stored.quantity, quantity);
        expect(stored.rate, rate);
        expect(stored.amount, stored.quantity! * stored.rate!);

        // 1000 (padhaar amount) + 500: quantity and rate are not added again.
        final summary = await repo.fetchExpensesSummary();
        expect(amountOf(summary), 1500.0);
        expect(countOf(summary), 2);
      },
    );
  });

  group('text search', () {
    test('matches the title and the notes, case-insensitively', () async {
      final repo = await newRepo();
      await repo.saveExpense(
        expense(
          'by-title',
          title: 'Diesel - 40L',
          spentAt: DateTime(2026, 7, 1),
        ),
      );
      await repo.saveExpense(
        expense(
          'by-notes',
          category: ExpenseCategory.spare,
          notes: 'bought DIESEL filter',
          amount: 300,
          spentAt: DateTime(2026, 7, 2),
        ),
      );
      await repo.saveExpense(
        expense('neither', title: 'Lunch', spentAt: DateTime(2026, 7, 3)),
      );

      final page = await repo.fetchExpensesPage(
        offset: 0,
        limit: kPageSize,
        searchQuery: 'diesel',
      );
      expect(page.map((e) => e.id).toSet(), {'by-title', 'by-notes'});

      final summary = await repo.fetchExpensesSummary(searchQuery: 'diesel');
      expect(countOf(summary), 2);
      expect(amountOf(summary), 400.0); // 100 + 300
    });

    test(
      'finds a salary expense by the labour name held in its title',
      () async {
        final repo = await newRepo();
        await repo.saveExpense(
          expense(
            'sal',
            category: ExpenseCategory.salary,
            title: 'Ramesh',
            amount: 1500,
            spentAt: DateTime(2026, 7, 1),
          ),
        );
        final page = await repo.fetchExpensesPage(
          offset: 0,
          limit: kPageSize,
          searchQuery: 'ramesh',
        );
        expect(page.map((e) => e.id), ['sal']);
      },
    );

    test(
      'search and category narrow together, and the summary agrees',
      () async {
        final repo = await newRepo();
        await repo.saveExpense(
          expense('a', title: 'tyre', spentAt: DateTime(2026, 7, 1)),
        );
        await repo.saveExpense(
          expense(
            'b',
            category: ExpenseCategory.spare,
            title: 'tyre',
            amount: 700,
            spentAt: DateTime(2026, 7, 2),
          ),
        );
        final page = await repo.fetchExpensesPage(
          offset: 0,
          limit: kPageSize,
          category: 'spare',
          searchQuery: 'tyre',
        );
        expect(page.map((e) => e.id), ['b']);
        final summary = await repo.fetchExpensesSummary(
          category: 'spare',
          searchQuery: 'tyre',
        );
        expect(amountOf(summary), 700.0);
      },
    );
  });

  group('date range is a window of IST days', () {
    test('a 23:50 expense belongs to its own day, not the next', () async {
      final repo = await newRepo();
      await repo.saveExpense(
        expense(
          'late-on-the-5th',
          amount: 100,
          spentAt: DateTime(2026, 3, 5, 23, 50),
        ),
      );
      await repo.saveExpense(
        expense(
          'early-on-the-6th',
          amount: 200,
          spentAt: DateTime(2026, 3, 6, 0, 10),
        ),
      );

      Future<List<String>> idsFor(DateTime from, DateTime to) async {
        final page = await repo.fetchExpensesPage(
          offset: 0,
          limit: kPageSize,
          dateFrom: from,
          dateTo: to,
        );
        return page.map((e) => e.id).toList();
      }

      expect(await idsFor(DateTime(2026, 3, 5), DateTime(2026, 3, 5)), [
        'late-on-the-5th',
      ]);
      expect(await idsFor(DateTime(2026, 3, 6), DateTime(2026, 3, 6)), [
        'early-on-the-6th',
      ]);
      expect(await idsFor(DateTime(2026, 3, 5), DateTime(2026, 3, 6)), [
        'early-on-the-6th',
        'late-on-the-5th',
      ]);

      // The total follows the same window.
      final fifth = await repo.fetchExpensesSummary(
        dateFrom: DateTime(2026, 3, 5),
        dateTo: DateTime(2026, 3, 5),
      );
      expect(amountOf(fifth), 100.0);
      final both = await repo.fetchExpensesSummary(
        dateFrom: DateTime(2026, 3, 5),
        dateTo: DateTime(2026, 3, 6),
      );
      expect(amountOf(both), 300.0);
    });

    test('23:59:59.999 is still inside the day', () async {
      final repo = await newRepo();
      await repo.saveExpense(
        expense('last-instant', spentAt: DateTime(2026, 3, 5, 23, 59, 59, 999)),
      );
      final page = await repo.fetchExpensesPage(
        offset: 0,
        limit: kPageSize,
        dateFrom: DateTime(2026, 3, 5),
        dateTo: DateTime(2026, 3, 5),
      );
      expect(page.map((e) => e.id), ['last-instant']);
    });
  });

  group('after a write', () {
    test('a deleted expense leaves both the page and the total', () async {
      final repo = await newRepo();
      await repo.saveExpense(
        expense('doomed', amount: 500, spentAt: DateTime(2026, 9, 1)),
      );
      await repo.saveExpense(
        expense('survivor', amount: 300, spentAt: DateTime(2026, 9, 2)),
      );

      await repo.deleteExpense('doomed');

      final page = await repo.fetchExpensesPage(offset: 0, limit: kPageSize);
      expect(page.map((e) => e.id), ['survivor']);
      final summary = await repo.fetchExpensesSummary();
      expect(countOf(summary), 1);
      expect(amountOf(summary), 300.0);
    });

    test(
      'deleting a salary expense also removes its labour salary-history entry',
      () async {
        final repo = await newRepo();
        await repo.saveLabour(
          Labour(
            id: 'lab1',
            name: 'Ramesh',
            salary: 1000,
            otRate: 100,
            createdAt: DateTime(2026, 1, 1),
          ),
        );
        await repo.saveExpense(
          expense(
            'sal1',
            category: ExpenseCategory.salary,
            title: 'Ramesh',
            amount: 1000,
            labourId: 'lab1',
            spentAt: DateTime(2026, 9, 1),
          ),
        );
        expect(
          repo.labourById('lab1')!.payments.map((p) => p.id),
          ['sal1'],
          reason: 'the mirror exists while the expense is live',
        );

        await repo.deleteExpense('sal1');

        expect(repo.labourById('lab1')!.payments, isEmpty);
        final page = await repo.fetchExpensesPage(offset: 0, limit: kPageSize);
        expect(page, isEmpty);
        expect(amountOf(await repo.fetchExpensesSummary()), 0.0);
      },
    );

    test('a read-only session cannot save or delete an expense', () async {
      final repo = await buildTestRepository(canWrite: false);
      await expectLater(
        repo.saveExpense(expense('nope', spentAt: DateTime(2026, 9, 3))),
        throwsA(isA<Exception>()),
      );
      await expectLater(
        repo.deleteExpense('anything'),
        throwsA(isA<Exception>()),
      );
      // ...but reading a page and a total is allowed.
      final page = await repo.fetchExpensesPage(offset: 0, limit: kPageSize);
      expect(page, isEmpty);
      expect(countOf(await repo.fetchExpensesSummary()), 0);
    });
  });
}
