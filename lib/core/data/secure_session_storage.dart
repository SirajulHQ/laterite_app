import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Backs the Supabase session with the platform keychain/keystore instead of
/// `shared_preferences`.
///
/// `supabase_flutter` persists through [LocalStorage]; its own default
/// (`SharedPreferencesLocalStorage`) writes the access and refresh tokens to
/// `shared_preferences`, which on Android is an unencrypted XML file. This app
/// holds a quarry's customer and financial data behind that session, so the
/// token is routed to `flutter_secure_storage` instead — Keychain on
/// iOS/macOS, AES-GCM-encrypted storage on Android — and never touches
/// `shared_preferences` at all.
///
/// Wired up in `main.dart`:
///   Supabase.initialize(
///     authOptions: FlutterAuthClientOptions(localStorage: SecureSessionStorage()),
///   )
class SecureSessionStorage extends LocalStorage {
  SecureSessionStorage({FlutterSecureStorage? storage})
    : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  /// One key for the whole persisted session blob, mirroring
  /// `SharedPreferencesLocalStorage`'s single `persistSessionKey`.
  static const _key = 'laterite_quarry_supabase_session';

  @override
  Future<void> initialize() async {}

  @override
  Future<bool> hasAccessToken() async => await _storage.read(key: _key) != null;

  @override
  Future<String?> accessToken() => _storage.read(key: _key);

  @override
  Future<void> persistSession(String persistSessionString) =>
      _storage.write(key: _key, value: persistSessionString);

  @override
  Future<void> removePersistedSession() => _storage.delete(key: _key);
}
