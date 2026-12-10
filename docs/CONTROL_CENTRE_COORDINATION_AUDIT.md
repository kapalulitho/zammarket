# Control Centre ↔ Application coordination audit

**Date:** 30 November 2026  
**Project:** staging `smikvwjgvuyiyxemsgzz` only (production `tznbkieczyxwpyhpxeui` untouched)  
**Method:** read-only live schema/RPC inspection plus a full read of the applied migrations
(000, 009, 010, 012, 022, 023, 047–050), the Control Centre client, and the application
surfaces that should consume it.

---

## 1. Verdict

The Control Centre is a **real, well-defended admin backend**. Its authentication, role
model, capability checks, revision conflicts and audit log are stronger than most
production systems.

It is **not yet connected to the application**. Of the eleven operational domains, only
two have a live data path into the app, and one of those is switched off:

| # | Domain | Control Centre writes | App reads it | Takes effect | Status |
|---|---|---|---|---|---|
| 1 | Users / restrictions | `marketplace_admin_restrictions` | no | no | **recorded only** |
| 2 | Listings moderation | `marketplace_listing_moderation` | via RLS | only if `enforcement_enabled` | **off by default** |
| 3 | Business verification | `marketplace_business_verifications` | no | no | **recorded only** |
| 4 | Categories | `marketplace_admin_categories` | no (static JS) | no | **disconnected** |
| 5 | Promotions / advertising | `marketplace_promotion_reviews` | no | no | **recorded only** |
| 6 | Subscriptions / plans | `marketplace_plan_catalogue` | yes | yes | **connected** |
| 7 | Finance ledger | `marketplace_finance_ledger` | no | n/a | **admin-only ledger** |
| 8 | Commissions | `marketplace_commission_entries` | reads (empty) | no writer | **empty table** |
| 9 | Support | `marketplace_support_*` | no | no | **no intake path** |
| 10 | Reports | `marketplace_safety_requests` | reads own | no insert path | **no intake path** |
| 11 | Notifications | none | reads missing tables | n/a | **tables absent** |

“Recorded only” means an administrator can make a decision, it is audited correctly, and
nothing in the marketplace changes. That is the core finding.

---

## 2. What is genuinely connected (and how)

### 2.1 Plan catalogue — the only clean shared source of truth

`marketplace_plan_catalogue` is seeded by 048 (free 0, starter 9 900, growth 29 900 minor
units) and is read directly by the seller-side revenue screen
(`src/lib/revenueOperations.js:5`). A price change in the database is visible in the app.
That is correct.

**Weakness:** `marketplace_subscription_requests` stores `plan_code` only, with no price
snapshot (`048`, subscription table). If the owner edits `monthly_minor`, every historical
and approved request re-prices itself in the UI. This violates “changes to prices must not
alter existing paid subscriptions”.

### 2.2 Listing visibility — correct design, switched off

048 adds a **restrictive** policy on `public.listings`:

```sql
create policy admin_listing_visibility on public.listings
  as restrictive using (not public.moderation_hidden(id::text));
```

`moderation_hidden()` returns true only when **both** a hidden moderation row exists **and**
`marketplace_admin_settings.enforcement_enabled` is true. The default is `false`
(`048:51`), so hiding a listing currently changes nothing anywhere.

When enforcement is enabled, the effect is real and applies to anon, authenticated and the
owner alike, because the policy is restrictive and the app queries `listings` through RLS.
This is the one domain where the architecture is already right.

### 2.3 Administrative authentication — strong

`admin_has()` (`047`) requires all of:

- `auth.uid()` present,
- `auth.jwt() ->> 'aal' = 'aal2'` (a verified authenticator, not just a password),
- an **enabled** membership row,
- the capability granted to that role.

`admin_query` / `admin_command` are `security definer` with `search_path = ''`, re-check
the capability on every call, and `admin_command` requires a reason and an idempotency or
revision check for mutations. The 16 operations tables are `REVOKE ALL` from
`public, anon, authenticated, service_role` (`048:316`), so no client can bypass the RPCs.

### 2.4 Audit — append-only and complete for who/what/when

`marketplace_admin_audit_log` is protected by `admin_audit_immutable()` and an append-only
trigger (`047`). Every command writes actor, role, capability, action, target, summary,
details and timestamp. Before/after values are captured for category changes only
(`050:243`, `050:277`); the rest record summary + reason.

---

## 3. Findings by domain

### 3.1 Advertising and banners — **not implemented**

- No advertising tables, creatives, placements, schedules, prices, impressions or clicks
  exist in the applied schema.
- The Control Centre section is titled “Advertising & promotions” but its own description
  says: “Nothing here creates a live paid placement or charges a card”
  (`src/components/control/GrowthSections.jsx:45`).
- It reviews `marketplace_promotion_reviews` (a seller request with title, budget, state)
  and sets `approved` / `rejected`. Nothing consumes an approved row.
- `HomeHero` accepts a `promotions` prop but the app never passes one
  (`src/App.jsx:852`), so no paid slide can appear.
- The only advertising schema lives in **unapplied drafts**
  (`supabase/review/014*_commerce_*`, `034_revenue_management_HOLD_DRAFT.sql`).

**Consequence:** the entire advertising lifecycle in the brief (create → creative upload →
placement → schedule → price → approve → pay → display → measure) does not exist.

### 3.2 Payments and finance — **manual bookkeeping only**

- No payment transaction table, no provider integration, no webhook handler, no checkout.
- `marketplace_finance_ledger` is an admin-maintained, append-only ledger; `finance.credit`
  and `finance.refund` insert rows and explicitly “do not move real money”
  (`GrowthSections.jsx:136`).
- `finance_enabled = false` (`048:54`), so even those writes are blocked.
- `marketplace_commission_entries` has **no writer at all** — no commission is ever
  calculated; the seller screen reads an empty table.
- `src/lib/paymentProviders.js` is a configuration/planning registry, not an integration.

**Good:** no secret keys, merchant credentials or provider tokens appear in client code.
There is nothing to leak because nothing is integrated.

**Consequence:** the brief’s gateway/mobile-money/card requirements, statuses, webhooks,
reconciliation and refund workflows have no implementation. The “approval” actions that do
exist (`subscriptions.approve`) record a decision and stop there.

### 3.3 Users and account restrictions — **recorded, never enforced**

- `users.restrict` inserts into `marketplace_admin_restrictions` with kind
  `warning | restriction | suspension`, optional expiry, reason and audit
  (`050:99–140`).
- Nothing reads that table outside the Control Centre’s own `admin_query`:
  no RLS policy, no trigger on `listings`, `messages`, `marketplace_profiles`, no auth
  hook, and no application check.
- The app has no screen that tells a restricted user why, and no appeal path.

**Consequence:** suspending or banning an account hides nothing and blocks nothing. The
restriction is a note in an admin table.

### 3.4 Support — **no intake, so no queue**

- `marketplace_support_tickets`, `_events` and `_excerpts` exist and are admin-readable
  through `admin_query('support')` and `admin_support_thread()`.
- **No code path inserts a ticket.** No user-facing RPC, no grant, no form. The only
  inserts are admin events on an existing ticket.
- The app’s support-ish surfaces are unrelated: `ReportOperations` writes safety requests
  through `prepare_safety_submission`, which **does not exist in the database** (defined
  only in the unapplied draft `024_safety_requests_HOLD_DRAFT.sql`).

**Consequence:** both directions are broken. Users cannot open a case; admins have an empty
inbox; a reply has no recipient.

**Resolved by 053 (staging, pending live apply):** `support_open`,
`support_my_tickets`, `support_thread`, `support_reply` and `support_close` give the
requester a private intake and thread; admin requester-visible replies reach the
user; internal notes stay internal. `prepare_safety_submission` and
`my_safety_requests` are now defined against the canonical 048 schema.

### 3.5 Listings and moderation — **works only after a global switch**

- `listings.hide` / `listings.restore` write `marketplace_listing_moderation` with revision
  and audit (`050:196–229`).
- Visibility is enforced by the restrictive policy described in 2.2.
- `enforcement_enabled` is `false`, so today nothing is hidden.
- No notification is sent to the seller, and there is no appeal record type.

**Consequence:** correct once enabled, but the switch is global (all hidden listings become
invisible at once) and sellers are never told.

### 3.6 Business verification — **decision stored, status never applied**

- `businesses.verify` upserts `marketplace_business_verifications` (state, note, reviewer,
  revision) and audits it (`050:157–193`).
- `business_organisations` (022) has **no verification column**, and no app component reads
  the verification table.
- No badge, no “verified” filter, no status shown on the storefront or business profile.

**Consequence:** approval is invisible. The brief’s “badges only when genuinely approved”
cannot be satisfied because there is no badge at all.

### 3.7 Categories and content structure — **static in code**

- 048 seeds 12 rows into `marketplace_admin_categories`; the Control Centre can upsert and
  archive them (archive, not delete — good).
- The application’s category model is hard-coded in `src/lib/categoryInfo.js` and
  `src/lib/marketplaceCategories.js`. **No client code references
  `marketplace_admin_categories`.**
- Adding, renaming, reordering or disabling a category in the Control Centre changes
  nothing in the marketplace.

**Consequence:** the requirement “no developer edits every time” is not met.

### 3.8 Notifications — **no live channel in either direction**

- The app inbox queries `marketplace_notifications` and
  `marketplace_operational_notifications` (`NotificationInbox.jsx:12–13`).
- **Neither table exists in staging.** `marketplace_notifications` was never applied;
  the operational one is in the unapplied `035_operational_notifications_HOLD_DRAFT.sql`.
- Admin commands write **no** notification rows (no reference to either table in
  048–050).

**Consequence:** every admin decision is silent. The inbox shows a load error, not a feed.

**Resolved by 053 (staging, pending live apply):** `marketplace_notifications`
exists with recipient-only RLS and a single inbox; triggers fan out restriction,
verification, listing moderation, subscription, finance, support and report
events. The legacy `marketplace_operational_notifications` dependency was removed
from the app instead of recreating a second notification store.

### 3.9 Subscriptions and monetisation — **partially connected**

- Plans: connected (see 2.1), with the price-snapshot defect.
- Subscription requests: seller creates, admin approves/rejects; the app displays the
  request state. This is the second working loop.
- Promotions: approval is recorded but never displayed (3.1).
- Commissions: table exists, never written (3.2).
- No advertising packages, durations or promotional pricing exist.

### 3.10 Roles and permissions — **enforced, but the role set differs from the brief**

Implemented roles (`047:122–199`), enforced server-side:

| Role | Capabilities | Can |
|---|---|---|
| owner | 26 | everything, incl. owner transfer and audit export |
| administrator | 23 | operations, staff, settings; **no** finance.manage, audit.export, owner.transfer |
| moderator | 9 | users.read/restrict, listings.moderate, reports.resolve |
| support | 9 | support inbox/reply, read-only elsewhere |
| finance | 12 | finance read/manage, promotions review, support reply; no enforcement or staff |

The brief proposes Super / Finance / Support / Content / Verification. The current model
folds “content” and “verification” into `administrator`, and gives `administrator` staff
management and settings write. That is a policy decision, not a bug, but it means there is
no least-privilege “verification only” or “content only” role.

### 3.11 Audit and accountability — **strong**

Append-only, actor/role/capability/action/target/summary/details/timestamp, survives
account deletion. Gaps: before/after only for categories; no export permission for
administrators (owner only); no retention policy documented.

### 3.12 Real-time and synchronisation — **none**

There is no `supabase.channel`, no `postgres_changes`, no polling. Every screen has a
manual **Refresh**. For admin decisions this is acceptable *if* the data path exists; today
most data paths do not, so refresh cannot help.

### 3.13 Duplicate, stale admin surfaces in the app

The application still contains older admin/revenue/support screens built against drafts
that were never applied. They fail at runtime:

| Surface | Calls | Live? |
|---|---|---|
| `AdminFoundation.jsx:5` | `marketplace_admin_overview()` | missing |
| `AdminReviewOperations.jsx:6` | `admin_review_queue()` | missing |
| `ReportOperations.jsx:3` | `prepare_safety_submission()` | missing (draft 024) |
| `revenueOperations.js:5` | `promotion_drafts`, `marketplace_revenue_events` | missing |
| `NotificationInbox.jsx:12` | `marketplace_notifications`, `..._operational_notifications` | missing |

These are the “two systems” the brief warns about: a new Control Centre plus a legacy
admin layer pointing at tables that do not exist.

---

## 4. Security review

**Holds up:**

- Admin RPCs are `security definer`, `search_path = ''`, AAL2 + capability + enabled check
  on every call.
- Operational tables are not reachable by any client role.
- Mutations require a reason (5–500 chars), use revisions or idempotency keys, and are
  audited.
- Only the owner can change enforcement, finance or the low-risk limit (`050:701–705`).
- Contact reveal is capability-gated, reason-gated and audited; lists show masked emails
  (`049:114–116`).
- No payment secrets in client code.
- Owner bootstrap/recovery templates exist but are not part of the applied set; they must
  never be run without a new owner UUID.

**Gaps:**

1. Restrictions and verification are not enforced anywhere (3.3, 3.6) — the largest
   security-relevant gap, because it creates a false sense of control.
2. `enforcement_enabled = false` means moderation decisions are inert.
3. No notification of enforcement, so users cannot appeal or even know.
4. No rate limiting on `admin_command` beyond the global API limits.
5. `moderation_hidden(text)` is executable by `anon` (intentional, minimal disclosure);
   it reveals only whether one listing id is hidden.
6. Legacy app pages query tables that do not exist; they degrade to error notices rather
   than leaking, but they are dead weight and confusing.

---

## 5. Target architecture — one spine, not two systems

1. **One source of truth per domain.** The app reads the same tables the Control Centre
   writes (directly under RLS, or through a small set of `security definer` read RPCs).
2. **Enforcement at the data layer.** Restrictions, verification and moderation must be
   evaluated inside RLS policies or `before` triggers — never by hiding buttons.
3. **Explicit state machines.** Every governed record carries `state`, `revision`,
   `decided_by`, `decided_at`, `reason` and, where money is involved, an immutable price
   snapshot.
4. **Event outbox.** Every admin command writes a `marketplace_events` row; a trigger or
   function fans it out to `marketplace_notifications` for the affected user and to an
   admin feed. This is what makes the two systems feel connected without realtime.
5. **Realtime only where it pays.** Add Supabase Realtime later for notifications and
   support threads; everything else can be reliable refresh.

---

## 6. Remediation plan

### P0 — make existing decisions real (small, safe, high value)

| # | Work | Migration | Acceptance |
|---|---|---|---|
| 1 | Enforce account restrictions | **Done in 052:** `marketplace_account_state()`, `account_restricted()` / `account_suspended()`, BEFORE INSERT guards on `listings`, `messages`, `conversations`, `business_organisations`, restrictive listings policy for suspended sellers | suspended user cannot post, message or publish; their listings are hidden publicly; app shows reason + appeal banner |
| 2 | Apply verification status | **Done in 052:** `business_organisations.verification_state`, sync trigger from `marketplace_business_verifications`, `marketplace_business_verified(user)`, `verification_state` in `public_business_profiles` | storefront shows badge only when `verified`; owner workspace shows the state |
| 3 | Snapshot plan price | **Done in 052:** `plan_label_snapshot`, `monthly_minor_snapshot`, backfill from catalogue, insert/update freeze trigger | editing a plan never changes an existing request |
| 4 | Turn enforcement on deliberately | 053: owner-only toggle already exists; add a preflight that lists what would disappear, then enable | hiding a listing removes it from `/home`, search and detail |

**Status (1 December 2026):** items 1–3 are implemented in
`supabase/staging/052_coordination_spine_STAGING_ONLY.sql`, with read-only
preflight/verification and a PGlite behavioural test
(`npm run test:coordination`). **Applied and verified on live staging** via
`ALL_IN_ONE_052_053.sql`: the spine column, `marketplace_account_state()`,
`marketplace_business_verified()`, both price-snapshot columns, the four insert
guards, the restrictive suspension policy and all 14 `a1_*` triggers are present.
Item 4 remains a deliberate owner decision.

### P0b: approval to publication (054)

| # | Work | Migration | Acceptance |
|---|---|---|---|
| 4b | Publish an approved business | **Done in 054:** `admin_business_publish` (publish/withdraw one verified business), `admin_business_channel` (owner-only master switch for `publish_profiles`), `admin_business_channel_state`, `status` in the business list, and a public view that also requires verification and an unsuspended owner | a verified business is public only after the owner switches the directory on and an administrator publishes it; withdrawal hides it without deleting anything; every step is audited |

**Status (3 December 2026):** implemented in
`supabase/staging/054_business_publication_STAGING_ONLY.sql`, with read-only
preflight/verification and a PGlite behavioural test in `npm run test:bundles`.
Verification and publication are separate, so approving a business can never
make it public by itself. The same migration corrects `account_suspended()` to
return `false` instead of `NULL`, which the 052 listings policy needed.

### P1 — close the loops

| # | Work | Migration |
|---|---|---|
| 5 | User → support intake | **Done in 053:** `support_open`, `support_my_tickets`, `support_thread`, `support_reply`, `support_close`; rate-limited, requester-scoped, requester-visible events only |
| 6 | User → report intake | **Done in 053:** `prepare_safety_submission` against the canonical 048 schema, `my_safety_requests` for own status; duplicate open reports return the existing id |
| 7 | Notifications | **Done in 053:** `marketplace_notifications` with RLS; triggers on restriction, verification, listing moderation, support reply/status, subscription decision, finance entry and report outcome |
| 8 | Community modules | **Done in 055:** `community_entries`, `seller_shops`, `module_enquiries`, private `marketplace-media` bucket, `stage3_capabilities`; restriction-aware guards, owner-only private enquiries, notification fan-out on enquiry and reply |
| 9 | Message receipts and mutes | **Done in 056:** `messages.read_at`, `mark_conversation_read`, `message_notification_settings`, `message_notification_preferences`; recipient-only receipts and private mute preferences |
| 10 | Categories from the database | 057: read `marketplace_admin_categories` with a code fallback; map `group_label` to app sections; disable = hidden, never delete |
| 11 | Remove legacy admin surfaces | 058: delete or redirect `AdminFoundation`, `AdminReviewOperations`, `ReportOperations`, and the missing-table branches in `revenueOperations` |

**Status (1 December 2026):** items 5–7 are implemented in
`supabase/staging/053_support_notifications_STAGING_ONLY.sql`, with read-only
preflight/verification and a PGlite behavioural test (`npm run test:support`).
The app now has a support centre on the Safety page, a working report status
list and a single notification inbox. **Applied and verified on live staging**
with `ALL_IN_ONE_052_053.sql`: `marketplace_notifications` (RLS on, recipient-only
SELECT, `read_at`-only UPDATE), all six intake/thread RPCs, the eight fan-out
triggers, and no anonymous EXECUTE on any of them. `enforcement_enabled` and
`finance_enabled` remain false.

**Item 8 is implemented in 055 and awaiting the one-paste apply.** The staging
schema had never received the module tables, so Events, Jobs, Services and
Learning showed “Not open yet” even though the screens were built. 055 adds
`community_entries`, `seller_shops`, `module_enquiries`, the private
`marketplace-media` bucket and the `stage3_capabilities` probe. Posting requires
a verified, complete profile; restricted accounts are blocked in the trigger;
enquiries are visible only to their two participants; and enquiry/reply events
raise normal notifications. The same change fixes the missing `EnquiryInbox`
export so the Notifications page link no longer dead-ends.

**Item 9 is implemented in 056 and awaiting the same one-paste apply.** The
Messages screen was already calling `mark_conversation_read` and the two mute
tables, none of which existed on staging, so every inbox load logged 404s.
056 adds `messages.read_at`, a recipient-only read function, per-conversation
muting and a master message-alert switch. Only the recipient can mark a message
read; mute preferences are readable only by their owner; message bodies and
conversation membership are untouched.

### P2 — monetisation

| # | Work | Migration |
|---|---|---|
| 12 | Advertising core | 059: `ad_campaigns`, `ad_creatives`, `ad_placements` (home/category/product/search), `ad_events` (impression/click), pricing and schedule; approval + payment gate; app fetch of eligible creatives; tracking RPC |
| 13 | Payments | 060: provider-agnostic `payment_intents`, `payment_events`, server-side webhook verification, statuses (`pending/succeeded/failed/refunded`), reconciliation view; secrets only in server env |
| 14 | Commissions | 061: commission rules + writer on successful payment; seller-visible statement |
| 15 | Role split | 062: optional `content` and `verification` roles with least privilege |

Every migration follows the existing staging convention: preflight read-only, explicit
approval flag, apply, verify read-only. None is idempotent; each records what it changed.

---

## 7. First steps — applied and verified on staging

**P0 items 1–3 are applied on staging** from
`supabase/staging/052_coordination_spine_STAGING_ONLY.sql`:

- it is additive (no data loss),
- it makes suspension and verification actually work,
- it fixes the price-snapshot defect,
- it gives the app a reason banner and a verification badge, the two visible proofs
  that the systems are connected,
- it leaves advertising and payments for a deliberate design pass rather than a rushed one.

**P1 items 5–7 are applied on staging** from
`supabase/staging/053_support_notifications_STAGING_ONLY.sql`:

- a user can file a report or support request and read only their own records,
- support replies marked requester-visible reach the user; internal notes do not,
- every Control Centre decision fans out as a notification with a page to act on,
- the app has a working Safety & support page and a single notification inbox,
- it does not enable enforcement, payments or publishing.

The live apply was one paste: `ALL_IN_ONE_052_053.sql`, which applied and verified
both migrations on staging. Item 4 (enabling listing-moderation enforcement) remains
a separate, explicit decision after a dry-run list of affected listings.

---

## 8. Open questions for the owner

**Decided for 052:**

1. A suspension hides the seller's existing listings from the public; the seller still sees
   their own records. A restriction blocks new activity without hiding existing listings.
2. Business verification is a public badge, shown only for `verification_state = 'verified'`.

**Still open:**

3. Are advertising placements to be sold manually (owner sets price and approves) or
   self-serve with a payment step?
4. Which payment providers are actually available in Zambia for this account — mobile money
   aggregator, card acquirer, or both?
