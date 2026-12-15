<#
.SYNOPSIS
  Exports all modern Site Pages with Export-PnPPage (including Home.aspx),
  rebuilds Generated ClientSidePages/Files blocks, then optionally merges to Cleared.

.DESCRIPTION
  Use this when Get-PnPSiteTemplate misses pages in <pnp:ClientSidePages>.
  This script exports each page individually and aggregates them back into
  Templates\Generated\SiteTemplate.Draft.xml.

  By default, then runs Merge-GeneratedPagesIntoCleared.ps1 with
  -PreserveContactTemplate so custom Contact-page.aspx changes stay intact.
#>
param(
    [Parameter(Mandatory = $true)]
    [string]$SourceSiteUrl,

    [Parameter(Mandatory = $false)]
    [string]$GeneratedTemplatePath = ".\Templates\Generated\SiteTemplate.Draft.xml",

    [Parameter(Mandatory = $false)]
    [string]$PageExportsFolder = ".\Templates\Generated\PageExports",

    [Parameter(Mandatory = $false)]
    [switch]$Interactive,

    [Parameter(Mandatory = $false)]
    [string]$ClientId,

    [Parameter(Mandatory = $false)]
    [switch]$SkipMergeToCleared,

    [Parameter(Mandatory = $false)]
    [switch]$PreserveContactTemplate = $true
)

$ErrorActionPreference = "Stop"
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path

function Resolve-Rel([string]$Path) {
    if ([string]::IsNullOrWhiteSpace($Path)) { throw "Path is empty." }
    if ([System.IO.Path]::IsPathRooted($Path)) { return $Path }
    return Join-Path -Path $ScriptDir -ChildPath $Path
}

function Ensure-PnPPowerShell {
    if (-not (Get-Module -ListAvailable -Name "PnP.PowerShell")) {
        Write-Host "PnP.PowerShell module not found. Installing for current user..." -ForegroundColor Yellow
        Install-Module -Name PnP.PowerShell -Scope CurrentUser -Force -AllowClobber
    }
    Import-Module PnP.PowerShell -ErrorAction Stop
}

$generatedTemplate = Resolve-Rel -Path $GeneratedTemplatePath
$pageExportsDir = Resolve-Rel -Path $PageExportsFolder
$mergeScriptPath = Join-Path -Path $ScriptDir -ChildPath "Merge-GeneratedPagesIntoCleared.ps1"

if (-not (Test-Path -LiteralPath $generatedTemplate)) {
    throw "Generated template not found: $generatedTemplate"
}
if (-not (Test-Path -LiteralPath $mergeScriptPath)) {
    throw "Merge script not found: $mergeScriptPath"
}

Ensure-PnPPowerShell

Write-Host "Connecting to source site: $SourceSiteUrl" -ForegroundColor Cyan
if ($Interactive) {
    if (-not [string]::IsNullOrWhiteSpace($ClientId)) {
        Connect-PnPOnline -Url $SourceSiteUrl -Interactive -ClientId $ClientId
    }
    else {
        Connect-PnPOnline -Url $SourceSiteUrl -Interactive
    }
}
else {
    if (-not [string]::IsNullOrWhiteSpace($ClientId)) {
        Connect-PnPOnline -Url $SourceSiteUrl -DeviceLogin -ClientId $ClientId
    }
    else {
        Connect-PnPOnline -Url $SourceSiteUrl -DeviceLogin
    }
}

Write-Host "Collecting pages from 'Site Pages'..." -ForegroundColor Cyan
$items = Get-PnPListItem -List "Site Pages" -PageSize 500 -Fields FileRef,FileLeafRef,FSObjType
$pages = @($items | Where-Object {
    $_.FieldValues["FSObjType"] -eq 0 -and
    -not [string]::IsNullOrWhiteSpace($_.FieldValues["FileLeafRef"]) -and
    $_.FieldValues["FileLeafRef"].ToString().EndsWith(".aspx", [System.StringComparison]::OrdinalIgnoreCase)
})

if ($pages.Count -eq 0) {
    throw "No .aspx pages found in 'Site Pages'."
}

Write-Host "Found pages: $($pages.Count) (including Home.aspx if present)." -ForegroundColor Green

if (Test-Path -LiteralPath $pageExportsDir) {
    Remove-Item -LiteralPath $pageExportsDir -Recurse -Force
}
New-Item -Path $pageExportsDir -ItemType Directory -Force | Out-Null

$exportedXmlFiles = New-Object System.Collections.Generic.List[string]
$i = 0
foreach ($p in $pages) {
    $i++
    $fileRef = [string]$p.FieldValues["FileRef"]
    $leaf = [string]$p.FieldValues["FileLeafRef"]

    $identity = $leaf
    if ($fileRef -match "/SitePages/(.+)$") {
        $identity = $Matches[1]
    }

    $safeName = ($identity -replace "[\\/:*?\""<>|]", "_")
    $outPath = Join-Path -Path $pageExportsDir -ChildPath ("{0:D3}-{1}.xml" -f $i, $safeName)

    Write-Host ("[{0}/{1}] Export-PnPPage {2}" -f $i, $pages.Count, $identity) -ForegroundColor DarkCyan
    Export-PnPPage -Identity $identity -Out $outPath -PersistBrandingFiles -ErrorAction Stop
    $exportedXmlFiles.Add($outPath)
}

$opt = [System.Text.RegularExpressions.RegexOptions]::Singleline
$fileLines = New-Object System.Collections.Generic.List[string]
$pageBlocks = New-Object System.Collections.Generic.List[string]
$seenFileLines = New-Object 'System.Collections.Generic.HashSet[string]'

foreach ($x in $exportedXmlFiles) {
    $raw = Get-Content -LiteralPath $x -Raw -Encoding UTF8

    $fm = [regex]::Match($raw, '(?s)<pnp:Files>(.*?)</pnp:Files>', $opt)
    if ($fm.Success) {
        $inner = $fm.Groups[1].Value
        foreach ($line in ($inner -split "`r?`n")) {
            $trim = $line.Trim()
            if ($trim.StartsWith("<pnp:File ")) {
                if ($seenFileLines.Add($trim)) {
                    $fileLines.Add("        " + $trim)
                }
            }
        }
    }

    $pm = [regex]::Match($raw, '(?s)(<pnp:ClientSidePage\s[^>]*>.*?</pnp:ClientSidePage>)', $opt)
    if ($pm.Success) {
        $pageBlocks.Add("        " + $pm.Groups[1].Value.Trim())
    }
}

if ($pageBlocks.Count -eq 0) {
    throw "No ClientSidePage blocks exported."
}

$generatedRaw = Get-Content -LiteralPath $generatedTemplate -Raw -Encoding UTF8

$filesBlock = $null
if ($fileLines.Count -gt 0) {
    $filesBlock = "      <pnp:Files>`r`n" + ($fileLines -join "`r`n") + "`r`n      </pnp:Files>"
}
$pagesBlock = "      <pnp:ClientSidePages>`r`n" + ($pageBlocks -join "`r`n") + "`r`n      </pnp:ClientSidePages>"

$generatedRaw = [regex]::Replace($generatedRaw, '<pnp:Files>.*?</pnp:Files>\s*', '', $opt)
$generatedRaw = [regex]::Replace($generatedRaw, '<pnp:ClientSidePages>.*?</pnp:ClientSidePages>\s*', '', $opt)

$insert = ""
if (-not [string]::IsNullOrWhiteSpace($filesBlock)) { $insert += $filesBlock + "`r`n" }
$insert += $pagesBlock + "`r`n"

if (-not $generatedRaw.Contains("</pnp:Features>")) {
    throw "Generated template: closing </pnp:Features> not found."
}
$generatedRaw = $generatedRaw.Replace("</pnp:Features>", "</pnp:Features>`r`n$insert")

$utf8NoBom = New-Object System.Text.UTF8Encoding $false
[System.IO.File]::WriteAllText($generatedTemplate, $generatedRaw, $utf8NoBom)

Write-Host "Generated updated: $generatedTemplate" -ForegroundColor Green
Write-Host "ClientSidePages exported: $($pageBlocks.Count)" -ForegroundColor Green
Write-Host "Unique <pnp:File> entries: $($fileLines.Count)" -ForegroundColor Green

if (-not $SkipMergeToCleared) {
    $mergeArgs = @{}
    if ($PreserveContactTemplate) {
        $mergeArgs["PreserveContactTemplate"] = $true
    }
    & $mergeScriptPath @mergeArgs
}

Write-Host "Done." -ForegroundColor Green
