-- Local staging only: Klap checkout and CRM contact policy.

alter table public.customers
  alter column phone drop not null;

create unique index if not exists customers_email_lower_unique
  on public.customers (lower(email))
  where email is not null;
