#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'PnP.PowerShell'; ModuleVersion = '3.2.0' }
<#
.SYNOPSIS
Builds a read-only side-by-side report of the existing-value changes.
.DESCRIPTION
Uses the completed Check's audit and source SHA256. Reads only affected
SharePoint items, verifies SID/content type, and writes an HTML review locally.
No profile, user, permission, content-type or directory setter is present.
.EXAMPLE
.\Review-PulseProfileChanges.ps1
#>
[CmdletBinding()]
param(
    [string]$CheckFolder = 'Logs\Import-PulseUserProfiles_20261118_151627_e9b0d6ad',
    [string]$InputPath = 'Input\UserProfiles.txt',
    [string]$ConfigPath = 'Import-PulseUserProfiles.reviewed.json'
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$connection = $null

function Resolve-ReviewPath([string]$Path) {
    if (-not [IO.Path]::IsPathRooted($Path)) { $Path = Join-Path $PSScriptRoot $Path }
    return [IO.Path]::GetFullPath($Path)
}

function ConvertTo-ReviewHtml([AllowNull()][string]$Value) {
    return [Net.WebUtility]::HtmlEncode($Value)
}

function Get-ListItemNumericId($Item) {
    # -Fields loads the ID indexer; it need not populate the separate .Id property.
    # Accept an actual returned ID, never the ID merely requested by the caller.
    $fieldId = 0; $typedId = 0; $fieldValid = $false; $typedValid = $false
    if ($Item.FieldValues.ContainsKey('ID')) {
        $fieldValid = [int]::TryParse([string]$Item.FieldValues['ID'], [ref]$fieldId) -and $fieldId -gt 0
    }
    try { $typedValid = [int]::TryParse([string]$Item.Id, [ref]$typedId) -and $typedId -gt 0 } catch { }
    if ($fieldValid -and $typedValid -and $fieldId -ne $typedId) { throw 'The returned list item contains conflicting ID values.' }
    if ($fieldValid) { return $fieldId }
    if ($typedValid) { return $typedId }
    throw 'The returned list item did not contain a usable numerical ID.'
}

function Get-ReviewDisplayValue($Value, [string]$Type) {
    if ($null -eq $Value -or ($Value -is [string] -and $Value.Length -eq 0)) { return '' }
    switch ($Type) {
        'TaxonomyFieldType' {
            if (-not $Value.PSObject.Properties['Label'] -or -not $Value.PSObject.Properties['TermGuid']) {
                throw 'A taxonomy value was returned in an unexpected format.'
            }
            return ('{0} [term ID: {1}]' -f $Value.Label, $Value.TermGuid)
        }
        'User' {
            if (-not $Value.PSObject.Properties['LookupId']) { throw 'A Person value was returned in an unexpected format.' }
            $label = if ($Value.PSObject.Properties['LookupValue']) { [string]$Value.LookupValue } else { '' }
            return ('{0} [site user ID: {1}]' -f $label, $Value.LookupId)
        }
        default { return [string]$Value }
    }
}

try {
    $CheckFolder = Resolve-ReviewPath $CheckFolder
    $InputPath = Resolve-ReviewPath $InputPath
    $ConfigPath = Resolve-ReviewPath $ConfigPath
    $auditPath = Join-Path $CheckFolder 'FieldAudit.csv'
    $snapshotPath = Join-Path $CheckFolder 'InputSnapshot.json'
    $summaryPath = Join-Path $CheckFolder 'Summary.json'
    $auditSummaryPath = Join-Path $CheckFolder 'UpdateAuditSummary.json'
    foreach ($path in @($auditPath, $snapshotPath, $summaryPath, $auditSummaryPath, $InputPath, $ConfigPath)) {
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "Required review file not found: $path" }
    }
    $config = Get-Content -LiteralPath $ConfigPath -Raw | ConvertFrom-Json
    if (([string]$config.SiteUrl).TrimEnd('/') -ine 'https://example.sharepoint.com/sites/sample-3a2e0281' -or
        [guid]$config.ListId -ne [guid]'439e7f0c-c8d9-437d-837f-74e49a5ebd7b') {
        throw 'This review is restricted to the configured DEV UserProfiles destination.'
    }
    $snapshot = Get-Content -LiteralPath $snapshotPath -Raw | ConvertFrom-Json
    $checkSummary = Get-Content -LiteralPath $summaryPath -Raw | ConvertFrom-Json
    $auditSummary = Get-Content -LiteralPath $auditSummaryPath -Raw | ConvertFrom-Json
    if ($auditSummary.CompleteComparison -ne $true -or $checkSummary.Failed -ne 0 -or $checkSummary.Applied -ne 0) {
        throw 'Use a completed, successful, unapplied Check report.'
    }
    $sourceHash = (Get-FileHash -LiteralPath $InputPath -Algorithm SHA256).Hash
    $auditHash = (Get-FileHash -LiteralPath $auditPath -Algorithm SHA256).Hash
    if ($sourceHash -ine [string]$snapshot.SHA256) { throw 'The export differs from the Check snapshot. Run a fresh Check before reviewing it.' }
    $changes = @(Import-Csv -LiteralPath $auditPath | Where-Object {
        $_.Status -eq 'Update' -and $_.Category -in @('ReplaceExisting', 'ClearValue', 'CaseOnlyChange')
    })
    if (-not $changes.Count) { Write-Host 'No eligible existing-value replacements, clears or case-only changes were found.'; return }
    $headers = @('SID', 'Name', 'Email', 'Login', 'DistinguishedName', 'JobTitleHR',
        'JobTitleOverride', 'DepartmentHR', 'DepartmentOverride', 'ReportsToHR',
        'ReportsToOverride', 'Company', 'WorkPhone', 'Mobile', 'Fax', 'Pager',
        'WorkSite', 'Assistant', 'ProfilePictureUrl')
    $mappingBySource = @{}
    foreach ($mapping in $config.FieldMappings) {
        if ($mapping.Source -notin $headers -or $mappingBySource.ContainsKey($mapping.Source)) { throw 'Invalid or duplicate configured source mapping.' }
        $mappingBySource[$mapping.Source] = $mapping
    }
    foreach ($required in @('SID', 'Name')) {
        if (-not $mappingBySource.ContainsKey($required)) { throw "Missing required review mapping: $required" }
    }
    $neededRows = [Collections.Generic.HashSet[int]]::new()
    $rowItems = @{}; $fieldKeys = @{}
    foreach ($change in $changes) {
        $row = 0; $itemId = 0
        if (-not [int]::TryParse([string]$change.Row, [ref]$row) -or $row -lt 2 -or
            -not [int]::TryParse([string]$change.ItemId, [ref]$itemId) -or $itemId -lt 1 -or
            -not $mappingBySource.ContainsKey([string]$change.Field)) { throw 'Invalid audit row/item/field.' }
        if ($rowItems.ContainsKey($row) -and $rowItems[$row] -ne $itemId) { throw 'The audit maps one source row to multiple items.' }
        $key = "$row|$itemId|$($change.Field)"
        if ($fieldKeys.ContainsKey($key)) { throw 'Duplicate field change in the audit.' }
        $fieldKeys[$key] = $true; $rowItems[$row] = $itemId
        [void]$neededRows.Add($row)
    }
    $sourceRows = @{}
    $reader = [IO.StreamReader]::new($InputPath, [Text.UTF8Encoding]::new($false, $true), $true)
    try {
        if ($reader.ReadLine() -cne ($headers -join "`t")) { throw 'The source does not have the exact legacy 19-column header.' }
        $lineNumber = 1
        while ($null -ne ($line = $reader.ReadLine())) {
            $lineNumber++
            if (-not $neededRows.Contains($lineNumber)) { continue }
            $cells = $line.Split([char]9)
            if ($cells.Count -ne 19) { throw "Malformed selected source row $lineNumber." }
            $values = @{}
            for ($i = 0; $i -lt $headers.Count; $i++) { $values[$headers[$i]] = $cells[$i].Trim() }
            $sourceRows[$lineNumber] = $values
        }
    }
    finally { $reader.Dispose() }
    if ($sourceRows.Count -ne $neededRows.Count) { throw 'Some audited source rows are missing.' }

    Write-Host "READ-ONLY: reviewing $($rowItems.Count) profiles / $($changes.Count) field changes." -ForegroundColor Cyan
    $connection = Connect-PnPOnline -Url $config.SiteUrl -Interactive -ClientId $config.ClientId -ReturnConnection
    $list = Get-PnPList -Identity $config.ListId -Includes RootFolder -Connection $connection
    if ($list.Title -cne $config.ExpectedListTitle -or
        $list.RootFolder.ServerRelativeUrl.TrimEnd('/') -ine $config.ExpectedListPath.TrimEnd('/')) {
        throw 'The list identity does not match the reviewed DEV configuration.'
    }
    $fields = @(@('ID', 'ContentTypeId') + @($mappingBySource.SID.InternalName, $mappingBySource.Name.InternalName) +
        @($changes | ForEach-Object { $mappingBySource[$_.Field].InternalName }) | Select-Object -Unique)
    $items = @{}; $readCount = 0
    foreach ($row in @($rowItems.Keys | Sort-Object)) {
        $item = Get-PnPListItem -List $config.ListId -Id $rowItems[$row] -Fields $fields -Includes Id -Connection $connection
        foreach ($field in $fields) {
            if (-not $item.FieldValues.ContainsKey($field)) { throw "A requested destination field was omitted for item $($rowItems[$row])." }
        }
        $returnedId = Get-ListItemNumericId $item
        if ($returnedId -ne $rowItems[$row]) { throw "The returned item ID does not match the audited ID for source row $row." }
        if (([string]$item.FieldValues[$mappingBySource.SID.InternalName]).Trim() -ine [string]$sourceRows[$row].SID) {
            throw "The destination SID does not match source row $row. Review a fresh Check before continuing."
        }
        if ([string]$item.FieldValues['ContentTypeId'] -ine [string]$config.ContentTypeId) {
            throw "The exact content type does not match for source row $row. Review a fresh Check before continuing."
        }
        $items[$row] = $item
        $readCount++
        if ($readCount % 10 -eq 0) { Write-Host "Read $readCount of $($rowItems.Count) profiles." -ForegroundColor DarkGray }
    }
    $tableRows = [Collections.Generic.List[string]]::new()
    $sameNow = 0; $caseNow = 0; $differentNow = 0; $typedReview = 0
    foreach ($change in @($changes | Sort-Object { [int]$_.Row }, Field)) {
        $row = [int]$change.Row; $item = $items[$row]; $source = $sourceRows[$row]
        $mapping = $mappingBySource[$change.Field]
        $current = Get-ReviewDisplayValue $item.FieldValues[$mapping.InternalName] $mapping.Type
        $desired = [string]$source[$change.Field]
        $profileName = [string]$item.FieldValues[$mappingBySource.Name.InternalName]
        if (-not $profileName) { $profileName = [string]$source.Name }
        if ($mapping.Type -eq 'Text') {
            if ([string]::Equals($current, $desired, [StringComparison]::Ordinal)) { $liveState = 'Now matches export'; $sameNow++ }
            elseif ([string]::Equals($current, $desired, [StringComparison]::OrdinalIgnoreCase)) { $liveState = 'Case only'; $caseNow++ }
            else { $liveState = 'Different'; $differentNow++ }
        }
        else { $liveState = 'Review label/ID'; $typedReview++ }
        $url = ([uri]$config.SiteUrl).GetLeftPart([UriPartial]::Authority) +
            $list.RootFolder.ServerRelativeUrl.TrimEnd('/') + '/DispForm.aspx?ID=' + (Get-ListItemNumericId $item)
        $displayCurrent = if ($current.Length) { ConvertTo-ReviewHtml $current } else { '<em>(blank)</em>' }
        $displayDesired = if ($desired.Length) { ConvertTo-ReviewHtml $desired } else { '<em>(blank)</em>' }
        $tableRows.Add(('<tr><td><a href="{0}">{1}</a><br><small>Item {2}; source row {3}</small></td><td>{4}</td><td class="current">{5}</td><td class="export">{6}</td><td>{7}<br><small>{8}</small></td></tr>' -f
            (ConvertTo-ReviewHtml $url), (ConvertTo-ReviewHtml $profileName), (Get-ListItemNumericId $item), $row,
            (ConvertTo-ReviewHtml ([string]$change.Field)), $displayCurrent, $displayDesired,
            (ConvertTo-ReviewHtml $liveState), (ConvertTo-ReviewHtml ([string]$change.Category))))
    }
    if ((Get-FileHash -LiteralPath $InputPath).Hash -cne $sourceHash -or
        (Get-FileHash -LiteralPath $auditPath).Hash -cne $auditHash) { throw 'The export or audit changed during review. Rerun with stable files.' }
    $reportRoot = Join-Path $PSScriptRoot ('Logs\ExistingValueReview_{0}_{1}' -f
        (Get-Date -Format 'yyyyMMdd_HHmmss'), [guid]::NewGuid().ToString('N').Substring(0, 8))
    New-Item -ItemType Directory -Path $reportRoot | Out-Null
    $htmlPath = Join-Path $reportRoot 'ReviewReport.html'
    $html = @'
<!doctype html><html lang="en"><head><meta charset="utf-8"><title>Pulse profile value review</title>
<style>body{font:15px/1.45 system-ui,Arial,sans-serif;margin:24px;color:#172b3a}table{border-collapse:collapse;width:100%}th,td{border:1px solid #cbd5df;padding:9px;vertical-align:top;text-align:left}th{background:#e8eef5;position:sticky;top:0}td.current{background:#fff6e8}td.export{background:#edf7ff}td{white-space:pre-wrap;overflow-wrap:anywhere}small{color:#526574}a{color:#075ca8}em{color:#637587}@media print{th{position:static}body{margin:0;font-size:10pt}}</style></head><body>
<h1>Pulse profile value review</h1>
<p><strong>Read-only review:</strong> __PROFILES__ profiles; __CHANGES__ audited field changes. No SharePoint changes were made.</p>
<p>Left: current SharePoint values retrieved for this report. Right: values from the copied export. Review Name, Email and Login differences against the intended source before approving writes. This report does not approve or apply any change.</p>
<p>Current values can change after the original Check. The last column distinguishes text that now matches the export, case differences and other differences. Managed metadata includes the current term ID; the importer resolves the export label to the destination term.</p>
<p><small>Retrieved __TIME__. Source SHA256: __HASH__.</small></p>
<table><thead><tr><th>Profile</th><th>Field</th><th>Current SharePoint value</th><th>Export value proposed for import</th><th>Live comparison / original audit</th></tr></thead><tbody>__ROWS__</tbody></table>
</body></html>
'@
    $html = $html.Replace('__PROFILES__', $rowItems.Count.ToString()).Replace('__CHANGES__', $changes.Count.ToString()).
        Replace('__TIME__', (ConvertTo-ReviewHtml ([DateTimeOffset]::Now.ToString('o')))).Replace('__HASH__', $sourceHash).
        Replace('__ROWS__', ($tableRows -join "`n"))
    Set-Content -LiteralPath $htmlPath -Value $html -Encoding utf8
    [ordered]@{
        ReadOnly = $true; ProfilesReviewed = $rowItems.Count; FieldChangesReviewed = $changes.Count
        TextFieldsNowMatchingExport = $sameNow; TextFieldsWithCaseOnlyDifference = $caseNow
        TextFieldsWithDifferentValues = $differentNow; MetadataOrPersonFieldsForReview = $typedReview
        InputSHA256 = $sourceHash; AuditSHA256 = $auditHash
    } | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $reportRoot 'Summary.json') -Encoding utf8
    Write-Host 'Review report complete. No SharePoint changes made.' -ForegroundColor Green
    Write-Host "Profiles: $($rowItems.Count); field changes: $($changes.Count)."
    Write-Host "Open this file: $htmlPath"
    Write-Host 'Review the current/export columns. Keep the report within the authorized team; share only the specific differences you need help assessing.'
}
finally {
    # ReturnConnection objects are released by clearing this script's reference;
    # Disconnect-PnPOnline does not accept a specific -Connection.
    $connection = $null
}
