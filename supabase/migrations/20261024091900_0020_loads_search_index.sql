-- Migration 0020: loads full-text search index
-- Created: 2026-11-14
-- Purpose: Server-side case-insensitive search on challan_number, driver_name
--          for Sales History pagination. Customer/product names are resolved
--          client-side via in-memory master data (already full-load).

-- GIN index for pattern matching on challan_number, driver_name (both text).
-- Uses pg_trgm for ILIKE '%query%' performance.
-- Install in extensions schema to keep public clean.
create extension if not exists pg_trgm with schema extensions;

-- Text search index (GIN with pg_trgm for ILIKE).
-- Explicitly qualify the operator class since pg_trgm lives in extensions schema.
create index if not exists idx_loads_search_text
  on public.loads using gin (
    challan_number extensions.gin_trgm_ops,
    driver_name extensions.gin_trgm_ops
  );

-- Separate B-tree index for tenant filter (quarry_id is always present in WHERE).
-- The existing idx_loads_loaded_at_id already covers (quarry_id, loaded_at desc, id desc)
-- so we don't need another one. The query planner will use both indexes.

-- Verify the existing loaded_at + id sort index (created in 0003_domain_tables).
-- If it's missing, add it now. This ensures (loaded_at desc, id desc) paging
-- never does a full scan.
create index if not exists idx_loads_loaded_at_id
  on public.loads (quarry_id, loaded_at desc, id desc)
  where deleted_at is null;
