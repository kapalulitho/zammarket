# Control Centre — staging runbook

Status: **implemented and verified on staging** (000/009/010/012/022/023, 047–051,
052, 053). The application code is complete and tested locally. The isolated project
**ZamMarket Staging** (`smikvwjgvuyiyxemsgzz`) holds the full chain: the base
marketplace tables, the Control Centre operations layer and the coordination/support
spine.

Verified 26 November 2026:

- `.env.staging.local` holds the new 20-character ref, a matching HTTPS URL and a
  publishable key; local identity/isolation checks pass, and the staging origin, ref
  and key all differ from production.
- DNS resolves from the local resolver and Cloudflare/Google DoH.
- `npm run check:staging:remote` gets HTTP 200 from Auth settings (`email_enabled`,
  confirmation required, anonymous sign-in disabled) and HTTP 404 for every
  marketplace table — an empty schema, not a connectivity failure.
- The old project `eywamxtxxjysfdoxtvqx` is obsolete and no longer referenced.

Blocker: this environment still has no Supabase CLI, `SUPABASE_ACCESS_TOKEN`,
database password or service-role key, so no SQL has been executed. See section 11.

Scope: the private `/control` Control Centre — role foundation, MFA, and the
staging operations layer for every section:

- Overview, Users, Businesses & verification, Staff & roles
- Listings, Categories, Reports & disputes
- Support inbox
- Advertising & promotions, Finance ledger, Subscriptions
- Platform settings, Security & audit

The operations layer is self-contained (048–050) and deliberately does **not**
install the held marketplace drafts (024/032/034/036/038). Those remain separate
migrations with their own approvals.

Out of scope: production, migration 043, live payments, email/push delivery,
publishing the dynamic category list to the public app, and any destructive data
operation. The existing `/admin` and `/admin-review` staging developer routes are
unchanged.

---

## 0. Prerequisites

- The isolated staging project configured in `.env.staging.local`. Do not use the
  production project.
- A privileged SQL Editor session on staging (the project owner or an operator
  with equivalent access).
- A confirmed staging account to become the first owner. The account must also
  have a completed marketplace profile, because the existing `ProfileGate` runs
  before `/control` renders.
- A second confirmed staging account for negative tests (non-member).
- Optional staff accounts for role-specific negative tests. Do not create real
  staff until the owner has completed MFA.
- Optional staging fixtures for the browser matrix: a listing, a business, a
  conversation between two accounts, a report, a support ticket, a promotion
  request and a subscription request.

Candidate account already used for staging work: `7b712eb0-c06e-40b9-9bd0-dd59864bb553`
(username `kaps`, Lusaka Fixture Shop). Confirm it in `auth.users` before using it;
do not assume it is the right owner.

---

## 1. Phase 1 preflight (read only)

Run `supabase/staging/047_control_centre_phase1_PREFLIGHT_READ_ONLY.sql` in the
staging SQL Editor.

Expected:

- `staging_marker_present = true`
- `admin_tables_absent = true`
- `auth_users_present = true`
- `auth_uid_present = true` and `auth_jwt_present = true`

Stop if the marker is missing or the admin tables already exist. Capture the
output (no emails or tokens) in the change record.

---

## 2. Apply the foundation (one transaction)

In **one** SQL Editor tab, run the approval flag and then the file contents:

```sql
set zammarket.admin_phase1_approved = 'yes';
```

Paste `supabase/staging/047_control_centre_phase1_STAGING_ONLY.sql` immediately
after the `SET` line and run the whole script. The script itself starts with
`BEGIN;` and ends with `COMMIT;`.

The guard will refuse to run if:

- `public.business_organisations` is missing (not the staging project);
- the approval flag is absent;
- the admin objects already exist;
- the session is `anon` or `authenticated`.

Expected result: `COMMIT`, with no rows returned.

If it fails, do not retry blindly. Read the exception and run the preflight again.
A failed transaction rolls back; it does not leave half-created tables.

---

## 3. Bootstrap the first owner

1. Copy `supabase/staging/047_control_centre_owner_bootstrap_TEMPLATE.sql`.
2. Replace the placeholder UUID with the confirmed owner account UUID.
3. Run the whole file in one SQL Editor session. It sets its own flags.
4. Expected: a `NOTICE` and exactly one row with `role = owner`, `enabled = true`,
   `mfa_required = true`.

There is no owner-registration UI and no self-promotion RPC. If the account is
not email-confirmed, the script refuses.

---

## 4. Verify the foundation

Run `supabase/staging/047_control_centre_phase1_VERIFY_READ_ONLY.sql`.

Expected highlights:

- five enum labels;
- three tables with `rls_enabled = true`;
- **zero** rows from the client-grant query;
- `admin_has`, `admin_access_state`, `admin_session`, `admin_transfer_owner` and
  the guard functions are `security_definer = true`;
- each function settings string includes `search_path`;
- execute grants:
  - `admin_has`: no client role;
  - `admin_access_state`, `admin_session`, `admin_transfer_owner`: authenticated
    only, not anon and not service_role;
- capability counts: owner 26, administrator 23, moderator 9, support 9,
  finance 12;
- exactly one enabled owner with MFA required;
- the single-owner index and both triggers exist;
- one `owner.bootstrap` audit row.

Any deviation is a finding: stop and report it before opening `/control`.

---

## 5. Apply the Phase 2+ operations layer

Use **one** SQL Editor tab for all three files. `SET` (not `SET LOCAL`) lasts for
the session; the guard checks `zammarket.admin_phase2_approved` in each file. If
the tab is closed between files, set the flag again before the next file.

Before starting, confirm the layer is absent (read only):

```sql
select to_regclass('public.marketplace_admin_settings') as settings_table_absent;
-- Expect NULL.
```

### 5.1 Schema (048)

```sql
set zammarket.admin_phase2_approved = 'yes';
```

Paste `supabase/staging/048_control_centre_schema_STAGING_ONLY.sql` and run it in
the same session. Expected: `COMMIT`.

It creates 16 tables, enables RLS, revokes every client grant, installs the
append-only guards, helper functions and the restrictive listing-visibility
policy, and seeds 12 categories and 3 plans.

Defaults are fail-closed:

- `enforcement_enabled = false` — hiding a listing is recorded but does not change
  public reads until the owner turns enforcement on.
- `finance_enabled = false` — finance writes are blocked.
- `support_enabled = true`, `promotions_enabled = true`.

### 5.2 Read RPCs (049)

Paste `supabase/staging/049_control_centre_queries_STAGING_ONLY.sql` and run it in
the same session. Expected: `COMMIT`.

It creates `admin_query`, `admin_support_thread`, `admin_contact_reveal` and
`admin_audit_export`, granted to `authenticated` only.

### 5.3 Command RPC (050)

Paste `supabase/staging/050_control_centre_commands_STAGING_ONLY.sql` and run it in
the same session. Expected: `COMMIT`.

It creates `admin_command`, granted to `authenticated` only. Every action re-checks
capability, aal2, revision, feature flag and business rules, then writes an audit
row.

### 5.4 Verify (051, read only)

Run `supabase/staging/051_control_centre_verify_READ_ONLY.sql`. Expected:

- 16 tables, every one with RLS enabled;
- **zero** direct client table grants;
- `admin_query`, `admin_command`, `admin_support_thread`, `admin_contact_reveal`
  and `admin_audit_export` are `security_definer = true` with an empty
  `search_path`;
- `anon` cannot execute any of the five; `authenticated` can;
- enforcement and finance default to `false`;
- 12 categories and 3 plans;
- one append-only trigger per append-only table;
- one restrictive `admin_listing_visibility` policy on `listings`;
- memberships have a `revision` column (bigint, default 1);
- capability counts still match Phase 1.

Any deviation is a finding: stop and report it before the browser matrix.

---

## 6. Browser and MFA tests

Start the isolated staging app:

```powershell
npm run dev:staging
```

Open `http://127.0.0.1:5180/control`.

### 6.1 Anonymous

Expected: redirect to `/signin?next=%2Fcontrol`. After sign-in, return to
`/control` only if the account is an enabled member.

Also verify with the publishable key (no browser session):

- `GET /rest/v1/marketplace_admin_memberships?select=*` → `401`/`404`, never rows.
- `POST /rest/v1/rpc/admin_session` as anon → `401` (no execute grant).
- `POST /rest/v1/rpc/admin_has` as anon → `401`.
- `POST /rest/v1/rpc/admin_query` as anon → `401`.
- `POST /rest/v1/rpc/admin_command` as anon → `401`.

### 6.2 Owner, first visit (aal1)

Expected: the MFA gate, not the shell. `admin_session` returns
`{authenticated:true, member:true, enabled:true, role:"owner",
mfa_satisfied:false, authorized:false, capabilities:[]}`.

- Click **Set up authenticator**.
- Scan the QR or enter the manual secret in an authenticator app.
- Enter the six-digit code.
- Expected: verification succeeds, the session refreshes, and the Overview shell
  appears with `MFA · AAL2`.
- Confirm a `session.access` audit row appears (at most one per five minutes).

Sign out, sign in again with the password:

- Expected: aal1 again, MFA gate, code required before the shell.

### 6.3 MFA failure cases

- Wrong six-digit code → actionable error, no shell.
- Expired challenge → request a fresh challenge, no shell.
- Incomplete enrolment → the gate offers to discard and restart.
- Reload during enrolment → no shell; the gate does not treat an unverified factor
  as satisfied.

### 6.4 Non-member and disabled member

Use the second confirmed account:

- `/control` → generic “not available for this account” screen. No role names,
  section names, counts or hints.
- `admin_session` returns `{member:false, authorized:false, capabilities:[]}`.
- Direct table reads still fail.

To test a disabled member, insert a staging membership with `enabled = false` by
SQL (operator only), then sign in with that account. Expected: generic unavailable
screen and `authorized:false`.

### 6.5 Wrong capability and tampered client

- As a SUPPORT account at aal2, the sidebar must not show finance, staff or audit.
- A direct `admin_transfer_owner` call from that account must fail with `42501`,
  even if the button is forged in the browser.
- A direct `admin_command('finance.credit', …)` from a non-finance account must
  fail with `42501`, even if the dialog is forged.
- A direct call with a bad owner confirmation (`TRANSFER`) must fail even for the
  owner.
- The server must record no successful transfer.

### 6.6 Overview

- Counts render and refresh.
- Both “enforcement off” and “finance off” notices appear by default.
- Quick links only show sections the role can read.

### 6.7 Users

- Search by name, username and masked email.
- Open **Contact** as a role with `users.contact.read`: a reason of 10–500
  characters is required; the email/phone is shown once; an audit row records the
  reveal. As a role without the capability, the button is absent and a forged
  `admin_contact_reveal` call fails.
- Add a restriction (warning/restriction/suspension) with an expiry and reason.
- Lift the restriction; the active tag clears and both events are audited.
- Add an internal note; it does not appear to the account.
- Stale or missing reasons are rejected with a validation message.

### 6.8 Businesses & verification

- Verify and reject a business with a reason.
- Repeating with a stale revision returns the refresh message (`40001`).
- The badge reflects the latest decision; the audit log shows both.

### 6.9 Listings & moderation

- Hide a listing with a reason; the row shows **Hidden**.
- With enforcement **off**, open the public marketplace in a separate window:
  the listing is still visible (recording only).
- As the owner, turn enforcement **on** in Settings, reload the public page: the
  listing disappears. Restore it and confirm it reappears.
- Turn enforcement **off** again before finishing staging work.
- A stale moderation revision returns the refresh message.

### 6.10 Categories

- Create, edit and archive a category.
- `categories_version` increments in Settings/Overview.
- The public catalogue is unchanged (static fallback).
- Duplicate or malformed slugs are rejected by the server.

### 6.11 Reports & disputes

- Claim a report (handling note required), resolve or dismiss it with a reason.
- The state and assignee update; a review event and audit row are written.
- A stale revision returns the refresh message.

### 6.12 Support inbox

- Open a ticket and read the thread.
- Add an internal note and a requester-visible reply; they render with different
  badges.
- Change status and assignment.
- **Excerpt:** requires `support.excerpt.read`, a reason of 10–500 characters and
  a conversation that belongs to the ticket requester. A conversation with any
  other account is denied. The excerpt is limited to the 20 most recent messages,
  stored and audited.
- As a role without the excerpt capability, the button is absent and a forged call
  fails.
- Turn support **off** in Settings: reads still work; reply/status/assign/excerpt
  fail with the disabled message.

### 6.13 Advertising & promotions

- Approve and reject a pending request with a reason.
- With promotions **off**, decisions fail with the disabled message.
- Nothing creates a live paid placement or charges a card.

### 6.14 Finance ledger

- With finance **off**, credit/refund actions fail with the disabled message.
- As the owner, turn finance **on**. Record a credit and a refund.
- Reusing the same idempotency key returns a duplicate success and does not add a
  second row.
- An amount above the low-risk limit fails for a non-owner; the owner succeeds.
- Ledger rows cannot be updated or deleted (append-only trigger).
- Turn finance **off** again before finishing staging work.

### 6.15 Subscriptions

- Approve and reject a pending request while finance is on.
- With finance **off**, decisions fail.
- Approval records a decision only; it does not begin billing.

### 6.16 Staff & roles

- Grant a non-owner role to a confirmed account; the new member must enrol MFA.
- Change the role and toggle enabled; revisions increment.
- Revoke access; the member's next `/control` visit is denied.
- The owner row cannot be changed or revoked here (use owner transfer/recovery).
- An unconfirmed account is rejected.
- As an administrator, owner transfer is not offered.

### 6.17 Platform settings

- As the owner, toggle support/promotions, then enforcement/finance with a reason.
- As a non-owner with `settings.write`, the enforcement/finance switches are
  disabled and a forged call fails with the owner-only message.
- Change the low-risk limit and export row limit; invalid amounts are rejected.
- A stale settings revision returns the refresh message.
- Every change is audited.

### 6.18 Security & audit

- Search by action, summary or actor UUID.
- Export 30 days as a role with `audit.export`; the JSON downloads and the export
  itself creates an audit row.
- A role without `audit.export` sees the notice and a forged call fails.
- No client can update or delete an audit row.

---

## 7. Owner recovery rehearsal (optional, staging only)

Do not run this against the real owner until the runbook is approved for use.

1. Create a second confirmed staging account.
2. Run `supabase/staging/047_control_centre_owner_recovery_TEMPLATE.sql` with the
   current owner and the replacement UUID, and a real reason string.
3. Expected: old owner becomes a disabled administrator; replacement is the only
   enabled owner; one `owner.recovery` audit row exists.
4. Sign in as the replacement, complete TOTP, confirm the shell.
5. Transfer ownership back with `admin_transfer_owner` (owner + aal2 + typed
   confirmation) if the rehearsal should leave the original owner in place.
6. Confirm the audit log contains both events and no duplicate owner row.

If the rehearsal is not needed, record that decision and rely on the verification
queries plus the guard-trigger tests.

---

## 8. Rollback

Staging rollback has three levels.

### 8.1 Safe rollback (keep audit history)

Phase 1:

```sql
revoke execute on function public.admin_transfer_owner(uuid,text,text) from authenticated;
revoke execute on function public.admin_session() from authenticated;
revoke execute on function public.admin_access_state() from authenticated;
update public.marketplace_admin_memberships set enabled = false where role <> 'owner';
```

Phase 2+ operations (keep the tables and audit history, remove client access):

```sql
revoke execute on function public.admin_query(text,text,integer,integer) from authenticated;
revoke execute on function public.admin_support_thread(uuid) from authenticated;
revoke execute on function public.admin_contact_reveal(uuid,text) from authenticated;
revoke execute on function public.admin_audit_export(timestamptz,timestamptz,integer) from authenticated;
revoke execute on function public.admin_command(text,jsonb) from authenticated;
```

The client then fails closed. Tables and audit rows remain available for review.
The owner row stays enabled because the guard forbids disabling the last owner;
with the RPC grants revoked, the owner cannot reach the Control Centre either.
Use the owner recovery path only if the owner row itself must change.

### 8.2 Operations-only cleanup (destroys operational records)

Use the rollback block at the bottom of
`048_control_centre_schema_STAGING_ONLY.sql`. It drops the 16 operations tables,
the helper functions and the listing policy, and leaves the Phase 1 foundation
and its audit history in place.

### 8.3 Full staging cleanup (destroys all admin history)

Only when the staging data is disposable and an operator has confirmed no audit
history is needed. Run 8.2, then use the rollback block at the bottom of
`047_control_centre_phase1_STAGING_ONLY.sql`.

Never run any rollback against production.

---

## 9. Evidence to capture

- Preflight output (no emails/tokens).
- `COMMIT` confirmation for 047, 048, 049 and 050, and the owner-bootstrap
  `NOTICE`.
- Verification query output: enum, RLS, zero grants, function security, capability
  counts, owner state, triggers, defaults, seeds, restrictive listing policy.
- Browser results for anonymous, owner aal1, owner aal2, non-member, wrong
  capability, and each section above.
- Enforcement on/off public-listing check.
- Finance disabled/enabled and low-risk owner-threshold check.
- One redacted audit row per action family.
- Any deviation, with the exact error code.

---

## 10. Known blockers and exclusions

- This environment cannot execute the SQL: no Supabase CLI, no
  `SUPABASE_ACCESS_TOKEN`, no database password and no service-role key.
- The old staging project `eywamxtxxjysfdoxtvqx` is retired. The new project is
  **ZamMarket Staging** (`smikvwjgvuyiyxemsgzz`), reachable but empty. Apply the base
  chain (000/009/010/012/022/023) before 047–051; see section 11.
- This environment has no privileged SQL access (no CLI, token, DB password or
  service-role key). No migration has been executed. Provide a staging personal
  access token in `.env.staging.credentials.local` or run the files in the SQL Editor.
- 048–051 are **unapplied** and have only been statically reviewed; SQL syntax
  and behaviour must be confirmed in staging by the operator.
- Migration `043_message_reads_and_mutes_PENDING_APPROVAL.sql` remains separate
  and unapplied. It is not a Control Centre dependency.
- The held drafts 024/032/034/036/038 are not installed by this layer.
- No production migration, deployment or permission change is authorised by this
  runbook.
- No live payment is taken, no real refund is issued and no email/push delivery
  is performed by this build.
- The dynamic category catalogue is staged only; the public app keeps its static
  fallback until a later, explicit publishing step.
- The old `/admin` and `/admin-review` staging developer routes are unchanged.

---

## 11. Database access and apply order (26 November 2026)

### 11.1 Current staging identity

| Item | Value |
|---|---|
| Project | ZamMarket Staging |
| Ref | `smikvwjgvuyiyxemsgzz` |
| URL | `https://smikvwjgvuyiyxemsgzz.supabase.co/` |
| Key | publishable only (`sb_publishable_…`), no secret/service-role key |
| Production | `tznbkieczyxwpyhpxeui` — untouched |

The old ref `eywamxtxxjysfdoxtvqx` is retired; do not restore or reuse it.

Verified 26 November 2026: local identity/isolation checks pass, the origin, ref and
key all differ from production, DNS resolves, and `npm run check:staging:remote`
returns HTTP 200 from Auth settings and HTTP 404 for every marketplace table. The
404s mean the schema is empty, not that the connection failed.

### 11.2 Prerequisite: base marketplace schema

**Already applied on this project — verified read only on 28 November 2026.**

Evidence from the live database:

- `public.listings` (25 columns) and `public.likes` exist with the 009 columns
  (`status`, `available_from`, `sold_at`, `deleted_at`, `image_paths`,
  `photos_deleted_at`, `cleanup_token`, `cleanup_started_at`, `revision`), both
  check constraints, both indexes, the `marketplace_listings` view
  (`security_invoker=true`), the six 009 functions, both listing triggers, the
  four listing and five like policies, and the 009 grants (including the
  column-level insert grants).
- `storage.buckets` holds `listing-images` (public, no size limit), created
  `2026-11-26 06:41:49Z`. That row is inserted by 000, which dates the baseline.
- `supabase_migrations` does not exist, so nothing was recorded by the CLI; the
  files were run by hand in the SQL Editor.
- `marketplace_profiles`, `business_organisations` and every admin table were
  absent on 28 November, so nothing from 010 onward had run at that point.

**Base chain applied on 29 November 2026.** Read-only verification after the
run shows `marketplace_profiles`, `business_organisations`,
`business_service_entries`, `business_foundation_settings`,
`business_service_settings`, `business_branches`, `business_memberships`,
`stay_room_options` and `business_service_enquiry_drafts` present, the 012
conversations branch installed, and the `avatars`, `business-media` and
`business-service-media` buckets created. The Control Centre layer was then
applied on the same day: 047, the owner bootstrap, 048, 049, 050 and 051.
Read-only verification shows 16 operations tables with RLS, 12 categories,
3 plans, `enforcement_enabled=false`, `finance_enabled=false`, 0 anon-executable
operational RPCs, 5 authenticated-executable RPCs, and exactly one enabled,
MFA-required owner. `/control` is now available. Do not re-run 010, 012, 022,
023, 047, 048, 049 or 050; none is idempotent.

Do **not** re-run 000 or 009 on this project:

- `000` fails with `42P07 relation "listings" already exists`.
- `009` is not idempotent either: it repeats `CREATE TABLE public.conversations`
  and `ALTER TABLE ... ADD CONSTRAINT zammarket_status_check`.

The resume preflight below is retained for a project that still needs 010. This
project has already applied it, so the gate now reports
`010 already applied: resume at 022`. That is expected; it is not an instruction
to apply anything else.

There are two equivalent ways to run it:

- Standalone: `supabase/staging/000b_base_resume_PREFLIGHT_READ_ONLY.sql`.
- As the paste bundle `%TEMP%\opencode\zammarket-staging-apply\00_preflight.sql`
  (regenerate it with `%TEMP%\opencode\make-bundles.mjs` if it is stale).

The Supabase SQL Editor shows only the **last** result set. In the bundle that
is the block headed `STEP 0b - FINAL RESULT: base resume gate`, so read that
table and ignore any earlier result tabs. If the only table visible is
`phase1_flag / bootstrap_flag / recovery_flag`, the bundle is stale: regenerate
it and run it again. That table alone is not the preflight.

Expected final row while the base still needs 010:

| Column | Expected | Meaning |
|---|---|---|
| `status` | `READY - resume at 010` | human-readable verdict |
| `resume_at` | `010` | next file to apply |
| `resume_ready` | `true` | all gate checks pass |
| `base_objects_ok` | `true` | 000 + 009 objects are complete |
| `blocking_reasons` | `[]` | nothing blocking |
| `failed_checks` | `[]` | same list, explicit name |
| `phase1_flag` | `<unset>` | preflight did not set it |
| `bootstrap_flag` | `<unset>` | preflight did not set it |
| `recovery_flag` | `<unset>` | preflight did not set it |
| `checks` | all `true` | full 20-check map |

Interpretation:

- `resume_at = '000'` and `status = NOT READY - base missing`: the project is
  empty. Run 000 then 009, then re-run the preflight.
- `resume_at = 'blocked: base drift'`: at least one base object is missing or
  different. Read `failed_checks` and stop; do not apply 010.
- `resume_at = '010 already applied: resume at 022'`: 010 is already present.
  Skip 010 and continue at 012/022.
- Any `*_flag` other than `<unset>`: an approval flag was already set in this
  session. Do not apply anything until it is cleared in a new session.

The preflight is read only: it changes no objects, flags, or rows. It does not
set `zammarket.admin_phase1_approved`, `zammarket.admin_owner_bootstrap` or
`zammarket.admin_owner_recovery`.

On a genuinely empty project the order is still 000 then 009, followed by 010.
On this project 010, 012, 022 and 023 are already applied. Do not run them again.

The Control Centre was applied on 29 November 2026 in this order (record only;
do not run it again):

1. `047_control_centre_phase1_PREFLIGHT_READ_ONLY.sql` — expect the staging
   marker true and admin tables absent.
2. `047_control_centre_phase1_STAGING_ONLY.sql` with
   `set zammarket.admin_phase1_approved = 'yes';`
3. `047_control_centre_owner_bootstrap_TEMPLATE.sql` with the confirmed owner UUID.
4. `047_control_centre_phase1_VERIFY_READ_ONLY.sql`.
5. `set zammarket.admin_phase2_approved = 'yes';` then 048, 049, 050.
6. `051_control_centre_verify_READ_ONLY.sql`.

Stop on any error or object collision. Do not run the held drafts
024/032/034/036/038 or migration 043.

If a multi-migration paste returns no result set and the live state does not
change, the editor did not execute the whole file. Run the split files in the
same bundle folder instead, one at a time, pressing Ctrl+A before Run:

1. `01a_010_profiles.sql` — expect `profiles`, `guard_fn`, `avatars_bucket` true
2. `01b_012_guard_fix.sql` — expect `guard_fixed` true
3. `01c_022_business.sql` — expect `business_orgs`, `settings`, `business_media_bucket` true
4. `01d_023_stays.sql` — expect `service_entries`, `settings`, `service_media_bucket` true
5. `01e_state_check.sql` — read only; expect the first five columns true and
   `admin_memberships` / `admin_settings` false

Each split file ends with a one-row check, so a visible row confirms the DDL in
that file committed. A DDL-only file that shows “no rows returned” is not proof
of success; the following check row is.

### 11.3 Control Centre apply order

Create the staging test owner after step 3 above (so the profile trigger fires), in
**Authentication → Users → Add user** with **Auto Confirm**. Copy its UUID.

1. `047_control_centre_phase1_PREFLIGHT_READ_ONLY.sql` — expect the foundation absent.
2. `047_control_centre_phase1_STAGING_ONLY.sql`.
3. `047_control_centre_owner_bootstrap_TEMPLATE.sql` — replace the zero UUID with the
   confirmed test-owner UUID, then run the whole file in one session.
4. `047_control_centre_phase1_VERIFY_READ_ONLY.sql`.
5. `SET zammarket.admin_phase2_approved = 'yes';`
6. `048_control_centre_schema_STAGING_ONLY.sql`.
7. `049_control_centre_queries_STAGING_ONLY.sql`.
8. `050_control_centre_commands_STAGING_ONLY.sql`.
9. `051_control_centre_verify_READ_ONLY.sql`.

### 11.4 Privileged access (local file, never chat)

The five-variable parser in `src/lib/stagingConfiguration.js` rejects unknown names,
so do not add credentials to `.env.staging.local`. Use the separate ignored file
`.env.staging.credentials.local`:

```text
SUPABASE_ACCESS_TOKEN=sbp_...
```

With a token an operator can confirm the project and run each file through the
Management API:

- `GET https://api.supabase.com/v1/projects`
- `POST https://api.supabase.com/v1/projects/smikvwjgvuyiyxemsgzz/database/query`
  with body `{"query":"<file contents>"}`.

Never print, log, commit or paste the token or the service-role key. The token must
carry database write permission (`database:write` /
`database_migrations_write`). A read-only token still confirms the project and runs
`select` statements, but it fails on DDL with
`25006 cannot execute CREATE TABLE in a read-only transaction` (the query endpoint
runs as `supabase_read_only_user`), and
`POST /database/migrations` returns
`403 Missing required permission(s): database_migrations_write`.
Alternative: run the files yourself in the staging SQL Editor and record each
success.

### 11.5 Test owner and MFA

Put the confirmed test-owner email/password in
`.env.staging.credentials.local` as `ZAM_TEST_OWNER_EMAIL` /
`ZAM_TEST_OWNER_PASSWORD`. TOTP is enrolled in the browser during the test; the
secret is generated at runtime and must not be written into the repository.

### 11.6 Verification status

Completed locally: 201/201 tests, lint exit 0, production build, staging build,
anonymous `/control` redirect, staging/production separation, and the read-only Auth
probe.

Read-only staging evidence gathered on 29 November 2026:

- 000 and 009 were applied on 26 November; 010, 012, 022 and 023 were applied
  on 29 November. See 11.2 for the evidence and the objects now present.
- Before 010 was applied, `000b_base_resume_PREFLIGHT_READ_ONLY.sql` was run
  against the live project through the read-only API and returned
  `base_objects_ok = true`, `resume_ready = true`, `resume_at = '010'`,
  `status = 'READY - resume at 010'`, `blocking_reasons = []`,
  `failed_checks = []`, all three approval flags `<unset>`, and all 20 checks
  true. It now reports `010 already applied`, which is expected.
- The regenerated `00_preflight.sql` bundle ends with that summary as its last
  row-returning statement, verified in PGlite on both the real base state
  (`resume_at = 010`) and an empty project (`resume_at = 000`, status
  `NOT READY`). The SQL Editor therefore displays the summary, not the old
  three-flag table.
- `scripts/validate-staging-resume.mjs` rebuilds the base in PGlite, reproduces
  both `42P07 relation "listings" already exists` (000) and the 009 duplicate
  errors, then runs 000b, applies 010, 012, 022, 023, 047, the owner bootstrap,
  048, 049 and 050, runs the 047/051 verification SQL, and asserts the 16 tables, 16
  RLS flags, 12 categories, 3 plans, fail-closed flags, 0 anon execute, 5
  authenticated execute, preserved 009 objects and 0 profiles/business rows.
- The regenerated `01_base.sql` paste bundle starts with a fail-fast guard,
  verified in three PGlite states: empty project aborts before DDL, base present
  with 010 absent applies cleanly, and 010 already applied aborts without
  changing anything.
- 047, the owner bootstrap, 048, 049, 050 and 051 were applied on 29 November
  2026. Read-only verification shows 16 operations tables with RLS, 12
  categories, 3 plans, both flags false, 0 anon-executable operational RPCs,
  5 authenticated-executable RPCs, and one enabled MFA-required owner.

Not yet possible: MFA/AAL2 enrolment, capability and revision tests through the
browser, and the authenticated browser matrix. These require a browser session
signed in as the owner.

### 11.7 App-side staging behaviour added for sign-in

- `/control` skips the marketplace profile gate for verified accounts. The route
  still authorises server-side through `admin_session()`; only the public profile
  requirement is bypassed.
- The sign-in screens keep the six-digit code field. The project currently emails
  `{{ .ConfirmationURL }}` links because the "Confirm signup", "Magic Link" and
  "Reset password" templates contain no `{{ .Token }}`, and `mailer_otp_length`
  is 8 while the form accepts exactly 6 digits. Until both settings change under
  Authentication, the emailed link is the working path; the code field remains
  for when the templates include a token.
- The project's Site URL is `http://localhost:3000`. Use that origin
  consistently: `localhost` and `127.0.0.1` keep separate browser sessions.

Stop and report at the first deviation. No production migration, deploy or
permission change is part of this runbook.

### 11.8 Coordination spine 052 (staging only)

Purpose: make three Control Centre decisions take effect in the marketplace and
freeze agreed subscription prices.

Files:

- `supabase/staging/052_coordination_spine_PREFLIGHT_READ_ONLY.sql`
- `supabase/staging/052_coordination_spine_STAGING_ONLY.sql`
- `supabase/staging/052_coordination_spine_VERIFY_READ_ONLY.sql`
- `ALL_IN_ONE_052.sql` (preflight + apply + verify in one paste)

Prerequisites: 047, the owner bootstrap, 048, 049, 050 and 051 are applied and
051 verification is clean.

Apply, option A (recommended, one paste):

1. Open the staging project `smikvwjgvuyiyxemsgzz` SQL Editor.
2. Paste the whole of `ALL_IN_ONE_052.sql` and run once.
3. Confirm the final notice is `OK: coordination spine guarantees hold`.
4. Keep the result rows; they are the evidence for the run.

Apply, option B (separate files):

1. Run `052_coordination_spine_PREFLIGHT_READ_ONLY.sql`. Stop if any
   `*_exists` value in section 3 is true, or if the approval flag is not
   `<unset>`.
2. Run the migration with the approval flag in the same session:
   `set zammarket.coordination_052_approved = 'yes';`
   then the whole of `052_coordination_spine_STAGING_ONLY.sql`.
3. Run `052_coordination_spine_VERIFY_READ_ONLY.sql`.

What 052 changes:

- `marketplace_account_state()` returns the signed-in user's own restriction,
  reason, expiry and appeal reference.
- `account_restricted()` and `account_suspended()` read the live restriction.
- BEFORE INSERT guards block new listings, messages, conversations and business
  profiles for restricted accounts.
- A restrictive listings policy hides a suspended seller's listings from the
  public while keeping them visible to the seller.
- `business_organisations.verification_state` mirrors the reviewed decision in
  `marketplace_business_verifications`; `public_business_profiles` and
  `marketplace_business_verified(user)` expose the state.
- `marketplace_subscription_requests` freezes `plan_label_snapshot` and
  `monthly_minor_snapshot`, so a catalogue price edit never re-prices an
  existing request.

What 052 deliberately does not do:

- It does not set `enforcement_enabled = true`. Listing moderation remains a
  separate owner decision after a dry-run list of affected listings.
- It does not create notification, advertising or payment tables. Those are
  later migrations with their own approvals.
- It does not delete categories, listings, businesses or audit history.

App behaviour after 052:

- A restricted or suspended user sees a banner with the reason and an appeal
  link to Safety & support.
- A verified business shows a "Verified business" chip on its public seller
  profile; an unverified account never does.
- The owner sees the business verification state in the Business workspace.

Rollback: the migration file ends with a commented rollback block. It is
destructive for the new columns only; audit history is untouched.

Local proof (no Supabase connection):

```
npm run test:coordination
```

This applies 000 through 052 in PGlite and asserts the four behaviours above.

### 11.9 Support + notifications 053 (staging only)

Purpose: give users a report/support intake path, make support threads readable by
the requester, and deliver every Control Centre decision as a notification.

Files:

- `supabase/staging/053_support_notifications_PREFLIGHT_READ_ONLY.sql`
- `supabase/staging/053_support_notifications_STAGING_ONLY.sql`
- `supabase/staging/053_support_notifications_VERIFY_READ_ONLY.sql`
- `ALL_IN_ONE_053.sql` (preflight + apply + verify, after 052)
- `ALL_IN_ONE_052_053.sql` (both bundles in one paste, when 052 is not yet applied)

Prerequisites: 047–051 applied and verified, and 052 applied and verified.

Apply, option A (recommended, one paste after 052):

1. Open the staging project `smikvwjgvuyiyxemsgzz` SQL Editor.
2. Paste the whole of `ALL_IN_ONE_053.sql` and run once.
3. Confirm the final notice is
   `OK: support intake and notification guarantees hold`.
4. Keep the result rows; they are the evidence for the run.

Apply, option B (both 052 and 053 still pending):

1. Paste the whole of `ALL_IN_ONE_052_053.sql` and run once.
2. Confirm the same final 053 notice.
3. If 052 is already applied, use option A instead; the 052 guard stops a repeat.

Apply, option C (separate files):

1. Run `053_support_notifications_PREFLIGHT_READ_ONLY.sql`. Stop if any 053
   object exists or the approval flag is not `<unset>`.
2. Run the migration with the approval flag in the same session:
   `set zammarket.support_053_approved = 'yes';`
   then the whole of `053_support_notifications_STAGING_ONLY.sql`.
3. Run `053_support_notifications_VERIFY_READ_ONLY.sql`.

What 053 changes:

- `marketplace_notifications` is created with recipient-only RLS; a user can
  read and mark read only their own rows.
- `prepare_safety_submission` maps `business_verification` to `business`,
  resolves the target owner, rate-limits intake and returns the existing id for
  a duplicate open report. `my_safety_requests` returns only the caller's rows.
- `support_open`, `support_my_tickets`, `support_thread`, `support_reply` and
  `support_close` give the requester a private intake and thread.
- Requester-visible support events are readable by the requester; internal notes
  are not. A closed request rejects new replies.
- Triggers notify on restrictions and lifting, verification decisions, listing
  moderation decisions, subscription decisions, finance entries, support
  replies/status changes and report outcomes.
- Staff holding `support.read` or `reports.read` receive the corresponding new
  work item as a notification.

What 053 deliberately does not do:

- It does not set `enforcement_enabled = true`, `finance_enabled = true` or
  `publish_profiles = true`.
- It does not delete or rewrite any report, ticket, listing or audit row.
- It does not expose internal support notes or another user's records.

App behaviour after 053:

- The Safety page now has a report status list, a support request form, the
  requester's ticket list and a reply/close thread.
- Notifications is a single inbox backed by `marketplace_notifications`, with a
  button that opens the page responsible for the update.
- Marking a notification read updates only the caller's `read_at`.

Rollback: the migration file ends with a commented rollback block. It is
destructive for notifications and intake objects only; audit history is
untouched.

Local proof (no Supabase connection):

```
npm run test:support
npm run test:bundles
```

`test:support` applies 000 through 053 in PGlite and asserts 27 behaviours.
`test:bundles` proves the one-paste bundles execute end to end.

### 11.10 Business publication 054 (staging only)

Purpose: close the last gap between approving a shop or workplace and it being
visible to customers. Verification records a decision; publication is a second,
explicit, audited step controlled by the owner.

Files:

- `supabase/staging/054_business_publication_PREFLIGHT_READ_ONLY.sql`
- `supabase/staging/054_business_publication_STAGING_ONLY.sql`
- `supabase/staging/054_business_publication_VERIFY_READ_ONLY.sql`
- `ALL_IN_ONE_054.sql` (preflight + apply + verify, after 052 and 053)

Prerequisites: 047 to 053 applied and verified.

Apply (recommended, one paste):

1. Open the staging project `smikvwjgvuyiyxemsgzz` SQL Editor.
2. Paste the whole of `ALL_IN_ONE_054.sql` and run once.
3. Confirm the final notice is `OK: business publication guarantees hold`.
4. Keep the result rows. `public_directory_on` stays `false`; that is correct.

What 054 changes:

- `admin_business_publish(payload)` publishes or withdraws one business. A
  business must already be `verification_state = 'verified'`; publishing writes
  an audit row and never edits the verification record itself.
- `admin_business_channel(payload)` is the owner-only master switch for
  `business_foundation_settings.publish_profiles`; administrators and other roles
  cannot use it. Both state changes are audit-logged with a reason.
- `admin_business_channel_state()` reports the switch and counts for the Control
  Centre header.
- The business list now includes `status`, so the Control Centre can show
  Published / Not public / Hidden without a second query.
- `public_business_profiles` additionally requires `verification_state = 'verified'`
  and an unsuspended owner. A rejected verification or suspension hides the
  business without deleting it.
- `account_suspended()` now returns `false` rather than `NULL` when no
  restriction applies. The 052 restrictive listings policy wrote
  `NOT account_suspended(...)`; with `NULL` that expression hid listings from
  anonymous readers. 054 corrects the helper in place.

What 054 deliberately does not do:

- It does not turn the public directory on. That stays a separate owner action.
- It does not publish anything automatically when a business is created or
  verified.
- It does not delete a business, verification, audit row or listing when it is
  withdrawn.
- It does not change subscription pricing or payment records.

App behaviour after 054:

- Control Centre, Businesses shows a **Public directory** panel. The owner can
  switch it on or off with a recorded reason.
- A verified business has a **Publish** button; a published business has
  **Withdraw**. The table shows whether each row is public.
- `/shops` and the business chips on listings only include businesses that are
  verified, published and not suspended.

Local proof (no Supabase connection):

```
npm run test:bundles
```

The bundle validator applies 052, 053 and 054 in PGlite and asserts that an
unverified business cannot be published, that the directory defaults to off,
that publishing makes exactly one business visible, that withdrawal hides it,
and that each step is audited.

### 11.11 Community modules 055 (staging only)

Purpose: make Events, Jobs, Services and Learning real. The screens existed but
their tables had never reached staging, so those four categories said “Not open
yet”. 055 installs the module store the app was already written against.

Files:

- `supabase/staging/055_community_modules_PREFLIGHT_READ_ONLY.sql`
- `supabase/staging/055_community_modules_STAGING_ONLY.sql`
- `supabase/staging/055_community_modules_VERIFY_READ_ONLY.sql`
- `ALL_IN_ONE_055.sql` (preflight + apply + verify, after 052 and 053)

Prerequisites: 052 and 053 applied and verified. 054 is independent.

Apply (recommended, one paste):

1. Open the staging project `smikvwjgvuyiyxemsgzz` SQL Editor.
2. Paste the whole of `ALL_IN_ONE_055.sql` and run once.
3. Confirm the final notice is `OK: community module guarantees hold`.
4. Keep the result rows: three tables with RLS, at least nine module policies,
   six media policies, a private `marketplace-media` bucket and `version: 2`.

What 055 changes:

- `community_entries` stores events, jobs, services and learning listings with
  draft, published and closed states. Only published entries are public.
- `seller_shops` gives the seller profile screen its storefront record.
- `module_enquiries` keeps each question private to its sender and recipient,
  rate-limits new enquiries to five per minute and routes replies to the owner.
- A trigger checks profile completeness, ownership, restriction state and photo
  ownership on every write. A restricted account can close its own listing but
  cannot post, reply or send a new enquiry.
- Enquiries and replies raise notifications through the existing 053 fan-out,
  so they appear in `/notifications` and `/enquiries`.
- `stage3_capabilities()` returns version 2, which switches the app from
  “preview mode” to live posting without any client change.
- The private `marketplace-media` bucket holds up to 5 MB JPEG/PNG/WebP photos;
  readers of a published listing can fetch them, nobody can overwrite or delete
  them through the client.

What 055 deliberately does not do:

- It does not publish anything by itself. The owner chooses “Publish publicly”.
- It does not enable payments, advertising or commerce stock/ordering.
- It does not alter existing listings, conversations, business or support data.

Local proof (no Supabase connection):

```
npm run test:bundles
```

The validator applies 052, 053 and 055 in PGlite, then asserts that a complete,
verified member can publish a module listing, that anonymous readers see only
the published row, that an enquiry is routed to the owner with one notification,
that a reply notifies the sender, that a restricted account is blocked, and that
closing a listing hides it without deleting it.

### 11.12 Message receipts and alert muting 056 (staging only)

Purpose: stop the Messages screen from calling objects that were never created
on staging. Every inbox load logged 404s for the mute tables and a 400 for the
missing `read_at` column, so read receipts and the mute switches could not work.

Files:

- `supabase/staging/056_message_receipts_PREFLIGHT_READ_ONLY.sql`
- `supabase/staging/056_message_receipts_STAGING_ONLY.sql`
- `supabase/staging/056_message_receipts_VERIFY_READ_ONLY.sql`
- `ALL_IN_ONE_056.sql` (preflight + apply + verify, after 052 and 053)

Prerequisites: 052 and 053 applied and verified. 054 and 055 are independent.

Apply (recommended, one paste):

1. Open the staging project `smikvwjgvuyiyxemsgzz` SQL Editor.
2. Paste the whole of `ALL_IN_ONE_056.sql` and run once.
3. Confirm the final notice is
   `OK: message receipt and alert guarantees hold`.
4. Keep the result rows: `read_receipt_column`, `read_function` and
   `member_can_mark_read` true; `mute_tables_with_rls = 2`; `mute_policies = 2`;
   `unread_indexes = 2`; `anon_can_mark_read` false.

What 056 changes:

- `messages.read_at` records when the recipient opened a message.
- `mark_conversation_read(conversation, through)` marks only the other party's
  messages, only for a participant, and never marks a message newer than the
  cutoff the client passes.
- `message_notification_settings` stores one mute per conversation.
- `message_notification_preferences` stores the master message-alert switch.
- Both mute tables are row-level secured and readable only by their owner.
- `updated_at` is maintained by trigger on both tables.

What 056 deliberately does not do:

- It does not edit or delete message bodies, conversations or membership.
- It does not suppress messages, only the alert.
- It does not enable payments, advertising or commerce ordering.

### 11.13 One paste for 054 + 055 + 056

If the three changes are being applied in one sitting, run
`ALL_IN_ONE_054_055_056.sql` instead of the three separate bundles. It contains
each preflight, apply and verification step in order, and ends with
`OK: message receipt and alert guarantees hold`. The public business directory
still starts off, module listings stay private until their owner publishes them,
and no payment feature is enabled.

Local proof for all bundles:

```
npm run test:bundles
```

The validator applies each bundle independently and the combined bundles in
PGlite, then asserts publication gating, private module enquiries with
notifications, restricted-account blocking, recipient-only read receipts,
owner-only mutes and that the combined paste leaves the public directory off.

### 11.14 Owner-only access 058 (staging only)

Status 10 December 2026: **prepared and locally proven, not yet applied**. The
staging access token saved in this environment returns `401`, so the migration has
not been run on the staging project.

Local proof: `npm run test:bundles` applies 047-050 and the owner bootstrap to a
disposable PGlite database, applies 058, and asserts that a full-capability
administrator at AAL2 is refused with no capabilities, the owner at AAL2 is
authorised, the owner at AAL1 is held at the MFA gate, anonymous callers cannot
execute `admin_session()`, and the staff tables and capability matrix survive.
That test passes; it does not replace the staging application and runtime checks.

`058_control_centre_owner_only_STAGING_ONLY.sql` keeps every staff role table for
future use but changes authorisation so only the enabled owner at AAL2 is allowed.
It replaces `admin_has()` and `admin_access_state()`; every `admin_query`,
`admin_command` and `admin_session` path already calls them, so reads and writes
are gated together. It drops no table and copies no data.

Run order:

1. Confirm 047-050 and 054 are applied and `051` verified.
2. In the staging SQL Editor, set the approval flag:
   `set zammarket.admin_owner_only_approved = 'yes';`
3. Run the whole of `058_control_centre_owner_only_STAGING_ONLY.sql` as one
   transaction.
4. Run `058_control_centre_owner_only_VERIFY_READ_ONLY.sql`. Expect both
   functions `SECURITY DEFINER` with an empty `search_path`, `admin_has` containing
   `m.role = 'owner'`, `admin_access_state` authorised only for an enabled owner at
   AAL2, and zero client grants on the admin tables.
5. Runtime checks: anonymous is sent to sign-in; a non-owner staff account is
   refused even if its capabilities exist; the owner is asked for TOTP and then
   enters; `/admin` and `/admin-review` rewrite to `/control`.

Rollback: re-apply the `admin_has()` and `admin_access_state()` definitions from
`047`. No table data changes.

Hidden sections: the sidebar no longer routes Advertising & promotions or
Subscriptions, and the Overview labels them, with Analytics, as "Not yet
available". Deferred until their backends exist.
