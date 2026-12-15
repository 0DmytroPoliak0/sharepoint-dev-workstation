#requires -Version 7.4
# Isolated offline launcher tests, outside the operator distribution.
$ErrorActionPreference='Stop'
$testRoot=Join-Path $PSScriptRoot ('test-results/runner-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $testRoot -Force | Out-Null
$source=Join-Path (Split-Path $PSScriptRoot) 'PnP-Migration/Run.ps1'
$report=[Collections.Generic.List[object]]::new()
$stub=@'
[CmdletBinding(SupportsShouldProcess)]
param($PageName,$OutputDirectory,$OfficialPackageScope,$OfficialPackageVersion,[switch]$Apply,[switch]$StepByStep,[switch]$CreateBackup,[switch]$Publish)
$global:runnerCalls.Add([pscustomobject]@{Page=$PageName;Scope=$OfficialPackageScope;Version=$OfficialPackageVersion;Apply=[bool]$Apply;Steps=[bool]$StepByStep;Backup=[bool]$CreateBackup;Publish=[bool]$Publish})
if ($global:runnerFail -eq $PageName) { throw 'Simulated page failure' }
[pscustomobject]@{PageName=$PageName;Status=$(if($Apply){'ConvertedAndVerified'}else{'PreparedOnly'})}
'@
function Read-Host { param($Prompt) $global:runnerChoice }
function Import-Module { [CmdletBinding()]param($Name) }
function Connect-PnPOnline { [CmdletBinding()]param($Url,[switch]$Interactive,$ClientId) $global:runnerUrl=$Url; $global:runnerConnections++; if($ClientId -ne '05620b62-c350-4b76-a9c2-01e9107706d3'){throw 'Client ID changed'} }
function Get-PnPWeb { [CmdletBinding()]param() [pscustomobject]@{Url=$global:runnerUrl} }
function Get-PnPApp { [CmdletBinding()]param($Scope) if($Scope -eq $global:runnerScope){[pscustomobject]@{Title='PnP Modern Search - Search Web Parts - v4';AppCatalogVersion='4.23.3.0';InstalledVersion='4.23.3.0';Deployed=$true}} }
function Assert($Value,$Message){if(-not $Value){throw $Message}}
function Test($Name,[scriptblock]$Body){
    $global:runnerCalls=[Collections.Generic.List[object]]::new();$global:runnerConnections=0;$global:runnerScope='Tenant';$global:runnerChoice='1';$global:runnerFail=''
    $folder=Join-Path $testRoot ([guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path (Join-Path $folder Scripts) -Force | Out-Null
    Copy-Item $source (Join-Path $folder Run.ps1)
    Set-Content (Join-Path $folder 'Scripts/Invoke-PnPPageIdCutover.ps1') $stub
    $config=@{Sites=@(@{SiteUrl='https://example.sharepoint.com/sites/sample-9f86d081';Pages=@('Home.aspx','TopicHome.aspx')})}
    try { & $Body; $report.Add([pscustomobject]@{Test=$Name;Passed=$true;Error=''}) }catch{$report.Add([pscustomobject]@{Test=$Name;Passed=$false;Error=$_.Exception.Message})}
}
function Run-Test { $config | ConvertTo-Json -Depth 10 | Set-Content (Join-Path $folder Sites.json); & (Join-Path $folder Run.ps1) | Out-Null }
Test 'Check-only processes listed pages with fixed defaults' { Run-Test; Assert ($global:runnerCalls.Count -eq 2) 'Missing pages'; foreach($call in $global:runnerCalls){Assert (-not $call.Apply -and -not $call.Backup -and -not $call.Publish -and $call.Version -eq '4.23.3.0') 'Defaults changed'} }
Test 'Convert uses per-page checkpoints and detects Site fallback' { $global:runnerScope='Site';$global:runnerChoice='2';Run-Test;foreach($call in $global:runnerCalls){Assert ($call.Apply -and $call.Steps -and $call.Scope -eq 'Site' -and -not $call.Backup -and $call.Publish) 'Incorrect conversion options'} }
Test 'Multiple sites reconnect and process explicit lists' { $config.Sites+=@{SiteUrl='https://example.sharepoint.com/sites/sample-60303ae2';Pages=@('Home.aspx')};Run-Test;Assert ($global:runnerConnections -eq 2 -and $global:runnerCalls.Count -eq 3) 'Sites not processed' }
Test 'Invalid host rejected before authentication' { $config.Sites[0].SiteUrl='https://example.sharepoint.com/sites/sample-9f86d081';$caught=$false;try{Run-Test}catch{$caught=$true};Assert ($caught -and $global:runnerConnections -eq 0) 'Invalid host accepted' }
Test 'Duplicate pages rejected before authentication' { $config.Sites[0].Pages=@('Home.aspx','home.aspx');$caught=$false;try{Run-Test}catch{$caught=$true};Assert ($caught -and $global:runnerConnections -eq 0) 'Duplicate accepted' }
Test 'First page failure stops and writes error log' { $global:runnerChoice='2';$global:runnerFail='Home.aspx';$caught=$false;try{Run-Test}catch{$caught=$true};Assert ($caught -and $global:runnerCalls.Count -eq 1) 'Did not stop';$log=Get-ChildItem (Join-Path $folder Logs) -Filter session.jsonl -Recurse;$events=@(Get-Content $log.FullName | ConvertFrom-Json);Assert ($events[-1].Stage -eq 'FailedOrStopped') 'Missing error log' }
Test 'Exit option performs no authentication or conversion' { $global:runnerChoice='exit';Run-Test;Assert ($global:runnerConnections -eq 0 -and $global:runnerCalls.Count -eq 0) 'Exit performed work' }
$report | ConvertTo-Json -Depth 5 | Set-Content (Join-Path $testRoot results.json)
$report | Format-Table -AutoSize
Write-Output "Report: $testRoot/results.json"
if(@($report|Where-Object Passed -eq $false).Count){throw 'Runner tests failed'}
