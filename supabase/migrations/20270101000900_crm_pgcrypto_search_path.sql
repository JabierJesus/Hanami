-- CRM correction: Supabase installs pgcrypto functions in extensions.
-- Keep SECURITY DEFINER resolution explicit and least-privilege.
alter function public.enqueue_marketing_recipient_for_event(uuid, uuid, text, text)
  set search_path = public, extensions, pg_catalog;

alter function public.enqueue_marketing_campaign(uuid, text)
  set search_path = public, extensions, pg_catalog;
