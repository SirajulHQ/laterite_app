import 'package:flutter_test/flutter_test.dart';
import 'package:quarry_manager/core/utils/startup_probe.dart';

void main() {
  late List<String> lines;
  late bool savedEnabled;
  late void Function(String) savedSink;

  setUp(() {
    lines = [];
    savedEnabled = StartupProbe.enabled;
    savedSink = StartupProbe.sink;
    StartupProbe.sink = lines.add;
  });

  tearDown(() {
    StartupProbe.enabled = savedEnabled;
    StartupProbe.sink = savedSink;
  });

  test('off by default: runs the read, logs nothing', () async {
    StartupProbe.enabled = false;
    final probe = StartupProbe.startLoad('init');

    final result = await probe.measure(
      'loads',
      () async => [1, 2, 3],
      rows: (r) => r.length,
    );
    probe.finish();
    StartupProbe.begin();
    StartupProbe.mark('anything');

    expect(result, [1, 2, 3]);
    expect(lines, isEmpty);
  });

  test('on: one line per read and a total with requests and rows', () async {
    StartupProbe.enabled = true;
    final probe = StartupProbe.startLoad('init');

    await probe.measure('loads', () async => [1, 2, 3], rows: (r) => r.length);
    await probe.measure(
      'labour',
      () async => [1, 2],
      rows: (r) => r.length,
      requests: 2,
    );
    probe.finish();

    expect(lines[0], startsWith('[startup:init] loads: 3 rows,'));
    expect(lines[0], contains('(1 request)'));
    expect(lines[1], startsWith('[startup:init] labour: 2 rows,'));
    expect(lines[1], contains('(2 requests)'));
    expect(lines[2], startsWith('[startup:init] TOTAL: 3 requests, 5 rows,'));
  });

  test('a failing read propagates unchanged and logs no total', () async {
    StartupProbe.enabled = true;
    final probe = StartupProbe.startLoad('init');

    await expectLater(
      probe.measure<List<int>>('loads', () async => throw StateError('boom')),
      throwsA(isA<StateError>()),
    );
    expect(lines, isEmpty);
  });

  test('mark logs once per session and again after begin()', () {
    StartupProbe.enabled = true;
    StartupProbe.begin();

    StartupProbe.mark('dashboard first data');
    StartupProbe.mark('dashboard first data');
    expect(lines, hasLength(1));
    expect(lines.single, contains('dashboard first data at'));

    StartupProbe.begin();
    StartupProbe.mark('dashboard first data');
    expect(lines, hasLength(2));
  });
}
