#Requires -Version 7.4
<#
.SYNOPSIS
Checks or applies Pulse search results-page settings without processing apps.
.DESCRIPTION
DryRun is the default. Plan remains a DryRun alias. SiteUrl or SiteListPath limits
the run to known hub members; otherwise it discovers the hub and directly
associated sites. Apply saves each
original setting, submits one update, and verifies a fresh read from SharePoint.
The DryRun switch also prevents changes with Mode Apply. Defaults come from
Run.settings.json. No app catalogue is queried.
#>
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
param(
    [ValidateSet('DryRun', 'Plan', 'Apply')][string]$Mode = 'DryRun',
    [switch]$DryRun,
    [string]$SettingsPath = (Join-Path $PSScriptRoot 'Run.settings.json'),
    [string]$HubSiteUrl,
    [string]$AdminUrl,
    [guid]$ClientId,
    [string[]]$SiteUrl,
    [string[]]$ExcludeSiteUrl,
    [switch]$ExcludeHubSite,
    [string]$SiteListPath,
    [switch]$ForceAuthentication,
    [string]$ReportDirectory,
    [switch]$PassThru
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$settings = Get-Content -LiteralPath $SettingsPath -Raw -ErrorAction Stop | ConvertFrom-Json -AsHashtable -ErrorAction Stop
if ($settings -isnot [System.Collections.IDictionary]) { throw 'Run settings must be a JSON object.' }
$settingsRoot = Split-Path -Parent (Resolve-Path -LiteralPath $SettingsPath).Path
$options = @{ Mode = 'DryRun'; SearchOnly = $true; SearchMode = $Mode }
foreach ($key in @('HubSiteUrl', 'AdminUrl', 'ClientId', 'ReportDirectory')) {
    if ($PSBoundParameters.ContainsKey($key)) {
        $options[$key] = $PSBoundParameters[$key]
    } else {
        if (-not $settings.Contains($key) -or $settings[$key] -isnot [string] -or [string]::IsNullOrWhiteSpace($settings[$key])) {
            throw "Settings require a nonempty string for '$key'."
        }
        $options[$key] = $settings[$key]
        if ($key -eq 'ReportDirectory' -and -not [IO.Path]::IsPathRooted($options[$key])) {
            $options[$key] = Join-Path $settingsRoot $options[$key]
        }
    }
}
foreach ($key in @('SiteUrl', 'ExcludeSiteUrl', 'ExcludeHubSite', 'SiteListPath', 'ForceAuthentication', 'DryRun', 'WhatIf', 'Confirm')) {
    if ($PSBoundParameters.ContainsKey($key)) { $options[$key] = $PSBoundParameters[$key] }
}

Import-Module (Join-Path $PSScriptRoot 'PulseHubApps.psm1') -Force -ErrorAction Stop
Import-Module PnP.PowerShell -MinimumVersion 3.2.0 -ErrorAction Stop
$summary = Invoke-PulseHubApps @options
$summaryText = Format-PulseRunSummary -Summary $summary
$summaryText | Set-Content -LiteralPath $summary.TerminalSummaryPath -Encoding utf8 -WhatIf:$false -ErrorAction Stop
Write-Host $summaryText
if ($PassThru) { $summary }
if ($summary.HasFailures) { throw "Search settings run recorded errors. Review $($summary.ReportDirectory)." }
if ($summary.HasWarnings) { Write-Warning "Search settings run completed with skipped entries or warnings. Review $($summary.ReportDirectory)." }


