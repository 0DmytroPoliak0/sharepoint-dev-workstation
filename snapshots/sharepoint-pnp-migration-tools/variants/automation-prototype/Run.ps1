#requires -Version 7.4
[CmdletBinding()]
param()
$ErrorActionPreference='Stop'
$configPath=Join-Path $PSScriptRoot 'Sites.json'
$config=Get-Content -LiteralPath $configPath -Raw|ConvertFrom-Json -AsHashtable
if(@($config.Keys).Count -ne 1 -or $config.Sites -isnot [array] -or -not $config.Sites.Count){throw 'Sites.json must contain a nonempty Sites array.'}
$sites=@($config.Sites|ForEach-Object {
    if($_.Count -ne 2 -or -not $_.Contains('SiteUrl') -or -not $_.Contains('Pages')){throw 'Each entry must contain only SiteUrl and Pages.'}
    $uri=$null
    if(-not [uri]::TryCreate([string]$_.SiteUrl,[UriKind]::Absolute,[ref]$uri) -or $uri.Scheme -ne 'https' -or $uri.Host -notin @('legacy-af7ad366.example.org','legacy-d430274b.example.org') -or $uri.AbsolutePath -notmatch '^/(sites|teams)/[^/]+/?$'){throw "Invalid site URL: $($_.SiteUrl)"}
    $uri.AbsoluteUri.TrimEnd('/')
}|Select-Object -Unique)
Write-Host "Loaded $($sites.Count) site(s) from Sites.json."
Write-Host '1 = Check page conversion (no changes)'
Write-Host '2 = Convert, verify and publish pages step by step'
Write-Host '3 = Check HealthBC PnP installation on sites'
Write-Host '4 = Install HealthBC PnP on sites step by step'
Write-Host '5 = Check official PnP installation on sites'
Write-Host '6 = Install official PnP on sites step by step'
$choice=Read-Host 'Choose 1-6; anything else exits'
if($choice -notin @('1','2','3','4','5','6')){Write-Host 'Exited. Nothing changed.';return}
Import-Module PnP.PowerShell -ErrorAction Stop
if($choice -in @('1','2')){
    & (Join-Path $PSScriptRoot 'Scripts/Convert-Pages.ps1') -Choice $choice
    return
}
$action=if($choice -in @('4','6')){'Install'}else{'Check'}
$app=if($choice -in @('3','4')){'HealthBC'}else{'Official'}
$logs=Join-Path $PSScriptRoot ('Logs/run-'+(Get-Date -Format 'yyyyMMdd-HHmmss')+'-'+[guid]::NewGuid().ToString('N').Substring(0,8))
& (Join-Path $PSScriptRoot 'Scripts/Manage-SiteApp.ps1') -Action $action -App $app -SiteUrls $sites -LogDirectory $logs
