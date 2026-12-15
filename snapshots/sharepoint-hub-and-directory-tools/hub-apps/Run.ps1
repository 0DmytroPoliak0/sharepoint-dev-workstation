#Requires -Version 7.4
<# Start here for the guided launcher. No SharePoint connection is made until
   an action is selected. Enter defaults to a dry run across all Pulse hub sites. #>
[CmdletBinding()]
param(
    [string]$SettingsPath = (Join-Path $PSScriptRoot 'Run.settings.json'),
    [switch]$ForceAuthentication
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$settings = Get-Content -LiteralPath $SettingsPath -Raw -ErrorAction Stop | ConvertFrom-Json -AsHashtable -ErrorAction Stop
if ($settings -isnot [System.Collections.IDictionary]) { throw 'Run settings must be a JSON object.' }
$settingsRoot = Split-Path -Parent (Resolve-Path -LiteralPath $SettingsPath).Path
$options = @{ Mode = 'DryRun' }
foreach ($key in @('HubSiteUrl','AdminUrl','ClientId','ManifestPath','ReportDirectory')) {
    if (-not $settings.Contains($key) -or $settings[$key] -isnot [string] -or [string]::IsNullOrWhiteSpace($settings[$key])) {
        throw "Settings require a nonempty string for '$key'."
    }
    $options[$key] = $settings[$key]
}
foreach ($key in @('ManifestPath','ReportDirectory')) {
    if (-not [IO.Path]::IsPathRooted([string]$options[$key])) { $options[$key] = Join-Path $settingsRoot $options[$key] }
}
if ($ForceAuthentication) { $options.ForceAuthentication = $true }
Write-Host ''
Write-Host 'PULSE APP INSTALLER'
Write-Host "Hub: $($options.HubSiteUrl)"
Write-Host '1 = Dry run across all Pulse hub sites (default; no SharePoint changes)'
Write-Host '2 = Install missing selected apps on all Pulse hub sites'
Write-Host '3 = Choose apps and/or sites'
Write-Host '4 = Inventory the app catalogue'
Write-Host '0 = Exit'
$choice = (Read-Host 'Choose 0-4; Enter = 1').Trim()
if (-not $choice) { $choice = '1' }
if ($choice -notin @('1','2','3','4')) { Write-Host 'Exited. Nothing changed.'; return }
if ($choice -eq '2') { $options.Mode = 'Install' }
if ($choice -eq '4') { $options.Mode = 'Inventory' }
if ($choice -eq '3') {
    $apps = @((Get-Content -LiteralPath $options.ManifestPath -Raw | ConvertFrom-Json).apps | Where-Object enabled -eq $true)
    $apps | Select-Object @{Name='Key';Expression={$_.key}}, @{Name='App';Expression={$_.displayName}} | Format-Table -AutoSize | Out-Host
    $keyInput = (Read-Host 'App keys separated by commas; Enter = all selected apps').Trim()
    if ($keyInput) {
        $keys = @($keyInput -split '[,;\s]+' | Where-Object { $_ } | Sort-Object -Unique)
        if (-not $keys.Count) { throw 'Enter at least one app key. No run was started.' }
        foreach ($key in $keys) { if ($key -notin @($apps | ForEach-Object { $_.key })) { throw "Unknown or disabled app key '$key'." } }
        $options.AppKey = $keys
    }
    Write-Host '1 = All Pulse hub sites (default; tenant administration access needed)'
    Write-Host '2 = Enter specific site URLs (site-owner access)'
    Write-Host '3 = Read site URLs from a CSV (site-owner access)'
    $scope = (Read-Host 'Choose scope 1-3; Enter = 1').Trim()
    if (-not $scope) { $scope = '1' }
    switch ($scope) {
        '1' { }
        '2' {
            $siteInput = (Read-Host 'Full HTTPS site URLs separated by commas').Trim()
            $sites = @($siteInput -split '[,;\s]+' | Where-Object { $_ } | Sort-Object -Unique)
            if (-not $sites.Count) { throw 'Enter at least one site URL. No run was started.' }
            $options.SiteUrl = $sites
        }
        '3' {
            $path = (Read-Host 'Full CSV path; file must contain a SiteUrl column').Trim().Trim('"')
            if (-not $path) { throw 'Enter a CSV path. No run was started.' }
            $options.SiteListPath = $path
        }
        default { throw 'Invalid scope. No run was started.' }
    }
    $action = (Read-Host '1 = Dry run (default), 2 = Install missing apps').Trim()
    if ($action -eq '2') { $options.Mode = 'Install' }
    elseif ($action -notin @('','1')) { throw 'Invalid action. No run was started.' }
}
$modeLabel = if ($options.Mode -eq 'DryRun') { 'Dry run' } else { $options.Mode }
Write-Host "Selected mode: $modeLabel"
Write-Host 'Existing installations are skipped; unpublished apps are logged and skipped.'
if (-not $options.ContainsKey('SiteUrl') -and -not $options.ContainsKey('SiteListPath') -and $options.Mode -ne 'Inventory') {
    Write-Host 'Hub discovery requires tenant administration access. Use -ForceAuthentication when starting Run.ps1 to choose another authorized account.'
}
& (Join-Path $PSScriptRoot 'Install-PulseHubApps.ps1') @options

