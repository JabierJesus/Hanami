param(
  [int]$Port = 3000
)

$ErrorActionPreference = "Stop"
$workspace = Split-Path -Parent $PSScriptRoot
$envPath = Join-Path $workspace ".env.hosted-staging.local"
$expectedRef = "qxrqxkoxmyqptdzieyle"

if (-not (Test-Path -LiteralPath $envPath)) {
  throw "Missing .env.hosted-staging.local; refusing to start. Copy the template and populate it manually."
}

# Clear inherited values first so a different project cannot win precedence.
foreach ($name in @(
  "HANAMI_ENV", "VERCEL_ENV", "KLAP_ENV", "NEXT_PUBLIC_HANAMI_SANDBOX_CHECKOUT",
  "NEXT_PUBLIC_HANAMI_LOCAL_STAGING", "HANAMI_LOCAL_STAGING_CHECKOUT",
  "NEXT_PUBLIC_SUPABASE_URL", "NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY", "SUPABASE_SECRET_KEY",
  "KLAP_API_KEY", "KLAP_API_BASE_URL", "KLAP_WEBHOOK_BASE_URL", "KLAP_RETURN_BASE_URL"
)) {
  Remove-Item -Path "Env:$name" -ErrorAction SilentlyContinue
}

$values = Get-Content -Raw -LiteralPath $envPath | ConvertFrom-StringData
foreach ($name in @("NEXT_PUBLIC_SUPABASE_URL", "NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY", "SUPABASE_SECRET_KEY")) {
  if (-not $values.ContainsKey($name) -or [string]::IsNullOrWhiteSpace($values[$name])) {
    throw "Missing $name in .env.hosted-staging.local; refusing to start."
  }
  Set-Item -Path "Env:$name" -Value $values[$name]
}

$url = [Uri]$values["NEXT_PUBLIC_SUPABASE_URL"]
if ($url.Scheme -ne "https" -or $url.Host -ne "$expectedRef.supabase.co") {
  throw "NEXT_PUBLIC_SUPABASE_URL must be https://$expectedRef.supabase.co; refusing to start."
}

$env:HANAMI_ENV = "staging"
$env:VERCEL_ENV = "preview"
$env:KLAP_ENV = "sandbox"
$env:NEXT_PUBLIC_HANAMI_SANDBOX_CHECKOUT = "false"
$env:NEXT_PUBLIC_HANAMI_LOCAL_STAGING = "false"
$env:HANAMI_LOCAL_STAGING_CHECKOUT = "false"
$env:NEXT_TELEMETRY_DISABLED = "1"

Write-Host "Starting Hanami authentication validation against hosted project $expectedRef on http://127.0.0.1:$Port"
Push-Location $workspace
try {
  & npm run dev -- --hostname 127.0.0.1 --port $Port
  exit $LASTEXITCODE
} finally {
  Pop-Location
}
