import 'package:supabase_flutter/supabase_flutter.dart';

import '../model/admin_quarry.dart';
import '../model/admin_user.dart';

/// Thin wrapper over the nine admin Edge Functions (docs/backend.md §9),
/// each called through `supabase.functions.invoke` — never a direct table
/// write, and never holding or asking for a service-role key, which exists
/// only inside the functions themselves.
///
/// Stateless on purpose: unlike `QuarryRepository`, there is no shared
/// in-memory collection to keep in sync across screens, so each screen
/// constructs its own `AdminApi(Supabase.instance.client)` rather than
/// reaching for a shared scope that would have nothing to coordinate.
class AdminApi {
  const AdminApi(this._client);

  final SupabaseClient _client;

  // ── Quarries ─────────────────────────────────────────────────────────

  Future<List<AdminQuarry>> listQuarries({bool includeInactive = true}) async {
    final data = await _invoke('list-quarries', {
      'includeInactive': includeInactive,
    });
    final rows = data['quarries'] as List? ?? const [];
    return rows
        .whereType<Map>()
        .map((q) => AdminQuarry.fromJson(Map<String, dynamic>.from(q)))
        .toList();
  }

  Future<({AdminQuarry quarry, AdminUser? firstUser})> createQuarry({
    required String name,
    String address = '',
    String phone = '',
    required String firstSuperuserName,
    required String firstSuperuserPhone,
    required String firstSuperuserPassword,
  }) async {
    final data = await _invoke('create-quarry', {
      'name': name,
      if (address.isNotEmpty) 'address': address,
      if (phone.isNotEmpty) 'phone': phone,
      'firstSuperuser': {
        'name': firstSuperuserName,
        'phone': firstSuperuserPhone,
        'password': firstSuperuserPassword,
      },
    });
    final quarry = AdminQuarry.fromJson(
      Map<String, dynamic>.from(data['quarry'] as Map),
    );
    final rawUser = data['firstUser'];
    final firstUser = rawUser is Map
        ? AdminUser.fromJson(Map<String, dynamic>.from(rawUser))
        : null;
    return (quarry: quarry, firstUser: firstUser);
  }

  Future<AdminQuarry> updateQuarry({
    required String quarryId,
    String? name,
    String? address,
    String? phone,
    String? challanPrefix,
  }) async {
    final body = <String, dynamic>{'quarryId': quarryId};
    if (name != null) body['name'] = name;
    if (address != null) body['address'] = address;
    if (phone != null) body['phone'] = phone;
    if (challanPrefix != null) body['challanPrefix'] = challanPrefix;
    final data = await _invoke('update-quarry', body);
    return AdminQuarry.fromJson(
      Map<String, dynamic>.from(data['quarry'] as Map),
    );
  }

  Future<({AdminQuarry quarry, int usersAffected, int sessionsRevoked})>
  setQuarryActive({required String quarryId, required bool isActive}) async {
    final data = await _invoke('set-quarry-active', {
      'quarryId': quarryId,
      'isActive': isActive,
    });
    return (
      quarry: AdminQuarry.fromJson(
        Map<String, dynamic>.from(data['quarry'] as Map),
      ),
      usersAffected: _int(data['usersAffected']),
      sessionsRevoked: _int(data['sessionsRevoked']),
    );
  }

  // ── Users ────────────────────────────────────────────────────────────

  Future<({AdminQuarry quarry, List<AdminUser> users})> listUsers(
    String quarryId,
  ) async {
    final data = await _invoke('list-users', {'quarryId': quarryId});
    final quarryJson = data['quarry'];
    final quarry = AdminQuarry.fromJson(
      quarryJson is Map ? Map<String, dynamic>.from(quarryJson) : const {},
    );
    final rows = data['users'] as List? ?? const [];
    final users = rows
        .whereType<Map>()
        .map((u) => AdminUser.fromJson(Map<String, dynamic>.from(u)))
        .toList();
    return (quarry: quarry, users: users);
  }

  Future<({AdminUser user, String? warning})> createUser({
    required String quarryId,
    required String name,
    required String phone,
    required String password,
    required String role,
  }) async {
    final data = await _invoke('create-user', {
      'quarryId': quarryId,
      'name': name,
      'phone': phone,
      'password': password,
      'role': role,
    });
    return (
      user: AdminUser.fromJson(Map<String, dynamic>.from(data['user'] as Map)),
      warning: data['warning'] as String?,
    );
  }

  Future<({AdminUser user, int sessionsRevoked})> changeUserRole({
    required String userId,
    required String role,
  }) async {
    final data = await _invoke('change-user-role', {
      'userId': userId,
      'role': role,
    });
    return (
      user: AdminUser.fromJson(Map<String, dynamic>.from(data['user'] as Map)),
      sessionsRevoked: _int(data['sessionsRevoked']),
    );
  }

  Future<
    ({String userId, String phone, String tempPassword, int sessionsRevoked})
  >
  resetUserPassword({required String userId, required String password}) async {
    final data = await _invoke('reset-user-password', {
      'userId': userId,
      'password': password,
    });
    return (
      userId: data['userId'] as String? ?? userId,
      phone: data['phone'] as String? ?? '',
      tempPassword: data['tempPassword'] as String? ?? '',
      sessionsRevoked: _int(data['sessionsRevoked']),
    );
  }

  Future<({AdminUser user, int sessionsRevoked, String? warning})>
  setUserActive({required String userId, required bool isActive}) async {
    final data = await _invoke('set-user-active', {
      'userId': userId,
      'isActive': isActive,
    });
    return (
      user: AdminUser.fromJson(Map<String, dynamic>.from(data['user'] as Map)),
      sessionsRevoked: _int(data['sessionsRevoked']),
      warning: data['warning'] as String?,
    );
  }

  // ── Plumbing ─────────────────────────────────────────────────────────

  /// Calls [functionName], unwraps the `{"data": ...}` envelope every admin
  /// function uses (docs/backend.md §9), and turns any failure into a
  /// `StateError` carrying the server's own `error.message` — the same
  /// "surface the server's own sentence" rule `SupabaseDataSource` follows
  /// for RPCs, so `friendlyErrorMessage` needs no admin-specific case.
  Future<Map<String, dynamic>> _invoke(
    String functionName,
    Map<String, dynamic> body,
  ) async {
    FunctionResponse response;
    try {
      response = await _client.functions.invoke(functionName, body: body);
    } on FunctionsFetchException {
      throw StateError('No internet connection. Please try again.');
    } on FunctionException catch (e) {
      throw StateError(_messageFrom(e));
    }

    final decoded = response.data;
    if (decoded is Map) {
      final payload = decoded['data'];
      if (payload is Map) return Map<String, dynamic>.from(payload);
      if (payload == null) return const {};
    }
    throw StateError('Unexpected response from "$functionName".');
  }

  /// Pulls `error.message` out of `{"error": {"code", "message"}}` — the
  /// shape every admin function's failure body uses (docs/backend.md §9).
  /// Falls back to the HTTP status if the body isn't that shape at all
  /// (a relay failure, a non-JSON body) — never a raw exception dump.
  String _messageFrom(FunctionException e) {
    final details = e.details;
    if (details is Map) {
      final error = details['error'];
      if (error is Map) {
        final message = error['message'];
        if (message is String && message.trim().isNotEmpty) {
          return message.trim();
        }
      }
    }
    return 'Request was rejected (${e.status}).';
  }

  int _int(Object? value) => value is num ? value.toInt() : 0;
}
