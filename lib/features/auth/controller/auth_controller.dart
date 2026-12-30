import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../model/auth_session.dart';
import '../utils/phone_normalizer.dart';

/// Thrown by [AuthController.login] with a user-facing error message.
class AuthFailure implements Exception {
  const AuthFailure(this.message);
  final String message;

  @override
  String toString() => message;
}

typedef _ProfileLookup = ({AuthSession? session, bool disabled});

/// Session state for the app (`login`, `logout`, `restoreSession`).
class AuthController extends ChangeNotifier {
  AuthController(SupabaseClient client) : _client = client {
    _authSubscription = client.auth.onAuthStateChange.listen((state) {
      if (state.event == AuthChangeEvent.signedOut && _session != null) {
        _setSession(null);
      }
    });
  }

  @visibleForTesting
  AuthController.forTesting(AuthSession? session)
    : _client = null,
      _session = session;

  final SupabaseClient? _client;
  StreamSubscription<AuthState>? _authSubscription;

  AuthSession? _session;
  AuthSession? get session => _session;
  bool get isSignedIn => _session != null;

  /// Request header naming the quarry a request acts in. The database's RLS
  /// helpers (migration 0057) accept it only for a quarry the caller belongs
  /// to, and fall back to the home quarry when it is missing.
  static const quarryHeader = 'x-quarry-id';

  static String _quarryPrefKey(String userId) => 'active_quarry_$userId';

  /// Sets the session, points every request at its quarry, then notifies.
  /// The header is set first so a repository built by a listener already
  /// reads the right quarry.
  void _setSession(AuthSession? session) {
    _session = session;
    _applyQuarryHeader(session);
    notifyListeners();
  }

  void _applyQuarryHeader(AuthSession? session) {
    final client = _client;
    if (client == null) return;
    final headers = Map<String, String>.from(client.headers);
    final quarryId = session == null || session.isAdmin
        ? null
        : session.quarryId;
    if (quarryId == null) {
      if (!headers.containsKey(quarryHeader)) return;
      headers.remove(quarryHeader);
    } else {
      if (headers[quarryHeader] == quarryId) return;
      headers[quarryHeader] = quarryId;
    }
    client.headers = headers;
  }

  /// Switches the quarry the app works in. Only quarries in
  /// [AuthSession.memberships] are accepted; the choice is remembered on
  /// this phone for the next sign-in.
  Future<void> selectQuarry(String quarryId) async {
    final current = _session;
    if (current == null || current.quarryId == quarryId) return;
    final next = current.withQuarry(quarryId);
    if (identical(next, current)) return;
    _setSession(next);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_quarryPrefKey(next.userId), quarryId);
    } catch (_) {
      // Remembering the choice is a convenience; the switch already happened.
    }
  }

  /// Active quarries the user belongs to, home quarry first. Empty when the
  /// server predates multi-quarry membership (migration 0057).
  Future<List<QuarryMembership>> _readMemberships(
    String userId,
    String? homeQuarryId,
  ) async {
    final List<dynamic> rows;
    try {
      rows = await _client!
          .from('quarry_members')
          .select(
            'quarry_id, role, created_at, '
            'quarries(name, address, phone, gstin, is_active)',
          )
          .eq('user_id', userId)
          .order('created_at');
    } on PostgrestException catch (error) {
      final missingTable =
          error.code == '42P01' ||
          error.code == 'PGRST205' ||
          error.message.toLowerCase().contains('quarry_members');
      if (missingTable) return const [];
      rethrow;
    }
    final list = <QuarryMembership>[
      for (final row in rows)
        if (row is Map)
          ?QuarryMembership.fromRow(Map<String, dynamic>.from(row)),
    ];
    final home = list.indexWhere((m) => m.quarryId == homeQuarryId);
    if (home > 0) list.insert(0, list.removeAt(home));
    return list;
  }

  /// Adds the user's memberships to [base] and selects a quarry: the one
  /// last chosen on this phone if it is still theirs, else the home quarry,
  /// else the first.
  Future<AuthSession> _withMemberships(AuthSession base) async {
    if (base.isAdmin) return base;
    final list = await _readMemberships(base.userId, base.quarryId);
    if (list.isEmpty) return base;

    String? saved;
    try {
      final prefs = await SharedPreferences.getInstance();
      saved = prefs.getString(_quarryPrefKey(base.userId));
    } catch (_) {}

    bool has(String? id) => id != null && list.any((m) => m.quarryId == id);
    final pick = has(saved)
        ? saved!
        : has(base.quarryId)
        ? base.quarryId!
        : list.first.quarryId;
    return base.withMemberships(list).withQuarry(pick);
  }

  Future<Map<String, dynamic>?> _readProfile(
    String userId,
    String quarryProjection,
  ) => _client!
      .from('profiles')
      .select(
        'id, name, phone, role, quarry_id, is_active, '
        // Named: quarry_members also links profiles to quarries, and an
        // unnamed embed would be ambiguous if that ever became a junction.
        'quarries!profiles_quarry_id_fkey($quarryProjection)',
      )
      .eq('id', userId)
      .maybeSingle();

  Future<_ProfileLookup> _fetchProfile(String userId) async {
    Map<String, dynamic>? data;
    try {
      data = await _readProfile(userId, 'name, address, phone, gstin');
    } on PostgrestException catch (error) {
      final missingGstin =
          error.code == '42703' ||
          error.message.toLowerCase().contains('gstin');
      if (!missingGstin) rethrow;
      // Backward-compatible rollout: users can still sign in before migration
      // 0035 reaches this environment. Challans omit GSTIN until it does.
      data = await _readProfile(userId, 'name, address, phone');
    }

    if (data == null) return (session: null, disabled: false);
    if (data['is_active'] != true) return (session: null, disabled: true);

    final role = AppRole.fromValue(data['role'] as String?);
    if (role == null) return (session: null, disabled: false);

    final session = await _withMemberships(AuthSession.fromProfile(data));
    return (session: session, disabled: false);
  }

  Future<void> login(String phone, String password) async {
    final digits = normalizePhoneDigits(phone);
    if (digits == null) {
      throw const AuthFailure('Enter a valid 10-digit phone number.');
    }

    try {
      final response = await _client!.auth.signInWithPassword(
        email: syntheticEmailForPhone(digits),
        password: password,
      );
      final userId = response.user?.id;
      if (userId == null) {
        throw const AuthFailure('Could not sign in. Please try again.');
      }

      final result = await _fetchProfile(userId);
      if (result.session == null) {
        await _client.auth.signOut();
        _setSession(null);
        throw AuthFailure(
          result.disabled
              ? 'Your account has been disabled. Contact your admin.'
              : 'Your account is not set up correctly. Contact your admin.',
        );
      }

      _setSession(result.session);
    } on AuthFailure {
      rethrow;
    } on AuthException {
      throw const AuthFailure('Wrong phone number or password.');
    } on PostgrestException {
      throw const AuthFailure(
        'Signed in, but could not load your account. Please try again.',
      );
    } catch (error) {
      if (_looksLikeNetworkError(error)) {
        throw const AuthFailure('No internet connection. Please try again.');
      }
      throw const AuthFailure('Something went wrong. Please try again.');
    }
  }

  /// Re-verifies any persisted session against the user's `profiles` row at startup.
  Future<void> restoreSession() async {
    final userId = _client!.auth.currentSession?.user.id;
    if (userId == null) {
      _setSession(null);
      return;
    }

    AuthSession? restored;
    try {
      final result = await _fetchProfile(userId);
      if (result.session == null) {
        if (result.disabled) {
          await _client.auth.signOut();
        }
      } else {
        restored = result.session;
      }
    } catch (_) {
      restored = null;
    }
    _setSession(restored);
  }

  Future<void> logout() async {
    try {
      await _client!.auth.signOut();
    } catch (_) {}
    _setSession(null);
  }

  /// Re-authenticates with [currentPassword] before updating to [newPassword].
  Future<void> changePassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    final session = _session;
    if (session == null) {
      throw const AuthFailure('You are not signed in.');
    }
    final client = _client!;

    try {
      await client.auth.signInWithPassword(
        email: syntheticEmailForPhone(session.phone),
        password: currentPassword,
      );
    } on AuthException {
      throw const AuthFailure('Current password is incorrect.');
    } catch (error) {
      if (_looksLikeNetworkError(error)) {
        throw const AuthFailure('No internet connection. Please try again.');
      }
      throw const AuthFailure('Could not verify your current password.');
    }

    try {
      await client.auth.updateUser(UserAttributes(password: newPassword));
    } on AuthException catch (e) {
      throw AuthFailure(e.message);
    } catch (error) {
      if (_looksLikeNetworkError(error)) {
        throw const AuthFailure('No internet connection. Please try again.');
      }
      throw const AuthFailure(
        'Could not update your password. Please try again.',
      );
    }
  }

  bool _looksLikeNetworkError(Object error) {
    final text = error.toString().toLowerCase();
    return text.contains('socketexception') ||
        text.contains('clientexception') ||
        text.contains('failed host lookup') ||
        text.contains('network is unreachable') ||
        text.contains('connection refused') ||
        text.contains('connection timed out');
  }

  @override
  void dispose() {
    _authSubscription?.cancel();
    super.dispose();
  }
}
