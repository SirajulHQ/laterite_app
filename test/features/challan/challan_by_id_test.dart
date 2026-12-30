import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quarry_manager/core/apptheme/apptheme.dart';
import 'package:quarry_manager/core/data/quarry_data_source.dart';
import 'package:quarry_manager/core/utils/dimensions.dart';
import 'package:quarry_manager/features/auth/controller/auth_controller.dart';
import 'package:quarry_manager/features/auth/controller/auth_scope.dart';
import 'package:quarry_manager/features/auth/model/auth_session.dart';
import 'package:quarry_manager/features/challan/view/challan_page.dart';
import 'package:quarry_manager/features/loading/controller/quarry_repository.dart';
import 'package:quarry_manager/features/loading/controller/repository_scope.dart';

import '../../helpers/detail_host.dart';
import '../../helpers/flaky_read_data_source.dart';
import '../../helpers/load_seed.dart';

/// The challan reads its load by id and renders a native document card.
void main() {
  const gone = 'This load no longer exists';

  Future<(QuarryRepository, FlakyReadDataSource)> seeded() async {
    final (repo, ds) = await buildFlakyRepository();
    await seedMasters(repo);
    return (repo, ds);
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  AuthSession challanSession({
    String quarryPhone = '',
    String quarryGstin = '',
  }) => AuthSession(
    userId: 'test-user-id',
    name: 'Test User',
    phone: '9000000000',
    role: AppRole.superuser,
    quarryId: 'test-quarry-id',
    quarryName: 'Test Quarry',
    quarryPhone: quarryPhone,
    quarryGstin: quarryGstin,
  );

  Future<void> pumpOpenedWithSession(
    WidgetTester tester,
    QuarryRepository repo,
    Widget page, {
    required AuthSession session,
  }) async {
    await tester.pumpWidget(
      AuthScope(
        controller: AuthController.forTesting(session),
        child: RepositoryScope(
          repository: repo,
          child: MaterialApp(
            theme: AppTheme.light,
            darkTheme: AppTheme.dark,
            builder: (context, child) {
              Dimensions.init(context);
              return child ?? const SizedBox.shrink();
            },
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: ElevatedButton(
                    onPressed: () => Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => page),
                    ),
                    child: const Text('open'),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  testWidgets('opens for a load that exists only in the data source', (
    tester,
  ) async {
    final (repo, ds) = await seeded();
    await ds.createLoad(dataSourceLoad('server-only'));

    await pumpOpened(tester, repo, const ChallanPage(loadId: 'server-only'));
    await settle(tester);

    expect(find.text('Delivery Challan'), findsOneWidget);
    expect(find.byKey(const ValueKey('challan-document')), findsOneWidget);
    expect(find.text('#LQ-2026-0001'), findsWidgets);
    expect(ds.loadByIdCalls, 1);
  });

  testWidgets('loading shows the title and a progress indicator', (
    tester,
  ) async {
    final (repo, ds) = await seeded();
    await ds.createLoad(dataSourceLoad('l1'));
    ds.byIdGate = Completer<void>();

    await pumpOpened(tester, repo, const ChallanPage(loadId: 'l1'));

    expect(find.text('Delivery Challan'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.byKey(const ValueKey('challan-document')), findsNothing);

    ds.byIdGate!.complete();
    await settle(tester);
    expect(find.byKey(const ValueKey('challan-document')), findsOneWidget);
  });

  testWidgets('a failed first load shows the error with Retry', (tester) async {
    final (repo, ds) = await seeded();
    await ds.createLoad(dataSourceLoad('l1'));
    ds.failByIdReads = true;

    await pumpOpened(tester, repo, const ChallanPage(loadId: 'l1'));
    await settle(tester);
    expect(find.text('Could not load'), findsOneWidget);
    expect(find.text('simulated by-id outage'), findsOneWidget);

    ds.failByIdReads = false;
    await tester.tap(find.widgetWithText(ElevatedButton, 'Retry'));
    await settle(tester);
    expect(find.byKey(const ValueKey('challan-document')), findsOneWidget);
  });

  testWidgets('an id the server does not have shows not found with Back', (
    tester,
  ) async {
    final (repo, _) = await seeded();

    await pumpOpened(tester, repo, const ChallanPage(loadId: 'nope'));
    await settle(tester);

    expect(find.text(gone), findsOneWidget);
    expect(find.byKey(const ValueKey('challan-document')), findsNothing);
    await tester.tap(find.widgetWithText(ElevatedButton, 'Back'));
    await tester.pumpAndSettle();
    expect(find.text('open'), findsOneWidget);
  });

  testWidgets('a row passed in (the one a save created) shows at once', (
    tester,
  ) async {
    final (repo, ds) = await seeded();
    final created = (await seedTruckLoads(repo, count: 1)).single;
    ds.byIdGate = Completer<void>();

    await pumpOpened(
      tester,
      repo,
      ChallanPage(loadId: created.id, initial: created),
    );
    await settle(tester);

    expect(
      find.byKey(const ValueKey('challan-document')),
      findsOneWidget,
      reason: 'up before the read',
    );
    expect(ds.loadByIdCalls, 1, reason: 're-read by id started at once');

    ds.byIdGate!.complete();
    await settle(tester);
    expect(find.byKey(const ValueKey('challan-document')), findsOneWidget);
    expect(find.text('Could not load'), findsNothing);
  });

  testWidgets('a failed background reload keeps the challan, silently', (
    tester,
  ) async {
    final (repo, ds) = await seeded();
    final created = (await seedTruckLoads(repo, count: 1)).single;
    await pumpOpened(
      tester,
      repo,
      ChallanPage(loadId: created.id, initial: created),
    );
    await settle(tester);

    ds.failByIdReads = true;
    await repo.refresh();
    await tester.pump(const Duration(seconds: 2));
    await settle(tester);

    expect(find.byKey(const ValueKey('challan-document')), findsOneWidget);
    expect(find.text('Could not load'), findsNothing);
    expect(find.text('simulated by-id outage'), findsNothing);
  });

  testWidgets('a load deleted elsewhere switches to not found', (tester) async {
    final (repo, ds) = await seeded();
    final created = (await seedTruckLoads(repo, count: 1)).single;
    await pumpOpened(tester, repo, ChallanPage(loadId: created.id));
    await settle(tester);
    expect(find.byKey(const ValueKey('challan-document')), findsOneWidget);

    await ds.softDelete(QuarryCollection.loads, created.id);
    await repo.refresh();
    await tester.pump(const Duration(seconds: 2));
    await settle(tester);

    expect(find.text(gone), findsOneWidget);
    expect(find.byKey(const ValueKey('challan-document')), findsNothing);
  });

  testWidgets('renders session GSTIN and forwards it unchanged to the PDF', (
    tester,
  ) async {
    final (repo, ds) = await seeded();
    await ds.createLoad(dataSourceLoad('l1'));
    const gstin = '32ABCDE1234F1Z5';
    String? capturedGstin = 'builder-not-called';
    var builderCalls = 0;

    await pumpOpenedWithSession(
      tester,
      repo,
      ChallanPage(
        loadId: 'l1',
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
              builderCalls++;
              capturedGstin = quarryGstin;
              return Uint8List(0);
            },
      ),
      session: challanSession(quarryGstin: gstin),
    );
    await settle(tester);

    expect(find.text('GSTIN: $gstin'), findsOneWidget);
    expect(capturedGstin, gstin);
    expect(builderCalls, 1);
  });

  testWidgets('omits an empty session GSTIN and forwards an empty value', (
    tester,
  ) async {
    final (repo, ds) = await seeded();
    await ds.createLoad(dataSourceLoad('l1'));
    String? capturedGstin = 'builder-not-called';
    var builderCalls = 0;

    await pumpOpenedWithSession(
      tester,
      repo,
      ChallanPage(
        loadId: 'l1',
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
              builderCalls++;
              capturedGstin = quarryGstin;
              return Uint8List(0);
            },
      ),
      session: challanSession(),
    );
    await settle(tester);

    expect(find.textContaining('GSTIN:'), findsNothing);
    expect(capturedGstin, isEmpty);
    expect(builderCalls, 1);
  });

  testWidgets('renders GSTIN before phone when both are present', (
    tester,
  ) async {
    final (repo, ds) = await seeded();
    await ds.createLoad(dataSourceLoad('l1'));
    const gstin = '32ABCDE1234F1Z5';
    const phone = '9876543210';

    await pumpOpenedWithSession(
      tester,
      repo,
      ChallanPage(
        loadId: 'l1',
        pdfBuilder:
            ({
              required load,
              customer,
              truck,
              quarryName,
              quarryAddress,
              quarryPhone,
              quarryGstin,
            }) async => Uint8List(0),
      ),
      session: challanSession(quarryPhone: phone, quarryGstin: gstin),
    );
    await settle(tester);

    expect(find.text('GSTIN: $gstin · Ph: $phone'), findsOneWidget);
  });

  testWidgets('a read-only session sees the same challan', (tester) async {
    final (_, ds) = await seeded();
    await ds.createLoad(dataSourceLoad('l1'));
    final readOnly = QuarryRepository(ds, canWrite: false);
    await readOnly.init();

    await pumpOpened(
      tester,
      readOnly,
      const ChallanPage(loadId: 'l1'),
      role: AppRole.user,
    );
    await settle(tester);

    expect(find.byKey(const ValueKey('challan-document')), findsOneWidget);
    expect(find.text('Share PDF'), findsOneWidget);
    expect(find.text('Print'), findsOneWidget);
  });
}
