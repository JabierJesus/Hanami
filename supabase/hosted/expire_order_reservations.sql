-- Run once in a hosted staging Supabase SQL editor after enabling pg_cron.
-- This is intentionally not a migration: scheduler installation is project
-- configuration and must be performed by an operator for the target project.
select cron.unschedule(jobid)
from cron.job
where jobname='hanami-expire-reservations';

select cron.unschedule(jobid)
from cron.job
where jobname in ('hanami-clean-rate-limits','hanami-reconcile-maintenance');

select cron.schedule(
  'hanami-expire-reservations',
  '* * * * *',
  $$select public.expire_order_reservations();$$
);

select cron.schedule(
  'hanami-clean-rate-limits',
  '15 * * * *',
  $$select public.cleanup_rate_limit_buckets();$$
);

select cron.schedule(
  'hanami-reconcile-maintenance',
  '*/5 * * * *',
  $$select public.maintain_payment_reconciliation_queue('pg_cron');$$
);

select jobid,jobname,schedule,active
from cron.job
where jobname in ('hanami-expire-reservations','hanami-clean-rate-limits','hanami-reconcile-maintenance');
