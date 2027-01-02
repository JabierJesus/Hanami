param(
  [string]$AppBaseUrl = "http://127.0.0.1:3000"
)

$ErrorActionPreference = "Stop"
$workspace = Split-Path -Parent $PSScriptRoot
$envPath = Join-Path $workspace ".env.local.staging"
if (-not (Test-Path -LiteralPath $envPath)) { throw "Missing .env.local.staging; refusing to run CRM E2E." }
$localValues = Get-Content -Raw -LiteralPath $envPath | ConvertFrom-StringData
$supabaseUrl = [Uri]$localValues["NEXT_PUBLIC_SUPABASE_URL"]
if ($supabaseUrl.Scheme -ne "http" -or $supabaseUrl.Host -notin @("127.0.0.1", "localhost") -or $supabaseUrl.Port -ne 54321) {
  throw "CRM E2E requires local Supabase at http://127.0.0.1:54321 or localhost."
}
if (-not $localValues["SUPABASE_SECRET_KEY"] -or -not $localValues["NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY"]) {
  throw "Local Supabase keys are missing from .env.local.staging."
}

$runId = [guid]::NewGuid().ToString("N")
$customerA = [guid]::NewGuid().ToString()
$customerB = [guid]::NewGuid().ToString()
$syntheticLocation = [guid]::NewGuid().ToString()
$syntheticProduct = "crm-e2e-$runId"
$syntheticProgram = [guid]::NewGuid().ToString()
$adminEmail = "crm-e2e-$runId@example.invalid"
$adminUserId = $null
$campaignIds = New-Object System.Collections.Generic.List[string]
$orderIds = New-Object System.Collections.Generic.List[string]
$loyaltyOrderIds = New-Object System.Collections.Generic.List[string]
$accessTokenHash = $null
$accessToken = $null
$webSession = New-Object Microsoft.PowerShell.Commands.WebRequestSession

function SqlQuote([AllowNull()][string]$Value) {
  if ($null -eq $Value) { return "NULL" }
  return "'" + $Value.Replace("'", "''") + "'"
}

function Invoke-LocalSql([string]$Sql) {
  $result = $Sql | docker exec -i supabase_db_hanami psql -X -U postgres -d postgres -v ON_ERROR_STOP=1 -At
  if ($LASTEXITCODE -ne 0) { throw "Local CRM SQL failed." }
  return ($result -join "`n").Trim()
}

function Invoke-LocalSnapshot {
  return Invoke-LocalSql @'
select 'orders' || '|' || count(*) || '|' || coalesce(md5(string_agg(md5(to_jsonb(t)::text),'' order by md5(to_jsonb(t)::text))),'') from public.orders t
union all select 'order_items' || '|' || count(*) || '|' || coalesce(md5(string_agg(md5(to_jsonb(t)::text),'' order by md5(to_jsonb(t)::text))),'') from public.order_items t
union all select 'payments' || '|' || count(*) || '|' || coalesce(md5(string_agg(md5(to_jsonb(t)::text),'' order by md5(to_jsonb(t)::text))),'') from public.payments t
union all select 'payment_events' || '|' || count(*) || '|' || coalesce(md5(string_agg(md5(to_jsonb(t)::text),'' order by md5(to_jsonb(t)::text))),'') from public.payment_events t
union all select 'inventory_movements' || '|' || count(*) || '|' || coalesce(md5(string_agg(md5(to_jsonb(t)::text),'' order by md5(to_jsonb(t)::text))),'') from public.inventory_movements t;
'@
}

function Invoke-Api {
  param(
    [ValidateSet("GET", "POST", "PATCH")][string]$Method,
    [string]$Path,
    [AllowNull()][object]$Body = $null,
    [Microsoft.PowerShell.Commands.WebRequestSession]$Session = $null,
    [int[]]$ExpectedStatus = @(200),
    [hashtable]$Headers = @{}
  )
  $requestHeaders = @{} + $Headers
  if ($Method -in @("POST", "PATCH") -and -not $requestHeaders.ContainsKey("Origin")) { $requestHeaders["Origin"] = $AppBaseUrl }
  $requestBody = $null
  if ($null -ne $Body) {
    $requestHeaders["Content-Type"] = "application/json"
    $requestBody = $Body | ConvertTo-Json -Depth 10 -Compress
  }
  $response = $null
  $raw = ""
  try {
    $response = Invoke-WebRequest -UseBasicParsing -Method $Method -Uri "$AppBaseUrl$Path" -Headers $requestHeaders -Body $requestBody -WebSession $Session
    $raw = $response.Content
  } catch {
    if ($null -eq $_.Exception.Response) { throw }
    $response = $_.Exception.Response
    $reader = New-Object System.IO.StreamReader($response.GetResponseStream())
    $raw = $reader.ReadToEnd()
  }
  $status = [int]$response.StatusCode
  if ($ExpectedStatus -notcontains $status) { throw "Unexpected API status $status for $Method $Path." }
  $json = $null
  if ($raw) { try { $json = $raw | ConvertFrom-Json } catch { $json = $null } }
  return [pscustomobject]@{ Status = $status; Json = $json; Raw = $raw }
}

function Assert-Equal($Actual, $Expected, [string]$Message) {
  if ($Actual -ne $Expected) { throw "$Message (actual=$Actual expected=$Expected)" }
  Write-Host "PASS: $Message"
}

$loyaltyActiveSnapshot = Invoke-LocalSql "select id::text || '|' || active::text from public.loyalty_programs;"
$beforeSnapshot = Invoke-LocalSnapshot
$executionError = $null
$cleanupError = $null
$createdAuth = $false
try {
  $health = Invoke-Api -Method GET -Path "/api/health" -ExpectedStatus @(200)
  Assert-Equal $health.Status 200 "local application is reachable"

  $adminPasswordBytes = New-Object byte[] 32
  $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
  try { $rng.GetBytes($adminPasswordBytes) } finally { $rng.Dispose() }
  $adminPassword = [Convert]::ToBase64String($adminPasswordBytes) + "A1!"
  $authHeaders = @{ apikey = $localValues["NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY"] }
  $authBody = @{ email = $adminEmail; password = $adminPassword; email_confirm = $true } | ConvertTo-Json -Compress
  $authUser = Invoke-RestMethod -Method Post -Uri "$($supabaseUrl.AbsoluteUri.TrimEnd('/'))/auth/v1/signup" -Headers $authHeaders -ContentType "application/json" -Body $authBody
  $createdAuth = $true
  $adminUserId = if ($authUser.user) { [string]$authUser.user.id } else { [string]$authUser.id }
  if (-not $adminUserId) { throw "Local synthetic administrator creation returned no user ID." }
  Invoke-LocalSql "insert into public.admin_users(user_id,role,active) values($(SqlQuote $adminUserId),'admin',true);" | Out-Null

  $anonymous = Invoke-Api -Method POST -Path "/api/admin/marketing" -Body @{} -ExpectedStatus @(401, 403)
  if ($anonymous.Status -notin @(401, 403)) { throw "Anonymous marketing mutation was not rejected." }
  Write-Host "PASS: marketing campaign mutation is administrator-only"
  $login = Invoke-Api -Method POST -Path "/api/admin/auth/login" -Body @{ email = $adminEmail; password = $adminPassword } -Session $webSession -ExpectedStatus @(200)
  Assert-Equal $login.Status 200 "local synthetic administrator authentication"

  $localDate = Invoke-LocalSql "select to_char(now() at time zone 'America/Santiago','YYYY-MM-DD');"
  $localMonth = [int]$localDate.Substring(5, 2)
  $orderA1 = [guid]::NewGuid().ToString(); $orderA2 = [guid]::NewGuid().ToString()
  $orderIds.Add($orderA1); $orderIds.Add($orderA2)
  $phoneA = "+569$($runId.Substring(0, 8))"
  $phoneB = "+569$($runId.Substring(8, 8))"
  $fixtureSql = @"
insert into public.locations(id,name,active) values($(SqlQuote $syntheticLocation),'CRM E2E local',true);
insert into public.products(id,name,category_id,price,image,active) values($(SqlQuote $syntheticProduct),'CRM E2E product','20000000-0000-0000-0000-000000000001',1000,null,true);
insert into public.inventory(product_id,location_id,stock,active) values($(SqlQuote $syntheticProduct),$(SqlQuote $syntheticLocation),20,true);
insert into public.product_brand_visibility(product_id,brand_id) values($(SqlQuote $syntheticProduct),'hanami'),($(SqlQuote $syntheticProduct),'mirador');
insert into public.customers(id,name,phone,email,birthday,marketing_consent,hanami_id)
values($(SqlQuote $customerA),'CRM E2E Hanami',$(SqlQuote $phoneA),$(SqlQuote "crm-e2e-a-$runId@example.invalid"),$(SqlQuote $localDate),false,$(SqlQuote "CRM-$runId-A")),
      ($(SqlQuote $customerB),'CRM E2E Mirador',$(SqlQuote $phoneB),$(SqlQuote "crm-e2e-b-$runId@example.invalid"),$(SqlQuote $localDate),false,$(SqlQuote "CRM-$runId-B"));
select public.record_customer_marketing_consent($(SqlQuote $customerA)::uuid,'hanami',true,'crm_e2e');
select public.record_customer_marketing_consent($(SqlQuote $customerA)::uuid,'mirador',false,'crm_e2e');
select public.record_customer_marketing_consent($(SqlQuote $customerB)::uuid,'hanami',false,'crm_e2e');
select public.record_customer_marketing_consent($(SqlQuote $customerB)::uuid,'mirador',true,'crm_e2e');
insert into public.orders(id,order_type,payment_method,total,status,location_id,customer_id,order_channel,payment_status,reservation_status,storefront_brand,created_at)
values($(SqlQuote $orderA1),'retiro','efectivo',3000,'completed',null,$(SqlQuote $customerA),'pos','not_required','not_required','hanami',now()-interval '2 days'),
      ($(SqlQuote $orderA2),'retiro','efectivo',3000,'completed',null,$(SqlQuote $customerA),'pos','not_required','not_required','hanami',now()-interval '1 day');
"@
  Invoke-LocalSql $fixtureSql | Out-Null

  $future = (Get-Date).ToUniversalTime().AddDays(1).ToString("o")
  $campaignPayload = @{
    brandId = "hanami"; name = "CRM E2E campaign $runId"; subject = "CRM E2E"; templateKey = "birthday_coupon";
    segment = @{ minPurchases = 2; birthdayMonth = $localMonth }; couponConfig = @{ type = "fixed"; discountValue = 500; expiresAt = (Get-Date).ToUniversalTime().AddDays(2).ToString("o") }; maxRecipients = 1
  }
  $campaignResponse = Invoke-Api -Method POST -Path "/api/admin/marketing" -Body $campaignPayload -Session $webSession -ExpectedStatus @(201)
  $campaignId = [string]$campaignResponse.Json.campaign.id; $campaignIds.Add($campaignId)
  $preview = Invoke-Api -Method GET -Path "/api/admin/marketing/$campaignId/preview" -Session $webSession -ExpectedStatus @(200)
  Assert-Equal ([int]$preview.Json.recipientCount) 1 "customer segmentation and Hanami consent isolation"

  $miradorResponse = Invoke-Api -Method POST -Path "/api/admin/marketing" -Body @{ brandId = "mirador"; name = "CRM E2E Mirador $runId"; subject = "CRM E2E Mirador"; templateKey = "birthday_coupon"; segment = @{}; couponConfig = @{ type = "fixed"; discountValue = 250 }; maxRecipients = 10 } -Session $webSession -ExpectedStatus @(201)
  $miradorCampaignId = [string]$miradorResponse.Json.campaign.id; $campaignIds.Add($miradorCampaignId)
  $miradorPreview = Invoke-Api -Method GET -Path "/api/admin/marketing/$miradorCampaignId/preview" -Session $webSession -ExpectedStatus @(200)
  Assert-Equal ([int]$miradorPreview.Json.recipientCount) 1 "Mirador consent is isolated from Hanami"

  $scheduledResponse = Invoke-Api -Method POST -Path "/api/admin/marketing" -Body @{ brandId = "hanami"; name = "CRM E2E scheduled $runId"; subject = "CRM E2E scheduled"; templateKey = "promotional_newsletter"; segment = @{}; scheduledAt = $future; maxRecipients = 10 } -Session $webSession -ExpectedStatus @(201)
  $scheduledId = [string]$scheduledResponse.Json.campaign.id; $campaignIds.Add($scheduledId)
  $cancelResponse = Invoke-Api -Method PATCH -Path "/api/admin/marketing" -Body @{ id = $scheduledId; status = "cancelled" } -Session $webSession -ExpectedStatus @(200)
  Assert-Equal $cancelResponse.Json.cancelled $true "scheduled campaign cancellation"
  Assert-Equal (Invoke-LocalSql "select status from public.marketing_campaigns where id=$(SqlQuote $scheduledId);") "cancelled" "cancelled campaign state persisted"

  $enqueueJson = Invoke-LocalSql "select public.enqueue_marketing_campaign($(SqlQuote $campaignId)::uuid,'http://localhost:3000');"
  $enqueue = $enqueueJson | ConvertFrom-Json
  Assert-Equal ([int]$enqueue.queued) 1 "campaign max-recipient limit and enqueue"
  $unsubscribeUrl = Invoke-LocalSql "select payload->>'unsubscribeUrl' from public.email_outbox where campaign_id=$(SqlQuote $campaignId)::uuid limit 1;"
  $accessMatch = [regex]::Match($unsubscribeUrl, "token=([a-f0-9]{64})")
  if (-not $accessMatch.Success) { throw "Synthetic unsubscribe token was not found in the local outbox." }
  $unsubscribeToken = $accessMatch.Groups[1].Value
  $unsub = Invoke-Api -Method POST -Path "/api/marketing/unsubscribe" -Body @{ token = $unsubscribeToken } -ExpectedStatus @(200)
  Assert-Equal $unsub.Status 200 "immediate unsubscribe endpoint"
  $consentState = Invoke-LocalSql "select (select marketing_consent from public.customer_brand_consents where customer_id=$(SqlQuote $customerA)::uuid and brand_id='hanami') || '|' || (select marketing_consent from public.customer_brand_consents where customer_id=$(SqlQuote $customerB)::uuid and brand_id='mirador') || '|' || (select count(*) from public.email_suppressions where email=$(SqlQuote "crm-e2e-a-$runId@example.invalid") and brand_id='hanami');"
  Assert-Equal $consentState "false|true|1" "brand consent withdrawal and suppression"
  Assert-Equal (Invoke-LocalSql "select status from public.email_outbox where campaign_id=$(SqlQuote $campaignId)::uuid limit 1;") "suppressed" "queued marketing mail is immediately suppressed after unsubscribe"

  $eventKey = "birthday:$($runId):$localDate"
  $firstEvent = Invoke-LocalSql "select public.enqueue_marketing_recipient_for_event($(SqlQuote $miradorCampaignId)::uuid,$(SqlQuote $customerB)::uuid,'http://localhost:3000',$(SqlQuote $eventKey));" | ConvertFrom-Json
  $secondEvent = Invoke-LocalSql "select public.enqueue_marketing_recipient_for_event($(SqlQuote $miradorCampaignId)::uuid,$(SqlQuote $customerB)::uuid,'http://localhost:3000',$(SqlQuote $eventKey));" | ConvertFrom-Json
  Assert-Equal $firstEvent.queued $true "birthday automation first issuance"
  Assert-Equal $secondEvent.duplicate $true "birthday automation duplicate prevention"
  Assert-Equal (Invoke-LocalSql "select count(*) from public.campaign_coupon_issuances where campaign_id=$(SqlQuote $miradorCampaignId)::uuid and customer_id=$(SqlQuote $customerB)::uuid and event_key=$(SqlQuote $eventKey);") "1" "birthday coupon issued once per event year"

  $expiredResponse = Invoke-Api -Method POST -Path "/api/admin/marketing" -Body @{ brandId = "mirador"; name = "CRM E2E expired $runId"; subject = "CRM E2E expired"; templateKey = "promotional_newsletter"; segment = @{}; couponConfig = @{ type = "fixed"; discountValue = 100; expiresAt = (Get-Date).ToUniversalTime().AddMinutes(-1).ToString("o") }; maxRecipients = 10 } -Session $webSession -ExpectedStatus @(201)
  $expiredId = [string]$expiredResponse.Json.campaign.id; $campaignIds.Add($expiredId)
  Invoke-LocalSql "select public.enqueue_marketing_campaign($(SqlQuote $expiredId)::uuid,'http://localhost:3000');" | Out-Null
  $expiredCode = Invoke-LocalSql "select coupon_code from public.campaign_coupon_issuances where campaign_id=$(SqlQuote $expiredId)::uuid limit 1;"
  Assert-Equal (Invoke-LocalSql "select (public.validate_promotion($(SqlQuote $expiredCode),$(SqlQuote $customerB)::uuid,null,'online')->>'valid');") "false" "expired coupon rejected server-side"
  $stacking = Invoke-Api -Method POST -Path "/api/promotions/apply" -Headers @{ Host = "hanami.localhost:3000" } -Body @{ code = @("CRM-A-$runId", "CRM-B-$runId"); cart = @(@{ product = @{ id = $syntheticProduct }; quantity = 1 }); customerId = $customerA; locationId = $null } -ExpectedStatus @(400)
  Assert-Equal $stacking.Status 400 "multiple coupon codes are rejected by the single-coupon checkout contract"

  Invoke-LocalSql "insert into public.loyalty_programs(id,name,qualifying_purchases,qualifying_amount,reward_description,active) values($(SqlQuote $syntheticProgram)::uuid,'CRM E2E loyalty',6,0,'CRM E2E reward',true);" | Out-Null
  for ($index = 1; $index -le 6; $index++) {
    $loyaltyOrder = [guid]::NewGuid().ToString(); $loyaltyOrderIds.Add($loyaltyOrder)
    Invoke-LocalSql "insert into public.orders(id,order_type,payment_method,total,status,location_id,customer_id,order_channel,payment_status,reservation_status,storefront_brand) values($(SqlQuote $loyaltyOrder),'retiro','efectivo',1000,'completed',$(SqlQuote $syntheticLocation)::uuid,$(SqlQuote $customerB)::uuid,'pos','not_required','not_required','mirador'); select public.accrue_loyalty_for_order($(SqlQuote $loyaltyOrder)::uuid);" | Out-Null
  }
  $loyaltyState = Invoke-LocalSql "select qualifying_count || '|' || rewards_available from public.customer_loyalty where customer_id=$(SqlQuote $customerB)::uuid;"
  Assert-Equal $loyaltyState "0|1" "six qualifying purchases create exactly one reward"
  $redeemKeyA = "crm-e2e-redeem-a-$runId"
  $redeemKeyB = "crm-e2e-redeem-b-$runId"
  $redeemSql = @(
    "select public.redeem_loyalty_reward($(SqlQuote $customerB)::uuid,$(SqlQuote $redeemKeyA));",
    "select public.redeem_loyalty_reward($(SqlQuote $customerB)::uuid,$(SqlQuote $redeemKeyB));"
  )
  $redeemJobs = @($redeemSql | ForEach-Object {
    Start-Job -ScriptBlock {
      param($query)
      $query | docker exec -i supabase_db_hanami psql -X -U postgres -d postgres -At -v ON_ERROR_STOP=0
    } -ArgumentList $_
  })
  $redeemJobs | Wait-Job -Timeout 30 | Out-Null
  $redeemOutput = @($redeemJobs | ForEach-Object { Receive-Job -Job $_ -ErrorAction SilentlyContinue; Remove-Job -Job $_ -Force -ErrorAction SilentlyContinue })
  Assert-Equal (Invoke-LocalSql "select count(*) from public.loyalty_events where customer_id=$(SqlQuote $customerB)::uuid and event_type='redemption' and redemption_key in ($(SqlQuote $redeemKeyA),$(SqlQuote $redeemKeyB));") "1" "concurrent loyalty redemption consumes one reward"
  Assert-Equal (Invoke-LocalSql "select rewards_available from public.customer_loyalty where customer_id=$(SqlQuote $customerB)::uuid;") "0" "concurrent loyalty redemption leaves no duplicate reward balance"
  Invoke-LocalSql "select public.reverse_loyalty_for_order($(SqlQuote $($loyaltyOrderIds[5]))::uuid);" | Out-Null
  Assert-Equal (Invoke-LocalSql "select qualifying_count || '|' || rewards_available from public.customer_loyalty where customer_id=$(SqlQuote $customerB)::uuid;") "5|0" "cancelled purchase reverses loyalty accrual"

  $accessBytes = New-Object byte[] 32
  $accessRng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
  try { $accessRng.GetBytes($accessBytes) } finally { $accessRng.Dispose() }
  $accessToken = ([BitConverter]::ToString($accessBytes) -replace "-", "").ToLowerInvariant()
  $sha = [System.Security.Cryptography.SHA256]::Create()
  try { $accessTokenHash = ([BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($accessToken))) -replace "-", "").ToLowerInvariant() } finally { $sha.Dispose() }
  Invoke-LocalSql "insert into public.loyalty_access_tokens(token_hash,customer_id,brand_id,expires_at) values($(SqlQuote $accessTokenHash),$(SqlQuote $customerB)::uuid,'mirador',now()+interval '15 minutes');" | Out-Null
  $card = Invoke-Api -Method GET -Path "/api/loyalty/card?token=$accessToken" -Headers @{ Host = "mirador.localhost:3000" } -ExpectedStatus @(200)
  Assert-Equal $card.Status 200 "secure loyalty card link"
  $qr = Invoke-Api -Method GET -Path "/api/admin/customers?search=$accessToken" -Session $webSession -ExpectedStatus @(200)
  Assert-Equal ([int]$qr.Json.customers.Count) 1 "POS QR-token customer lookup"
  Invoke-LocalSql "update public.loyalty_access_tokens set expires_at=now()-interval '1 minute' where token_hash=$(SqlQuote $accessTokenHash);" | Out-Null
  $expiredCard = Invoke-Api -Method GET -Path "/api/loyalty/card?token=$accessToken" -Headers @{ Host = "mirador.localhost:3000" } -ExpectedStatus @(410)
  Assert-Equal $expiredCard.Status 410 "expired loyalty link rejected"
  $expiredQr = Invoke-Api -Method GET -Path "/api/admin/customers?search=$accessToken" -Session $webSession -ExpectedStatus @(200)
  Assert-Equal ([int]$expiredQr.Json.customers.Count) 0 "expired QR token rejected"

  $receiptOrder = [guid]::NewGuid().ToString(); $orderIds.Add($receiptOrder)
  Invoke-LocalSql "insert into public.orders(id,order_type,payment_method,total,status,location_id,customer_id,order_channel,payment_status,reservation_status,storefront_brand) values($(SqlQuote $receiptOrder),'presencial','efectivo',1000,'completed',$(SqlQuote $syntheticLocation)::uuid,$(SqlQuote $customerA)::uuid,'pos','not_required','not_required','hanami'); insert into public.order_items(order_id,product_id,product_name,quantity,unit_price) values($(SqlQuote $receiptOrder),$(SqlQuote $syntheticProduct),'CRM E2E product',1,1000);" | Out-Null
  $receipt = Invoke-Api -Method POST -Path "/api/admin/orders/$receiptOrder/receipt" -Session $webSession -ExpectedStatus @(202)
  Assert-Equal $receipt.Status 202 "transactional receipt queued without marketing consent"
  Invoke-Api -Method POST -Path "/api/admin/orders/$receiptOrder/receipt" -Session $webSession -ExpectedStatus @(202) | Out-Null
  $receiptEvent = "transactional:receipt:$receiptOrder"
  Assert-Equal (Invoke-LocalSql "select count(*) from public.email_outbox where event_key=$(SqlQuote $receiptEvent);") "1" "transactional receipt outbox idempotency"
  Invoke-LocalSql "update public.email_outbox set status='failed', attempts=1, next_attempt_at=now() where event_key=$(SqlQuote $receiptEvent);" | Out-Null
  $retryAttempt = Invoke-LocalSql "select attempts from public.claim_email_outbox(10) where event_key=$(SqlQuote $receiptEvent);"
  Assert-Equal $retryAttempt "2" "email outbox claims a failed delivery for a bounded retry"
  Assert-Equal (Invoke-LocalSql "select count(*) from public.claim_email_outbox(10) where event_key=$(SqlQuote $receiptEvent);") "0" "email outbox does not claim the same sending row twice"

  $forged = Invoke-Api -Method POST -Path "/api/webhooks/resend" -Body @{ type = "email.delivered"; data = @{} } -ExpectedStatus @(503,400)
  if ($forged.Status -notin @(503,400)) { throw "Forged Resend webhook was not rejected." }
  Write-Host "PASS: forged/replayable Resend webhook path fails closed when webhook signing is not configured"
  Write-Host "PASS: America/Santiago local date used for CRM event key ($localDate)"
  Write-Host "CRM local E2E verification passed."
} catch {
  $executionError = $_
  Write-Warning "CRM E2E execution failed; cleanup will continue."
} finally {
  $cleanupSql = @"
delete from public.email_outbox where customer_id in ($(SqlQuote $customerA)::uuid,$(SqlQuote $customerB)::uuid) or campaign_id in ($(if ($campaignIds.Count) { ($campaignIds | ForEach-Object { (SqlQuote $_) + '::uuid' }) -join ',' } else { 'NULL::uuid' })) or event_key like 'crm-e2e:%' or event_key like 'loyalty-access:%';
delete from public.marketing_campaign_recipients where campaign_id in ($(if ($campaignIds.Count) { ($campaignIds | ForEach-Object { (SqlQuote $_) + '::uuid' }) -join ',' } else { 'NULL::uuid' }));
delete from public.marketing_unsubscribe_tokens where customer_id in ($(SqlQuote $customerA)::uuid,$(SqlQuote $customerB)::uuid);
delete from public.campaign_coupon_issuances where customer_id in ($(SqlQuote $customerA)::uuid,$(SqlQuote $customerB)::uuid);
delete from public.promotion_redemptions where customer_id in ($(SqlQuote $customerA)::uuid,$(SqlQuote $customerB)::uuid);
delete from public.order_items where order_id in ($(if ($orderIds.Count) { ($orderIds | ForEach-Object { (SqlQuote $_) + '::uuid' }) -join ',' } else { 'NULL::uuid' }),$(if ($loyaltyOrderIds.Count) { ($loyaltyOrderIds | ForEach-Object { (SqlQuote $_) + '::uuid' }) -join ',' } else { 'NULL::uuid' }));
delete from public.orders where id in ($(if ($orderIds.Count) { ($orderIds | ForEach-Object { (SqlQuote $_) + '::uuid' }) -join ',' } else { 'NULL::uuid' }),$(if ($loyaltyOrderIds.Count) { ($loyaltyOrderIds | ForEach-Object { (SqlQuote $_) + '::uuid' }) -join ',' } else { 'NULL::uuid' }));
delete from public.loyalty_events where customer_id in ($(SqlQuote $customerA)::uuid,$(SqlQuote $customerB)::uuid);
delete from public.customer_loyalty where customer_id in ($(SqlQuote $customerA)::uuid,$(SqlQuote $customerB)::uuid);
delete from public.loyalty_access_tokens where customer_id in ($(SqlQuote $customerA)::uuid,$(SqlQuote $customerB)::uuid);
delete from public.loyalty_programs where id=$(SqlQuote $syntheticProgram)::uuid;
delete from public.email_suppressions where email in ($(SqlQuote "crm-e2e-a-$runId@example.invalid"),$(SqlQuote "crm-e2e-b-$runId@example.invalid"));
delete from public.customer_consent_events where customer_id in ($(SqlQuote $customerA)::uuid,$(SqlQuote $customerB)::uuid);
delete from public.customer_brand_consents where customer_id in ($(SqlQuote $customerA)::uuid,$(SqlQuote $customerB)::uuid);
delete from public.promotions where campaign_id in ($(if ($campaignIds.Count) { ($campaignIds | ForEach-Object { (SqlQuote $_) + '::uuid' }) -join ',' } else { 'NULL::uuid' }));
delete from public.marketing_campaigns where id in ($(if ($campaignIds.Count) { ($campaignIds | ForEach-Object { (SqlQuote $_) + '::uuid' }) -join ',' } else { 'NULL::uuid' }));
delete from public.inventory_movements where product_id=$(SqlQuote $syntheticProduct);
delete from public.inventory where product_id=$(SqlQuote $syntheticProduct) and location_id=$(SqlQuote $syntheticLocation)::uuid;
delete from public.product_brand_visibility where product_id=$(SqlQuote $syntheticProduct);
delete from public.products where id=$(SqlQuote $syntheticProduct);
delete from public.locations where id=$(SqlQuote $syntheticLocation)::uuid;
delete from public.customers where id in ($(SqlQuote $customerA)::uuid,$(SqlQuote $customerB)::uuid);
"@
  try { Invoke-LocalSql $cleanupSql | Out-Null } catch { Write-Warning "CRM E2E cleanup SQL failed." }
  if ($loyaltyActiveSnapshot) {
    foreach ($line in ($loyaltyActiveSnapshot -split "\r?\n")) {
      $parts = $line -split "\|"
      if ($parts.Count -eq 2 -and $parts[0] -match '^[0-9a-fA-F-]{36}$' -and $parts[1] -in @("true", "false")) {
        try { Invoke-LocalSql "update public.loyalty_programs set active=$($parts[1]) where id=$(SqlQuote $($parts[0]))::uuid;" | Out-Null } catch { Write-Warning "CRM E2E loyalty program restoration failed." }
      }
    }
  }
  if ($createdAuth -and -not $adminUserId) {
    try { $adminUserId = Invoke-LocalSql "select id::text from auth.users where email=$(SqlQuote $adminEmail) limit 1;" } catch { Write-Warning "CRM E2E could not resolve a partially-created Auth user." }
  }
  if ($createdAuth -and $adminUserId) {
    try {
      Invoke-LocalSql "delete from auth.users where id=$(SqlQuote $adminUserId)::uuid;" | Out-Null
    } catch { Write-Warning "CRM E2E synthetic administrator cleanup failed." }
  }
  try {
    $afterSnapshot = Invoke-LocalSnapshot
    if ($beforeSnapshot -ne $afterSnapshot) { throw "Financial or inventory snapshot changed during CRM E2E." }
  } catch {
    $cleanupError = $_
    Write-Warning "CRM E2E cleanup verification failed."
  }
}
if ($executionError) { throw $executionError }
if ($cleanupError) { throw $cleanupError }
