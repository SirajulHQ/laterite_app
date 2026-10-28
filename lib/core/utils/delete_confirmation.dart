/// Shared trailing sentence for every delete confirmation dialog in the app.
/// Every delete is a soft delete — recoverable from the superuser-only
/// Recently Deleted screen within the 30-day window
/// `private.deleted_retention_days()` enforces server-side
/// (docs/backend.md §6) — so the dialog should say that, not imply the
/// record is gone for good.
const String recentlyDeletedNote =
    'You can restore it from Recently deleted for 30 days.';

/// Appended specifically to a load's delete confirmation: `soft_delete_load`
/// cascades to its linked payments in the same transaction, and
/// `restore_load` brings them back together — the two travel as one unit,
/// which the dialog should say plainly rather than leave the owner to
/// discover after the fact.
const String loadPaymentsCascadeNote = 'Its payments will be deleted with it.';
