import 'dart:async';

import 'package:flutter/foundation.dart';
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
        _session = null;
        notifyListeners();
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

  Future<Map<String, dynamic>?> _readProfile(
    String userId,
    String quarryProjection,
  ) => _client!
      .from('profiles')
      .select(
        'id, name, phone, role, quarry_id, is_active, '
        'quarries($quarryProjection)',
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

    final quarry = data['quarries'] as Map<String, dynamic>?;
    return (
      session: AuthSession(
        userId: data['id'] as String,
        name: data['name'] as String? ?? '',
        phone: data['phone'] as String? ?? '',
        role: role,
        quarryId: data['quarry_id'] as String?,
        quarryName: quarry?['name'] as String?,
        quarryAddress: quarry?['address'] as String? ?? '',
        quarryPhone: quarry?['phone'] as String? ?? '',
        quarryGstin: quarry?['gstin'] as String? ?? '',
      ),
      disabled: false,
    );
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
        _session = null;
        notifyListeners();
        throw AuthFailure(
          result.disabled
              ? 'Your account has been disabled. Contact your admin.'
              : 'Your account is not set up correctly. Contact your admin.',
        );
      }

      _session = result.session;
      notifyListeners();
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
      _session = null;
      notifyListeners();
      return;
    }

    try {
      final result = await _fetchProfile(userId);
      if (result.session == null) {
        if (result.disabled) {
          await _client.auth.signOut();
        }
        _session = null;
      } else {
        _session = result.session;
      }
    } catch (_) {
      _session = null;
    }
    notifyListeners();
  }

  Future<void> logout() async {
    try {
      await _client!.auth.signOut();
    } catch (_) {}
    _session = null;
    notifyListeners();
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
