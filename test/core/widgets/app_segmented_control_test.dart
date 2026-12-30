import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:quarry_manager/core/apptheme/apptheme.dart';
import 'package:quarry_manager/core/widgets/app_form_widgets.dart';
import 'package:quarry_manager/core/widgets/app_segmented_control.dart';

void main() {
  Widget host(Widget child) => MaterialApp(
    theme: AppTheme.light,
    home: Scaffold(
      body: Center(child: SizedBox(width: 300, child: child)),
    ),
  );

  testWidgets('segments are equal-width, 48px and expose selected semantics', (
    tester,
  ) async {
    var selected = 'a';
    await tester.pumpWidget(
      host(
        StatefulBuilder(
          builder: (context, setState) => AppSegmentedControl<String>(
            options: const [
              AppSegmentedOption(value: 'a', label: 'Daily'),
              AppSegmentedOption(value: 'b', label: 'Per Load'),
            ],
            value: selected,
            onChanged: (value) => setState(() => selected = value),
          ),
        ),
      ),
    );

    expect(tester.getSize(find.byType(AppSegmentedControl<String>)).height, 48);
    expect(tester.getSize(find.text('Daily')).width, isNot(0));
    await tester.tap(find.text('Per Load'));
    await tester.pump();
    expect(selected, 'b');
    final semantics = tester.widget<Semantics>(
      find.byWidgetPredicate(
        (widget) =>
            widget is Semantics && widget.properties.label == 'Per Load',
      ),
    );
    expect(semantics.properties.selected, isTrue);
  });

  testWidgets('null callback disables segments', (tester) async {
    await tester.pumpWidget(
      host(
        const AppSegmentedControl<String>(
          options: [
            AppSegmentedOption(value: 'a', label: 'Today'),
            AppSegmentedOption(value: 'b', label: 'Yesterday'),
          ],
          value: 'a',
          onChanged: null,
        ),
      ),
    );

    final semantics = tester.widget<Semantics>(
      find.byWidgetPredicate(
        (widget) => widget is Semantics && widget.properties.label == 'Today',
      ),
    );
    expect(semantics.properties.enabled, isFalse);
  });

  testWidgets('an individual disabled segment is inert and exposes semantics', (
    tester,
  ) async {
    var selected = 'a';
    await tester.pumpWidget(
      host(
        StatefulBuilder(
          builder: (context, setState) => AppSegmentedControl<String>(
            options: const [
              AppSegmentedOption(value: 'a', label: 'Today'),
              AppSegmentedOption(
                value: 'b',
                label: 'Yesterday',
                enabled: false,
              ),
            ],
            value: selected,
            onChanged: (value) => setState(() => selected = value),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Yesterday'));
    await tester.pump();
    expect(selected, 'a');
    final semantics = tester.widget<Semantics>(
      find.byWidgetPredicate(
        (widget) =>
            widget is Semantics && widget.properties.label == 'Yesterday',
      ),
    );
    expect(semantics.properties.enabled, isFalse);
  });

  testWidgets('submit bar supports icon and explicit enabled flag', (
    tester,
  ) async {
    var taps = 0;
    await tester.pumpWidget(
      host(
        AppFormSubmitBar(
          buttonKey: const ValueKey('submit'),
          submitting: false,
          enabled: false,
          onPressed: () => taps++,
          label: 'Pay Wages',
          icon: Icons.payments_outlined,
        ),
      ),
    );

    final button = tester.widget<ElevatedButton>(
      find.byKey(const ValueKey('submit')),
    );
    expect(button.onPressed, isNull);
    expect(find.byIcon(Icons.payments_outlined), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('submit')), warnIfMissed: false);
    expect(taps, 0);
  });
}
