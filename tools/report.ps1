# FIREForever: copy the last selftest report to the clipboard.
# Copyright (C) 2026 tkbiccay. GPL-3.0-or-later, see LICENSE.
#
# Run after /fireforever selftest and /reload (the game writes saved data on /reload or logout).
# Usage:
#   .\tools\report.ps1 -Wow "E:\Games\World of Warcraft\_forever_"
# Prints the report and copies it to the clipboard. Reads only; changes nothing.
param(
    [Parameter(Mandatory)]
    [string]$Wow
)

$ErrorActionPreference = 'Stop'
$accounts = Join-Path $Wow 'WTF\Account'
if (-not (Test-Path -LiteralPath $accounts -PathType Container)) {
    throw "No WTF\Account folder under: $Wow"
}

$file = Get-ChildItem -LiteralPath $accounts -Recurse -Filter 'FIREForever.lua' -File |
    Where-Object { $_.Directory.Name -eq 'SavedVariables' } |
    Sort-Object LastWriteTime -Descending |
    Select-Object -First 1
if (-not $file) {
    throw "No FIREForever saved data yet. Run /fireforever selftest in game, then /reload."
}

$text = Get-Content -LiteralPath $file.FullName -Raw
$m = [regex]::Match($text, '\["report"\]\s*=\s*"((?:[^"\\]|\\.)*)"')
if (-not $m.Success) {
    throw "No selftest report in saved data. Run /fireforever selftest in game, then /reload."
}

# Undo Lua string escapes: \n, \", \\ (in that order of meaning).
$report = [regex]::Replace($m.Groups[1].Value, '\\(.)', {
    param($x)
    switch ($x.Groups[1].Value) { 'n' { "`n" } default { $x.Groups[1].Value } }
})

$stamp = $file.LastWriteTime.ToString('yyyy-MM-dd HH:mm')
$out = "saved $stamp`n$report"
Write-Host $out
Set-Clipboard -Value $out
Write-Host "`nCopied to clipboard."
