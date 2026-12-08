# Category status and genuine dependencies

Last verified: 18 November 2026, against the live production project
`tznbkieczyxwpyhpxeui`.

This note explains what each marketplace category does today, what a visitor can
do without an account, and what still depends on database migrations or external
services. It is written for whoever operates ZamNexus; the customer-facing copy in
`src/lib/categoryInfo.js` deliberately avoids this language.

## What works live now

Direct read-only requests confirm these tables are available to the public key:

| Table | Status |
|---|---|
| `listings` | present |
| `marketplace_listings` | present |
| `likes` | present, own-account access only |

Everything else used by the vertical marketplaces (`community_entries`,
`property_listings`, `property_saved`, `food_*`, `delivery_*`, `seller_shops`,
`businesses`, `specialist_*`) currently answers `PGRST205` (table not found).

That means the product marketplace is fully operational, while the vertical
categories run in an honest limited mode: people can read the category, search
and filter what exists, and prepare a private draft where the page offers one.
Nothing is published, ordered, booked or dispatched until the matching schema is
applied.

## Account rules

Browsing is open to everyone:

- home, every category page, search and filters;
- product, property, job, event and restaurant detail views;
- public seller and business profiles;
- safety guidance and the full More hub.

An account is required for anything that creates or changes data, or exposes
private information:

- publishing and managing listings;
- messaging and starting conversations;
- saving products and keeping a cart or order request;
- protected contact details;
- applying for a job, expressing interest in a property or requesting a service;
- business workspaces, dashboards, notifications and enquiries.

Guests who try one of these actions see one calm prompt:
“Create an account to continue.” with **Create Account**, **Sign In** and
**Continue Browsing**, plus a short explanation of why an account is needed and
what data is collected. The intended destination is stored for up to six hours,
so signing in returns the person to the same page; a pending save is completed
automatically where the database permits it.

Enforcement does not rely on the interface. Every owner-scoped table in the
reviewed migrations enables RLS and requires `auth.uid()` to match the owner or
participant. Guests cannot bypass the prompt with a direct request.

## Category by category

| Category | What is real now | What unlocks full publishing or booking |
|---|---|---|
| **Products** (`/explore`) | Live listings, search, filters, photos, detail views, seller profiles, saved items and messaging. The old `/categories` address now opens this same page. | Already live. |
| **Campuses** (`/campuses`) | A campus filter over live product listings. | Already live. |
| **Professional Services** (`/services`) | Category, search and navigation. Draft entries only on this device. | `013_v2_modules_HOLD_DRAFT.sql` (community entries with private media). |
| **Jobs** (`/jobs`) | Category, search and role reading. Draft vacancies only. | `013_v2_modules` for listings; applications need the participant workflow review. |
| **Events** (`/events`) | Category and discovery. Draft events only. | `013_v2_modules`, then `018_event_ticketing` for ticketing (reservations remain off until approved). |
| **Learning** (`/learning`) | Category and discovery. Draft courses only. | `013_v2_modules`; secure course delivery needs `040_secure_course_delivery`. |
| **Food & Restaurants** (`/food`) | Restaurant and menu drafts on this device; cart planning. | `017_food_orders`, then `026_food_workflows`. Ordering stays disabled until both are approved. |
| **Property** (`/property`) | Property drafts on this device; filtering and photo galleries. | `015_property_MARKETPLACE_HOLD_DRAFT.sql` (listings, saves, private enquiries). |
| **Accommodation** (`/stays`) | Stays catalogue shell and private drafts. | `022_business_foundation`, then `023_stays_logistics`; host operations need `030_accommodation_operations`. |
| **Delivery** (`/delivery`) | Parcel planning drafts only; no booking or courier assignment. | `016_delivery_PLANNING_HOLD_DRAFT.sql` for private plans; live operations need `019_delivery_operations` and remain gated off. |
| **Transport & Logistics** (`/logistics`) | Logistics catalogue shell and private drafts. | `022_business_foundation`, then `023_stays_logistics`. |
| **Agriculture** (`/agriculture`) | Catalogue shell and private drafts. | `020_specialist_catalogues_HOLD_DRAFT.sql`. |
| **Digital Products** (`/digital-products`) | Catalogue shell and private drafts. | `020_specialist_catalogues`, plus `033_digital_delivery` for secure file delivery. |
| **Shops & Businesses** (`/shops`) | Public seller profiles that already exist from products. | `022_business_foundation` for full storefront publishing. |
| **More** (`/more`) | A compact icon launcher for every service and account tool. Guests can open browsing destinations; account tools ask them to sign in. | No migration needed. |

The `HOLD_DRAFT` suffix is intentional. Those files have not been approved,
preflighted against live data, or applied. Do not run them in production without
the review and backup steps in `supabase/review/`.

## Messaging, read receipts and alerts

- A conversation list shows the other participant's public photo, business logo
  or initials, their registered public name, a one-line last-message preview, the
  last-message time in Zambia time, and the unread count. Business accounts also
  carry a compact "Business" tag. Unread conversations are visually distinct from
  read ones, and the list is ordered by the latest message rather than by when
  the conversation was first created.
- Other people's identities come from the consent-filtered
  `public_seller_profile(uuid)` function. `marketplace_profiles` itself is only
  readable by its owner, so a direct lookup must not be used for the other
  participant. `shop_name` is the brand for business accounts and the chosen
  public name for personal accounts; `account_type` decides the label. A listing
  seller name is used only when the public profile is unavailable.
- A thread has its own header with back navigation, the participant's photo and
  name (the name opens their public profile), a Business or Personal account
  label, and the mute control. Messages are grouped under Today, Yesterday or a
  calendar-date separator, and each bubble carries a Lusaka timestamp plus
  Sent/Read when supported.
- The inbox uses a single-column list-and-thread view up to 900px, so names and
  previews keep their space on tablets and phones. The native two-column layout
  returns on wider screens.
- When a thread came from a listing, a compact reference shows its thumbnail,
  title, price, category and availability. Selecting it opens the original
  listing. If the listing was removed or is no longer visible, the reference
  stays as a plain "no longer available" note instead of failing.
- Opening a thread marks only the other person's messages as read. The database
  column `messages.read_at` and the `mark_conversation_read(uuid)` RPC are added
  by `supabase/review/043_message_reads_and_mutes_PENDING_APPROVAL.sql`. The
  sender sees **Sent** until the recipient opens the thread, then **Read**.
- Opening a thread clears its unread rows and badge immediately without a page
  refresh. On later five-second refreshes a reply is marked read only while the
  newest messages are in view; reading older messages does not silently consume
  a reply below the fold. A reply that arrives after the thread was closed becomes
  unread again.
- Until migration 043 is applied, the app detects the missing column/function and
  keeps the device-local read marker, so unread badges still work rather than
  failing.
- Ordinary app screens use `touch-action: pan-x pan-y`, and a small gesture guard
  stops Safari pinch events outside the photo viewer. Double-tap interface zoom is
  disabled while vertical/horizontal scrolling stays responsive. The full-screen
  photo viewer is portalled outside the app shell and keeps its pinch and slider
  zoom for inspecting images.
- New-message alerts identify the sender. Per-conversation mute and a master mute
  suppress alerts only; messages continue to arrive and muted threads stay fully
  readable. Preferences are written on the device first and synchronised to
  `message_notification_settings` / `message_notification_preferences` when 043
  is present.

## Activation order

1. Take a fresh backup and run the read-only preflight for the batch you intend
   to activate (`013_014_v2_PREFLIGHT_READ_ONLY.sql`, `015_016_PREFLIGHT_READ_ONLY.sql`,
   or the operational preflight notes in `docs/`).
2. Apply the foundation migration first: `013_v2_modules` for community
   categories, or `022_business_foundation` for shops, stays and logistics.
3. Apply the category migration: `015` property, `016` delivery planning,
   `017` food, `020` specialist catalogues, `023` stays and logistics.
4. Apply the operational migration only when the business is ready:
   `018` ticketing, `019` delivery operations, `026` food workflows,
   `030` accommodation operations.
5. Re-run the capability check. The frontend gates on the capability functions,
   so a table alone is not enough:
   - modules require `stage3_capabilities` version 2 with `private_media`;
   - property requires version 1 with private data, private images and private saves;
   - delivery requires version 1 with `planning_only`, and bookings and payments off.

## Genuine external dependencies

These cannot be finished from the repository alone:

- **Email verification codes.** Production Auth must have Confirm email enabled
  and a six-digit token template for signup, recovery and magic-link mail. Until
  the template exists, Supabase sends a link; the app explains this honestly
  instead of pretending verification is complete.
- **Email delivery volume.** Transactional mail needs a configured SMTP or
  provider quota. Missing quota looks like a failed code, not a code bug.
- **Payments.** No card, mobile-money or refund provider is connected. Checkout
  stays a request/agreement flow with the seller. `036_sandbox_payments_billing`
  is a sandbox design only.
- **Live booking and ticketing.** Issuing a confirmed reservation or a scannable
  ticket needs an approved operational migration plus a provider or manual
  process for confirmation and refunds.
- **Courier dispatch and tracking.** Delivery planning is private by design.
  Real dispatch needs vetted couriers, a dispatch process and, for tracking, a
  mapping/GPS provider.
- **Media storage quotas and moderation.** Photo upload is validated in the
  browser and constrained by Storage policy, but quota, virus scanning and
  human moderation are operational responsibilities.

## Verification done for this change

- `npm run lint` — no errors (existing warnings only).
- `npm test` - 160 tests passing, including category copy, compact More launcher,
  the `/categories` alias and account-intent return paths.
- `npm run build` — production build succeeds.
- Browser checks at `http://127.0.0.1:5173` as a signed-out visitor:
  - home, all fourteen category pages, search, `/more` and `/directory` render;
  - `/categories` lands on the single `/explore` page with the address updated;
  - the More page shows compact icon groups for every service on desktop and in
    dark mode;
  - the home page no longer shows a Recent section; recently viewed products are
    kept on My Activity;
  - the account prompt appears for save, message and account tools, with the
    correct reason and return destination;
  - Sign In and Create Account preserve `?next=`, and closed prompts clear the
    pending action;
  - direct visits to `/messages`, `/saved`, `/post`, `/account`, `/profile`,
    `/business`, `/my-listings`, `/orders`, `/cart`, `/notifications` and
    `/enquiries` redirect to sign-in with a return path.
- Light and dark themes checked on the More hub and the account prompt.
