-- ============================================================================
-- ZamNexus 065 - Service dashboard type - STAGING ONLY
-- Project: smikvwjgvuyiyxemsgzz (staging) ONLY.
-- Never run this against production tznbkieczyxwpyhpxeui.
-- ============================================================================
-- Why this exists
--   A business profile needs to know which workspace to show: shop, restaurant,
--   accommodation, professional services or other. `kind` only describes the
--   account (small business, company, personal), so it cannot drive the tools.
--
--   Existing rows keep service_type null and the app derives a safe dashboard
--   from their kind (small business -> shop, company -> services). The owner
--   sets the real dashboard on the next Edit details save.
--
--   The owner guard trigger blocks the SQL editor from updating organisations
--   directly, so this migration deliberately does not backfill the column.
--
-- Safe to re-run.
-- ============================================================================

begin;

alter table public.business_organisations
  add column if not exists service_type text;

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conname = 'business_organisations_service_type_check'
      and conrelid = 'public.business_organisations'::regclass
  ) then
    alter table public.business_organisations
      add constraint business_organisations_service_type_check
      check (service_type is null or service_type in ('shop','restaurant','accommodation','services','other'));
  end if;
end $$;

grant select (service_type), insert (service_type), update (service_type)
  on public.business_organisations to authenticated;

commit;
