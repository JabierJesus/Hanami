# Hosted Staging Candidate Checklist

Status: **candidate prepared, not deployed**.

The candidate source of truth is the reviewed working tree plus
`supabase/migrations/`. Schema snapshots, connector files and local tunnel
configuration are excluded by `.gitignore`. No commit or push is performed by
this checklist.

## 1. Git, secrets and candidate gate

Run without printing secret values:

```powershell
git status --short
git diff --check
git ls-files --stage
git ls-files '.env*'
git check-ignore -v .env.local .env.local.staging .mcp.json cloudflared/hanami-sandbox.yml
git grep -n -I -E 'KLAP_API_KEY=|SUPABASE_SECRET_KEY=|SUPABASE_ACCESS_TOKEN=|service_role|-----BEGIN|sk_live_|sb_secret_' -- . ':!package-lock.json'
git log --all --oneline --decorate -20
git log --all --name-only --pretty=format: | sort -u
```

Expected: no tracked `.env` files, credentials, private tunnel files, dumps or
personal-data exports. Review all `??` paths manually. Commit and push require
owner approval.

## 2. Supabase identity and migration gate

After the owner supplies the exact Hosted Staging project reference:

```powershell
$env:SUPABASE_STAGING_REF='<20-character-staging-project-ref>'
npx supabase link --project-ref $env:SUPABASE_STAGING_REF
npx supabase migration list --remote=$env:SUPABASE_STAGING_REF
npx supabase db push --remote=$env:SUPABASE_STAGING_REF --dry-run
```

Record the output and compare every pending migration with
`supabase/migrations/`. A mismatch, an already-applied modified migration or an
unexpected remote migration is a **staging blocker**. Only after explicit
approval of the dry-run:

```powershell
npx supabase db push --remote=$env:SUPABASE_STAGING_REF
npx supabase migration list --remote=$env:SUPABASE_STAGING_REF
```

The local read-only migration history contains only the baseline, and Git has
no prior history for the uncommitted migration files. Git cannot prove the
state of a persistent project; remote `migration list` plus owner confirmation
is authoritative.

## 3. Supabase Auth/RBAC and pg_cron

1. Create a project separate from production and record project ref,
   organization, region and dashboard URL (**staging blocker**).
2. Confirm the URL is `https://<ref>.supabase.co` and keys belong to that
   project (**staging blocker**).
3. Create staging Auth users manually and map only confirmed UUIDs to
   `admin_users`; never store passwords in SQL, Git or Vercel (**staging
   blocker**).
4. Enable `pg_cron` through the Hosted project and execute
   `supabase/hosted/expire_order_reservations.sql` once with a privileged
   operator session. Do not run it against the current local database.
5. Verify jobs and history:

```sql
select jobid, jobname, schedule, active
from cron.job
where jobname in ('hanami-expire-reservations','hanami-clean-rate-limits',
                  'hanami-reconcile-maintenance');

select j.jobname, r.status, r.start_time, r.end_time, r.return_message
from cron.job j
join cron.job_run_details r on r.jobid=j.jobid
where j.jobname in ('hanami-expire-reservations','hanami-clean-rate-limits',
                    'hanami-reconcile-maintenance')
order by r.start_time desc limit 60;
```

Missing jobs or failed runs are **staging blockers**. Local Postgres does not
include pg_cron, so this remains a Hosted-only validation.

## 4. Vercel Preview and Klap Sandbox

1. Link the intended Vercel project without deploying:

```powershell
npx vercel login
npx vercel link
```

2. Add only Preview variables from `.env.example`; require
   `HANAMI_ENV=staging`, `VERCEL_ENV=preview`, `KLAP_ENV=sandbox` and the exact
   official Sandbox API origin. Never add production Klap credentials.
3. Confirm `KLAP_WEBHOOK_BASE_URL` is stable HTTPS and reaches the intended
   Preview deployment.
4. Review Deployment Protection. Do not disable it globally. The owner must
   approve a path-scoped exception or an officially supported webhook-compatible
   bypass for `/api/webhooks/klap`; otherwise webhook validation is a **staging
   blocker**.
5. Run the existing Klap Sandbox flow and confirm invalid signatures fail while
   valid callbacks do not depend on the invalid-webhook limiter.

## 5. Final staging and production gates

1. Validate PostgREST HTTP with anon, authenticated, POS and admin sessions
   (**staging blocker**).
2. Run disposable SQL/security tests and Hosted E2E tests with synthetic data
   (**staging blocker**).
3. Verify checkout is enabled only for staging Sandbox and fails closed when
   `HANAMI_ENV=production` or `VERCEL_ENV=production`.
4. Verify no real Klap credentials or fallback endpoints exist.
5. Obtain owner approval for Preview deployment, webhook exposure and test
   orders (**staging blocker**).
6. Production remains blocked until official Klap contracts,
   production-credential separation, backups/restore, alert ownership,
   CAPTCHA/rate-limit policy and rollback approval are signed off.
