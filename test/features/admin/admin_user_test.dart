import 'package:flutter_test/flutter_test.dart';

import 'package:laterite_app/features/auth/model/auth_session.dart';
import 'package:laterite_app/features/admin/model/admin_user.dart';

void main() {
  group('AdminUser.fromJson', () {
    test('parses the normal camelCase shape every admin function returns', () {
      final user = AdminUser.fromJson({
        'id': 'u1',
        'name': 'Ravi',
        'phone': '9876543210',
        'role': 'superuser',
        'isActive': true,
        'quarryId': 'q1',
        'createdAt': '2026-01-01T10:00:00+00:00',
      });

      expect(user.id, 'u1');
      expect(user.name, 'Ravi');
      expect(user.role, AppRole.superuser);
      expect(user.isActive, isTrue);
      expect(user.quarryId, 'q1');
      expect(user.createdAt, isNotNull);
      expect(user.tempPassword, isNull);
    });

    test('parses tempPassword when present (create-quarry / create-user)', () {
      final user = AdminUser.fromJson({
        'id': 'u1',
        'name': 'Ravi',
        'phone': '9876543210',
        'role': 'superuser',
        'isActive': true,
        'quarryId': 'q1',
        'tempPassword': 'Sw0rdfish1',
      });
      expect(user.tempPassword, 'Sw0rdfish1');
    });

    test('a completely empty map never throws', () {
      final user = AdminUser.fromJson(const {});
      expect(user.id, '');
      expect(user.name, '');
      expect(user.phone, '');
      expect(user.role, AppRole.user);
      expect(user.isActive, isFalse);
      expect(user.quarryId, isNull);
      expect(user.createdAt, isNull);
      expect(user.tempPassword, isNull);
    });

    test('null values for every field never throw', () {
      final user = AdminUser.fromJson({
        'id': null,
        'name': null,
        'phone': null,
        'role': null,
        'isActive': null,
        'quarryId': null,
        'createdAt': null,
        'tempPassword': null,
      });
      expect(user.id, '');
      expect(user.role, AppRole.user);
      expect(user.isActive, isFalse);
    });

    test('an unrecognised role string falls back to the least-privileged role', () {
      final user = AdminUser.fromJson({'role': 'owner'});
      expect(user.role, AppRole.user);
    });

    test('role "admin" parses as AppRole.admin rather than being rejected', () {
      // list-users never actually returns one (admins have no quarry), but
      // the parser itself should not special-case it away — a value this
      // function doesn't expect should still parse honestly, not silently
      // degrade to something else.
      final user = AdminUser.fromJson({'role': 'admin'});
      expect(user.role, AppRole.admin);
    });

    test('an unparseable createdAt never throws', () {
      final user = AdminUser.fromJson({'createdAt': 'not-a-date'});
      expect(user.createdAt, isNull);
    });

    test('wrong-typed isActive (not a bool) reads as false, not a crash', () {
      final user = AdminUser.fromJson({'isActive': 'true'});
      expect(user.isActive, isFalse);
    });
  });
}
