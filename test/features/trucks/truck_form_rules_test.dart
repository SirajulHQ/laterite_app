import 'package:flutter_test/flutter_test.dart';

import 'package:quarry_manager/features/trucks/model/truck.dart';
import 'package:quarry_manager/features/trucks/model/truck_form_rules.dart';

/// Plate format and duplicates, capacity, phone, the type options with their
/// fallback for old free-text values, and the defaults.
void main() {
  Truck truck(String id, String number) =>
      Truck(id: id, number: number, createdAt: DateTime(2026, 1, 1));

  final fleet = [
    truck('t1', 'KL-10-BK-4821'),
    truck('t2', 'KL 71 B 1940'),
    truck('t3', 'kl55m6034'),
  ];

  group('defaults', () {
    test('a new truck starts as 10-Wheeler, 28 tons', () {
      expect(TruckFormRules.defaultType, '10-Wheeler');
      expect(TruckFormRules.defaultCapacity, '28');
      expect(TruckFormRules.typeOptions, contains('10-Wheeler'));
    });
  });

  group('plate format', () {
    test('accepts the usual Indian shapes, with or without separators', () {
      for (final plate in [
        'KL-10-BK-4821',
        'KL10BK4821',
        'KL 71 B 1940',
        'kl-55-m-6034',
        'DL-1C-1234',
        'KL-07-1234',
        '22 BH 1234 AA',
        '22BH1234A',
      ]) {
        expect(TruckFormRules.plateLooksValid(plate), isTrue, reason: plate);
      }
    });

    test('refuses things that are not plates', () {
      for (final plate in [
        'TRUCK 1',
        '1234',
        'KL',
        'KL-10-BK-48215',
        'KL-10-BKXY-4821',
        'KL/10/BK/4821',
        'KL.10.BK.4821',
        '',
      ]) {
        expect(TruckFormRules.plateLooksValid(plate), isFalse, reason: plate);
      }
    });

    test('validatePlate: required, length, format', () {
      String? v(String value) =>
          TruckFormRules.validatePlate(value, trucks: const []);
      expect(v(''), 'Enter the plate number');
      expect(v('   '), 'Enter the plate number');
      expect(v('TRUCK 1'), 'Use a format like KL-10-BK-4821');
      expect(v('K' * 33), 'Use 32 characters or fewer');
      expect(v('KL-10-BK-4821'), isNull);
    });

    test('an unchanged plate from before the rules is not re-checked', () {
      expect(
        TruckFormRules.validatePlate(
          'old truck 7',
          trucks: [truck('t9', 'OLD TRUCK 7')],
          original: 'OLD TRUCK 7',
          selfId: 't9',
        ),
        isNull,
      );
      // Changing it does bring the rules in.
      expect(
        TruckFormRules.validatePlate(
          'OLD TRUCK 8',
          trucks: const [],
          original: 'OLD TRUCK 7',
        ),
        'Use a format like KL-10-BK-4821',
      );
    });

    test('cleanPlate trims, upper-cases and collapses spaces', () {
      expect(TruckFormRules.cleanPlate('  kl  71 b   1940 '), 'KL 71 B 1940');
      expect(TruckFormRules.cleanPlate('kl-10-bk-4821'), 'KL-10-BK-4821');
    });
  });

  group('duplicate plates', () {
    test('match ignoring case, dashes and spaces', () {
      for (final plate in [
        'KL-10-BK-4821',
        'kl10bk4821',
        'KL 10 BK 4821',
        'KL71B1940',
        'KL-55-M-6034',
      ]) {
        expect(
          TruckFormRules.isDuplicatePlate(plate, fleet),
          isTrue,
          reason: plate,
        );
      }
      expect(TruckFormRules.isDuplicatePlate('KL-10-BK-4822', fleet), isFalse);
    });

    test('a truck is never its own duplicate', () {
      expect(
        TruckFormRules.isDuplicatePlate('KL10BK4821', fleet, selfId: 't1'),
        isFalse,
      );
      expect(
        TruckFormRules.validatePlate(
          'KL-10-BK-4821',
          trucks: fleet,
          original: 'KL-10-BK-4821',
          selfId: 't1',
        ),
        isNull,
      );
    });

    test('validatePlate reports the duplicate', () {
      expect(
        TruckFormRules.validatePlate('kl 71 b 1940', trucks: fleet),
        'This plate number is already saved',
      );
      // Editing t1 to t2's plate is a duplicate too.
      expect(
        TruckFormRules.validatePlate(
          'KL-71-B-1940',
          trucks: fleet,
          original: 'KL-10-BK-4821',
          selfId: 't1',
        ),
        'This plate number is already saved',
      );
    });
  });

  group('capacity', () {
    test('required, numeric, above 0, at most 2 decimals', () {
      String? v(String value) => TruckFormRules.validateCapacity(value);
      expect(v(''), 'Enter the capacity');
      expect(v('abc'), 'Enter a number');
      expect(v('0'), 'Enter a capacity above 0');
      expect(v('0.00'), 'Enter a capacity above 0');
      expect(v('28.555'), 'Up to 2 decimals');
      expect(v('12345678901'), 'Up to 2 decimals');
      expect(v('28'), isNull);
      expect(v(' 28.5 '), isNull);
    });

    test('capacityText never shows a trailing .0 and never rounds', () {
      expect(TruckFormRules.capacityText(28), '28');
      expect(TruckFormRules.capacityText(28.5), '28.5');
      expect(TruckFormRules.capacityText(12.25), '12.25');
    });
  });

  group('phone', () {
    test('optional; otherwise a 10-digit Indian mobile', () {
      String? v(String value) => TruckFormRules.validatePhone(value);
      expect(v(''), isNull);
      expect(v('9847155210'), isNull);
      expect(v('+91 98471 55210'), isNull);
      expect(v('98471-55210'), isNull);
      expect(v('12345'), 'Enter a 10-digit mobile number');
      expect(v('1234567890'), 'Enter a 10-digit mobile number');
    });

    test('an unchanged old phone is not re-checked', () {
      expect(
        TruckFormRules.validatePhone('0484 234567', original: '0484 234567'),
        isNull,
      );
    });
  });

  group('truck type options', () {
    test('a known or empty type uses the standard list', () {
      expect(TruckFormRules.typeOptionsFor(''), TruckFormRules.typeOptions);
      expect(
        TruckFormRules.typeOptionsFor('tipper'),
        TruckFormRules.typeOptions,
      );
    });

    test('an old free-text type is kept as the first option', () {
      final options = TruckFormRules.typeOptionsFor('  Lorry (old) ');
      expect(options.first, 'Lorry (old)');
      expect(options.skip(1), TruckFormRules.typeOptions);
    });

    test('the selected value is the list entry, the old text, or null', () {
      expect(TruckFormRules.selectedType(''), isNull);
      expect(TruckFormRules.selectedType('10-wheeler'), '10-Wheeler');
      expect(TruckFormRules.selectedType('Lorry (old)'), 'Lorry (old)');
      // The selected value is always one of the options.
      for (final saved in ['', 'tipper', 'Lorry (old)']) {
        final selected = TruckFormRules.selectedType(saved);
        if (selected != null) {
          expect(TruckFormRules.typeOptionsFor(saved), contains(selected));
        }
      }
    });
  });
}
