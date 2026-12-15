#Requires -Version 7.4
#Requires -Modules @{ ModuleName = 'PnP.PowerShell'; ModuleVersion = '3.2.0' }
<#
.SYNOPSIS
Previews or registers the 46 validated, enabled Assistant accounts in DEV.
.DESCRIPTION
Default is read-only. -Apply permits New-PnPUser for these existing directory
accounts only. No directory accounts, permissions, groups, profile items or
content types are created/edited. Disabled and other diagnostic statuses are
excluded. Live directory identity/type/enabled state are rechecked.
.EXAMPLE
.\Register-PulseAssistants.ps1
.EXAMPLE
.\Register-PulseAssistants.ps1 -Apply -Confirm
#>
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
param(
    [switch]$Apply,
    [string]$DetailsPath = 'Logs\AssistantReview_20261118_142347_27dcf250\AssistantDetails.csv',
    [string]$InputPath = 'Input\UserProfiles.txt',
    [string]$ConfigPath = 'Import-PulseUserProfiles.reviewed.json',
    [ValidateRange(1, 100)][int]$ExpectedReferences = 46
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$connection = $null
$runDirectory = $null
$summary = [ordered]@{
    Mode = if ($Apply -and -not $WhatIfPreference) { 'Apply' } else { 'Check' }
    Candidates = 0; Excluded = 0; AddSiteEntry = 0; AlreadyPresent = 0
    Blocked = 0; Registered = 0; NotApplied = 0; FailedOrUncertain = 0; Completed = $false
}
$registeredReferences = [Collections.Generic.HashSet[int]]::new()

function Resolve-RegistrationPath([string]$Path) {
    if (-not [IO.Path]::IsPathRooted($Path)) { $Path = Join-Path $PSScriptRoot $Path }
    return [IO.Path]::GetFullPath($Path)
}

function Read-LiveAssistant($Candidate, $Connection) {
    $url = 'users/{0}?$select=id,mail,userPrincipalName,accountEnabled,userType' -f $Candidate.DirectoryUserId
    $account = Invoke-PnPGraphMethod -Method Get -Url $url -Raw -Connection $Connection -ErrorAction Stop |
        ConvertFrom-Json -ErrorAction Stop
    foreach ($propertyName in @('id', 'mail', 'userPrincipalName', 'accountEnabled', 'userType')) {
        if (-not $account.PSObject.Properties[$propertyName]) { throw 'Incomplete directory response.' }
    }
    if ([string]$account.id -ine $Candidate.DirectoryUserId -or
        [string]$account.userPrincipalName -ine $Candidate.DirectoryUPN -or
        ([string]$account.mail).Trim() -ine $Candidate.SourceAssistantEmail -or
        $account.accountEnabled -isnot [bool] -or -not $account.accountEnabled -or
        [string]$account.userType -ine 'Member') {
        throw 'The directory identity, email, type or enabled state requires review.'
    }
    return $account
}

function Get-AssistantSiteState($Candidate, [object[]]$Users) {
    $claim = 'i:0#.f|membership|' + $Candidate.DirectoryUPN
    $emailMatches = @($Users | Where-Object { ([string]$_.Email).Trim() -ieq $Candidate.SourceAssistantEmail })
    $claimMatches = @($Users | Where-Object { [string]$_.LoginName -ieq $claim })
    if ($emailMatches.Count -gt 1 -or $claimMatches.Count -gt 1) { return 'Blocked' }
    if ($emailMatches.Count -eq 1 -and $claimMatches.Count -eq 1 -and
        [int]$emailMatches[0].Id -eq [int]$claimMatches[0].Id) { return 'AlreadyPresent' }
    if ($emailMatches.Count -or $claimMatches.Count) { return 'Blocked' }
    return 'AddSiteEntry'
}

function Write-RegistrationAction([int]$Reference, [int]$SiteUserId, [string]$Status) {
    [pscustomobject]@{
        Timestamp = [DateTimeOffset]::Now.ToString('o')
        Reference = $Reference; SiteUserId = $SiteUserId; Status = $Status
    } | Export-Csv -LiteralPath (Join-Path $runDirectory 'Actions.csv') -Append -NoTypeInformation -Encoding utf8 -WhatIf:$false -Confirm:$false
}

try {
    $DetailsPath = Resolve-RegistrationPath $DetailsPath
    $InputPath = Resolve-RegistrationPath $InputPath
    $ConfigPath = Resolve-RegistrationPath $ConfigPath
    $diagnosticSummaryPath = Join-Path (Split-Path $DetailsPath -Parent) 'Summary.json'
    foreach ($path in @($DetailsPath, $InputPath, $ConfigPath, $diagnosticSummaryPath)) {
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "Required file not found: $path" }
    }
    $config = Get-Content -LiteralPath $ConfigPath -Raw | ConvertFrom-Json
    if (([string]$config.SiteUrl).TrimEnd('/') -ine 'https://example.sharepoint.com/sites/sample-3a2e0281' -or
        [guid]$config.ListId -ne [guid]'439e7f0c-c8d9-437d-837f-74e49a5ebd7b') {
        throw 'Registration is restricted to the reviewed DEV destination.'
    }
    $diagnostic = Get-Content -LiteralPath $diagnosticSummaryPath -Raw | ConvertFrom-Json
    if ($diagnostic.DiagnosticVersion -ne 2 -or $diagnostic.ReadOnly -ne $true -or
        ([string]$diagnostic.SiteUrl).TrimEnd('/') -ine ([string]$config.SiteUrl).TrimEnd('/')) {
        throw 'Use the corrected v2 Assistant diagnostic for this exact site.'
    }
    $sourceHash = (Get-FileHash -LiteralPath $InputPath -Algorithm SHA256).Hash
    $detailsHash = (Get-FileHash -LiteralPath $DetailsPath -Algorithm SHA256).Hash
    if ($sourceHash -cne [string]$diagnostic.InputSHA256) { throw 'The export has changed since the diagnostic. Recheck it first.' }
    $details = @(Import-Csv -LiteralPath $DetailsPath)
    $candidates = @($details | Where-Object Status -eq 'EnabledAccountMissingFromSite')
    if ($candidates.Count -ne $ExpectedReferences) { throw "Expected exactly $ExpectedReferences enabled references in this reviewed report; found $($candidates.Count). No connection was made." }
    $summary.Candidates = $candidates.Count
    $summary.Excluded = $details.Count - $candidates.Count
    $seenEmails = @{}; $seenIds = @{}; $seenUPNs = @{}; $seenReferences = @{}
    $rowsToVerify = @{}
    foreach ($candidate in $candidates) {
        $id = [guid]::Empty; $reference = 0
        if (-not [guid]::TryParse([string]$candidate.DirectoryUserId, [ref]$id) -or $id -eq [guid]::Empty -or
            -not [int]::TryParse([string]$candidate.Reference, [ref]$reference) -or $reference -lt 1 -or
            $candidate.AccountEnabled -ine 'True' -or $candidate.DirectoryUserType -ine 'Member' -or
            [string]::IsNullOrWhiteSpace($candidate.DirectoryUPN) -or
            [string]::IsNullOrWhiteSpace($candidate.SourceAssistantEmail) -or
            $candidate.DirectoryMail -ine $candidate.SourceAssistantEmail) { throw 'A candidate is not a validated enabled Member identity.' }
        if ($seenEmails.ContainsKey($candidate.SourceAssistantEmail) -or $seenIds.ContainsKey($candidate.DirectoryUserId) -or
            $seenUPNs.ContainsKey($candidate.DirectoryUPN) -or $seenReferences.ContainsKey($candidate.Reference)) {
            throw 'Duplicate identity, email, UPN or reference in the candidate report.'
        }
        $seenEmails[$candidate.SourceAssistantEmail] = $true; $seenIds[$candidate.DirectoryUserId] = $true
        $seenUPNs[$candidate.DirectoryUPN] = $true; $seenReferences[$candidate.Reference] = $true
        foreach ($rowText in ([string]$candidate.SourceRows).Split(';')) {
            $rowNumber = 0
            if (-not [int]::TryParse($rowText, [ref]$rowNumber) -or $rowNumber -lt 2 -or $rowsToVerify.ContainsKey($rowNumber)) {
                throw 'An invalid or duplicate source row appears in the candidate report.'
            }
            $rowsToVerify[$rowNumber] = $candidate.SourceAssistantEmail
        }
    }
    # Bind every candidate back to the unchanged source; CSV fields alone are not authority.
    $reader = [IO.StreamReader]::new($InputPath, [Text.UTF8Encoding]::new($false, $true), $true)
    $foundRows = 0
    try {
        $headers = $reader.ReadLine().Split([char]9)
        if ($headers.Count -ne 19 -or $headers[17] -cne 'Assistant') { throw 'Unexpected source structure.' }
        $lineNumber = 1
        while ($null -ne ($line = $reader.ReadLine())) {
            $lineNumber++
            if (-not $rowsToVerify.ContainsKey($lineNumber)) { continue }
            $cells = $line.Split([char]9)
            if ($cells.Count -ne 19 -or $cells[17].Trim() -ine $rowsToVerify[$lineNumber]) {
                throw 'A candidate does not match the Assistant at its source row.'
            }
            $foundRows++
        }
    }
    finally { $reader.Dispose() }
    if ($foundRows -ne $rowsToVerify.Count) { throw 'Some candidate source rows are missing.' }

    $runDirectory = Join-Path $PSScriptRoot ('Logs\AssistantRegistration_{0}_{1}' -f
        (Get-Date -Format 'yyyyMMdd_HHmmss'), [guid]::NewGuid().ToString('N').Substring(0, 8))
    New-Item -ItemType Directory -Path $runDirectory -WhatIf:$false -Confirm:$false | Out-Null
    Write-Host "Mode: $($summary.Mode). Scope: $($summary.Candidates) enabled Member accounts; $($summary.Excluded) other references excluded." -ForegroundColor Cyan
    $connection = Connect-PnPOnline -Url $config.SiteUrl -Interactive -ClientId $config.ClientId -ReturnConnection
    $list = Get-PnPList -Identity $config.ListId -Includes RootFolder -Connection $connection
    if ($list.Title -cne $config.ExpectedListTitle -or
        $list.RootFolder.ServerRelativeUrl.TrimEnd('/') -ine $config.ExpectedListPath.TrimEnd('/')) {
        throw 'The DEV list identity does not match the reviewed configuration.'
    }
    $users = @(Get-PnPUser -Connection $connection)
    $plan = [Collections.Generic.List[object]]::new()
    foreach ($candidate in $candidates) {
        $status = 'Blocked'
        try {
            Read-LiveAssistant $candidate $connection | Out-Null
            $status = Get-AssistantSiteState $candidate $users
        }
        catch { $status = 'Blocked' }
        $summary[$status]++
        $plan.Add([pscustomobject]@{
            Reference = [int]$candidate.Reference; SourceRows = $candidate.SourceRows
            SourceAssistantEmail = $candidate.SourceAssistantEmail
            DirectoryUserId = $candidate.DirectoryUserId; DirectoryUPN = $candidate.DirectoryUPN
            Status = $status; Candidate = $candidate
        })
        if ($plan.Count % 10 -eq 0) { Write-Host "Validated $($plan.Count) of $($candidates.Count) candidate accounts." -ForegroundColor DarkGray }
    }
    $plan | Select-Object Reference, SourceRows, SourceAssistantEmail, DirectoryUserId, DirectoryUPN, Status |
        Export-Csv -LiteralPath (Join-Path $runDirectory 'Plan.csv') -NoTypeInformation -Encoding utf8 -WhatIf:$false -Confirm:$false
    $summary.NotApplied = $summary.AddSiteEntry
    if (-not $Apply -or $WhatIfPreference) {
        $summary.Completed = $true
        Write-Host 'Preview complete. No SharePoint changes made.' -ForegroundColor Green
    }
    else {
        if ($summary.Blocked) { throw 'Registration blocked by live identity/site conflicts. No site-user writes attempted.' }
        if ((Get-FileHash -LiteralPath $InputPath).Hash -cne $sourceHash -or
            (Get-FileHash -LiteralPath $DetailsPath).Hash -cne $detailsHash) {
            throw 'The export or diagnostic details changed during validation. No site-user writes attempted.'
        }
        # Refresh the site inventory before the first write. Never change permissions.
        $users = @(Get-PnPUser -Connection $connection)
        foreach ($entry in $plan) {
            if ((Get-AssistantSiteState $entry.Candidate $users) -ne $entry.Status) {
                throw 'Site identity state changed after preview. No site-user writes attempted; run the command again.'
            }
        }
        foreach ($entry in @($plan | Where-Object Status -eq 'AddSiteEntry')) {
            if (-not $PSCmdlet.ShouldProcess("DEV site user list, Assistant reference $($entry.Reference) (see Plan.csv)", 'Register existing enabled directory account')) {
                Write-RegistrationAction $entry.Reference 0 'NotApplied'
                continue
            }
            $siteUserId = 0
            try {
                Read-LiveAssistant $entry.Candidate $connection | Out-Null
                Write-RegistrationAction $entry.Reference 0 'WriteAttempt'
                # Ensure an existing identity in the site User Information List only.
                # No membership/role assignment, directory creation or profile setter.
                $saved = New-PnPUser -LoginName $entry.DirectoryUPN -Connection $connection -ErrorAction Stop
                $siteUserId = [int]$saved.Id
                if ($siteUserId -lt 1) { throw 'No site user ID returned.' }
                $verified = Get-PnPUser -Identity $siteUserId -Connection $connection -ErrorAction Stop
                if (([string]$verified.Email).Trim() -ine $entry.SourceAssistantEmail -or
                    [string]$verified.LoginName -ine ('i:0#.f|membership|' + $entry.DirectoryUPN)) {
                    throw 'Saved site-user email/login verification failed.'
                }
                $summary.Registered++
                $summary.NotApplied--
                [void]$registeredReferences.Add($entry.Reference)
                Write-RegistrationAction $entry.Reference $siteUserId 'RegisteredAndVerified'
            }
            catch {
                $summary.FailedOrUncertain++
                Write-RegistrationAction $entry.Reference $siteUserId 'FailedOrUncertain'
                throw 'Registration stopped on identity, write or verification failure. Earlier site entries remain; inspect Actions.csv and the site before retrying.'
            }
        }
        # Ensure the importer will find exactly one email/login match afterward.
        $users = @(Get-PnPUser -Connection $connection)
        foreach ($entry in $plan) {
            if (($entry.Status -eq 'AlreadyPresent' -or $registeredReferences.Contains($entry.Reference)) -and
                (Get-AssistantSiteState $entry.Candidate $users) -ne 'AlreadyPresent') {
                $summary.FailedOrUncertain++
                throw 'Final unique site-email verification failed. Earlier site entries remain; inspect before retrying.'
            }
        }
        $summary.Completed = $true
        Write-Host 'Site-user registration finished. No profiles, permissions, groups, directory accounts or content types were edited.' -ForegroundColor Green
    }
}
finally {
    if ($null -ne $runDirectory) {
        $summary | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $runDirectory 'Summary.json') -Encoding utf8 -WhatIf:$false -Confirm:$false
        [pscustomobject]$summary | Format-List
        Write-Host "Reports: $runDirectory"
    }
    $connection = $null
}
