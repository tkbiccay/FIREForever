# FIREForever deploy script.
# Copyright (C) 2026 tkbiccay. GPL-3.0-or-later, see LICENSE.
#
# Copies only the addon files (the .toc and the files it lists) into <Path>\FIREForever.
# Usage:
#   .\deploy.ps1 -Path "C:\Games\World of Warcraft\_forever_\Interface\AddOns"
#   .\deploy.ps1 -Path "..." -WhatIf     # show what would happen, change nothing
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)]
    [string]$Path
)

$ErrorActionPreference = 'Stop'
$repo = $PSScriptRoot
$tocName = 'FIREForever.toc'
$toc = Join-Path $repo $tocName

if (-not (Test-Path -LiteralPath $Path -PathType Container)) {
    throw "AddOns folder not found: $Path"
}
if ((Split-Path -Leaf $Path) -ne 'AddOns') {
    throw "Path must be the ...\Interface\AddOns folder, got: $Path"
}

# The .toc is the manifest: deploy it plus every file it lists, nothing else.
$files = @($tocName)
foreach ($line in Get-Content -LiteralPath $toc) {
    $t = $line.Trim()
    if ($t -eq '' -or $t.StartsWith('#')) { continue }
    $t = ($t -replace '\s*\[.*\]$', '')
    if (-not (Test-Path -LiteralPath (Join-Path $repo $t) -PathType Leaf)) {
        throw "File listed in $tocName is missing: $t"
    }
    $files += $t
}

$dest = Join-Path $Path 'FIREForever'
if ($PSCmdlet.ShouldProcess($dest, "Replace with $($files.Count) addon files")) {
    if (Test-Path -LiteralPath $dest) {
        Remove-Item -LiteralPath $dest -Recurse -Force
    }
    New-Item -ItemType Directory -Path $dest | Out-Null
    foreach ($f in $files) {
        $target = Join-Path $dest $f
        $parent = Split-Path -Parent $target
        if (-not (Test-Path -LiteralPath $parent)) {
            New-Item -ItemType Directory -Path $parent | Out-Null
        }
        Copy-Item -LiteralPath (Join-Path $repo $f) -Destination $target
        Write-Host "  $f"
    }
    Write-Host "Deployed $($files.Count) files to $dest. Now /reload in game."
}
