<#
.SYNOPSIS
  Adds missing <pnp:File> and <pnp:ClientSidePage> entries from Generated into Cleared without replacing existing pages/files.

.DESCRIPTION
  - Pages: keeps every ClientSidePage already in Cleared (order unchanged). Appends from Generated only PageNames that are not already present (e.g. your customized Templates/Contact-page.aspx stays as-is).
  - Files: keeps all Cleared <pnp:File> lines; appends from Generated any Src not already listed.
  - SiteAssets: copies files from Generated\SiteAssets into Cleared\SiteAssets only when the destination file does not exist (no overwrite).
#>
param(
    [Parameter(Mandatory = $false)]
    [string]$ClearedTemplatePath = ".\Templates\Cleared\SiteTemplate.xml",

    [Parameter(Mandatory = $false)]
    [string]$GeneratedTemplatePath = ".\Templates\Generated\SiteTemplate.Draft.xml",

    [Parameter(Mandatory = $false)]
    [string]$GeneratedSiteAssetsPath = ".\Templates\Generated\SiteAssets",

    [Parameter(Mandatory = $false)]
    [switch]$SkipCopySiteAssets
)

$ErrorActionPreference = "Stop"
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path

function Resolve-Rel([string]$Path) {
    if ([string]::IsNullOrWhiteSpace($Path)) { throw "Path is empty." }
    if ([System.IO.Path]::IsPathRooted($Path)) { return $Path }
    return Join-Path -Path $ScriptDir -ChildPath $Path
}

function Get-ClientSidePageBlocks([string]$raw) {
    $opt = [System.Text.RegularExpressions.RegexOptions]::Singleline
    # \s after ClientSidePage so <pnp:ClientSidePages> is not matched
    $coll = [regex]::Matches($raw, '(?s)(<pnp:ClientSidePage\s[^>]*>.*?</pnp:ClientSidePage>)', $opt)
    $list = New-Object System.Collections.Generic.List[object]
    foreach ($m in $coll) {
        $block = $m.Groups[1].Value
        $pm = [regex]::Match($block, 'PageName="([^"]+)"')
        $pn = if ($pm.Success) { $pm.Groups[1].Value } else { "" }
        $list.Add([pscustomobject]@{ PageName = $pn; Block = $block.Trim() })
    }
    return $list
}

function Get-FileEntries([string]$raw) {
    $opt = [System.Text.RegularExpressions.RegexOptions]::Singleline
    $list = New-Object System.Collections.Generic.List[object]
    $mm = [regex]::Match($raw, '(?s)<pnp:Files>(.*?)</pnp:Files>', $opt)
    if (-not $mm.Success) { return $list }
    foreach ($line in ($mm.Groups[1].Value -split "`r?`n")) {
        $t = $line.Trim()
        if ($t.StartsWith("<pnp:File ")) {
            $sm = [regex]::Match($t, 'Src="([^"]+)"')
            $src = if ($sm.Success) { $sm.Groups[1].Value } else { $t }
            $list.Add([pscustomobject]@{ Src = $src; Line = $t })
        }
    }
    return $list
}

$clearedPath = Resolve-Rel -Path $ClearedTemplatePath
$generatedPath = Resolve-Rel -Path $GeneratedTemplatePath
$assetsSrc = Resolve-Rel -Path $GeneratedSiteAssetsPath

if (-not (Test-Path -LiteralPath $clearedPath)) { throw "Cleared template not found: $clearedPath" }
if (-not (Test-Path -LiteralPath $generatedPath)) { throw "Generated template not found: $generatedPath" }

$clearedRaw = Get-Content -LiteralPath $clearedPath -Raw -Encoding UTF8
$genRaw = Get-Content -LiteralPath $generatedPath -Raw -Encoding UTF8
$opt = [System.Text.RegularExpressions.RegexOptions]::Singleline

$clearedPages = Get-ClientSidePageBlocks $clearedRaw
$genPages = Get-ClientSidePageBlocks $genRaw

$seenNames = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
foreach ($p in $clearedPages) {
    if (-not [string]::IsNullOrWhiteSpace($p.PageName)) { [void]$seenNames.Add($p.PageName) }
}

$mergedPageBlocks = New-Object System.Collections.Generic.List[string]
foreach ($p in $clearedPages) {
    $mergedPageBlocks.Add("        " + $p.Block)
}
$addedPages = 0
foreach ($p in $genPages) {
    if ([string]::IsNullOrWhiteSpace($p.PageName)) { continue }
    if ($seenNames.Contains($p.PageName)) { continue }
    [void]$seenNames.Add($p.PageName)
    $mergedPageBlocks.Add("        " + $p.Block)
    $addedPages++
}

$clearedFiles = Get-FileEntries $clearedRaw
$genFiles = Get-FileEntries $genRaw
$seenSrc = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
$mergedFileLines = New-Object System.Collections.Generic.List[string]
foreach ($f in $clearedFiles) {
    if ($seenSrc.Add($f.Src)) {
        $mergedFileLines.Add("        " + $f.Line.Trim())
    }
}
$addedFiles = 0
foreach ($f in $genFiles) {
    if ($seenSrc.Contains($f.Src)) { continue }
    [void]$seenSrc.Add($f.Src)
    $mergedFileLines.Add("        " + $f.Line.Trim())
    $addedFiles++
}

$filesBlock = $null
if ($mergedFileLines.Count -gt 0) {
    $filesBlock = "      <pnp:Files>`r`n" + ($mergedFileLines -join "`r`n") + "`r`n      </pnp:Files>"
}
$pagesBlock = "      <pnp:ClientSidePages>`r`n" + ($mergedPageBlocks -join "`r`n") + "`r`n      </pnp:ClientSidePages>"

$out = [regex]::Replace($clearedRaw, '<pnp:Files>.*?</pnp:Files>\s*', '', $opt)
$out = [regex]::Replace($out, '<pnp:ClientSidePages>.*?</pnp:ClientSidePages>\s*', '', $opt)

$combined = ""
if ($null -ne $filesBlock) { $combined += $filesBlock + "`r`n" }
$combined += $pagesBlock + "`r`n"

if (-not $out.Contains("</pnp:Features>")) {
    throw "Cleared template: closing </pnp:Features> not found."
}
$out = $out.Replace("</pnp:Features>", "</pnp:Features>`r`n$combined")

$utf8NoBom = New-Object System.Text.UTF8Encoding $false
[System.IO.File]::WriteAllText($clearedPath, $out, $utf8NoBom)

Write-Host "Updated: $clearedPath" -ForegroundColor Green
Write-Host "ClientSidePages: $($clearedPages.Count) kept + $addedPages added = $($mergedPageBlocks.Count) total" -ForegroundColor Cyan
Write-Host "pnp:File lines: $($clearedFiles.Count) baseline + $addedFiles added = $($mergedFileLines.Count) total" -ForegroundColor Cyan

if (-not $SkipCopySiteAssets -and (Test-Path -LiteralPath $assetsSrc)) {
    $clearedDir = [System.IO.Path]::GetDirectoryName($clearedPath)
    $destRoot = Join-Path -Path $clearedDir -ChildPath "SiteAssets"
    Write-Host "Copying missing SiteAssets -> $destRoot (no overwrite)" -ForegroundColor Cyan
    $copied = 0
    $skipped = 0
    Get-ChildItem -LiteralPath $assetsSrc -Recurse -File | ForEach-Object {
        $rel = $_.FullName.Substring($assetsSrc.Length).TrimStart('\', '/')
        # Wrong first segment (observed locally): "itePages\..." instead of "SitePages\..."
        if ($rel.StartsWith("itePages\", [System.StringComparison]::OrdinalIgnoreCase)) {
            $rel = "SitePages\" + $rel.Substring(9)
        }
        $target = Join-Path -Path $destRoot -ChildPath $rel
        $dir = [System.IO.Path]::GetDirectoryName($target)
        if (-not (Test-Path -LiteralPath $dir)) {
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
        }
        if (Test-Path -LiteralPath $target) {
            $script:skipped++
        }
        else {
            Copy-Item -LiteralPath $_.FullName -Destination $target -Force
            $script:copied++
        }
    }
    Write-Host "SiteAssets: copied $copied new files, skipped $skipped existing" -ForegroundColor Green
}
elseif (-not $SkipCopySiteAssets) {
    Write-Warning "SiteAssets source not found: $assetsSrc"
}

Write-Host "Additive merge completed." -ForegroundColor Green
