# Control Centre - production enablement runbook

Status: **prepared, not executed**. The production database has not been changed.
Live Pages is deployment `e103d14a` (source `77e863a`, GitHub `main`). The Control
Centre is still gated to staging at runtime and the owner-only hardening is staged
on branch `control-owner-only`, not merged or deployed.

> **Owner-only decision (10 December 2026).** The Control Centre is for the
> designated owner account only, at MFA/AAL2. Staff roles and their tables remain
> for possible future use, but `058` makes every administrative RPC require
> `role = 'owner'`. Only the owner can enter, and only the owner can see data.
> Advertising/promotions, subscriptions and analytics are hidden and labelled
> "Not yet available" until their backends exist. `/admin` and `/admin-review`
> redirect to `/control`; the legacy admin components are retired.

This runbook is the production counterpart to
[`CONTROL_CENTRE_PHASE1_STAGING_RUNBOOK.md`](./CONTROL_CENTRE_PHASE1_STAGING_RUNBOOK.md).
The staging files in `supabase/staging/` are marked **STAGING ONLY** and must not be
run against production as-is. They need the adaptations listed in section 5.

---

## 1. What exists today

Verified on 9-10 December 2026 against production project
`tznbkieczyxwpyhpxeui`.

| Area | State |
| --- | --- |
| Public Pages site | Live, deployment `e103d14a`, source `77e863a` |
| Public app data | `listings` readable (HTTP 200) |
| Profiles | `marketplace_profiles` exists, RLS-protected (HTTP 401 to anon) |
| Messaging | `conversations` and `messages` exist, RLS-protected (HTTP 401) |
| Membership helper | `marketplace_complete_member()` exists, not client-executable (HTTP 401) |
| Control Centre tables | Missing (`marketplace_admin_*` all PGRST205) |
| Business foundation | `business_organisations` missing (PGRST205) |
| Control Centre RPCs | Missing (`admin_session`, `admin_query`, `admin_command` all PGRST202) |
| `/control` route | Redirects guests to `/signin`; server remains the authority |
| Auth | Email on, confirmation required, anonymous sign-in off, phone off |

The production REST probes used only the publishable `apikey` header. A `401` means
the table exists but RLS denies the anonymous role; it is not a missing table.

## 2. Scope

Enable the existing Control Centre on production for the designated owner only:

- Phase 1 role foundation, capability matrix, append-only audit and owner bootstrap.
- Phase 2+ operations layer for every implemented section.
- The owner-only hardening in `058`, which leaves staff tables in place but gates
  every RPC on `role = 'owner'`.
- Owner TOTP enrolment and AAL2 enforcement.
- Front-end activation and runtime verification.
- Hiding promotions, subscriptions and analytics, and retiring `/admin`.

Out of scope for this runbook:

- Public marketplace redesign, new categories or new product features.
- Copying any staging rows, users, listings, tickets or ledger entries.
- Live payments, payouts, email/push delivery or moderation enforcement.
- Deleting or recreating the production project.
- Any production SQL until the approval checklist in section 9 is signed off.

## 3. Preconditions

All of these must be true before the maintenance window.

- [ ] Explicit approval from the project owner to change the production database.
- [ ] Production Supabase dashboard access, or a valid `SUPABASE_ACCESS_TOKEN` plus
      the database password for the SQL Editor / `psql`.
- [ ] A confirmed production account to become the first owner. Its `auth.users`
      UUID is selected privately in the SQL Editor, never pasted into chat.
- [ ] The owner account has access to the email inbox and an authenticator app.
- [ ] A current backup exists (section 4).
- [ ] A low-traffic window; the migrations take seconds but lock `listings` briefly
      when the restrictive policy is created.
- [ ] The staging runbook has been read so the behaviour and defaults are understood.

## 4. Backup and rollback

### 4.1 Backup before any change

1. Create an on-demand backup in the Supabase dashboard (Database > Backups).
2. Record the backup ID, timestamp and the project ref in the change ticket.
3. Export the current schema for comparison:

   ```powershell
   npx supabase db dump --db-url "<production connection string>" --schema public --file production-before-control-centre.sql
   ```

   Store the dump outside the repository. It contains schema only; do not commit it.
4. Run `supabase/production/000_production_preflight_READ_ONLY.sql` and save the
   output with the backup reference.

### 4.2 Rollback

- Phase 2+ rollback is the block at the bottom of `048_control_centre_schema_STAGING_ONLY.sql`.
  It drops the 16 operational tables, the `admin_listing_visibility` policy and the
  section/helper functions, and leaves Phase 1 intact.
- Phase 1 rollback is the inverse of `047`: drop `admin_transfer_owner`,
  `admin_session`, `admin_access_state`, `admin_has`, the audit/membership/capability
  tables, the guards and the `admin_role` type. Do this only if Phase 1 itself must
  be removed.
- The `listings` restrictive policy is the only change that touches a public table.
  Dropping it restores the previous public visibility immediately.
- If a migration fails inside its transaction, `BEGIN`/`COMMIT` means PostgreSQL
  rolls it back automatically. Do not manually drop partial objects without first
  running the verification queries.

## 5. Dependency gap and production adaptations

### 5.1 Dependency matrix

| Object | Needed by | Production state | Action |
| --- | --- | --- | --- |
| `auth.users` | 047, 049 | Present | None |
| `listings` | 048 policy, 049, 050 | Present | Confirm `id`, `title`, `status`, `created_at` (section 5.3) |
| `marketplace_profiles` | 049 | Present, RLS | Confirm `id`; `to_jsonb` reads tolerate missing optional columns |
| `conversations`, `messages` | 050 support excerpt | Present, RLS | Confirm `buyer_id`, `seller_id`, `conversation_id`, `sender_id`, `body`, `created_at` |
| `marketplace_complete_member()` | 022 business foundation | Present | None |
| `business_organisations` | 047 gate, 049, 050 | **Missing** | Apply the business-foundation prerequisite (section 5.2) |
| 16 `marketplace_admin_*` tables | 047/048 | Missing | Created by 047/048 |
| Admin RPCs | 049/050 | Missing | Created by 049/050 |

### 5.2 The `business_organisations` decision

`047` refuses to run when `public.business_organisations` is missing because that
table is the staging-marker for the business foundation. `049` reads it for the
Businesses section and the overview verification count, and `050` checks it before
recording a verification. Production does not have it.

Choose one option before Phase 1:

**Option A - apply the business foundation (recommended for full functionality).**
Production already has `marketplace_complete_member()`, so the reviewed
`022_business_foundation_HOLD_DRAFT.sql` is the intended source. Create a
production-adapted copy under `supabase/production/`, because the draft is marked
HOLD and creates storage policies. Keep `publish_profiles` at `false` so nothing
becomes public. This gives the Businesses section real data later.

**Option B - Control-Centre-only compatibility table.**
Create a minimal, fail-closed `business_organisations` table with the columns 049
uses (`id`, `owner_id`, `name`, `kind`, `location`, `created_at`), RLS enabled and
no client grants. The Businesses section stays empty until the real foundation is
applied. This is smaller, but it must be reconciled with `022` later and is not
the preferred long-term shape.

Do not run `022` as-is without reviewing its storage bucket, views and trigger
dependencies against production.

### 5.3 Column contracts to confirm in the preflight

`049` reads optional profile fields through `to_jsonb(p) ->> '...'`, so a missing
`full_name` or `account_type` column returns `NULL` instead of failing. The required
columns are:

- `marketplace_profiles.id`
- `listings.id`, `listings.title`, `listings.status` (optional), `listings.created_at`
- `conversations.id`, `conversations.buyer_id`, `conversations.seller_id`
- `messages.conversation_id`, `messages.sender_id`, `messages.body`, `messages.created_at`

If `listings.id` is `text` rather than `uuid`, the `id::text` comparison in `050` and
the `moderation_hidden(id::text)` policy still work. If it is `uuid`, they also work.

### 5.4 Required adaptations to the staging SQL

Create adapted copies in `supabase/production/`; never edit the staging originals.

| File | Adaptation |
| --- | --- |
| `047_control_centre_phase1_STAGING_ONLY.sql` | Rename to `047_control_centre_phase1_PRODUCTION_PENDING_APPROVAL.sql`. Keep the `business_organisations` prerequisite. Rename the approval flag to `zammarket.production_phase1_approved`. Replace "staging only" notices with production wording. Keep the `current_user NOT IN ('anon','authenticated')` guard. |
| `047_control_centre_owner_bootstrap_TEMPLATE.sql` | Rename the flags to `zammarket.production_phase1_approved` and `zammarket.production_owner_bootstrap`. Keep the confirmed-email, no-existing-owner and privileged-operator checks. |
| `048_control_centre_schema_STAGING_ONLY.sql` | Rename to production, change the approval flag to `zammarket.production_phase2_approved`, keep the "already exists" guard. No base-table change. |
| `049_control_centre_queries_STAGING_ONLY.sql` | Change the approval flag to production. Keep `business_organisations` only if Option A or B was applied. Otherwise guard the Businesses/overview queries with `to_regclass` and return an empty section. |
| `050_control_centre_commands_STAGING_ONLY.sql` | Change the approval flag to production. Keep the existing `to_regclass('public.conversations')` / `messages` guard. Add the same guard around any `business_organisations` action if the table is optional. |
| `051_control_centre_verify_READ_ONLY.sql` | Run unchanged against production after the migrations. Expected counts are the same. |
| `058_control_centre_owner_only_STAGING_ONLY.sql` | Rename to production and change the approval flag to `zammarket.production_owner_only_approved`. It replaces `admin_has()` and `admin_access_state()` only; it does not drop staff tables. Run after `054`. |
| `058_control_centre_owner_only_VERIFY_READ_ONLY.sql` | Run unchanged after 058. Expect both functions `SECURITY DEFINER`, `search_path=""`, `admin_has` containing `m.role = 'owner'`, `admin_access_state` true only for an enabled owner at AAL2, and zero client table grants. |

The approval flags are session-local. Set them in the **same SQL Editor session**
as the migration, for example:

```sql
SET zammarket.production_phase1_approved = 'yes';
-- then run the Phase 1 file
```

## 6. Execution order

Run each step as one transaction in the production SQL Editor. Wait for the
previous step to report success before starting the next.

1. **Preflight** - `supabase/production/000_production_preflight_READ_ONLY.sql`.
   Stop on any unexpected object or on a missing required column.
2. **Business foundation** - Option A or B from section 5.2. Verify the table is
   present and RLS is enabled.
3. **Phase 1** - production-adapted `047` with `zammarket.production_phase1_approved`.
4. **Owner bootstrap** - production-adapted `047` bootstrap template with the real
   confirmed owner UUID.
5. **Phase 1 verification** - staging `047_control_centre_phase1_VERIFY_READ_ONLY.sql`
   (read-only; expected owner row, 26/23/9/9/12 capabilities, no anon grants).
6. **Phase 2 schema** - production-adapted `048` with
   `zammarket.production_phase2_approved`.
7. **Read RPCs** - production-adapted `049`.
8. **Command RPCs** - production-adapted `050`.
9. **Full verification** - `051` read-only script. Expected: 16 RLS tables, zero
   client grants, five operational RPCs executable by `authenticated` only,
   `enforcement_enabled=false`, `finance_enabled=false`, 12 categories, 3 plans,
   append-only triggers, restrictive listings policy, owner row present.
10. **Owner-only hardening** - production-adapted `058` with
    `zammarket.production_owner_only_approved`, then the `058` read-only verifier.
    Confirm staff tables still exist but no non-owner role can call any admin RPC.
11. **Owner MFA** - sign in as the owner, open `/control`, enrol TOTP and verify.
12. **Front-end activation** - section 7.
13. **Runtime verification** - section 8.

## 7. Front-end activation

The SQL alone is not enough. The current build intentionally blocks production:

- `src/lib/controlCentre.js` exports `CONTROL_ENVIRONMENT = 'staging'`.
- `src/components/ControlCentre.jsx` returns "Control Centre is not enabled here"
  when `backendMode !== 'staging'` (two places), and shows "STAGING ONLY" badges.

Activation changes, made only after the SQL is verified:

1. Make the environment declaration derive from the backend mode, or change the
   constant to `production` at build time.
2. Replace the two `backendMode !== 'staging'` blocks with the approved production
   condition. Keep the server-side `admin_session()` check as the real boundary.
3. Change the "staging-only" copy to neutral production wording.
4. Keep the default build **disabled** until the owner has completed MFA. A
   build-time flag such as `VITE_CONTROL_CENTRE_ENABLED=true` is safer than a
   hard-coded switch, because it can be turned on in the Cloudflare Pages build
   without another code change.
5. Rebuild, test, and deploy with the normal Pages process. Do not deploy the
   production-enabled front end before the SQL exists, or staff will see the
   "backend not installed" state.

## 8. Verification

### 8.1 Database

Run `051` and confirm every expected result. Then check the owner explicitly:

```sql
SELECT user_id, role, enabled, mfa_required, revision
FROM public.marketplace_admin_memberships
ORDER BY created_at;
```

Expected: exactly one `owner`, `enabled = true`, `mfa_required = true`. Any
remaining staff rows must be disabled or must still be denied entry.

### 8.2 Runtime

- Guest opens `https://zammarket.pages.dev/control` and is sent to `/signin`.
- Signed-in non-member opens `/control` and sees "not authorised", not data.
- A signed-in staff account (administrator, moderator, support, finance) with full
  capabilities set directly in the database must still see "not authorised".
- Owner opens `/control`, is asked for TOTP, then sees only the sections granted by
  `admin_session()`.
- Owner without AAL2 cannot read or mutate; `admin_require` fails closed.
- `/admin` and `/admin-review` open the Control Centre, then rewrite to `/control`.
- The Overview says "Not yet available" for Advertising & promotions,
  Subscriptions and Analytics; the sidebar has no entries for them.
- Settings show `enforcement_enabled=false` and `finance_enabled=false`.
- A test listing remains publicly visible while enforcement is off.
- Hiding a listing in the Control Centre, then enabling enforcement, hides it from
  the public site; restoring it brings it back. Revert the test.
- Audit rows appear for every command and cannot be updated or deleted.
- Export the audit log once and confirm the row limit is enforced.

### 8.3 Public regression

- Home still shows Accommodation as the primary destination.
- Property still resolves at `/property` and from More, the footer and search scope.
- The Advertise hero slide still auto-advances and is dismissible.
- Sign-in, listing browse, listing detail, messaging and profile editing still work.

## 9. Approval checklist

No production SQL runs until every line is confirmed.

- [ ] I approve creating the Control Centre tables and RPCs in production.
- [ ] I approve the `business_organisations` option chosen in section 5.2.
- [ ] I confirm the production backup ID and timestamp.
- [ ] I confirm the owner account UUID privately in the SQL Editor.
- [ ] I confirm TOTP/MFA is available and the owner can enrol.
- [ ] I confirm the maintenance window.
- [ ] I understand the front end stays staging-gated until section 7 is deployed.
- [ ] I understand no staging rows, users or files will be copied.

## 10. Known risks

- **Business foundation drift.** Applying `022` to production without reconciling
  its storage policies and views could expose business data later. Keep
  `publish_profiles=false` and review before enabling publication.
- **Policy lock.** Creating the restrictive `admin_listing_visibility` policy takes
  a brief lock on `listings`. Do it in the low-traffic window.
- **RLS assumptions.** `049`/`050` are `SECURITY DEFINER` with an empty
  `search_path`; they read base tables as the function owner. Do not grant the
  base tables to `anon` to "make it work".
- **Environment label.** If the front-end constant is not updated, the Control
  Centre will still say "STAGING ONLY" even after the SQL exists.
- **Staging data.** Never restore a staging dump into production. The schema is
  portable; the rows are not.

## 11. Current blockers

- **Staging Supabase token is invalid.** `npx supabase projects list` and the
  Management API both return `401`. `058` cannot be applied to staging until
  `.env.staging.credentials.local` holds a valid `SUPABASE_ACCESS_TOKEN`. Never
  paste the token into chat. Local proof is done: `npm run test:bundles` applies
  047-050 plus the owner bootstrap and 058 in PGlite and asserts owner-only
  behaviour, but staging still needs the real application and runtime checks.
- **GitHub Actions Pages deploy is blocked by an invalid repository secret.**
  Run `48517885284` (source `77e863a`) built and cleaned correctly, then failed at
  `wrangler pages deploy` with `Authentication error [code: 10000]` /
  `Invalid access token [code: 9109]`. Replace the `CLOUDFLARE_API_TOKEN`
  repository secret with a token that has Pages:Edit (and the account ID
  `a16142f4a6bde41ab8efcc7f8daf8e51`). The build-config bug itself is fixed by
  `scripts/clean-pages-metadata.mjs` and the `postbuild` hook.
- **Production Supabase access is not configured** in this environment, so no
  production SQL can be executed from here. Production remains unchanged.
- The workflow file is unchanged upstream; the local credential lacks `workflow`
  scope, so the fix is delivered through `package.json` instead.

## 12. After enablement

- Do **not** add a second staff account expecting access. Staff roles can remain in
  the database for future use, but only the owner may enter the Control Centre.
- Verify with a non-owner test account that `/control`, `admin_session`,
  `admin_query` and `admin_command` all deny it, even with capabilities set.
- Keep `finance_enabled` and `enforcement_enabled` off until the finance and
  moderation workflows have been reviewed in production.
- Record the migration timestamps, owner UUID (privately) and backup ID in the
  operations log.
- Re-run the preflight read-only script after any future schema change.
