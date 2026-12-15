#requires -Version 7.2
[CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = "High")]
param(
    [Parameter(Mandatory = $true)]
    [ValidatePattern('^[A-Za-z0-9][A-Za-z0-9._() -]*\.aspx$')]
    [string]$PageName,

    [Parameter(Mandatory = $true)]
    [string]$OutputDirectory,

    [ValidateSet("Site", "Tenant")]
    [string]$OfficialPackageScope = "Site",

    [string]$OfficialPackageVersion = "4.23.3.0",

    [switch]$Apply,

    [switch]$Publish,

    [switch]$CreateBackup,

    [switch]$StepByStep,

    [switch]$SkipBackup
)

$ErrorActionPreference = "Stop"
if ($CreateBackup -and $SkipBackup) { throw 'Use CreateBackup or SkipBackup, not both.' }
# SkipBackup remains accepted for older commands; no backup is now the default.
$SkipBackup = -not [bool]$CreateBackup
$eventLog = $null
function Write-CutoverProgress([string]$Stage, [string]$Message) {
    Write-Host "[$Stage] $Message"
    if ($eventLog) {
        [pscustomobject]@{Time=(Get-Date).ToString('o');Page=$PageName;Stage=$Stage;Message=$Message} |
            ConvertTo-Json -Compress | Add-Content -LiteralPath $eventLog -WhatIf:$false
    }
}
function Wait-CutoverStep([string]$Message) {
    if ($StepByStep -and (Read-Host "$Message Type CONTINUE to proceed; anything else stops") -cne 'CONTINUE') {
        throw 'Stopped by operator. See the log for the last completed stage; completed changes are not automatically undone.'
    }
}
trap {
    if ($eventLog) { Write-CutoverProgress 'FailedOrStopped' $_.Exception.Message }
    throw $_
}

$idMap = [ordered]@{
    "cd4a15a7-8d3e-44e4-a08d-de346ee0359c" = "544c1372-7e5a-49ec-8db6-812f76c375f2" # Search Box
    "5fc529e8-d90d-46b1-998b-600f363f3e12" = "544c1372-42df-47c3-94d6-017428cd2baf" # Search Results
    "08fd311e-62b7-450a-9a83-3bfc283fa7c3" = "544c1372-fb1d-4e96-bc1e-31fd66979667" # Search Filters
    "0a5041a0-8b4d-41b1-91d0-5597518060fd" = "544c1372-77ae-40a0-9095-805ae2a0d5e9" # Search Verticals
}

$componentNames = @{
    "cd4a15a7-8d3e-44e4-a08d-de346ee0359c" = "Search Box"
    "5fc529e8-d90d-46b1-998b-600f363f3e12" = "Search Results"
    "08fd311e-62b7-450a-9a83-3bfc283fa7c3" = "Search Filters"
    "0a5041a0-8b4d-41b1-91d0-5597518060fd" = "Search Verticals"
}

function Replace-KnownIds {
    param([AllowEmptyString()][string]$Text)

    if ([string]::IsNullOrEmpty($Text)) { return $Text }

    $updated = $Text
    foreach ($entry in $idMap.GetEnumerator()) {
        $updated = [regex]::Replace(
            $updated,
            [regex]::Escape($entry.Key),
            $entry.Value,
            [System.Text.RegularExpressions.RegexOptions]::IgnoreCase
        )
    }
    return $updated
}

function Replace-InstanceIds {
    param(
        [AllowEmptyString()][string]$Text,
        [hashtable]$InstanceMap
    )

    $updated = Replace-KnownIds -Text $Text
    if ([string]::IsNullOrEmpty($updated)) { return $updated }

    foreach ($entry in $InstanceMap.GetEnumerator()) {
        $updated = [regex]::Replace(
            $updated,
            [regex]::Escape([string]$entry.Key),
            [string]$entry.Value,
            [System.Text.RegularExpressions.RegexOptions]::IgnoreCase
        )
    }
    return $updated
}

function Convert-JsonNode {
    param(
        [object]$Node,
        [object]$Fallback
    )

    if ($null -eq $Node) { return $Fallback }
    $text = $Node.ToString()
    if ([string]::IsNullOrWhiteSpace($text)) { return $Fallback }
    return ($text | ConvertFrom-Json -AsHashtable)
}

foreach ($commandName in @(
    "Get-PnPWeb",
    "Get-PnPApp",
    "Get-PnPPageComponent",
    "Get-PnPAvailablePageComponents",
    "Export-PnPPage",
    "Invoke-PnPSiteTemplate",
    "Set-PnPPageWebPart",
    "Set-PnPPage"
)) {
    if (-not (Get-Command $commandName -ErrorAction SilentlyContinue)) {
        throw "Required command '$commandName' is unavailable. Import PnP.PowerShell and connect to the target site first."
    }
}

$web = Get-PnPWeb
$siteUrl = [string]$web.Url
if ([string]::IsNullOrWhiteSpace($siteUrl)) {
    throw "No active PnP site connection was found."
}

$aequosInstalled = @(Get-PnPApp -Scope Tenant | Where-Object {
    $_.Title -eq "aequos - Modern Data Visualizer Web Parts" -and
    -not [string]::IsNullOrWhiteSpace([string]$_.InstalledVersion)
})
if ($aequosInstalled.Count -gt 0) {
    throw "Aequos is still installed on this site. Uninstall its site instance before converting pages to official PnP IDs. Nothing changed."
}

$officialPackages = @(Get-PnPApp -Scope $OfficialPackageScope | Where-Object {
    $_.Title -eq "PnP Modern Search - Search Web Parts - v4" -and
    $_.Deployed -eq $true -and
    [string]$_.AppCatalogVersion -eq $OfficialPackageVersion -and
    [string]$_.InstalledVersion -eq $OfficialPackageVersion
})
if ($officialPackages.Count -ne 1) {
    throw "Expected exactly one installed official PnP $OfficialPackageVersion package in the $OfficialPackageScope catalog; found $($officialPackages.Count). Nothing changed."
}

$outputPath = [System.IO.Path]::GetFullPath($OutputDirectory)
if (-not (Test-Path -LiteralPath $outputPath)) {
    New-Item -ItemType Directory -Path $outputPath | Out-Null
}
if (-not (Test-Path -LiteralPath $outputPath -PathType Container)) {
    throw "OutputDirectory is not a directory: $outputPath"
}

$beforeComponents = @(Get-PnPPageComponent -Page $PageName)
$changedComponents = @($beforeComponents | Where-Object {
    $idMap.Contains(([string]$_.WebPartId).ToLowerInvariant())
})

# Reimport regenerates instance IDs. Multiple instances of one type cannot
# be paired safely by enumeration order, so require a separately reviewed path.
$duplicates = @($changedComponents | Group-Object WebPartId | Where-Object Count -gt 1)
if ($duplicates.Count -gt 0) {
    throw "Multiple instances of the same PnP component type require manual review. Nothing changed."
}
$officialComponentsBefore = @($beforeComponents | Where-Object {
    $idMap.Values -contains ([string]$_.WebPartId).ToLowerInvariant()
})

if ($changedComponents.Count -eq 0) {
    if ($officialComponentsBefore.Count -gt 0) {
        [pscustomobject]@{
            SiteUrl = $siteUrl
            PageName = $PageName
            Status = "AlreadyOfficial"
            OfficialComponents = $officialComponentsBefore.Count
            ChangedComponents = 0
        }
        return
    }
    throw "No changed-ID PnP components were found on $PageName. Nothing changed."
}

if ($officialComponentsBefore.Count -gt 0) {
    throw "The page contains both changed-ID and official-ID PnP components. This ambiguous mixed state is not supported. Nothing changed."
}

$requiredOfficialIds = @($changedComponents | ForEach-Object {
    $idMap[([string]$_.WebPartId).ToLowerInvariant()]
} | Select-Object -Unique)
$available = @(Get-PnPAvailablePageComponents -Page $PageName)
$availableIds = @($available | ForEach-Object { ([string]$_.Id).Trim().Trim('{', '}').ToLowerInvariant() })
$missingOfficialIds = @($requiredOfficialIds | Where-Object { $availableIds -notcontains $_ })
if ($missingOfficialIds.Count -gt 0) {
    throw "Official PnP components are unavailable on this site: $($missingOfficialIds -join ', '). Install the official package before applying a cutover."
}

$stamp = (Get-Date -Format "yyyyMMdd-HHmmss-fff") + '-' + [guid]::NewGuid().ToString('N').Substring(0,8)
$baseName = [System.IO.Path]::GetFileNameWithoutExtension($PageName)
$backupPath = if ($SkipBackup) { $null } else { Join-Path $outputPath "$baseName-before-$stamp.pnp" }
$convertedPath = Join-Path $outputPath "$baseName-official-$stamp.pnp"
$eventLog = Join-Path $outputPath "$baseName-events-$stamp.jsonl"
Write-CutoverProgress 'Checked' "Site: $siteUrl; page: $PageName; components: $($changedComponents.Count); retain backup: $CreateBackup"

$exportPath = if ($SkipBackup) { Join-Path $outputPath "$baseName-working-$stamp.pnp" } else { $backupPath }
if ($SkipBackup) { Write-CutoverProgress 'BackupOff' 'No original export will be retained. Working export is temporary.' }
try {
    Export-PnPPage -Identity $PageName -Out $exportPath
    [xml]$document = Get-Content -LiteralPath $exportPath -Raw
} finally {
    # Only remove this run's uniquely named working export, never prior backups.
    if ($SkipBackup -and (Test-Path -LiteralPath $exportPath)) {
        Remove-Item -LiteralPath $exportPath -Force -WhatIf:$false -Confirm:$false
    }
}
$recoveryHint = if ($SkipBackup) { 'No backup was retained. Use an existing page version or rebuild the test page.' } else { "Review backup '$backupPath' and the recovery instructions before retrying." }
$pages = @($document.SelectNodes("//*[local-name()='ClientSidePage']"))
if ($pages.Count -ne 1) {
    throw "Expected one client-side page in the backup; found $($pages.Count)."
}

$page = $pages[0]
if ($page.GetAttribute("PageName") -ne $PageName) {
    throw "Backup page mismatch. Expected '$PageName'; found '$($page.GetAttribute('PageName'))'."
}
$page.SetAttribute("Overwrite", "true")
$page.SetAttribute("Publish", "false")

$records = [System.Collections.Generic.List[object]]::new()
$ordinalByOfficialId = @{}
$queryTemplatesChanged = 0
$controls = @($document.SelectNodes("//*[local-name()='CanvasControl' and @WebPartType='Custom']"))

# The provisioning importer can wrap layout-only controls as invalid web parts.
# Refuse these exports BEFORE any page write; do not strip layout information.
foreach ($layoutControl in $controls) {
    $layoutData = $layoutControl.GetAttribute('JsonControlData') | ConvertFrom-Json -AsHashtable
    if ($layoutData.controlType -ne 3 -or [string]::IsNullOrWhiteSpace([string]$layoutData.webPartId)) {
        throw 'Unsupported layout control in page export. Import stopped before page changes to prevent editor corruption. Use a reviewed layout-preserving migration path.'
    }
}

foreach ($control in $controls) {
    $changedId = $control.GetAttribute("ControlId").ToLowerInvariant()
    if (-not $idMap.Contains($changedId)) { continue }

    $officialId = $idMap[$changedId]
    $data = $control.GetAttribute("JsonControlData") | ConvertFrom-Json -AsHashtable
    if (([string]$data["webPartId"]).ToLowerInvariant() -ne $changedId) {
        throw "ControlId and JSON webPartId disagree for $changedId."
    }
    if ([string]::IsNullOrWhiteSpace([string]$data["id"])) {
        throw "Component $changedId has no instance ID."
    }

    $originalInstanceId = ([string]$data["id"]).ToLowerInvariant()
    $json = Replace-KnownIds -Text ($control.GetAttribute("JsonControlData"))
    $data = $json | ConvertFrom-Json -AsHashtable

    if ($changedId -eq "5fc529e8-d90d-46b1-998b-600f363f3e12") {
        $properties = $data["properties"]
        $paths = $data["dynamicDataPaths"]
        $hasQueryConnection = $null -ne $paths -and -not [string]::IsNullOrWhiteSpace([string]$paths["queryText"])
        $usesConnectedQuery = $properties["queryTextSource"] -eq 1
        $queryTemplate = [string]$properties["dataSourceProperties"]["queryTemplate"]

        if ($hasQueryConnection -and $usesConnectedQuery -and $queryTemplate -notmatch '(?i)\{searchTerms\}|\{inputQueryText\}') {
            $properties["dataSourceProperties"]["queryTemplate"] = ("{searchTerms} " + $queryTemplate).Trim()
            $queryTemplatesChanged++
        }
    }

    if (-not $ordinalByOfficialId.ContainsKey($officialId)) {
        $ordinalByOfficialId[$officialId] = 0
    }
    $ordinal = [int]$ordinalByOfficialId[$officialId]
    $ordinalByOfficialId[$officialId] = $ordinal + 1

    $json = $data | ConvertTo-Json -Depth 100 -Compress
    $control.SetAttribute("ControlId", $officialId)
    $control.SetAttribute("JsonControlData", $json)

    $records.Add([pscustomobject]@{
        Name = $componentNames[$changedId]
        ChangedId = $changedId
        OfficialId = $officialId
        OriginalInstanceId = $originalInstanceId
        Ordinal = $ordinal
    })
}

# Connections involving unrelated controls also need instance remapping.
# Refuse these pages before applying instead of silently breaking them.
$knownInstances = @($records.OriginalInstanceId)
foreach ($control in $controls) {
    $controlData = $control.GetAttribute('JsonControlData') | ConvertFrom-Json -AsHashtable
    $isConverted = $idMap.Values -contains $control.GetAttribute('ControlId').ToLowerInvariant()
    $dynamicText = (@{ paths = $controlData.dynamicDataPaths; values = $controlData.dynamicDataValues } | ConvertTo-Json -Depth 100)
    $references = [regex]::Matches($dynamicText, '(?i)WebPart\.[0-9a-f-]{36}\.([0-9a-f-]{36})')
    foreach ($reference in $references) {
        if (-not $isConverted -or $knownInstances -notcontains $reference.Groups[1].Value.ToLowerInvariant()) {
            throw "Connection involving an unrelated or missing web part requires manual review. Nothing changed."
        }
    }
}

if ($records.Count -ne $changedComponents.Count) {
    throw "Export/component mismatch. Inventory found $($changedComponents.Count), but the backup contains $($records.Count)."
}

$remainingChangedIds = @($idMap.Keys | Where-Object {
    $document.OuterXml -match [regex]::Escape($_)
})
if ($remainingChangedIds.Count -gt 0) {
    throw "Changed component IDs remain in the converted template: $($remainingChangedIds -join ', ')."
}

$document.Save($convertedPath)

$prepared = [pscustomobject]@{
    SiteUrl = $siteUrl
    PageName = $PageName
    Status = if ($Apply) { "PreparedForApply" } else { "PreparedOnly" }
    BackupFile = $backupPath
    BackupSkipped = [bool]$SkipBackup
    LogFile = $eventLog
    ConvertedFile = $convertedPath
    ConvertedComponents = $records.Count
    QueryTemplatesChanged = $queryTemplatesChanged
}
$prepared | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath (Join-Path $outputPath "$baseName-run-$stamp.json")
Write-CutoverProgress 'Prepared' "Converted template ready. SharePoint page unchanged. Log: $eventLog"

if (-not $Apply) {
    $prepared
    return
}

if (-not $PSCmdlet.ShouldProcess("$siteUrl/SitePages/$PageName", "Overwrite page with converted official-ID PnP components")) {
    $prepared
    return
}

Wait-CutoverStep "Ready to update $siteUrl/SitePages/$PageName. Publish after verification: $([bool]$Publish)."
Write-CutoverProgress 'Applying' 'Importing page and repairing connections as one operation.'
Invoke-PnPSiteTemplate -Path $convertedPath
Write-CutoverProgress 'Imported' 'Page imported; connection repair is next.'

$afterComponents = @(Get-PnPPageComponent -Page $PageName)
$instanceMap = @{}

foreach ($officialId in @($records.OfficialId | Select-Object -Unique)) {
    $expected = @($records | Where-Object { $_.OfficialId -eq $officialId } | Sort-Object Ordinal)
    $actual = @($afterComponents | Where-Object {
        ([string]$_.WebPartId).ToLowerInvariant() -eq $officialId
    })

    if ($actual.Count -ne $expected.Count) {
        throw "After import, expected $($expected.Count) component(s) with ID $officialId; found $($actual.Count). $recoveryHint"
    }

    for ($index = 0; $index -lt $expected.Count; $index++) {
        $instanceMap[$expected[$index].OriginalInstanceId] = ([string]$actual[$index].InstanceId).ToLowerInvariant()
    }
}

$connectionsRepaired = 0
foreach ($record in $records) {
    $newInstanceId = $instanceMap[$record.OriginalInstanceId]
    $part = Get-PnPPageComponent -Page $PageName -InstanceId $newInstanceId

    $currentPathsText = if ($null -eq $part.DynamicDataPaths) { '{}' } else { $part.DynamicDataPaths.ToString() }
    $currentValuesText = if ($null -eq $part.DynamicDataValues) { '{}' } else { $part.DynamicDataValues.ToString() }
    $updatedPathsText = Replace-InstanceIds -Text $currentPathsText -InstanceMap $instanceMap
    $updatedValuesText = Replace-InstanceIds -Text $currentValuesText -InstanceMap $instanceMap

    if ($updatedPathsText -eq $currentPathsText -and $updatedValuesText -eq $currentValuesText) {
        continue
    }

    $payload = [ordered]@{
        properties = $part.PropertiesJson | ConvertFrom-Json -AsHashtable
        serverProcessedContent = Convert-JsonNode -Node $part.ServerProcessedContent -Fallback @{
            htmlStrings = @{}
            searchablePlainTexts = @{}
            imageSources = @{}
            links = @{}
        }
        dynamicDataPaths = $updatedPathsText | ConvertFrom-Json -AsHashtable
        dynamicDataValues = $updatedValuesText | ConvertFrom-Json -AsHashtable
        dataVersion = $part.DataVersion.ToString()
    }

    Set-PnPPageWebPart `
        -Page $PageName `
        -Identity $newInstanceId `
        -PropertiesJson ($payload | ConvertTo-Json -Depth 100 -Compress)

    $connectionsRepaired++
}

Write-CutoverProgress 'ConnectionsRepaired' "Updated $connectionsRepaired component(s). Checking saved page."
$verifiedComponents = @(Get-PnPPageComponent -Page $PageName)
$verifiedOfficial = @($verifiedComponents | Where-Object {
    $idMap.Values -contains ([string]$_.WebPartId).ToLowerInvariant()
})
$verifiedChanged = @($verifiedComponents | Where-Object {
    $idMap.Contains(([string]$_.WebPartId).ToLowerInvariant())
})

if ($verifiedChanged.Count -gt 0 -or $verifiedOfficial.Count -ne $records.Count) {
    throw "Component-ID verification failed after cutover. $recoveryHint"
}

$forbiddenReferences = @($idMap.Keys) + @($instanceMap.Keys | Where-Object { $_ -ne $instanceMap[$_] })
foreach ($part in $verifiedOfficial) {
    $connectionText = [string]$part.DynamicDataPaths + [string]$part.DynamicDataValues
    $bad = @($forbiddenReferences | Where-Object {
        $connectionText -match [regex]::Escape($_)
    })
    if ($bad.Count -gt 0) {
        throw "Stale connection references remain in component $($part.InstanceId): $($bad -join ', '). $recoveryHint"
    }

    if (([string]$part.WebPartId).ToLowerInvariant() -eq "544c1372-42df-47c3-94d6-017428cd2baf") {
        $properties = $part.PropertiesJson | ConvertFrom-Json -AsHashtable
        $paths = Convert-JsonNode -Node $part.DynamicDataPaths -Fallback @{}
        $connectedQuery = $properties["queryTextSource"] -eq 1 -and -not [string]::IsNullOrWhiteSpace([string]$paths["queryText"])
        $queryTemplate = [string]$properties["dataSourceProperties"]["queryTemplate"]
        if ($connectedQuery -and $queryTemplate -notmatch '(?i)\{searchTerms\}|\{inputQueryText\}') {
            throw "Connected Search Results component $($part.InstanceId) has no query-text token after cutover. $recoveryHint"
        }
    }
}

Write-CutoverProgress 'Verified' 'Component IDs and saved connections passed checks. Inspect search behavior in SharePoint.'
if ($Publish) {
    Set-PnPPage -Identity $PageName -Publish -ErrorAction Stop | Out-Null
    Write-CutoverProgress 'Published' 'Page published.'
}
Write-CutoverProgress 'Complete' "Conversion complete. Published by this run: $([bool]$Publish)."

[pscustomobject]@{
    SiteUrl = $siteUrl
    PageName = $PageName
    Status = "ConvertedAndVerified"
    BackupFile = $backupPath
    BackupSkipped = [bool]$SkipBackup
    LogFile = $eventLog
    ConvertedFile = $convertedPath
    ConvertedComponents = $records.Count
    QueryTemplatesChanged = $queryTemplatesChanged
    ConnectionsRepaired = $connectionsRepaired
    Published = [bool]$Publish
}
