-- ============================================================================
-- STEP 1 of 3 - base marketplace chain (010, 012, 022, 023)
-- STAGING ONLY (smikvwjgvuyiyxemsgzz). Never run against production.
-- ============================================================================

-- FAIL-FAST BASE GUARD - aborts this batch before any DDL runs.
-- Expected here: 000 + 009 applied, 010 not yet applied.
DO $$
BEGIN
  IF to_regclass('public.listings') IS NULL
     OR to_regclass('public.likes') IS NULL
     OR to_regclass('public.conversations') IS NULL
     OR to_regclass('public.messages') IS NULL THEN
    RAISE EXCEPTION 'Base guard: the 000 + 009 base is incomplete. Do not run this bundle. Run 000 then 009 first (runbook 11.2), then 000b.';
  END IF;
  IF to_regclass('public.marketplace_profiles') IS NOT NULL THEN
    RAISE EXCEPTION 'Base guard: public.marketplace_profiles already exists, so 010 has already run. Run 000b and resume at the step it reports.';
  END IF;
  RAISE NOTICE 'Base guard passed: 000 + 009 present, 010 absent.';
END $$;

-- REVIEW ONLY. No live execution authorized. Run the profile preflight first.
-- Requires existing listings(user_id,seller_id,seller_name) and Auth/Storage.
-- Compatible with 009, but does not apply 009 or any cleanup/deletion job.
BEGIN;
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='60s';
CREATE TABLE public.marketplace_profiles (
 id uuid PRIMARY KEY REFERENCES auth.users(id),
 username text NOT NULL CHECK(username ~ '^[a-z0-9_]{3,30}$'),
 shop_name text NOT NULL CHECK(length(trim(shop_name)) BETWEEN 3 AND 60),
 account_type text NOT NULL CHECK(account_type IN ('individual','business')),
 avatar_path text NOT NULL DEFAULT '',
 whatsapp text NOT NULL DEFAULT '', phone text NOT NULL DEFAULT '',
 public_email text NOT NULL DEFAULT '', location text NOT NULL DEFAULT '',address text NOT NULL DEFAULT '',
 show_whatsapp boolean NOT NULL DEFAULT false,show_phone boolean NOT NULL DEFAULT false,
 show_public_email boolean NOT NULL DEFAULT false,show_location boolean NOT NULL DEFAULT false,
 show_address boolean NOT NULL DEFAULT false,
 completed_at timestamptz NOT NULL DEFAULT now(),updated_at timestamptz NOT NULL DEFAULT now(),
 CHECK(whatsapp='' OR whatsapp ~ '^\+[1-9][0-9]{6,14}$'),
 CHECK(phone='' OR phone ~ '^\+[1-9][0-9]{6,14}$'),
 CHECK(length(public_email)<=254 AND length(location)<=120 AND length(address)<=300)
);
CREATE UNIQUE INDEX marketplace_profiles_username_unique ON public.marketplace_profiles(lower(username));
CREATE UNIQUE INDEX marketplace_profiles_shop_name_unique ON public.marketplace_profiles(lower(trim(shop_name)));
ALTER TABLE public.marketplace_profiles ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.marketplace_profiles FROM public,anon,authenticated;
GRANT SELECT ON public.marketplace_profiles TO authenticated;
CREATE POLICY marketplace_profile_owner_read ON public.marketplace_profiles FOR SELECT TO authenticated
 USING(id=(SELECT auth.uid()));
-- No direct insert/update/delete grants: reviewed saves go through the RPC.

CREATE FUNCTION public.marketplace_verified_user() RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
 SELECT EXISTS(SELECT 1 FROM auth.users WHERE id=auth.uid() AND email_confirmed_at IS NOT NULL)
$$;
CREATE FUNCTION public.marketplace_complete_member() RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
 SELECT public.marketplace_verified_user() AND EXISTS(
   SELECT 1 FROM public.marketplace_profiles WHERE id=auth.uid() AND completed_at IS NOT NULL)
$$;
REVOKE ALL ON FUNCTION public.marketplace_verified_user(),public.marketplace_complete_member() FROM public,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.marketplace_verified_user(),public.marketplace_complete_member() TO authenticated;

-- Legacy accounts may have been auto-confirmed. Initial profile completion also
-- requires an OTP-authenticated session, not only an old confirmation timestamp.
CREATE FUNCTION public.marketplace_profile_requires_verification() RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
 SELECT NOT EXISTS(SELECT 1 FROM public.marketplace_profiles WHERE id=auth.uid())
   AND NOT EXISTS(SELECT 1 FROM jsonb_array_elements(coalesce(auth.jwt()->'amr','[]'::jsonb)) method
     WHERE method->>'method'='otp' OR method='"otp"'::jsonb)
$$;
REVOKE ALL ON FUNCTION public.marketplace_profile_requires_verification() FROM public,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.marketplace_profile_requires_verification() TO authenticated;

CREATE FUNCTION public.save_marketplace_profile(p_profile jsonb,p_confirm boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE
 caller uuid:=auth.uid(); result public.marketplace_profiles;
 handle text:=lower(trim(coalesce(p_profile->>'username','')));
 shop text:=trim(coalesce(p_profile->>'shop_name',''));
 kind text:=p_profile->>'account_type';
 avatar text:=coalesce(p_profile->>'avatar_path','');
 wa text:=regexp_replace(coalesce(p_profile->>'whatsapp',''),'[ ()-]','','g');
 tel text:=regexp_replace(coalesce(p_profile->>'phone',''),'[ ()-]','','g');
 mail text:=trim(coalesce(p_profile->>'public_email',''));
 town text:=trim(coalesce(p_profile->>'location',''));
 street text:=trim(coalesce(p_profile->>'address',''));
BEGIN
 IF NOT public.marketplace_verified_user() THEN RAISE EXCEPTION 'Verified email required'; END IF;
 IF public.marketplace_profile_requires_verification() THEN RAISE EXCEPTION 'Email code verification required before first profile setup'; END IF;
 IF p_confirm IS DISTINCT FROM true THEN RAISE EXCEPTION 'Profile review must be confirmed'; END IF;
 IF handle !~ '^[a-z0-9_]{3,30}$' OR length(shop) NOT BETWEEN 3 AND 60
   OR kind IS NULL OR kind NOT IN ('individual','business') THEN RAISE EXCEPTION 'Invalid profile names or account type'; END IF;
 IF (wa<>'' AND wa !~ '^\+[1-9][0-9]{6,14}$') OR (tel<>'' AND tel !~ '^\+[1-9][0-9]{6,14}$')
   OR length(mail)>254 OR length(town)>120 OR length(street)>300 THEN RAISE EXCEPTION 'Invalid contact details'; END IF;
 IF mail<>'' AND (mail !~* '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$'
   OR EXISTS(SELECT 1 FROM auth.users WHERE id=caller AND lower(email)=lower(mail))) THEN
   RAISE EXCEPTION 'Public contact email must be valid and different from private login email'; END IF;
 IF avatar<>'' AND (avatar NOT LIKE caller::text||'/%' OR position('..' IN avatar)>0
   OR NOT EXISTS(SELECT 1 FROM storage.objects WHERE bucket_id='avatars' AND name=avatar)) THEN
   RAISE EXCEPTION 'Avatar must be an existing file in your own folder'; END IF;
 INSERT INTO public.marketplace_profiles(id,username,shop_name,account_type,avatar_path,
   whatsapp,phone,public_email,location,address,show_whatsapp,show_phone,show_public_email,show_location,show_address)
 VALUES(caller,handle,shop,kind,avatar,wa,tel,mail,town,street,
   coalesce((p_profile->>'show_whatsapp')::boolean,false),coalesce((p_profile->>'show_phone')::boolean,false),
   coalesce((p_profile->>'show_public_email')::boolean,false),coalesce((p_profile->>'show_location')::boolean,false),
   coalesce((p_profile->>'show_address')::boolean,false))
 ON CONFLICT(id) DO UPDATE SET username=excluded.username,shop_name=excluded.shop_name,
   account_type=excluded.account_type,avatar_path=excluded.avatar_path,whatsapp=excluded.whatsapp,
   phone=excluded.phone,public_email=excluded.public_email,location=excluded.location,address=excluded.address,
   show_whatsapp=excluded.show_whatsapp,show_phone=excluded.show_phone,show_public_email=excluded.show_public_email,
   show_location=excluded.show_location,show_address=excluded.show_address,updated_at=now()
 RETURNING * INTO result;
 RETURN to_jsonb(result);
END $$;
REVOKE ALL ON FUNCTION public.save_marketplace_profile(jsonb,boolean) FROM public,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.save_marketplace_profile(jsonb,boolean) TO authenticated;

CREATE FUNCTION public.public_seller_profile(p_user_id uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
 SELECT jsonb_build_object('id',id,'username',username,'shop_name',shop_name,'account_type',account_type,
 'avatar_path',avatar_path,
 'whatsapp',CASE WHEN show_whatsapp THEN nullif(whatsapp,'') END,
 'phone',CASE WHEN show_phone THEN nullif(phone,'') END,
 'public_email',CASE WHEN show_public_email THEN nullif(public_email,'') END,
 'location',CASE WHEN show_location THEN nullif(location,'') END,
 'address',CASE WHEN show_address THEN nullif(address,'') END)
 FROM public.marketplace_profiles WHERE id=p_user_id AND public.marketplace_complete_member()
$$;
REVOKE ALL ON FUNCTION public.public_seller_profile(uuid) FROM public,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.public_seller_profile(uuid) TO authenticated;

-- New avatar bucket only. If already present, abort and review its existing setup.
INSERT INTO storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
 VALUES('avatars','avatars',true,2097152,ARRAY['image/jpeg','image/png','image/webp']);
CREATE POLICY marketplace_avatar_upload ON storage.objects FOR INSERT TO authenticated
 WITH CHECK(bucket_id='avatars' AND (storage.foldername(name))[1]=(SELECT auth.uid())::text
   AND public.marketplace_verified_user());
CREATE POLICY marketplace_avatar_upload_guard ON storage.objects AS RESTRICTIVE FOR INSERT TO authenticated
 WITH CHECK(bucket_id<>'avatars' OR ((storage.foldername(name))[1]=(SELECT auth.uid())::text
   AND public.marketplace_verified_user()));
CREATE POLICY marketplace_avatar_read ON storage.objects FOR SELECT TO authenticated USING(bucket_id='avatars');
CREATE POLICY marketplace_avatar_no_overwrite ON storage.objects AS RESTRICTIVE FOR UPDATE TO authenticated
 USING(bucket_id<>'avatars') WITH CHECK(bucket_id<>'avatars');
CREATE POLICY marketplace_avatar_no_delete ON storage.objects AS RESTRICTIVE FOR DELETE TO authenticated
 USING(bucket_id<>'avatars');

-- Also protects definer RPC writes: the caller's JWT identity still passes through triggers.
CREATE FUNCTION public.marketplace_listing_membership_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $$
DECLARE caller uuid:=auth.uid();
BEGIN
 IF caller IS NULL THEN
   IF current_user NOT IN ('postgres','service_role') THEN RAISE EXCEPTION 'Sign in required'; END IF;
 ELSE
   IF NOT public.marketplace_complete_member() THEN RAISE EXCEPTION 'Complete your verified profile first'; END IF;
   IF tg_op='INSERT' THEN
     IF (new.user_id IS NOT NULL AND new.user_id<>caller) OR (new.seller_id IS NOT NULL AND new.seller_id<>caller)
       THEN RAISE EXCEPTION 'Owner mismatch'; END IF;
     new.user_id:=caller;new.seller_id:=caller;
     SELECT shop_name INTO new.seller_name FROM public.marketplace_profiles WHERE id=caller;
   ELSE
     IF old.user_id IS DISTINCT FROM caller THEN RAISE EXCEPTION 'Only the listing owner may change it'; END IF;
     IF tg_op='UPDATE' AND (new.user_id IS DISTINCT FROM old.user_id OR new.seller_id IS DISTINCT FROM old.seller_id)
       THEN RAISE EXCEPTION 'Ownership cannot be changed'; END IF;
   END IF;
 END IF;
 IF tg_op='DELETE' THEN RETURN old; ELSE RETURN new; END IF;
END $$;
REVOKE ALL ON FUNCTION public.marketplace_listing_membership_guard() FROM public,anon,authenticated;
CREATE TRIGGER a0_marketplace_listing_membership BEFORE INSERT OR UPDATE OR DELETE ON public.listings
 FOR EACH ROW EXECUTE FUNCTION public.marketplace_listing_membership_guard();
CREATE POLICY marketplace_member_listing_insert ON public.listings AS RESTRICTIVE FOR INSERT TO authenticated
 WITH CHECK(public.marketplace_complete_member() AND user_id=(SELECT auth.uid()));
CREATE POLICY marketplace_member_listing_update ON public.listings AS RESTRICTIVE FOR UPDATE TO authenticated
 USING(public.marketplace_complete_member() AND user_id=(SELECT auth.uid()))
 WITH CHECK(public.marketplace_complete_member() AND user_id=(SELECT auth.uid()));
CREATE POLICY marketplace_member_listing_delete ON public.listings AS RESTRICTIVE FOR DELETE TO authenticated
 USING(public.marketplace_complete_member() AND user_id=(SELECT auth.uid()));
CREATE FUNCTION public.marketplace_message_membership_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $$
BEGIN
 IF auth.uid() IS NULL THEN
   IF current_user NOT IN ('postgres','service_role') THEN RAISE EXCEPTION 'Sign in required'; END IF;
 ELSE
   IF NOT public.marketplace_complete_member() THEN RAISE EXCEPTION 'Complete your verified profile first'; END IF;
   IF tg_table_name='messages' AND new.sender_id IS DISTINCT FROM auth.uid() THEN RAISE EXCEPTION 'Sender mismatch'; END IF;
   IF tg_table_name='conversations' AND new.buyer_id IS DISTINCT FROM auth.uid() THEN RAISE EXCEPTION 'Buyer mismatch'; END IF;
 END IF;
 RETURN new;
END $$;
REVOKE ALL ON FUNCTION public.marketplace_message_membership_guard() FROM public,anon,authenticated;
DO $$ BEGIN
 IF to_regclass('public.messages') IS NOT NULL THEN
  EXECUTE 'CREATE TRIGGER a0_marketplace_message_membership BEFORE INSERT ON public.messages FOR EACH ROW EXECUTE FUNCTION public.marketplace_message_membership_guard()';
 END IF;
 IF to_regclass('public.conversations') IS NOT NULL THEN
  EXECUTE 'CREATE TRIGGER a0_marketplace_conversation_membership BEFORE INSERT ON public.conversations FOR EACH ROW EXECUTE FUNCTION public.marketplace_message_membership_guard()';
 END IF;
END $$;
COMMIT;


-- APPROVED by user for controlled application; do not assume it is already applied.
-- No row changes, policy/grant changes, deletions or cleanup activation.
-- Requires the already-applied 010 profile migration.
BEGIN;
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='60s';
DO $guard$
BEGIN
 IF coalesce((SELECT md5(pg_get_functiondef(p.oid)) FROM pg_proc p
   WHERE p.oid=to_regprocedure('public.marketplace_message_membership_guard()')), '')
   NOT IN ('e1731bea1a1daaf2b88cfdb773c67d66','d02fbe83e19f489cff07e31e2707409c') THEN
   RAISE EXCEPTION '012 stopped: current function differs from the reviewed original; inspect before retrying';
 END IF;
END $guard$;
CREATE OR REPLACE FUNCTION public.marketplace_message_membership_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $$
BEGIN
 IF auth.uid() IS NULL THEN
   IF current_user NOT IN ('postgres','service_role') THEN RAISE EXCEPTION 'Sign in required'; END IF;
 ELSE
   IF NOT public.marketplace_complete_member() THEN RAISE EXCEPTION 'Complete your verified profile first'; END IF;
   -- Separate branches: NEW has a different record shape on each table.
   -- An AND expression may resolve a nonexistent field before short-circuiting.
   IF tg_table_name='messages' THEN
     IF new.sender_id IS DISTINCT FROM auth.uid() THEN RAISE EXCEPTION 'Sender mismatch'; END IF;
   ELSIF tg_table_name='conversations' THEN
     IF new.buyer_id IS DISTINCT FROM auth.uid() THEN RAISE EXCEPTION 'Buyer mismatch'; END IF;
   ELSE
     RAISE EXCEPTION 'Unsupported messaging table';
   END IF;
 END IF;
 RETURN new;
END $$;
COMMIT;


-- HOLD / REVIEW ONLY. No existing account, profile, storefront or listing is reassigned.
-- Requires verified/completed membership helpers. Staff permissions/invitations not activated.
BEGIN;
SET LOCAL lock_timeout='5s';SET LOCAL statement_timeout='60s';
CREATE TABLE public.business_foundation_settings(singleton boolean PRIMARY KEY DEFAULT true CHECK(singleton),publish_profiles boolean NOT NULL DEFAULT false);
INSERT INTO public.business_foundation_settings VALUES(true,false);ALTER TABLE public.business_foundation_settings ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.business_foundation_settings FROM public,anon,authenticated,service_role;GRANT SELECT,UPDATE(publish_profiles) ON public.business_foundation_settings TO service_role;
CREATE TABLE public.business_organisations(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),owner_id uuid NOT NULL DEFAULT auth.uid() REFERENCES auth.users(id),
 kind text NOT NULL CHECK(kind IN('personal','small_business','company')),name text NOT NULL CHECK(length(trim(name)) BETWEEN 3 AND 100),
 description text NOT NULL CHECK(length(trim(description)) BETWEEN 10 AND 3000),location text NOT NULL CHECK(length(trim(location)) BETWEEN 2 AND 200),
 phone text NOT NULL DEFAULT '' CHECK(phone='' OR phone ~ '^\+[1-9][0-9]{6,14}$'),whatsapp text NOT NULL DEFAULT '' CHECK(whatsapp='' OR whatsapp ~ '^\+[1-9][0-9]{6,14}$'),
 public_email text NOT NULL DEFAULT '' CHECK(public_email='' OR public_email ~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$'),
 show_phone boolean NOT NULL DEFAULT false,show_whatsapp boolean NOT NULL DEFAULT false,show_public_email boolean NOT NULL DEFAULT false,show_location boolean NOT NULL DEFAULT false,
 logo_path text,status text NOT NULL DEFAULT 'draft' CHECK(status IN('draft','published','closed')),
 created_at timestamptz NOT NULL DEFAULT now(),updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE public.business_memberships(
 organisation_id uuid NOT NULL REFERENCES public.business_organisations(id),user_id uuid NOT NULL REFERENCES auth.users(id),
 role text NOT NULL CHECK(role IN('manager','catalogue_editor','enquiry_responder','analyst')),active boolean NOT NULL DEFAULT false,
 created_at timestamptz NOT NULL DEFAULT now(),PRIMARY KEY(organisation_id,user_id)
);
CREATE TABLE public.business_branches(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),organisation_id uuid NOT NULL REFERENCES public.business_organisations(id),
 name text NOT NULL CHECK(length(trim(name)) BETWEEN 1 AND 100),location text NOT NULL CHECK(length(trim(location)) BETWEEN 2 AND 200),
 status text NOT NULL DEFAULT 'draft' CHECK(status IN('draft','published','closed')),created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX business_owner_idx ON public.business_organisations(owner_id);CREATE INDEX business_member_user_idx ON public.business_memberships(user_id);
CREATE INDEX business_branch_org_idx ON public.business_branches(organisation_id);
CREATE FUNCTION public.business_is_owner(p_org uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$SELECT auth.uid() IS NOT NULL AND EXISTS(SELECT 1 FROM public.business_organisations WHERE id=p_org AND owner_id=auth.uid())$$;
CREATE FUNCTION public.business_publication_enabled() RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$SELECT coalesce((SELECT publish_profiles FROM public.business_foundation_settings WHERE singleton),false)$$;
REVOKE ALL ON FUNCTION public.business_is_owner(uuid),public.business_publication_enabled() FROM public,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.business_is_owner(uuid) TO authenticated;GRANT EXECUTE ON FUNCTION public.business_publication_enabled() TO anon,authenticated;
CREATE FUNCTION public.business_org_guard() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF auth.uid() IS NULL OR new.owner_id IS DISTINCT FROM auth.uid() OR NOT public.marketplace_complete_member() THEN RAISE EXCEPTION 'Verified organisation owner required';END IF;
 IF tg_op='UPDATE' THEN IF new.id IS DISTINCT FROM old.id OR new.owner_id IS DISTINCT FROM old.owner_id THEN RAISE EXCEPTION 'Business identity immutable';END IF;new.created_at:=old.created_at;END IF;
 IF new.status='published' AND NOT public.business_publication_enabled() THEN RAISE EXCEPTION 'Business publication disabled';END IF;
 IF new.public_email<>'' AND EXISTS(SELECT 1 FROM auth.users WHERE id=auth.uid() AND lower(email)=lower(new.public_email)) THEN RAISE EXCEPTION 'Use a public contact email different from login';END IF;
 IF new.logo_path IS NOT NULL AND (new.logo_path NOT LIKE auth.uid()::text||'/%' OR new.logo_path LIKE '%..%' OR NOT EXISTS(SELECT 1 FROM storage.objects WHERE bucket_id='business-media' AND name=new.logo_path)) THEN RAISE EXCEPTION 'Invalid logo ownership';END IF;
 new.updated_at:=now();RETURN new;
END $$;
CREATE FUNCTION public.business_branch_guard() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF NOT public.marketplace_complete_member() OR NOT public.business_is_owner(new.organisation_id) THEN RAISE EXCEPTION 'Branch owner required';END IF;
 IF tg_op='UPDATE' THEN IF new.id IS DISTINCT FROM old.id OR new.organisation_id IS DISTINCT FROM old.organisation_id THEN RAISE EXCEPTION 'Branch identity immutable';END IF;new.created_at:=old.created_at;END IF;
 IF new.status='published' AND NOT public.business_publication_enabled() THEN RAISE EXCEPTION 'Branch publication disabled';END IF;RETURN new;
END $$;
REVOKE ALL ON FUNCTION public.business_org_guard(),public.business_branch_guard() FROM public,anon,authenticated,service_role;
CREATE TRIGGER business_org_guard BEFORE INSERT OR UPDATE ON public.business_organisations FOR EACH ROW EXECUTE FUNCTION public.business_org_guard();
CREATE TRIGGER business_branch_guard BEFORE INSERT OR UPDATE ON public.business_branches FOR EACH ROW EXECUTE FUNCTION public.business_branch_guard();
ALTER TABLE public.business_organisations ENABLE ROW LEVEL SECURITY;ALTER TABLE public.business_memberships ENABLE ROW LEVEL SECURITY;ALTER TABLE public.business_branches ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.business_organisations,public.business_memberships,public.business_branches FROM public,anon,authenticated,service_role;
GRANT SELECT,INSERT(owner_id,kind,name,description,location,phone,whatsapp,public_email,show_phone,show_whatsapp,show_public_email,show_location,logo_path,status),UPDATE(kind,name,description,location,phone,whatsapp,public_email,show_phone,show_whatsapp,show_public_email,show_location,logo_path,status) ON public.business_organisations TO authenticated;
GRANT SELECT ON public.business_memberships TO authenticated;GRANT SELECT,INSERT,UPDATE(role,active) ON public.business_memberships TO service_role;
GRANT SELECT,INSERT(organisation_id,name,location,status),UPDATE(name,location,status) ON public.business_branches TO authenticated;
CREATE POLICY business_owner_read ON public.business_organisations FOR SELECT TO authenticated USING(owner_id=(SELECT auth.uid()));
CREATE POLICY business_owner_insert ON public.business_organisations FOR INSERT TO authenticated WITH CHECK(owner_id=(SELECT auth.uid()) AND public.marketplace_complete_member());
CREATE POLICY business_owner_update ON public.business_organisations FOR UPDATE TO authenticated USING(owner_id=(SELECT auth.uid()) AND public.marketplace_complete_member()) WITH CHECK(owner_id=(SELECT auth.uid()));
CREATE POLICY business_membership_read ON public.business_memberships FOR SELECT TO authenticated USING(user_id=(SELECT auth.uid()) OR public.business_is_owner(organisation_id));
CREATE POLICY business_branch_read ON public.business_branches FOR SELECT TO authenticated USING(public.business_is_owner(organisation_id));
CREATE POLICY business_branch_insert ON public.business_branches FOR INSERT TO authenticated WITH CHECK(public.business_is_owner(organisation_id) AND public.marketplace_complete_member());
CREATE POLICY business_branch_update ON public.business_branches FOR UPDATE TO authenticated USING(public.business_is_owner(organisation_id) AND public.marketplace_complete_member()) WITH CHECK(public.business_is_owner(organisation_id));
-- Administrator-owned explicit projection: raw contacts stay owner-only.
CREATE VIEW public.public_business_profiles AS SELECT id,owner_id,kind,name,description,logo_path,CASE WHEN show_location THEN location END location,CASE WHEN show_phone THEN phone END phone,CASE WHEN show_whatsapp THEN whatsapp END whatsapp,CASE WHEN show_public_email THEN public_email END public_email FROM public.business_organisations WHERE status='published' AND public.business_publication_enabled();
CREATE VIEW public.public_business_branches AS SELECT b.id,b.organisation_id,b.name,b.location FROM public.business_branches b JOIN public.business_organisations o ON o.id=b.organisation_id WHERE b.status='published' AND o.status='published' AND public.business_publication_enabled();
REVOKE ALL ON public.public_business_profiles,public.public_business_branches FROM public,anon,authenticated,service_role;GRANT SELECT ON public.public_business_profiles,public.public_business_branches TO anon,authenticated;
CREATE FUNCTION public.business_logo_visible(p_path text) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$SELECT public.business_publication_enabled() AND EXISTS(SELECT 1 FROM public.business_organisations WHERE status='published' AND logo_path=p_path)$$;
REVOKE ALL ON FUNCTION public.business_logo_visible(text) FROM public,anon,authenticated,service_role;GRANT EXECUTE ON FUNCTION public.business_logo_visible(text) TO anon,authenticated;
INSERT INTO storage.buckets(id,name,public,file_size_limit,allowed_mime_types) VALUES('business-media','business-media',false,2097152,ARRAY['image/jpeg','image/png','image/webp']);
CREATE POLICY business_logo_read ON storage.objects FOR SELECT TO anon,authenticated USING(bucket_id='business-media' AND ((storage.foldername(name))[1]=(SELECT auth.uid())::text OR public.business_logo_visible(name)));
CREATE POLICY business_logo_read_guard ON storage.objects AS RESTRICTIVE FOR SELECT TO anon,authenticated USING(bucket_id<>'business-media' OR ((storage.foldername(name))[1]=(SELECT auth.uid())::text OR public.business_logo_visible(name)));
CREATE POLICY business_logo_upload ON storage.objects FOR INSERT TO authenticated WITH CHECK(bucket_id='business-media' AND (storage.foldername(name))[1]=(SELECT auth.uid())::text AND public.marketplace_complete_member());
CREATE POLICY business_logo_upload_guard ON storage.objects AS RESTRICTIVE FOR INSERT TO authenticated WITH CHECK(bucket_id<>'business-media' OR((storage.foldername(name))[1]=(SELECT auth.uid())::text AND name NOT LIKE '%..%' AND public.marketplace_complete_member()));
CREATE POLICY business_logo_no_update ON storage.objects AS RESTRICTIVE FOR UPDATE TO authenticated USING(bucket_id<>'business-media') WITH CHECK(bucket_id<>'business-media');
CREATE POLICY business_logo_no_delete ON storage.objects AS RESTRICTIVE FOR DELETE TO authenticated USING(bucket_id<>'business-media');
COMMIT;


-- HOLD / REVIEW ONLY. Requires 022 business foundation + existing membership helpers.
-- Separate from property sales and parcel delivery. No availability, booking or dispatch schema.
BEGIN;
SET LOCAL lock_timeout='5s';SET LOCAL statement_timeout='60s';
CREATE TABLE public.business_service_settings(singleton boolean PRIMARY KEY DEFAULT true CHECK(singleton),publish_entries boolean NOT NULL DEFAULT false);
INSERT INTO public.business_service_settings VALUES(true,false);ALTER TABLE public.business_service_settings ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.business_service_settings FROM public,anon,authenticated,service_role;GRANT SELECT,UPDATE(publish_entries) ON public.business_service_settings TO service_role;
CREATE FUNCTION public.business_service_publication_enabled() RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$SELECT coalesce((SELECT publish_entries FROM public.business_service_settings WHERE singleton),false)$$;
REVOKE ALL ON FUNCTION public.business_service_publication_enabled() FROM public,anon,authenticated,service_role;GRANT EXECUTE ON FUNCTION public.business_service_publication_enabled() TO anon,authenticated;
CREATE TABLE public.business_service_entries(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),organisation_id uuid NOT NULL REFERENCES public.business_organisations(id),owner_id uuid NOT NULL DEFAULT auth.uid() REFERENCES auth.users(id),
 kind text NOT NULL CHECK(kind IN('stay','logistics')),name text NOT NULL CHECK(length(trim(name)) BETWEEN 3 AND 120),
 category text NOT NULL,location text NOT NULL CHECK(length(trim(location)) BETWEEN 2 AND 200),description text NOT NULL CHECK(length(trim(description)) BETWEEN 20 AND 5000),
 features text NOT NULL DEFAULT '' CHECK(length(features)<=1500),service_areas text[] NOT NULL DEFAULT '{}' CHECK(cardinality(service_areas)<=10),
 media_paths text[] NOT NULL DEFAULT '{}' CHECK(cardinality(media_paths)<=8),status text NOT NULL DEFAULT 'draft' CHECK(status IN('draft','published','closed')),
 created_at timestamptz NOT NULL DEFAULT now(),updated_at timestamptz NOT NULL DEFAULT now(),
 CHECK((kind='stay' AND category IN('Lodge','Hotel','Guesthouse','Resort','Hostel','Furnished apartment / short stay','Campsite')) OR(kind='logistics' AND category IN('Freight & cargo','Truck hire','Moving company','Warehousing','Distribution','Courier business','Import / export logistics'))),
 CHECK(kind<>'logistics' OR cardinality(service_areas)>0)
);
CREATE TABLE public.stay_room_options(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),entry_id uuid NOT NULL REFERENCES public.business_service_entries(id),
 name text NOT NULL CHECK(length(trim(name)) BETWEEN 2 AND 100),guest_capacity integer NOT NULL CHECK(guest_capacity BETWEEN 1 AND 20),
 nightly_minor bigint NOT NULL CHECK(nightly_minor BETWEEN 0 AND 100000000),currency text NOT NULL DEFAULT 'ZMW' CHECK(currency='ZMW'),listed boolean NOT NULL DEFAULT true
);
CREATE TABLE public.business_service_enquiry_drafts(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),author_id uuid NOT NULL DEFAULT auth.uid() REFERENCES auth.users(id),entry_id uuid NOT NULL REFERENCES public.business_service_entries(id),
 room_option_id uuid REFERENCES public.stay_room_options(id),note text NOT NULL CHECK(length(trim(note)) BETWEEN 5 AND 2000),
 desired_start date,desired_end date,guests integer CHECK(guests BETWEEN 1 AND 20),origin_area text CHECK(length(origin_area)<=200),destination_area text CHECK(length(destination_area)<=200),
 state text NOT NULL DEFAULT 'draft' CHECK(state='draft'),created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX business_service_owner_idx ON public.business_service_entries(owner_id);
CREATE INDEX business_service_org_idx ON public.business_service_entries(organisation_id);
CREATE INDEX business_service_discovery_idx ON public.business_service_entries(kind,status,created_at DESC);
CREATE INDEX stay_room_entry_idx ON public.stay_room_options(entry_id);CREATE INDEX business_service_draft_author_idx ON public.business_service_enquiry_drafts(author_id,created_at DESC);
CREATE FUNCTION public.business_service_owner(p_entry uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$SELECT auth.uid() IS NOT NULL AND EXISTS(SELECT 1 FROM public.business_service_entries WHERE id=p_entry AND owner_id=auth.uid())$$;
CREATE FUNCTION public.business_service_visible(p_entry uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$SELECT public.business_service_publication_enabled() AND public.business_publication_enabled() AND EXISTS(SELECT 1 FROM public.business_service_entries e JOIN public.business_organisations o ON o.id=e.organisation_id WHERE e.id=p_entry AND e.status='published' AND o.status='published')$$;
REVOKE ALL ON FUNCTION public.business_service_owner(uuid),public.business_service_visible(uuid) FROM public,anon,authenticated,service_role;GRANT EXECUTE ON FUNCTION public.business_service_owner(uuid) TO authenticated;GRANT EXECUTE ON FUNCTION public.business_service_visible(uuid) TO anon,authenticated;
CREATE FUNCTION public.business_service_entry_guard() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE path text;area text;
BEGIN
 IF auth.uid() IS NULL OR new.owner_id IS DISTINCT FROM auth.uid() OR NOT public.marketplace_complete_member() OR NOT public.business_is_owner(new.organisation_id) THEN RAISE EXCEPTION 'Verified owning business required';END IF;
 IF tg_op='UPDATE' THEN IF new.id IS DISTINCT FROM old.id OR new.owner_id IS DISTINCT FROM old.owner_id OR new.organisation_id IS DISTINCT FROM old.organisation_id OR new.kind IS DISTINCT FROM old.kind THEN RAISE EXCEPTION 'Service identity immutable';END IF;new.created_at:=old.created_at;END IF;
 IF new.status='published' AND NOT public.business_service_publication_enabled() THEN RAISE EXCEPTION 'Service publication disabled';END IF;
 FOREACH area IN ARRAY new.service_areas LOOP IF area IS NULL OR length(trim(area)) NOT BETWEEN 1 AND 120 THEN RAISE EXCEPTION 'Invalid service area';END IF;END LOOP;
 FOREACH path IN ARRAY new.media_paths LOOP IF path IS NULL OR path NOT LIKE auth.uid()::text||'/%' OR path LIKE '%..%' OR NOT EXISTS(SELECT 1 FROM storage.objects WHERE bucket_id='business-service-media' AND name=path) THEN RAISE EXCEPTION 'Invalid service image';END IF;END LOOP;
 new.updated_at:=now();RETURN new;
END $$;
CREATE FUNCTION public.stay_room_guard() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF NOT public.marketplace_complete_member() OR NOT public.business_service_owner(new.entry_id) OR NOT EXISTS(SELECT 1 FROM public.business_service_entries WHERE id=new.entry_id AND kind='stay') THEN RAISE EXCEPTION 'Owning accommodation required';END IF;
 IF tg_op='UPDATE' THEN IF new.id IS DISTINCT FROM old.id OR new.entry_id IS DISTINCT FROM old.entry_id THEN RAISE EXCEPTION 'Room identity immutable';END IF;END IF;RETURN new;
END $$;
CREATE FUNCTION public.business_service_draft_guard() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE entry public.business_service_entries;room public.stay_room_options;
BEGIN
 IF auth.uid() IS NULL OR new.author_id IS DISTINCT FROM auth.uid() OR NOT public.marketplace_complete_member() OR NOT public.business_service_visible(new.entry_id) THEN RAISE EXCEPTION 'Verified author and published service required';END IF;
 SELECT * INTO entry FROM public.business_service_entries WHERE id=new.entry_id;
 IF entry.kind='stay' THEN
  SELECT * INTO room FROM public.stay_room_options WHERE id=new.room_option_id AND entry_id=entry.id AND listed;
  IF room.id IS NULL OR new.desired_start IS NULL OR new.desired_end IS NULL OR new.desired_start<(now() AT TIME ZONE 'Africa/Lusaka')::date OR new.desired_end-new.desired_start NOT BETWEEN 1 AND 90 OR new.guests IS NULL OR new.guests>room.guest_capacity THEN RAISE EXCEPTION 'Invalid stay enquiry plan';END IF;
 ELSE
  IF new.room_option_id IS NOT NULL OR new.origin_area IS NULL OR length(trim(new.origin_area))<2 OR new.destination_area IS NULL OR length(trim(new.destination_area))<2 THEN RAISE EXCEPTION 'Invalid logistics enquiry plan';END IF;
 END IF;RETURN new;
END $$;
REVOKE ALL ON FUNCTION public.business_service_entry_guard(),public.stay_room_guard(),public.business_service_draft_guard() FROM public,anon,authenticated,service_role;
CREATE TRIGGER business_service_entry_guard BEFORE INSERT OR UPDATE ON public.business_service_entries FOR EACH ROW EXECUTE FUNCTION public.business_service_entry_guard();
CREATE TRIGGER stay_room_guard BEFORE INSERT OR UPDATE ON public.stay_room_options FOR EACH ROW EXECUTE FUNCTION public.stay_room_guard();
CREATE TRIGGER business_service_draft_guard BEFORE INSERT ON public.business_service_enquiry_drafts FOR EACH ROW EXECUTE FUNCTION public.business_service_draft_guard();
ALTER TABLE public.business_service_entries ENABLE ROW LEVEL SECURITY;ALTER TABLE public.stay_room_options ENABLE ROW LEVEL SECURITY;ALTER TABLE public.business_service_enquiry_drafts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.business_service_entries,public.stay_room_options,public.business_service_enquiry_drafts FROM public,anon,authenticated,service_role;
GRANT SELECT,INSERT(organisation_id,owner_id,kind,name,category,location,description,features,service_areas,media_paths,status),UPDATE(name,category,location,description,features,service_areas,media_paths,status) ON public.business_service_entries TO authenticated;
GRANT SELECT,INSERT(entry_id,name,guest_capacity,nightly_minor,listed),UPDATE(name,guest_capacity,nightly_minor,listed) ON public.stay_room_options TO authenticated;
GRANT SELECT,INSERT(author_id,entry_id,room_option_id,note,desired_start,desired_end,guests,origin_area,destination_area) ON public.business_service_enquiry_drafts TO authenticated;
CREATE POLICY business_service_owner_read ON public.business_service_entries FOR SELECT TO authenticated USING(owner_id=(SELECT auth.uid()));
CREATE POLICY business_service_owner_insert ON public.business_service_entries FOR INSERT TO authenticated WITH CHECK(owner_id=(SELECT auth.uid()) AND public.business_is_owner(organisation_id));
CREATE POLICY business_service_owner_update ON public.business_service_entries FOR UPDATE TO authenticated USING(owner_id=(SELECT auth.uid()) AND public.marketplace_complete_member()) WITH CHECK(owner_id=(SELECT auth.uid()));
CREATE POLICY stay_room_owner_read ON public.stay_room_options FOR SELECT TO authenticated USING(public.business_service_owner(entry_id));
CREATE POLICY stay_room_owner_insert ON public.stay_room_options FOR INSERT TO authenticated WITH CHECK(public.business_service_owner(entry_id));
CREATE POLICY stay_room_owner_update ON public.stay_room_options FOR UPDATE TO authenticated USING(public.business_service_owner(entry_id)) WITH CHECK(public.business_service_owner(entry_id));
CREATE POLICY business_service_draft_read ON public.business_service_enquiry_drafts FOR SELECT TO authenticated USING(author_id=(SELECT auth.uid()));
CREATE POLICY business_service_draft_insert ON public.business_service_enquiry_drafts FOR INSERT TO authenticated WITH CHECK(author_id=(SELECT auth.uid()) AND public.marketplace_complete_member());
CREATE VIEW public.public_business_services AS SELECT e.id,e.organisation_id,e.owner_id,e.kind,e.name,e.category,e.location,e.description,e.features,e.service_areas,e.media_paths,e.created_at,o.name provider_name FROM public.business_service_entries e JOIN public.business_organisations o ON o.id=e.organisation_id WHERE public.business_service_visible(e.id);
CREATE VIEW public.public_stay_rooms AS SELECT r.id,r.entry_id,r.name,r.guest_capacity,r.nightly_minor,r.currency FROM public.stay_room_options r WHERE r.listed AND public.business_service_visible(r.entry_id);
REVOKE ALL ON public.public_business_services,public.public_stay_rooms FROM public,anon,authenticated,service_role;GRANT SELECT ON public.public_business_services,public.public_stay_rooms TO anon,authenticated;
CREATE FUNCTION public.business_service_image_visible(p_path text) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$SELECT EXISTS(SELECT 1 FROM public.business_service_entries WHERE p_path=ANY(media_paths) AND public.business_service_visible(id))$$;
REVOKE ALL ON FUNCTION public.business_service_image_visible(text) FROM public,anon,authenticated,service_role;GRANT EXECUTE ON FUNCTION public.business_service_image_visible(text) TO anon,authenticated;
INSERT INTO storage.buckets(id,name,public,file_size_limit,allowed_mime_types) VALUES('business-service-media','business-service-media',false,5242880,ARRAY['image/jpeg','image/png','image/webp']);
CREATE POLICY business_service_image_read ON storage.objects FOR SELECT TO anon,authenticated USING(bucket_id='business-service-media' AND ((storage.foldername(name))[1]=(SELECT auth.uid())::text OR public.business_service_image_visible(name)));
CREATE POLICY business_service_image_read_guard ON storage.objects AS RESTRICTIVE FOR SELECT TO anon,authenticated USING(bucket_id<>'business-service-media' OR ((storage.foldername(name))[1]=(SELECT auth.uid())::text OR public.business_service_image_visible(name)));
CREATE POLICY business_service_image_upload ON storage.objects FOR INSERT TO authenticated WITH CHECK(bucket_id='business-service-media' AND (storage.foldername(name))[1]=(SELECT auth.uid())::text AND public.marketplace_complete_member());
CREATE POLICY business_service_image_upload_guard ON storage.objects AS RESTRICTIVE FOR INSERT TO authenticated WITH CHECK(bucket_id<>'business-service-media' OR((storage.foldername(name))[1]=(SELECT auth.uid())::text AND name NOT LIKE '%..%' AND public.marketplace_complete_member()));
CREATE POLICY business_service_image_no_update ON storage.objects AS RESTRICTIVE FOR UPDATE TO authenticated USING(bucket_id<>'business-service-media') WITH CHECK(bucket_id<>'business-service-media');
CREATE POLICY business_service_image_no_delete ON storage.objects AS RESTRICTIVE FOR DELETE TO authenticated USING(bucket_id<>'business-service-media');
COMMIT;


-- Expected: every column true.
select
  to_regclass('public.marketplace_profiles') is not null as profiles,
  to_regprocedure('public.marketplace_message_membership_guard()') is not null as guard_fn,
  strpos(pg_get_functiondef(to_regprocedure('public.marketplace_message_membership_guard()')), 'ELSIF tg_table_name=''conversations''') > 0 as guard_fixed,
  to_regclass('public.business_organisations') is not null as business_orgs,
  to_regclass('public.business_service_entries') is not null as service_entries,
  to_regclass('public.marketplace_admin_memberships') is not null as admin_memberships,
  to_regclass('public.marketplace_admin_settings') is not null as admin_settings;
