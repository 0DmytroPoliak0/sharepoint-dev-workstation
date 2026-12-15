#requires -Version 7.4
$ErrorActionPreference='Stop'
$script=Join-Path $PSScriptRoot '../PnP-Migration-Automation-Prototype/Scripts/Manage-SiteApp.ps1'
$out=Join-Path $PSScriptRoot ('test-results/app-automation-'+[guid]::NewGuid().ToString('N'))
$global:aa_site='';$global:aa_installed='';$global:aa_installCalls=0;$global:aa_identity='';$global:aa_duplicates=$false
function Connect-PnPOnline{param($Url,[switch]$Interactive,$ClientId,$ErrorAction)$global:aa_site=$Url}
function Get-PnPWeb{[pscustomobject]@{Url=$global:aa_site}}
function Get-PnPApp{param($Scope)
 $item=[pscustomobject]@{Id='11111111-1111-1111-1111-111111111111';Title='PnP Modern Search - HealthBC IDs - v4';AppCatalogVersion='4.23.3.1';InstalledVersion=$global:aa_installed;Deployed=$true}
 $item
 if($global:aa_duplicates){$item}
}
function Install-PnPApp{param($Identity,$Scope,[switch]$Wait,$ErrorAction)$global:aa_installCalls++;$global:aa_identity=[string]$Identity;$global:aa_installed='4.23.3.1'}
function Read-Host{param($Prompt)'INSTALL'}
& $script -Action Check -App HealthBC -SiteUrls @('https://example.sharepoint.com/sites/sample-7692c3ad') -LogDirectory $out
if($global:aa_installCalls){throw 'Check performed an install.'}
& $script -Action Install -App HealthBC -SiteUrls @('https://example.sharepoint.com/sites/sample-7692c3ad') -LogDirectory $out
if($global:aa_installCalls -ne 1 -or $global:aa_identity -ne '11111111-1111-1111-1111-111111111111'){throw 'Install did not use discovered catalogue ID.'}
& $script -Action Install -App HealthBC -SiteUrls @('https://example.sharepoint.com/sites/sample-7692c3ad') -LogDirectory $out
if($global:aa_installCalls -ne 1){throw 'Already-installed app was installed again.'}
$global:aa_installed='';$global:aa_duplicates=$true;$failed=$false
try{& $script -Action Install -App HealthBC -SiteUrls @('https://example.sharepoint.com/sites/sample-7692c3ad') -LogDirectory $out}catch{$failed=$true}
if(-not $failed -or $global:aa_installCalls -ne 1){throw 'Ambiguous catalogue app was not safely rejected.'}
Write-Host 'PASS: check is read-only, install uses discovered ID, rerun is idempotent, ambiguity stops before installation. No SharePoint calls.'
