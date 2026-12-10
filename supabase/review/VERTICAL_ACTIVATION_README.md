# Vertical activation — read before applying anything

The customer-facing app is ready for every category, but most vertical tables
are still absent from production. The interface now says so in plain language
instead of showing developer labels.

## Current live state (18 November 2026)

Public read requests confirm only `listings`, `marketplace_listings` and `likes`
are reachable with the publishable key. Everything else used by verticals
returns `PGRST205`.

## Files that unlock a vertical

| Category | Foundation | Category schema | Operations |
|---|---|---|---|
| Services, Jobs, Events, Learning | `013_v2_modules_HOLD_DRAFT.sql` | — | `018` (events), `040` (courses) |
| Property | — | `015_property_MARKETPLACE_HOLD_DRAFT.sql` | — |
| Delivery | — | `016_delivery_PLANNING_HOLD_DRAFT.sql` | `019`, `027` |
| Food | — | `017_food_orders_HOLD_DRAFT.sql` | `026` |
| Agriculture, Digital | — | `020_specialist_catalogues_HOLD_DRAFT.sql` | `033` (digital delivery) |
| Shops, Stays, Logistics | `022_business_foundation_HOLD_DRAFT.sql` | `023_stays_logistics_HOLD_DRAFT.sql` | `030` (stays) |

`013_v2` is required for the community modules because the frontend gates on
`stage3_capabilities` **version 2**. The older
`013_stage3_modules_PENDING_APPROVAL.sql` reports version 1 and will not open
publishing even if applied.

## Safe order

1. Back up and run the read-only preflight for the batch.
2. Apply the foundation file (if the table says one is needed).
3. Apply the category schema.
4. Apply operational files only when staff and providers are ready.
5. Re-check the capability function; a table by itself does not open the UI.

## Do not

- Do not run a `HOLD_DRAFT` file in production without the review and backup
  steps.
- Do not edit capability functions by hand to make a gate pass. The gates exist
  because the operational processes behind them are not live yet.
- Do not insert sample listings to make a category look busy.

See `docs/CATEGORY_STATUS_AND_DEPENDENCIES.md` for the full customer-facing and
external dependency picture.
