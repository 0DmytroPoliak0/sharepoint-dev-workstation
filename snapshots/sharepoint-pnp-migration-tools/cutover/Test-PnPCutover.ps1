#requires -Version 7.2
# Offline regression tests. PnP calls are simulated; no tenant connection is used.
[CmdletBinding()]
param([string]$OutputDirectory = (Join-Path $PSScriptRoot 'test-results'))
$ErrorActionPreference = 'Stop'
$global:pnpTest_report = [Collections.Generic.List[object]]::new()
$global:pnpTest_fixture = Join-Path $PSScriptRoot 'fixtures/TopicHome-changedID.pnp'
$global:pnpTest_output = Join-Path $OutputDirectory ([guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $global:pnpTest_output -Force | Out-Null
function Read-Parts([xml]$doc, [bool]$Regenerate) {
    @($doc.SelectNodes("//*[local-name()='CanvasControl' and @WebPartType='Custom']") | ForEach-Object {
        $j = $_.GetAttribute('JsonControlData') | ConvertFrom-Json -AsHashtable
        [pscustomobject]@{Title='PnP Search';WebPartId=$_.GetAttribute('ControlId');InstanceId= $(if ($Regenerate) {[guid]::NewGuid().ToString()} else {$j.id});PropertiesJson=($j.properties | ConvertTo-Json -Depth 100 -Compress);DynamicDataPaths=($j.dynamicDataPaths | ConvertTo-Json -Depth 100 -Compress);DynamicDataValues=($j.dynamicDataValues | ConvertTo-Json -Depth 100 -Compress);ServerProcessedContent='{}';DataVersion='1.0'}
    })
}
function Reset-State {
    $global:pnpTest_doc = [xml](Get-Content $global:pnpTest_fixture -Raw)
    $global:pnpTest_parts = Read-Parts $global:pnpTest_doc $false
    $global:pnpTest_writes=0; $global:pnpTest_published=0; $global:pnpTest_aequos=$false; $global:pnpTest_missing=$false; $global:pnpTest_breakRepair=$false; $global:pnpTest_keepIds=$false
}
function Get-PnPWeb { [pscustomobject]@{Url='https://example.sharepoint.com/sites/pilot'} }
function Get-PnPApp { param($Scope)
    if ($global:pnpTest_aequos -and $Scope -eq 'Tenant') { [pscustomobject]@{Title='aequos - Modern Data Visualizer Web Parts';InstalledVersion='1.5.5.0'} }
    if (-not $global:pnpTest_missing) { [pscustomobject]@{Title='PnP Modern Search - Search Web Parts - v4';AppCatalogVersion='4.23.3.0';InstalledVersion='4.23.3.0';Deployed=$true} }
}
function Get-PnPPageComponent { param($Page,$InstanceId)
    if ($InstanceId) { $global:pnpTest_parts | Where-Object InstanceId -eq $InstanceId } else { $global:pnpTest_parts }
}
function Get-PnPAvailablePageComponents { param($Page)
    # Real custom components may use uppercase, brace-wrapped IDs; cover both formats.
    '{544C1372-7E5A-49EC-8DB6-812F76C375F2}','544c1372-42df-47c3-94d6-017428cd2baf' | ForEach-Object { [pscustomobject]@{Id=$_} }
}
function Export-PnPPage { param($Identity,$Out) $global:pnpTest_doc.Save($Out) }
function Invoke-PnPSiteTemplate { param($Path)
    $global:pnpTest_writes++
    $converted = [xml](Get-Content $Path -Raw)
    if ($converted.SelectSingleNode("//*[local-name()='ClientSidePage']").GetAttribute('Publish') -ne 'false') { throw 'Import must not publish.' }
    $global:pnpTest_parts = Read-Parts $converted (-not $global:pnpTest_keepIds)
}
function Set-PnPPageWebPart { param($Page,$Identity,$PropertiesJson)
    $global:pnpTest_writes++
    if ($global:pnpTest_breakRepair) { return }
    $p = $global:pnpTest_parts | Where-Object InstanceId -eq $Identity
    $j = $PropertiesJson | ConvertFrom-Json -AsHashtable
    $p.DynamicDataPaths = $j.dynamicDataPaths | ConvertTo-Json -Depth 100 -Compress
    $p.DynamicDataValues = $j.dynamicDataValues | ConvertTo-Json -Depth 100 -Compress
    $p.PropertiesJson = $j.properties | ConvertTo-Json -Depth 100 -Compress
}
function Set-PnPPage { param($Identity,[switch]$Publish) $global:pnpTest_published++ }
function Assert($condition,[string]$message) { if (-not $condition) { throw $message } }
function Run-Cutover { param([switch]$Apply,[switch]$Publish)
    & (Join-Path $PSScriptRoot 'Invoke-PnPPageIdCutover.ps1') -PageName TopicHome.aspx -OutputDirectory $global:pnpTest_output -Apply:$Apply -Publish:$Publish -Confirm:$false
}
function Expect-Failure([scriptblock]$Action,[string]$Pattern) {
    $caught=$false
    try { & $Action | Out-Null } catch { $caught=$true; Assert ($_.Exception.Message -match $Pattern) "Unexpected error: $_" }
    Assert $caught 'Expected failure did not occur.'
}
function Test([string]$Name,[scriptblock]$Body) {
    Reset-State
    try { & $Body; $global:pnpTest_report.Add([pscustomobject]@{Test=$Name;Passed=$true;Error=''}) }
    catch { $global:pnpTest_report.Add([pscustomobject]@{Test=$Name;Passed=$false;Error=$_.Exception.Message}) }
}
Test 'Layout-only controls are rejected before import or publish' {
    foreach ($type in @(1,14)) {
        Reset-State
        $source=$global:pnpTest_doc.SelectSingleNode("//*[local-name()='CanvasControl' and @WebPartType='Custom']")
        $extra=$source.CloneNode($true)
        $extra.SetAttribute('ControlId',[guid]::NewGuid().ToString())
        $extra.SetAttribute('JsonControlData',(@{controlType=$type;id='emptySection';webPartId=$null;properties=@{}} | ConvertTo-Json -Compress))
        $null=$source.ParentNode.AppendChild($extra)
        Expect-Failure { Run-Cutover -Apply -Publish } 'Unsupported layout control'
        Assert ($global:pnpTest_writes -eq 0 -and $global:pnpTest_published -eq 0) 'Unsafe layout was imported.'
    }
}
Test 'Prepare exports backup without SharePoint writes' {
    $r=& (Join-Path $PSScriptRoot 'Invoke-PnPPageIdCutover.ps1') -PageName TopicHome.aspx -OutputDirectory $global:pnpTest_output -CreateBackup
    Assert ($r.Status -eq 'PreparedOnly' -and $global:pnpTest_writes -eq 0) 'Prepare changed SharePoint.'
    Assert ((Get-FileHash $r.BackupFile).Hash -eq (Get-FileHash $global:pnpTest_fixture).Hash) 'Backup differs from fixture.'
}
Test 'Apply remaps IDs, repairs connections, preserves layout and query scope' {
    $original = $global:pnpTest_parts[1].PropertiesJson | ConvertFrom-Json -AsHashtable
    $r=Run-Cutover -Apply
    Assert ($r.Status -eq 'ConvertedAndVerified' -and $r.ConnectionsRepaired -eq 1) 'Apply did not repair connection.'
    $p=$global:pnpTest_parts[1].PropertiesJson | ConvertFrom-Json -AsHashtable
    Assert ($p.dataSourceProperties.queryTemplate -eq '{searchTerms} Path:{site.absoluteUrl}/SitePages') 'Incorrect query.'
    Assert (($p.layoutProperties | ConvertTo-Json -Depth 100 -Compress) -eq ($original.layoutProperties | ConvertTo-Json -Depth 100 -Compress)) 'Layout changed.'
    Assert ($global:pnpTest_published -eq 0) 'Published without request.'
}
Test 'Publish occurs after successful verification' { $null=Run-Cutover -Apply -Publish; Assert ($global:pnpTest_published -eq 1) 'Not published.' }
Test 'Failed connection verification does not publish' { $global:pnpTest_breakRepair=$true; Expect-Failure { Run-Cutover -Apply -Publish } 'Stale'; Assert ($global:pnpTest_published -eq 0) 'Published failed page.' }
Test 'Aequos blocks conversion before writes' { $global:pnpTest_aequos=$true; Expect-Failure { Run-Cutover -Apply } 'Aequos'; Assert ($global:pnpTest_writes -eq 0) 'Unexpected write.' }
Test 'Missing official installation blocks conversion' { $global:pnpTest_missing=$true; Expect-Failure { Run-Cutover -Apply } 'installed official'; Assert ($global:pnpTest_writes -eq 0) 'Unexpected write.' }
Test 'Duplicate component types require review' { $global:pnpTest_parts += $global:pnpTest_parts[0]; Expect-Failure { Run-Cutover -Apply } 'Multiple instances'; Assert ($global:pnpTest_writes -eq 0) 'Unexpected write.' }
Test 'Mixed IDs require review' { $global:pnpTest_parts[0].WebPartId='544c1372-7e5a-49ec-8db6-812f76c375f2'; Expect-Failure { Run-Cutover -Apply } 'both changed-ID'; Assert ($global:pnpTest_writes -eq 0) 'Unexpected write.' }
Test 'Already converted page is a no-op' { $null=Run-Cutover -Apply; $writes=$global:pnpTest_writes; $r=Run-Cutover -Apply; Assert ($r.Status -eq 'AlreadyOfficial' -and $global:pnpTest_writes -eq $writes) 'Repeat wrote page.' }
Test 'Preserved instance IDs are accepted' { $global:pnpTest_keepIds=$true; $r=Run-Cutover -Apply; Assert ($r.Status -eq 'ConvertedAndVerified') 'Preserved IDs rejected.' }
Test 'Missing connection target blocks before import' {
    $c=$global:pnpTest_doc.SelectNodes("//*[local-name()='CanvasControl' and @WebPartType='Custom']")[1]
    $c.SetAttribute('JsonControlData', $c.GetAttribute('JsonControlData').Replace('9edf2b92-df14-4e6e-bb49-8693c8025e37','aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'))
    Expect-Failure { Run-Cutover -Apply } 'unrelated or missing'; Assert ($global:pnpTest_writes -eq 0) 'Unexpected write.'
}
Test 'Batch refuses a different site before writes' {
    $manifest=Join-Path $global:pnpTest_output 'wrong-site.csv'
    [pscustomobject]@{SiteUrl='https://example.sharepoint.com/sites/other';PageName='TopicHome.aspx'} | Export-Csv $manifest -NoTypeInformation
    Expect-Failure { & (Join-Path $PSScriptRoot 'Invoke-PnPCutoverBatch.ps1') -Manifest $manifest -OutputDirectory $global:pnpTest_output -Apply -Confirm:$false } 'does not match'
    Assert ($global:pnpTest_writes -eq 0) 'Unexpected write.'
}
Test 'Batch applies a reviewed page manifest' {
    $manifest=Join-Path $global:pnpTest_output 'pages.csv'
    [pscustomobject]@{SiteUrl='https://example.sharepoint.com/sites/pilot';PageName='TopicHome.aspx'} | Export-Csv $manifest -NoTypeInformation
    $r=& (Join-Path $PSScriptRoot 'Invoke-PnPCutoverBatch.ps1') -Manifest $manifest -OutputDirectory $global:pnpTest_output -Apply -Confirm:$false
    Assert ($r.Status -eq 'ConvertedAndVerified') 'Batch failed.'
}
function Get-PnPList { param($Includes) [pscustomobject]@{Id='list';BaseTemplate=119;RootFolder=[pscustomobject]@{ServerRelativeUrl='/sites/pilot/SitePages'}} }
function Get-PnPListItem { param($List,$PageSize,$Fields) @{FileRef='/sites/pilot/SitePages/TopicHome.aspx';FileLeafRef='TopicHome.aspx';FSObjType=0} }
Test 'Inventory finds transitional components and generates candidate manifest' {
    $r=& (Join-Path $PSScriptRoot 'Get-PnPMigrationInventory.ps1') -OutputDirectory $global:pnpTest_output
    Assert ($r.Complete -and $r.HealthBCComponents -eq 2 -and $r.PagesScanned -eq 1) 'Incorrect inventory.'
    $manifest=@(Import-Csv (Join-Path $r.OutputDirectory 'candidate-pages.csv'))
    Assert ($manifest.Count -eq 1 -and $manifest[0].PageName -eq 'TopicHome.aspx') 'Incorrect candidates.'
}
Test 'Inventory keeps shared IDs ambiguous instead of identifying Aequos by ID' {
    $null=Run-Cutover -Apply
    $r=& (Join-Path $PSScriptRoot 'Get-PnPMigrationInventory.ps1') -OutputDirectory $global:pnpTest_output
    Assert ($r.HealthBCComponents -eq 0 -and $r.SharedIdComponents -eq 2) 'Shared IDs misclassified.'
}
Test 'WhatIf creates no SharePoint writes' {
    $null=& (Join-Path $PSScriptRoot 'Invoke-PnPPageIdCutover.ps1') -PageName TopicHome.aspx -OutputDirectory $global:pnpTest_output -Apply -WhatIf
    Assert ($global:pnpTest_writes -eq 0 -and $global:pnpTest_published -eq 0) 'WhatIf wrote SharePoint.'
}
Test 'SkipBackup applies without retaining original export' {
    $folder=Join-Path $global:pnpTest_output 'skip-apply'
    $r=& (Join-Path $PSScriptRoot 'Invoke-PnPPageIdCutover.ps1') -PageName TopicHome.aspx -OutputDirectory $folder -Apply -Confirm:$false
    Assert ($r.Status -eq 'ConvertedAndVerified' -and $r.BackupSkipped -and $null -eq $r.BackupFile) 'Backup status incorrect.'
    Assert (@(Get-ChildItem $folder -Filter '*-before-*.pnp').Count -eq 0) 'Backup retained.'
    Assert (@(Get-ChildItem $folder -Filter '*-working-*.pnp').Count -eq 0) 'Temporary export retained.'
    Assert (Test-Path $r.ConvertedFile) 'Converted template missing.'
}
Test 'SkipBackup failure explains that recovery export is absent' {
    $global:pnpTest_breakRepair=$true
    Expect-Failure { & (Join-Path $PSScriptRoot 'Invoke-PnPPageIdCutover.ps1') -PageName TopicHome.aspx -OutputDirectory $global:pnpTest_output -Apply -SkipBackup -Confirm:$false } 'No backup was retained'
}
Test 'Batch forwards SkipBackup' {
    $manifest=Join-Path $global:pnpTest_output 'skip-pages.csv'
    [pscustomobject]@{SiteUrl='https://example.sharepoint.com/sites/pilot';PageName='TopicHome.aspx'} | Export-Csv $manifest -NoTypeInformation
    $r=& (Join-Path $PSScriptRoot 'Invoke-PnPCutoverBatch.ps1') -Manifest $manifest -OutputDirectory $global:pnpTest_output -Apply -SkipBackup -Confirm:$false
    Assert ($r.Status -eq 'ConvertedAndVerified' -and $r.BackupSkipped -and $null -eq $r.BackupFile) 'Batch failed to forward backup choice.'
}
function Read-Host { param($Prompt) $global:pnpTest_answer }
Test 'Step mode can stop before SharePoint changes' {
    $global:pnpTest_answer='STOP'
    Expect-Failure { & (Join-Path $PSScriptRoot 'Invoke-PnPPageIdCutover.ps1') -PageName TopicHome.aspx -OutputDirectory $global:pnpTest_output -Apply -StepByStep -Confirm:$false } 'Stopped by operator'
    Assert ($global:pnpTest_writes -eq 0) 'Operator stop changed page.'
}
Test 'Step mode continues and records ordered stages' {
    $global:pnpTest_answer='CONTINUE'
    $r=& (Join-Path $PSScriptRoot 'Invoke-PnPPageIdCutover.ps1') -PageName TopicHome.aspx -OutputDirectory $global:pnpTest_output -Apply -StepByStep -Confirm:$false
    $events=@(Get-Content $r.LogFile | ForEach-Object { $_ | ConvertFrom-Json })
    Assert (($events.Stage -join ',') -eq 'Checked,BackupOff,Prepared,Applying,Imported,ConnectionsRepaired,Verified,Complete') 'Missing/out-of-order log events.'
    Assert ($r.BackupSkipped -and $global:pnpTest_published -eq 0) 'Unexpected backup/publication.'
}
$global:pnpTest_report | ConvertTo-Json -Depth 10 | Set-Content (Join-Path $global:pnpTest_output 'results.json')
$global:pnpTest_report | Format-Table -AutoSize
Write-Output "Report: $global:pnpTest_output/results.json"
if (@($global:pnpTest_report | Where-Object Passed -eq $false).Count -gt 0) { throw 'Regression tests failed.' }
