import 'package:supabase_flutter/supabase_flutter.dart';

import '../../features/auth/model/permissions.dart';

/// Fallback sentences for the Postgrest error codes the soft-delete/restore
/// RPCs and their shared privilege guard (`private.require_superuser()`) can
/// raise — docs/backend.md §6. Every `raise exception` in that RPC set
/// already carries its own specific message text (e.g. "Restore the load
/// first — this payment belongs to a deleted load", "This salary payment
/// comes from a salary expense. Delete the expense instead."), and that text
/// is always preferred over this map — see [friendlyErrorMessage] and
/// `SupabaseDataSource._throwRpcError`. This only fires for the rare case
/// where a Postgrest error reaches the app with an empty `.message` (a
/// malformed RPC call, a gateway-level failure before the function body
/// runs), so the toast still reads as a sentence instead of a bare error
/// code.
const Map<String, String> knownPostgrestErrorMessages = {
  // private.require_superuser(): raised by every soft_delete_*/restore_*
  // RPC, recently_deleted(), and the write RPCs, before anything else runs.
  '42501': 'You do not have permission to do that.',
  // Every restore_<entity>/soft_delete_<entity>: row not found, already
  // deleted, or not deleted — these also carry their own message, so this is
  // the fallback only.
  'P0002': 'That record was not found, or its state has changed.',
  // restore_<entity>: outside the 30-day window, or (restore_payment) its
  // load is still deleted — same note, fallback only.
  '22023': 'That action is not allowed right now.',
};

/// Turns a caught error into a short, user-facing sentence for a toast.
///
/// `PermissionDenied` is the repository's own second-line-of-defence guard
/// (lib/features/auth/model/permissions.dart) — reaching it means a UI gating
/// check was missed somewhere, so it is checked first.
/// `StateError` covers the data layer's own clear-text failures — an RPC's
/// `raise exception '<message>'` surfaces as a `StateError` with that exact
/// message (see `SupabaseDataSource._throwRpcError`), e.g. "This salary
/// payment comes from a salary expense. Delete the expense instead."
/// `PostgrestException` / `AuthException` are the raw types Supabase throws
/// for a plain table call or an auth call that was never routed through that
/// wrapping — its own `.message` is shown first, falling back to
/// [knownPostgrestErrorMessages] only if that text is empty. Anything else is
/// unexpected, so the raw text is kept rather than replaced with a generic
/// message — hiding it would make a real bug impossible to diagnose from
/// what the toast shows.
String friendlyErrorMessage(Object error) {
  if (error is PermissionDenied) return error.toString();
  if (error is StateError) return error.message;
  if (error is PostgrestException) {
    final message = error.message.trim();
    if (message.isNotEmpty) return message;
    return knownPostgrestErrorMessages[error.code] ??
        'Request was rejected (${error.code}).';
  }
  if (error is AuthException) return error.message;
  return 'Could not save: $error';
}
