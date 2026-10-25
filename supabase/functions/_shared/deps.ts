// Single pinned dependency for every Edge Function. Bumping the version here
// moves all of them at once, and nowhere else needs to name a version.
export { createClient } from 'npm:@supabase/supabase-js@2.118.0';
export type { SupabaseClient, User } from 'npm:@supabase/supabase-js@2.118.0';
