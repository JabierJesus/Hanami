param(
  [int]$Port = 3000
)

$ErrorActionPreference = "Stop"
$workspace = Split-Path -Parent $PSScriptRoot
$stagingEnvPath = Join-Path $workspace ".env.local.staging"

if (-not (Test-Path -LiteralPath $stagingEnvPath)) {
  throw "Missing .env.local.staging; refusing to start without an explicit local environment."
}

$values = Get-Content -Raw -LiteralPath $stagingEnvPath | ConvertFrom-StringData
$required = @(
  "NEXT_PUBLIC_SUPABASE_URL",
  "NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY",
  "SUPABASE_SECRET_KEY",
  "KLAP_API_KEY",
  "KLAP_WEBHOOK_BASE_URL",
  "KLAP_RETURN_BASE_URL"
)

foreach ($name in $required) {
  if (-not $values.ContainsKey($name) -or [string]::IsNullOrWhiteSpace($values[$name])) {
    throw "Missing $name in .env.local.staging; refusing to start."
  }
}

$url = $null
try {
  $url = [Uri]$values["NEXT_PUBLIC_SUPABASE_URL"]
} catch {
  throw "NEXT_PUBLIC_SUPABASE_URL is not a valid URL; refusing to start."
}

if ($url.Scheme -ne "http" -or $url.Host -notin @("127.0.0.1", "localhost") -or $url.Port -ne 54321) {
  throw "Staging Supabase URL must be http://127.0.0.1:54321 or localhost; refusing to start."
}

if (-not ($values["KLAP_WEBHOOK_BASE_URL"] -match '^https://')) {
  throw "KLAP_WEBHOOK_BASE_URL must be an HTTPS sandbox tunnel URL; refusing to start."
}

foreach ($name in $required) {
  Set-Item -Path "Env:$name" -Value $values[$name]
}

$env:HANAMI_LOCAL_STAGING_CHECKOUT = "true"
$env:HANAMI_ENV = "local"
$env:KLAP_ENV = "sandbox"
$env:NEXT_PUBLIC_HANAMI_LOCAL_STAGING = "true"
$env:NEXT_PUBLIC_HANAMI_SANDBOX_CHECKOUT = "true"
$env:KLAP_API_BASE_URL = "https://api-pasarela-sandbox.mcdesaqa.cl"
$env:NEXT_TELEMETRY_DISABLED = "1"
Write-Host "Starting Hanami against local Supabase at $($url.AbsoluteUri)"
Push-Location $workspace
try {
  & npm run dev -- --hostname 127.0.0.1 --port $Port
  exit $LASTEXITCODE
} finally {
  Pop-Location
}
