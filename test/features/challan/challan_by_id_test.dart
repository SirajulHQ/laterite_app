import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:printing/printing.dart';

import 'package:laterite_app/core/data/quarry_data_source.dart';
import 'package:laterite_app/features/auth/model/auth_session.dart';
import 'package:laterite_app/features/challan/view/challan_page.dart';
import 'package:laterite_app/features/loading/controller/quarry_controller.dart';

import '../../helpers/detail_host.dart';
import '../../helpers/flaky_read_data_source.dart';
import '../../helpers/load_seed.dart';

/// The challan reads its load by id from the server. The PDF preview never
/// "settles" in a test, so these use timed pumps instead of pumpAndSettle.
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

  testWidgets('opens for a load that exists only in the data source', (
    tester,
  ) async {
    final (repo, ds) = await seeded();
    await ds.createLoad(dataSourceLoad('server-only'));
    expect(repo.loadById('server-only'), isNull, reason: 'not in memory');

    await pumpOpened(tester, repo, const ChallanPage(loadId: 'server-only'));
    await settle(tester);

    expect(find.text('Delivery Challan'), findsOneWidget);
    expect(find.byType(PdfPreview), findsOneWidget);
    expect(
      tester.widget<PdfPreview>(find.byType(PdfPreview)).pdfFileName,
      'LQ-2026-0001.pdf',
      reason: 'the challan number came from the by-id read',
    );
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
    expect(find.byType(PdfPreview), findsNothing);

    ds.byIdGate!.complete();
    await settle(tester);
    expect(find.byType(PdfPreview), findsOneWidget);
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
    expect(find.byType(PdfPreview), findsOneWidget);
  });

  testWidgets('an id the server does not have shows not found with Back', (
    tester,
  ) async {
    final (repo, _) = await seeded();

    await pumpOpened(tester, repo, const ChallanPage(loadId: 'nope'));
    await settle(tester);

    expect(find.text(gone), findsOneWidget);
    expect(find.byType(PdfPreview), findsNothing);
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
      find.byType(PdfPreview),
      findsOneWidget,
      reason: 'up before the read',
    );
    expect(ds.loadByIdCalls, 1, reason: 're-read by id started at once');

    ds.byIdGate!.complete();
    await settle(tester);
    expect(find.byType(PdfPreview), findsOneWidget);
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

    expect(find.byType(PdfPreview), findsOneWidget);
    expect(find.text('Could not load'), findsNothing);
    expect(find.text('simulated by-id outage'), findsNothing);
  });

  testWidgets('a load deleted elsewhere switches to not found', (tester) async {
    final (repo, ds) = await seeded();
    final created = (await seedTruckLoads(repo, count: 1)).single;
    await pumpOpened(tester, repo, ChallanPage(loadId: created.id));
    await settle(tester);
    expect(find.byType(PdfPreview), findsOneWidget);

    await ds.softDelete(QuarryCollection.loads, created.id);
    await repo.refresh();
    await tester.pump(const Duration(seconds: 2));
    await settle(tester);

    expect(find.text(gone), findsOneWidget);
    expect(find.byType(PdfPreview), findsNothing);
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

    expect(find.byType(PdfPreview), findsOneWidget);
    expect(find.byIcon(Icons.share), findsOneWidget);
  });
}
