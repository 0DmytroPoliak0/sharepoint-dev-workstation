#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'PnP.PowerShell'; ModuleVersion = '3.2.0' }
<#
.SYNOPSIS
Read-only diagnosis of Assistant references blocked by the profile Check.
.DESCRIPTION
Reads the supplied Check report, original TSV, site users and exact Entra
mail/UPN matches. Writes reports beside this script. Does not ensure users,
grant permissions, create accounts or change SharePoint profiles/settings.
Uses the existing app without specifying additional authentication scopes.
Do not approve a new permissions/consent request if one is displayed.
Diagnostic version 2 reads PnP AdditionalProperties and distinguishes an
unreturned userType from an explicit Guest value. All cloud requests are reads.
.EXAMPLE
.\Test-PulseAssistants.ps1
#>
[CmdletBinding()]
param(
    [string]$InputPath = 'Input\UserProfiles.txt',
    [string]$ComparisonPath = 'Logs\Import-PulseUserProfiles_20261105_180159_f551a58c\Comparison.csv',
    [string]$ConfigPath = 'Import-PulseUserProfiles.reviewed.json'
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$connection = $null

function Resolve-PackagePath([string]$Path) {
    if (-not [IO.Path]::IsPathRooted($Path)) { $Path = Join-Path $PSScriptRoot $Path }
    return [IO.Path]::GetFullPath($Path)
}

function Get-DirectoryProperty($Account, [string]$Name) {
    if ($null -eq $Account) { return $null }
    $value = $null
    $property = $Account.PSObject.Properties[$Name]
    if ($null -ne $property) { $value = $property.Value }
    if ($null -eq $value) {
        $additionalProperty = $Account.PSObject.Properties['AdditionalProperties']
        if ($null -ne $additionalProperty -and $additionalProperty.Value -is [Collections.IDictionary]) {
            $additional = $additionalProperty.Value
            foreach ($key in $additional.Keys) {
                if ([string]::Equals([string]$key, $Name, [StringComparison]::OrdinalIgnoreCase)) {
                    $value = $additional[$key]
                    break
                }
            }
        }
    }
    # PnP additional properties can contain System.Text.Json values.
    if ($value -is [Text.Json.JsonElement]) {
        switch ($value.ValueKind.ToString()) {
            'String' { return $value.GetString() }
            'True' { return $true }
            'False' { return $false }
            default { return $null }
        }
    }
    return $value
}

function Get-AccountState($Account) {
    $enabled = Get-DirectoryProperty $Account 'accountEnabled'
    if ($null -eq $enabled) { return 'EnabledStateNotReturned' }
    if ($enabled -isnot [bool]) { return 'EnabledStateNotReturned' }
    if (-not $enabled) { return 'DisabledDirectoryAccount' }
    $userType = [string](Get-DirectoryProperty $Account 'userType')
    if ([string]::IsNullOrWhiteSpace($userType)) { return 'AccountTypeNotReturned' }
    if ($userType -ieq 'Guest') { return 'GuestAccountNeedsReview' }
    if ($userType -ine 'Member') { return 'AccountTypeNeedsReview' }
    return 'EnabledMember'
}

$InputPath = Resolve-PackagePath $InputPath
$ComparisonPath = Resolve-PackagePath $ComparisonPath
$ConfigPath = Resolve-PackagePath $ConfigPath
foreach ($path in @($InputPath, $ComparisonPath, $ConfigPath)) {
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        throw "Required diagnostic file not found: $path"
    }
}
$config = Get-Content -LiteralPath $ConfigPath -Raw | ConvertFrom-Json
if (([string]$config.SiteUrl).TrimEnd('/') -ine 'https://example.sharepoint.com/sites/sample-3a2e0281' -or
    [guid]$config.ListId -ne [guid]'439e7f0c-c8d9-437d-837f-74e49a5ebd7b') {
    throw 'This diagnostic is restricted to the reviewed DEV UserProfiles destination.'
}
$appId = [guid]::Empty
if (-not [guid]::TryParse([string]$config.ClientId, [ref]$appId) -or $appId -eq [guid]::Empty) {
    throw 'The reviewed config requires the existing approved app ClientId.'
}
foreach ($commandName in @('Get-PnPEntraIDUser', 'Invoke-PnPGraphMethod')) {
    if (-not (Get-Command -Name $commandName -ErrorAction SilentlyContinue)) {
        throw "This installed PnP version does not expose $commandName. No connection was made; report this message before changing modules."
    }
}
if ((Get-Item -LiteralPath $InputPath).LastWriteTimeUtc -gt (Get-Item -LiteralPath $ComparisonPath).LastWriteTimeUtc) {
    throw 'The source file is newer than the Check report. Run Check with this source again before diagnosing its row numbers.'
}
$sourceHash = (Get-FileHash -LiteralPath $InputPath -Algorithm SHA256).Hash
$comparisonHash = (Get-FileHash -LiteralPath $ComparisonPath -Algorithm SHA256).Hash
$comparison = @(Import-Csv -LiteralPath $ComparisonPath)
if ($comparison.Count -eq 0) { throw 'The comparison report is empty.' }
foreach ($column in @('Row', 'Status', 'Issues')) {
    if (-not $comparison[0].PSObject.Properties[$column]) { throw "Comparison report is missing column: $column" }
}
$blocked = @($comparison | Where-Object {
    $_.Status -eq 'Blocked' -and $_.Issues -match '(^|;)Assistant:AssistantNotInSiteOrAmbiguous(;|$)'
})
if ($blocked.Count -eq 0) {
    Write-Host 'This report contains no Assistant resolution blockers. No connection was made.'
    return
}
$requested = [Collections.Generic.HashSet[int]]::new()
foreach ($entry in $blocked) {
    $rowNumber = 0
    if (-not [int]::TryParse([string]$entry.Row, [ref]$rowNumber) -or $rowNumber -lt 2 -or -not $requested.Add($rowNumber)) {
        throw 'The Assistant blocker report contains an invalid or duplicate source row number.'
    }
}
$expectedHeaders = @('SID', 'Name', 'Email', 'Login', 'DistinguishedName', 'JobTitleHR',
    'JobTitleOverride', 'DepartmentHR', 'DepartmentOverride', 'ReportsToHR',
    'ReportsToOverride', 'Company', 'WorkPhone', 'Mobile', 'Fax', 'Pager',
    'WorkSite', 'Assistant', 'ProfilePictureUrl')
$references = @{}
$found = [Collections.Generic.HashSet[int]]::new()
$reader = [IO.StreamReader]::new($InputPath, [Text.UTF8Encoding]::new($false, $true), $true)
try {
    if ($reader.ReadLine() -cne ($expectedHeaders -join "`t")) { throw 'Unexpected source header; the original 19-column export is required.' }
    $lineNumber = 1
    while ($null -ne ($line = $reader.ReadLine())) {
        $lineNumber++
        if ([string]::IsNullOrWhiteSpace($line)) { continue }
        $cells = $line.Split([char]9)
        if ($cells.Count -ne 19) { throw "Malformed source TSV at physical line $lineNumber." }
        if (-not $requested.Contains($lineNumber)) { continue }
        $email = $cells[17].Trim()
        if (-not $email) { throw "The Assistant at blocked source row $lineNumber is now blank. Recheck the source/report pairing." }
        if (-not $references.ContainsKey($email)) { $references[$email] = [Collections.Generic.List[int]]::new() }
        $references[$email].Add($lineNumber)
        [void]$found.Add($lineNumber)
    }
}
finally { $reader.Dispose() }
if ($found.Count -ne $requested.Count) { throw 'Some blocked source rows are missing. Recheck the source/report pairing.' }

$reportRoot = Join-Path $PSScriptRoot ('Logs\AssistantReview_{0}_{1}' -f
    (Get-Date -Format 'yyyyMMdd_HHmmss'), [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Path $reportRoot -ErrorAction Stop | Out-Null
$results = [Collections.Generic.List[object]]::new()
$directoryUnavailable = ''
try {
    Write-Host "READ-ONLY Assistant diagnostic v2: $($blocked.Count) blocked profiles / $($references.Count) distinct references." -ForegroundColor Cyan
    $connection = Connect-PnPOnline -Url $config.SiteUrl -Interactive -ClientId $config.ClientId -ReturnConnection
    $list = Get-PnPList -Identity $config.ListId -Includes RootFolder -Connection $connection
    if ($list.Title -cne $config.ExpectedListTitle -or
        $list.RootFolder.ServerRelativeUrl.TrimEnd('/') -ine $config.ExpectedListPath.TrimEnd('/')) {
        throw 'The DEV list identity does not match the reviewed config.'
    }
    $siteUsers = @{}
    foreach ($user in @(Get-PnPUser -Connection $connection)) {
        $email = ([string]$user.Email).Trim()
        if (-not $email) { continue }
        if (-not $siteUsers.ContainsKey($email)) { $siteUsers[$email] = @{} }
        $siteUsers[$email][[string]$user.Id] = $user
    }
    $referenceNumber = 0
    foreach ($email in @($references.Keys | Sort-Object)) {
        $referenceNumber++
        $siteCount = if ($siteUsers.ContainsKey($email)) { $siteUsers[$email].Count } else { 0 }
        $result = [ordered]@{
            Reference = $referenceNumber
            SourceRows = ($references[$email] -join ';')
            ProfileCount = $references[$email].Count
            SourceAssistantEmail = $email
            SiteEmailMatchCount = $siteCount
            DirectoryMatchCount = ''
            DirectoryUserId = ''
            DirectoryUPN = ''
            DirectoryMail = ''
            DirectoryUserType = ''
            AccountEnabled = ''
            Status = ''
        }
        if ($siteCount -eq 1) { $result.Status = 'NowResolvableInSite' }
        elseif ($siteCount -gt 1) { $result.Status = 'AmbiguousSiteEmail' }
        elseif ($directoryUnavailable) { $result.Status = $directoryUnavailable }
        else {
            try {
                $address = [Net.Mail.MailAddress]::new($email)
                if ($address.Address -ine $email) { throw 'InvalidEmail' }
            }
            catch {
                $result.Status = 'SourceEmailNeedsReview'
            }
            if (-not $result.Status) {
                try {
                    $literal = $email.Replace("'", "''")
                    # Exact email/UPN only. No inferred names, aliases or wildcard matches.
                    $matches = @(Get-PnPEntraIDUser -Filter "mail eq '$literal' or userPrincipalName eq '$literal'" `
                        -Select @('id', 'mail', 'userPrincipalName', 'accountEnabled', 'userType') -Connection $connection -ErrorAction Stop)
                    $result.DirectoryMatchCount = $matches.Count
                    if ($matches.Count -eq 0) { $result.Status = 'NoExactMailOrUpnMatch' }
                    elseif ($matches.Count -gt 1) { $result.Status = 'AmbiguousDirectoryMatch' }
                    else {
                        $account = $matches[0]
                        if ([string]::IsNullOrWhiteSpace([string](Get-DirectoryProperty $account 'userType'))) {
                            # If this module omitted the selected additional property,
                            # retrieve the same exact ID as raw JSON; never infer Member.
                            $accountId = [guid]::Empty
                            if (-not [guid]::TryParse([string]$account.Id, [ref]$accountId) -or $accountId -eq [guid]::Empty) {
                                throw 'IncompleteDirectoryResponse'
                            }
                            $url = 'users/{0}?$select=id,mail,userPrincipalName,accountEnabled,userType' -f $accountId.ToString('D')
                            $account = Invoke-PnPGraphMethod -Method Get -Url $url -Raw -Connection $connection -ErrorAction Stop |
                                ConvertFrom-Json -ErrorAction Stop
                            if (-not $account.PSObject.Properties['id'] -or [string]$account.id -ine $accountId.ToString('D')) {
                                throw 'UnexpectedDirectoryResponse'
                            }
                        }
                        $result.DirectoryUserId = [string]$account.Id
                        $result.DirectoryUPN = [string]$account.UserPrincipalName
                        $result.DirectoryMail = [string]$account.Mail
                        $result.AccountEnabled = Get-DirectoryProperty $account 'accountEnabled'
                        $result.DirectoryUserType = [string](Get-DirectoryProperty $account 'userType')
                        $state = Get-AccountState $account
                        if ($state -ne 'EnabledMember') { $result.Status = $state }
                        elseif ([string]::IsNullOrWhiteSpace([string]$account.Id) -or
                            [string]::IsNullOrWhiteSpace([string]$account.UserPrincipalName)) { $result.Status = 'IncompleteDirectoryResponse' }
                        elseif (([string]$account.Mail).Trim() -ine $email) { $result.Status = 'DirectoryMailDiffersFromExport' }
                        else { $result.Status = 'EnabledAccountMissingFromSite' }
                    }
                }
                catch {
                    # Never turn a failed/unauthorized query into a "not found" claim.
                    $directoryUnavailable = if ($_.Exception.Message -match
                        '(?i)403|401|Authorization_RequestDenied|insufficient|consent|scope|access.*denied|unauthorized|AADSTS') {
                        'DirectoryAccessUnavailable'
                    } else { 'DirectoryQueryUnavailable' }
                    $result.Status = $directoryUnavailable
                    Write-Warning 'Directory lookup is unavailable. Remaining references will be marked unverified; no permissions are changed and no missing-account conclusion is made.'
                }
            }
        }
        $results.Add([pscustomobject]$result)
        Write-Host "Reviewed Assistant reference $referenceNumber of $($references.Count)." -ForegroundColor DarkGray
    }
    if ((Get-FileHash -LiteralPath $InputPath -Algorithm SHA256).Hash -cne $sourceHash -or
        (Get-FileHash -LiteralPath $ComparisonPath -Algorithm SHA256).Hash -cne $comparisonHash) {
        throw 'The source or Check report changed during the diagnostic. No cloud writes occurred; rerun with stable files.'
    }
    $results.ToArray() | Export-Csv -LiteralPath (Join-Path $reportRoot 'AssistantDetails.csv') -NoTypeInformation -Encoding utf8
    $statusCounts = @($results | Group-Object Status | ForEach-Object {
        [pscustomobject]@{
            Status = $_.Name
            References = $_.Count
            Profiles = ($_.Group | Measure-Object ProfileCount -Sum).Sum
        }
    })
    $statusCounts | Export-Csv -LiteralPath (Join-Path $reportRoot 'StatusCounts.csv') -NoTypeInformation -Encoding utf8
    [ordered]@{
        DiagnosticVersion = 2
        ReadOnly = $true
        SiteUrl = $config.SiteUrl
        BlockedProfiles = $blocked.Count
        DistinctReferences = $references.Count
        DirectoryLookupUnavailable = [bool]$directoryUnavailable
        InputSHA256 = $sourceHash
        ComparisonSHA256 = $comparisonHash
        StatusCounts = $statusCounts
    } | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $reportRoot 'Summary.json') -Encoding utf8
    Write-Host 'Assistant diagnostic complete. No SharePoint/directory changes made.' -ForegroundColor Green
    $statusCounts | Format-Table -AutoSize
    Write-Host "Reports: $reportRoot"
    Write-Host 'Share the status table. AssistantDetails.csv contains work identifiers for authorized review; no additions or profile changes have been performed.'
}
finally {
    $connection = $null
}
