#requires -Version 5.1
[CmdletBinding(SupportsShouldProcess)]
param(
    [switch]$Install,
    [switch]$WithNodeVersionManager,
    [ValidateSet('8', '9', '10')]
    [string[]]$DotNetSdk
)

$ErrorActionPreference = 'Stop'
$packageIds = @('Git.Git', 'GitHub.cli', 'Microsoft.PowerShell', 'Microsoft.VisualStudioCode')
if ($WithNodeVersionManager) {
    $packageIds += 'Schniz.fnm'
}
foreach ($major in $DotNetSdk) {
    $packageIds += "Microsoft.DotNet.SDK.$major"
}
$packageIds = $packageIds | Select-Object -Unique

$winget = $null
if ($Install -and -not $WhatIfPreference) {
    $winget = Get-Command winget -CommandType Application -ErrorAction SilentlyContinue
    if (-not $winget) {
        throw 'Install or enable Microsoft App Installer to use WinGet.'
    }
}

foreach ($packageId in $packageIds) {
    $arguments = @('install', '--id', $packageId, '--exact', '--source', 'winget', '--no-upgrade')
    if (-not $Install) {
        'winget ' + ($arguments -join ' ')
        continue
    }
    if ($PSCmdlet.ShouldProcess($packageId, 'Install with WinGet')) {
        & $winget.Source @arguments
        if ($LASTEXITCODE -ne 0) {
            throw "WinGet returned exit code $LASTEXITCODE for $packageId."
        }
    }
}
