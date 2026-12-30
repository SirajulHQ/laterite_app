import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:quarry_manager/core/apptheme/apptheme.dart';
import 'package:quarry_manager/core/utils/dimensions.dart';
import 'package:quarry_manager/core/widgets/app_widgets.dart';
import 'package:quarry_manager/core/widgets/list_filter_bar.dart';

/// The shared search field, chip row, filter bar and no-matches state used by
/// the four master lists. Nothing here needs a repository.
enum _Balance { all, owing, settled }

Widget _host(Widget child) => MaterialApp(
  theme: AppTheme.light,
  builder: (context, widget) {
    Dimensions.init(context);
    return widget ?? const SizedBox.shrink();
  },
  home: Scaffold(body: child),
);

const _options = [
  FilterOption(value: _Balance.all, label: 'All'),
  FilterOption(value: _Balance.owing, label: 'Owing'),
  FilterOption(value: _Balance.settled, label: 'Settled'),
];

void main() {
  group('ListSearchField', () {
    testWidgets('reports the text as it is typed', (tester) async {
      final seen = <String>[];
      await tester.pumpWidget(
        _host(ListSearchField(hintText: 'Search', onChanged: seen.add)),
      );

      await tester.enterText(find.byType(TextField), 'alp');
      await tester.enterText(find.byType(TextField), 'alpha');

      expect(seen, ['alp', 'alpha']);
    });

    testWidgets('shows the hint and a search icon', (tester) async {
      await tester.pumpWidget(
        _host(ListSearchField(hintText: 'Search name', onChanged: (_) {})),
      );

      expect(find.text('Search name'), findsOneWidget);
      expect(find.byIcon(Icons.search), findsOneWidget);
    });

    testWidgets('has no clear button until there is text', (tester) async {
      await tester.pumpWidget(
        _host(ListSearchField(hintText: 'Search', onChanged: (_) {})),
      );
      expect(find.byKey(const ValueKey('list-search-clear')), findsNothing);

      await tester.enterText(find.byType(TextField), 'a');
      await tester.pump();

      expect(find.byKey(const ValueKey('list-search-clear')), findsOneWidget);
    });

    testWidgets('the clear button empties the field and reports an empty '
        'string', (tester) async {
      final seen = <String>[];
      await tester.pumpWidget(
        _host(ListSearchField(hintText: 'Search', onChanged: seen.add)),
      );
      await tester.enterText(find.byType(TextField), 'alpha');
      await tester.pump();

      await tester.tap(find.byKey(const ValueKey('list-search-clear')));
      await tester.pump();

      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        '',
      );
      expect(seen.last, '');
      expect(find.byKey(const ValueKey('list-search-clear')), findsNothing);
    });

    testWidgets('uses the page\'s controller, and follows it when the page '
        'clears the text itself', (tester) async {
      final controller = TextEditingController(text: 'start');
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _host(
          ListSearchField(
            hintText: 'Search',
            controller: controller,
            onChanged: (_) {},
          ),
        ),
      );
      expect(find.text('start'), findsOneWidget);
      expect(find.byKey(const ValueKey('list-search-clear')), findsOneWidget);

      controller.clear();
      await tester.pump();

      expect(find.byKey(const ValueKey('list-search-clear')), findsNothing);
    });

    testWidgets('is exactly one TextField', (tester) async {
      await tester.pumpWidget(
        _host(ListSearchField(hintText: 'Search', onChanged: (_) {})),
      );
      expect(find.byType(TextField), findsOneWidget);
    });
  });

  group('FilterChipRow', () {
    testWidgets('shows every option and marks the selected one', (
      tester,
    ) async {
      await tester.pumpWidget(
        _host(
          FilterChipRow<_Balance>(
            options: _options,
            selected: _Balance.owing,
            onSelected: (_) {},
          ),
        ),
      );

      for (final label in ['All', 'Owing', 'Settled']) {
        expect(find.widgetWithText(FilterChip, label), findsOneWidget);
      }
      bool isSelected(String label) => tester
          .widget<FilterChip>(find.widgetWithText(FilterChip, label))
          .selected;
      expect(isSelected('Owing'), isTrue);
      expect(isSelected('All'), isFalse);
      expect(isSelected('Settled'), isFalse);
    });

    testWidgets('picking an option reports its value', (tester) async {
      final picked = <_Balance>[];
      await tester.pumpWidget(
        _host(
          FilterChipRow<_Balance>(
            options: _options,
            selected: _Balance.all,
            onSelected: picked.add,
          ),
        ),
      );

      await tester.tap(find.widgetWithText(FilterChip, 'Owing'));
      await tester.pump();
      await tester.tap(find.widgetWithText(FilterChip, 'Settled'));
      await tester.pump();

      expect(picked, [_Balance.owing, _Balance.settled]);
    });

    testWidgets('picking the option that is already selected does nothing', (
      tester,
    ) async {
      final picked = <_Balance>[];
      await tester.pumpWidget(
        _host(
          FilterChipRow<_Balance>(
            options: _options,
            selected: _Balance.owing,
            onSelected: picked.add,
          ),
        ),
      );

      await tester.tap(find.widgetWithText(FilterChip, 'Owing'));
      await tester.pump();

      expect(picked, isEmpty);
      expect(
        tester
            .widget<FilterChip>(find.widgetWithText(FilterChip, 'Owing'))
            .selected,
        isTrue,
        reason: 'a single-select row never ends up with no choice',
      );
    });

    testWidgets('a disabled option cannot be picked and says why when '
        'tapped', (tester) async {
      final picked = <_Balance>[];
      await tester.pumpWidget(
        _host(
          FilterChipRow<_Balance>(
            options: const [
              FilterOption(value: _Balance.all, label: 'All'),
              FilterOption(
                value: _Balance.owing,
                label: 'Owing',
                enabled: false,
                disabledTooltip: 'Balances are loading',
              ),
            ],
            selected: _Balance.all,
            onSelected: picked.add,
          ),
        ),
      );
      final owing = find.widgetWithText(FilterChip, 'Owing');
      expect(tester.widget<FilterChip>(owing).onSelected, isNull);
      expect(find.text('Balances are loading'), findsNothing);

      await tester.tap(owing);
      await tester.pump(const Duration(milliseconds: 100));

      expect(picked, isEmpty);
      expect(find.text('Balances are loading'), findsOneWidget);
    });

    testWidgets('a disabled option without a tooltip is still disabled', (
      tester,
    ) async {
      await tester.pumpWidget(
        _host(
          FilterChipRow<_Balance>(
            options: const [
              FilterOption(value: _Balance.all, label: 'All'),
              FilterOption(
                value: _Balance.owing,
                label: 'Owing',
                enabled: false,
              ),
            ],
            selected: _Balance.all,
            onSelected: (_) {},
          ),
        ),
      );

      expect(
        tester
            .widget<FilterChip>(find.widgetWithText(FilterChip, 'Owing'))
            .onSelected,
        isNull,
      );
      expect(find.byType(Tooltip), findsNothing);
    });

    testWidgets('an enabled option has no tooltip', (tester) async {
      await tester.pumpWidget(
        _host(
          FilterChipRow<_Balance>(
            options: _options,
            selected: _Balance.all,
            onSelected: (_) {},
          ),
        ),
      );
      expect(find.byType(Tooltip), findsNothing);
    });

    testWidgets('shows a count after the label when there is one', (
      tester,
    ) async {
      await tester.pumpWidget(
        _host(
          FilterChipRow<_Balance>(
            options: const [
              FilterOption(value: _Balance.all, label: 'All', count: 12),
              FilterOption(value: _Balance.owing, label: 'Owing', count: 0),
              FilterOption(value: _Balance.settled, label: 'Settled'),
            ],
            selected: _Balance.all,
            onSelected: (_) {},
          ),
        ),
      );

      expect(find.text('All (12)'), findsOneWidget);
      expect(find.text('Owing (0)'), findsOneWidget);
      expect(find.text('Settled'), findsOneWidget);
    });

    testWidgets('has no TextField', (tester) async {
      await tester.pumpWidget(
        _host(
          FilterChipRow<_Balance>(
            options: _options,
            selected: _Balance.all,
            onSelected: (_) {},
          ),
        ),
      );
      expect(find.byType(TextField), findsNothing);
    });
  });

  group('ListFilterBar', () {
    /// A page stand-in that owns the state, as the real pages will.
    Widget bar({
      String initialQuery = '',
      _Balance initialFilter = _Balance.all,
      int? shown = 2,
      int? total = 5,
      List<FilterOption<_Balance>> options = _options,
      List<String>? searches,
      VoidCallback? onCleared,
      TextEditingController? controller,
    }) => _host(
      _BarHarness(
        initialQuery: initialQuery,
        initialFilter: initialFilter,
        shown: shown,
        total: total,
        options: options,
        searches: searches,
        onCleared: onCleared,
        controller: controller,
      ),
    );

    testWidgets('is exactly one TextField, with the chips below it', (
      tester,
    ) async {
      await tester.pumpWidget(bar());

      expect(find.byType(TextField), findsOneWidget);
      expect(find.byType(FilterChip), findsNWidgets(3));
    });

    testWidgets('shows no Clear and no count line while nothing is active', (
      tester,
    ) async {
      await tester.pumpWidget(bar());

      expect(
        find.byKey(const ValueKey('list-filter-active-line')),
        findsNothing,
      );
      expect(find.text('Clear'), findsNothing);
      expect(find.textContaining('Showing'), findsNothing);
    });

    testWidgets('a blank search is not active', (tester) async {
      await tester.pumpWidget(bar(initialQuery: '   '));

      expect(find.text('Clear'), findsNothing);
    });

    testWidgets('typing a search makes it active, with the count and Clear', (
      tester,
    ) async {
      final searches = <String>[];
      await tester.pumpWidget(bar(searches: searches));

      await tester.enterText(find.byType(TextField), 'alp');
      await tester.pump();

      expect(searches, ['alp']);
      expect(find.text('Showing 2 of 5'), findsOneWidget);
      expect(find.text('Clear'), findsOneWidget);
    });

    testWidgets('choosing a filter makes it active', (tester) async {
      await tester.pumpWidget(bar());

      await tester.tap(find.widgetWithText(FilterChip, 'Owing'));
      await tester.pump();

      expect(find.text('Showing 2 of 5'), findsOneWidget);
      expect(find.text('Clear'), findsOneWidget);
    });

    testWidgets('choosing the "all" option again is not active', (
      tester,
    ) async {
      await tester.pumpWidget(bar(initialFilter: _Balance.owing));
      expect(find.text('Clear'), findsOneWidget);

      await tester.tap(find.widgetWithText(FilterChip, 'All'));
      await tester.pump();

      expect(find.text('Clear'), findsNothing);
    });

    testWidgets('without counts the line is just Clear', (tester) async {
      await tester.pumpWidget(
        bar(initialFilter: _Balance.owing, shown: null, total: null),
      );

      expect(find.text('Clear'), findsOneWidget);
      expect(find.textContaining('Showing'), findsNothing);
    });

    testWidgets('Clear empties the search, calls onClear and the line goes', (
      tester,
    ) async {
      var cleared = 0;
      await tester.pumpWidget(bar(onCleared: () => cleared++));
      await tester.enterText(find.byType(TextField), 'alpha');
      await tester.tap(find.widgetWithText(FilterChip, 'Settled'));
      await tester.pump();
      expect(find.text('Clear'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('list-filter-clear')));
      await tester.pump();

      expect(cleared, 1);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        '',
      );
      expect(find.text('Clear'), findsNothing);
      expect(
        tester
            .widget<FilterChip>(find.widgetWithText(FilterChip, 'All'))
            .selected,
        isTrue,
        reason: 'the page reset the filter',
      );
    });

    testWidgets('Clear empties a controller the page owns', (tester) async {
      final controller = TextEditingController(text: 'alpha');
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        bar(initialQuery: 'alpha', controller: controller),
      );
      expect(find.text('alpha'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('list-filter-clear')));
      await tester.pump();

      expect(controller.text, '');
    });

    testWidgets('a disabled chip stays disabled inside the bar', (
      tester,
    ) async {
      await tester.pumpWidget(
        bar(
          options: const [
            FilterOption(value: _Balance.all, label: 'All'),
            FilterOption(
              value: _Balance.owing,
              label: 'Owing',
              enabled: false,
              disabledTooltip: 'Balances unavailable',
            ),
          ],
        ),
      );

      await tester.tap(find.widgetWithText(FilterChip, 'Owing'));
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('Balances unavailable'), findsOneWidget);
      expect(find.text('Clear'), findsNothing, reason: 'nothing was selected');
    });
  });

  group('NoMatchesState', () {
    testWidgets('shows the search-off icon, the title and the message', (
      tester,
    ) async {
      await tester.pumpWidget(
        _host(
          NoMatchesState(
            title: 'No customers match',
            message: 'Nobody owes anything.',
            onClear: () {},
          ),
        ),
      );

      expect(find.byIcon(Icons.search_off), findsOneWidget);
      expect(find.text('No customers match'), findsOneWidget);
      expect(find.text('Nobody owes anything.'), findsOneWidget);
    });

    testWidgets('has the default title "No matches"', (tester) async {
      await tester.pumpWidget(_host(NoMatchesState(onClear: () {})));

      expect(find.text('No matches'), findsOneWidget);
    });

    testWidgets('Clear filters calls onClear', (tester) async {
      var cleared = 0;
      await tester.pumpWidget(_host(NoMatchesState(onClear: () => cleared++)));

      await tester.tap(find.text('Clear filters'));
      await tester.pump();

      expect(cleared, 1);
    });

    testWidgets('never offers to add anything', (tester) async {
      await tester.pumpWidget(
        _host(NoMatchesState(message: 'Try again', onClear: () {})),
      );

      expect(find.byType(ElevatedButton), findsNothing);
      expect(find.textContaining('Add'), findsNothing);
      expect(find.byType(OutlinedButton), findsOneWidget);
    });

    testWidgets('has no TextField of its own', (tester) async {
      await tester.pumpWidget(_host(NoMatchesState(onClear: () {})));
      expect(find.byType(TextField), findsNothing);
    });
  });
}

/// Owns the query and the chosen filter, the way a real page will.
class _BarHarness extends StatefulWidget {
  const _BarHarness({
    required this.initialQuery,
    required this.initialFilter,
    required this.shown,
    required this.total,
    required this.options,
    this.searches,
    this.onCleared,
    this.controller,
  });

  final String initialQuery;
  final _Balance initialFilter;
  final int? shown;
  final int? total;
  final List<FilterOption<_Balance>> options;
  final List<String>? searches;
  final VoidCallback? onCleared;
  final TextEditingController? controller;

  @override
  State<_BarHarness> createState() => _BarHarnessState();
}

class _BarHarnessState extends State<_BarHarness> {
  late String _query = widget.initialQuery;
  late _Balance _filter = widget.initialFilter;

  @override
  Widget build(BuildContext context) {
    return ListFilterBar<_Balance>(
      searchHint: 'Search',
      query: _query,
      searchController: widget.controller,
      onSearchChanged: (v) {
        widget.searches?.add(v);
        setState(() => _query = v);
      },
      options: widget.options,
      selected: _filter,
      allValue: _Balance.all,
      onSelected: (v) => setState(() => _filter = v),
      onClear: () {
        widget.onCleared?.call();
        setState(() {
          _query = '';
          _filter = _Balance.all;
        });
      },
      shownCount: widget.shown,
      totalCount: widget.total,
    );
  }
}
