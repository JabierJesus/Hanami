<!-- BEGIN:nextjs-agent-rules -->

## This is NOT the Next.js you know

This version has breaking changes — APIs, conventions, and file structure may all differ from your training data. Read the relevant guide in `node_modules/next/dist/docs/` (resolved from this file's directory; in monorepos the `next` package may not be visible from the repo root) before writing any code. Heed deprecation notices.

This block is written and re-added by `next dev` — verify at `node_modules/next/dist/server/lib/generate-agent-files.js`. Removing it from a diff only re-creates the uncommitted change; committing it with your work keeps the tree clean.

<!-- END:nextjs-agent-rules -->

# Hanami project instructions

## Project overview

Hanami is a Spanish-language food e-commerce and pickup application for mochi,
taiyaki, onigiri, and related products. It is a Next.js 16 App Router project
using React 19, TypeScript, Tailwind CSS v4, and Supabase.

## Architecture

- `app/` contains App Router pages, layouts, and Route Handlers.
- `components/` contains reusable client components, including the cart and
  product cards.
- `lib/` contains Supabase clients and authentication helpers.
- `data/` contains the small amount of static product/type data still used by
  the UI.
- `public/` contains branding, product, promotion, and sound assets.
- Supabase is the source of truth for products, categories, locations,
  inventory, customers, orders, order items, promotions, and privacy requests.
  Database functions are called through RPCs; schema/migrations are not stored
  in this repository.

## Main flows

- Storefront: `/`, `/menu`, `/pedido`, `/checkout`, `/confirmacion`, plus
  informational pages.
- Storefront data: `/api/products` reads active inventory/products/categories by
  location. The cart is in-memory React state in `CartProvider`.
- Checkout: `/api/promotions/apply` validates promotions, then `/api/orders`
  creates/updates a customer and calls the `create_online_order` RPC. The
  current checkout records `tarjeta` or `transferencia` as a payment method;
  there is no external payment provider integration yet.
- Order tracking: `/api/orders/[orderId]` exposes limited order status data for
  up to 48 hours after creation.
- Admin: `/admin/login` uses Supabase password authentication. The dashboard
  covers orders, POS, inventory, products/categories, and promotions. Admin
  Route Handlers use `requireAdmin()` before using the server Supabase client.
- POS: `/api/admin/pos` creates in-store orders through `create_pos_order` and
  currently accepts only cash or bank transfer.
- Inventory: stock changes and cancellation use database RPCs so stock
  movements can be transactional.

## Conventions

- Use TypeScript and strict typing; preserve the `@/*` import alias.
- Keep customer-facing copy in Spanish and preserve the existing visual style.
- Prefer Server Components by default; add `"use client"` only for interactive
  UI, browser APIs, or client state.
- Route Handlers should validate untrusted input, return appropriate HTTP
  status codes, and avoid exposing database errors or secrets to clients.
- Recalculate prices, discounts, stock, and payment state on the server or in
  trusted Supabase functions. Never trust cart totals or payment callbacks from
  the browser.
- Keep service-role/secret Supabase credentials server-only. Use the SSR client
  for session-aware authentication and browser client for browser auth.
- Do not modify Supabase schema, RPCs, or existing business behavior without
  explicit approval and a documented migration/rollback plan.
- Keep route and component responsibilities focused; avoid adding a new global
  dependency when an existing project primitive is sufficient.

## Verification

- Before code changes, read the relevant Next.js guidance in
  `node_modules/next/dist/docs/` as required by the generated block above.
- Run `npm run lint` for code changes and `npm run build` when routing,
  environment handling, or production behavior changes.
- Do not commit `.env.local` values. Treat `SUPABASE_SECRET_KEY` as a server-only
  secret.

## Current security and completeness warnings

- `requireAdmin()` currently verifies that a user has valid Supabase claims,
  but does not verify an explicit admin role/allowlist. Confirm the intended
  authorization model before changing admin functionality.
- `supabaseServer` uses the secret key for public product, promotion, order,
  and tracking endpoints. This bypasses RLS, so every public query and RPC must
  remain tightly validated and narrowly selected.
- Public order creation and promotion application have no visible rate limit,
  idempotency key, or abuse protection.
- Public order tracking is authorized by possession of an order UUID and has a
  48-hour window; review whether a separate tracking token is required.
- Payment is not yet confirmed by a provider. Klap integration must separate
  order creation/payment intent from paid fulfillment and use signed server-side
  webhooks or provider verification.
- The repository contains no database migrations/schema snapshot, so Supabase
  RPC signatures, constraints, RLS policies, and payment columns must be
  inspected in the connected project before implementation.

<!-- BEGIN:nextjs-agent-upgrade -->

## Next.js upgrade reminders

Upgrade reminders emitted by this project's installed Next.js CLI during `next dev` or `next build` are part of the `experimental.agentUpgrade` workflow. Follow these reminders' instructions while respecting user instructions declining upgrades.

<!-- END:nextjs-agent-upgrade -->
