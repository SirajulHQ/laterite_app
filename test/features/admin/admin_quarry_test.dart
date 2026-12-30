import 'package:flutter_test/flutter_test.dart';

import 'package:quarry_manager/features/admin/model/admin_quarry.dart';

void main() {
  group('AdminQuarry.fromJson', () {
    test('parses the camelCase shape list-quarries returns', () {
      final quarry = AdminQuarry.fromJson({
        'id': 'q1',
        'name': 'Test Quarry',
        'address': '123 Main Rd',
        'phone': '9876543210',
        'gstin': '22AAAAA0000A1Z5',
        'challanPrefix': 'LQ',
        'isActive': true,
        'createdAt': '2026-01-01T10:00:00+00:00',
        'userCount': 5,
        'activeUserCount': 4,
        'superuserCount': 1,
      });

      expect(quarry.id, 'q1');
      expect(quarry.name, 'Test Quarry');
      expect(quarry.gstin, '22AAAAA0000A1Z5');
      expect(quarry.challanPrefix, 'LQ');
      expect(quarry.isActive, isTrue);
      expect(quarry.createdAt, DateTime.parse('2026-01-01T10:00:00+00:00'));
      expect(quarry.userCount, 5);
      expect(quarry.activeUserCount, 4);
      expect(quarry.superuserCount, 1);
    });

    test('parses the raw snake_case shape create/update/set-active return, '
        'with counts absent', () {
      final quarry = AdminQuarry.fromJson({
        'id': 'q1',
        'name': 'Test Quarry',
        'address': '123 Main Rd',
        'phone': '9876543210',
        'challan_prefix': 'LQ',
        'is_active': false,
        'created_at': '2026-01-01T10:00:00+00:00',
      });

      expect(quarry.challanPrefix, 'LQ');
      expect(quarry.isActive, isFalse);
      expect(quarry.userCount, isNull);
      expect(quarry.activeUserCount, isNull);
      expect(quarry.superuserCount, isNull);
    });

    test('a completely empty map never throws and reads as inactive/blank', () {
      final quarry = AdminQuarry.fromJson(const {});
      expect(quarry.id, '');
      expect(quarry.name, '');
      expect(quarry.address, '');
      expect(quarry.phone, '');
      expect(quarry.gstin, '');
      expect(quarry.challanPrefix, '');
      expect(quarry.isActive, isFalse);
      expect(quarry.createdAt, isNull);
      expect(quarry.userCount, isNull);
    });

    test('null values for every field never throw', () {
      final quarry = AdminQuarry.fromJson({
        'id': null,
        'name': null,
        'address': null,
        'phone': null,
        'challanPrefix': null,
        'challan_prefix': null,
        'isActive': null,
        'is_active': null,
        'createdAt': null,
        'userCount': null,
      });
      expect(quarry.id, '');
      expect(quarry.isActive, isFalse);
      expect(quarry.createdAt, isNull);
    });

    test('wrong-typed fields never throw (numbers/bools where strings go)', () {
      final quarry = AdminQuarry.fromJson({
        'id': 42,
        'name': true,
        'gstin': 22,
        'isActive': 'true', // string, not bool
        'createdAt': 20260101,
      });
      expect(quarry.id, ''); // not a String, defaults to ''
      expect(quarry.name, '');
      expect(quarry.gstin, '');
      expect(quarry.isActive, isFalse); // only `== true` counts
      expect(quarry.createdAt, isNull);
    });

    test('an unparseable createdAt date string never throws', () {
      final quarry = AdminQuarry.fromJson({'createdAt': 'not-a-date'});
      expect(quarry.createdAt, isNull);
    });

    test('camelCase is preferred over snake_case when both are present', () {
      final quarry = AdminQuarry.fromJson({
        'challanPrefix': 'NEW',
        'challan_prefix': 'OLD',
        'isActive': true,
        'is_active': false,
      });
      expect(quarry.challanPrefix, 'NEW');
      expect(quarry.isActive, isTrue);
    });
  });

  test('copyWith only changes the given fields', () {
    final original = AdminQuarry.fromJson({
      'id': 'q1',
      'name': 'Original',
      'address': 'Addr',
      'phone': '9876543210',
      'gstin': '22AAAAA0000A1Z5',
      'challanPrefix': 'LQ',
      'isActive': true,
      'userCount': 3,
    });
    final updated = original.copyWith(
      name: 'Renamed',
      gstin: '29BBBBB1111B2Z6',
      isActive: false,
    );
    expect(updated.id, 'q1');
    expect(updated.name, 'Renamed');
    expect(updated.address, 'Addr');
    expect(updated.gstin, '29BBBBB1111B2Z6');
    expect(updated.isActive, isFalse);
    expect(updated.userCount, 3);
  });
}
