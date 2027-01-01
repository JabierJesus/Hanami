# Wholesale Resend setup

Hanami and Mirador use one server-side inquiry form and one Resend workflow.
The current implementation does not create wholesale tables, quotations, CRM
records or brand-specific Resend accounts.

## Existing behavior

- Both storefronts submit to `/api/wholesale/inquiries`.
- The server derives the brand from the trusted hostname allowlist.
- Subjects are `[HANAMI] Nueva solicitud mayorista` or
  `[MIRADOR] Nueva solicitud mayorista`.
- The email body includes the originating brand, all requested fields and a
  plaintext alternative.
- Reply-To is the validated submitter email.
- Server validation enforces input limits, allowed inquiry/product values,
  required fields and date format.
- Requests are rate-limited and the honeypot returns success without sending.
- HTML values are escaped and duplicate clicks are disabled in the form while a
  request is in flight.
- Missing configuration returns a safe Spanish 503 message and does not send.

## Preview variables

Configure these as **server-only** Preview variables in `hanami-staging`:

```text
RESEND_API_KEY=<restricted Resend API key; operator supplies value>
WHOLESALE_EMAIL_FROM=<verified sender address; operator supplies value>
WHOLESALE_EMAIL_TO=<shared recipient inbox; operator supplies value>
```

Do not prefix these variables with `NEXT_PUBLIC_`, print their values, or place
them in the browser bundle. No real email was sent during this workstream.

## Hanami domain setup

1. In Resend, add and request verification for `hanami.cl`.
2. Copy the exact SPF/DKIM and any additional records shown by Resend; do not
   invent or pre-write DNS values.
3. Add the records at the DNS provider and wait for Resend verification.
4. Create a restricted API key limited to the verified sending domain and the
   minimum email-sending scope available in the Resend account.
5. Configure the three Preview variables above.
6. Send one approved synthetic inquiry to the shared inbox and verify the
   subject prefix, originating brand, Reply-To, HTML escaping and plaintext.
7. Remove or rotate the temporary key after the approved test if policy
   requires it.

## Mirador domain setup later

When `moteconhuesillomirador.cl` is purchased, verify it as an additional
Resend sending domain using the exact records supplied by Resend. The shared
recipient inbox and API account can remain unchanged. Configure a Mirador
sender identity only after the domain is verified; do not connect the public
domain or send real mail as part of this release candidate.
