/// Central configuration for the (future) REST API.
///
/// The app is currently in the frontend design stage and runs entirely on
/// local storage. When the backend is ready:
///   1. Set [useRemoteApi] to `true`.
///   2. Point [baseUrl] at the real server.
///   3. Fill in the endpoint paths in `RemoteDataSource`.
///
/// No UI, controller or repository code needs to change — the data source is
/// selected from [useRemoteApi] in `main.dart`.
class ApiConfig {
  const ApiConfig._();

  /// Master switch between local storage and the remote API.
  ///
  /// Keep this `false` until the backend endpoints exist and are verified.
  static const bool useRemoteApi = false;

  /// Base URL of the API. Trailing slashes are handled by [ApiClient].
  ///
  /// Consider overriding per environment via `--dart-define=API_BASE_URL=...`.
  static const String baseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'https://api.example.com',
  );

  /// Network timeout applied to every request.
  static const Duration timeout = Duration(seconds: 30);
}
