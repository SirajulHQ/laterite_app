import 'package:supabase_flutter/supabase_flutter.dart';

/// Turns a caught error into a short, user-facing sentence for a toast.
///
/// `StateError` covers the data layer's own clear-text failures — an RPC's
/// `raise exception '<message>'` surfaces as a `StateError` with that exact
/// message (see `SupabaseDataSource._throwRpcError`), e.g. "This salary
/// payment comes from a salary expense. Delete the expense instead."
/// `PostgrestException` / `AuthException` are the raw types Supabase throws
/// for a plain table call or an auth call that was never routed through that
/// wrapping. Anything else is unexpected, so the raw text is kept rather than
/// replaced with a generic message — hiding it would make a real bug
/// impossible to diagnose from what the toast shows.
String friendlyErrorMessage(Object error) {
  if (error is StateError) return error.message;
  if (error is PostgrestException) return error.message;
  if (error is AuthException) return error.message;
  return 'Could not save: $error';
}
