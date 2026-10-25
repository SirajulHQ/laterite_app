/// Central configuration for the Supabase backend.
///
/// Values come from `--dart-define`, never from a committed file. The two
/// Supabase values are safe to ship in the app: every table is behind RLS, and
/// the policies resolve the caller's quarry and role from the `profiles`
/// table, not from anything the client sends.
///
///   flutter run \
///     --dart-define=SUPABASE_URL=https://xxxx.supabase.co \
///     --dart-define=SUPABASE_PUBLISHABLE_KEY=sb_publishable_xxxx
///
/// Supabase is the default. Local storage is dev/demo only and has to be
/// requested explicitly:
///
///   flutter run --dart-define=DATA_SOURCE=local
class SupabaseConfig {
  const SupabaseConfig._();

  /// `supabase` (default) or `local`. Anything else is treated as `supabase`.
  static const String _dataSourceFlag = String.fromEnvironment(
    'DATA_SOURCE',
    defaultValue: 'supabase',
  );

  /// True only when `DATA_SOURCE=local` was passed explicitly. This is the
  /// one escape hatch to the offline/demo data source; everything else runs
  /// on Supabase.
  static bool get useLocalDataSource => _dataSourceFlag.toLowerCase() == 'local';

  static const String url = String.fromEnvironment('SUPABASE_URL');

  static const String publishableKey = String.fromEnvironment(
    'SUPABASE_PUBLISHABLE_KEY',
  );

  /// False means the two values above were not supplied. The app must not
  /// silently fall back to local storage in that case — a missing
  /// `--dart-define` on a real build is exactly the kind of mistake that
  /// should fail loudly (see [useLocalDataSource]; it has to be requested on
  /// purpose, not arrived at by omission).
  static bool get isConfigured => url.isNotEmpty && publishableKey.isNotEmpty;
}
