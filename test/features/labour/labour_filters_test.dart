import 'package:flutter_test/flutter_test.dart';

import 'package:quarry_manager/features/labour/model/labour.dart';
import 'package:quarry_manager/features/labour/model/labour_filters.dart';

void main() {
  Labour worker(String id, String name, {String role = 'Helper'}) =>
      Labour(id: id, name: name, role: role, createdAt: DateTime(2026, 1, 1));

  final workers = [
    worker('3', 'suresh', role: 'Driver'),
    worker('1', 'Ramesh', role: 'Crusher Operator'),
    worker('2', 'Mahesh', role: 'Loader Crew'),
  ];

  test('blank search returns a sorted copy', () {
    final result = LabourFilters.search(workers: workers, query: '   ');
    expect(result.map((worker) => worker.name), ['Mahesh', 'Ramesh', 'suresh']);
    expect(result, isNot(same(workers)));
    expect(workers.first.name, 'suresh');
  });

  test('matches name case-insensitively and trims query', () {
    final result = LabourFilters.search(workers: workers, query: '  MAH  ');
    expect(result.map((worker) => worker.name), ['Mahesh']);
  });

  test('matches role case-insensitively', () {
    final result = LabourFilters.search(workers: workers, query: 'driver');
    expect(result.map((worker) => worker.name), ['suresh']);
  });

  test('does not search phone or legacy payroll fields', () {
    final withPhone = [
      Labour(
        id: '1',
        name: 'Ramesh',
        phone: '9847012345',
        salary: 9847012345,
        otHours: 2,
        createdAt: DateTime(2026, 1, 1),
      ),
    ];
    expect(LabourFilters.search(workers: withPhone, query: '9847'), isEmpty);
  });

  test('ties are deterministic by exact name then id', () {
    final tied = [
      worker('b', 'ravi'),
      worker('c', 'Ravi'),
      worker('a', 'Ravi'),
    ];
    final result = LabourFilters.search(workers: tied, query: '');
    expect(result.map((worker) => worker.id), ['a', 'c', 'b']);
  });
}
