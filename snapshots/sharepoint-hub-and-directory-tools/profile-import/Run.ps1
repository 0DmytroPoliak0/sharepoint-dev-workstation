#Requires -Version 7.4
<#
.SYNOPSIS
Checks the Pulse export, or checks and imports it when -Apply is supplied.
.DESCRIPTION
Uses the reviewed config beside this launcher. By default, finds the newest
timestamped UserProfiles export in the configured SourceDirectory. No manual
copying or renaming is required. -InputPath explicitly selects a snapshot.
The importer owns one batch ShouldProcess decision: -WhatIf and -Confirm are
forwarded to it. Internal file/module reads do not request confirmation.
This launcher never installs modules, provisions users or changes permissions.
.EXAMPLE
.\Run.ps1
.EXAMPLE
.\Run.ps1 -Apply -MaxRows 100 -Confirm
.EXAMPLE
.\Run.ps1 -Apply
.EXAMPLE
.\Run.ps1 -InputPath 'C:\Exports\UserProfiles_2026-11-05.txt'
#>
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
param(
    [switch]$Apply,
    [ValidateNotNullOrEmpty()][string]$InputPath,
    [ValidateRange(1, 2147483647)][int]$MaxRows = [int]::MaxValue
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$requestedWhatIf = [bool]$WhatIfPreference
$requestedConfirmPreference = $ConfirmPreference
$ConfirmPreference = 'None'
$WhatIfPreference = $false

$importScript = Join-Path $PSScriptRoot 'Import-PulseUserProfiles.ps1'
$reviewedConfig = Join-Path $PSScriptRoot 'Import-PulseUserProfiles.reviewed.json'
foreach ($requiredFile in @($importScript, $reviewedConfig)) {
    if (-not (Test-Path -LiteralPath $requiredFile -PathType Leaf)) {
        throw "Missing package file: $requiredFile. Keep the launcher, importer and reviewed config in the same folder."
    }
}
$config = Get-Content -LiteralPath $reviewedConfig -Raw | ConvertFrom-Json
$automaticInput = -not $PSBoundParameters.ContainsKey('InputPath')
if ($automaticInput) {
    if (-not $config.PSObject.Properties['SourceDirectory'] -or
        [string]::IsNullOrWhiteSpace([string]$config.SourceDirectory)) {
        throw 'One-time setup: set SourceDirectory in Import-PulseUserProfiles.reviewed.json to the existing export folder on the old server. No manual export copying is required.'
    }
    $sourceDirectory = [string]$config.SourceDirectory
    if (-not [IO.Path]::IsPathRooted($sourceDirectory)) {
        $sourceDirectory = Join-Path $PSScriptRoot $sourceDirectory
    }
    try {
        $exports = @(Get-ChildItem -LiteralPath $sourceDirectory -File -Filter 'UserProfiles_*.txt' -ErrorAction Stop |
            Where-Object { $_.Name -match '^UserProfiles_\d{4}-\d{2}-\d{2}-\d{2}-\d{2}-\d{2}\.txt$' } |
            Sort-Object LastWriteTimeUtc -Descending)
    }
    catch {
        throw "Cannot read the configured export folder: $sourceDirectory. Check this path and the signed-in Windows account's read access from the machine running this command. No SharePoint connection was made."
    }
    if ($exports.Count -eq 0) {
        throw "No timestamped UserProfiles export was found in $sourceDirectory. The old exporter must produce the source data before it can be imported."
    }
    $selectedExport = $exports[0]
    if ($exports.Count -gt 1 -and $exports[1].LastWriteTimeUtc -eq $selectedExport.LastWriteTimeUtc) {
        throw 'Two exports share the newest modification time. Select the intended snapshot explicitly with -InputPath.'
    }
    $age = [DateTime]::UtcNow - $selectedExport.LastWriteTimeUtc
    if ($age.TotalSeconds -lt 120) {
        throw 'The newest export was modified less than two minutes ago. Let the old export finish before retrying. An older export will not be substituted.'
    }
    if ($selectedExport.Length -eq 0) { throw 'The newest export is empty. An older export will not be substituted.' }
    $maxAgeHours = 24.0
    if ($config.PSObject.Properties['MaxExportAgeHours']) {
        $maxAgeHours = [double]$config.MaxExportAgeHours
    }
    if ([double]::IsNaN($maxAgeHours) -or [double]::IsInfinity($maxAgeHours) -or $maxAgeHours -le 0) {
        throw 'MaxExportAgeHours must be a positive number in the reviewed config.'
    }
    if ($age.TotalHours -gt $maxAgeHours) {
        if ($Apply -and -not $requestedWhatIf) {
            throw "The newest export is older than the configured $maxAgeHours-hour limit. Generate a current export before Apply. No SharePoint connection was made."
        }
        Write-Warning "The newest export is older than $maxAgeHours hours. This check can inspect it, but automatic Apply requires a current export."
    }
    $InputPath = $selectedExport.FullName
    Write-Host "Automatic source: $($selectedExport.Name)"
    Write-Host "Export last modified: $($selectedExport.LastWriteTimeUtc.ToString('yyyy-MM-dd HH:mm:ss')) UTC"
}
if (-not [IO.Path]::IsPathRooted($InputPath)) { $InputPath = Join-Path $PSScriptRoot $InputPath }
$InputPath = [IO.Path]::GetFullPath($InputPath)
if (-not (Test-Path -LiteralPath $InputPath -PathType Leaf)) {
    throw "Selected export file not found: $InputPath. Check the explicit -InputPath or the configured source folder."
}

$approvedModules = @(Get-Module -ListAvailable -Name PnP.PowerShell |
    Where-Object { $_.Version -ge [version]'3.2.0' })
if ($approvedModules.Count -eq 0) {
    throw 'PnP.PowerShell 3.2.0 or later must already be installed in PowerShell 7. This launcher does not install software. Use the workstation where the read-only checks succeeded.'
}

$mode = if ($Apply) { 'Apply' } else { 'Check' }
Write-Host 'Pulse UserProfiles importer - reviewed DEV configuration' -ForegroundColor Cyan
if ($Apply -and -not $requestedWhatIf) {
    Write-Host 'CHECK AND IMPORT: validates the selected records first; any blocked row stops all writes in this run.' -ForegroundColor Yellow
}
else {
    Write-Host 'READ-ONLY CHECK: SharePoint will not be changed.' -ForegroundColor Cyan
}
if ($MaxRows -ne [int]::MaxValue) {
    Write-Host "Scope: first $MaxRows data records. Full input structure and duplicate keys are still validated."
}
else { Write-Host 'Scope: all data records in the chosen export.' }

# Do not wrap this in another ShouldProcess call: the importer performs the
# checks and owns the single batch write confirmation and verification boundary.
$importArguments = @{
    Mode = $mode
    ConfigPath = $reviewedConfig
    InputPath = $InputPath
    MaxRows = $MaxRows
    WhatIf = $requestedWhatIf
}
if ($PSBoundParameters.ContainsKey('Confirm')) {
    $importArguments.Confirm = [bool]$PSBoundParameters['Confirm']
}
$ConfirmPreference = $requestedConfirmPreference
try { & $importScript @importArguments }
finally { $ConfirmPreference = 'None' }
