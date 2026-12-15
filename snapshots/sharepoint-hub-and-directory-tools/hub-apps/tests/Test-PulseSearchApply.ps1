#Requires -Version 7.4
<# Offline checks for the search Plan/Apply workflow. CSOM calls use an in-memory server
   and client cache. No PnP module is imported and no tenant connection is made. #>
[CmdletBinding()]
param(
    [string]$InstallerDirectory = (Join-Path (Split-Path -Parent $PSScriptRoot) 'PulseHubApps'),
    [string]$OutputDirectory = (Join-Path $PSScriptRoot 'TestResults')
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

class PulseSearchTestContext : System.IDisposable {
    [string]$Url
    [hashtable]$State
    [bool]$Disposed
    PulseSearchTestContext([string]$url, [hashtable]$state) { $this.Url=$url; $this.State=$state }
    [void]ExecuteQuery() {
        if ($this.State.WritePending) {
            $this.State.WritePending = $false
            $this.State.WriteCalls.Add($this.Url)
            if ($this.State.DenyWrite) { throw 'Property bag write denied by NoScript policy.' }
            if (-not $this.State.DropWrite) {
                $this.State.RemoteBag['SRCH_SB_SET_SITE'] = $this.State.Cache['SRCH_SB_SET_SITE']
            }
            if ($this.State.ThrowAfterWrite) { throw 'Simulated lost response after write.' }
        } elseif ($this.State.RefreshPending) {
            $this.State.RefreshPending = $false
            $this.State.RefreshCount++
            if ($this.State.RefreshCount -eq 2) {
                if ($this.State.ChangeBeforeApply) {
                    $this.State.RemoteBag['SRCH_SB_SET_SITE'] = '{"Inherit":false,"ResultsPageAddress":"/some-other-page.aspx","ShowNavigation":false}'
                }
                if ($this.State.LeaveBeforeApply) { $this.State.MemberHubId = [guid]::Empty }
                if ($this.State.ReplaceBeforeApply) { $this.State.SiteId = [guid]::NewGuid() }
            }
            $this.State.Cache.Clear()
            foreach ($key in $this.State.RemoteBag.Keys) { $this.State.Cache[$key] = $this.State.RemoteBag[$key] }
        }
    }
    [void]Dispose() { $this.Disposed = $true }
}

$module = Import-Module (Join-Path $InstallerDirectory 'PulseHubApps.psm1') -Force -PassThru
$testRoot = Join-Path $OutputDirectory ('SearchApply-' + [guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path $testRoot
$cases = [System.Collections.Generic.List[object]]::new()
$script:Fixture = $null
$desiredUrl = 'https://example.sharepoint.com/sites/sample-522bdc7d/SitePages/Results.aspx'
$testSite = 'https://example.sharepoint.com/sites/sample-e4263878'

function New-Fixture {
    $state = @{
        Hub = 'https://example.sharepoint.com/sites/sample-6a32ecd0'
        HubId = [guid]'11111111-1111-1111-1111-111111111111'
        Site = $testSite
        SiteId = [guid]'33333333-3333-3333-3333-333333333333'
        MemberHubId = [guid]'11111111-1111-1111-1111-111111111111'
        Others = @{}
        Members = @($testSite)
        HubRegistered = $true
        ManageWeb = $true
        WrongWebUrl = $false
        RemoteBag = @{ SRCH_ENH_FTR_URL_SITE='https://example.sharepoint.com/sites/sample-3df4ee7d'; Sentinel='keep unchanged' }
        Cache = @{}
        WritePending = $false
        RefreshPending = $false
        RefreshCount = 0
        DenyWrite = $false
        DropWrite = $false
        ThrowAfterWrite = $false
        ChangeBeforeApply = $false
        LeaveBeforeApply = $false
        ReplaceBeforeApply = $false
        WriteCalls = [System.Collections.Generic.List[string]]::new()
        ConnectCalls = [System.Collections.Generic.List[string]]::new()
        UnexpectedCalls = [System.Collections.Generic.List[string]]::new()
        Contexts = [System.Collections.Generic.List[object]]::new()
    }
    $state.Cache | Add-Member -NotePropertyName State -NotePropertyValue $state
    $state.Cache | Add-Member -MemberType ScriptProperty -Name FieldValues -Value { $this }
    $state.Cache | Add-Member -MemberType ScriptMethod -Name RefreshLoad -Value { $this.State.RefreshPending = $true }
    return $state
}

$mocks = New-Module -Name PulseSearchApplyTestMocks -ScriptBlock {
    $script:Fixture = $null
    function Get-State { param($Url) if ($script:Fixture.Others.ContainsKey($Url)) { return $script:Fixture.Others[$Url] }; return $script:Fixture }
    function Get-PnPHubSite { [CmdletBinding()]param($Identity,$Connection) [pscustomobject]@{SiteUrl=$script:Fixture.Hub; ID=$script:Fixture.HubId; SiteId=$script:Fixture.HubId} }
    function Get-PnPHubSiteChild { [CmdletBinding()]param($Identity,$Connection) $script:Fixture.Members }
    function Connect-PnPOnline {
        [CmdletBinding()]param($Url,$ClientId,[switch]$Interactive,[switch]$ReturnConnection,[switch]$ValidateConnection,[switch]$ForceAuthentication)
        $script:Fixture.ConnectCalls.Add($Url)
        $context = [PulseSearchTestContext]::new($Url, (Get-State $Url))
        $script:Fixture.Contexts.Add($context)
        [pscustomobject]@{ Url=$Url; Context=$context }
    }
    function Get-PnPSite {
        [CmdletBinding()]param($Includes,$Connection)
        $isHub = $Connection.Url -eq $script:Fixture.Hub
        [pscustomobject]@{
            Url = $Connection.Url
            Id = if ($isHub) { $script:Fixture.HubId } else { $Connection.Context.State.SiteId }
            HubSiteId = $Connection.Context.State.MemberHubId
            IsHubSite = $isHub -and $script:Fixture.HubRegistered
        }
    }
    function Get-PnPWeb {
        [CmdletBinding()]param($Includes,$Connection)
        $permissions = [pscustomobject]@{ State=$Connection.Context.State }
        $permissions | Add-Member -MemberType ScriptMethod -Name Has -Value { param($Name) $this.State.ManageWeb }
        $web = [pscustomobject]@{
            Url = if ($script:Fixture.WrongWebUrl) { $Connection.Url + '/subweb' } else { $Connection.Url }
            Context = $Connection.Context
            AllProperties = $Connection.Context.State.Cache
            EffectiveBasePermissions = $permissions
            State = $Connection.Context.State
        }
        $web | Add-Member -MemberType ScriptMethod -Name Update -Value { $this.State.WritePending = $true }
        return $web
    }
    function Get-PnPPropertyBag {
        [CmdletBinding()]param($Key,$Connection)
        if ($Key -ne 'SRCH_SB_SET_SITE') { throw 'Unexpected property read.' }
        if ($Connection.Context.State.Cache.ContainsKey($Key)) { return $Connection.Context.State.Cache[$Key] }
        return $null
    }
    foreach ($name in @('Get-PnPApp','Install-PnPApp','Set-PnPTenantSite','Set-PnPSearchSettings','Set-PnPPropertyBagValue')) {
        Set-Item -Path "Function:script:$name" -Value {
            $script:Fixture.UnexpectedCalls.Add($MyInvocation.MyCommand.Name)
            throw 'App operations and convenience setters are forbidden in search runs.'
        }
    }
    Export-ModuleMember -Function Connect-PnPOnline,Get-PnPSite,Get-PnPWeb,Get-PnPPropertyBag,
        Get-PnPApp,Install-PnPApp,Get-PnPHubSite,Get-PnPHubSiteChild,Set-PnPTenantSite,Set-PnPSearchSettings,Set-PnPPropertyBagValue
}
& $module { param($Mocks) Import-Module $Mocks -Force } $mocks

function Assert-True { param([bool]$Condition,[string]$Message) if (-not $Condition) { throw $Message } }
function Assert-Equal { param($Actual,$Expected,[string]$Message) if ($Actual -ne $Expected) { throw "$Message. Expected '$Expected', got '$Actual'." } }
function Invoke-Search {
    param($Fixture,[hashtable]$Options = @{},[switch]$AllSites)
    $script:Fixture=$Fixture
    & $mocks { param($Value) $script:Fixture=$Value } $Fixture
    $parameters=@{ ReportDirectory=$testRoot; SearchOnly=$true; SiteUrl=@($Fixture.Site) }
    if ($AllSites) { $parameters.Remove('SiteUrl') }
    foreach ($key in $Options.Keys) {
        if ($key -eq 'Mode') { $parameters.SearchMode=$Options[$key] } else { $parameters[$key]=$Options[$key] }
    }
    $script:LastSummary=Invoke-PulseHubApps @parameters 6>$null
    $rows=@(if ($script:LastSummary.SearchSettingsPath) { Import-Csv -LiteralPath $script:LastSummary.SearchSettingsPath })
    foreach ($row in $rows) {
        $row.WriteAttempted=[bool]::Parse($row.WriteAttempted)
        $row.Verified=[bool]::Parse($row.Verified)
        $row | Add-Member -NotePropertyName HasFailures -NotePropertyValue $script:LastSummary.HasFailures
    }
    if ($rows.Count -eq 0) { return [pscustomobject]@{ Status='Failed'; Message=$script:LastSummary.FatalError; HasFailures=$true; WriteAttempted=$false; Verified=$false } }
    return $rows
}
function Test-Case {
    param([string]$Name,[scriptblock]$Body)
    try {
        $script:Fixture=$null
        & $Body
        if ($null -ne $script:Fixture) {
            Assert-Equal $script:Fixture.UnexpectedCalls.Count 0 'No app processing or policy changes'
            Assert-Equal @($script:Fixture.Contexts | Where-Object { -not $_.Disposed }).Count 0 'Owned contexts are disposed'
        }
        $cases.Add([pscustomobject]@{ Name=$Name; Passed=$true; Error='' })
    } catch { $cases.Add([pscustomobject]@{ Name=$Name; Passed=$false; Error=$_.Exception.Message }) }
}


Test-Case 'Plan reports the original/proposed settings and submits no writes' {
    $f=New-Fixture
    $r=Invoke-Search $f
    Assert-Equal $r.Status 'PlannedChange' $r.Message
    Assert-Equal $f.WriteCalls.Count 0 'No write in Plan'
    Assert-True (-not $r.WriteAttempted) 'Write flag'
    Assert-True ([bool]$r.ProposedSettingsJson) 'Proposal is recorded'
}
Test-Case 'Apply writes only the chosen search property and verifies a fresh server read' {
    $f=New-Fixture
    $r=Invoke-Search $f @{ Mode='Apply' }
    Assert-Equal $r.Status 'Applied' $r.Message
    Assert-True $r.Verified 'Saved value was verified'
    Assert-Equal $f.WriteCalls.Count 1 'One write request'
    Assert-Equal $f.WriteCalls[0] $testSite 'Exact requested site'
    Assert-Equal $f.RemoteBag.Sentinel 'keep unchanged' 'Other properties remain unchanged'
    Assert-Equal $f.RemoteBag.SRCH_ENH_FTR_URL_SITE 'https://example.sharepoint.com/sites/sample-3df4ee7d' 'Search Center URL is unchanged'
    $saved=$f.RemoteBag.SRCH_SB_SET_SITE | ConvertFrom-Json
    Assert-Equal $saved.ResultsPageAddress $desiredUrl 'Exact destination'
    Assert-True (-not $saved.Inherit -and -not $saved.ShowNavigation) 'Custom results option'
    Assert-True ($f.RefreshCount -ge 3) 'Before, pre-write, and server readback refreshes'
    Assert-True (Test-Path -LiteralPath $r.BeforePath) 'Before snapshot'
    Assert-True (Test-Path -LiteralPath $r.AfterPath) 'After snapshot'
}
Test-Case 'Existing desired settings are skipped in Apply mode' {
    $f=New-Fixture
    $f.RemoteBag.SRCH_SB_SET_SITE = @{ Inherit=$false; ResultsPageAddress=$desiredUrl; ShowNavigation=$false } | ConvertTo-Json -Compress
    $r=Invoke-Search $f @{ Mode='Apply' }
    Assert-Equal $r.Status 'AlreadyConfigured' $r.Message
    Assert-True $r.Verified 'Current server value is verified'
    Assert-Equal $f.WriteCalls.Count 0 'Idempotent Apply'
}
Test-Case 'Apply WhatIf creates local snapshots but submits no write' {
    $f=New-Fixture
    $r=Invoke-Search $f @{ Mode='Apply'; WhatIf=$true }
    Assert-Equal $r.Status 'WhatIf' $r.Message
    Assert-Equal $f.WriteCalls.Count 0 'No write under WhatIf'
    Assert-True (Test-Path -LiteralPath $r.BeforePath) 'Snapshot retained'
    Assert-Equal $script:LastSummary.SearchWhatIfActions 1 'Summary counts suppressed writes'
    Assert-True ((Format-PulseRunSummary $script:LastSummary) -match 'Mode: Apply \(WhatIf\)') 'Search WhatIf is labeled consistently with app WhatIf'
}
Test-Case 'The same Apply path accepts a different validated hub member' {
    $f=New-Fixture
    $f.Site='https://example.sharepoint.com/sites/sample-0a11bcfc'
    $r=Invoke-Search $f @{ Mode='Apply' }
    Assert-Equal $r.Status 'Applied' $r.Message
    Assert-Equal $f.WriteCalls[0] $f.Site 'Parameterized target; no fixed pilot allowlist'
    Assert-Equal $script:LastSummary.TargetSiteCount 1 'No automatic hub inclusion with explicit sites'
}
Test-Case 'Foreign-domain and empty filters are rejected before authentication' {
    foreach ($options in @(@{SiteUrl=@('https://example.sharepoint.com/sites/sample-9f86d081')},@{SiteUrl=@()},@{SiteUrl=@('')})) {
        $f=New-Fixture
        $options.Mode='Apply'
        $rejected=$false
        try { Invoke-Search $f $options | Out-Null } catch { $rejected=$true }
        Assert-True $rejected 'Invalid scope guard'
        Assert-Equal $f.ConnectCalls.Count 0 'No authentication for invalid scope'
    }
}
Test-Case 'A site outside the hub is skipped without reading or changing its property bag' {
    $f=New-Fixture
    $f.MemberHubId=[guid]::Empty
    $r=Invoke-Search $f @{ Mode='Apply' }
    Assert-Equal $r.Status 'SkippedNotInHub' $r.Message
    Assert-Equal $f.WriteCalls.Count 0 'No writes outside hub'
    Assert-Equal $f.RefreshCount 0 'No property snapshot outside hub'
}
Test-Case 'Changed membership before Apply prevents the write' {
    $f=New-Fixture
    $f.LeaveBeforeApply=$true
    $r=Invoke-Search $f @{ Mode='Apply' }
    Assert-True $r.HasFailures 'Changed membership is rejected'
    Assert-Equal $f.WriteCalls.Count 0 'No write after departure'
}
Test-Case 'Changed site identity before Apply prevents the write' {
    $f=New-Fixture
    $f.ReplaceBeforeApply=$true
    $r=Invoke-Search $f @{ Mode='Apply' }
    Assert-True $r.HasFailures 'Replaced site is rejected'
    Assert-Equal $f.WriteCalls.Count 0 'No write to a replacement site'
}
Test-Case 'Concurrent setting changes prevent a stale overwrite' {
    $f=New-Fixture
    $f.ChangeBeforeApply=$true
    $r=Invoke-Search $f @{ Mode='Apply' }
    Assert-True $r.HasFailures 'Concurrent changes are visible'
    Assert-Equal $f.WriteCalls.Count 0 'No stale overwrite'
}
Test-Case 'NoScript denial fails without altering policy or retrying the write' {
    $f=New-Fixture
    $f.DenyWrite=$true
    $r=Invoke-Search $f @{ Mode='Apply' }
    Assert-True $r.HasFailures 'Denied write'
    Assert-Equal $f.WriteCalls.Count 1 'No automatic write retry'
    Assert-True (-not $f.RemoteBag.ContainsKey('SRCH_SB_SET_SITE')) 'No saved search value'
}
Test-Case 'A value held only in the client cache cannot produce a false success' {
    $f=New-Fixture
    $f.DropWrite=$true
    $r=Invoke-Search $f @{ Mode='Apply' }
    Assert-True $r.HasFailures 'Failed readback is visible'
    Assert-True (-not $r.Verified) 'Local cache is not verification'
    Assert-True (Test-Path -LiteralPath $r.AfterPath) 'Observed after-state is recorded'
}
Test-Case 'An uncertain response is not retried or claimed as verified' {
    $f=New-Fixture
    $f.ThrowAfterWrite=$true
    $r=Invoke-Search $f @{ Mode='Apply' }
    Assert-True $r.HasFailures 'Uncertain response'
    Assert-Equal $f.WriteCalls.Count 1 'Single submission'
    Assert-True $r.WriteAttempted 'Audit identifies a possible change'
    Assert-True (-not $r.Verified) 'No false success'
}
Test-Case 'Malformed settings and insufficient permissions never reach a write' {
    foreach ($scenario in @('Malformed','Permissions')) {
        $f=New-Fixture
        if ($scenario -eq 'Malformed') { $f.RemoteBag.SRCH_SB_SET_SITE='{invalid json' } else { $f.ManageWeb=$false }
        $r=Invoke-Search $f @{ Mode='Apply' }
        Assert-True $r.HasFailures 'Failed preflight'
        Assert-Equal $f.WriteCalls.Count 0 'No write after failed preflight'
    }
}
Test-Case 'The same command applies to every discovered hub target with per-site snapshots' {
    $f=New-Fixture
    $second=New-Fixture
    $second.Site='https://example.sharepoint.com/sites/sample-0a11bcfc'
    $second.SiteId=[guid]::NewGuid()
    $hub=New-Fixture
    $hub.Site=$f.Hub
    $hub.SiteId=$f.HubId
    foreach ($state in @($second,$hub)) { $state.WriteCalls=$f.WriteCalls; $f.Others[$state.Site]=$state }
    $f.Members=@($f.Site,$second.Site)
    $rows=@(Invoke-Search $f @{ Mode='Apply' } -AllSites)
    Assert-Equal $rows.Count 3 'Hub and two directly associated sites'
    Assert-Equal $f.WriteCalls.Count 3 'One write per target'
    Assert-Equal @($rows | Where-Object Status -eq 'Applied').Count 3 'Every target verified'
    Assert-Equal $script:LastSummary.SearchChangesApplied 3 'Summary count'
    Assert-Equal @($rows.BeforePath | Sort-Object -Unique).Count 3 'Separate audit snapshots'
}
Test-Case 'A failed write on one hub member is reported while other targets continue' {
    $f=New-Fixture
    $second=New-Fixture
    $second.Site='https://example.sharepoint.com/sites/sample-0a11bcfc'
    $second.SiteId=[guid]::NewGuid()
    $second.WriteCalls=$f.WriteCalls
    $f.Others[$second.Site]=$second
    $f.Members=@($f.Site,$second.Site)
    $f.DenyWrite=$true
    $rows=@(Invoke-Search $f @{ Mode='Apply'; ExcludeHubSite=$true } -AllSites)
    Assert-Equal @($rows | Where-Object Status -eq 'Failed').Count 1 'One site error'
    Assert-Equal @($rows | Where-Object Status -eq 'Applied').Count 1 'Other site succeeds'
    Assert-True $script:LastSummary.HasFailures 'Overall run exposes the error'
}
Test-Case 'Apply summary shows verified changes and the supplied target scope' {
    $f=New-Fixture
    $r=Invoke-Search $f @{ Mode='Apply' }
    $text=Format-PulseRunSummary $script:LastSummary
    Assert-True ($text -match 'SEARCH SETTINGS - APPLY \| Verified changes: 1') 'Apply count'
    Assert-True ($text -match 'Only the site URLs supplied') 'Exact target scope'
    Assert-True ($text -notmatch 'Selected apps:|Installed:') 'No app totals'
    Assert-True $r.Verified 'Verification recorded in site row'
}
Test-Case 'Snapshot storage failure stops the run before the write' {
    $f=New-Fixture
    & $module {
        $script:SavedSnapshot=(Get-Command Save-PulseSearchSnapshot).ScriptBlock
        function script:Save-PulseSearchSnapshot { param($Snapshot,$Path) throw 'Simulated snapshot write failure' }
    }
    try {
        $r=Invoke-Search $f @{ Mode='Apply' }
        Assert-True $r.HasFailures 'Snapshot persistence failure'
        Assert-True ([bool]$script:LastSummary.FatalError) 'Storage failure stops the run'
        Assert-Equal $f.WriteCalls.Count 0 'No update without original snapshot'
    } finally {
        & $module { Set-Item -Path Function:script:Save-PulseSearchSnapshot -Value $script:SavedSnapshot }
    }
}
Test-Case 'The writer rejects a mismatched web context or destination value' {
    foreach ($scenario in @('Site','Destination')) {
        $f=New-Fixture
        $context=[PulseSearchTestContext]::new($testSite,$f)
        $web=[pscustomobject]@{ Url=$testSite; Context=$context; AllProperties=$f.Cache }
        $web | Add-Member -MemberType ScriptMethod -Name Update -Value { $this.Context.State.WritePending=$true }
        $destination=$desiredUrl
        if ($scenario -eq 'Site') { $web.Url='https://example.sharepoint.com/sites/sample-d9298a10' } else { $destination='https://example.sharepoint.com/sites/sample-ae448ac8/Results.aspx' }
        $value=@{ Inherit=$false; ResultsPageAddress=$destination; ShowNavigation=$false } | ConvertTo-Json -Compress
        $rejected=$false
        try { & $module { param($Web,$Site,$Destination,$Value) Write-PulseSearchValue $Web $Site $Destination $Value } $web $testSite $desiredUrl $value } catch { $rejected=$true }
        Assert-True $rejected 'Write context and proposed value must match validated arguments'
        Assert-Equal $f.WriteCalls.Count 0 'No SDK write outside requested scope'
        $context.Dispose()
    }
}

Test-Case 'CSV Apply honors exclusions and uses no tenant-admin discovery' {
    $f=New-Fixture
    $csv=Join-Path $testRoot 'ApplySites.csv'
    @($f.Site,'https://example.sharepoint.com/sites/sample-3572e10d') | ForEach-Object { [pscustomobject]@{SiteUrl=$_} } | Export-Csv -LiteralPath $csv -NoTypeInformation
    $r=Invoke-Search $f @{Mode='Apply'; SiteListPath=$csv; ExcludeHubSite=$true; ExcludeSiteUrl=@('https://example.sharepoint.com/sites/sample-3572e10d')} -AllSites
    Assert-Equal $r.Status 'Applied' $r.Message
    Assert-Equal $f.WriteCalls.Count 1 'Only the remaining CSV target is changed'
    Assert-Equal @($f.ConnectCalls | Where-Object { $_ -like '*-admin.sharepoint.com' }).Count 0 'No tenant-admin endpoint'
}
Test-Case 'Duplicate explicit sites produce one write and one result' {
    $f=New-Fixture
    $r=Invoke-Search $f @{Mode='Apply'; SiteUrl=@($f.Site,$f.Site)}
    Assert-Equal $r.Status 'Applied' $r.Message
    Assert-Equal $script:LastSummary.TargetSiteCount 1 'Unique targets'
    Assert-Equal $f.WriteCalls.Count 1 'Single write'
}
Test-Case 'Apply preserves additional fields in the existing search JSON' {
    $f=New-Fixture
    $f.RemoteBag.SRCH_SB_SET_SITE=@{Inherit=$true; ResultsPageAddress=''; ShowNavigation=$true; ExtraSetting=@{Nested='preserve'}} | ConvertTo-Json -Compress
    $r=Invoke-Search $f @{Mode='Apply'}
    Assert-Equal $r.Status 'Applied' $r.Message
    $saved=$f.RemoteBag.SRCH_SB_SET_SITE | ConvertFrom-Json
    Assert-Equal $saved.ExtraSetting.Nested 'preserve' 'Unrelated JSON field'
}
Remove-Module $mocks
$reportPath=Join-Path $testRoot 'Tests.json'
$cases | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $reportPath -Encoding utf8
$failed=@($cases | Where-Object { -not $_.Passed })
$cases | Format-Table Name,Passed,Error -AutoSize -Wrap
Write-Output ('{0}/{1} search workflow tests passed. Results: {2}' -f ($cases.Count-$failed.Count),$cases.Count,$reportPath)
if ($failed.Count) { throw "$($failed.Count) search workflow tests failed." }


