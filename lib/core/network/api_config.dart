/// Central configuration for the REST API.
class ApiConfig {
  const ApiConfig._();

  static const bool useRemoteApi = false;

  static const String baseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'https://api.example.com',
  );

  /// Network timeout applied to every request.
  static const Duration timeout = Duration(seconds: 30);
}
