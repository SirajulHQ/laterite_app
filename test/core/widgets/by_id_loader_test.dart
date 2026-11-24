import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:laterite_app/core/widgets/by_id_loader.dart';
import 'package:laterite_app/features/auth/model/auth_session.dart';
import 'package:laterite_app/features/loading/controller/quarry_controller.dart';

import '../../helpers/fake_data_source.dart';
import '../../helpers/flaky_read_data_source.dart';

/// [ByIdLoader] on its own, with a record that is just a string in a test
/// "server", so every rule can be exercised without a real screen:
///
///  * the four states (loading, error with Retry, not found with Back, data);
///  * quiet reloads on repository notifications, once a second at most;
///  * the latest request wins;
///  * a page that is closing ignores the notification its own delete causes;
///  * a record deleted elsewhere flips to not found, without a toast.
void main() {
  /// A stand-in for the server: the record's current value (null = gone), what
  /// the next reads do, and how often it was read.
  late _Server server;
  late QuarryRepository repo;
  late FlakyReadDataSource ds;

  setUp(() async {
    server = _Server();
    final built = await buildFlakyRepository();
    repo = built.$1;
    ds = built.$2;
  });

  Widget host({String? initial, Widget Function(String, ByIdHandle)? content}) {
    return wrapWithScopes(
      repository: repo,
      role: AppRole.superuser,
      child: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: ElevatedButton(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => ByIdLoader<String>(
                    title: 'Thing',
                    notFoundMessage: 'This thing no longer exists',
                    initial: initial,
                    fetch: server.read,
                    builder: (context, value, handle) => Scaffold(
                      appBar: AppBar(title: const Text('Thing')),
                      body:
                          content?.call(value, handle) ??
                          RefreshIndicator(
                            onRefresh: handle.refresh,
                            child: ListView(
                              physics: const AlwaysScrollableScrollPhysics(),
                              children: [Text('value: $value')],
                            ),
                          ),
                    ),
                  ),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> open(WidgetTester tester, {String? initial}) async {
    await tester.pumpWidget(host(initial: initial));
    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> pull(WidgetTester tester) async {
    await tester.drag(find.byType(ListView).first, const Offset(0, 400));
    await tester.pumpAndSettle();
  }

  group('states', () {
    testWidgets('loading: app bar title and a centred progress indicator', (
      tester,
    ) async {
      server.value = 'v1';
      server.gate = Completer<void>();
      await open(tester);

      expect(find.text('Thing'), findsOneWidget, reason: 'app bar title');
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.text('value: v1'), findsNothing);

      server.gate!.complete();
      await tester.pumpAndSettle();
      expect(find.text('value: v1'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
    });

    testWidgets('data: the builder draws the record', (tester) async {
      server.value = 'v1';
      await open(tester);
      await tester.pumpAndSettle();
      expect(find.text('value: v1'), findsOneWidget);
    });

    testWidgets('error: the message and a Retry button that reads again', (
      tester,
    ) async {
      server.value = 'v1';
      server.fail = true;
      await open(tester);
      await tester.pumpAndSettle();

      expect(find.text('Could not load'), findsOneWidget);
      expect(find.text('simulated server outage'), findsOneWidget);
      expect(find.widgetWithText(ElevatedButton, 'Retry'), findsOneWidget);
      expect(find.text('value: v1'), findsNothing);

      server.fail = false;
      await tester.tap(find.widgetWithText(ElevatedButton, 'Retry'));
      await tester.pump(); // the loading state shows while it reads
      await tester.pumpAndSettle();
      expect(find.text('value: v1'), findsOneWidget);
      expect(find.text('Could not load'), findsNothing);
      expect(server.reads, 2);
    });

    testWidgets('not found: a clear message and a Back button, never blank', (
      tester,
    ) async {
      server.value = null;
      await open(tester);
      await tester.pumpAndSettle();

      expect(find.text('This thing no longer exists'), findsOneWidget);
      expect(find.widgetWithText(ElevatedButton, 'Back'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);

      await tester.tap(find.widgetWithText(ElevatedButton, 'Back'));
      await tester.pumpAndSettle();
      expect(find.text('open'), findsOneWidget, reason: 'went back');
    });

    testWidgets('an initial row shows at once and is re-read by id', (
      tester,
    ) async {
      server.value = 'fresh';
      server.gate = Completer<void>();
      await open(tester, initial: 'known');

      expect(find.text('value: known'), findsOneWidget, reason: 'no wait');
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(server.reads, 1, reason: 're-read started straight away');

      server.gate!.complete();
      await tester.pumpAndSettle();
      expect(find.text('value: fresh'), findsOneWidget);
    });

    testWidgets('a failed re-read of the initial row keeps it, quietly', (
      tester,
    ) async {
      server.value = 'fresh';
      server.fail = true;
      await open(tester, initial: 'known');
      await tester.pumpAndSettle();

      expect(find.text('value: known'), findsOneWidget);
      expect(find.text('Could not load'), findsNothing);
      expect(find.text('simulated server outage'), findsNothing);
    });
  });

  group('quiet reloads on repository notifications', () {
    testWidgets(
      'a change shows after the window, with the old data up meanwhile',
      (tester) async {
        server.value = 'v1';
        await open(tester);
        await tester.pumpAndSettle();
        expect(server.reads, 1);

        server.value = 'v2';
        await repo.refresh(); // notifies

        await tester.pump(const Duration(milliseconds: 500));
        expect(
          find.text('value: v1'),
          findsOneWidget,
          reason: 'inside the window',
        );
        expect(server.reads, 1);

        server.gate = Completer<void>(); // the reload is slow
        await tester.pump(const Duration(milliseconds: 600));
        expect(server.reads, 2, reason: 'the reload started');
        expect(
          find.text('value: v1'),
          findsOneWidget,
          reason: 'old data stays up',
        );
        expect(find.byType(CircularProgressIndicator), findsNothing);

        server.gate!.complete();
        await tester.pumpAndSettle();
        expect(find.text('value: v2'), findsOneWidget);
      },
    );

    testWidgets('a burst of notifications is ONE read', (tester) async {
      server.value = 'v1';
      await open(tester);
      await tester.pumpAndSettle();

      for (var i = 0; i < 5; i++) {
        await repo.refresh();
      }
      await tester.pump(const Duration(milliseconds: 1100));
      await tester.pumpAndSettle();

      expect(server.reads, 2);
      await tester.pump(const Duration(seconds: 5));
      expect(server.reads, 2);
    });

    testWidgets('a failed background reload keeps the data and shows nothing', (
      tester,
    ) async {
      server.value = 'v1';
      await open(tester);
      await tester.pumpAndSettle();

      server.value = 'v2';
      server.fail = true;
      await repo.refresh();
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();

      expect(server.reads, 2, reason: 'it tried');
      expect(find.text('value: v1'), findsOneWidget);
      expect(find.text('Could not load'), findsNothing);
      expect(
        find.text('simulated server outage'),
        findsNothing,
        reason: 'no toast',
      );
    });

    testWidgets('a record deleted elsewhere switches to not found, no toast', (
      tester,
    ) async {
      server.value = 'v1';
      await open(tester);
      await tester.pumpAndSettle();
      expect(find.text('value: v1'), findsOneWidget);

      server.value = null; // another device deleted it
      await repo.refresh();
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();

      expect(find.text('This thing no longer exists'), findsOneWidget);
      expect(find.text('value: v1'), findsNothing);
      expect(find.widgetWithText(ElevatedButton, 'Back'), findsOneWidget);
    });

    testWidgets('a record restored after that comes back', (tester) async {
      server.value = 'v1';
      await open(tester);
      await tester.pumpAndSettle();
      server.value = null;
      await repo.refresh();
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(find.text('This thing no longer exists'), findsOneWidget);

      server.value = 'v1 restored'; // restored from Recently deleted
      await repo.refresh();
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();

      expect(find.text('value: v1 restored'), findsOneWidget);
      expect(find.text('This thing no longer exists'), findsNothing);
    });

    testWidgets('an unchanged record (equals) does not rebuild the screen', (
      tester,
    ) async {
      server.value = 'same';
      var builds = 0;
      await tester.pumpWidget(
        wrapWithScopes(
          repository: repo,
          role: AppRole.superuser,
          child: ByIdLoader<String>(
            title: 'Thing',
            notFoundMessage: 'gone',
            fetch: server.read,
            equals: (a, b) => a == b,
            builder: (context, value, handle) {
              builds++;
              return Scaffold(body: Text('value: $value'));
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      final before = builds;

      // Same answer on a reload: nothing is rebuilt by the loader itself. (The
      // refresh's own notification also rebuilds dependents of the scope once.)
      await repo.refresh();
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();

      expect(server.reads, 2);
      expect(builds - before, lessThanOrEqualTo(1));
    });

    testWidgets('leaving the page cancels a pending reload', (tester) async {
      server.value = 'v1';
      await open(tester);
      await tester.pumpAndSettle();
      final reads = server.reads;

      await repo.refresh(); // opens the window
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 3));

      expect(server.reads, reads);
      expect(tester.takeException(), isNull);
    });
  });

  group('the latest request wins', () {
    testWidgets('a slow older reply cannot overwrite a newer one', (
      tester,
    ) async {
      server.value = 'v1';
      await open(tester);
      await tester.pumpAndSettle();

      // Read 2 is slow and will answer with what the record is NOW (v2); read
      // 3 starts later, is fast, and answers v3.
      server.value = 'v2';
      server.latency = (n) => n == 2 ? const Duration(seconds: 3) : null;
      await repo.refresh();
      await tester.pump(const Duration(milliseconds: 1100)); // read 2 starts
      expect(server.reads, 2);

      server.value = 'v3';
      await repo.refresh();
      await tester.pump(const Duration(milliseconds: 1100)); // read 3 starts
      await tester.pump(const Duration(milliseconds: 100));
      expect(server.reads, 3);
      expect(find.text('value: v3'), findsOneWidget);

      // The stale reply (v2) arrives afterwards and must not win.
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      expect(find.text('value: v3'), findsOneWidget);
      expect(find.text('value: v2'), findsNothing);
    });
  });

  group('deleting from the page', () {
    testWidgets('no reload lands on not found while the page is closing', (
      tester,
    ) async {
      server.value = 'v1';
      late ByIdHandle handle;
      await tester.pumpWidget(
        host(
          content: (value, h) {
            handle = h;
            return Text('value: $value');
          },
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      final reads = server.reads;

      // The delete: the record is gone, the repository notifies, and the page
      // takes a while to actually pop (as when the pop waits on something).
      final closing = handle.closeAfter(() async {
        server.value = null;
        await repo.refresh(); // the notification the delete causes
        await Future<void>.delayed(const Duration(seconds: 3));
      });
      for (var i = 0; i < 25; i++) {
        await tester.pump(const Duration(milliseconds: 200));
        expect(
          find.text('This thing no longer exists'),
          findsNothing,
          reason: 'not found must never flash while closing (frame $i)',
        );
      }
      await closing;
      expect(server.reads, reads, reason: 'no read was started while closing');
    });

    testWidgets('a delete that fails brings the page back to life', (
      tester,
    ) async {
      server.value = 'v1';
      late ByIdHandle handle;
      await tester.pumpWidget(
        host(
          content: (value, h) {
            handle = h;
            return Text('value: $value');
          },
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      final reads = server.reads;

      Object? caught;
      try {
        await handle.closeAfter(() async => throw StateError('delete refused'));
      } catch (e) {
        caught = e;
      }
      await tester.pumpAndSettle();

      expect(caught, isA<StateError>(), reason: 'the error reaches the caller');
      expect(server.reads, reads + 1, reason: 're-read after the failure');
      expect(find.text('value: v1'), findsOneWidget);

      // And notifications are honoured again.
      server.value = 'v2';
      await repo.refresh();
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(find.text('value: v2'), findsOneWidget);
    });
  });

  group('pull-to-refresh', () {
    testWidgets('a pull re-reads the record and shows a change', (
      tester,
    ) async {
      server.value = 'v1';
      await open(tester);
      await tester.pumpAndSettle();

      server.value = 'v2';
      await pull(tester);

      expect(find.text('value: v2'), findsOneWidget);
    });

    testWidgets('a failed pull keeps the page and shows ONE toast', (
      tester,
    ) async {
      server.value = 'v1';
      await open(tester);
      await tester.pumpAndSettle();

      server.fail = true;
      await pull(tester);

      expect(find.text('simulated server outage'), findsOneWidget);
      expect(find.text('value: v1'), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('a failed reload of the repository is the one toast', (
      tester,
    ) async {
      server.value = 'v1';
      await open(tester);
      await tester.pumpAndSettle();
      final reads = server.reads;

      ds.failMasterReads = true;
      server.fail = true;
      await pull(tester);

      expect(find.text('simulated reload outage'), findsOneWidget);
      expect(find.text('simulated server outage'), findsNothing);
      expect(server.reads, reads, reason: 'the record is not read after that');
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('a pull that finds the record gone switches to not found', (
      tester,
    ) async {
      server.value = 'v1';
      await open(tester);
      await tester.pumpAndSettle();

      server.value = null;
      await pull(tester);

      expect(find.text('This thing no longer exists'), findsOneWidget);
    });
  });
}

/// The test "server" behind [ByIdLoader.fetch].
class _Server {
  String? value;
  bool fail = false;
  Completer<void>? gate;
  Duration? Function(int callNumber)? latency;
  int reads = 0;

  Future<String?> read(QuarryRepository repository) async {
    final call = ++reads;
    if (fail) throw StateError('simulated server outage');
    final g = gate;
    if (g != null) await g.future;
    // The answer is worked out when the read STARTS, so a slow reply describes
    // the record as it was then, which is exactly what a stale reply is.
    final answer = value;
    final delay = latency?.call(call);
    if (delay != null) await Future<void>.delayed(delay);
    return answer;
  }
}
