/// Central configuration for the Supabase backend (`--dart-define`).
class SupabaseConfig {
  const SupabaseConfig._();

  static const String _dataSourceFlag = String.fromEnvironment(
    'DATA_SOURCE',
    defaultValue: 'supabase',
  );

  static bool get useLocalDataSource =>
      _dataSourceFlag.toLowerCase() == 'local';

  static const String url = String.fromEnvironment('SUPABASE_URL');

  static const String publishableKey = String.fromEnvironment(
    'SUPABASE_PUBLISHABLE_KEY',
  );

  static bool get isConfigured => url.isNotEmpty && publishableKey.isNotEmpty;
}
