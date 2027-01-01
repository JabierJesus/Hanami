param()
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
if (-not $env:VERCEL_AUTOMATION_BYPASS_SECRET) { throw "Set VERCEL_AUTOMATION_BYPASS_SECRET in the process environment before running this launcher." }
Push-Location $root
try { & node (Join-Path $root "scripts/run-hosted-multibrand-acceptance.mjs"); exit $LASTEXITCODE } finally { Pop-Location }
