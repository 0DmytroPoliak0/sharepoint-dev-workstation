#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'PnP.PowerShell'; ModuleVersion = '3.2.0' }
<#
.SYNOPSIS
Removes FHSPAdmin from the FH DST Contacts field on FH DST Catalogue document sets.
.DESCRIPTION
Preview is the default. Each run targets one explicit SharePoint site and library.
Use -DstId for a single-record pilot and -Mode Apply -Confirm to review the batch
before writing. Apply uses normal SharePoint item updates and verifies the saved
contact IDs. Each Updated row in the CSV links to a changed document set.

Run a new preview after an interrupted apply. A WriteAttempt without a subsequent
Updated or Conflict row should be checked before retrying. A rerun only selects
items that still contain the FHSPAdmin account.
.EXAMPLE
.\DeleteFHSPAdmin.ps1 -SiteUrl 'https://example.sharepoint.com/sites/sample-66810588'
.EXAMPLE
.\DeleteFHSPAdmin.ps1 -SiteUrl 'https://example.sharepoint.com/sites/sample-66810588' -DstId 17649 -Mode Apply -Confirm
#>
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium', DefaultParameterSetName = 'Interactive')]
param(
    [Parameter(Mandatory)][uri]$SiteUrl,
    [ValidateNotNullOrEmpty()][string]$LibraryName = 'catalogue',
    [Parameter(ParameterSetName = 'Interactive')][guid]$ClientId = 'ec318d33-5d9e-5cc5-931d-0962596087e7',
    [Parameter(Mandatory, ParameterSetName = 'Connection')][object]$Connection,
    [ValidateSet('Preview', 'Apply')][string]$Mode = 'Preview',
    [ValidateRange(1, [int]::MaxValue)][int]$DstId,
    [ValidatePattern('^SitePages/[^/\\?#]+\.aspx$')][string]$DstPagePath = 'SitePages/DST.aspx',
    [ValidateNotNullOrEmpty()][string]$ReportDirectory = (Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'DeleteFHSPAdmin\Reports')
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$requestedWhatIf = [bool]$WhatIfPreference
$requestedConfirm = $ConfirmPreference
$WhatIfPreference = $false
$ConfirmPreference = 'None'

$accountEmail = 'user-ccb7bba9@example.org'
$accountLogin = 'i:0#.user-28fdca69@example.org'
$contentTypeName = 'FH DST Catalogue'
$contactsFieldName = 'FHDSTContacts'
$dstIdFieldName = 'FHDSTID'

function Write-AuditRow($Change, [string]$Status, [string]$Detail = '') {
    $entry = [pscustomobject][ordered]@{
        Timestamp = [DateTimeOffset]::Now.ToString('o')
        SiteUrl = $webUrl
        Library = $library.Title
        ListId = $library.Id
        ItemId = $Change.ItemId
        DstId = $Change.DstId
        DstUrl = $Change.DstUrl
        RemovedUserId = $targetUser.Id
        BeforeContactIds = $Change.BeforeContactIds -join '|'
        AfterContactIds = $Change.AfterContactIds -join '|'
        Status = $Status
        Detail = $Detail
    }
    if ($Status -eq 'Header') {
        $entry | ConvertTo-Csv -NoTypeInformation | Select-Object -First 1 |
            Set-Content -LiteralPath $reportPath -Encoding utf8BOM
    }
    else {
        $entry | Export-Csv -LiteralPath $reportPath -Append -NoTypeInformation -Encoding utf8BOM
    }
}

# Connect and validate the site, library schema and exact SharePoint account.
if (-not $SiteUrl.IsAbsoluteUri -or $SiteUrl.Scheme -ne 'https' -or
    $SiteUrl.Query -or $SiteUrl.Fragment -or $SiteUrl.UserInfo) {
    throw 'Supply the HTTPS URL of one SharePoint site in -SiteUrl.'
}
$expectedUrl = $SiteUrl.AbsoluteUri.TrimEnd('/')
if ($PSCmdlet.ParameterSetName -eq 'Interactive') {
    $Connection = Connect-PnPOnline -Url $expectedUrl -ClientId $ClientId -Interactive -ReturnConnection
}
$webUrl = (Get-PnPWeb -Connection $Connection).Url.TrimEnd('/')
if ($webUrl -ne $expectedUrl) {
    throw "The connected site ($webUrl) does not match -SiteUrl ($expectedUrl)."
}

$library = Get-PnPList -Identity $LibraryName -Includes BaseType -Connection $Connection
if (-not $library -or $library.BaseType -ne 'DocumentLibrary') {
    throw "Document library '$LibraryName' was not found on $webUrl."
}
$contentTypes = @(Get-PnPContentType -List $library.Id -Connection $Connection | Where-Object Name -eq $contentTypeName)
if ($contentTypes.Count -ne 1 -or $contentTypes[0].StringId -notmatch '^0x0120D520[0-9A-F]*$') {
    throw "Expected one '$contentTypeName' document set content type in '$($library.Title)'."
}
$contentTypeId = $contentTypes[0].StringId

$contactsField = Get-PnPField -List $library.Id -Identity $contactsFieldName `
    -Includes InternalName, TypeAsString, EntityPropertyName, ReadOnlyField -Connection $Connection
$dstIdField = Get-PnPField -List $library.Id -Identity $dstIdFieldName `
    -Includes InternalName, EntityPropertyName -Connection $Connection
if (-not $contactsField -or $contactsField.InternalName -ne $contactsFieldName -or
    $contactsField.TypeAsString -ne 'UserMulti' -or $contactsField.ReadOnlyField -or -not $contactsField.EntityPropertyName) {
    throw "Expected '$contactsFieldName' to be a writable multi-person field in '$($library.Title)'."
}
if (-not $dstIdField -or $dstIdField.InternalName -ne $dstIdFieldName -or -not $dstIdField.EntityPropertyName) {
    throw "Expected the '$dstIdFieldName' field in '$($library.Title)'."
}

$targetUsers = @(Get-PnPUser -Includes Id, Email, LoginName -Connection $Connection | Where-Object {
    $_.Email -eq $accountEmail -or $_.LoginName -eq $accountLogin
})
if ($targetUsers.Count -ne 1 -or $targetUsers[0].Id -le 0) {
    throw "Expected one site user matching '$accountEmail' on $webUrl. Found $($targetUsers.Count)."
}
$targetUser = $targetUsers[0]

# Scan recursively in ID order. Filter the content type and people field locally.
Write-Host "Site: $webUrl  Library: $($library.Title)" -ForegroundColor Cyan
Write-Host "Scanning '$contentTypeName' for FHSPAdmin (user ID $($targetUser.Id))..." -ForegroundColor Cyan
$fields = @('ID', 'FSObjType', 'ContentTypeId', 'FileRef', $dstIdFieldName, $contactsFieldName)
$viewFields = ($fields | ForEach-Object { "<FieldRef Name='$_' />" }) -join ''
$query = @"
<View Scope='RecursiveAll'>
  <Query><OrderBy><FieldRef Name='ID' Ascending='TRUE' /></OrderBy></Query>
  <ViewFields>$viewFields</ViewFields>
</View>
"@
$items = @(Get-PnPListItem -List $library.Id -Query $query -PageSize 500 -Connection $Connection)
$pilotMatches = 0
$changes = @(foreach ($item in $items) {
    if ($item['FSObjType'] -ne 1 -or [string]$item['ContentTypeId'] -ne $contentTypeId) { continue }

    $recordDstId = [string]$item[$dstIdFieldName]
    if ($DstId) {
        if ($recordDstId -ne [string]$DstId) { continue }
        $pilotMatches++
    }

    $contactIds = @(foreach ($contact in $item[$contactsFieldName]) { [int]$contact.LookupId })
    if ($targetUser.Id -notin $contactIds) { continue }

    $dstUrl = if ($recordDstId -match '^[0-9]+$') {
        "$webUrl/${DstPagePath}?dstid=$recordDstId"
    }
    else {
        # A legacy set without a usable business ID still has a document set URL.
        [uri]::new($SiteUrl, [string]$item['FileRef']).AbsoluteUri
    }
    [pscustomobject]@{
        ItemId = $item.Id
        DstId = $recordDstId
        DstUrl = $dstUrl
        BeforeContactIds = $contactIds
        AfterContactIds = @($contactIds | Where-Object { $_ -ne $targetUser.Id })
    }
})
if ($DstId -and $pilotMatches -ne 1) {
    throw "Expected one '${contentTypeName}' document set for FH DST ID $DstId. Found $pilotMatches."
}

$reportFolder = [IO.Directory]::CreateDirectory($ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($ReportDirectory))
$runId = Get-Date -Format 'yyyyMMdd-HHmmss-fff'
$reportPath = Join-Path $reportFolder.FullName "DeleteFHSPAdmin-$runId-$([guid]::NewGuid().ToString('N').Substring(0, 8)).csv"
$emptyChange = @{ ItemId = ''; DstId = ''; DstUrl = ''; BeforeContactIds = @(); AfterContactIds = @() }
Write-AuditRow $emptyChange 'Header'
Write-Host "Scanned $($items.Count) items. Found $($changes.Count) document sets with FHSPAdmin." -ForegroundColor Cyan
Write-Host "CSV: $reportPath"

$applyChanges = $false
if ($Mode -eq 'Apply' -and $changes.Count -gt 0) {
    $WhatIfPreference = $requestedWhatIf
    $ConfirmPreference = $requestedConfirm
    try {
        $applyChanges = $PSCmdlet.ShouldProcess(
            "$webUrl / $($library.Title) ($($changes.Count) document sets)",
            'Remove FHSPAdmin from FH DST Contacts')
    }
    finally {
        $WhatIfPreference = $false
        $ConfirmPreference = 'None'
    }
}
if (-not $applyChanges) {
    foreach ($change in $changes) { Write-AuditRow $change 'Preview' }
    return
}

# Use a conditional REST update so another editor's contact changes are preserved.
$contactsRestName = "$($contactsField.EntityPropertyName)Id"
$dstIdRestName = $dstIdField.EntityPropertyName
$jsonFormat = 'application/json;odata=verbose'
$readHeaders = @{ Accept = $jsonFormat }
$restOptions = @{
    Authentication = 'Bearer'
    Token = ConvertTo-SecureString (Get-PnPAccessToken -ResourceTypeName SharePoint -Connection $Connection) -AsPlainText -Force
    MaximumRedirection = 0
    TimeoutSec = 60
}
$updatedCount = 0
$conflictCount = 0
foreach ($change in $changes) {
    $itemUrl = "$webUrl/_api/web/lists(guid'$($library.Id)')/items($($change.ItemId))"
    $readUrl = "$itemUrl`?`$select=ContentTypeId,$dstIdRestName,$contactsRestName"
    $current = (Invoke-RestMethod @restOptions -Uri $readUrl -Headers $readHeaders).d
    if ($current.ContentTypeId -ne $contentTypeId -or [string]$current.$dstIdRestName -ne $change.DstId) {
        Write-AuditRow $change 'Conflict' 'The content type or FH DST ID changed after scanning.'
        $conflictCount++
        continue
    }

    $currentIds = @($current.$contactsRestName.results)
    $change.BeforeContactIds = $currentIds
    $change.AfterContactIds = @($currentIds | Where-Object { $_ -ne $targetUser.Id })
    if ($targetUser.Id -notin $currentIds) {
        Write-AuditRow $change 'AlreadyClean'
        continue
    }

    $etag = [string]$current.__metadata.etag
    if ([string]::IsNullOrWhiteSpace($etag) -or $etag -eq '*') {
        throw "SharePoint did not return a version for item $($change.ItemId). CSV: $reportPath"
    }
    $body = @{
        __metadata = @{ type = $current.__metadata.type }
        $contactsRestName = @{ results = [int[]]$change.AfterContactIds }
    } | ConvertTo-Json -Depth 4 -Compress
    $updateHeaders = @{ Accept = $jsonFormat; 'If-Match' = $etag; 'X-HTTP-Method' = 'MERGE' }
    Write-AuditRow $change 'WriteAttempt'
    try {
        Invoke-RestMethod @restOptions -Uri $itemUrl -Method Post -Headers $updateHeaders -ContentType $jsonFormat -Body $body | Out-Null
    }
    catch [Microsoft.PowerShell.Commands.HttpResponseException] {
        if ([int]$_.Exception.Response.StatusCode -ne 412) { throw }
        Write-AuditRow $change 'Conflict' 'SharePoint reported a concurrent edit. Run a fresh preview.'
        $conflictCount++
        continue
    }

    $saved = (Invoke-RestMethod @restOptions -Uri $readUrl -Headers $readHeaders).d
    $savedIds = @($saved.$contactsRestName.results | Sort-Object) -join '|'
    $expectedIds = @($change.AfterContactIds | Sort-Object) -join '|'
    if ($savedIds -ne $expectedIds) {
        throw "SharePoint returned a different contact list after updating item $($change.ItemId). CSV: $reportPath"
    }
    Write-AuditRow $change 'Updated'
    $updatedCount++
}

Write-Host "Verified updates: $updatedCount. CSV: $reportPath" -ForegroundColor Green
if ($conflictCount -gt 0) {
    throw "$conflictCount items changed during the run. Review the CSV and run a fresh preview."
}
