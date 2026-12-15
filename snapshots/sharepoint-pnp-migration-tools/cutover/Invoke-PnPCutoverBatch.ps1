#requires -Version 7.2
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)][string]$Manifest,
    [Parameter(Mandatory)][string]$OutputDirectory,
    [ValidateSet('Site','Tenant')][string]$OfficialPackageScope = 'Tenant',
    [string]$OfficialPackageVersion = '4.23.3.0',
    [switch]$Apply,
    [switch]$Publish,
    [switch]$CreateBackup,
    [switch]$StepByStep,
    [switch]$SkipBackup
)
$ErrorActionPreference = 'Stop'
$rows = @(Import-Csv -LiteralPath $Manifest)
if ($rows.Count -eq 0) { throw 'Manifest is empty.' }
$web = Get-PnPWeb
foreach ($row in $rows) {
    if ([string]::IsNullOrWhiteSpace($row.SiteUrl) -or [string]::IsNullOrWhiteSpace($row.PageName)) { throw 'Manifest requires SiteUrl and PageName columns.' }
    if ($row.SiteUrl.TrimEnd('/') -ne ([string]$web.Url).TrimEnd('/')) { throw 'Manifest site does not match the current connection. No pages changed.' }
    if ($row.PageName -notmatch '^[A-Za-z0-9][A-Za-z0-9._() -]*\.aspx$') { throw "Page requires manual review: $($row.PageName)" }
}
if (@($rows | Group-Object PageName | Where-Object Count -gt 1).Count -gt 0) { throw 'Duplicate pages in manifest.' }
$run = Join-Path ([IO.Path]::GetFullPath($OutputDirectory)) ('batch-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $run -Force | Out-Null
$log = Join-Path $run 'results.jsonl'
foreach ($row in $rows) {
    try {
        $arguments = @{PageName=$row.PageName; OutputDirectory=$run; OfficialPackageScope=$OfficialPackageScope; OfficialPackageVersion=$OfficialPackageVersion; SkipBackup=[bool]$SkipBackup; CreateBackup=[bool]$CreateBackup; StepByStep=[bool]$StepByStep}
        if ($Apply -and $PSCmdlet.ShouldProcess("$($row.SiteUrl)/SitePages/$($row.PageName)", 'Convert page to official PnP IDs')) {
            $arguments.Apply = $true
            $arguments.Confirm = $false
            $arguments.Publish = [bool]$Publish
        }
        $result = & (Join-Path $PSScriptRoot 'Invoke-PnPPageIdCutover.ps1') @arguments
        $result | ConvertTo-Json -Depth 20 -Compress | Add-Content $log
        $result
    } catch {
        [pscustomobject]@{PageName=$row.PageName; Status='Failed'; Error=$_.Exception.Message} | ConvertTo-Json -Compress | Add-Content $log
        throw "Stopped at $($row.PageName). Review $log and the page backups. $($_.Exception.Message)"
    }
}
