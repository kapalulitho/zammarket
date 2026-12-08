# ZamNexus Control Centre — approved plan and implementation record

Status: **all phases implemented locally; staging SQL not yet applied** (22 November
2026; operations layer added 24 November 2026; new staging project 26 November 2026).
No production migration has been created or applied, no production data or permission
has been changed, and production administration remains disabled. The staging SQL
lives in `supabase/staging/` (047–051) and must be run by an operator in the staging
Supabase SQL Editor. The active staging project is **ZamMarket Staging**
(`smikvwjgvuyiyxemsgzz`); it is empty, so the base chain
(000/009/010/012/022/023) must be applied before 047–051. Migration
`043_message_reads_and_mutes_PENDING_APPROVAL.sql` is a separate piece of work: it
remains unapplied and is **not** a Control Centre dependency.

Last inspected: 26 November 2026, against the working tree.

## Implementation snapshot (26 November 2026)

- `047`: role/membership/capability/audit foundation, owner guards, MFA session RPCs.
- `048`: self-contained operations schema — settings, categories, reports, business
  verification, restrictions/notes, support tickets/events/excerpts, plan catalogue,
  subscription requests, promotion reviews, finance ledger, commissions, listing
  moderation; RLS, revokes, append-only triggers and the restrictive listing policy.
- `049`: `admin_query` section dispatcher plus support thread, contact reveal and
  audit export.
- `050`: `admin_command` dispatcher for every mutation, with capability, `aal2`,
  revision, feature-flag, owner-threshold and audit enforcement.
- `051`: read-only post-apply verification.
- Client: all 13 sections implemented, lazy-loaded `/control` shell, MFA gate,
  capability-aware navigation and action hiding.
- Tests: 201 passing (including Control Centre helpers and SQL guard assertions);
  `oxlint` clean on the new source (only pre-existing `src/App.jsx` warnings);
  production build succeeds with a 72 kB `ControlCentre` chunk (17.4 kB gzip).

Still pending: the SQL is **unapplied and statically reviewed only**; live MFA/section
testing requires a privileged staging operator. The new staging project
(`smikvwjgvuyiyxemsgzz`) is reachable but empty — Auth settings return HTTP 200 and
every marketplace table returns HTTP 404. Apply the base chain, then 047–051, as set
out in `docs/CONTROL_CENTRE_PHASE1_STAGING_RUNBOOK.md`.

---

## 0. Approved decisions (22 November 2026)

These decisions are binding for the programme and replace the open questions that
were listed in the first proposal.

1. **Route.** `/control` is the dedicated administration route, inside the
   existing React application but with its own protected layout. A separate
   subdomain may be considered later; it is not part of Phase 1.
2. **First owner.** The first OWNER is created once by a controlled, documented,
   SQL-only bootstrap run by the project owner with privileged database access.
   There is no public owner registration, no self-promotion endpoint and no
   client-side role assignment. A secure recovery procedure is documented in
   §7.2.
3. **MFA.** MFA (TOTP) is mandatory for **every** administrative role: OWNER,
   ADMINISTRATOR, MODERATOR, SUPPORT and FINANCE. `aal2` is required for all
   Control Centre RPCs in Phase 1 and for every sensitive operation thereafter.
   MFA enrolment and verification must be implemented and tested before any
   administrative operation is enabled.
4. **Support access.** SUPPORT must not have unrestricted access to private
   conversations. A conversation excerpt may be attached to a case only with the
   `support.excerpt.read` capability, a recorded reason and an audit entry. There
   is no general conversation browser, no message search and no bulk export.
5. **Roles.** The five roles and the capability matrix in §4 are approved. OWNER
   retains ultimate authority. ADMINISTRATOR does not automatically receive
   unrestricted access; capabilities are granted explicitly and can be reduced by
   the owner.
6. **Architecture.** `SECURITY DEFINER` RPCs, capability checks, transactional
   mutations, owner protections and append-only audit logging are approved.
   Audit rows are append-only for normal application roles through both grants and
   a trigger. Direct client access to administrative tables is not granted.
7. **Phases.** The seven-phase sequence in §10 is approved. Every phase is
   staging-first, preserves existing systems and is not promoted to production
   without explicit approval.
8. **Migration 043.** `043_message_reads_and_mutes_PENDING_APPROVAL.sql` stays
   separate from the Control Centre. It must not be applied as part of this
   project and is not listed as a dependency of any phase.

Production remains untouched until a later, separately approved launch phase.

---

## 1. What exists today

### 1.1 Client

| Surface | Route / file | What it really does | Availability |
|---|---|---|---|
| Administration foundation | `/admin` → `src/components/AdminFoundation.jsx` | Calls `marketplace_admin_overview()` and shows three totals (listings, safety requests, pending safety). | Staging mode only. Production shows “Administration is not open on this connection”. |
| Moderation & verification queue | `/admin-review` → `src/components/AdminReviewOperations.jsx` | Calls `admin_review_queue()`; starts/closes cases and records verification decisions. | Staging mode only; the RPC does not exist in production. |
| Revenue review | `RevenueOperations.jsx` (admin toggle) | Reads subscription/promotion requests when `revenue_capabilities().admin_review` is true. | Staging mode only; RPC and tables absent. |
| Trust & safety intake | `/safety` → `SafetyWorkspace.jsx` | Keeps **unsent drafts on the device**. No report is submitted. | Local only. |
| Notifications | `/notifications` → `NotificationInbox.jsx` | Loads user notifications when capability tables exist. | Production shows “Not open yet”. |
| Business tools | `/business` | “Administration access requirements” link appears only when `VITE_ZAMMARKET_ENV=staging`. | Developer-only. |

There is **no admin link in public navigation**. `desktopNavigation` and
`moreNavigation` contain only Home, Explore, Messages, My Activity, Account and
the personal tools. `/admin` is not a public route (`publicPath()` excludes it),
but route hiding is not treated as security anywhere in this proposal.

At the time of the original inspection there was **no MFA/TOTP enrolment UI**
and no `aal2` handling in the client. Phase 1 now adds TOTP enrolment,
verification and an `aal2` gate at `/control`; the live staging test is still
pending because the staging SQL has not been executed. The held 032 draft already
requires `aal2` for admin operations.

### 1.2 Live production database

Verified by probing PostgREST with the publishable key: an existing table returns
`401` (RLS/grant) or `200`; a missing table returns `404 PGRST205`.

**Present:** `auth.users`, `marketplace_profiles`, `listings`, `listing_stock`,
`conversations`, `messages`, `likes`, `seller_reviews`, `promotion_drafts`,
`marketplace_trade_receipts`.

**Absent:** `business_organisations`, `business_memberships`, `business_branches`,
`seller_shops`, `community_entries`, `property_listings`, `specialist_listings`,
`business_service_entries`, `food_restaurants`, `module_enquiries`,
`marketplace_safety_requests`, `marketplace_admin_memberships`,
`marketplace_review_cases`, `marketplace_review_events`,
`marketplace_business_verifications`, `marketplace_plan_catalogue`,
`marketplace_subscription_requests`, `marketplace_promotion_reviews`,
`marketplace_revenue_events`, `marketplace_commission_entries`,
`marketplace_notifications`, `marketplace_operational_notifications`,
message mute tables, orders/shop order tables.

**RPCs present:** `zammarket_features`, `stage3_commerce_capabilities`,
`public_seller_profile`, `manage_listing`, `start_conversation`,
`marketplace_verified_user`, `marketplace_complete_member`.

**RPCs absent:** `stage3_capabilities`, every `admin_*`/`moderation_*`/`revenue_*`
function, and all `business_*` functions.

### 1.3 Existing security model (worth preserving)

- Identity is Supabase Auth only; no separate login or client role flag.
- `marketplace_profiles` is owner-readable only; other people’s identity comes
  from the definer `public_seller_profile(uuid)`.
- Listings: public read of non-deleted rows, owner-only writes, a guard trigger
  that forces `user_id`/`seller_id` and stamps `seller_name`.
- Conversations/messages: participant-only RLS; sender must equal `auth.uid()`.
- Admin drafts already use the right pattern: no client grants on admin tables,
  membership checked inside a `SECURITY DEFINER` function with an empty
  `search_path`, `GRANT EXECUTE` to `authenticated` only.
- 032 adds revision checks, an append-only review-event table, and an
  “independent review” rule (an admin cannot verify their own business).
- 038 adds server-enforced suppression, owner-visible-but-not-public records,
  and a global enforcement gate that ships `false`.

### 1.4 Migration reality

- `001`, `009`, `010`, `012` form the live base (profiles/listings/chat).
- `022`/`023` were applied only to the retired staging project; they are **not yet
  applied** to the current ZamMarket Staging project (`smikvwjgvuyiyxemsgzz`).
- `024` (safety), `025` (admin foundation), `032` (admin review), `034`
  (revenue), `038` (enforcement) and `043` (read receipts) are **HOLD/PENDING**
  drafts, not live.
- `032` depends on `022`+`024`+`025`; `034` depends on `014_v2`+`022`+`032`;
  `038` depends on most vertical tables plus `037`. None of those vertical
  tables exist in production.

Consequence: a real Control Centre cannot be built purely in the client. The
backend foundation has to be approved and applied first.

---

## 2. Implemented vs missing

| Capability | State | Evidence |
|---|---|---|
| Hidden `/admin` shell | Partly | `AdminFoundation.jsx`, staging-only, three counts |
| Moderation queue UI | Partly | `AdminReviewOperations.jsx`, staging-only |
| Role-aware admin foundation | **Implemented locally, staging SQL pending** | `supabase/staging/047_control_centre_phase1_STAGING_ONLY.sql` |
| Role separation (5 roles) | **Implemented locally** | `admin_role` enum + capability matrix |
| Admin audit log | **Implemented locally** | append-only `marketplace_admin_audit_log` + trigger |
| Owner supremacy / last-owner protection | **Implemented locally** | unique owner index + membership guard + `admin_transfer_owner()` |
| MFA / step-up | **Implemented locally, live staging test pending** | TOTP gate in `ControlCentre.jsx`, `adminMfa.js`, `aal2` checks in SQL |
| `/control` separate protected shell | **Implemented locally** | lazy route, own layout/CSS, no public navigation |
| Operations schema (sections) | **Implemented locally, staging SQL pending** | `048_control_centre_schema_STAGING_ONLY.sql` |
| Read RPC dispatcher | **Implemented locally, staging SQL pending** | `049_control_centre_queries_STAGING_ONLY.sql` |
| Command RPC dispatcher | **Implemented locally, staging SQL pending** | `050_control_centre_commands_STAGING_ONLY.sql` |
| User management | **Implemented locally** | users section + restrictions/notes/contact reveal |
| Business registry & verification | **Implemented locally (staging table)** | businesses section + `marketplace_business_verifications` |
| Reports & disputes | **Implemented locally (staging table)** | reports section + `marketplace_safety_requests` |
| Listing enforcement | **Implemented locally, default off** | `marketplace_listing_moderation` + restrictive policy |
| Categories in DB | **Implemented locally (staging)** | `marketplace_admin_categories`; public app keeps static fallback |
| Ads & promotions review | **Implemented locally (staging table)** | `marketplace_promotion_reviews` |
| Finance/subscriptions | **Implemented locally, default off** | ledger + plan catalogue + subscription requests |
| Support tickets | **Implemented locally (staging table)** | tickets/events/case-scoped excerpts |
| Platform settings | **Implemented locally** | singleton `marketplace_admin_settings` with feature flags |
| Security & audit screens | **Implemented locally** | audit section + export RPC |

---

## 3. Design principles

1. **Separate surface.** The Control Centre is its own shell at `/control`,
   lazy-loaded, with its own layout and CSS. No link in the public header, footer,
   navigation menu or seller tools. `noindex` metadata and a `robots.txt` disallow
   are added as defence in depth, never as the boundary.
2. **Server is the authority.** Every read and write is authorised by RLS or a
   `SECURITY DEFINER` RPC that re-checks the caller. Hiding a button or a route
   changes nothing.
3. **Least privilege.** A role sees only its sections. Destructive or
   irreversible actions need an explicit capability, a reason note, and an audit
   entry.
4. **Owner supremacy.** Exactly one enabled OWNER exists. Nobody can remove,
   disable, demote or replace the owner through the portal. Ownership transfer is
   a separate, owner-initiated, MFA-protected action with a typed confirmation and
   an audit record.
5. **No shared logins.** Staff use their own verified account with MFA. No
   generic “admin” password.
6. **Minimise PII.** Contact details, private emails and message bodies are
   masked by default. Revealing them is a named capability with a reason and an
   audit entry.
7. **Reuse, don’t duplicate.** The held 024/025/032/034/038 drafts become the
   backend, revised for roles, instead of building a second moderation, revenue
   or verification system.

---

## 4. Roles and permissions

Roles: `OWNER`, `ADMINISTRATOR`, `MODERATOR`, `SUPPORT`, `FINANCE`.

Capability codes (v1 matrix lives in SQL, not in the browser):

`overview.read`, `users.read`, `users.contact.read`, `users.restrict`,
`businesses.read`, `businesses.verify`, `listings.read`, `listings.moderate`,
`categories.read`, `categories.write`, `promotions.read`, `promotions.review`,
`finance.read`, `finance.manage`, `reports.read`, `reports.resolve`,
`support.read`, `support.reply`, `support.excerpt.read`, `staff.read`,
`staff.manage`, `settings.read`, `settings.write`, `audit.read`, `audit.export`,
`owner.transfer`.

| Capability | OWNER | ADMINISTRATOR | MODERATOR | SUPPORT | FINANCE |
|---|---|---|---|---|---|
| Overview | ✓ | ✓ | ✓ | ✓ | ✓ |
| Users (masked) | ✓ | ✓ | ✓ | ✓ | ✓ |
| Reveal contact details | ✓ | ✓ | — | — | — |
| Warn / restrict / suspend user | ✓ | ✓ | ✓ (restrict only) | — | — |
| Businesses (read) | ✓ | ✓ | ✓ | ✓ | ✓ |
| Approve / reject / revoke verification | ✓ | ✓ (independent) | recommend only | — | — |
| Listings (read) | ✓ | ✓ | ✓ | ✓ | ✓ |
| Hide / restore / remove listing | ✓ | ✓ | ✓ | — | — |
| Categories (read) | ✓ | ✓ | ✓ | ✓ | ✓ |
| Create / edit / archive category | ✓ | ✓ | — | — | — |
| Promotions (read) | ✓ | ✓ | — | — | ✓ |
| Approve / reject promotion | ✓ | ✓ | — | — | ✓ |
| Finance (read) | ✓ | ✓ | — | — | ✓ |
| Refunds / credits / commission adjust | ✓ | — (owner approval) | — | — | ✓ (threshold) |
| Reports (read) | ✓ | ✓ | ✓ | ✓ | ✓ |
| Resolve report / enforcement | ✓ | ✓ | ✓ | triage only | — |
| Support tickets (read/reply) | ✓ | ✓ | — | ✓ | ✓ (billing only) |
| Case-scoped conversation excerpt | ✓ | ✓ (with reason) | — | ✓ (assigned case) | — |
| Staff (read) | ✓ | ✓ | — | — | — |
| Grant / revoke staff roles | ✓ | ✓ (below owner) | — | — | — |
| Platform settings (read) | ✓ | ✓ | — | — | — |
| Change settings | ✓ | ✓ (non-security) | — | — | — |
| Audit log (read / export) | ✓ | ✓ (read) | — | — | — |
| Transfer ownership | ✓ only | — | — | — | — |

Hard rules:

- The OWNER row cannot be edited or deleted by anyone else, including another
  OWNER-level RPC. Only `admin_transfer_owner()` may change it, and only when
  the caller is the current owner, has `aal2`, and supplies a typed confirmation.
- No one can change their own role, enable/disable themselves, or grant a role
  above their own.
- ADMINISTRATOR can manage staff **only if** the owner grants `staff.manage`
  (default: on for administrators, with an owner toggle).
- A MODERATOR cannot suspend an account outright; they propose it, an
  ADMINISTRATOR/OWNER confirms. Restricting a listing is within their remit.
- FINANCE cannot see moderation evidence or private messages; SUPPORT cannot
  see finance ledgers.
- The last enabled OWNER cannot be disabled, demoted or deleted.

---

## 5. Portal layout and navigation

```
/control
├── Overview                     overview.read
├── People
│   ├── Users                    users.read
│   └── Businesses & verification businesses.read
├── Marketplace
│   ├── Listings & services      listings.read
│   └── Categories               categories.read
├── Growth
│   ├── Advertising & promotions promotions.read
│   └── Finance & subscriptions  finance.read
├── Trust
│   ├── Reports & disputes       reports.read
│   └── Support inbox            support.read
└── Administration
    ├── Staff & roles            staff.read
    ├── Platform settings        settings.read
    └── Security & audit         audit.read
```

- Left sidebar with the grouped sections; items the caller cannot read are not
  rendered. The server still rejects them.
- Top bar: environment badge (`PRODUCTION` / `STAGING`), global search,
  MFA state, account menu, sign-out.
- Every list has server-side filter, search, sort and pagination (cursor or
  keyset), not “fetch 100 rows and filter in the browser”.
- Every action is a form with a reason note where the action affects a person,
  business, listing or money. Success is shown only after the RPC confirms.
- Unauthorised `/control` shows one generic “not available” screen, with no
  section names, counts or hints. Signed-out visitors are sent to normal sign-in
  and then back to `/control` only if authorised.

---

## 6. How each section works

### 6.1 Overview and platform analytics
KPIs: new signups (day/week/month), active/sold listings by category, open
reports, pending verifications, pending promotion/subscription requests,
messages sent, support backlog, moderation actions, revenue requests. Counts are
aggregate-only; no contact details. Date-range and environment filters. Data
comes from definer RPCs over existing tables plus the new admin views. No raw
message bodies or private emails leave the database.

### 6.2 User management
Search by username/shop name, filter by account type, join date, restriction
state. Profile summary shows public identity, account type, listing count, last
activity, open reports. Actions: warn, restrict, suspend, reinstate, require
profile review. Private email is hidden unless `users.contact.read` is used with
a reason (audited). Suspension is enforced by the existing 038-style actor gate,
not by deleting the auth user. Deleting an account is a separate, double-confirmed
retention action (not phase 1).

### 6.3 Business registration and verification
Queue of `business_organisations` with kind, owner, evidence references and
current state. Actions: request information, verify, reject, revoke. Verification
requires an independent reviewer and a reason note; the badge becomes visible
only through the public projection. Depends on applying a revised 022 + 024/032
(business tables and the verification case). Until those exist in production this
section cannot be honest — it will show “backend not open”, not fake data.

### 6.4 Product and service listing moderation
Unified queue across listings and vertical entries (events, jobs, learning,
property, services, stays/logistics, food) once those tables exist. Filters:
reported, newly posted, expiring, reported-again, category, owner. Actions:
request changes, hide, restore, extend, close. Every decision records report,
case revision, actor, note and expiry. Enforcement is server-side and reversible.
Bulk actions are limited and always previewed.

### 6.5 Category and service management
Today categories live in `src/lib/marketplaceCategories.js` and
`categoryInfo.js`. Proposal: a versioned `marketplace_categories` table
(slug, section, label, parent, sort, status, version) read by the client with a
static fallback. Admin actions create/edit/reorder/archive, with a publish step
and rollback. A category with live listings cannot be deleted, only archived;
slugs are immutable once used. This removes the need to ship code for every
taxonomy change.

### 6.6 Advertising and promotions management
Review queue for promotion requests (kind, listing, budget, dates, creative
snapshot). Approve/reject with reason; approve never charges money in v1 — it
only marks eligibility. Placement slots, start/end, sponsorship label and
“featured” expiry are explicit. Reuses 034’s review model and `promotion_drafts`;
no parallel ad system. Payments stay off until a provider and finance controls
exist.

### 6.7 Finance, subscriptions and revenue
Plan catalogue, subscription requests, revenue events, commission entries and a
read-only reconciliation view. FINANCE approves/rejects requests, records
credits/refunds in an append-only ledger, and exports ZMW summaries. OWNER
approval is required above a configurable threshold. No card data is ever stored
or displayed. 034 supplies the base; a refund/credit ledger and reconciliation
are additions, not duplicates. Until 034 is applied this section is read-only
placeholder.

### 6.8 Reports, complaints and disputes
Intake from user reports (024), triage into cases (032), enforcement decisions
(038), plus a dispute thread between buyer and seller with evidence references.
States: received → in review → awaiting information → resolved → appealed.
Resolution options: no action, request changes, hide/restore content, warn,
restrict account, refund recommendation (finance). Every transition is a
revision-checked RPC with an audit note. Appeals go to a different reviewer when
possible. Owner sees all; moderator sees content cases; support sees intake and
customer replies but cannot enforce.

### 6.9 Customer support
A dedicated support inbox, separate from private Messages. Tickets have a
category (account, listing, payment, safety, technical), priority, assignee,
internal notes and a customer-visible reply. Support never browses private
conversations; if a reported conversation is required, it is attached to a case,
masked, and access is audited. Canned replies and SLA clocks are phase 4.
Reuses the app’s notification plumbing only for “you have a reply” alerts.

### 6.10 Staff and administrator management
List staff with role, MFA state, last active and granted capabilities. Actions:
invite (email), grant/revoke role, disable, reset MFA requirement. An
ADMINISTRATOR can manage roles below owner only when granted `staff.manage`;
nobody can edit their own row. Removal is immediate and audited. There is no
self-service admin signup and no client-side role storage. The owner is displayed
as protected and cannot be edited from this screen.

### 6.11 Platform settings
One settings service per domain (marketplace, business, moderation, revenue,
support, security), each versioned with `updated_by`, `updated_at`, `revision`
and an audit trail. Feature gates keep the current safe defaults (`false`).
High-risk toggles (publication, enforcement, payments, placements) require OWNER
confirmation; some require a second administrator. A “preview the effect”
summary shows what will change before saving. Existing singleton gates are
migrated into this service rather than duplicated.

### 6.12 Security, permissions and audit logs
Live capability matrix, staff MFA status, active sessions (own), recent sensitive
actions, failed authorisation attempts, audit search by actor/target/action/date,
and CSV/JSON export for the owner. Audit rows are append-only: no update or delete
grant for any role. A small set of “alert” events (role change, ownership
transfer, mass hide, refund, settings security change) is surfaced at the top of
Overview.

---

## 7. How permissions are enforced

### 7.1 Database shape (implemented in the Phase 1 staging draft)

Created by `supabase/staging/047_control_centre_phase1_STAGING_ONLY.sql`:

- `admin_role` enum: `owner`, `administrator`, `moderator`, `support`, `finance`.
- `marketplace_admin_memberships`: `user_id` PK → `auth.users(id) ON DELETE RESTRICT`,
  `role`, `enabled`, `mfa_required`, `granted_by`, timestamps. RLS enabled with
  **no client grants and no policies**. Reads only through definer RPCs.
- Partial unique index: at most one enabled row with `role='owner'`.
- `marketplace_admin_capabilities(role, capability)` seeded to the §4 matrix.
- `marketplace_admin_audit_log`: append-only actor/role/capability/action/target/
  summary/details/time. No client grants; a trigger rejects update and delete for
  every role.
- `admin_has(p_capability)` returns true only for an enabled member at `aal2`
  holding that capability.
- `admin_access_state()` reports the caller’s own state (signed in, member,
  enabled, role, MFA state, authorised) without raising, so the client can show
  the MFA gate. It returns no capabilities unless the caller is authorised.
- `admin_session()` is the single authorized entry point. It requires
  `overview.read` (held by every role), returns role plus capabilities, and writes
  an access audit row.
- `admin_transfer_owner()` is the only ownership-changing RPC and is owner +
  `aal2` + typed confirmation only.
- Section reads use dedicated definer RPCs in later phases rather than direct
  table access, especially for PII.
- Every future mutation is a definer RPC with: caller check → capability check →
  `aal2` check → target load `FOR UPDATE` → revision check → business rules
  (self-review ban, last-owner ban) → write → audit insert → return the new
  revision.


### 7.2 Owner protection and recovery

- The owner is created once by a documented SQL bootstrap run by the project
  owner with service-role access. There is no “make me owner” RPC. The bootstrap
  requires an existing, email-confirmed `auth.users` row, an explicit session
  flag, and a table that is still empty of owners.
- No staff RPC can update or delete a row whose current role is `owner`. The
  membership guard trigger also rejects an owner insert while another owner
  exists, an owner demotion, an owner disable and an owner delete unless the
  transaction is the controlled transfer path.
- `admin_transfer_owner()` is the only function allowed to change ownership. It
  requires the current owner, `aal2`, a typed confirmation and an audit note, and
  performs the swap in one transaction (new owner promoted after the old owner is
  demoted to administrator).
- The sole-owner unique index plus the guard trigger makes two owners and a
  missing owner impossible through normal operation.
- Ownership cannot be taken by an ADMINISTRATOR, MODERATOR, SUPPORT or FINANCE
  account, by changing `marketplace_profiles.account_type`, or by editing any
  browser state.

#### First-owner bootstrap (staging)

1. Confirm the staging project reference and that `business_organisations`
   exists (the staging marker).
2. Confirm the chosen account exists in `auth.users` and is email-confirmed.
3. Open a single SQL Editor session and run
   `set zammarket.admin_phase1_approved = 'yes';`
4. Run `supabase/staging/047_control_centre_owner_bootstrap_TEMPLATE.sql` after
   replacing the placeholder UUID. The file inserts exactly one `owner` row with
   `enabled = true` and `mfa_required = true`, and writes a bootstrap audit row.
5. Sign in as that account, open `/control`, enrol TOTP and verify a code. Until
   `aal2` is reached the shell shows only the MFA gate.
6. Run the verification queries in
   `supabase/staging/047_control_centre_phase1_VERIFY_READ_ONLY.sql`.

#### Owner recovery (if the owner loses the MFA factor or the account)

Recovery is a deliberate, audited break-glass operation performed by the project
owner with privileged database access — never through the portal.

1. **Lost authenticator only, account still accessible.** The owner signs in with
   their password, opens `/control`, and uses the owner-only recovery action to
   remove the unusable TOTP factor. The action requires a fresh password
   re-authentication, writes an `owner.mfa.reset` audit row and forces immediate
   re-enrolment. It cannot be used by any other role.
2. **Account inaccessible.** In the Supabase dashboard the project owner verifies
   the identity out of band, then either restores access to the original auth
   account or creates a replacement confirmed account. In one SQL Editor session
   they set `zammarket.admin_owner_recovery = 'yes'` and run the documented
   recovery script, which:
   - verifies the caller is a privileged operator, not a browser session;
   - demotes/disables the old owner row and inserts the replacement owner in one
     transaction while the recovery flag is set;
   - writes an `owner.recovery` audit row containing the operator-supplied
     reason;
   - prints the resulting owner row for verification.
3. **Both owners would be lost.** The last-owner guard blocks removing the final
   owner. If the only owner account is deleted from `auth.users` with
   `ON DELETE RESTRICT`, the delete fails; the account must be handled through
   the documented recovery path first.
4. **After recovery.** The new owner signs in, completes TOTP enrolment, reviews
   the audit log, and rotates any staff membership granted during the incident.

The recovery flag is transaction-local, never stored in a table, never accepted
from a client request and never exposed through an RPC. The recovery script is
kept with the staging runbook and is not part of the application bundle.

### 7.3 Authentication, MFA and step-up

MFA is mandatory, not optional, for all five roles.

- Supabase Auth remains the only identity source. Staff use their own account;
  there are no shared or generic administrator logins.
- A member must have a verified TOTP factor. `admin_has()`, `admin_session()` and
  every administrative RPC require `auth.jwt()->>'aal' = 'aal2'`. A member at
  `aal1` can reach only the MFA gate, never an administrative section.
- The client uses the Supabase MFA API: enrol TOTP, show the QR/secret once,
  challenge, verify a six-digit code, then refresh the session. The server is the
  authority; the client never decides that MFA is satisfied.
- `mfa_required` defaults to `true` on every membership and cannot be turned off
  for a role through the portal. If an operator sets it false in staging for a
  test, `admin_has()` still requires `aal2`; the column exists for future
  emergency policy, not as a bypass.
- Sensitive actions (ownership transfer, MFA reset, refund/credit above
  threshold, staff role change, security-setting change, enforcement switch)
  additionally require a recent re-authentication and a reason note.
- Staging test matrix: no factor; factor enrolled but unverified; verified
  factor but `aal1` session; `aal2` session; disabled membership; stale session.
  Each case must fail closed except the intended `aal2` path.

The Phase 1 client implements the gate and TOTP set-up. Phase 1 does **not**
enable any administrative mutation, so the first live MFA test is safe: the worst
case is a read-only Overview placeholder.

### 7.4 Client behaviour

- `/control` is lazily imported. The `ControlCentre` component calls a single
  `admin_session()` RPC and renders no section until it returns
  `{authorized:true, role, capabilities}`. `admin_access_state()` is used only to
  decide whether to show the MFA gate; it returns no capabilities.
- UI hides unavailable sections and actions, but every call is re-checked
  server-side; a tampered client gets `42501` and an audit entry.
- The admin bundle contains no secrets, no service key and no role constants used
  for authorisation. `src/lib/controlCentre.js` mirrors the matrix for labels and
  tests only.
- The route is not public (`publicPath('/control')` is false), so an anonymous
  visit goes to `/signin?next=%2Fcontrol`; the existing auth return path brings an
  authorised user back.

---

## 8. Reuse map — avoid duplicating what exists

| Need | Reuse | Do not build |
|---|---|---|
| Admin membership & MFA gate | Phase 1 role-aware foundation (revises 025’s table) + 032 (`admin_operations_allowed`) | a second admin login or a client role flag |
| Reports/cases | 024 (`marketplace_safety_requests`) + 032 (`review_cases`, `review_events`) | a second report table |
| Enforcement | 038 (`moderation_restrictions`, `decisions`, visibility policies, write guards) | ad-hoc `is_hidden` columns |
| Business verification | 022 + 032 verification decisions | a parallel verification vendor system |
| Revenue & promotions | 034 (`plan_catalogue`, `subscription_requests`, `promotion_reviews`, `revenue_events`, `commission_entries`) + existing `promotion_drafts` | new billing tables |
| Identity | `marketplace_profiles` + `public_seller_profile` | reading profile rows directly |
| Notifications | existing `NotificationInbox` plumbing | a second bell or admin broadcast system |
| Categories | new taxonomy table consumed by existing category helpers | forking category constants into the portal |
| Support | new tickets table; link to existing listing/order references | granting admins the private Messages UI |

---

## 9. Security risks and dependencies

1. **Backend gap (critical).** No admin, safety, business, revenue or vertical
   tables exist in production. The Phase 1 HTTP shell exists, but it is correctly
   unavailable until the staging SQL is executed and verified. Building section
   UI before its backend would produce a convincing but non-functional portal.
2. **Migration chain (high).** 032 needs 022+024; 034 needs 014_v2+022+032;
   038 needs many vertical tables and 037. Those must be preflighted, revised for
   roles, and applied in order — not run blindly. Phase 1 supersedes 025 for
   membership and must not be combined with it.
3. **MFA rollout (critical until tested).** The client and SQL now implement TOTP
   and `aal2`, but no live staging session has exercised them yet. Until the MFA
   test matrix passes, no administrative operation may be enabled.
4. **Owner bootstrap / lockout (high).** Someone must seed the first owner by SQL;
   the last-owner guard and transfer flow must exist before any staff are added.
5. **Insider PII access (high).** Contact details and private emails are the most
   sensitive data. Mask by default, reveal by capability + reason + audit.
6. **Support vs private messages (high).** Recommend no admin access to private
   conversations except a case-attached, masked, audited excerpt with participant
   consent. Otherwise support becomes a surveillance tool.
7. **Legacy public media (medium).** Listing images/avatars are in public buckets.
   Database suppression removes records from queries but cannot revoke a copied
   URL (038 documents this). A private-media migration is a separate approval.
8. **Route obscurity (medium).** `/control` being unlinked is not security; the
   server checks are. Avoid security-by-URL claims in docs or UI.
9. **Settings fragmentation (medium).** Each held migration owns its own gate.
   Consolidating them risks changing behaviour; migrate deliberately with the
   defaults preserved.
10. **Static taxonomy (medium).** Moving categories to the database requires a
    client fallback and cache invalidation; a bad category edit could break
    discovery.
11. **Concurrency (medium).** Queues need revision checks and `FOR UPDATE` (032
    already does this) so two staff cannot overwrite each other.
12. **Read receipts (low).** 043 makes `read_at` visible to both participants;
    that is intended, but it is new metadata and should be documented.
13. **Audit integrity (medium).** Append-only needs grants, not just convention.
    Export must be owner-only and logged.
14. **Legal/retention (medium).** Define retention for reports, audit, support and
    suspended accounts before launch.
15. **Environment separation (high).** Staging and production must use different
    projects and keys. No production testing with real staff actions.

---

## 10. Phased implementation plan and exact dependencies

Every phase is staging-first, with an exact-migration approval, a backup check and
a rollback note. No phase begins until the previous one’s exit criteria pass.
Migration `043` is deliberately absent from every dependency list.

### Dependency map

| Phase | New/changed files | Existing prerequisites | Production status |
|---|---|---|---|
| 1 — Foundation | `supabase/staging/047_control_centre_phase1_STAGING_ONLY.sql` + preflight/verify/bootstrap/recovery scripts | Live base `001`, `009`, `010`, `012`; staging marker `022` (`business_organisations`) | Staging only. Not applied to production. |
| 2 — Read-only operations | `049_control_centre_queries_STAGING_ONLY.sql` (implemented) | Phase 1 + 048 | Not applied. |
| 3 — Moderation & verification | `048_control_centre_schema_STAGING_ONLY.sql` + command branch (implemented) | Phase 1; staging `business_organisations` + `listings` | Not applied. Held drafts 024/032/038 remain separate. |
| 4 — Support & account actions | Support/restriction tables in 048 + command branches (implemented) | Phase 1; staging `conversations` + `messages` for case excerpts | Not applied. |
| 5 — Finance & growth | Ledger/plans/promotions in 048 + command branches (implemented, default off) | Phase 1 | Not applied. Held draft 034 remains separate. |
| 6 — Categories & settings | Taxonomy/settings tables in 048 + command branches (implemented) | Phase 1 | Not applied. Public app keeps its static category fallback. |
| 7 — Hardening & launch | 051 verification, runbook, tests, browser matrix | All previous phases | Requires explicit launch approval. |

The self-contained operations layer (048–050) deliberately does not install the
held drafts 024/032/034/036/038; those remain separate migrations with their own
approvals. `025_admin_foundation_HOLD_DRAFT.sql` is retained as the historical hold
draft. Its single-boolean membership table is superseded by the role-aware Phase 1
table; 025 must not be applied after 047. `043` remains a separate messaging
migration and must not be bundled into any phase.

### Phase 0 — Decisions and approval (complete)
Route, owner bootstrap, mandatory MFA, support policy, roles, architecture and
phase order approved on 22 November 2026. See §0.
**Exit:** met.

### Phase 1 — Foundation (backend + shell)
- Role enum, role-aware memberships, capability matrix, append-only audit log,
  owner/last-owner guards.
- `admin_access_state()`, `admin_session()`, `admin_has()` and
  `admin_transfer_owner()`; no section mutations.
- TOTP enrolment + `aal2` enforcement.
- `/control` shell with the MFA gate; the operations sections were added in
  Phases 2–6 below.
- Negative tests: anon, ordinary user, each role, wrong capability, `aal1`
  member, disabled member, stale session.
**Exit:** a non-owner cannot read any admin data even with the URL and a forged
client; an `aal1` member sees only the MFA gate; owner reaches the shell; audit
records the access.
**Status:** implemented locally; staging SQL pending.

### Phase 2 — Read-only operations
Overview analytics, user directory (masked), listing directory, audit viewer.
Server-side search/filter/pagination. No action buttons that write.
**Exit:** each role sees only its sections; no PII leaks; performance acceptable
on the real dataset.
**Status:** implemented locally in `049`; staging SQL pending. The shell also
gained masked staff and settings reads.

### Phase 3 — Moderation and verification
Port `024` + revised `032` + `038` with enforcement `false`. Report queue,
hide/restore, verification decisions, reasons, revisions, audit.
**Exit:** a moderator can hide and restore a listing; a support user cannot; both
actions are audited; the public app reflects suppression only when the gate is
switched on.
**Status:** implemented locally as staging-native tables and commands in
`048`/`050`; the held drafts remain separate and unapplied.

### Phase 4 — Support and account actions
Tickets, internal notes, canned replies, warnings, restrictions, suspensions,
appeals. Support role live. Case-scoped conversation excerpts only, with
`support.excerpt.read`, a reason and an audit entry. No general message access.
**Exit:** support resolves a ticket without finance or moderation rights; a
suspension blocks content writes but not sign-in or billing records; an excerpt
read is audited and cannot exceed the attached case.
**Status:** implemented locally in `048`/`050`; staging SQL pending. A suspension
is recorded and audited; content-write blocking remains a later enforcement hook.

### Phase 5 — Finance and growth
Apply `034`. Plan catalogue, subscription/promotion review, commission read,
credit/refund ledger with thresholds and owner approval. No card data, no live
charging.
**Exit:** finance can approve a request and record a credit; owner approval is
required over threshold; every entry reconciles and is audited.
**Status:** implemented locally in `048`/`050`, with finance fail-closed by
default. The ledger is idempotent and append-only.

### Phase 6 — Categories and platform settings
Taxonomy table + client fallback + publish/rollback; consolidated versioned
settings; feature-gate previews.
**Exit:** a category rename ships without a code deploy and can be rolled back;
security-sensitive toggles require owner confirmation.
**Status:** implemented locally in `048`/`050`; the public app keeps its static
category fallback until an explicit publishing step. Enforcement and finance
toggles are owner-only.

### Phase 7 — Hardening and production launch
Full RLS matrix, tampered-client tests, audit export, retention jobs, monitoring,
backup/restore rehearsal, incident runbook. Launch with the owner only; add staff
one at a time.
**Exit:** owner sign-off; no unresolved high-risk finding; rollback rehearsed.

---

## 11. Decisions recorded and remaining operational parameters

Recorded on 22 November 2026: `/control`; controlled SQL-only owner bootstrap;
mandatory MFA for all five roles with `aal2`; restricted, case-scoped support
excerpts; the five roles and capability matrix; `SECURITY DEFINER` RPC
architecture with append-only audit; the seven phases; and isolation of migration
043. See §0.

The following are operational parameters, not architecture changes. They are
needed before the phase that uses them and must not block Phase 1.

1. The confirmed staging account that becomes the first owner, and the operator
   who runs the bootstrap. (The Phase 1 staging SQL uses a placeholder UUID.)
2. Refund/credit threshold that requires owner approval (Phase 5).
3. Retention periods for reports, audit rows, support tickets and suspended
   accounts (Phase 4/7).
4. Final decision on retiring, redirecting or keeping the old `/admin` and
   `/admin-review` staging developer routes after `/control` is proven (Phase 2).
5. Whether a separate `control.` subdomain is wanted later (post-launch).

## 12. Explicit non-goals

- No production migration, no production SQL, no production permission change and
  no enabled production administration.
- No public navigation link, sitemap entry or marketing reference.
- No self-service admin signup.
- No client-side authorisation used as a security boundary.
- No production section operations. Staging mutations exist only behind
  `SECURITY DEFINER` RPCs, capability checks, `aal2`, revisions, feature flags and
  audit, and finance/enforcement default off.
- No admin access to private message bodies; support excerpts are case-scoped,
  reason-gated and audited.
- No card data, payment capture or automatic payouts.
- No change to migration 043 and no bundling of 043 into this work.
- No irreversible bulk deletion.

