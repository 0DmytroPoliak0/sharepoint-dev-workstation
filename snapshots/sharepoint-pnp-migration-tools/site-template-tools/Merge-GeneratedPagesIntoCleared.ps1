<#
.SYNOPSIS
  Копирует блоки <pnp:Files> и <pnp:ClientSidePages> из экспорта Generated в очищенный шаблон Cleared
  и копирует папку SiteAssets рядом с Cleared\SiteTemplate.xml.

.DESCRIPTION
  После Get-PnPSiteTemplate с IncludeAllPages / PageContents в Generated появляются файлы страниц и разметка.
  Cleared остаётся «золотым» схематичным шаблоном; этот скрипт добавляет в него только страницы и ассеты,
  не подмешивая списки/поля из черновика.

  Пути Src в XML относительны к каталогу, где лежит XML при Invoke-PnPSiteTemplate — см. Apply-PnPSiteTemplate.ps1
  (временный XML создаётся в том же каталоге, что и шаблон).

  Пример с сохранением кастомного шаблона Contact (веб-часть ContactPageInfo в Cleared):
    .\Merge-GeneratedPagesIntoCleared.ps1 -PreserveContactTemplate
#>
param(
    [Parameter(Mandatory = $false)]
    [string]$ClearedTemplatePath = ".\Templates\Cleared\SiteTemplate.xml",

    [Parameter(Mandatory = $false)]
    [string]$GeneratedTemplatePath = ".\Templates\Generated\SiteTemplate.Draft.xml",

    [Parameter(Mandatory = $false)]
    [string]$GeneratedSiteAssetsPath = ".\Templates\Generated\SiteAssets",

    [Parameter(Mandatory = $false)]
    [switch]$SkipCopySiteAssets,

    # Keep <pnp:ClientSidePage PageName="Templates/Contact-page.aspx"> from Cleared (e.g. custom SPFx web part), not from Generated.
    [Parameter(Mandatory = $false)]
    [switch]$PreserveContactTemplate
)

$ErrorActionPreference = "Stop"
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path

function Resolve-Rel([string]$Path) {
    if ([string]::IsNullOrWhiteSpace($Path)) { throw "Path is empty." }
    if ([System.IO.Path]::IsPathRooted($Path)) { return $Path }
    return Join-Path -Path $ScriptDir -ChildPath $Path
}

$clearedPath = Resolve-Rel -Path $ClearedTemplatePath
$generatedPath = Resolve-Rel -Path $GeneratedTemplatePath
$assetsSrc = Resolve-Rel -Path $GeneratedSiteAssetsPath

if (-not (Test-Path -LiteralPath $clearedPath)) {
    throw "Cleared template not found: $clearedPath"
}
if (-not (Test-Path -LiteralPath $generatedPath)) {
    throw "Generated template not found: $generatedPath"
}

$genRaw = Get-Content -LiteralPath $generatedPath -Raw -Encoding UTF8

$filesBlock = $null
$pagesBlock = $null
if ($genRaw -match '(?s)(<pnp:Files>.*?</pnp:Files>)') {
    $filesBlock = $Matches[1].Trim()
}
else {
    Write-Warning "Generated template has no <pnp:Files> block."
}

if ($genRaw -match '(?s)(<pnp:ClientSidePages>.*?</pnp:ClientSidePages>)') {
    $pagesBlock = $Matches[1].Trim()
}
else {
    Write-Warning "Generated template has no <pnp:ClientSidePages> block."
}

if ([string]::IsNullOrWhiteSpace($filesBlock) -and [string]::IsNullOrWhiteSpace($pagesBlock)) {
    throw "Nothing to merge: no Files and no ClientSidePages in generated template."
}

$clearedDir = [System.IO.Path]::GetDirectoryName($clearedPath)
$clearedRaw = Get-Content -LiteralPath $clearedPath -Raw -Encoding UTF8

$opt = [System.Text.RegularExpressions.RegexOptions]::Singleline
$contactPagePattern = '<pnp:ClientSidePage\s[^>]*PageName="Templates/Contact-page\.aspx"[^>]*>.*?</pnp:ClientSidePage>'

if ($PreserveContactTemplate -and -not [string]::IsNullOrWhiteSpace($pagesBlock)) {
    $preservedContact = [regex]::Match($clearedRaw, $contactPagePattern, $opt).Value
    if ([string]::IsNullOrWhiteSpace($preservedContact)) {
        throw "PreserveContactTemplate: Contact-page.aspx block not found in Cleared template."
    }
    $genMatch = [regex]::Match($pagesBlock, $contactPagePattern, $opt)
    if (-not $genMatch.Success) {
        Write-Warning "PreserveContactTemplate: Contact-page.aspx not found in Generated ClientSidePages; Cleared contact block not applied."
    }
    else {
        $pagesBlock = $pagesBlock.Substring(0, $genMatch.Index) + $preservedContact + $pagesBlock.Substring($genMatch.Index + $genMatch.Length)
    }
}

$clearedRaw = Get-Content -LiteralPath $clearedPath -Raw -Encoding UTF8
$clearedRaw = [regex]::Replace($clearedRaw, '<pnp:Files>.*?</pnp:Files>\s*', '', $opt)
$clearedRaw = [regex]::Replace($clearedRaw, '<pnp:ClientSidePages>.*?</pnp:ClientSidePages>\s*', '', $opt)

$combined = ""
if (-not [string]::IsNullOrWhiteSpace($filesBlock)) { $combined += $filesBlock + "`r`n" }
if (-not [string]::IsNullOrWhiteSpace($pagesBlock)) { $combined += $pagesBlock + "`r`n" }

if (-not $clearedRaw.Contains("</pnp:Features>")) {
    throw "Cleared template: closing </pnp:Features> not found — unexpected structure."
}

$clearedRaw = $clearedRaw.Replace("</pnp:Features>", "</pnp:Features>`r`n$combined")

$utf8NoBom = New-Object System.Text.UTF8Encoding $false
[System.IO.File]::WriteAllText($clearedPath, $clearedRaw, $utf8NoBom)

Write-Host "Updated Cleared template: $clearedPath" -ForegroundColor Green

if (-not $SkipCopySiteAssets) {
    if (-not (Test-Path -LiteralPath $assetsSrc)) {
        Write-Warning "SiteAssets folder not found (skip copy): $assetsSrc"
    }
    else {
        $assetsDest = Join-Path -Path $clearedDir -ChildPath "SiteAssets"
        Write-Host "Copying SiteAssets -> $assetsDest" -ForegroundColor Cyan
        Copy-Item -Path $assetsSrc -Destination $clearedDir -Recurse -Force
        Write-Host "SiteAssets copy completed." -ForegroundColor Green
    }
}

Write-Host "Merge completed." -ForegroundColor Green
