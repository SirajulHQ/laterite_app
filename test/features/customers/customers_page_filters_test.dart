import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:quarry_manager/core/apptheme/apptheme.dart';
import 'package:quarry_manager/core/data/local_store.dart';
import 'package:quarry_manager/core/enums/enums.dart';
import 'package:quarry_manager/core/widgets/app_widgets.dart';
import 'package:quarry_manager/features/auth/model/auth_session.dart';
import 'package:quarry_manager/features/customers/model/customer.dart';
import 'package:quarry_manager/features/customers/view/customers_page.dart';
import 'package:quarry_manager/features/loading/controller/quarry_repository.dart';
import 'package:quarry_manager/features/payments/model/payment.dart';

import '../../helpers/fake_data_source.dart';
import '../../helpers/flaky_read_data_source.dart';

/// Due values are real unpaid loads. Opening balances and advances were
/// retired in 0049.
void main() {
  // name -> unpaid load total. Owing (> 0.5): Alpha 1000, Delta 200, Zeta 0.6.
  // Settled: Beta 0, Epsilon 0.4, Gamma 0.
  final people = <String, double>{
    'Alpha Traders': 1000,
    'Beta Movers': 0,
    'Gamma Stones': 0,
    'Delta Co': 200,
    'Epsilon': 0.4,
    'Zeta': 0.6,
  };
  final alphabetical = [
    'Alpha Traders',
    'Beta Movers',
    'Delta Co',
    'Epsilon',
    'Gamma Stones',
    'Zeta',
  ];

  String idOf(String name) => 'c-${name.split(' ').first.toLowerCase()}';

  final loadIds = Expando<Map<String, String>>();

  Future<void> seed(QuarryRepository repo, Map<String, double> who) async {
    final ids = loadIds[repo] ??= <String, String>{};
    for (final entry in who.entries) {
      final customerId = idOf(entry.key);
      await repo.saveCustomer(
        Customer(
          id: customerId,
          name: entry.key,
          phone: entry.key == 'Alpha Traders' ? '9847012345' : '',
          createdAt: DateTime(2026, 1, 1),
        ),
      );
      if (entry.value > 0) {
        final load = await repo.createLoad(
          customerId: customerId,
          truckId: 't1',
          productId: 'p1',
          driverName: '',
          driverPhone: '',
          quantity: 1,
          unit: 'truckLoad',
          rate: entry.value,
          totalAmount: entry.value,
          paymentStatus: PaymentStatus.credit,
          paymentMethod: PaymentMethod.cash,
          paidAmount: 0,
          loadedAt: DateTime(2026, 1, 1),
        );
        ids[entry.key] = load.id;
      }
    }
  }

  Future<(QuarryRepository, FlakyReadDataSource)> seeded([
    Map<String, double>? who,
  ]) async {
    final built = await buildFlakyRepository();
    await seed(built.$1, who ?? people);
    return built;
  }

  Future<void> bigScreen(WidgetTester tester) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  Future<void> pumpCustomers(
    WidgetTester tester,
    QuarryRepository repo, {
    AppRole role = AppRole.superuser,
    bool settle = true,
  }) async {
    await bigScreen(tester);
    await tester.pumpWidget(
      wrapWithScopes(
        repository: repo,
        role: role,
        child: const CustomersPage(),
      ),
    );
    if (settle) {
      await tester.pumpAndSettle();
    } else {
      await tester.pump();
    }
  }

  Future<void> pull(WidgetTester tester) async {
    await tester.drag(find.byType(ListView).first, const Offset(0, 400));
    await tester.pumpAndSettle();
  }

  Future<void> flushToast(WidgetTester tester) =>
      tester.pump(const Duration(seconds: 4));

  // ── Filter pills ──────────────────────────────────────────────────────────
  // The All / Due / Clear pills carry stable keys. Their state is read from the
  // label colour: white when selected, the tertiary grey when disabled, the
  // primary text colour when enabled-but-unselected.
  Finder chip(String which) => find.byKey(ValueKey('customer-filter-$which'));

  Color pillColor(WidgetTester tester, String which) {
    final text = find.descendant(of: chip(which), matching: find.byType(Text));
    return tester.widget<Text>(text).style!.color!;
  }

  bool chipSelected(WidgetTester tester, String which) =>
      pillColor(tester, which) == Colors.white;

  bool chipEnabled(WidgetTester tester, String which) =>
      pillColor(tester, which) != AppThemeColors.light.textTertiary;

  Future<void> tapChip(WidgetTester tester, String which) async {
    await tester.tap(chip(which));
    await tester.pumpAndSettle();
  }

  Future<void> type(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(TextField), text);
    await tester.pumpAndSettle();
  }

  String searchText(WidgetTester tester) =>
      tester.widget<TextField>(find.byType(TextField)).controller!.text;

  /// The customers on screen, top to bottom.
  List<String> shown(WidgetTester tester, [Iterable<String>? candidates]) {
    final found = [
      for (final n in candidates ?? [...people.keys, 'Eta'])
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

  Finder tileOf(String name) =>
      find.ancestor(of: find.text(name), matching: find.byType(InkWell));

  Finder inTile(String name, String text) =>
      find.descendant(of: tileOf(name), matching: find.text(text));

  group('the pills', () {
    testWidgets('All lists everyone, alphabetically and case-insensitively', (
      tester,
    ) async {
      final (repo, _) = await seeded();
      await pumpCustomers(tester, repo);

      expect(shown(tester), alphabetical);
      expect(chipSelected(tester, 'all'), isTrue);
    });

    testWidgets('Due shows only people who owe, largest amount first', (
      tester,
    ) async {
      final (repo, _) = await seeded();
      await pumpCustomers(tester, repo);

      await tapChip(tester, 'due');

      expect(shown(tester), ['Alpha Traders', 'Delta Co', 'Zeta']);
      expect(inTile('Alpha Traders', 'Due'), findsOneWidget);
      expect(chipSelected(tester, 'due'), isTrue);
    });

    testWidgets('Clear includes customers at 0.5 or less, alphabetically', (
      tester,
    ) async {
      final (repo, _) = await seeded();
      await pumpCustomers(tester, repo);

      await tapChip(tester, 'clear');

      expect(shown(tester), ['Beta Movers', 'Epsilon', 'Gamma Stones']);
      expect(inTile('Gamma Stones', 'Clear'), findsOneWidget);
    });

    testWidgets('a search narrows the pill\'s list', (tester) async {
      final (repo, _) = await seeded();
      await pumpCustomers(tester, repo);
      await tapChip(tester, 'due');

      await type(tester, 'a');

      // Alpha Traders, Delta Co and Zeta all contain an "a".
      expect(shown(tester), ['Alpha Traders', 'Delta Co', 'Zeta']);

      await type(tester, 'delta');

      expect(shown(tester), ['Delta Co']);
    });

    testWidgets('a phone typed with +91 and spaces finds the customer', (
      tester,
    ) async {
      final (repo, _) = await seeded();
      await pumpCustomers(tester, repo);

      await type(tester, '+91 98470 12345');

      expect(shown(tester), ['Alpha Traders']);
    });

    testWidgets('selecting Due then All restores the whole list', (
      tester,
    ) async {
      final (repo, _) = await seeded();
      await pumpCustomers(tester, repo);

      await tapChip(tester, 'due');
      expect(shown(tester), ['Alpha Traders', 'Delta Co', 'Zeta']);

      await tapChip(tester, 'all');

      expect(shown(tester), alphabetical);
      expect(chipSelected(tester, 'all'), isTrue);
    });
  });

  group('the sort control', () {
    testWidgets('Amount due orders the whole list largest first', (
      tester,
    ) async {
      final (repo, _) = await seeded();
      await pumpCustomers(tester, repo);

      await tester.tap(find.byTooltip('Sort'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Amount due').last);
      await tester.pumpAndSettle();

      // Everyone is still shown (All), now by balance: 1000, 200, 0.6, 0.4,
      // then the two clear customers alphabetically.
      expect(shown(tester), [
        'Alpha Traders',
        'Delta Co',
        'Zeta',
        'Epsilon',
        'Beta Movers',
        'Gamma Stones',
      ]);
    });
  });

  group('balances that have not arrived', () {
    testWidgets('while loading, Due and Clear are disabled and tiles show '
        '"…", not ₹0 and "Clear"', (tester) async {
      final (repo, ds) = await seeded();
      ds.balanceGate = Completer<void>();
      await pumpCustomers(tester, repo, settle: false);

      expect(chipEnabled(tester, 'all'), isTrue);
      expect(chipEnabled(tester, 'due'), isFalse);
      expect(chipEnabled(tester, 'clear'), isFalse);
      expect(find.text('…'), findsNWidgets(6));
      final list = find.byType(ListView);
      expect(
        find.descendant(of: list, matching: find.text('Clear')),
        findsNothing,
      );
      expect(
        find.descendant(of: list, matching: find.text('Due')),
        findsNothing,
      );
      expect(shown(tester), alphabetical, reason: 'the list is already there');

      await tester.tap(chip('due'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Balances loading'), findsOneWidget);
      expect(
        shown(tester),
        alphabetical,
        reason: 'a disabled pill does nothing',
      );

      // Search works without balances.
      await tester.enterText(find.byType(TextField), 'eps');
      await tester.pump();
      expect(shown(tester), ['Epsilon']);
      await tester.enterText(find.byType(TextField), '');
      await tester.pump();

      ds.balanceGate!.complete();
      await tester.pumpAndSettle();

      expect(chipEnabled(tester, 'due'), isTrue);
      expect(chipEnabled(tester, 'clear'), isTrue);
      expect(find.text('…'), findsNothing);
      expect(inTile('Alpha Traders', 'Due'), findsOneWidget);
      expect(inTile('Beta Movers', 'Clear'), findsOneWidget);
    });

    testWidgets('when they cannot be read, the pills stay disabled and tiles '
        'show "—"', (tester) async {
      final (repo, ds) = await seeded();
      ds.failSummaryReads = true;
      await pumpCustomers(tester, repo);

      expect(chipEnabled(tester, 'due'), isFalse);
      expect(chipEnabled(tester, 'clear'), isFalse);
      expect(find.text('—'), findsNWidgets(6));
      expect(find.text('…'), findsNothing);
      expect(shown(tester), alphabetical);
      expect(
        find.text('simulated total outage'),
        findsNothing,
        reason: 'the first read says nothing, as before',
      );

      await tester.tap(chip('clear'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Balances unavailable'), findsOneWidget);
      expect(find.text('Balances loading'), findsNothing);
    });

    testWidgets('a pull recovers from the dash', (tester) async {
      final (repo, ds) = await seeded();
      ds.failSummaryReads = true;
      await pumpCustomers(tester, repo);
      expect(find.text('—'), findsNWidgets(6));

      await pull(tester);
      expect(find.text('simulated total outage'), findsOneWidget);
      expect(find.text('—'), findsNWidgets(6), reason: 'still failing');
      await flushToast(tester);

      ds.failSummaryReads = false;
      await pull(tester);

      expect(find.text('—'), findsNothing);
      expect(chipEnabled(tester, 'due'), isTrue);
      expect(inTile('Alpha Traders', 'Due'), findsOneWidget);
    });

    testWidgets('a failed background reload keeps the balances and the '
        'pills', (tester) async {
      final (repo, ds) = await seeded();
      await pumpCustomers(tester, repo);
      await tapChip(tester, 'due');

      ds.failSummaryReads = true;
      await repo.refresh();
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();

      expect(chipEnabled(tester, 'due'), isTrue);
      expect(chipSelected(tester, 'due'), isTrue);
      expect(shown(tester), ['Alpha Traders', 'Delta Co', 'Zeta']);
      expect(find.text('—'), findsNothing);
    });
  });

  group('empty states', () {
    testWidgets('no customers at all is unchanged: the Add button, no search '
        'or pills', (tester) async {
      final (repo, _) = await buildFlakyRepository();
      await pumpCustomers(tester, repo);

      expect(find.text('No customers found'), findsOneWidget);
      expect(find.text('Add Customer'), findsOneWidget);
      expect(find.byType(NoMatchesState), findsNothing);
      expect(find.byType(TextField), findsNothing);
      expect(chip('all'), findsNothing);
    });

    testWidgets('a read-only session sees no Add button when there are no '
        'customers', (tester) async {
      final repo = await buildTestRepository(canWrite: false);
      await pumpCustomers(tester, repo, role: AppRole.user);

      expect(find.text('No customers found'), findsOneWidget);
      expect(find.text('Add Customer'), findsNothing);
    });

    testWidgets('a search that matches nobody says so, with Clear filters and '
        'no Add button', (tester) async {
      final (repo, _) = await seeded();
      await pumpCustomers(tester, repo);

      await type(tester, 'zzz');

      expect(find.byType(NoMatchesState), findsOneWidget);
      expect(find.text('No matches'), findsOneWidget);
      expect(find.text("No customers match 'zzz'"), findsOneWidget);
      expect(find.text('Clear filters'), findsOneWidget);
      expect(find.text('Add Customer'), findsNothing);
      expect(find.text('No customers found'), findsNothing);
    });

    testWidgets('Clear filters brings everyone back and empties the search', (
      tester,
    ) async {
      final (repo, _) = await seeded();
      await pumpCustomers(tester, repo);
      await tapChip(tester, 'due');
      await type(tester, 'zzz');
      expect(find.text("No customers owing match 'zzz'"), findsOneWidget);

      await tester.tap(find.text('Clear filters'));
      await tester.pumpAndSettle();

      expect(searchText(tester), '');
      expect(chipSelected(tester, 'all'), isTrue);
      expect(shown(tester), alphabetical);
      expect(find.byType(NoMatchesState), findsNothing);
    });

    testWidgets('Due with nobody owing says nobody owes anything', (
      tester,
    ) async {
      final (repo, _) = await seeded({'Beta Movers': 0, 'Gamma Stones': 0});
      await pumpCustomers(tester, repo);

      await tapChip(tester, 'due');

      expect(find.text('No customers owe anything'), findsOneWidget);
      expect(find.text('Clear filters'), findsOneWidget);
      expect(find.text('Add Customer'), findsNothing);
    });

    testWidgets('a filtered-empty list can still be pulled', (tester) async {
      final (repo, ds) = await seeded();
      await pumpCustomers(tester, repo);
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
      final (repo, ds) = await seeded();
      await pumpCustomers(tester, repo);
      await tapChip(tester, 'due');
      await type(tester, 'a');
      await type(tester, 'delta');
      final reads = ds.balancesCalls;

      await pull(tester);

      expect(ds.balancesCalls, greaterThan(reads), reason: 'the pull re-read');
      expect(chipSelected(tester, 'due'), isTrue);
      expect(searchText(tester), 'delta');
      expect(shown(tester), ['Delta Co']);
    });

    testWidgets('a failed pull', (tester) async {
      final (repo, ds) = await seeded();
      await pumpCustomers(tester, repo);
      await tapChip(tester, 'due');

      ds.failMasterReads = true;
      await pull(tester);

      expect(find.text('simulated reload outage'), findsOneWidget);
      expect(chipSelected(tester, 'due'), isTrue);
      expect(shown(tester), ['Alpha Traders', 'Delta Co', 'Zeta']);
      await flushToast(tester);
    });

    testWidgets('a repository write: a new customer joins, a payment moves '
        'one out', (tester) async {
      final (repo, _) = await seeded();
      await pumpCustomers(tester, repo);
      await tapChip(tester, 'due');

      // A newly added customer is clear until a real load creates debt.
      await repo.saveCustomer(
        Customer(id: 'c-eta', name: 'Eta', createdAt: DateTime(2026, 1, 2)),
      );
      await tester.pump();
      expect(shown(tester), ['Alpha Traders', 'Delta Co', 'Zeta']);
      expect(chipSelected(tester, 'due'), isTrue);

      final eta = await repo.createLoad(
        customerId: 'c-eta',
        truckId: 't1',
        productId: 'p1',
        driverName: '',
        driverPhone: '',
        quantity: 1,
        unit: 'truckLoad',
        rate: 50,
        totalAmount: 50,
        paymentStatus: PaymentStatus.credit,
        paymentMethod: PaymentMethod.cash,
        paidAmount: 0,
        loadedAt: DateTime(2026, 1, 2),
      );
      (loadIds[repo] ??= <String, String>{})['Eta'] = eta.id;

      // The server's answer arrives after the window.
      await tester.pump(const Duration(milliseconds: 1100));
      await tester.pumpAndSettle();
      expect(shown(tester), ['Alpha Traders', 'Delta Co', 'Eta', 'Zeta']);

      // Alpha pays in full: after the reload they are no longer owing.
      await repo.recordPayment(
        Payment(
          id: 'pay-1',
          customerId: idOf('Alpha Traders'),
          loadId: loadIds[repo]!["Alpha Traders"]!,
          amount: 1000,
          method: PaymentMethod.cash,
          paidAt: DateTime(2026, 4, 1),
        ),
      );
      await tester.pump(const Duration(milliseconds: 1100));
      await tester.pumpAndSettle();

      expect(shown(tester), ['Delta Co', 'Eta', 'Zeta']);
      expect(chipSelected(tester, 'due'), isTrue);
    });

    testWidgets('switching tabs: the page sits in an IndexedStack', (
      tester,
    ) async {
      final (repo, _) = await seeded();
      await bigScreen(tester);
      final tab = ValueNotifier<int>(0);
      addTearDown(tab.dispose);
      await tester.pumpWidget(
        wrapWithScopes(
          repository: repo,
          role: AppRole.superuser,
          child: ValueListenableBuilder<int>(
            valueListenable: tab,
            builder: (context, index, _) => IndexedStack(
              index: index,
              children: const [
                CustomersPage(),
                Center(child: Text('Other')),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tapChip(tester, 'due');
      await type(tester, 'delta');

      tab.value = 1;
      await tester.pumpAndSettle();
      expect(find.text('Other'), findsOneWidget);
      tab.value = 0;
      await tester.pumpAndSettle();

      expect(chipSelected(tester, 'due'), isTrue);
      expect(searchText(tester), 'delta');
      expect(shown(tester), ['Delta Co']);
    });
  });

  group('requests', () {
    testWidgets('a burst of notifications causes ONE balances read', (
      tester,
    ) async {
      final (repo, ds) = await seeded();
      await pumpCustomers(tester, repo);
      final reads = ds.balancesCalls;

      for (var i = 0; i < 5; i++) {
        await repo.refresh();
      }
      await tester.pump(const Duration(milliseconds: 500));
      expect(ds.balancesCalls, reads, reason: 'still inside the window');

      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();
      expect(ds.balancesCalls, reads + 1);

      await tester.pump(const Duration(seconds: 5));
      expect(ds.balancesCalls, reads + 1, reason: 'nothing more pending');
    });

    testWidgets('typing and choosing pills cause no request', (tester) async {
      final (repo, ds) = await seeded();
      await pumpCustomers(tester, repo);
      final balances = ds.balancesCalls;
      final summaries = ds.summaryCalls;

      await type(tester, 'alp');
      await tapChip(tester, 'due');
      await tapChip(tester, 'clear');
      await type(tester, '');
      await tapChip(tester, 'all');
      await tester.pump(const Duration(seconds: 3));

      expect(ds.balancesCalls, balances);
      expect(ds.summaryCalls, summaries);
    });

    testWidgets('leaving the page cancels a pending reload', (tester) async {
      final (repo, ds) = await seeded();
      await pumpCustomers(tester, repo);
      final reads = ds.balancesCalls;

      await repo.refresh();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 3));

      expect(ds.balancesCalls, reads);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the newest answer wins: an older, slower response cannot '
        'overwrite it', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final ds = _ManualBalances(await LocalStore.create());
      final repo = QuarryRepository(ds, canWrite: true);
      await repo.init();
      await seed(repo, people);
      await pumpCustomers(tester, repo);
      expect(inTile('Alpha Traders', 'Due'), findsOneWidget);

      ds.manual = true;
      await repo.refresh();
      await tester.pump(const Duration(milliseconds: 1100)); // read #2 starts
      await repo.refresh();
      await tester.pump(const Duration(milliseconds: 1100)); // read #3 starts
      expect(ds.pending, hasLength(2));

      // The newer read answers first: Alpha has paid.
      ds.pending[1].complete(_rows({'c-alpha': 0}));
      await tester.pumpAndSettle();
      expect(inTile('Alpha Traders', 'Clear'), findsOneWidget);

      // The older read answers late, with the old figure.
      ds.pending[0].complete(_rows({'c-alpha': 1000}));
      await tester.pumpAndSettle();

      expect(
        inTile('Alpha Traders', 'Clear'),
        findsOneWidget,
        reason: 'the stale answer was dropped',
      );
      expect(inTile('Alpha Traders', 'Due'), findsNothing);
    });
  });
}

List<Map<String, dynamic>> _rows(Map<String, double> outstanding) => [
  for (final e in outstanding.entries)
    {'customer_id': e.key, 'outstanding': e.value},
];

/// Answers balance reads when the test says so, so two reads can be in flight
/// at once and finish in either order.
class _ManualBalances extends FlakyReadDataSource {
  _ManualBalances(super.store);

  bool manual = false;
  final pending = <Completer<List<Map<String, dynamic>>>>[];

  @override
  Future<List<Map<String, dynamic>>> readCustomerBalances() {
    if (!manual) return super.readCustomerBalances();
    final completer = Completer<List<Map<String, dynamic>>>();
    pending.add(completer);
    return completer.future;
  }
}
