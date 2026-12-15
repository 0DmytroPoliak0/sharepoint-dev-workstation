#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'PnP.PowerShell'; ModuleVersion = '3.2.0' }
<#
.SYNOPSIS
Discovers, compares, or imports the legacy Pulse profile TSV into one SPO list.
.DESCRIPTION
Default mode is Check. Discover and sample Checks succeeded against DEV.
The full 54,344-row Check completed on 2026-11-04 with 52 Assistant blockers
and no profile writes. Apply is untested; see FULL-CHECK-RESULTS.md.
Check also reports blank fills, login domain additions and existing-value
replacements. Explicit Assistant exceptions preserve one existing field only
when the source hash, reviewed disabled identity, row and target item match.
SourceRowNumber selects original physical lines for Check only; line 1 is
the header. Check compares a validated paged destination snapshot.
Discover and Check read SharePoint and write local reports only. Apply requires
reviewed internal names in config. No deletions, AD changes, term creation,
user provisioning, or picture downloads are performed.
.EXAMPLE
./Import-PulseUserProfiles.ps1 -Mode Discover -ClientId '<approved-app-guid>'
.EXAMPLE
./Import-PulseUserProfiles.ps1 -InputPath 'C:\Exports\UserProfiles.txt' -ClientId '<approved-app-guid>'
#>
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
param(
    [ValidateSet('Discover', 'Check', 'Apply')][string]$Mode = 'Check',
    [string]$ConfigPath = (Join-Path $PSScriptRoot 'Import-PulseUserProfiles.config.json'),
    [string]$InputPath,
    [string]$ClientId,
    [ValidateRange(1, 2147483647)][int]$MaxRows = [int]::MaxValue,
    [ValidateRange(2, 2147483647)][int[]]$SourceRowNumber
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
# -Confirm/-WhatIf otherwise propagate to internal reads and property expansion.
# Capture caller intent, keep internals quiet, and restore confirmation ONLY for
# the single batch ShouldProcess decision after all preflight checks.
$script:RequestedWhatIf = [bool]$WhatIfPreference
$script:RequestedConfirmPreference = $ConfirmPreference
$ConfirmPreference = 'None'
$WhatIfPreference = $false
$script:Connection = $null
$script:ActionLog = $null
$script:PendingActions = [Collections.Generic.List[object]]::new()
$script:PendingFieldAudit = [Collections.Generic.List[object]]::new()
$script:FieldAuditCounts = @{}
$script:FieldAuditLog = $null
$script:AssistantExceptions = @{}
$script:PreservedAssistantExceptions = [Collections.Generic.List[object]]::new()
$script:UpdateAudit = [ordered]@{
    UpdateProfiles = 0; UpdateProfilesWithValueReplacementsOrClears = 0
    UpdateProfilesWithCaseOnlyChanges = 0; UpdateProfilesWithOnlyBlankFillsOrLoginDomainAdded = 0
}
$script:TranscriptStarted = $false
$script:Phase = 'Configuration'
$script:SafeFailure = ''
$script:Summary = [ordered]@{ Rows = 0; Create = 0; Update = 0; Unchanged = 0; Blocked = 0; Applied = 0; Failed = 0; NotApplied = 0; AssistantPreserved = 0 }
$expectedHeaders = @('SID', 'Name', 'Email', 'Login', 'DistinguishedName', 'JobTitleHR',
    'JobTitleOverride', 'DepartmentHR', 'DepartmentOverride', 'ReportsToHR',
    'ReportsToOverride', 'Company', 'WorkPhone', 'Mobile', 'Fax', 'Pager',
    'WorkSite', 'Assistant', 'ProfilePictureUrl')

function Resolve-LocalPath([string]$Path) {
    if ([IO.Path]::IsPathRooted($Path)) { return [IO.Path]::GetFullPath($Path) }
    return [IO.Path]::GetFullPath((Join-Path $PSScriptRoot $Path))
}

function Stop-Import([string]$Reason) {
    # Only call with fixed diagnostics, column names, or row numbers, never data.
    $script:SafeFailure = $Reason
    throw $Reason
}

function Flush-ActionLog {
    if ($script:PendingActions.Count -eq 0) { return }
    $script:PendingActions.ToArray() |
        Export-Csv -LiteralPath $script:ActionLog -Append -NoTypeInformation -Encoding utf8 -WhatIf:$false -Confirm:$false
    $script:PendingActions.Clear()
}

function Write-Action([int]$Row, [int]$ItemId, [string]$Status, [string]$Detail) {
    # Deliberately exclude names, SIDs, emails, source paths and raw exceptions.
    $script:PendingActions.Add([pscustomobject]@{
        Timestamp = [DateTimeOffset]::Now.ToString('o')
        SiteUrl = $script:Config.SiteUrl; Row = $Row; ItemId = $ItemId
        Status = $Status; Detail = $Detail
    })
    # Batch read-only reports to avoid reopening a CSV for every source row.
    # Apply still flushes each action, including WriteAttempt before a setter.
    if ($Mode -eq 'Apply' -or $Status -in @('Stopped', 'FailedOrUncertain') -or $script:PendingActions.Count -ge 250) {
        Flush-ActionLog
    }
}

function Get-FieldChangeCategory([string]$Field, [string]$Current, [string]$Desired) {
    if ([string]::Equals($Current, $Desired, [StringComparison]::Ordinal)) { return 'NoChange' }
    if ($Current.Length -eq 0) { return 'FillBlank' }
    if ($Desired.Length -eq 0) { return 'ClearValue' }
    if ($Field -eq 'Login' -and $Current.IndexOf('\') -lt 0) {
        $separator = $Desired.IndexOf('\')
        if ($separator -gt 0) {
            $username = $Desired.Substring($separator + 1)
            if ($username.IndexOf('\') -lt 0 -and
                [string]::Equals($Current, $username, [StringComparison]::OrdinalIgnoreCase)) {
                return 'AddLoginDomain'
            }
        }
    }
    if ([string]::Equals($Current, $Desired, [StringComparison]::OrdinalIgnoreCase)) { return 'CaseOnlyChange' }
    return 'ReplaceExisting'
}

function Add-FieldAudit([int]$Row, [int]$ItemId, [string]$Status, [string]$Field, [string]$Category) {
    # Metadata only: no old/new values, names, SIDs or email addresses.
    $script:PendingFieldAudit.Add([pscustomobject]@{
        Row = $Row; ItemId = $ItemId; Status = $Status; Field = $Field; Category = $Category
    })
    $key = "$Status|$Field|$Category"
    if (-not $script:FieldAuditCounts.ContainsKey($key)) {
        $script:FieldAuditCounts[$key] = [pscustomobject]@{ Status = $Status; Field = $Field; Category = $Category; Count = 0 }
    }
    $script:FieldAuditCounts[$key].Count++
}

function Flush-FieldAudit {
    if ($script:PendingFieldAudit.Count -eq 0) { return }
    $script:PendingFieldAudit.ToArray() |
        Export-Csv -LiteralPath $script:FieldAuditLog -Append -NoTypeInformation -Encoding utf8 -WhatIf:$false -Confirm:$false
    $script:PendingFieldAudit.Clear()
}

function Write-FieldAuditSummary([string]$RunDirectory) {
    $counts = @($script:FieldAuditCounts.Values | Sort-Object Status, Field, Category)
    if ($counts.Count) {
        $counts | Export-Csv -LiteralPath (Join-Path $RunDirectory 'FieldAuditSummary.csv') -NoTypeInformation -Encoding utf8 -WhatIf:$false -Confirm:$false
    }
    [ordered]@{
        CompleteComparison = $script:Summary.Create + $script:Summary.Update + $script:Summary.Unchanged + $script:Summary.Blocked -eq $script:Summary.Rows
        UpdateProfiles = $script:UpdateAudit.UpdateProfiles
        UpdateProfilesWithValueReplacementsOrClears = $script:UpdateAudit.UpdateProfilesWithValueReplacementsOrClears
        UpdateProfilesWithCaseOnlyChanges = $script:UpdateAudit.UpdateProfilesWithCaseOnlyChanges
        UpdateProfilesWithOnlyBlankFillsOrLoginDomainAdded = $script:UpdateAudit.UpdateProfilesWithOnlyBlankFillsOrLoginDomainAdded
        AssistantExceptionsPreservedInPlan = $script:Summary.AssistantPreserved
        FieldCounts = $counts
    } | ConvertTo-Json -Depth 6 |
        Set-Content -LiteralPath (Join-Path $RunDirectory 'UpdateAuditSummary.json') -Encoding utf8 -WhatIf:$false -Confirm:$false
    if ($script:PreservedAssistantExceptions.Count) {
        $script:PreservedAssistantExceptions.ToArray() |
            Export-Csv -LiteralPath (Join-Path $RunDirectory 'AssistantExceptions.csv') -NoTypeInformation -Encoding utf8 -WhatIf:$false -Confirm:$false
    }
}

function Invoke-ReadWithRetry([scriptblock]$Action) {
    for ($attempt = 1; $attempt -le 4; $attempt++) {
        try { return (& $Action) }
        catch {
            if ($attempt -eq 4 -or $_.Exception.Message -notmatch
                '(?i)\b429\b|\b503\b|\b504\b|throttl|timed?\s*out|Cannot complete this action') { throw }
            Write-Host "Transient read failure; retry $attempt of 3." -ForegroundColor Yellow
            Start-Sleep -Seconds ([Math]::Pow(2, $attempt) + (Get-Random -Minimum 0 -Maximum 3))
        }
    }
}

function Read-ProfileExport([string]$Path) {
    # Legacy Out-File on Windows PS 5.1 emits UTF-16LE BOM. StreamReader detects
    # that BOM (and UTF-8 BOM); BOM-less input must be valid UTF-8.
    # The exporter did NOT CSV-escape quotes. Split literal tabs, not Import-Csv.
    $reader = [IO.StreamReader]::new($Path, [Text.UTF8Encoding]::new($false, $true), $true)
    $rows = [Collections.Generic.List[object]]::new()
    $seen = @{}; $seenLogins = @{}
    try {
        $header = $reader.ReadLine()
        if ($null -eq $header -or $header -cne ($expectedHeaders -join "`t")) {
            Stop-Import 'Input header does not exactly match the 19-column legacy export.'
        }
        $lineNumber = 1
        while ($null -ne ($line = $reader.ReadLine())) {
            $lineNumber++
            if ([string]::IsNullOrWhiteSpace($line)) { continue }
            $cells = $line.Split([char]9)
            if ($cells.Count -ne $expectedHeaders.Count) {
                Stop-Import "Malformed TSV at physical line $lineNumber; expected 19 cells. No import is allowed."
            }
            $values = @{}
            for ($i = 0; $i -lt $expectedHeaders.Count; $i++) { $values[$expectedHeaders[$i]] = $cells[$i].Trim() }
            if ($values.SID -notmatch '^S-1-(?:\d+-)+\d+$') { Stop-Import "Invalid or blank SID at physical line $lineNumber." }
            if ($seen.ContainsKey($values.SID)) { Stop-Import "Duplicate source SID at physical lines $($seen[$values.SID]) and $lineNumber." }
            if (-not $values.Name -or -not $values.Login) { Stop-Import "Blank Name or Login at physical line $lineNumber." }
            if ($seenLogins.ContainsKey($values.Login)) { Stop-Import "Duplicate source Login at physical lines $($seenLogins[$values.Login]) and $lineNumber." }
            $seen[$values.SID] = $lineNumber
            $seenLogins[$values.Login] = $lineNumber
            $rows.Add([pscustomobject]@{ Row = $lineNumber; Values = $values })
        }
    }
    finally { $reader.Dispose() }
    if ($rows.Count -eq 0) { Stop-Import 'Input has no data rows. Empty exports are rejected.' }
    return $rows.ToArray()
}

function Read-AssistantExceptions([object[]]$AllRows, [string]$InputSHA256) {
    $result = @{}
    if (-not $script:Config.PSObject.Properties['AssistantPreserveExceptions']) { return $result }
    $entries = @($script:Config.AssistantPreserveExceptions)
    if ($entries.Count -gt 1) { Stop-Import 'This reviewed release permits at most one explicit Assistant exception.' }
    foreach ($entry in $entries) {
        $rowNumber = 0; $itemId = 0
        if (-not [int]::TryParse([string]$entry.SourceRow, [ref]$rowNumber) -or $rowNumber -lt 2 -or
            -not [int]::TryParse([string]$entry.ItemId, [ref]$itemId) -or $itemId -lt 1 -or
            $entry.Reason -cne 'DisabledAssistantPendingReview') {
            Stop-Import 'Invalid explicit Assistant exception configuration.'
        }
        $detailsPath = Resolve-LocalPath ([string]$entry.DiagnosticDetailsPath)
        $summaryPath = Join-Path (Split-Path $detailsPath -Parent) 'Summary.json'
        if (-not (Test-Path -LiteralPath $detailsPath -PathType Leaf) -or
            -not (Test-Path -LiteralPath $summaryPath -PathType Leaf)) {
            Stop-Import 'The explicit Assistant exception requires its reviewed v2 diagnostic files.'
        }
        $diagnostic = Get-Content -LiteralPath $summaryPath -Raw | ConvertFrom-Json
        if ($diagnostic.DiagnosticVersion -ne 2 -or $diagnostic.ReadOnly -ne $true -or
            ([string]$diagnostic.SiteUrl).TrimEnd('/') -ine ([string]$script:Config.SiteUrl).TrimEnd('/') -or
            [string]$diagnostic.InputSHA256 -ine $InputSHA256) {
            Stop-Import 'The Assistant exception does not match this source hash, site or reviewed diagnostic. Review it for the intended export.'
        }
        $sourceRows = @($AllRows | Where-Object Row -eq $rowNumber)
        if ($sourceRows.Count -ne 1) { Stop-Import 'The explicit Assistant exception source row is missing.' }
        $sourceEmail = [string]$sourceRows[0].Values.Assistant
        $reviewed = @(Import-Csv -LiteralPath $detailsPath | Where-Object {
            $_.Status -eq 'DisabledDirectoryAccount' -and $_.AccountEnabled -ieq 'False' -and
            $_.SourceAssistantEmail -ieq $sourceEmail -and
            $rowNumber.ToString() -in ([string]$_.SourceRows).Split(';')
        })
        if (-not $sourceEmail -or $reviewed.Count -ne 1) {
            Stop-Import 'The Assistant exception is not the exact disabled reference recorded for this source row.'
        }
        $result[$rowNumber] = [pscustomobject]@{
            ItemId = $itemId; SourceRow = $rowNumber; Reason = [string]$entry.Reason
        }
    }
    return $result
}

function Get-SchemaMappings([object[]]$Fields) {
    $result = [Collections.Generic.List[object]]::new()
    $sourceSeen = @{}; $targetSeen = @{}
    foreach ($mapping in $script:Config.FieldMappings) {
        if ($mapping.Source -notin $expectedHeaders -or $mapping.Source -in @('DistinguishedName', 'ProfilePictureUrl')) {
            Stop-Import 'Unsupported source in FieldMappings. Review the configuration.'
        }
        if ($sourceSeen.ContainsKey($mapping.Source)) { Stop-Import 'Duplicate source mapping in configuration.' }
        $sourceSeen[$mapping.Source] = $true
        if ($mapping.Type -notin @('Text', 'User', 'TaxonomyFieldType') -or
            $mapping.BlankPolicy -notin @('Preserve', 'Clear', 'Reject')) { Stop-Import 'Unsupported field type or blank policy.' }
        if ($mapping.Source -in @('SID', 'Login', 'Name') -and $mapping.BlankPolicy -ne 'Reject') {
            Stop-Import 'SID, Login and Name must use BlankPolicy Reject.'
        }
        $internal = [string]$mapping.InternalName
        if ([string]::IsNullOrWhiteSpace($internal)) {
            if ($Mode -eq 'Apply') { Stop-Import 'Apply requires reviewed internal names. Run Discover later and review its suggested config.' }
            $matches = @($Fields | Where-Object { $_.Title -ceq $mapping.DisplayName })
        }
        else { $matches = @($Fields | Where-Object { $_.InternalName -ceq $internal }) }
        if ($matches.Count -ne 1) { Stop-Import "Field mapping is missing or ambiguous: $($mapping.Source)." }
        $field = $matches[0]
        if ($field.Title -cne $mapping.DisplayName -or $field.TypeAsString -ne $mapping.Type -or
            $field.ReadOnlyField -or $field.Hidden) { Stop-Import "Field schema mismatch: $($mapping.Source)." }
        if ($field.InternalName -in @('Title', 'ContentType', 'ContentTypeId', 'ID', 'Created', 'Modified', 'Author', 'Editor')) {
            Stop-Import 'A mapping targets a protected system field.'
        }
        if ($targetSeen.ContainsKey($field.InternalName)) { Stop-Import 'Multiple mappings target the same field.' }
        $targetSeen[$field.InternalName] = $true
        # Bulk Get-PnPField returns base Field objects; cast before derived properties.
        switch ($mapping.Type) {
            'Text' { $field = $script:Connection.Context.CastTo[Microsoft.SharePoint.Client.FieldText]($field) }
            'User' { $field = $script:Connection.Context.CastTo[Microsoft.SharePoint.Client.FieldUser]($field) }
            'TaxonomyFieldType' { $field = $script:Connection.Context.CastTo[Microsoft.SharePoint.Client.Taxonomy.TaxonomyField]($field) }
        }
        if ($mapping.Type -eq 'User') {
            Invoke-ReadWithRetry { Get-PnPProperty -ClientObject $field -Property AllowMultipleValues -Connection $script:Connection } | Out-Null
            if ($field.AllowMultipleValues) { Stop-Import 'Assistant must be a single-value Person field.' }
        }
        $maxLength = 0
        if ($mapping.Type -eq 'Text') {
            Invoke-ReadWithRetry { Get-PnPProperty -ClientObject $field -Property MaxLength -Connection $script:Connection } | Out-Null
            $maxLength = $field.MaxLength
        }
        $result.Add([pscustomobject]@{
            Source = $mapping.Source; InternalName = $field.InternalName; Type = $mapping.Type
            BlankPolicy = $mapping.BlankPolicy; Field = $field; MaxLength = $maxLength
        })
    }
    foreach ($requiredSource in @('SID', 'Name', 'Login')) {
        if (-not $sourceSeen.ContainsKey($requiredSource)) { Stop-Import "Missing required mapping: $requiredSource." }
    }
    return $result.ToArray()
}

function Get-BoundTerms($Mapping) {
    $field = $Mapping.Field
    Invoke-ReadWithRetry {
        Get-PnPProperty -ClientObject $field -Property SspId, TermSetId, AnchorId -Connection $script:Connection
    } | Out-Null
    if ($field.SspId -eq [guid]::Empty -or $field.TermSetId -eq [guid]::Empty) {
        Stop-Import "Taxonomy field has no term-store binding: $($Mapping.Source)."
    }
    # Reject anchored fields until their permitted subtree is explicitly handled.
    if ($field.AnchorId -ne [guid]::Empty) { Stop-Import "Anchored taxonomy requires a reviewed mapping change: $($Mapping.Source)." }
    $session = Get-PnPTaxonomySession -Connection $script:Connection
    $store = $session.TermStores.GetById($field.SspId)
    $termSet = $store.GetTermSet($field.TermSetId)
    $terms = Invoke-ReadWithRetry {
        $collection = $termSet.GetAllTerms()
        $script:Connection.Context.Load($collection)
        $script:Connection.Context.ExecuteQuery()
        @($collection)
    }
    $byLabel = @{}
    foreach ($term in $terms) {
        if ($term.IsDeprecated -or -not $term.IsAvailableForTagging) { continue }
        $id = $term.Id.ToString('D').ToLowerInvariant()
        $entry = [pscustomobject]@{ Id = $id; Label = [string]$term.Name }
        $label = $term.Name.Trim()
        if (-not $byLabel.ContainsKey($label)) { $byLabel[$label] = @{} }
        $byLabel[$label][$id] = $entry
    }
    return [pscustomobject]@{ ByLabel = $byLabel }
}

function Resolve-TermValue([string]$Text, $Index) {
    # Accept plain label or serialized legacy Label|GUID / -1;#Label|GUID.
    # Discard the old farm GUID and always resolve within the bound SPO term set.
    if ($Text -match ';#.*;#') { throw 'UnsupportedTaxonomySerialization' }
    $label = $Text -replace '^-?\d+;#', ''
    $label = $label -replace '\|[0-9a-fA-F-]{36}$', ''
    if ($label -match '[|;]') { throw 'UnsupportedTaxonomySerialization' }
    $label = $label.Trim()
    if (-not $Index.ByLabel.ContainsKey($label)) { throw 'TermNotFound' }
    $matches = @($Index.ByLabel[$label].Values)
    if ($matches.Count -ne 1) { throw 'TermAmbiguous' }
    return $matches[0].Id
}

function Get-CurrentValue($Item, $Mapping) {
    if ($null -eq $Item) { return '' }
    if (-not $Item.FieldValues.ContainsKey($Mapping.InternalName)) { throw 'MissingReturnedField' }
    $value = $Item.FieldValues[$Mapping.InternalName]
    if ($null -eq $value) { return '' }
    switch ($Mapping.Type) {
        'User' { return ([string]$value.LookupId) }
        'TaxonomyFieldType' { return ([string]$value.TermGuid).ToLowerInvariant() }
        default { return [string]$value }
    }
}

function Get-ItemVersion($Item) {
    if (-not $Item.FieldValues.ContainsKey('owshiddenversion')) { Stop-Import 'Item version token was not returned.' }
    return [string]$Item.FieldValues['owshiddenversion']
}

function Get-ListItemNumericId($Item) {
    $fieldId = 0; $typedId = 0; $fieldValid = $false; $typedValid = $false
    try {
        if ($Item.FieldValues.ContainsKey('ID')) {
            $fieldValid = [int]::TryParse([string]$Item.FieldValues['ID'], [ref]$fieldId) -and $fieldId -gt 0
        }
    } catch { }
    try { $typedValid = [int]::TryParse([string]$Item.Id, [ref]$typedId) -and $typedId -gt 0 } catch { }
    if ($fieldValid -and $typedValid -and $fieldId -ne $typedId) { throw 'The returned list item contains conflicting ID values.' }
    if ($fieldValid) { return $fieldId }
    if ($typedValid) { return $typedId }
    throw 'The returned list item did not contain a usable numerical ID.'
}

function Get-ItemById([int]$Id) {
    $returned = @(Invoke-ReadWithRetry {
        Get-PnPListItem -List $script:List.Id -Id $Id -Fields $script:ReadFields -Includes Id -Connection $script:Connection
    })
    if ($returned.Count -ne 1 -or (Get-ListItemNumericId $returned[0]) -ne $Id) {
        Stop-Import 'A single-item read did not return the exact requested item ID.'
    }
    return $returned[0]
}

try {
    $script:Config = Get-Content -LiteralPath (Resolve-LocalPath $ConfigPath) -Raw | ConvertFrom-Json
    $uri = [uri]$script:Config.SiteUrl
    if (-not $uri.IsAbsoluteUri -or $uri.Scheme -ne 'https' -or
        $uri.Host -notin @('legacy-af7ad366.example.org', 'legacy-d430274b.example.org') -or
        $uri.AbsolutePath -notmatch '^/(sites|teams)/[^/]+/?$' -or
        $uri.UserInfo -or $uri.Query -or $uri.Fragment -or -not $uri.IsDefaultPort) {
        Stop-Import 'Rejected site URL. Use an HTTPS site root in an allowed tenant.'
    }
    $listId = [guid]$script:Config.ListId
    if ($listId -eq [guid]::Empty) { Stop-Import 'ListId is required.' }
    if (-not $ClientId) { $ClientId = [string]$script:Config.ClientId }
    $appId = [guid]::Empty
    if (-not [guid]::TryParse($ClientId, [ref]$appId) -or $appId -eq [guid]::Empty) {
        Stop-Import 'Supply the approved Entra app ClientId. No app ID is assumed from other projects.'
    }
    if ($script:Config.TitleSourceColumn -and $script:Config.TitleSourceColumn -notin @('Name', 'Login', 'SID')) {
        Stop-Import 'TitleSourceColumn must be blank, Name, Login or SID.'
    }
    $configuredContentTypeId = [string]$script:Config.ContentTypeId
    if ($configuredContentTypeId -notmatch '^0x[0-9a-fA-F]+$') {
        Stop-Import 'Config requires the exact list ContentTypeId from the reviewed content-type URL.'
    }
    if ($SourceRowNumber -and $Mode -ne 'Check') {
        Stop-Import 'SourceRowNumber is available only for read-only Check mode.'
    }
    $rows = @()
    $inputSHA256 = ''
    $fullSourceRowCount = 0
    if ($Mode -ne 'Discover') {
        if (-not $InputPath) { $InputPath = [string]$script:Config.InputPath }
        if (-not $InputPath) { Stop-Import 'InputPath is required in Check and Apply modes.' }
        $rows = @(Read-ProfileExport (Resolve-LocalPath $InputPath))
        $fullSourceRowCount = $rows.Count
        $inputSHA256 = (Get-FileHash -LiteralPath (Resolve-LocalPath $InputPath) -Algorithm SHA256).Hash
        $script:AssistantExceptions = Read-AssistantExceptions $rows $inputSHA256
        if ($SourceRowNumber) {
            $requestedRows = [Collections.Generic.HashSet[int]]::new()
            foreach ($requestedRow in $SourceRowNumber) { [void]$requestedRows.Add($requestedRow) }
            $rows = @($rows | Where-Object { $requestedRows.Contains([int]$_.Row) })
            if ($rows.Count -ne $requestedRows.Count) {
                Stop-Import 'A requested source row is missing or is a blank physical line.'
            }
        }
        # Validate the FULL input before taking the requested sample.
        $rows = @($rows | Select-Object -First $MaxRows)
        $script:Summary.Rows = $rows.Count
    }

    # WhatIf governs remote writes. Local reports must still be produced.
    $outputRoot = Resolve-LocalPath ([string]$script:Config.OutputDirectory)
    $runName = 'Import-PulseUserProfiles_{0}_{1}' -f (Get-Date -Format 'yyyyMMdd_HHmmss'), ([guid]::NewGuid().ToString('N').Substring(0, 8))
    $runDirectory = Join-Path $outputRoot $runName
    New-Item -ItemType Directory -Path $runDirectory -Force -WhatIf:$false -Confirm:$false | Out-Null
    $script:ActionLog = Join-Path $runDirectory 'Actions.csv'
    $script:FieldAuditLog = Join-Path $runDirectory 'FieldAudit.csv'
    if ($Mode -ne 'Discover') {
        [ordered]@{ SHA256 = $inputSHA256; FullSourceRows = $fullSourceRowCount; SelectedRows = $rows.Count } |
            ConvertTo-Json | Set-Content -LiteralPath (Join-Path $runDirectory 'InputSnapshot.json') -Encoding utf8 -WhatIf:$false -Confirm:$false
    }
    Start-Transcript -LiteralPath (Join-Path $runDirectory 'Transcript.log') -ErrorAction Stop | Out-Null
    $script:TranscriptStarted = $true
    Write-Host "Mode: $Mode. SharePoint writes require Apply and ShouldProcess approval." -ForegroundColor Cyan
    $script:Phase = 'Connection'
    $script:Connection = Connect-PnPOnline -Url ($uri.AbsoluteUri.TrimEnd('/')) -Interactive -ClientId $ClientId -ReturnConnection
    $script:Phase = 'Schema'
    $script:List = Invoke-ReadWithRetry {
        Get-PnPList -Identity $listId -Includes RootFolder, EnableVersioning -Connection $script:Connection
    }
    if ($script:List.Title -cne $script:Config.ExpectedListTitle -or
        $script:List.RootFolder.ServerRelativeUrl.TrimEnd('/') -ine $script:Config.ExpectedListPath.TrimEnd('/')) {
        Stop-Import 'List identity does not match the configured title and server-relative path.'
    }
    $fields = @(Invoke-ReadWithRetry {
        Get-PnPField -List $listId -Includes SchemaXml, Required, ReadOnlyField, Hidden, Indexed, EnforceUniqueValues -Connection $script:Connection
    })
    $contentTypes = @(Invoke-ReadWithRetry { Get-PnPContentType -List $listId -Connection $script:Connection })
    $fields | Select-Object Title, InternalName, TypeAsString, Required, ReadOnlyField, Hidden, Indexed, EnforceUniqueValues, SchemaXml |
        Export-Csv -LiteralPath (Join-Path $runDirectory 'Fields.csv') -NoTypeInformation -Encoding utf8 -WhatIf:$false -Confirm:$false
    $contentTypes | Select-Object Name, StringId |
        Export-Csv -LiteralPath (Join-Path $runDirectory 'ContentTypes.csv') -NoTypeInformation -Encoding utf8 -WhatIf:$false -Confirm:$false
    $mappings = @(Get-SchemaMappings $fields)
    # Identify the reviewed LIST content type by its complete ID, not a prefix
    # or display name alone. This is read-only; no content-type settings change.
    $ctMatches = @($contentTypes | Where-Object { $_.StringId -ieq $configuredContentTypeId })
    if ($ctMatches.Count -ne 1) { Stop-Import 'The exact configured list content type was not found.' }
    $contentType = $ctMatches[0]
    if ($contentType.Name -cne $script:Config.ContentTypeName) {
        Stop-Import 'The configured content-type ID has an unexpected name.'
    }
    Invoke-ReadWithRetry { Get-PnPProperty -ClientObject $contentType -Property FieldLinks -Connection $script:Connection } | Out-Null
    $contentTypeId = $contentType.StringId
    $contentType.FieldLinks | Select-Object Name, Required, Hidden |
        Export-Csv -LiteralPath (Join-Path $runDirectory 'ContentTypeFields.csv') -NoTypeInformation -Encoding utf8 -WhatIf:$false -Confirm:$false
    $contentTypeFieldNames = @($contentType.FieldLinks | ForEach-Object Name)
    foreach ($mapping in $mappings) {
        if ($mapping.InternalName -cnotin $contentTypeFieldNames) {
            Stop-Import "Mapped field is not part of the reviewed content type: $($mapping.Source)."
        }
    }

    if ($Mode -eq 'Discover') {
        foreach ($mapping in $script:Config.FieldMappings) {
            $resolved = @($mappings | Where-Object Source -eq $mapping.Source)
            $mapping.InternalName = $resolved[0].InternalName
        }
        $script:Config | ConvertTo-Json -Depth 12 |
            Set-Content -LiteralPath (Join-Path $runDirectory 'Config.suggested.json') -Encoding utf8 -WhatIf:$false -Confirm:$false
        Write-Action 0 0 'Discovered' 'Schema and suggested config exported locally; review before use.'
        Write-Host 'Schema discovery complete. Review Fields.csv, ContentTypes.csv and Config.suggested.json.' -ForegroundColor Green
    }
    else {
        $script:Phase = 'ReferenceData'
        $taxonomyIndexes = @{}
        foreach ($mapping in @($mappings | Where-Object Type -eq 'TaxonomyFieldType')) {
            $taxonomyIndexes[$mapping.Source] = Get-BoundTerms $mapping
        }
        # Read existing site users only. Do not call EnsureUser/New-PnPUser in Check.
        $usersByEmail = @{}
        foreach ($user in @(Invoke-ReadWithRetry { Get-PnPUser -Connection $script:Connection })) {
            $email = ([string]$user.Email).Trim()
            if (-not $email) { continue }
            if (-not $usersByEmail.ContainsKey($email)) { $usersByEmail[$email] = @{} }
            $usersByEmail[$email][[string]$user.Id] = [int]$user.Id
        }
        $sidField = ($mappings | Where-Object Source -eq 'SID').InternalName
        $loginField = ($mappings | Where-Object Source -eq 'Login').InternalName
        $script:ReadFields = @(@('ID', 'Title', 'ContentTypeId', 'owshiddenversion') + @($mappings.InternalName) | Select-Object -Unique)
        $script:Phase = 'DestinationInventory'
        $existingBySid = @{}; $existingByLogin = @{}
        $existingItems = @(Invoke-ReadWithRetry {
            Get-PnPListItem -List $listId -Fields $script:ReadFields -PageSize 500 -Connection $script:Connection
        })
        foreach ($item in $existingItems) {
            # Fail rather than silently treating an omitted custom field as blank.
            foreach ($fieldName in $script:ReadFields) {
                if (-not $item.FieldValues.ContainsKey($fieldName)) { Stop-Import 'Destination inventory omitted a requested field.' }
            }
            $sid = ([string]$item.FieldValues[$sidField]).Trim()
            $login = ([string]$item.FieldValues[$loginField]).Trim()
            $inventoryId = Get-ListItemNumericId $item
            if ($sid) {
                if ($existingBySid.ContainsKey($sid)) { Stop-Import 'Duplicate destination SID. Resolve it before importing.' }
                $existingBySid[$sid] = $item
            }
            if ($login) {
                if (-not $existingByLogin.ContainsKey($login)) { $existingByLogin[$login] = @{} }
                $existingByLogin[$login][[string]$inventoryId] = $sid
            }
        }
        $existingItems = $null
        $requiredNames = @($fields | Where-Object { $_.Required -and -not $_.ReadOnlyField -and -not $_.Hidden } | ForEach-Object InternalName)
        $requiredNames += @($contentType.FieldLinks | Where-Object { $_.Required -and -not $_.Hidden } | ForEach-Object Name)
        $requiredNames = @($requiredNames | Where-Object { $_ -notin @('ContentType', 'ContentTypeId') } | Select-Object -Unique)
        $plan = [Collections.Generic.List[object]]::new()
        $sourceLogins = @{}
        $script:Phase = 'Planning'
        foreach ($row in $rows) {
            $item = $null; $itemId = 0; $changed = [Collections.Generic.List[string]]::new()
            $preserved = [Collections.Generic.List[string]]::new()
            $preservedExceptions = [Collections.Generic.List[string]]::new()
            $rowAudit = [Collections.Generic.List[object]]::new()
            $values = @{}; $wanted = @{}; $issues = [Collections.Generic.List[string]]::new()
            $sid = $row.Values.SID
            if ($existingBySid.ContainsKey($sid)) {
                $item = $existingBySid[$sid]; $itemId = Get-ListItemNumericId $item
                # Check compares the validated paged inventory snapshot above.
                # Avoid thousands of duplicate remote reads during large Checks.
                # Apply still plans from an ID read and checks the version again
                # immediately before writing. Missing projected fields fail closed.
                if ($Mode -eq 'Apply') { $item = Get-ItemById $itemId }
                if (([string]$item.FieldValues[$sidField]).Trim() -ine $sid) { $issues.Add('DestinationSIDChanged') }
                if ([string]$item.FieldValues['ContentTypeId'] -ine $contentTypeId) { $issues.Add('UnexpectedContentType') }
            }
            $login = $row.Values.Login
            if ($login) {
                if ($sourceLogins.ContainsKey($login)) { $issues.Add('DuplicateSourceLogin') }
                $sourceLogins[$login] = $true
                if ($existingByLogin.ContainsKey($login)) {
                    foreach ($otherId in $existingByLogin[$login].Keys) {
                        if ([int]$otherId -ne $itemId) { $issues.Add('LoginBelongsToAnotherItem') }
                    }
                }
            }
            :mappingLoop foreach ($mapping in $mappings) {
                $text = [string]$row.Values[$mapping.Source]
                $desired = ''; $writeValue = $null
                try {
                    $current = Get-CurrentValue $item $mapping
                    if ($mapping.Source -eq 'Assistant' -and $script:AssistantExceptions.ContainsKey([int]$row.Row)) {
                        $exception = $script:AssistantExceptions[[int]$row.Row]
                        if ($null -eq $item -or $itemId -ne $exception.ItemId) { throw 'AssistantExceptionTargetMismatch' }
                        if ($mapping.InternalName -in $requiredNames -and -not $current) { throw 'RequiredCannotPreserve' }
                        # Deliberately omit Assistant from Values/Wanted: preserve both
                        # existing blanks and populated values for this exact reviewed row.
                        $preservedExceptions.Add('Assistant')
                        $rowAudit.Add([pscustomobject]@{ Field = 'Assistant'; Category = 'PreserveReviewedException' })
                        continue mappingLoop
                    }
                    if (-not $text) {
                        switch ($mapping.BlankPolicy) {
                            'Reject' { throw 'BlankRequiredValue' }
                            'Preserve' {
                                if ($current) {
                                    $preserved.Add($mapping.Source)
                                    $rowAudit.Add([pscustomobject]@{ Field = $mapping.Source; Category = 'PreserveBlankSource' })
                                }
                                continue mappingLoop
                            }
                            'Clear' { $desired = ''; $writeValue = $null }
                        }
                    }
                    else {
                        switch ($mapping.Type) {
                            'Text' {
                                if ($text.Length -gt $mapping.MaxLength) { throw 'TextTooLong' }
                                $desired = $text; $writeValue = $text
                            }
                            'User' {
                                if (-not $usersByEmail.ContainsKey($text) -or $usersByEmail[$text].Count -ne 1) {
                                    throw 'AssistantNotInSiteOrAmbiguous'
                                }
                                $userId = @($usersByEmail[$text].Values)[0]
                                $desired = [string]$userId; $writeValue = $userId
                            }
                            'TaxonomyFieldType' {
                                $desired = Resolve-TermValue $text $taxonomyIndexes[$mapping.Source]
                                $writeValue = $desired
                            }
                        }
                    }
                    if ($mapping.InternalName -in $requiredNames -and -not $desired) { throw 'RequiredCannotClear' }
                    if (-not [string]::Equals($current, $desired, [StringComparison]::Ordinal)) {
                        $values[$mapping.InternalName] = $writeValue; $wanted[$mapping.InternalName] = $desired
                        $changed.Add($mapping.Source)
                        if ($null -ne $item) {
                            $rowAudit.Add([pscustomobject]@{
                                Field = $mapping.Source
                                Category = Get-FieldChangeCategory $mapping.Source $current $desired
                            })
                        }
                    }
                }
                catch {
                    $code = $_.Exception.Message
                    if ($code -notin @('UnsupportedTaxonomySerialization', 'TermNotFound', 'TermAmbiguous',
                        'MissingReturnedField', 'BlankRequiredValue', 'TextTooLong',
                        'AssistantNotInSiteOrAmbiguous', 'RequiredCannotClear',
                        'AssistantExceptionTargetMismatch', 'RequiredCannotPreserve')) { $code = 'InvalidValue' }
                    $issues.Add("$($mapping.Source):$code")
                }
            }
            # Title is required by the reviewed content type. A reviewed source
            # supplies it for new profiles only; preserve every existing Title.
            if ($null -eq $item -and $script:Config.TitleSourceColumn) {
                $title = [string]$row.Values[$script:Config.TitleSourceColumn]
                if ($title.Length -gt 255 -or -not $title) { $issues.Add('InvalidTitle') }
                else {
                    $values.Title = $title; $wanted.Title = $title; $changed.Add('Title')
                }
            }
            if ($null -eq $item) {
                foreach ($requiredName in $requiredNames) {
                    # Require explicit values for new items; do not assume content-type defaults.
                    if (-not $values.ContainsKey($requiredName) -or $null -eq $values[$requiredName] -or
                        [string]::IsNullOrWhiteSpace([string]$values[$requiredName])) { $issues.Add("RequiredForCreate:$requiredName") }
                }
            }
            $status = if ($issues.Count) { 'Blocked' } elseif ($null -eq $item) { 'Create' } elseif ($values.Count) { 'Update' } else { 'Unchanged' }
            $script:Summary[$status]++
            foreach ($audit in $rowAudit) { Add-FieldAudit $row.Row $itemId $status $audit.Field $audit.Category }
            if ($status -eq 'Update') {
                $script:UpdateAudit.UpdateProfiles++
                $categories = @($rowAudit | Where-Object Category -notin @('PreserveBlankSource', 'PreserveReviewedException') | ForEach-Object Category)
                if (@($categories | Where-Object { $_ -in @('ReplaceExisting', 'ClearValue') }).Count) {
                    $script:UpdateAudit.UpdateProfilesWithValueReplacementsOrClears++
                }
                if ($categories -contains 'CaseOnlyChange') { $script:UpdateAudit.UpdateProfilesWithCaseOnlyChanges++ }
                if ($categories.Count -and -not @($categories | Where-Object { $_ -notin @('FillBlank', 'AddLoginDomain') }).Count) {
                    $script:UpdateAudit.UpdateProfilesWithOnlyBlankFillsOrLoginDomainAdded++
                }
            }
            if ($preservedExceptions.Count) {
                $script:Summary.AssistantPreserved++
                $script:PreservedAssistantExceptions.Add([pscustomobject]@{
                    Row = $row.Row; ItemId = $itemId; Status = $status; Field = 'Assistant'
                    Handling = 'PreserveCurrentValue'; Reason = $script:AssistantExceptions[[int]$row.Row].Reason
                })
            }
            $version = if ($null -eq $item) { '' } else { Get-ItemVersion $item }
            $plan.Add([pscustomobject]@{
                Row = $row.Row; ItemId = $itemId; Status = $status; Values = $values; Wanted = $wanted
                Version = $version; Sid = $sid; ChangedFields = ($changed -join ';')
                PreservedBlankFields = ($preserved -join ';'); Issues = (($issues | Select-Object -Unique) -join ';')
                PreservedExceptionFields = ($preservedExceptions -join ';')
            })
            Write-Action $row.Row $itemId $status (($issues | Select-Object -Unique) -join ';')
            if ($script:PendingFieldAudit.Count -ge 500) { Flush-FieldAudit }
            if ($plan.Count % 250 -eq 0) { Write-Host "Compared $($plan.Count) of $($rows.Count) rows." -ForegroundColor DarkGray }
        }
        Flush-FieldAudit
        Write-FieldAuditSummary $runDirectory
        Write-Host "Update audit: $($script:UpdateAudit.UpdateProfilesWithValueReplacementsOrClears) profiles have existing-value replacements/clears; $($script:UpdateAudit.UpdateProfilesWithCaseOnlyChanges) include case-only differences; $($script:UpdateAudit.UpdateProfilesWithOnlyBlankFillsOrLoginDomainAdded) have only blank fills/login domain additions."
        $plan | Select-Object Row, ItemId, Status, ChangedFields, PreservedBlankFields, Issues, PreservedExceptionFields |
            Export-Csv -LiteralPath (Join-Path $runDirectory 'Comparison.csv') -NoTypeInformation -Encoding utf8 -WhatIf:$false -Confirm:$false
        if ($Mode -eq 'Check' -or $script:RequestedWhatIf) {
            # No remote setters or user-ensure calls are reachable through this branch.
            $script:Summary.NotApplied = $script:Summary.Create + $script:Summary.Update
            Write-Host 'Comparison complete. No SharePoint changes made.' -ForegroundColor Green
            if ($script:Summary.Blocked) { Write-Warning 'Blocked rows exist. Review Comparison.csv before any Apply run.' }
        }
        else {
            if ($script:Summary.Blocked) { Stop-Import 'Apply blocked by preflight errors. No list writes were attempted.' }
            if (-not $script:List.EnableVersioning) { Stop-Import 'List versioning is required for Apply. The script does not change list settings.' }
            if ($script:AssistantExceptions.Count -and
                (Get-FileHash -LiteralPath (Resolve-LocalPath $InputPath) -Algorithm SHA256).Hash -cne $inputSHA256) {
                Stop-Import 'The export changed after the Assistant exception was validated. No list writes attempted.'
            }
            $script:Phase = 'Apply'
            # Refresh keys ONCE before writes. Per-create full-list scans would
            # make a first-time import quadratic. Run only one import at a time.
            $latestSids = @{}; $latestLogins = @{}
            if ($script:Summary.Create) {
                foreach ($keyItem in @(Invoke-ReadWithRetry {
                    Get-PnPListItem -List $listId -Fields $sidField, $loginField -PageSize 500 -Connection $script:Connection
                })) {
                    if (-not $keyItem.FieldValues.ContainsKey($sidField) -or -not $keyItem.FieldValues.ContainsKey($loginField)) {
                        Stop-Import 'Create preflight omitted a key field. No writes attempted.'
                    }
                    $keySid = ([string]$keyItem.FieldValues[$sidField]).Trim()
                    $keyLogin = ([string]$keyItem.FieldValues[$loginField]).Trim()
                    if ($keySid) { $latestSids[$keySid] = $true }
                    if ($keyLogin) { $latestLogins[$keyLogin] = $true }
                }
                foreach ($create in @($plan | Where-Object Status -eq 'Create')) {
                    if ($latestSids.ContainsKey($create.Sid) -or $latestLogins.ContainsKey([string]$create.Values[$loginField])) {
                        Stop-Import 'A conflicting SID or login appeared after comparison. No writes attempted.'
                    }
                }
            }
            $entriesToApply = @($plan | Where-Object Status -in @('Create', 'Update'))
            $batchApproved = $false
            if ($entriesToApply.Count -gt 0) {
                $batchTarget = "$($script:Config.SiteUrl), list $listId, $($rows.Count) selected source records"
                $batchAction = "Apply $($script:Summary.Create) creates and $($script:Summary.Update) updates; existing-value replacements/clears: $($script:UpdateAudit.UpdateProfilesWithValueReplacementsOrClears)"
                $ConfirmPreference = $script:RequestedConfirmPreference
                try { $batchApproved = $PSCmdlet.ShouldProcess($batchTarget, $batchAction) }
                finally { $ConfirmPreference = 'None' }
            }
            if (-not $batchApproved) {
                foreach ($entry in $entriesToApply) {
                    $script:Summary.NotApplied++
                    Write-Action $entry.Row $entry.ItemId 'NotApplied' 'Batch approval declined.'
                }
                if ($entriesToApply.Count) { Write-Host 'Batch declined. No profile writes attempted.' -ForegroundColor Yellow }
                else { Write-Host 'No profile changes are required.' -ForegroundColor Green }
            }
            else {
            foreach ($entry in $entriesToApply) {
                $savedId = $entry.ItemId
                try {
                    Write-Action $entry.Row $entry.ItemId 'WriteAttempt' $entry.Status
                    if ($entry.Status -eq 'Update') {
                        $fresh = Get-ItemById $entry.ItemId
                        if ((Get-ItemVersion $fresh) -cne $entry.Version) { throw 'Destination changed after comparison.' }
                        # Do not blindly retry writes: the server may have committed an earlier attempt.
                        Set-PnPListItem -List $listId -Identity $entry.ItemId -Values $entry.Values -UpdateType Update -Connection $script:Connection | Out-Null
                        $savedId = $entry.ItemId
                    }
                    else {
                        $saved = Add-PnPListItem -List $listId -ContentType $contentTypeId -Values $entry.Values -Connection $script:Connection
                        $savedId = Get-ListItemNumericId $saved
                    }
                    $verified = Get-ItemById $savedId
                    if ([string]$verified.FieldValues['ContentTypeId'] -ine $contentTypeId) {
                        throw 'Saved content-type verification failed.'
                    }
                    foreach ($name in $entry.Wanted.Keys) {
                        if ($name -eq 'Title') { $actual = [string]$verified.FieldValues['Title'] }
                        else { $actual = Get-CurrentValue $verified ($mappings | Where-Object InternalName -eq $name) }
                        if (-not [string]::Equals($actual, [string]$entry.Wanted[$name], [StringComparison]::Ordinal)) {
                            throw 'Saved field verification failed.'
                        }
                    }
                    $script:Summary.Applied++
                    Write-Action $entry.Row $savedId 'Verified' $entry.ChangedFields
                    Write-Host "Verified source row $($entry.Row), item $savedId." -ForegroundColor Green
                }
                catch {
                    $script:Summary.Failed++
                    Write-Action $entry.Row $savedId 'FailedOrUncertain' 'Stopped immediately. Inspect the item and version history before rerunning.'
                    # Suppress service exception text: it may include employee data.
                    Stop-Import 'Apply stopped on a write, concurrency or verification failure. Earlier writes remain; inspect SharePoint before retrying.'
                }
            }
            }
        }
    }
}
catch {
    $script:Summary.Failed = [Math]::Max(1, $script:Summary.Failed)
    if ($script:ActionLog) { Write-Action 0 0 'Stopped' "Phase=$script:Phase; $script:SafeFailure" }
    Write-Host "Stopped in phase: $script:Phase." -ForegroundColor Red
    # Keep service errors out of transcript/CSV. Local input/config errors are actionable and contain no row values.
    if ($script:SafeFailure) { throw $script:SafeFailure }
    throw "Import stopped in phase $script:Phase. Review local reports and the corresponding schema/reference data; raw service errors are suppressed."
}
finally {
    Write-Host "Summary: $($script:Summary | ConvertTo-Json -Compress)" -ForegroundColor Cyan
    try {
        if ($script:ActionLog) {
            Flush-ActionLog
            Flush-FieldAudit
            if ($Mode -ne 'Discover') { Write-FieldAuditSummary $runDirectory }
            $script:Summary | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $runDirectory 'Summary.json') -Encoding utf8 -WhatIf:$false -Confirm:$false
            Write-Host "Reports: $runDirectory"
        }
    }
    finally {
        if ($script:TranscriptStarted) { Stop-Transcript | Out-Null }
        $script:Connection = $null
    }
}
