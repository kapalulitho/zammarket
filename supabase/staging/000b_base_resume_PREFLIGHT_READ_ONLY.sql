-- ============================================================================
-- 000b - Base-chain resume preflight (READ ONLY, STAGING ONLY)
-- ============================================================================
-- Purpose: prove whether the base chain (000 then 009) is already applied so an
-- operator can resume at 010 instead of re-running a non-idempotent baseline.
--
-- Why this exists: on the current staging project, 000 and 009 were applied on
-- 2026-11-26 (the listing-images bucket row created by 000 is timestamped
-- 2026-11-26 06:41:49Z). Re-running 000 fails with
--   42P07 relation "listings" already exists
-- and re-running 009 would fail on its non-idempotent CREATE TABLE / ADD
-- CONSTRAINT statements. This file changes nothing; it only reports.
--
-- Expected on the current staging project:
--   resume_ready = true, resume_at = '010', base_objects_ok = true,
--   blocking_reasons = [], failed_checks = []
--
-- Expected on a brand-new empty project:
--   resume_ready = false, resume_at = '000', blocking_reasons lists the missing base
--
-- The final SELECT is deliberately the last statement so that it is the result
-- set the Supabase SQL Editor displays when this file is the last block of a
-- multi-statement bundle. It is read only and sets no flags.
-- ============================================================================

with cols as (
  select a.attname, format_type(a.atttypid, a.atttypmod) as type, a.attnotnull
  from pg_attribute a
  where a.attrelid = to_regclass('public.listings')
    and a.attnum > 0 and not a.attisdropped
),
missing_009_columns as (
  select array_agg(x.name order by x.name) as items
  from (values
    ('status', 'text', true),
    ('available_from', 'date', false),
    ('sold_at', 'timestamp with time zone', false),
    ('deleted_at', 'timestamp with time zone', false),
    ('image_paths', 'text[]', true),
    ('photos_deleted_at', 'timestamp with time zone', false),
    ('cleanup_token', 'uuid', false),
    ('cleanup_started_at', 'timestamp with time zone', false),
    ('revision', 'bigint', true)
  ) as x(name, type, not_null)
  where not exists (
    select 1 from cols c
    where c.attname = x.name and c.type = x.type and c.attnotnull = x.not_null
  )
),
checks as (
  select 'listings_present' as name, 'base' as grp,
         to_regclass('public.listings') is not null as ok
  union all
  select 'likes_present', 'base', to_regclass('public.likes') is not null
  union all
  select 'conversations_present', 'base', to_regclass('public.conversations') is not null
  union all
  select 'messages_present', 'base', to_regclass('public.messages') is not null
  union all
  select 'listings_columns_009', 'base',
         (select items is null from missing_009_columns)
  union all
  select 'listings_constraints_009', 'base',
         (select count(*) = 2 from pg_constraint
          where conrelid = to_regclass('public.listings')
            and conname in ('zammarket_status_check', 'zammarket_photo_count_check'))
  union all
  select 'listings_indexes_009', 'base',
         (select count(*) = 2 from pg_indexes
          where schemaname = 'public' and tablename = 'listings'
            and indexname in ('zammarket_listings_owner', 'zammarket_cleanup_due'))
  union all
  select 'listings_view_009', 'base',
         exists (
           select 1 from pg_class c
           where c.oid = to_regclass('public.marketplace_listings')
             and c.relkind = 'v'
             and coalesce(c.reloptions, '{}') @> array['security_invoker=true']
         )
  union all
  select 'listings_rls', 'base',
         coalesce((select relrowsecurity from pg_class where oid = to_regclass('public.listings')), false)
  union all
  select 'listings_policies_009', 'base',
         (select count(*) = 4 from pg_policies
          where schemaname = 'public' and tablename = 'listings'
            and policyname in ('zammarket_listing_visibility_guard', 'zammarket_listing_read',
                               'zammarket_listing_insert_guard', 'zammarket_listing_insert'))
  union all
  select 'likes_rls', 'base',
         coalesce((select relrowsecurity from pg_class where oid = to_regclass('public.likes')), false)
  union all
  select 'likes_policies_009', 'base',
         (select count(*) = 5 from pg_policies
          where schemaname = 'public' and tablename = 'likes'
            and policyname in ('zammarket_likes_read', 'zammarket_likes_insert_guard',
                               'zammarket_likes_insert', 'zammarket_likes_delete_guard',
                               'zammarket_likes_delete'))
  union all
  select 'functions_009', 'base',
         (select count(*) = 6 from pg_proc p
          where p.pronamespace = 'public'::regnamespace
            and p.proname in ('manage_listing', 'start_conversation', 'zammarket_features',
                              'zammarket_listing_guard', 'zammarket_enforce_owner',
                              'zammarket_photo_unreferenced'))
  union all
  select 'triggers_009', 'base',
         (select count(*) = 2 from pg_trigger t
          where t.tgrelid = to_regclass('public.listings') and not t.tgisinternal
            and t.tgname in ('a_zammarket_enforce_owner', 'zammarket_listing_guard'))
  union all
  select 'grants_009', 'base',
         case when to_regclass('public.listings') is null or to_regclass('public.likes') is null then false
              else has_table_privilege('anon', 'public.listings', 'SELECT')
               and has_table_privilege('authenticated', 'public.listings', 'SELECT')
               and has_table_privilege('anon', 'public.likes', 'SELECT')
               and has_table_privilege('authenticated', 'public.likes', 'SELECT')
               and has_table_privilege('authenticated', 'public.likes', 'DELETE')
               and has_column_privilege('authenticated', 'public.listings', 'title', 'INSERT')
               and has_column_privilege('authenticated', 'public.listings', 'image_paths', 'INSERT')
               and has_column_privilege('authenticated', 'public.likes', 'listing_id', 'INSERT')
         end
  union all
  select 'bucket_listing_images', 'base',
         exists (select 1 from storage.buckets where id = 'listing-images')
  union all
  select 'profiles_absent_010', 'next',
         to_regclass('public.marketplace_profiles') is null
  union all
  select 'avatars_bucket_absent_010', 'next',
         not exists (select 1 from storage.buckets where id = 'avatars')
  union all
  select 'business_absent_022', 'next',
         to_regclass('public.business_organisations') is null
  union all
  select 'admin_absent_047', 'next',
         to_regclass('public.marketplace_admin_memberships') is null
)
select
  bool_and(ok) filter (where grp = 'base') as base_objects_ok,
  bool_and(ok) as resume_ready,
  case
    when not (select ok from checks where name = 'listings_present') then '000'
    when not bool_and(ok) filter (where grp = 'base') then 'blocked: base drift'
    when (select ok from checks where name = 'profiles_absent_010') then '010'
    else '010 already applied: resume at 022'
  end as resume_at,
  case
    when not (select ok from checks where name = 'listings_present')
      then 'NOT READY - base missing: run 000 then 009'
    when not bool_and(ok) filter (where grp = 'base')
      then 'BLOCKED - base drift: read failed_checks'
    when (select ok from checks where name = 'profiles_absent_010')
      then 'READY - resume at 010'
    else 'READY - 010 already applied, resume at 022'
  end as status,
  coalesce(
    (select jsonb_agg(name order by name) from checks where not ok),
    '[]'::jsonb
  ) as blocking_reasons,
  coalesce(
    (select jsonb_agg(name order by name) from checks where not ok),
    '[]'::jsonb
  ) as failed_checks,
  coalesce(current_setting('zammarket.admin_phase1_approved', true), '<unset>') as phase1_flag,
  coalesce(current_setting('zammarket.admin_owner_bootstrap', true), '<unset>') as bootstrap_flag,
  coalesce(current_setting('zammarket.admin_owner_recovery', true), '<unset>') as recovery_flag,
  jsonb_object_agg(name, ok order by name) as checks
from checks;
