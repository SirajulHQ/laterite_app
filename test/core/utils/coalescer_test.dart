import 'package:flutter_test/flutter_test.dart';

import 'package:quarry_manager/core/utils/coalescer.dart';

void main() {
  const window = Duration(seconds: 1);

  testWidgets('a burst of triggers inside the window fires ONCE, at the end of '
      'it', (tester) async {
    var fired = 0;
    final c = Coalescer(window: window, onFire: () => fired++);

    c.trigger();
    await tester.pump(const Duration(milliseconds: 300));
    c.trigger();
    await tester.pump(const Duration(milliseconds: 300));
    c.trigger();
    expect(fired, 0, reason: 'nothing fires while the window is open');
    expect(c.isPending, isTrue);

    await tester.pump(const Duration(milliseconds: 500));
    expect(fired, 1);
    expect(c.isPending, isFalse);

    await tester.pump(const Duration(seconds: 10));
    expect(fired, 1, reason: 'and never again without a new trigger');
  });

  testWidgets('a steady stream cannot starve it: it fires one window after the '
      'FIRST trigger, not after the last', (tester) async {
    var fired = 0;
    final c = Coalescer(window: window, onFire: () => fired++);

    // A trigger every 400 ms for 3 s would postpone a debounce for ever.
    for (var i = 0; i < 8; i++) {
      c.trigger();
      await tester.pump(const Duration(milliseconds: 400));
    }
    expect(fired, greaterThanOrEqualTo(2));
    c.dispose();
  });

  testWidgets('a trigger after it fired starts a new window', (tester) async {
    var fired = 0;
    final c = Coalescer(window: window, onFire: () => fired++);

    c.trigger();
    await tester.pump(window);
    expect(fired, 1);

    c.trigger();
    c.trigger();
    await tester.pump(window);
    expect(fired, 2);
  });

  testWidgets('a trigger from inside onFire opens the next window (how a '
      'deferred refresh re-arms itself)', (tester) async {
    var fired = 0;
    late final Coalescer c;
    c = Coalescer(
      window: window,
      onFire: () {
        fired++;
        if (fired == 1) c.trigger();
      },
    );

    c.trigger();
    await tester.pump(window);
    expect(fired, 1);
    expect(c.isPending, isTrue);

    await tester.pump(window);
    expect(fired, 2);
    expect(c.isPending, isFalse);
  });

  testWidgets('dispose cancels a pending fire, and can be called twice', (
    tester,
  ) async {
    var fired = 0;
    final c = Coalescer(window: window, onFire: () => fired++);

    c.trigger();
    c.dispose();
    c.dispose();
    await tester.pump(const Duration(seconds: 5));

    expect(fired, 0);
    expect(c.isPending, isFalse);
  });
}
