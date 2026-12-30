import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:quarry_manager/features/auth/model/auth_session.dart';
import 'package:quarry_manager/features/challan/view/challan_page.dart';
import 'package:quarry_manager/features/customers/view/customer_detail_page.dart';
import 'package:quarry_manager/features/loading/controller/quarry_repository.dart';
import 'package:quarry_manager/features/loading/model/load_entry.dart';
import 'package:quarry_manager/features/sales/view/load_form_page.dart';
import 'package:quarry_manager/features/sales/view/load_detail_page.dart';
import 'package:quarry_manager/features/sales/view/sales_history_page.dart';
import 'package:quarry_manager/features/sales/widgets/load_list_tile.dart';
import 'package:quarry_manager/features/trucks/view/truck_detail_page.dart';

import '../../helpers/detail_host.dart';
import '../../helpers/fake_data_source.dart';
import '../../helpers/flaky_read_data_source.dart';
import '../../helpers/load_seed.dart';

/// A load shows the product name it was created with. Renaming the product,
/// or soft-deleting it, never changes what an old load displays.
void main() {
  const frozen = 'Laterite';
  const renamed = 'Renamed Murram';

  Future<(QuarryRepository, LoadEntry)> seededWithLoad() async {
    final (repo, _) = await buildFlakyRepository();
    await seedMasters(repo);
    final load = (await seedTruckLoads(repo, count: 1)).single;
    return (repo, load);
  }

  Future<void> renameProduct(QuarryRepository repo) async {
    await repo.saveProduct(repo.productById('p1')!.copyWith(name: renamed));
    expect(repo.productById('p1')!.name, renamed, reason: 'really renamed');
  }

  Future<void> deleteProduct(QuarryRepository repo) async {
    await repo.deleteProduct('p1');
    expect(repo.productById('p1'), isNull, reason: 'really gone');
  }

  Future<void> pumpScreen(
    WidgetTester tester,
    QuarryRepository repo,
    Widget screen,
  ) async {
    await tester.pumpWidget(
      wrapWithScopes(repository: repo, role: AppRole.superuser, child: screen),
    );
    await tester.pumpAndSettle();
  }

  void expectFrozen() {
    expect(find.textContaining(renamed), findsNothing);
  }

  test('the load is created with the product name on it', () async {
    final (_, load) = await seededWithLoad();
    expect(load.productName, frozen);
  });

  group('after the product is renamed', () {
    testWidgets('load detail shows the name the load was created with', (
      tester,
    ) async {
      final (repo, load) = await seededWithLoad();
      await renameProduct(repo);

      await pumpOpened(tester, repo, LoadDetailPage(loadId: load.id));
      await tester.pumpAndSettle();

      expect(find.text(frozen), findsOneWidget);
      expectFrozen();
    });

    testWidgets('sales history tile', (tester) async {
      final (repo, _) = await seededWithLoad();
      await renameProduct(repo);

      await pumpScreen(tester, repo, const SalesHistoryPage());

      expect(find.byType(LoadListTile), findsOneWidget);
      expect(find.textContaining('$frozen · '), findsOneWidget);
      expectFrozen();
    });

    // The redesigned Recent Trips row is titled by customer and challan, as in
    // the reference, and shows no product name; it must still list the load
    // and never show the renamed product.
    testWidgets('truck detail tile', (tester) async {
      final (repo, load) = await seededWithLoad();
      await renameProduct(repo);

      await pumpScreen(tester, repo, const TruckDetailPage(truckId: 't1'));

      expect(
        find.text('Alpha Traders · #${load.challanNumber}'),
        findsOneWidget,
      );
      expectFrozen();
    });

    testWidgets('customer ledger row', (tester) async {
      final (repo, _) = await seededWithLoad();
      await renameProduct(repo);

      await pumpScreen(
        tester,
        repo,
        const CustomerDetailPage(customerId: 'c1'),
      );
      await tester.tap(find.text('Ledger'));
      await tester.pumpAndSettle();

      expect(find.textContaining(frozen), findsOneWidget);
      expectFrozen();
    });

    testWidgets('challan is built from the load, with the original name', (
      tester,
    ) async {
      final (repo, load) = await seededWithLoad();
      await renameProduct(repo);
      final built = <LoadEntry>[];

      await pumpOpened(
        tester,
        repo,
        ChallanPage(
          loadId: load.id,
          pdfBuilder:
              ({
                required load,
                customer,
                truck,
                quarryName,
                quarryAddress,
                quarryPhone,
                quarryGstin,
              }) async {
                built.add(load);
                return Future.value(_emptyPdf);
              },
        ),
      );
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }

      expect(built, isNotEmpty, reason: 'the challan was built');
      expect(
        built.every((l) => l.productName == frozen),
        isTrue,
        reason: 'every build carried the frozen name, not "$renamed"',
      );
    });

    testWidgets('the edit form shows the frozen name in its locked row', (
      tester,
    ) async {
      final (repo, load) = await seededWithLoad();
      await renameProduct(repo);
      tester.view.physicalSize = const Size(800, 2800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await pumpOpened(tester, repo, LoadFormPage.edit(load));
      await tester.pumpAndSettle();

      expect(
        find.descendant(
          of: find.byKey(const ValueKey('locked-Material / quality')),
          matching: find.text(frozen),
        ),
        findsOneWidget,
      );
      expectFrozen();
    });

    testWidgets('a load created after the rename carries the new name', (
      tester,
    ) async {
      final (repo, _) = await seededWithLoad();
      await renameProduct(repo);

      final fresh = (await seedTruckLoads(
        repo,
        count: 1,
        start: DateTime(2026, 5, 1),
      )).single;

      expect(fresh.productName, renamed);
    });
  });

  group('after the product is soft-deleted', () {
    testWidgets('load detail still shows its name', (tester) async {
      final (repo, load) = await seededWithLoad();
      await deleteProduct(repo);

      await pumpOpened(tester, repo, LoadDetailPage(loadId: load.id));
      await tester.pumpAndSettle();

      expect(find.text(frozen), findsOneWidget);
    });

    testWidgets('sales history tile', (tester) async {
      final (repo, _) = await seededWithLoad();
      await deleteProduct(repo);

      await pumpScreen(tester, repo, const SalesHistoryPage());

      expect(find.textContaining('$frozen · '), findsOneWidget);
    });

    testWidgets('truck detail tile', (tester) async {
      final (repo, load) = await seededWithLoad();
      await deleteProduct(repo);

      await pumpScreen(tester, repo, const TruckDetailPage(truckId: 't1'));

      // The load is still listed after its product is deleted.
      expect(
        find.text('Alpha Traders · #${load.challanNumber}'),
        findsOneWidget,
      );
    });

    testWidgets('customer ledger row keeps its name (no generic "Load")', (
      tester,
    ) async {
      final (repo, _) = await seededWithLoad();
      await deleteProduct(repo);

      await pumpScreen(
        tester,
        repo,
        const CustomerDetailPage(customerId: 'c1'),
      );
      await tester.tap(find.text('Ledger'));
      await tester.pumpAndSettle();

      expect(find.textContaining(frozen), findsOneWidget);
      expect(find.text('Load'), findsNothing);
    });

    testWidgets('challan is still built with the name', (tester) async {
      final (repo, load) = await seededWithLoad();
      await deleteProduct(repo);
      final built = <LoadEntry>[];

      await pumpOpened(
        tester,
        repo,
        ChallanPage(
          loadId: load.id,
          pdfBuilder:
              ({
                required load,
                customer,
                truck,
                quarryName,
                quarryAddress,
                quarryPhone,
                quarryGstin,
              }) async {
                built.add(load);
                return Future.value(_emptyPdf);
              },
        ),
      );
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }

      expect(built, isNotEmpty);
      expect(built.every((l) => l.productName == frozen), isTrue);
    });
  });
}

/// Any bytes: the previews are never rasterised in a test.
final _emptyPdf = Uint8List(0);
