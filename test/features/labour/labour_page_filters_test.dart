import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:laterite_app/core/utils/formatters.dart';
import 'package:laterite_app/core/widgets/app_widgets.dart';
import 'package:laterite_app/features/auth/model/auth_session.dart';
import 'package:laterite_app/features/labour/model/labour.dart';
import 'package:laterite_app/features/labour/view/labour_detail_page.dart';
import 'package:laterite_app/features/labour/view/labour_form_page.dart';
import 'package:laterite_app/features/labour/view/labour_page.dart';
import 'package:laterite_app/features/loading/controller/quarry_controller.dart';

import '../../helpers/fake_data_source.dart';
import '../../helpers/flaky_read_data_source.dart';

/// The Labour screen: search, the All / Has overtime / Not paid this month
/// chips, the total card that is never filtered, and how the filter behaves
/// around refreshes and writes. Add, edit and read-only are as they were.
///
/// The clock is fixed at 15 May 2026. Fixture, in the order the screen lists
/// it (the payout is salary + overtime hours x 50):
///   Dinesh   salary 0                       no overtime   no payments
///   Mahesh   salary 1500, phone 98765 43210  4 h overtime  last paid 28 April
///   Ramesh   salary 1000, phone 9847012345   2 h overtime  paid 3 May
///   suresh   salary 2000                    no overtime   no payments
/// Total payout: 0 + 1700 + 1100 + 2000 = 4800.
void main() {
  const all = ['Dinesh', 'Mahesh', 'Ramesh', 'suresh'];
  const overtime = ['Mahesh', 'Ramesh'];
  const unpaid = ['Mahesh', 'suresh'];

  final may15 = DateTime(2026, 5, 15, 10);

  Labour worker(
    String id,
    String name, {
    String phone = '',
    double salary = 1000,
    double otHours = 0,
    List<SalaryPayment> payments = const [],
  }) => Labour(
    id: id,
    name: name,
    phone: phone,
    salary: salary,
    otHours: otHours,
    otRate: 50,
    createdAt: DateTime(2026, 1, 1),
    payments: payments,
  );

  Future<(QuarryRepository, FlakyReadDataSource)> seeded() async {
    final built = await buildFlakyRepository();
    for (final w in [
      worker(
        'l1',
        'Ramesh',
        phone: '9847012345',
        otHours: 2,
        payments: [
          SalaryPayment(id: 'sp1', amount: 1000, paidAt: DateTime(2026, 5, 3)),
        ],
      ),
      worker('l2', 'suresh', salary: 2000),
      worker(
        'l3',
        'Mahesh',
        phone: '98765 43210',
        salary: 1500,
        otHours: 4,
        payments: [
          SalaryPayment(id: 'sp2', amount: 1500, paidAt: DateTime(2026, 4, 28)),
        ],
      ),
      worker('l4', 'Dinesh', salary: 0),
    ]) {
      await built.$1.saveLabour(w);
    }
    return built;
  }

  Future<void> bigScreen(WidgetTester tester) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  Future<void> pumpLabour(
    WidgetTester tester,
    QuarryRepository repo, {
    AppRole role = AppRole.superuser,
    DateTime Function()? clock,
    bool realClock = false,
  }) async {
    await bigScreen(tester);
    await tester.pumpWidget(
      wrapWithScopes(
        repository: repo,
        role: role,
        child: LabourPage(clock: realClock ? null : (clock ?? () => may15)),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> pull(WidgetTester tester) async {
    await tester.drag(find.byType(ListView).first, const Offset(0, 400));
    await tester.pumpAndSettle();
  }

  Future<void> flushToast(WidgetTester tester) =>
      tester.pump(const Duration(seconds: 4));

  Finder chip(String label) => find.widgetWithText(FilterChip, label);

  bool chipEnabled(WidgetTester tester, String label) =>
      tester.widget<FilterChip>(chip(label)).onSelected != null;

  bool chipSelected(WidgetTester tester, String label) =>
      tester.widget<FilterChip>(chip(label)).selected;

  Future<void> tapChip(WidgetTester tester, String label) async {
    await tester.tap(chip(label));
    await tester.pumpAndSettle();
  }

  Future<void> type(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(TextField), text);
    await tester.pumpAndSettle();
  }

  String searchText(WidgetTester tester) =>
      tester.widget<TextField>(find.byType(TextField)).controller!.text;

  /// The worker names on screen, top to bottom.
  List<String> shown(WidgetTester tester) {
    final found = [
      for (final n in [...all, 'Zoya'])
        if (find.text(n).evaluate().isNotEmpty) n,
    ];
    found.sort(
      (a, b) => tester
          .getTopLeft(find.text(a))
          .dy
          .compareTo(tester.getTopLeft(find.text(b)).dy),
    );
    return found;
  }

  void expectTotalCard(
    WidgetTester tester, {
    String total = '4800',
    int n = 4,
  }) {
    expect(find.text('Total payout (salary + OT)'), findsOneWidget);
    // A tile can show the same figure (a single worker), so "at least one".
    expect(find.text(Fmt.money(double.parse(total))), findsWidgets);
    expect(find.text('$n ${n == 1 ? 'worker' : 'workers'}'), findsOneWidget);
  }

  group('the chips', () {
    testWidgets('All lists every worker alphabetically, ignoring case', (
      tester,
    ) async {
      final (repo, _) = await seeded();
      await pumpLabour(tester, repo);

      expect(shown(tester), all);
      expect(chipSelected(tester, 'All'), isTrue);
      expect(find.byType(TextField), findsOneWidget);
      expect(find.textContaining('Showing'), findsNothing);
    });

    testWidgets('no chip is ever disabled', (tester) async {
      final (repo, _) = await seeded();
      await pumpLabour(tester, repo);

      expect(find.byType(FilterChip), findsNWidgets(3));
      for (final label in ['All', 'Has overtime', 'Not paid this month']) {
        expect(chipEnabled(tester, label), isTrue, reason: label);
      }
    });

    testWidgets('Has overtime shows workers with overtime hours', (
      tester,
    ) async {
      final (repo, _) = await seeded();
      await pumpLabour(tester, repo);

      await tapChip(tester, 'Has overtime');

      expect(shown(tester), overtime);
      expect(chipSelected(tester, 'Has overtime'), isTrue);
      expect(find.text('Showing 2 of 4'), findsOneWidget);
    });

    testWidgets('Not paid this month shows salaried workers with no payment '
        'in May, and never the worker on salary 0', (tester) async {
      final (repo, _) = await seeded();
      await pumpLabour(tester, repo);

      await tapChip(tester, 'Not paid this month');

      expect(shown(tester), unpaid);
      expect(find.text('Dinesh'), findsNothing);
      expect(chipSelected(tester, 'Not paid this month'), isTrue);
      expect(find.text('Showing 2 of 4'), findsOneWidget);
    });

    testWidgets('the chip follows the clock the page was given', (
      tester,
    ) async {
      final (repo, _) = await seeded();
      var now = DateTime(2026, 5, 31, 23, 59, 59);
      await pumpLabour(tester, repo, clock: () => now);
      await tapChip(tester, 'Not paid this month');
      expect(shown(tester), unpaid, reason: 'Ramesh was paid on 3 May');

      // Midnight: June has no payments yet, so Ramesh joins the list. Typing
      // makes the page build again.
      now = DateTime(2026, 6, 1);
      await type(tester, 'a');
      await type(tester, '');

      expect(shown(tester), ['Mahesh', 'Ramesh', 'suresh']);
    });

    testWidgets('without a clock the page uses the device time', (
      tester,
    ) async {
      final (repo, _) = await buildFlakyRepository();
      await repo.saveLabour(
        worker(
          'a',
          'Paid Now',
          payments: [SalaryPayment(id: 'p', amount: 1, paidAt: DateTime.now())],
        ),
      );
      await repo.saveLabour(worker('b', 'Never Paid'));
      await pumpLabour(tester, repo, realClock: true);

      await tapChip(tester, 'Not paid this month');

      expect(find.text('Never Paid'), findsOneWidget);
      expect(find.text('Paid Now'), findsNothing);
    });

    testWidgets('search by name, case and spaces, and by phone', (
      tester,
    ) async {
      final (repo, _) = await seeded();
      await pumpLabour(tester, repo);

      await type(tester, '  MAHESH ');
      expect(shown(tester), ['Mahesh']);

      await type(tester, '+91 98470 12345');
      expect(shown(tester), ['Ramesh']);

      await type(tester, '9876543210');
      expect(shown(tester), ['Mahesh']);
    });

    testWidgets('a search narrows the chip\'s list', (tester) async {
      final (repo, _) = await seeded();
      await pumpLabour(tester, repo);
      await tapChip(tester, 'Has overtime');

      await type(tester, 'ram');
      expect(shown(tester), ['Ramesh']);

      await tapChip(tester, 'Not paid this month');
      expect(find.byType(NoMatchesState), findsOneWidget);
      expect(
        find.text("No workers not paid this month match 'ram'"),
        findsOneWidget,
      );
    });

    testWidgets('the count line and Clear appear only while something is '
        'active', (tester) async {
      final (repo, _) = await seeded();
      await pumpLabour(tester, repo);
      expect(find.textContaining('Showing'), findsNothing);

      await tapChip(tester, 'Has overtime');
      expect(find.text('Showing 2 of 4'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('list-filter-clear')));
      await tester.pumpAndSettle();

      expect(find.textContaining('Showing'), findsNothing);
      expect(shown(tester), all);
      expect(chipSelected(tester, 'All'), isTrue);
    });
  });

  group('the total card', () {
    testWidgets('shows the whole workforce and is not filtered', (
      tester,
    ) async {
      final (repo, _) = await seeded();
      await pumpLabour(tester, repo);
      expectTotalCard(tester);
      expect(repo.totalLabourPay, 4800);
      expect(find.text(Fmt.money(4800)), findsOneWidget);

      await tapChip(tester, 'Has overtime');
      expect(shown(tester), overtime);
      expectTotalCard(tester);

      await tapChip(tester, 'Not paid this month');
      expectTotalCard(tester);

      await type(tester, 'zzz');
      expect(find.byType(NoMatchesState), findsOneWidget);
      expectTotalCard(tester);
    });

    testWidgets('a single worker reads "1 worker"', (tester) async {
      final (repo, _) = await buildFlakyRepository();
      await repo.saveLabour(worker('l1', 'Ramesh'));
      await pumpLabour(tester, repo);

      expectTotalCard(tester, total: '1000', n: 1);
    });
  });

  group('add, edit and read-only are as before', () {
    testWidgets('a superuser sees the add button; it opens the empty form', (
      tester,
    ) async {
      final (repo, _) = await seeded();
      await pumpLabour(tester, repo);

      expect(find.byType(FloatingActionButton), findsOneWidget);

      await tester.tap(find.byType(FloatingActionButton));
      await tester.pumpAndSettle();

      final form = tester.widget<LabourFormPage>(find.byType(LabourFormPage));
      expect(form.labour, isNull);
    });

    testWidgets('tapping a filtered worker opens that worker', (tester) async {
      final (repo, _) = await seeded();
      await pumpLabour(tester, repo);
      await tapChip(tester, 'Has overtime');

      await tester.tap(find.text('Ramesh'));
      await tester.pumpAndSettle();

      final detail = tester.widget<LabourDetailPage>(
        find.byType(LabourDetailPage),
      );
      expect(detail.labourId, 'l1');
    });

    testWidgets('the add button stays while the filter hides everyone', (
      tester,
    ) async {
      final (repo, _) = await seeded();
      await pumpLabour(tester, repo);

      await type(tester, 'zzz');

      expect(find.byType(NoMatchesState), findsOneWidget);
      expect(find.byType(FloatingActionButton), findsOneWidget);
    });

    testWidgets('a read-only session has no add button but can search and '
        'filter, and opens a worker', (tester) async {
      final (repo, _) = await seeded();
      await pumpLabour(tester, repo, role: AppRole.user);

      expect(find.byType(FloatingActionButton), findsNothing);
      expect(shown(tester), all);

      await tapChip(tester, 'Not paid this month');
      expect(shown(tester), unpaid);
      await type(tester, 'sur');
      expect(shown(tester), ['suresh']);

      await tester.tap(find.text('suresh'));
      await tester.pumpAndSettle();
      expect(find.byType(LabourDetailPage), findsOneWidget);
    });
  });

  group('empty states', () {
    testWidgets('no labour at all is unchanged: the Add button, no search, '
        'chips or total card', (tester) async {
      final (repo, _) = await buildFlakyRepository();
      await pumpLabour(tester, repo);

      expect(find.text('No labour yet'), findsOneWidget);
      expect(find.text('Add Labour'), findsOneWidget);
      expect(find.byType(FloatingActionButton), findsNothing);
      expect(find.byType(NoMatchesState), findsNothing);
      expect(find.byType(TextField), findsNothing);
      expect(find.byType(FilterChip), findsNothing);
      expect(find.text('Total payout (salary + OT)'), findsNothing);
    });

    testWidgets('a read-only session sees no Add button when there is no '
        'labour', (tester) async {
      final repo = await buildTestRepository(canWrite: false);
      await pumpLabour(tester, repo, role: AppRole.user);

      expect(find.text('No labour yet'), findsOneWidget);
      expect(find.text('Add Labour'), findsNothing);
    });

    testWidgets('a search that matches nobody says "No matches", with Clear '
        'filters and no Add button', (tester) async {
      final (repo, _) = await seeded();
      await pumpLabour(tester, repo);

      await type(tester, 'zzz');

      expect(find.byType(NoMatchesState), findsOneWidget);
      expect(find.text('No matches'), findsOneWidget);
      expect(find.text("No workers match 'zzz'"), findsOneWidget);
      expect(find.text('Clear filters'), findsOneWidget);
      expect(find.text('Add Labour'), findsNothing);
      expect(find.text('No labour yet'), findsNothing);
    });

    testWidgets('Clear filters brings everyone back and empties the search', (
      tester,
    ) async {
      final (repo, _) = await seeded();
      await pumpLabour(tester, repo);
      await tapChip(tester, 'Has overtime');
      await type(tester, 'zzz');
      expect(find.text("No workers with overtime match 'zzz'"), findsOneWidget);

      await tester.tap(find.text('Clear filters'));
      await tester.pumpAndSettle();

      expect(searchText(tester), '');
      expect(chipSelected(tester, 'All'), isTrue);
      expect(shown(tester), all);
      expect(find.byType(NoMatchesState), findsNothing);
    });

    testWidgets('a chip with nobody in it says so', (tester) async {
      final (repo, _) = await buildFlakyRepository();
      await repo.saveLabour(worker('l1', 'Ramesh', salary: 0));
      await pumpLabour(tester, repo);

      await tapChip(tester, 'Not paid this month');
      expect(find.text('No unpaid salaries this month'), findsOneWidget);

      await tapChip(tester, 'Has overtime');
      expect(find.text('No workers have overtime'), findsOneWidget);
      expect(find.text('Add Labour'), findsNothing);
    });

    testWidgets('a filtered-empty list can still be pulled', (tester) async {
      final (repo, ds) = await seeded();
      await pumpLabour(tester, repo);
      await type(tester, 'zzz');
      expect(find.byType(NoMatchesState), findsOneWidget);

      ds.failMasterReads = true;
      await pull(tester);

      expect(find.text('simulated reload outage'), findsOneWidget);
      expect(find.byType(NoMatchesState), findsOneWidget);
      await flushToast(tester);
    });
  });

  group('the filter is the page\'s, and survives', () {
    testWidgets('a pull-to-refresh', (tester) async {
      final (repo, _) = await seeded();
      await pumpLabour(tester, repo);
      await tapChip(tester, 'Has overtime');
      await type(tester, 'esh');

      await pull(tester);

      expect(chipSelected(tester, 'Has overtime'), isTrue);
      expect(searchText(tester), 'esh');
      expect(shown(tester), overtime);
    });

    testWidgets('a failed pull', (tester) async {
      final (repo, ds) = await seeded();
      await pumpLabour(tester, repo);
      await tapChip(tester, 'Not paid this month');

      ds.failMasterReads = true;
      await pull(tester);

      expect(find.text('simulated reload outage'), findsOneWidget);
      expect(chipSelected(tester, 'Not paid this month'), isTrue);
      expect(shown(tester), unpaid);
      await flushToast(tester);
    });

    testWidgets('recording a payment moves a worker out of Not paid this '
        'month', (tester) async {
      final (repo, _) = await seeded();
      await pumpLabour(tester, repo);
      await tapChip(tester, 'Not paid this month');
      expect(shown(tester), unpaid);

      await repo.recordLabourPayment(
        'l2',
        SalaryPayment(id: 'sp9', amount: 2000, paidAt: DateTime(2026, 5, 10)),
      );
      await tester.pumpAndSettle();

      expect(shown(tester), ['Mahesh']);
      expect(chipSelected(tester, 'Not paid this month'), isTrue);
      expect(find.text('Showing 1 of 4'), findsOneWidget);
      expectTotalCard(tester);
    });

    testWidgets('deleting that payment brings the worker back', (tester) async {
      final (repo, _) = await seeded();
      await pumpLabour(tester, repo);
      await tapChip(tester, 'Not paid this month');
      await repo.recordLabourPayment(
        'l2',
        SalaryPayment(id: 'sp9', amount: 2000, paidAt: DateTime(2026, 5, 10)),
      );
      await tester.pumpAndSettle();
      expect(shown(tester), ['Mahesh']);

      await repo.deleteLabourPayment('l2', 'sp9');
      await tester.pumpAndSettle();

      expect(shown(tester), unpaid);
    });

    testWidgets('other writes: a new worker joins, an edit changes the '
        'overtime list, the total card follows', (tester) async {
      final (repo, _) = await seeded();
      await pumpLabour(tester, repo);
      await tapChip(tester, 'Has overtime');

      await repo.saveLabour(worker('l5', 'Zoya', otHours: 1));
      await tester.pumpAndSettle();
      expect(shown(tester), [...overtime, 'Zoya']);
      expect(chipSelected(tester, 'Has overtime'), isTrue);
      expectTotalCard(tester, total: '5850', n: 5);

      await repo.saveLabour(worker('l1', 'Ramesh', otHours: 0, salary: 1000));
      await tester.pumpAndSettle();
      expect(shown(tester), ['Mahesh', 'Zoya']);
    });

    testWidgets('a write keeps the search too', (tester) async {
      final (repo, _) = await seeded();
      await pumpLabour(tester, repo);
      await type(tester, 'esh');

      await repo.saveLabour(worker('l5', 'Zoya'));
      await tester.pumpAndSettle();

      expect(searchText(tester), 'esh');
      expect(shown(tester), ['Dinesh', 'Mahesh', 'Ramesh', 'suresh']);
      expect(find.text('Zoya'), findsNothing);
    });
  });
}
