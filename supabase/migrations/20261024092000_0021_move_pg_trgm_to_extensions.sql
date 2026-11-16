-- Migration 0021: Move pg_trgm extension to extensions schema
-- Created: 2026-11-16
-- Purpose: Fix production databases where pg_trgm was installed in public schema
--          by migration 0020. Moving it to extensions keeps public clean and prevents
--          exposing helper functions through the PostgREST API.

-- Drop the existing index that references pg_trgm operator classes in public.
-- We'll recreate it with schema-qualified operator classes after moving the extension.
drop index if exists public.idx_loads_search_text;

-- Move the extension from public to extensions.
-- This moves all pg_trgm functions, operators, and operator classes.
-- If the extension is already in extensions (fresh install from updated 0020),
-- this is a no-op.
alter extension pg_trgm set schema extensions;

-- Recreate the GIN index with schema-qualified operator classes.
-- This ensures the index references extensions.gin_trgm_ops instead of public.gin_trgm_ops.
create index idx_loads_search_text
  on public.loads using gin (
    challan_number extensions.gin_trgm_ops,
    driver_name extensions.gin_trgm_ops
  );
