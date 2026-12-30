import 'package:flutter_test/flutter_test.dart';

import 'package:quarry_manager/features/auth/model/auth_session.dart';

void main() {
  group('AuthSession.fromProfile', () {
    test('parses quarry GSTIN with the rest of the profile', () {
      final session = AuthSession.fromProfile({
        'id': 'user-1',
        'name': 'Supervisor Dev',
        'phone': '9876543210',
        'role': 'superuser',
        'quarry_id': 'quarry-1',
        'quarries': {
          'name': 'Laterite Quarry',
          'address': 'Main Road',
          'phone': '9123456780',
          'gstin': '22AAAAA0000A1Z5',
        },
      });

      expect(session.userId, 'user-1');
      expect(session.role, AppRole.superuser);
      expect(session.quarryId, 'quarry-1');
      expect(session.quarryName, 'Laterite Quarry');
      expect(session.quarryAddress, 'Main Road');
      expect(session.quarryPhone, '9123456780');
      expect(session.quarryGstin, '22AAAAA0000A1Z5');
    });

    test('defaults a missing quarry GSTIN to blank', () {
      final session = AuthSession.fromProfile({
        'id': 'user-1',
        'name': 'Supervisor Dev',
        'phone': '9876543210',
        'role': 'superuser',
        'quarry_id': 'quarry-1',
        'quarries': {'name': 'Laterite Quarry'},
      });

      expect(session.quarryGstin, '');
    });
  });
}
