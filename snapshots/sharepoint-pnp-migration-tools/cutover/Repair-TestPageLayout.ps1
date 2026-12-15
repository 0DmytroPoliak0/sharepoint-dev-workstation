#requires -Version 7.4
[CmdletBinding()]
param([switch]$Apply, [switch]$PublishVerifiedRepair, [switch]$Inspect, [string]$OfflineResponse, [string]$OfflineCanvas)
$ErrorActionPreference = 'Stop'
function Test-CanvasEquivalent([string]$Actual, [string]$Expected) {
    # SharePoint normalizes HTML attribute entities (e.g. { to &#123;).
    return [System.Net.WebUtility]::HtmlDecode($Actual).TrimEnd() -ceq [System.Net.WebUtility]::HtmlDecode($Expected).TrimEnd()
}

function Repair-Canvas([string]$Canvas) {
    if ($Canvas.TrimStart().StartsWith('<')) { return Repair-HtmlCanvas $Canvas }
    $entries = @($Canvas | ConvertFrom-Json -AsHashtable)
    $candidates = @($entries | Where-Object {
        $_.controlType -eq 3 -and $null -eq $_.webPartId -and
        $null -eq $_.webPartData.id -and
        $_.webPartData.properties.controlType -eq 1 -and
        $_.webPartData.properties.id -ceq 'emptySection'
    })
    if ($candidates.Count -ne 1) { throw "Expected exactly one malformed empty-section wrapper; found $($candidates.Count). Nothing changed." }
    $candidate = $candidates[0]
    if ($candidate.id -ne 'e0b251ea-5b94-4c72-9e88-5703ccd8bc82') { throw 'Unexpected control instance. Nothing changed.' }
    $result = foreach ($entry in $entries) {
        if ([object]::ReferenceEquals($entry, $candidate)) {
            # Keep its current location; remove only the invalid web-part wrapper.
            [ordered]@{controlType=1; id='emptySection'; position=$entry.position; emphasis=$entry.emphasis}
        } else { $entry }
    }
    return ConvertTo-Json -InputObject @($result) -Depth 100 -Compress
}

function Repair-HtmlCanvas([string]$Canvas) {
    # Match only the exact empty web-part markup observed in this test page.
    # Never parse and reserialize unrelated HTML or search configuration.
    $pattern = '<div data-sp-canvascontrol="" data-sp-canvasdataversion="1\.0" data-sp-controldata="(?<control>[^"]*)"><div data-sp-webpart="" data-sp-webpartdataversion="1\.0" data-sp-webpartdata="(?<part>[^"]*)"><div data-sp-componentid=""></div><div data-sp-htmlproperties=""></div></div></div>'
    $targets = @([regex]::Matches($Canvas, $pattern) | Where-Object {
        $data = [System.Net.WebUtility]::HtmlDecode($_.Groups['control'].Value) | ConvertFrom-Json -AsHashtable
        $data.id -ceq 'e0b251ea-5b94-4c72-9e88-5703ccd8bc82'
    })
    if ($targets.Count -ne 1) { throw 'Expected one exact malformed HTML wrapper. Nothing changed.' }
    $target = $targets[0]
    $control = [System.Net.WebUtility]::HtmlDecode($target.Groups['control'].Value) | ConvertFrom-Json -AsHashtable
    $part = [System.Net.WebUtility]::HtmlDecode($target.Groups['part'].Value) | ConvertFrom-Json -AsHashtable
    if ($control.controlType -ne 3 -or $null -ne $control.webPartId -or $null -ne $part.id -or
        $part.instanceId -cne $control.id -or $part.properties.controlType -ne 1 -or
        $part.properties.id -cne 'emptySection') { throw 'Wrapper does not match the reviewed defect. Nothing changed.' }
    $fixed = [ordered]@{controlType=1; id='emptySection'; position=$control.position; emphasis=$control.emphasis}
    # Retain the empty column's reflow setting as well as its current location.
    if ($part.properties.position.Contains('isLayoutReflowOnTop')) {
        $fixed.position['isLayoutReflowOnTop'] = $part.properties.position.isLayoutReflowOnTop
    }
    $encoded = [System.Net.WebUtility]::HtmlEncode((ConvertTo-Json $fixed -Depth 100 -Compress))
    $replacement = '<div data-sp-canvascontrol="" data-sp-canvasdataversion="1.0" data-sp-controldata="' + $encoded + '"></div>'
    return $Canvas.Substring(0,$target.Index) + $replacement + $Canvas.Substring($target.Index+$target.Length)
}

if ($OfflineCanvas) {
    if ($Apply -or $Inspect -or $OfflineResponse) { throw 'OfflineCanvas must be used alone.' }
    $html = Get-Content -LiteralPath $OfflineCanvas -Raw
    $repaired = Repair-Canvas $html
    $beforeBlocks = [regex]::Split($html, '(?=<div data-sp-canvascontrol=)')
    $afterBlocks = [regex]::Split($repaired, '(?=<div data-sp-canvascontrol=)')
    if ($beforeBlocks.Count -ne $afterBlocks.Count) { throw 'Control count changed.' }
    $differences = 0
    for ($i=0; $i -lt $beforeBlocks.Count; $i++) {
        if ($beforeBlocks[$i] -cne $afterBlocks[$i]) {
            $differences++
            if ($beforeBlocks[$i] -notmatch 'e0b251ea-5b94-4c72-9e88-5703ccd8bc82' -or $afterBlocks[$i] -match 'data-sp-webpart') { throw 'Unexpected changed block.' }
        }
    }
    if ($differences -ne 1) { throw 'Expected exactly one changed block.' }
    $rejected = $false
    try { $null = Repair-Canvas $repaired } catch { $rejected = $true }
    if (-not $rejected) { throw 'Repeat repair was not rejected.' }
    Write-Host 'PASS: real HTML fixture repaired; every other block byte-for-byte unchanged; repeat repair rejected. No SharePoint calls.'
    return
}

if ($OfflineResponse) {
    if ($Apply) { throw 'OfflineResponse cannot be combined with Apply.' }
    $response = Get-Content -LiteralPath $OfflineResponse -Raw | ConvertFrom-Json
    $updated = Repair-Canvas $response.CanvasContent1
    $before = @($response.CanvasContent1 | ConvertFrom-Json -AsHashtable)
    $after = @($updated | ConvertFrom-Json -AsHashtable)
    if ($before.Count -ne $after.Count) { throw 'Control count changed.' }
    for ($i=0; $i -lt $before.Count; $i++) {
        if ($before[$i].id -eq 'e0b251ea-5b94-4c72-9e88-5703ccd8bc82') { continue }
        if ((ConvertTo-Json $before[$i] -Depth 100 -Compress) -cne (ConvertTo-Json $after[$i] -Depth 100 -Compress)) { throw "Unrelated control $i changed." }
    }
    Write-Host 'PASS: one wrapper repaired; every other control and search connection unchanged. No SharePoint calls.'
    return
}

$expectedSite = 'https://example.sharepoint.com/sites/sample-c9900d88'
if ((Get-PnPWeb).Url.TrimEnd('/') -ne $expectedSite) { throw 'Wrong site connected. Only the designated test site is allowed.' }
$fileUrl = '/sites/pulse-test-01-fh/SitePages/TopicHome.aspx'
$item = Get-PnPFile -Url $fileUrl -AsListItem
if ([int]$item.Id -ne 2) { throw 'Unexpected page item. Stopping.' }
$original = [string]$item['CanvasContent1']
if ($Inspect) {
    # The list field may be HTML while sitepages/startCoAuth exposes JSON.
    # Do not replace the stored HTML with an unverified JSON representation.
    $inspectionFolder = Join-Path $PSScriptRoot 'test-results'
    New-Item -ItemType Directory -Path $inspectionFolder -Force | Out-Null
    $inspectionPath = Join-Path $inspectionFolder ('TopicHome-stored-canvas-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.txt')
    [System.IO.File]::WriteAllText($inspectionPath, $original)
    Write-Host "READ ONLY: saved the current page field to $inspectionPath"
    Write-Host 'No SharePoint changes or publishing performed. Send this file for layout-format inspection before repair.'
    return
}
if ($PublishVerifiedRepair) {
    if ($Apply) { throw 'Use Apply or PublishVerifiedRepair, not both.' }
    $baseline = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'test-results/TopicHome-stored-canvas-20260915-122322.txt') -Raw
    $updated = Repair-Canvas $baseline
    if (-not (Test-CanvasEquivalent $original $updated)) { throw 'Current page does not match the reviewed repair. Not publishing.' }
    Write-Host 'Verified: current page matches the repaired baseline, including all unrelated controls.'
} else {
    $updated = Repair-Canvas $original
}
Write-Host 'Prepared: repair ONE empty-section wrapper on test TopicHome.aspx. Search parts remain unchanged.'
if (-not $Apply -and -not $PublishVerifiedRepair) { Write-Host 'Check only. Run again with -Apply to save, verify and publish.'; return }
if ((Read-Host 'Close page-editing tabs. Type CONTINUE to repair and publish this test page') -cne 'CONTINUE') { return }
$fresh = Get-PnPFile -Url $fileUrl -AsListItem
if ([string]$fresh['CanvasContent1'] -cne $original) { throw 'Page changed since preparation. Stopping.' }
$logFolder = Join-Path $PSScriptRoot ('test-results/layout-repair-' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
New-Item -ItemType Directory -Path $logFolder -Force | Out-Null
# CSOM field update avoids the page serializer that created the invalid wrapper.
if (-not $PublishVerifiedRepair) {
    $fresh['CanvasContent1'] = $updated
    $fresh.Update()
    Invoke-PnPQuery
}
$saved = Get-PnPFile -Url $fileUrl -AsListItem
if (-not (Test-CanvasEquivalent ([string]$saved['CanvasContent1']) $updated)) { throw 'Saved canvas differs. Not publishing; inspect page.' }
$context = Get-PnPContext
$file = $context.Web.GetFileByServerRelativeUrl($fileUrl)
$file.Publish('Repair invalid empty-section wrapper after PnP conversion')
Invoke-PnPQuery
$published = Get-PnPFile -Url $fileUrl -AsListItem
if (-not (Test-CanvasEquivalent ([string]$published['CanvasContent1']) $updated)) { throw 'Canvas changed during publishing. Inspect page before continuing.' }
@{Time=(Get-Date).ToString('o');Site=$expectedSite;Page='TopicHome.aspx';RepairedControls=1;PublishCallSucceeded=$true;Version=[string]$published['_UIVersionString']} | ConvertTo-Json | Set-Content (Join-Path $logFolder 'result.json')
Write-Host "Repair saved and publish call succeeded. Logs: $logFolder"
Write-Host 'Now reopen the page and test Edit. Browser editability is not verified by this script.'
