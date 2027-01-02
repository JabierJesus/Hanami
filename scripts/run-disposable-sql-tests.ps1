$ErrorActionPreference = "Stop"
$dbName = "hanami_phase2b_ci_" + [guid]::NewGuid().ToString("N")
$created = $false
$schema = Join-Path (Split-Path -Parent $PSScriptRoot) "supabase\migrations\00000000000000_remote_public_baseline.sql"
$migrationFiles = @(
  "supabase\migrations\20261215000100_customer_contact_policy.sql",
  "supabase\migrations\20261216000010_verify_baseline_rbac.sql",
  "supabase\migrations\20261216000100_phase1_payment_infrastructure.sql",
  "supabase\migrations\20261216000200_allow_approved_expired_reservation_fulfillment.sql",
  "supabase\migrations\20261216000300_phase2b_operational_resilience.sql",
  "supabase\migrations\20261216000400_harden_legacy_database_privileges.sql"
)

function Get-HanamiLocalFinancialSnapshot {
  $tables = 'orders','order_items','payments','payment_events','inventory_movements'
  foreach ($table in $tables) {
    $sql = "begin read only; select count(*),md5(string_agg(h,'' order by h)) from (select md5(to_jsonb(t)::text) h from public.$table t) s; rollback;"
    $result = docker exec supabase_db_hanami psql -X -qAt -U postgres -d postgres -v ON_ERROR_STOP=1 -c $sql
    if ($LASTEXITCODE -ne 0 -or !$result) { throw "Unable to verify local $table." }
    "$table=$result"
  }
}

$context = docker context inspect --format '{{.Endpoints.docker.Host}}'
if ($LASTEXITCODE -ne 0 -or $env:DOCKER_HOST -or $context -notmatch '^(npipe:/*\./pipe/(dockerDesktopLinuxEngine|docker_engine)|unix:///var/run/docker\.sock)$') {
  throw "Expected a local Docker engine."
}
$running = docker inspect --type container --format '{{.State.Running}}' supabase_db_hanami
if ($LASTEXITCODE -ne 0 -or $running -ne 'true') { throw "Local Supabase Docker container unavailable." }
$before = Get-HanamiLocalFinancialSnapshot
try {
  docker exec supabase_db_hanami psql -U postgres -d postgres -v ON_ERROR_STOP=1 -c "create database $dbName template template0" | Out-Null
  if ($LASTEXITCODE -ne 0) { throw "Could not create disposable database." }
  $created = $true
  $bootstrap = @'
create extension if not exists pgcrypto;
do $roles$
begin
  if (select count(*) from pg_roles where rolname in ('anon','authenticated','service_role')) <> 3 then
    raise exception 'Local Supabase roles required';
  end if;
end
$roles$;
create schema auth;
create table auth.users(id uuid primary key,email text);
create function auth.uid() returns uuid language sql stable as 'select null::uuid';
'@
  $bootstrap | docker exec -i supabase_db_hanami psql -U postgres -d $dbName -v ON_ERROR_STOP=1 | Out-Null
  if ($LASTEXITCODE -ne 0) { throw "Could not bootstrap synthetic Auth schema." }
  Get-Content -Raw -LiteralPath $schema | docker exec -i supabase_db_hanami psql -U postgres -d $dbName -v ON_ERROR_STOP=1 | Out-Null
  if ($LASTEXITCODE -ne 0) { throw "Baseline import failed." }
  foreach ($file in $migrationFiles) {
    $path = Join-Path (Split-Path -Parent $PSScriptRoot) $file
    Get-Content -Raw -LiteralPath $path | docker exec -i supabase_db_hanami psql -U postgres -d $dbName -v ON_ERROR_STOP=1 | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "Migration failed: $file" }
  }
  $seedPath = Join-Path (Split-Path -Parent $PSScriptRoot) "supabase\seed.sql"
  Get-Content -Raw -LiteralPath $seedPath | docker exec -i supabase_db_hanami psql -U postgres -d $dbName -v ON_ERROR_STOP=1 | Out-Null
  if ($LASTEXITCODE -ne 0) { throw "Synthetic seed failed." }
  $phase3dMigrationPath = Join-Path (Split-Path -Parent $PSScriptRoot) "supabase\migrations\20270101000100_phase3d_multibrand.sql"
  Get-Content -Raw -LiteralPath $phase3dMigrationPath | docker exec -i supabase_db_hanami psql -U postgres -d $dbName -v ON_ERROR_STOP=1 | Out-Null
  if ($LASTEXITCODE -ne 0) { throw "Phase 3D migration failed." }
  $phase3dLifecycleMigrationPath = Join-Path (Split-Path -Parent $PSScriptRoot) "supabase\migrations\20270101000200_payment_late_approval_status_correction.sql"
  Get-Content -Raw -LiteralPath $phase3dLifecycleMigrationPath | docker exec -i supabase_db_hanami psql -U postgres -d $dbName -v ON_ERROR_STOP=1 | Out-Null
  if ($LASTEXITCODE -ne 0) { throw "Phase 3D lifecycle migration failed." }
  $tuuTerminalMigrationPath = Join-Path (Split-Path -Parent $PSScriptRoot) "supabase\migrations\20270101000300_tuu_terminal_foundation.sql"
  Get-Content -Raw -LiteralPath $tuuTerminalMigrationPath | docker exec -i supabase_db_hanami psql -U postgres -d $dbName -v ON_ERROR_STOP=1 | Out-Null
  if ($LASTEXITCODE -ne 0) { throw "TUU terminal foundation migration failed." }
  foreach ($securityMigration in '20270101000400_pos_transaction_attempts.sql','20270101000500_internal_operations.sql','20270101000600_security_remediation_contracts.sql','20270101000700_crm_marketing_automation.sql','20270101000800_loyalty_customer_access.sql','20270101000900_crm_pgcrypto_search_path.sql') {
    $securityMigrationPath = Join-Path (Split-Path -Parent $PSScriptRoot) "supabase\migrations\$securityMigration"
    Get-Content -Raw -LiteralPath $securityMigrationPath | docker exec -i supabase_db_hanami psql -U postgres -d $dbName -v ON_ERROR_STOP=1 | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "Security remediation migration failed: $securityMigration" }
  }
  $phase1Path = Join-Path (Split-Path -Parent $PSScriptRoot) "KLAP_PHASE1_STAGING_TESTS.sql"
  Get-Content -Raw -LiteralPath $phase1Path | docker exec -i supabase_db_hanami psql -U postgres -d $dbName -v ON_ERROR_STOP=1 | Out-Null
  if ($LASTEXITCODE -ne 0) { throw "Phase 1 SQL tests failed." }
  $testPath = Join-Path (Split-Path -Parent $PSScriptRoot) "supabase\tests\phase2b_operational_resilience.sql"
  Get-Content -Raw -LiteralPath $testPath | docker exec -i supabase_db_hanami psql -U postgres -d $dbName -v ON_ERROR_STOP=1 | Out-Null
  if ($LASTEXITCODE -ne 0) { throw "Phase 2B SQL tests failed." }
  $securityPath = Join-Path (Split-Path -Parent $PSScriptRoot) "supabase\tests\security_regression.sql"
  Get-Content -Raw -LiteralPath $securityPath | docker exec -i supabase_db_hanami psql -U postgres -d $dbName -v ON_ERROR_STOP=1 | Out-Null
  if ($LASTEXITCODE -ne 0) { throw "Security regression tests failed." }
  $securityRemediationPath = Join-Path (Split-Path -Parent $PSScriptRoot) "supabase\tests\security_remediation_contracts.sql"
  Get-Content -Raw -LiteralPath $securityRemediationPath | docker exec -i supabase_db_hanami psql -U postgres -d $dbName -v ON_ERROR_STOP=1 | Out-Null
  if ($LASTEXITCODE -ne 0) { throw "Security remediation contract tests failed." }
  $crmMarketingPath = Join-Path (Split-Path -Parent $PSScriptRoot) "supabase\tests\crm_marketing_regression.sql"
  Get-Content -Raw -LiteralPath $crmMarketingPath | docker exec -i supabase_db_hanami psql -U postgres -d $dbName -v ON_ERROR_STOP=1 | Out-Null
  if ($LASTEXITCODE -ne 0) { throw "CRM marketing regression tests failed." }
  $posConcurrencyPath = Join-Path (Split-Path -Parent $PSScriptRoot) "supabase\tests\security_remediation_concurrency.sql"
  $posJobs = 1..8 | ForEach-Object {
    Start-Job -ScriptBlock {
      param($database, $sqlFile)
      Get-Content -Raw -LiteralPath $sqlFile | docker exec -i supabase_db_hanami psql -U postgres -d $database -At -v ON_ERROR_STOP=1
    } -ArgumentList $dbName,$posConcurrencyPath
  }
  $posResults = $posJobs | ForEach-Object { Receive-Job -Job $_ -Wait -AutoRemoveJob }
  if (@($posResults | Where-Object { $_ -match 'orderId|recovered|status' }).Count -ne 8) { throw "POS concurrency test did not produce eight responses." }
  $posState = docker exec supabase_db_hanami psql -U postgres -d $dbName -At -v ON_ERROR_STOP=1 -c "select count(*), count(order_id) from public.pos_transaction_attempts where idempotency_key='security-concurrent-pos-key';"
  if ($LASTEXITCODE -ne 0 -or $posState -notmatch '^1\|1$') { throw "POS concurrency test did not leave one durable attempt/order: $posState" }
  $adminSetupPath = Join-Path (Split-Path -Parent $PSScriptRoot) "supabase\tests\security_remediation_admin_setup.sql"
  Get-Content -Raw -LiteralPath $adminSetupPath | docker exec -i supabase_db_hanami psql -U postgres -d $dbName -v ON_ERROR_STOP=1 | Out-Null
  if ($LASTEXITCODE -ne 0) { throw "Administrator concurrency setup failed." }
  $adminJobs = @(
    (Join-Path (Split-Path -Parent $PSScriptRoot) "supabase\tests\security_remediation_admin_deactivation_one.sql"),
    (Join-Path (Split-Path -Parent $PSScriptRoot) "supabase\tests\security_remediation_admin_deactivation_two.sql")
  ) | ForEach-Object {
    Start-Job -ScriptBlock {
      param($database, $sqlFile)
      Get-Content -Raw -LiteralPath $sqlFile | docker exec -i supabase_db_hanami psql -U postgres -d $database -At -v ON_ERROR_STOP=1 2>&1
    } -ArgumentList $dbName, $_
  }
  $adminResults = $adminJobs | ForEach-Object { Receive-Job -Job $_ -Wait -AutoRemoveJob }
  $activeAdminCount = docker exec supabase_db_hanami psql -U postgres -d $dbName -At -v ON_ERROR_STOP=1 -c "select count(*) from public.admin_users where user_id in ('cccccccc-cccc-4ccc-8ccc-cccccccccccc','dddddddd-dddd-4ddd-8ddd-dddddddddddd') and role='admin' and active;"
  if ($LASTEXITCODE -ne 0 -or $activeAdminCount.Trim() -ne '1') {
    $adminState = docker exec supabase_db_hanami psql -U postgres -d $dbName -At -v ON_ERROR_STOP=1 -c "select user_id,role,active from public.admin_users order by user_id;"
    throw "Final administrator concurrency test failed: $activeAdminCount / $adminResults / state=$adminState"
  }
  foreach ($suite in 'privilege_regression.sql','fulfillment_reservation_regression.sql') {
    $path = Join-Path (Split-Path -Parent $PSScriptRoot) "supabase\tests\$suite"
    Get-Content -Raw -LiteralPath $path | docker exec -i supabase_db_hanami psql -U postgres -d $dbName -v ON_ERROR_STOP=1 | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "SQL regression failed: $suite" }
  }
  $phase3dPath = Join-Path (Split-Path -Parent $PSScriptRoot) "supabase\tests\phase3d_multibrand.sql"
  Get-Content -Raw -LiteralPath $phase3dPath | docker exec -i supabase_db_hanami psql -U postgres -d $dbName -v ON_ERROR_STOP=1 | Out-Null
  if ($LASTEXITCODE -ne 0) { throw "Phase 3D SQL regression failed." }
  $phase3dLifecycleTestPath = Join-Path (Split-Path -Parent $PSScriptRoot) "supabase\tests\phase3d_payment_lifecycle.sql"
  Get-Content -Raw -LiteralPath $phase3dLifecycleTestPath | docker exec -i supabase_db_hanami psql -U postgres -d $dbName -v ON_ERROR_STOP=1 | Out-Null
  if ($LASTEXITCODE -ne 0) { throw "Phase 3D payment lifecycle regression failed." }
  $tuuTerminalTestPath = Join-Path (Split-Path -Parent $PSScriptRoot) "supabase\tests\tuu_terminal_foundation.sql"
  Get-Content -Raw -LiteralPath $tuuTerminalTestPath | docker exec -i supabase_db_hanami psql -U postgres -d $dbName -v ON_ERROR_STOP=1 | Out-Null
  if ($LASTEXITCODE -ne 0) { throw "TUU terminal foundation regression failed." }
  $closurePath = Join-Path (Split-Path -Parent $PSScriptRoot) "supabase\tests\phase2c_operational_closure.sql"
  Get-Content -Raw -LiteralPath $closurePath | docker exec -i supabase_db_hanami psql -U postgres -d $dbName -v ON_ERROR_STOP=1 | Out-Null
  if ($LASTEXITCODE -ne 0) { throw "Phase 2C operational closure tests failed." }

  $claimSetup = @'
insert into public.orders(order_type,payment_method,total,status,location_id,order_channel,
  payment_status,reservation_status,reservation_expires_at)
values('retiro','tarjeta',1900,'pending',null,'online','unknown','reserved',now()+interval '30 minutes')
returning id \gset
insert into public.payments(order_id,attempt_number,idempotency_key,amount,status,
  unknown_at,unknown_reason,requires_reconciliation,reconciliation_reason)
values(:'id',1,'phase2c-concurrent-idempotency',1900,'unknown',now(),
  'phase2c concurrent setup',true,'provider_outcome_unknown');
'@
  $claimSetup | docker exec -i supabase_db_hanami psql -U postgres -d $dbName -v ON_ERROR_STOP=1 | Out-Null
  if ($LASTEXITCODE -ne 0) { throw "Phase 2C concurrency setup failed." }

  $claimPath = Join-Path (Split-Path -Parent $PSScriptRoot) "supabase\tests\phase2c_claim_concurrency.sql"
  $claimJobs = 1..8 | ForEach-Object {
    Start-Job -ScriptBlock {
      param($database, $sqlFile)
      Get-Content -Raw -LiteralPath $sqlFile | docker exec -i supabase_db_hanami psql -U postgres -d $database -At -v ON_ERROR_STOP=1
    } -ArgumentList $dbName,$claimPath
  }
  $claimResults = $claimJobs | ForEach-Object { Receive-Job -Job $_ -Wait -AutoRemoveJob }
  $claimedRows = @($claimResults | Where-Object { $_ -match '^[0-9a-f-]+\|phase2c-concurrent-worker$' }).Count
  if ($claimedRows -ne 1) { throw "Concurrent SKIP LOCKED claim expected one row, got $claimedRows." }

  $schedulerPath = Join-Path (Split-Path -Parent $PSScriptRoot) "supabase\tests\phase2c_scheduler_concurrency.sql"
  $lockJob = Start-Job -ScriptBlock {
    param($database)
    "begin; select pg_advisory_xact_lock(hashtextextended('hanami.payment_reconciliation_maintenance',0)); select pg_sleep(5); commit;" |
      docker exec -i supabase_db_hanami psql -U postgres -d $database -At -v ON_ERROR_STOP=1
  } -ArgumentList $dbName
  Start-Sleep -Seconds 1
  $schedulerJobs = 1..8 | ForEach-Object {
    Start-Job -ScriptBlock {
      param($database, $sqlFile)
      Get-Content -Raw -LiteralPath $sqlFile | docker exec -i supabase_db_hanami psql -U postgres -d $database -At -v ON_ERROR_STOP=1
    } -ArgumentList $dbName,$schedulerPath
  }
  $schedulerResults = $schedulerJobs | ForEach-Object { Receive-Job -Job $_ -Wait -AutoRemoveJob }
  Receive-Job -Job $lockJob -Wait -AutoRemoveJob | Out-Null
  $skippedSchedulers = @($schedulerResults | Where-Object { $_ -match '"status": "skipped"|"status":"skipped"' }).Count
  if ($skippedSchedulers -lt 1) { throw "Concurrent scheduler execution did not observe the advisory lock." }
  $concurrencyPath = Join-Path (Split-Path -Parent $PSScriptRoot) "supabase\tests\phase2b_rate_limit_concurrency.sql"
  $jobs = 1..8 | ForEach-Object {
    Start-Job -ScriptBlock {
      param($database, $sqlFile)
      Get-Content -Raw -LiteralPath $sqlFile | docker exec -i supabase_db_hanami psql -U postgres -d $database -At -v ON_ERROR_STOP=1
    } -ArgumentList $dbName,$concurrencyPath
  }
  $results = $jobs | ForEach-Object { Receive-Job -Job $_ -Wait -AutoRemoveJob }
  $allowedCount = @($results | Where-Object { $_ -match '^t\|' }).Count
  if ($allowedCount -ne 1) { throw "Concurrent rate-limit test expected one allowed request, got $allowedCount." }
  Write-Host "Phase 2C disposable SQL closure, Phase 2B and security tests passed ($dbName)."
} finally {
  if ($created) {
    docker exec supabase_db_hanami psql -U postgres -d postgres -v ON_ERROR_STOP=1 -c "drop database if exists $dbName;" | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "Could not remove disposable database $dbName." }
  }
  if (Compare-Object $before (Get-HanamiLocalFinancialSnapshot)) {
    throw "Local financial records changed during validation. Investigate concurrent writers."
  }
}
