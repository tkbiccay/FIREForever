# FIREForever update script: pull the latest main (code and the daily sales data) and deploy it.
# Copyright (C) 2026 tkbiccay. GPL-3.0-or-later, see LICENSE.
#
# Usage (first time, the AddOns folder is remembered for next time):
#   .\update.ps1 -Path "E:\Games\World of Warcraft\_forever_\Interface\AddOns"
# Afterwards, before you play:
#   .\update.ps1
# Then /reload in game. The sales data refreshes once a day; the addon ignores it after 3 days.
[CmdletBinding()]
param([string]$Path)

$ErrorActionPreference = 'Stop'
$repo = $PSScriptRoot
$saved = Join-Path $env:APPDATA 'FIREForever\addons-path.txt'
if (-not $Path) {
    if (-not (Test-Path -LiteralPath $saved)) { throw 'First run: pass -Path "<WoW>\_forever_\Interface\AddOns"' }
    $Path = (Get-Content -LiteralPath $saved -Raw).Trim()
}
git -C $repo checkout main
if ($LASTEXITCODE -ne 0) { throw 'git checkout main failed (uncommitted changes?)' }
git -C $repo pull --ff-only origin main
if ($LASTEXITCODE -ne 0) { throw 'git pull failed' }
& (Join-Path $repo 'deploy.ps1') -Path $Path
New-Item -ItemType Directory -Force -Path (Split-Path -Parent $saved) | Out-Null
Set-Content -LiteralPath $saved -Value $Path
$sales = Select-String -LiteralPath (Join-Path $repo 'SalesData.lua') -Pattern 'at = "([^"]+)"' | Select-Object -First 1
if ($sales) { Write-Host "Sales data as of $($sales.Matches[0].Groups[1].Value)" }
