import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:quarry_manager/core/data/quarry_data_source.dart';
import 'package:quarry_manager/core/enums/enums.dart';
import 'package:quarry_manager/core/utils/formatters.dart';
import 'package:quarry_manager/core/widgets/app_widgets.dart';
import 'package:quarry_manager/features/auth/model/auth_session.dart';
import 'package:quarry_manager/features/loading/controller/quarry_repository.dart';
import 'package:quarry_manager/features/sales/view/load_detail_page.dart';

import '../../helpers/detail_host.dart';
import '../../helpers/flaky_read_data_source.dart';
import '../../helpers/load_seed.dart';

/// Load detail reads its load by id from the server. Everything that used to
/// work from the repository's in-memory list has to work without it.
void main() {
  const gone = 'This load no longer exists';

  Future<(QuarryRepository, FlakyReadDataSource)> seeded() async {
    final (repo, ds) = await buildFlakyRepository();
    await seedMasters(repo);
    return (repo, ds);
  }

  group('a load that exists only in the data source', () {
    testWidgets('opens by id, with names from the masters', (tester) async {
      final (repo, ds) = await seeded();
      await ds.createLoad(dataSourceLoad('server-only', total: 750));

      await pumpOpened(
        tester,
        repo,
        const LoadDetailPage(loadId: 'server-only'),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('Load #'), findsOneWidget);
      expect(
        find.text('Alpha Traders'),
        findsOneWidget,
        reason: 'customer name',
      );
      expect(
        find.text('KL-01-AA-1111'),
        findsOneWidget,
        reason: 'truck number',
      );
      expect(find.text('Laterite'), findsOneWidget, reason: 'product name');
      expect(find.text(Fmt.money(750)), findsWidgets);
      expect(find.text(gone), findsNothing);
      expect(ds.loadByIdCalls, 1);
    });
  });

  group('states', () {
    testWidgets('loading shows the title and a progress indicator', (
      tester,
    ) async {
      final (repo, ds) = await seeded();
      await ds.createLoad(dataSourceLoad('l1'));
      ds.byIdGate = Completer<void>();

      await pumpOpened(tester, repo, const LoadDetailPage(loadId: 'l1'));

      expect(find.text('Load Details'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.text('Alpha Traders'), findsNothing);

      ds.byIdGate!.complete();
      await tester.pumpAndSettle();
      expect(find.text('Alpha Traders'), findsOneWidget);
    });

    testWidgets('a failed first load shows the error with Retry', (
      tester,
    ) async {
      final (repo, ds) = await seeded();
      await ds.createLoad(dataSourceLoad('l1'));
      ds.failByIdReads = true;

      await pumpOpened(tester, repo, const LoadDetailPage(loadId: 'l1'));
      await tester.pumpAndSettle();

      expect(find.text('Could not load'), findsOneWidget);
      expect(find.text('simulated by-id outage'), findsOneWidget);
      expect(find.widgetWithText(ElevatedButton, 'Retry'), findsOneWidget);

      ds.failByIdReads = false;
      await tester.tap(find.widgetWithText(ElevatedButton, 'Retry'));
      await tester.pumpAndSettle();
      expect(find.text('Alpha Traders'), findsOneWidget);
      expect(find.text('Could not load'), findsNothing);
    });

    testWidgets('an id the server does not have shows not found with Back', (
      tester,
    ) async {
      final (repo, _) = await seeded();

      await pumpOpened(tester, repo, const LoadDetailPage(loadId: 'nope'));
      await tester.pumpAndSettle();

      expect(find.text(gone), findsOneWidget);
      expect(find.widgetWithText(ElevatedButton, 'Back'), findsOneWidget);
      await tester.tap(find.widgetWithText(ElevatedButton, 'Back'));
      await tester.pumpAndSettle();
      expect(find.text('open'), findsOneWidget);
    });

    testWidgets('a row passed in shows at once and is then re-read', (
      tester,
    ) async {
      final (repo, ds) = await seeded();
      final created = (await seedTruckLoads(repo, count: 1)).single;
      ds.byIdGate = Completer<void>();

      await pumpOpened(
        tester,
        repo,
        LoadDetailPage(loadId: created.id, initial: created),
      );

      // The read is still held, and the page is already up.
      expect(find.text('Alpha Traders'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(ds.loadByIdCalls, 1, reason: 're-read started straight away');

      ds.byIdGate!.complete();
      await tester.pumpAndSettle();
      expect(find.text('Alpha Traders'), findsOneWidget);
    });
  });

  group('staying current', () {
    testWidgets('an edit made elsewhere shows after a quiet reload', (
      tester,
    ) async {
      final (repo, _) = await seeded();
      final load = (await seedTruckLoads(repo, count: 1)).single;
      await repo.updateLoad(load.copyWith(notes: 'first note'));

      await pumpOpened(tester, repo, LoadDetailPage(loadId: load.id));
      await tester.pumpAndSettle();
      expect(find.text('first note'), findsOneWidget);

      // The edit form's save: a write through the repository, which notifies.
      await repo.updateLoad(
        load.copyWith(notes: 'edited note', totalAmount: 2222),
      );

      // Nothing yet: the reload waits for the window to close...
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('first note'), findsOneWidget);
      // ...then the page reads the load again and shows the new values.
      await tester.pump(const Duration(milliseconds: 900));
      await tester.pumpAndSettle();
      expect(find.text('edited note'), findsOneWidget);
      expect(find.text('first note'), findsNothing);
      expect(find.text(Fmt.money(2222)), findsWidgets);
    });

    testWidgets('a payment recorded from the page updates paid and status', (
      tester,
    ) async {
      final (repo, _) = await seeded();
      final load = (await seedTruckLoads(repo, count: 1, base: 1000)).single;
      await pumpOpened(tester, repo, LoadDetailPage(loadId: load.id));
      await tester.pumpAndSettle();
      expect(
        tester.widget<PaymentStatusChip>(find.byType(PaymentStatusChip)).status,
        PaymentStatus.credit,
      );

      final balanceAction = find.textContaining('Balance:');
      await tester.scrollUntilVisible(
        balanceAction,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(balanceAction);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save Payment'));
      await tester.pumpAndSettle();

      // Back on the load; the quiet reload lands within the window.
      expect(find.textContaining('Load #'), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      await tester.drag(find.byType(ListView).first, const Offset(0, 1000));
      await tester.pumpAndSettle();
      expect(
        tester.widget<PaymentStatusChip>(find.byType(PaymentStatusChip)).status,
        PaymentStatus.paid,
      );
      expect(
        find.textContaining('Balance:'),
        findsNothing,
        reason: 'nothing left to collect',
      );
    });

    testWidgets('a failed background reload keeps the page and says nothing', (
      tester,
    ) async {
      final (repo, ds) = await seeded();
      final load = (await seedTruckLoads(repo, count: 1)).single;
      await pumpOpened(tester, repo, LoadDetailPage(loadId: load.id));
      await tester.pumpAndSettle();

      ds.failByIdReads = true;
      await repo.refresh();
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();

      expect(find.text('Alpha Traders'), findsOneWidget);
      expect(find.text('Could not load'), findsNothing);
      expect(find.text('simulated by-id outage'), findsNothing);
    });

    testWidgets('a load deleted elsewhere switches to not found, no toast', (
      tester,
    ) async {
      final (repo, ds) = await seeded();
      final load = (await seedTruckLoads(repo, count: 1)).single;
      await pumpOpened(tester, repo, LoadDetailPage(loadId: load.id));
      await tester.pumpAndSettle();

      await ds.softDelete(QuarryCollection.loads, load.id); // another device
      await repo.refresh();
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();

      expect(find.text(gone), findsOneWidget);
      expect(find.text('Alpha Traders'), findsNothing);
      expect(find.widgetWithText(ElevatedButton, 'Back'), findsOneWidget);
    });

    testWidgets('a load restored afterwards comes back on the open page', (
      tester,
    ) async {
      final (repo, ds) = await seeded();
      final load = (await seedTruckLoads(repo, count: 1)).single;
      await pumpOpened(tester, repo, LoadDetailPage(loadId: load.id));
      await tester.pumpAndSettle();
      await ds.softDelete(QuarryCollection.loads, load.id);
      await repo.refresh();
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(find.text(gone), findsOneWidget);

      await ds.writeLoads([load.toJson()]);
      await repo.refresh();
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();

      expect(find.text(gone), findsNothing);
      expect(find.text('Alpha Traders'), findsOneWidget);
    });

    testWidgets('a pull shows a change made elsewhere', (tester) async {
      final (repo, ds) = await seeded();
      final load = (await seedTruckLoads(repo, count: 1)).single;
      await pumpOpened(tester, repo, LoadDetailPage(loadId: load.id));
      await tester.pumpAndSettle();

      await ds.writeLoads([
        load.copyWith(notes: 'from another phone').toJson(),
      ]);
      await tester.drag(find.byType(ListView).first, const Offset(0, 400));
      await tester.pumpAndSettle();

      expect(find.text('from another phone'), findsOneWidget);
    });

    testWidgets('a failed pull keeps the page and shows ONE toast', (
      tester,
    ) async {
      final (repo, ds) = await seeded();
      final load = (await seedTruckLoads(repo, count: 1)).single;
      await pumpOpened(tester, repo, LoadDetailPage(loadId: load.id));
      await tester.pumpAndSettle();

      ds.failByIdReads = true;
      await tester.drag(find.byType(ListView).first, const Offset(0, 400));
      await tester.pumpAndSettle();

      expect(find.text('simulated by-id outage'), findsOneWidget);
      expect(find.text('Alpha Traders'), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
    });
  });

  group('deleting from the page', () {
    testWidgets('closes the page and never flashes not found', (tester) async {
      final (repo, ds) = await seeded();
      final load = (await seedTruckLoads(repo, count: 1)).single;
      await pumpOpened(tester, repo, LoadDetailPage(loadId: load.id));
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.delete_outline));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ElevatedButton, 'Delete Load'));

      // Frame by frame through the pop and well past the reload window.
      for (var i = 0; i < 25; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.text(gone), findsNothing, reason: 'frame $i');
      }
      await tester.pumpAndSettle();

      expect(find.text('open'), findsOneWidget, reason: 'the page closed');
      expect(await ds.readLoads(), isEmpty, reason: 'and the load is gone');
      expect(find.text(gone), findsNothing);
    });
  });

  group('read-only', () {
    testWidgets('sees the same page without write controls', (tester) async {
      final (_, ds) = await seeded();
      await ds.createLoad(dataSourceLoad('l1', total: 750));
      final readOnly = QuarryRepository(ds, canWrite: false);
      await readOnly.init();

      await pumpOpened(
        tester,
        readOnly,
        const LoadDetailPage(loadId: 'l1'),
        role: AppRole.user,
      );
      await tester.pumpAndSettle();

      expect(find.text('Alpha Traders'), findsOneWidget);
      expect(find.text(Fmt.money(750)), findsWidgets);
      expect(find.byIcon(Icons.edit_outlined), findsNothing);
      expect(find.byIcon(Icons.delete_outline), findsNothing);
      expect(find.text('Collect'), findsNothing);
      expect(find.text('New Load'), findsNothing);
      expect(
        find.text('Challan'),
        findsOneWidget,
        reason: 'reading is allowed',
      );
    });

    testWidgets('can still pull to refresh', (tester) async {
      final (_, ds) = await seeded();
      await ds.createLoad(dataSourceLoad('l1', total: 750));
      final readOnly = QuarryRepository(ds, canWrite: false);
      await readOnly.init();
      await pumpOpened(
        tester,
        readOnly,
        const LoadDetailPage(loadId: 'l1'),
        role: AppRole.user,
      );
      await tester.pumpAndSettle();

      ds.failByIdReads = true;
      await tester.drag(find.byType(ListView).first, const Offset(0, 400));
      await tester.pumpAndSettle();

      expect(find.text('simulated by-id outage'), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
    });
  });
}
