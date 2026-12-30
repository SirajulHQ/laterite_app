import 'package:flutter_test/flutter_test.dart';

import 'package:quarry_manager/features/trucks/model/truck.dart';
import 'package:quarry_manager/features/trucks/model/truck_stats.dart';
import 'package:quarry_manager/features/trucks/model/truck_filters.dart';

Truck t(
  String id,
  String number, {
  String driver = '',
  String phone = '',
  String owner = '',
}) => Truck(
  id: id,
  number: number,
  driverName: driver,
  driverPhone: phone,
  ownerName: owner,
  createdAt: DateTime(2026, 1, 1),
);

TruckStats s(String id, int loads) =>
    TruckStats(truckId: id, loadCount: loads, totalSales: loads * 100.0);

List<String> numbers(List<Truck> list) => list.map((e) => e.number).toList();

void main() {
  List<Truck> apply(
    List<Truck> trucks, {
    List<TruckStats>? stats,
    String query = '',
    TruckFilter filter = TruckFilter.all,
  }) => TruckFilters.apply(
    trucks: trucks,
    stats: stats,
    query: query,
    filter: filter,
  );

  group('plate matching', () {
    final fleet = [
      t('1', 'KL-01-AB-1234'),
      t('2', 'KL-07-CD-9999'),
      t('3', 'tn 09 ef 5555'),
    ];

    test('a plate typed without dashes finds the dashed number', () {
      expect(numbers(apply(fleet, query: 'KL01AB1234')), ['KL-01-AB-1234']);
      expect(numbers(apply(fleet, query: 'kl01ab1234')), ['KL-01-AB-1234']);
    });

    test('spaces and dashes in the query do not matter', () {
      expect(numbers(apply(fleet, query: 'kl 07 cd')), ['KL-07-CD-9999']);
      expect(numbers(apply(fleet, query: 'KL-07-CD-9999')), ['KL-07-CD-9999']);
      expect(numbers(apply(fleet, query: ' kl-07 ')), ['KL-07-CD-9999']);
    });

    test('a plate stored with spaces and lower case is found too', () {
      expect(numbers(apply(fleet, query: 'TN09EF5555')), ['tn 09 ef 5555']);
      expect(numbers(apply(fleet, query: 'tn-09')), ['tn 09 ef 5555']);
    });

    test('a partial plate matches every truck that contains it', () {
      expect(numbers(apply(fleet, query: 'kl')), [
        'KL-01-AB-1234',
        'KL-07-CD-9999',
      ]);
      expect(numbers(apply(fleet, query: '9999')), ['KL-07-CD-9999']);
    });

    test('a plate that is in no truck matches nobody', () {
      expect(apply(fleet, query: 'KL99ZZ0000'), isEmpty);
    });

    test('letters and a number together are one plate-like query, not '
        'split', () {
      final trucks = [t('1', 'KL-01-AB-1234', driver: 'Ravi')];
      expect(apply(trucks, query: 'ravi 2'), isEmpty);
    });
  });

  group('driver, phone and owner', () {
    final fleet = [
      t('1', 'KL-01', driver: 'Ravi Kumar', phone: '9847012345'),
      t('2', 'KL-02', driver: 'Anil', phone: '98470 99999', owner: 'Sunil Co'),
      t('3', 'KL-03', owner: 'Ravi Transports'),
    ];

    test('finds a driver by name, case-insensitively', () {
      expect(numbers(apply(fleet, query: 'KUMAR')), ['KL-01']);
      expect(numbers(apply(fleet, query: 'anil')), ['KL-02']);
    });

    test('finds a truck by its owner', () {
      expect(numbers(apply(fleet, query: 'sunil')), ['KL-02']);
      expect(numbers(apply(fleet, query: 'transports')), ['KL-03']);
      expect(numbers(apply(fleet, query: 'ravi')), ['KL-01', 'KL-03']);
    });

    test('finds a driver phone typed with +91, spaces or dashes', () {
      expect(numbers(apply(fleet, query: '+91 98470 12345')), ['KL-01']);
      expect(numbers(apply(fleet, query: '98470-12345')), ['KL-01']);
      expect(numbers(apply(fleet, query: '9847012345')), ['KL-01']);
    });

    test('finds a phone that is stored with a space', () {
      expect(numbers(apply(fleet, query: '9847099999')), ['KL-02']);
      expect(numbers(apply(fleet, query: '98470 99999')), ['KL-02']);
    });

    test('a partial digit run matches every phone that has it', () {
      expect(numbers(apply(fleet, query: '98470')), ['KL-01', 'KL-02']);
    });
  });

  group('queries with nothing to look for', () {
    final fleet = [
      t('1', 'KL-01-AB-1234', driver: 'Anil-K', phone: '9847012345'),
      t('2', 'KL-02-BB-2222', phone: '+91 90000 11111'),
    ];

    test('"-" does not match everything, though every plate has dashes', () {
      expect(apply(fleet, query: '-'), isEmpty);
      expect(apply(fleet, query: ' - '), isEmpty);
      expect(apply(fleet, query: '--'), isEmpty);
    });

    test('other punctuation matches nothing', () {
      expect(apply(fleet, query: '+'), isEmpty);
      expect(apply(fleet, query: '/'), isEmpty);
      expect(apply(fleet, query: '.'), isEmpty);
    });

    test('"+91" alone is not a way to match every phone', () {
      // Its digits are empty, so no digit match is made. It only finds the
      // phone that literally has "+91" written in it.
      expect(numbers(apply(fleet, query: '+91')), ['KL-02-BB-2222']);
    });

    test('a blank query matches everyone', () {
      expect(apply(fleet, query: '').length, 2);
      expect(apply(fleet, query: '   ').length, 2);
    });

    test('a query with a dot is not plate-like, so it only matches as '
        'typed', () {
      expect(apply(fleet, query: 'anil-k'), hasLength(1));
      expect(apply(fleet, query: 'anil.k'), isEmpty);
    });
  });

  group('the load filter', () {
    final fleet = [t('a', 'KL-01'), t('b', 'KL-02'), t('c', 'KL-03')];
    // a has loads, b has a stats row with 0, c has no row at all.
    final stats = [s('a', 3), s('b', 0)];

    test('with loads is a count above zero', () {
      expect(
        numbers(apply(fleet, stats: stats, filter: TruckFilter.withLoads)),
        ['KL-01'],
      );
    });

    test('no loads is no row or a count of zero', () {
      expect(numbers(apply(fleet, stats: stats, filter: TruckFilter.noLoads)), [
        'KL-02',
        'KL-03',
      ]);
    });

    test('with loads and no loads are everyone, with no overlap', () {
      final with_ = apply(fleet, stats: stats, filter: TruckFilter.withLoads);
      final without = apply(fleet, stats: stats, filter: TruckFilter.noLoads);
      expect(with_.length + without.length, fleet.length);
      expect(
        with_
            .map((e) => e.id)
            .toSet()
            .intersection(without.map((e) => e.id).toSet()),
        isEmpty,
      );
    });

    test('an empty stats list means nobody has loads', () {
      expect(
        apply(fleet, stats: const [], filter: TruckFilter.withLoads),
        isEmpty,
      );
      expect(
        apply(fleet, stats: const [], filter: TruckFilter.noLoads),
        hasLength(3),
      );
    });

    test('stats for a truck that no longer exists are ignored', () {
      expect(
        numbers(
          apply(fleet, stats: [s('gone', 9)], filter: TruckFilter.withLoads),
        ),
        isEmpty,
      );
    });

    test('with stats not loaded a load filter is ignored, not empty', () {
      expect(numbers(apply(fleet, filter: TruckFilter.withLoads)), [
        'KL-01',
        'KL-02',
        'KL-03',
      ]);
      expect(numbers(apply(fleet, filter: TruckFilter.noLoads)), [
        'KL-01',
        'KL-02',
        'KL-03',
      ]);
    });

    test('search still applies with stats not loaded', () {
      expect(
        numbers(apply(fleet, query: '02', filter: TruckFilter.withLoads)),
        ['KL-02'],
      );
    });

    test('a search and a chip must both hold', () {
      expect(
        numbers(
          apply(fleet, stats: stats, query: 'kl0', filter: TruckFilter.noLoads),
        ),
        ['KL-02', 'KL-03'],
      );
      expect(
        numbers(
          apply(
            fleet,
            stats: stats,
            query: 'kl-03',
            filter: TruckFilter.withLoads,
          ),
        ),
        isEmpty,
      );
    });
  });

  group('order', () {
    test('by number, case-insensitively', () {
      final fleet = [
        t('1', 'kl-10'),
        t('2', 'KL-02'),
        t('3', 'Kl-01'),
        t('4', 'AB-99'),
      ];
      expect(numbers(apply(fleet)), ['AB-99', 'Kl-01', 'KL-02', 'kl-10']);
    });

    test('the chips keep that order', () {
      final fleet = [t('b', 'KL-02'), t('a', 'KL-01'), t('c', 'KL-03')];
      expect(
        numbers(
          apply(
            fleet,
            stats: [s('a', 1), s('b', 1)],
            filter: TruckFilter.withLoads,
          ),
        ),
        ['KL-01', 'KL-02'],
      );
    });

    test('the order never depends on the input order', () {
      final fleet = [
        t('3', 'KL-01'),
        t('1', 'kl-01'),
        t('2', 'KL-01'),
        t('4', 'AB-01'),
      ];
      final forwards = apply(fleet).map((e) => e.id).toList();
      final backwards = apply(
        fleet.reversed.toList(),
      ).map((e) => e.id).toList();
      expect(forwards, backwards);
      expect(forwards, ['4', '2', '3', '1']);
    });

    test('does not change the list it is given', () {
      final fleet = [t('2', 'KL-02'), t('1', 'KL-01')];
      apply(fleet, query: 'kl');
      expect(numbers(fleet), ['KL-02', 'KL-01']);
    });
  });

  group('noMatchesMessage', () {
    test('names what is active', () {
      expect(
        TruckFilters.noMatchesMessage('', TruckFilter.withLoads),
        'No trucks have any loads yet',
      );
      expect(
        TruckFilters.noMatchesMessage('', TruckFilter.noLoads),
        'Every truck has loads',
      );
      expect(
        TruckFilters.noMatchesMessage('kl9', TruckFilter.all),
        "No trucks match 'kl9'",
      );
      expect(
        TruckFilters.noMatchesMessage('kl9', TruckFilter.withLoads),
        "No trucks with loads match 'kl9'",
      );
      expect(
        TruckFilters.noMatchesMessage('kl9', TruckFilter.noLoads),
        "No trucks without loads match 'kl9'",
      );
    });

    test('trims the query and ignores a blank one', () {
      expect(
        TruckFilters.noMatchesMessage('  kl9 ', TruckFilter.all),
        "No trucks match 'kl9'",
      );
      expect(
        TruckFilters.noMatchesMessage('   ', TruckFilter.noLoads),
        'Every truck has loads',
      );
    });
  });
}
