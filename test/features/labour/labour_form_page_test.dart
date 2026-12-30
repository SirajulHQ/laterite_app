import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:quarry_manager/core/utils/quarry_time.dart';
import 'package:quarry_manager/features/auth/model/auth_session.dart';
import 'package:quarry_manager/features/labour/model/labour.dart';
import 'package:quarry_manager/features/labour/model/wage_type.dart';
import 'package:quarry_manager/features/labour/view/labour_form_page.dart';
import 'package:quarry_manager/features/loading/controller/quarry_repository.dart';

import '../../helpers/failing_data_source.dart';
import '../../helpers/fake_data_source.dart';
import '../../helpers/flaky_read_data_source.dart';

class _AmbiguousWorkerDataSource extends FailingDataSource {
  final ids = <String>[];
  bool _failOnce = true;

  @override
  Future<Map<String, dynamic>> saveLabourWorker(
    Map<String, dynamic> input,
  ) async {
    ids.add(input['id'].toString());
    final saved = await super.saveLabourWorker(input);
    if (_failOnce) {
      _failOnce = false;
      throw StateError('response lost after commit');
    }
    return saved;
  }
}

void main() {
  Future<void> pumpForm(
    WidgetTester tester,
    QuarryRepository repository, {
    Labour? labour,
    AppRole role = AppRole.superuser,
  }) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      wrapWithScopes(
        repository: repository,
        role: role,
        child: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => LabourFormPage(labour: labour),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  Finder field(String name) => find.byKey(ValueKey('labour-form-$name'));

  testWidgets('390px add form has approved defaults and no overflow', (
    tester,
  ) async {
    final (repository, _) = await buildFlakyRepository();
    await pumpForm(tester, repository);

    expect(find.text('Add Worker'), findsWidgets);
    expect(find.text('Crusher Operator'), findsOneWidget);
    expect(find.text('Daily'), findsOneWidget);
    expect(find.text('Per Load'), findsOneWidget);
    expect(
      tester.widget<TextFormField>(field('wage-rate')).controller!.text,
      '950',
    );
    expect(
      tester.widget<TextFormField>(field('ot-rate')).controller!.text,
      '150',
    );
    expect(find.text('Wage rate (₹)'), findsOneWidget);
    expect(find.text('OT rate (₹ / hr)'), findsOneWidget);
    expect(find.text('Phone number'), findsOneWidget);
    expect(
      tester
          .widget<InputDecorator>(
            find.descendant(
              of: field('name'),
              matching: find.byType(InputDecorator),
            ),
          )
          .decoration
          .hintText,
      'e.g. Hameed P.',
    );
    expect(
      tester
          .widget<InputDecorator>(
            find.descendant(
              of: field('phone'),
              matching: find.byType(InputDecorator),
            ),
          )
          .decoration
          .hintText,
      '+91 98470 00000',
    );
    expect(find.text('Save Worker'), findsOneWidget);
    expect(
      find.descendant(of: field('submit'), matching: find.byType(Icon)),
      findsNothing,
    );
    expect(tester.getSize(field('submit')).height, 48);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'per-load selection changes the label and saves canonical fields',
    (tester) async {
      final (repository, _) = await buildFlakyRepository();
      await pumpForm(tester, repository);

      await tester.enterText(field('name'), 'Babu');
      await tester.tap(find.text('Per Load'));
      await tester.pump();
      expect(find.text('Rate per load (₹)'), findsOneWidget);
      await tester.tap(field('submit'));
      await tester.pumpAndSettle();

      final worker = repository.labour.single;
      expect(worker.name, 'Babu');
      expect(worker.wageType, WageType.perLoad);
      expect(worker.wageRate, 950);
      expect(worker.otRate, 150);
      expect(worker.wageEffectiveFrom, QuarryTime.today());
      expect(worker.salary, 0);
      expect(worker.otHours, 0);
    },
  );

  testWidgets('validates required name, optional phone, wage and OT', (
    tester,
  ) async {
    final (repository, _) = await buildFlakyRepository();
    await pumpForm(tester, repository);

    await tester.enterText(field('phone'), '12345');
    await tester.enterText(field('wage-rate'), '0');
    await tester.enterText(field('ot-rate'), '.');
    await tester.tap(field('submit'));
    await tester.pump();

    expect(find.text('Enter the worker name'), findsOneWidget);
    expect(find.text('Enter a 10-digit mobile number'), findsOneWidget);
    expect(find.text('Enter a wage above zero'), findsOneWidget);
    expect(find.text('Enter zero or more'), findsOneWidget);
  });

  testWidgets('custom saved role is retained as an edit option', (
    tester,
  ) async {
    final (repository, _) = await buildFlakyRepository();
    final labour = Labour(
      id: 'l1',
      name: 'Ravi',
      role: 'Drill Specialist',
      wageRate: 900,
      wageEffectiveFrom: QuarryTime.today(),
      createdAt: DateTime.now(),
    );
    await repository.saveLabour(labour);
    await pumpForm(tester, repository, labour: repository.labour.single);

    expect(find.text('Drill Specialist'), findsOneWidget);
    expect(find.text('Edit Worker'), findsOneWidget);
  });

  testWidgets('unreviewed edit requires an explicit canonical review and '
      'does not overwrite legacy salary or OT hours', (tester) async {
    final (repository, source) = await buildFlakyRepository();
    final legacy = Labour(
      id: 'l1',
      name: 'Legacy Worker',
      role: 'Other',
      salary: 4200,
      otHours: 7,
      otRate: 80,
      wageRate: 0,
      createdAt: DateTime(2025, 1, 1),
    );
    await source.writeLabour([legacy.toJson()]);
    await repository.refresh();
    await pumpForm(tester, repository, labour: repository.labour.single);

    expect(find.text('Review wage rate'), findsOneWidget);
    expect(
      tester.widget<TextFormField>(field('wage-rate')).controller!.text,
      '950',
    );
    await tester.tap(field('submit'));
    await tester.pumpAndSettle();

    final saved = repository.labour.single;
    expect(saved.wageRate, 950);
    expect(saved.wageEffectiveFrom, QuarryTime.today());
    expect(saved.salary, 4200);
    expect(saved.otHours, 7);
  });

  testWidgets('double tap produces only one worker', (tester) async {
    final (repository, _) = await buildFlakyRepository();
    await pumpForm(tester, repository);
    await tester.enterText(field('name'), 'One Worker');

    await tester.tap(field('submit'));
    await tester.tap(field('submit'), warnIfMissed: false);
    await tester.pumpAndSettle();

    expect(repository.labour, hasLength(1));
  });

  testWidgets('ambiguous create retry reuses the worker draft id', (
    tester,
  ) async {
    final source = _AmbiguousWorkerDataSource();
    final repository = QuarryRepository(source, canWrite: true);
    await pumpForm(tester, repository);
    await tester.enterText(field('name'), 'Retry Worker');

    await tester.tap(field('submit'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 4));
    expect(find.byType(LabourFormPage), findsOneWidget);

    await tester.tap(field('submit'));
    await tester.pumpAndSettle();

    expect(source.ids, hasLength(2));
    expect(source.ids.toSet(), hasLength(1));
    expect(await source.readLabour(), hasLength(1));
  });

  testWidgets('delete warning includes canonical history counts', (
    tester,
  ) async {
    final (repository, _) = await buildFlakyRepository();
    await repository.saveLabour(
      Labour(
        id: 'l1',
        name: 'Ravi',
        wageRate: 950,
        wageEffectiveFrom: QuarryTime.today(),
        createdAt: DateTime.now(),
      ),
    );
    await pumpForm(tester, repository, labour: repository.labour.single);

    await tester.tap(field('delete'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('0 attendance, 0 OT, 0 advances, 0 payments'),
      findsOneWidget,
    );
    expect(find.textContaining('Recently deleted'), findsOneWidget);
  });

  testWidgets('read-only direct navigation is popped by the guard', (
    tester,
  ) async {
    final repository = await buildTestRepository(canWrite: false);
    await pumpForm(tester, repository, role: AppRole.user);

    expect(find.byType(LabourFormPage), findsNothing);
    expect(find.text('Read-only access'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
  });
}
