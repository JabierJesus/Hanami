param()

$ErrorActionPreference = "Stop"
$expectedRef = "qxrqxkoxmyqptdzieyle"
$root = Split-Path -Parent $PSScriptRoot
$envFile = Join-Path $root ".env.hosted-staging.local"
$sensitiveNames = @(
  "VERCEL_AUTOMATION_BYPASS_SECRET", "HANAMI_SYNTHETIC_ADMIN_EMAIL",
  "HANAMI_SYNTHETIC_ADMIN_PASSWORD", "HANAMI_SYNTHETIC_POS_EMAIL",
  "HANAMI_SYNTHETIC_POS_PASSWORD"
)
$created = @()
$roleRows = @()
$snapshot = $null

function Read-Config([string]$path) {
  if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
    throw "Missing $path. Create it from the hosted-staging template with the staging Supabase values."
  }
  $result = @{}
  foreach ($line in Get-Content -LiteralPath $path) {
    if ($line -match '^\s*([A-Z0-9_]+)=(.*)$') { $result[$Matches[1]] = $Matches[2].Trim() }
  }
  return $result
}

function Invoke-Admin([string]$operation, [hashtable]$payload, [string]$url, [string]$key) {
  $request = @{ operation = $operation; payload = $payload; url = $url; key = $key } | ConvertTo-Json -Compress
  $js = @'
import { createClient } from "@supabase/supabase-js";
const input = JSON.parse(await new Response(process.stdin).text());
const admin = createClient(input.url, input.key, { auth: { persistSession: false, autoRefreshToken: false } });
const p = input.payload ?? {};
let result;
if (input.operation === "create") result = await admin.auth.admin.createUser({ email: p.email, password: p.password, email_confirm: true, user_metadata: { synthetic: true, acceptance: true } });
else if (input.operation === "delete") result = await admin.auth.admin.deleteUser(p.id);
else if (input.operation === "role") result = await admin.from("admin_users").upsert({ user_id: p.id, role: p.role, active: true });
else if (input.operation === "unrole") result = await admin.from("admin_users").delete().eq("user_id", p.id);
else if (input.operation === "count") {
  const orders = await admin.from("orders").select("id", { count: "exact", head: true });
  const payments = await admin.from("payments").select("id", { count: "exact", head: true });
  result = { orders: orders.count, payments: payments.count, error: orders.error ?? payments.error };
}
if (result?.error) { console.error(result.error.message); process.exit(2); }
console.log(JSON.stringify(input.operation === "create" ? { id: result.data.user.id } : result));
'@
  $output = $request | node --input-type=module -e $js 2>&1
  if ($LASTEXITCODE -ne 0) { throw "Supabase staging provisioning operation '$operation' failed: $output" }
  return ($output | ConvertFrom-Json)
}

function New-Password {
  $bytes = [byte[]]::new(32)
  [Security.Cryptography.RandomNumberGenerator]::Fill($bytes)
  return ([Convert]::ToBase64String($bytes) + "Aa1!").Replace("/", "_").Replace("+", "-")
}

$config = Read-Config $envFile
$supabaseUrl = $config["NEXT_PUBLIC_SUPABASE_URL"]
$supabaseKey = $config["SUPABASE_SECRET_KEY"]
if (-not $supabaseUrl -or -not $supabaseKey) { throw "The hosted staging file must contain NEXT_PUBLIC_SUPABASE_URL and SUPABASE_SECRET_KEY." }
if (([Uri]$supabaseUrl).Host -ne "$expectedRef.supabase.co") { throw "Refusing to run: NEXT_PUBLIC_SUPABASE_URL is not hosted staging project $expectedRef." }

$bypass = [Environment]::GetEnvironmentVariable("VERCEL_AUTOMATION_BYPASS_SECRET", "Process")
if (-not $bypass) {
  if ($env:CI -eq "true" -or $env:CI -eq "1" -or [Console]::IsInputRedirected) {
    throw "VERCEL_AUTOMATION_BYPASS_SECRET is unavailable and this process has no interactive input. Run the operator command in a normal PowerShell console."
  }
  $secure = Read-Host "Enter the existing Vercel automation bypass secret" -AsSecureString
  $ptr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
  try { $bypass = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr) } finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr) }
}
if ([string]::IsNullOrWhiteSpace($bypass)) { throw "A non-empty Vercel automation bypass secret is required." }

try {
  $snapshot = Invoke-Admin "count" @{} $supabaseUrl $supabaseKey
  $stamp = [DateTime]::UtcNow.ToString("yyyyMMddHHmmssfff")
  foreach ($spec in @(@{ role = "admin"; label = "admin" }, @{ role = "pos"; label = "pos" })) {
    $email = "acceptance-$($spec.label)-$stamp-$([Guid]::NewGuid().ToString('N').Substring(0,8))@synthetic.invalid"
    $password = New-Password
    $user = Invoke-Admin "create" @{ email = $email; password = $password } $supabaseUrl $supabaseKey
    $created += @{ id = [string]$user.id; email = $email }
    Invoke-Admin "role" @{ id = [string]$user.id; role = $spec.role } $supabaseUrl $supabaseKey | Out-Null
    $roleRows += [string]$user.id
    Set-Item "Env:HANAMI_SYNTHETIC_$($spec.label.ToUpper())_EMAIL" $email
    Set-Item "Env:HANAMI_SYNTHETIC_$($spec.label.ToUpper())_PASSWORD" $password
    $password = $null
  }
  Set-Item Env:VERCEL_AUTOMATION_BYPASS_SECRET $bypass
  Push-Location $root
  try { & npm run test:multibrand:browser; if ($LASTEXITCODE -ne 0) { throw "Browser acceptance exited with code $LASTEXITCODE." } } finally { Pop-Location }
} finally {
  foreach ($id in $roleRows) { try { Invoke-Admin "unrole" @{ id = $id } $supabaseUrl $supabaseKey | Out-Null } catch { Write-Error "Cleanup role failed for temporary user ${id}: $($_.Exception.Message)" } }
  foreach ($user in $created) { try { Invoke-Admin "delete" @{ id = $user.id } $supabaseUrl $supabaseKey | Out-Null } catch { Write-Error "Cleanup user failed for temporary user $($user.id): $($_.Exception.Message)" } }
  if ($snapshot) {
    $after = Invoke-Admin "count" @{} $supabaseUrl $supabaseKey
    if ($after.orders -ne $snapshot.orders -or $after.payments -ne $snapshot.payments) { throw "Financial preservation check failed: orders/payments counts changed." }
  }
  foreach ($name in $sensitiveNames) { Remove-Item "Env:$name" -ErrorAction SilentlyContinue }
  $bypass = $null; $supabaseKey = $null
}
