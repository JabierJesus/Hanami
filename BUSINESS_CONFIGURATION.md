# Hanami — Business Configuration Register

This is the single operator-supplied configuration register for the first operational release. It contains no secrets. Values marked `PENDING` must be supplied and approved before the related workflow is enabled.

## Brand identity and public information

| Value | Hanami | Mote con Huesillo Mirador | Configure in |
| --- | --- | --- | --- |
| Legal/display business name | `Hanami` (confirm final display/legal name) | `Mote con Huesillo Mirador` (confirm final display/legal name) | `lib/brand-config.ts` |
| Logo | Existing `/public/images/hanami-logo.jpg`; confirm final asset | `PENDING` | `public/images/`, then `lib/brand-config.ts` |
| Product photographs | `PENDING` | `PENDING` | `public/` assets and catalog records |
| Primary/secondary brand colors | Existing Hanami palette; final approval `PENDING` | Temporary palette; final brand guide `PENDING` | `lib/brand-config.ts`, `app/globals.css` |
| Public domain | `hanami.cl` and optional `www.hanami.cl` | `moteconhuesillomirador.cl` and optional `www` | `lib/brand-config.ts`, Vercel/DNS |
| Contact email | `PENDING` | `PENDING` | `lib/brand-config.ts` and Resend config |
| Phone number | `PENDING` | `PENDING` | `lib/brand-config.ts` and location records |
| Address | `PENDING` | Existing value in code must be confirmed: Vicuña Mackenna Oriente 6.420, local 3, La Florida, Santiago | `lib/brand-config.ts` and location records |
| Opening hours | `PENDING` | `PENDING` | `lib/brand-config.ts` and location records |
| Instagram/social links | Existing Hanami Instagram; Mirador `PENDING` | `lib/brand-config.ts` |

Do not publish placeholder addresses, hours, phone numbers, prices, photographs, or email addresses. The current Mirador address is a supplied legacy value and requires operator confirmation before publication.

## Catalog, prices, and inventory

The repository contains the following catalog-shaped values in `data/products.ts`. They are useful source material for the operator, but they are not production approval and are not the operational database catalog. The referenced product photographs are not present under `public/`; do not publish these rows until the operator confirms the catalog and loads approved records into Supabase.

| Category | Products found in the repository | Repository price | Photo status |
| --- | --- | ---: | --- |
| Mochis | Mochi Anko; Mochi Matcha; Mochi Yuzu; Mochi Sakura; Mochi Cheesecake de Frambuesa; Mochi Cheesecake de Maracuyá; Mochi Cheesecake Oreo con Nutella; Mochi Cheesecake Brownie Manjar; Mochi Tiramisú; Mochi Bon O Bon; Mochi Oreo con Leche Condensada | CLP 3,000 each | Referenced paths are absent; replace with approved photographs |
| Taiyakis | Taiyaki Oreo; Taiyaki Anko; Taiyaki Pistacho; Taiyaki Nutella | CLP 3,500 each | Referenced paths are absent; replace with approved photographs |
| Onigiris | Onigiri Bulgogi; Onigiri Bimbap; Onigiri Kimchi Salteado; Onigiri Atún; Onigiri Atún Picante; Onigiri Salmón Asado | CLP 3,500 each | Referenced paths are absent; replace with approved photographs |

The onigiri entries also contain the options `Soya` and `Teriyaki`. Confirm whether those options, prices and product names remain current. The database and administrator product workflow are authoritative; do not run `supabase/seed.sql`, `supabase/hosted/seed_catalog_only.sql`, or `supabase/hosted/seed_multibrand_catalog_only.sql` against production because those files contain synthetic staging rows and locations.

Supply and approve these values in the production Supabase catalog; the UI reads the database catalog rather than treating `data/products.ts` as the operational source:

- Product name, description, SKU, category, active visibility, and brand visibility.
- Final CLP price and tax/business treatment for every product and variation.
- Product photograph path for every public product.
- Location-specific starting stock, reserved stock policy, and low-stock thresholds.
- Pickup eligibility by location and brand.
- Promotion codes, validity windows, limits, and eligible products/locations.

Initial location records and employee assignments must be created by an administrator through the application or the approved server-side provisioning process. Do not seed real employee credentials in Git or SQL files.

## Locations

| Location | Address | Hours | Phone | Hanami pickup | Mirador pickup | Inventory owner | Status |
| --- | --- | --- | --- | --- | --- | --- | --- |
| Vivo Imperio | `PENDING` | `PENDING` | `PENDING` | `PENDING` | `PENDING` | `PENDING` | `PENDING` |
| Mirador | `Vicuña Mackenna Oriente 6.420, local 3, La Florida, Santiago` (legacy value; confirm before publication) | `PENDING` | `PENDING` | `PENDING` | `PENDING` | `PENDING` | `PENDING` |

The location UUIDs currently represented by the application are documented in `lib/brand-config.ts`; operators must verify the production database IDs before assigning inventory or staff.

## Employees and administrator setup

- Initial administrator identity: `PENDING` operator-selected corporate account.
- Additional administrator identities: `PENDING`.
- POS employees: `PENDING`, with one or more explicit location assignments each.
- Deactivation owner and support contact: `PENDING`.
- Invitation/reset delivery process: Supabase Auth email configuration, `PENDING` verification.

Provision the first administrator through the secure authorized mechanism. Never send passwords through this document, Git, chat, or customer-facing email. Confirm that at least two approved administrators exist before normal operations, while preserving final-administrator protections.

## Loyalty

The loyalty program is disabled by default. If approved, supply:

- Program name: `PENDING`.
- Qualifying completed purchase rule: `PENDING`.
- Purchases required for reward: `PENDING`.
- Reward description and operational redemption terms: `PENDING`.
- Eligible brands/locations/products: `PENDING`.
- Cancellation/refund treatment: use the implemented reversal workflow; business policy `PENDING`.

Do not activate a campaign until the qualifying rule and reward are approved.

## Wholesale and Resend

Wholesale email is optional for the first release and remains disabled unless all values are configured:

- `RESEND_API_KEY`: operator secret store only.
- `WHOLESALE_EMAIL_FROM`: verified sender/domain, `PENDING`.
- `WHOLESALE_EMAIL_TO`: monitored wholesale inbox, `PENDING`.
- Reply-to/support mailbox and escalation owner: `PENDING`.

If these values are absent, the wholesale workflow must report configuration failure without exposing provider details; do not invent an email address.

## CRM, marketing and receipts

CRM sending is disabled by default. Supply and approve these values before
enabling any campaign or automated email:

| Value | Hanami | Mirador | Configure in |
| --- | --- | --- | --- |
| Marketing sender identity | PENDING | PENDING | HANAMI_MARKETING_FROM, MIRADOR_MARKETING_FROM |
| Transactional sender identity | PENDING | PENDING | HANAMI_EMAIL_FROM, MIRADOR_EMAIL_FROM |
| Public HTTPS base URL | PENDING | PENDING | HANAMI_PUBLIC_BASE_URL, MIRADOR_PUBLIC_BASE_URL |
| Campaign owner and approval contact | PENDING | PENDING | Operator runbook and admin audit |
| Standard campaign copy and unsubscribe language | PENDING | PENDING | Administrator campaign templates |

The operator must also supply server-only RESEND_API_KEY, RESEND_WEBHOOK_SECRET
and HANAMI_MARKETING_CRON_SECRET, configure the Resend webhook at
/api/webhooks/resend, and schedule /api/marketing/cron in the
America/Santiago timezone. Keep
HANAMI_MARKETING_SENDING_ENABLED=false,
HANAMI_TRANSACTIONAL_EMAIL_ENABLED=false and HANAMI_EMAIL_PROVIDER=mock until
domain verification, suppression, unsubscribe, webhook and spending-limit
checks are approved.

Birthday, first-purchase, inactivity, VIP and loyalty automation rules remain
inactive until the business owner supplies the qualifying event, campaign,
frequency, copy and coupon policy for each brand. Receipts are transactional
communications and remain independent of marketing consent. They are not SII
boletas or facturas; an SII issuance contract is still required for fiscal
documents.

## Domains and runtime configuration

Production values are supplied in Vercel encrypted environment configuration and the approved Supabase project, never committed here:

- `HANAMI_ENV=production`
- `VERCEL_ENV=production`
- `KLAP_ENV=disabled`
- `NEXT_PUBLIC_HANAMI_SANDBOX_CHECKOUT=false`
- Production `NEXT_PUBLIC_SUPABASE_URL` and publishable key.
- Production `SUPABASE_SECRET_KEY` in server-only storage.
- `HANAMI_RATE_LIMITING_ENABLED=true`.

Do not configure Klap keys, Klap URLs, `VERCEL_AUTOMATION_BYPASS_SECRET`, or TUU credentials for this release.

## Repository evidence that is already available

- Hanami display name: `Hanami`.
- Hanami logo: `public/images/hanami-logo.jpg`.
- Hanami Instagram: `https://www.instagram.com/hanami.heladeria/`.
- Mirador display name: `Mote con Huesillo Mirador`.
- Mirador legacy address: `Vicuña Mackenna Oriente 6.420, local 3, La Florida, Santiago`; this still requires confirmation.
- Location labels represented in the application: `Vivo Imperio` and `Mirador`.
- Public domains represented in the application: `hanami.cl` and `moteconhuesillomirador.cl`, with optional `www` hostnames.

These values are not a substitute for legal-name, location, hours, contact, catalog, inventory, or branding approval. No Mirador logo, Mirador social link, approved product photographs, phone numbers, business email addresses, opening hours, or wholesale mailbox were found in the repository.
