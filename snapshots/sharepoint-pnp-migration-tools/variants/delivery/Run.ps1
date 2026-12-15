#requires -Version 7.4
[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
# Fixed deployment settings; operators edit only Sites.json.
$clientIds = @{
    'legacy-d430274b.example.org' = '05620b62-c350-4b76-a9c2-01e9107706d3'
    'legacy-af7ad366.example.org' = '9bc3ab49-b65d-410a-85ad-de819febfddc'
}
$officialVersion = '4.23.3.0'
$configPath = Join-Path $PSScriptRoot 'Sites.json'
$converter = Join-Path $PSScriptRoot 'Scripts/Invoke-PnPDirectCutover.ps1'
$config = Get-Content -LiteralPath $configPath -Raw | ConvertFrom-Json -AsHashtable
if (@($config.Keys).Count -ne 1 -or -not $config.ContainsKey('Sites') -or $config.Sites -isnot [array] -or $config.Sites.Count -eq 0) {
    throw 'Sites.json must contain a Sites array with at least one site.'
}
$seen = @{}
foreach ($site in $config.Sites) {
    if ($site -isnot [System.Collections.IDictionary] -or $site.Count -ne 2 -or -not $site.Contains('SiteUrl') -or -not $site.Contains('Pages')) { throw 'Each site requires only SiteUrl and Pages.' }
    $uri = $null
    if (-not [uri]::TryCreate([string]$site.SiteUrl,[UriKind]::Absolute,[ref]$uri) -or $uri.Scheme -ne 'https' -or -not $clientIds.ContainsKey($uri.Host) -or $uri.UserInfo -or $uri.Query -or $uri.Fragment -or -not $uri.IsDefaultPort -or $uri.AbsolutePath -notmatch '^/(sites|teams)/[^/]+/?$') {
        throw "Invalid site URL: $($site.SiteUrl). Enter the full site URL in the approved test or production tenant, without a page path."
    }
    $site.SiteUrl = $uri.AbsoluteUri.TrimEnd('/')
    if ($site.Pages -isnot [array] -or $site.Pages.Count -eq 0) { throw 'Pages must be a nonempty array of page filenames.' }
    foreach ($page in $site.Pages) {
        if ($page -isnot [string] -or $page -notmatch '^[A-Za-z0-9][A-Za-z0-9._() -]*\.aspx$') { throw "Unsupported page filename: $page" }
        $key = "$($site.SiteUrl)/$page".ToLowerInvariant()
        if ($seen.ContainsKey($key)) { throw "Duplicate target: $key" }
        $seen[$key] = $true
    }
}
if (-not (Test-Path -LiteralPath $converter)) { throw 'Scripts folder is missing. Extract the complete PnP-Migration folder.' }
Write-Host "Loaded $($seen.Count) page(s) from Sites.json."
Write-Host '1 = Check only (no SharePoint page changes); 2 = Convert step by step; anything else = Exit'
$choice = Read-Host 'Choose 1 or 2'
if ($choice -notin @('1','2')) { Write-Host 'Exited. No pages changed.'; return }
Import-Module PnP.PowerShell -ErrorAction Stop
$runPath = Join-Path $PSScriptRoot ('Logs/run-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '-' + [guid]::NewGuid().ToString('N').Substring(0,8))
New-Item -ItemType Directory -Path $runPath -Force | Out-Null
$sessionLog = Join-Path $runPath 'session.jsonl'
function Write-RunEvent([string]$Stage,[string]$SiteUrl,[string]$PageName,[object]$Detail) {
    [pscustomobject]@{Time=(Get-Date).ToString('o');Stage=$Stage;SiteUrl=$SiteUrl;PageName=$PageName;Detail=$Detail} |
        ConvertTo-Json -Depth 20 -Compress | Add-Content -LiteralPath $sessionLog
}
Write-Host "Logs: $runPath"
$currentSite = ''; $currentPage = ''
try {
    foreach ($site in $config.Sites) {
        $currentSite = $site.SiteUrl; $currentPage = ''
        $clientId = $clientIds[([uri]$currentSite).Host]
        Write-RunEvent 'Connecting' $currentSite '' 'Interactive sign-in'
        Connect-PnPOnline -Url $currentSite -Interactive -ClientId $clientId -ErrorAction Stop
        $web = Get-PnPWeb -ErrorAction Stop
        if (([string]$web.Url).TrimEnd('/') -ne $currentSite) { throw 'Connected site does not match Sites.json.' }
        # Production uses Tenant. An isolated rehearsal can instead have the
        # official package installed from Site scope. Never install either here.
        $scope = $null
        foreach ($candidateScope in @('Tenant','Site')) {
            $apps = @(Get-PnPApp -Scope $candidateScope -ErrorAction Stop | Where-Object {
                $_.Title -eq 'PnP Modern Search - Search Web Parts - v4' -and
                [string]$_.AppCatalogVersion -eq $officialVersion -and
                [string]$_.InstalledVersion -eq $officialVersion -and $_.Deployed -eq $true
            })
            if ($apps.Count -gt 1) { throw "Ambiguous official PnP packages in $candidateScope catalog." }
            if ($apps.Count -eq 1) { $scope = $candidateScope; break }
        }
        if (-not $scope) { throw 'Official PnP 4.23.3.0 is not installed. Complete the administrator preparation in START-HERE.html first.' }
        Write-Host "Connected: $currentSite | Official PnP catalog: $scope"
        Write-RunEvent 'Connected' $currentSite '' @{OfficialPackageScope=$scope;Version=$officialVersion;Backups=$false;AutoPublish=($choice -eq '2')}
        foreach ($page in $site.Pages) {
            $currentPage = $page
            Write-Host "Page: $page"
            $argsForPage = @{PageName=$page;OutputDirectory=$runPath;OfficialPackageScope=$scope;OfficialPackageVersion=$officialVersion}
            if ($choice -eq '2') { $argsForPage.Apply=$true; $argsForPage.StepByStep=$true; $argsForPage.Publish=$true; $argsForPage.Confirm=$false }
            $result = & $converter @argsForPage
            Write-RunEvent 'PageResult' $currentSite $page $result
            $result | Format-List
        }
    }
    Write-RunEvent 'Complete' '' '' 'All selected pages processed.'
    Write-Host "Finished. Logs: $runPath. Converted pages are published after verification. Check-only does not publish. Inspect search behavior in the browser."
} catch {
    Write-RunEvent 'FailedOrStopped' $currentSite $currentPage $_.Exception.Message
    throw "Stopped. See $sessionLog. $($_.Exception.Message)"
}
