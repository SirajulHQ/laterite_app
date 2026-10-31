import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../model/auth_session.dart';
import '../utils/phone_normalizer.dart';

/// Thrown by [AuthController.login]. `.message` is already a sentence fit
/// for a toast — callers should show it as-is, the same way the rest of the
/// app shows `ApiException`/caught-error text.
class AuthFailure implements Exception {
  const AuthFailure(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Outcome of checking a signed-in user's own `profiles` row.
typedef _ProfileLookup = ({AuthSession? session, bool disabled});

/// Session state for the whole app: `login`, `logout`, `restoreSession`, and
/// an [AuthSession] once signed in. Mirrors [QuarryRepository]'s role as a
/// single `ChangeNotifier` source of truth, looked up via [AuthScope].
///
/// Role and quarry are never trusted from the access token's `user_role` /
/// `quarry_id` claims — those can be stale for the life of the token (up to
/// 30 minutes, docs/backend.md §4). Every path that grants a session
/// ([login], [restoreSession]) re-reads the caller's own `profiles` row and
/// checks `is_active` itself, the same live check RLS performs server-side.
class AuthController extends ChangeNotifier {
  AuthController(SupabaseClient client) : _client = client {
    // Only `signedOut` is handled reactively — that is the one event this
    // app needs to react to *while already running* (a refresh that fails
    // because `admin_revoke_user_sessions` deleted the session row, docs
    // /backend.md §9). `signedIn` is deliberately not handled here: granting
    // a session must always go through the profile/is_active check in
    // [login] or [restoreSession] first. Reacting to it here too would risk a
    // session being granted from the raw auth event before that check runs.
    _authSubscription = client.auth.onAuthStateChange.listen((state) {
      if (state.event == AuthChangeEvent.signedOut && _session != null) {
        _session = null;
        notifyListeners();
      }
    });
  }

  /// Test-only: seeds [session] directly, with no Supabase client and no
  /// auth-state subscription — lets a widget test put a page under an
  /// `AuthScope` ancestor (which `Permissions.of` needs) without touching
  /// the network. Never call [login], [restoreSession] or [logout] on an
  /// instance built this way — they all dereference [_client].
  @visibleForTesting
  AuthController.forTesting(AuthSession? session)
    : _client = null,
      _session = session;

  final SupabaseClient? _client;
  StreamSubscription<AuthState>? _authSubscription;

  AuthSession? _session;
  AuthSession? get session => _session;
  bool get isSignedIn => _session != null;

  /// Reads the caller's own `profiles` row (joined to its `quarries.name`,
  /// which the FK makes an unambiguous embed) and decides what it means:
  /// no row / no recognised role -> nothing to sign in with;
  /// `is_active = false` -> disabled, distinctly.
  Future<_ProfileLookup> _fetchProfile(String userId) async {
    final data = await _client!
        .from('profiles')
        .select('id, name, phone, role, quarry_id, is_active, quarries(name)')
        .eq('id', userId)
        .maybeSingle();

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
      ),
      disabled: false,
    );
  }

  /// Signs in with phone + password. The phone is normalised exactly the way
  /// `create-user`'s Edge Function validates one
  /// (`supabase/functions/_shared/validate.ts`), so the synthetic email built
  /// here always matches the one an admin's account creation produced.
  ///
  /// GoTrue does not currently distinguish a banned account from a wrong
  /// password at this step — both come back as the same "Invalid login
  /// credentials" (a known upstream limitation: supabase/auth#1745) — so a
  /// bad password and a banned-and-deactivated account read the same generic
  /// message here. Once credentials are accepted, this method makes its own
  /// `is_active` check and *that* path can and does give the specific
  /// "disabled" message, which is the case that matters in practice: an
  /// account disabled after the owner was already using it.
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

  /// Called once at startup, after `Supabase.initialize` has restored any
  /// persisted session from secure storage. Re-verifies that session against
  /// the caller's own `profiles` row before trusting it for anything.
  ///
  /// A confirmed-disabled account is signed out of Supabase entirely (its
  /// cached session must not keep working). A network/server failure while
  /// checking is treated as "no session available right now" *without*
  /// signing out — a transient outage at app launch should not force a fresh
  /// password entry once connectivity returns; it just means this launch
  /// shows the login screen and the next one gets to try again.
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
    } catch (_) {
      // Best-effort: even if the sign-out request itself fails (e.g. no
      // network), the app must not go on behaving as if it is still signed
      // in.
    }
    _session = null;
    notifyListeners();
  }

  /// Changes the signed-in user's password. The current password is
  /// verified by actually re-authenticating with it — GoTrue's `updateUser`
  /// never itself checks the old password, so a wrong "current password"
  /// field would otherwise silently succeed and change the password anyway.
  ///
  /// Neither call here changes anything [AuthSession] holds (name, phone,
  /// role, quarry) and `_session` is never touched, so the signed-in user
  /// stays signed in with the same session throughout — `_authSubscription`
  /// only clears `_session` on a GoTrue `signedOut` event, and neither
  /// `signInWithPassword` nor `updateUser` emits one (the former emits
  /// `signedIn`, deliberately not handled reactively — see the
  /// constructor's comment; the latter emits `userUpdated`).
  ///
  /// This does not revoke the user's other signed-in devices. GoTrue does
  /// not invalidate other refresh tokens when a password changes via
  /// `updateUser` — only `reset-user-password` (admin-only, a service-role
  /// Edge Function) does that, as a deliberate extra step this client has
  /// no privilege to perform. A device already signed in elsewhere keeps
  /// working, unaffected, after this call.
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
