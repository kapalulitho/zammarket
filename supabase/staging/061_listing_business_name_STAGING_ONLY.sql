-- ============================================================================
-- ZamNexus 061 - Business display name on listings - STAGING ONLY
-- Project: smikvwjgvuyiyxemsgzz (staging) ONLY.
-- Never run this against production tznbkieczyxwpyhpxeui.
-- ============================================================================
-- Why this exists
--   059 linked listings to a business profile, but the INSERT trigger still
--   overwrites seller_name with the owner's personal marketplace profile name.
--   A listing posted from "Kapalu Home & Hardware" therefore shows "Kapalu".
--
--   This replaces the trigger so a listing with organisation_id gets the
--   organisation's public name. Personal listings keep the existing behaviour.
--   The organisation must belong to the caller; otherwise the insert fails
--   before the separate listings_organisation_guard trigger runs.
--
-- Safe to re-run.
-- ============================================================================

begin;

create or replace function public.marketplace_listing_membership_guard()
returns trigger
language plpgsql
set search_path to ''
as $function$
declare caller uuid := auth.uid();
begin
  if caller is null then
    if current_user not in ('postgres','service_role') then
      raise exception 'Sign in required';
    end if;
  else
    if not public.marketplace_complete_member() then
      raise exception 'Complete your verified profile first';
    end if;
    if tg_op = 'INSERT' then
      if (new.user_id is not null and new.user_id <> caller)
         or (new.seller_id is not null and new.seller_id <> caller) then
        raise exception 'Owner mismatch';
      end if;
      new.user_id := caller;
      new.seller_id := caller;

      if new.organisation_id is not null then
        select b.name into new.seller_name
        from public.business_organisations b
        where b.id = new.organisation_id
          and b.owner_id = caller;

        if new.seller_name is null or btrim(new.seller_name) = '' then
          raise exception 'Business profile not found';
        end if;
      else
        select shop_name into new.seller_name
        from public.marketplace_profiles
        where id = caller;
      end if;
    else
      if old.user_id is distinct from caller then
        raise exception 'Only the listing owner may change it';
      end if;
      if tg_op = 'UPDATE'
         and (new.user_id is distinct from old.user_id
              or new.seller_id is distinct from old.seller_id) then
        raise exception 'Ownership cannot be changed';
      end if;
    end if;
  end if;

  if tg_op = 'DELETE' then
    return old;
  else
    return new;
  end if;
end
$function$;

commit;
