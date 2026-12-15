#Requires -Version 7.4
<#
.SYNOPSIS
Manages selected Pulse catalogue solutions on the Pulse hub and its member sites.
.DESCRIPTION
Inventory exports the live catalogue and checks the explicit Pulse selection.
DryRun (default) reads target sites without making SharePoint changes.
Install adds missing apps only. Existing apps are never upgraded by this script.
Admin Tools can be installed only on Pulse Intranet Operations.
PreviewAdminRemoval reports site installations of Admin Tools to remove.
RemoveAdmin uninstalls those site installations and protects Operations.
Search settings are checked once per target site in DryRun mode, including
during Install runs. Admin removal modes skip the search settings check.
Missing/unpublished apps are logged and skipped unless RequireAllApps is set.
SiteListPath uses a supplied CSV and avoids tenant-admin hub discovery.
SiteUrl on its own targets only those URLs and avoids admin discovery too.
Use ListApps to show selection keys without connecting to SharePoint.
DryRun also prevents changes with Mode Install or RemoveAdmin. Plan remains a DryRun alias.
Every run writes reports. See README.md for the test and rollout commands.
#>
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
param(
    [ValidateSet('Inventory', 'DryRun', 'Plan', 'Install', 'PreviewAdminRemoval', 'RemoveAdmin')][string]$Mode = 'DryRun',
    [switch]$DryRun,
    [string]$HubSiteUrl = 'https://example.sharepoint.com/sites/sample-6a32ecd0',
    [string]$AdminUrl = 'https://example-admin.sharepoint.com',
    [guid]$ClientId = 'ec318d33-5d9e-5cc5-931d-0962596087e7',
    [string]$ManifestPath = (Join-Path $PSScriptRoot 'PulseApps.json'),
    [string[]]$AppKey,
    [string[]]$SiteUrl,
    [string[]]$ExcludeSiteUrl,
    [switch]$ExcludeHubSite,
    [string]$SiteListPath,
    [switch]$RequireAllApps,
    [switch]$ForceAuthentication,
    [switch]$ListApps,
    [switch]$PassThru,
    [string]$ReportDirectory = (Join-Path $PSScriptRoot 'Reports'),
    [ValidateRange(1, 3600)][int]$VerificationTimeoutSeconds = 180,
    [ValidateRange(1, 60)][int]$PollIntervalSeconds = 3
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
Import-Module (Join-Path $PSScriptRoot 'PulseHubApps.psm1') -Force -ErrorAction Stop
if ($ListApps) {
    $apps = @((Get-Content -LiteralPath $ManifestPath -Raw -ErrorAction Stop | ConvertFrom-Json).apps)
    $apps | Select-Object @{Name='AppKey';Expression={$_.key}}, @{Name='App';Expression={$_.displayName}}, enabled,
        @{Name='CatalogueIdSet';Expression={-not [string]::IsNullOrWhiteSpace([string]$_.appId)}} | Format-Table -AutoSize
    return
}
Import-Module PnP.PowerShell -MinimumVersion 3.2.0 -ErrorAction Stop
$runOptions = @{}
foreach ($name in $PSBoundParameters.Keys) { if ($name -notin @('ListApps','PassThru')) { $runOptions[$name] = $PSBoundParameters[$name] } }
$summary = Invoke-PulseHubApps @runOptions
$summaryText = Format-PulseRunSummary -Summary $summary
$summaryText | Set-Content -LiteralPath $summary.TerminalSummaryPath -Encoding utf8 -WhatIf:$false -ErrorAction Stop
Write-Host $summaryText
if ($PassThru) { $summary }
if ($summary.HasFailures) {
    throw "Run recorded errors. Review $($summary.ReportDirectory)."
}
if ($summary.HasWarnings) {
    Write-Warning "Run completed with skipped or pending entries. Review $($summary.ReportDirectory)."
}

