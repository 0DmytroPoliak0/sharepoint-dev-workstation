#Requires -Version 7.4
<# Offline tests for the search preview helper. No PnP module is imported.
   PnP reads use fixtures; authentication and write commands fail the test. #>
[CmdletBinding()]
param(
    [string]$InstallerDirectory = (Join-Path (Split-Path -Parent $PSScriptRoot) 'PulseHubApps'),
    [string]$OutputDirectory = (Join-Path $PSScriptRoot 'TestResults')
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$module = Import-Module (Join-Path $InstallerDirectory 'PulseHubApps.psm1') -Force -PassThru
$helperPath = Join-Path $InstallerDirectory 'PulseHubApps.psm1'
$cases = [System.Collections.Generic.List[object]]::new()
$contexts = [System.Collections.Generic.List[object]]::new()
$script:Fixture = $null
$script:LastPreview = $null
$desiredUrl = 'https://example.sharepoint.com/sites/sample-522bdc7d/SitePages/Results.aspx'

function New-Fixture {
    $context = [IO.MemoryStream]::new()
    $contexts.Add($context)
    @{
        HubUrl = 'https://example.sharepoint.com/sites/sample-6a32ecd0'
        HubId = [guid]'11111111-1111-1111-1111-111111111111'
        HubSiteId = [guid]'22222222-2222-2222-2222-222222222222'
        SiteId = [guid]'33333333-3333-3333-3333-333333333333'
        SiteUrl = 'https://example.sharepoint.com/sites/sample-973a0888'
        ActualSiteUrl = $null
        ActualWebUrl = $null
        ActualHubId = [guid]'11111111-1111-1111-1111-111111111111'
        IsHubSite = $false
        Connection = [pscustomobject]@{ Url = 'https://example.sharepoint.com/sites/sample-973a0888'; Context = $context }
        RawSettings = $null
        PropertyFailuresRemaining = 0
        PropertyError = 'HTTP 503 temporarily unavailable'
        NonTerminatingPropertyError = $false
        ReadCalls = [System.Collections.Generic.List[string]]::new()
        ForbiddenCalls = [System.Collections.Generic.List[string]]::new()
        SleepSeconds = [System.Collections.Generic.List[int]]::new()
    }
}

function Assert-Equal {
    param($Actual, $Expected, [string]$Message)
    if ($Actual -ne $Expected) { throw "$Message. Expected '$Expected', got '$Actual'." }
}
function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { throw $Message }
}
$mockModule = New-Module -Name PulseSearchPreviewTestMocks -ScriptBlock {
    $script:Fixture = $null
    function Assert-Connection {
        param($Connection)
        if (-not [object]::ReferenceEquals($Connection, $script:Fixture.Connection)) {
            throw 'Read did not use the exact supplied connection.'
        }
    }
    function Get-PnPSite {
        [CmdletBinding()]param($Includes, $Connection)
        Assert-Connection $Connection
        $script:Fixture.ReadCalls.Add('Get-PnPSite')
        [pscustomobject]@{
            Id = $script:Fixture.SiteId
            Url = if ($script:Fixture.ActualSiteUrl) { $script:Fixture.ActualSiteUrl } else { $script:Fixture.SiteUrl }
            HubSiteId = $script:Fixture.ActualHubId
            IsHubSite = $script:Fixture.IsHubSite
        }
    }
    function Get-PnPWeb {
        [CmdletBinding()]param($Includes, $Connection)
        Assert-Connection $Connection
        $script:Fixture.ReadCalls.Add('Get-PnPWeb')
        [pscustomobject]@{ Url = if ($script:Fixture.ActualWebUrl) { $script:Fixture.ActualWebUrl } else { $script:Fixture.SiteUrl } }
    }
    function Get-PnPPropertyBag {
        [CmdletBinding()]param($Key, $Connection)
        Assert-Connection $Connection
        if ($Key -ne 'SRCH_SB_SET_SITE') { throw 'Only the site collection results-page setting may be read.' }
        $script:Fixture.ReadCalls.Add('Get-PnPPropertyBag')
        if ($script:Fixture.NonTerminatingPropertyError) {
            Write-Error 'Simulated property bag access denied'
            return
        }
        if ($script:Fixture.PropertyFailuresRemaining -gt 0) {
            $script:Fixture.PropertyFailuresRemaining--
            throw $script:Fixture.PropertyError
        }
        return $script:Fixture.RawSettings
    }
    function Start-Sleep {
        param([int]$Seconds)
        $script:Fixture.SleepSeconds.Add($Seconds)
    }
    foreach ($name in @('Connect-PnPOnline', 'Disconnect-PnPOnline', 'Set-PnPSearchSettings',
        'Set-PnPPropertyBag', 'Set-PnPTenantSite', 'Invoke-PnPQuery', 'Install-PnPApp')) {
        Set-Item -Path "Function:script:$name" -Value {
            $script:Fixture.ForbiddenCalls.Add($MyInvocation.MyCommand.Name)
            throw 'Authentication and SharePoint writes are forbidden in a search preview.'
        }
    }
    Export-ModuleMember -Function Get-PnPSite, Get-PnPWeb, Get-PnPPropertyBag, Start-Sleep,
        Connect-PnPOnline, Disconnect-PnPOnline, Set-PnPSearchSettings, Set-PnPPropertyBag,
        Set-PnPTenantSite, Invoke-PnPQuery, Install-PnPApp
}
& $module { param($Mocks) Import-Module $Mocks -Force } $mockModule

function Invoke-Preview {
    param($Fixture, [hashtable]$Options = @{})
    $script:Fixture = $Fixture
    & $mockModule { param($Value) $script:Fixture = $Value } $Fixture
    $parameters = @{
        SiteUrl = $Fixture.SiteUrl
        Connection = $Fixture.Connection
        HubId = $Fixture.HubId
        HubSiteId = $Fixture.HubSiteId
        HubSiteUrl = $Fixture.HubUrl
    }
    if ($Options.ContainsKey('SiteStatus')) { $parameters.Remove('Connection') }
    foreach ($name in $Options.Keys) { $parameters[$name] = $Options[$name] }
    $rows = @(& $module { param($Options) Get-PulseSearchAssessment @Options } $parameters)
    Assert-Equal $rows.Count 1 'Helper must return exactly one structured result'
    $script:LastPreview = $rows[0]
    return $rows[0]
}
function Test-Case {
    param([string]$Name, [scriptblock]$Body)
    try {
        $script:Fixture = $null
        $script:LastPreview = $null
        & $Body
        if ($null -ne $script:Fixture) {
            Assert-Equal $script:Fixture.ForbiddenCalls.Count 0 'Preview must not authenticate or write'
            Assert-True $script:Fixture.Connection.Context.CanRead 'Caller-owned connection must remain open'
        }
        $cases.Add([pscustomobject]@{ Name = $Name; Passed = $true; Error = '' })
    } catch {
        $message = $_.Exception.Message
        if ($null -ne $script:LastPreview -and $script:LastPreview.Status -eq 'Failed') {
            $message += " Helper error: $($script:LastPreview.Message)"
        }
        $cases.Add([pscustomobject]@{ Name = $Name; Passed = $false; Error = $message })
    }
}

Test-Case 'An absent value plans an explicit setting without inventing inherited values' {
    $f = New-Fixture
    $row = Invoke-Preview $f
    Assert-Equal $row.Mode 'DryRun' 'Default mode'
    Assert-Equal $row.Status 'PlannedChange' 'Unconfigured site'
    Assert-True $row.NeedsChange 'An explicit setting is needed'
    Assert-True (-not $row.CurrentSettingPresent) 'No explicit value was stored'
    Assert-True ($null -eq $row.CurrentInherit) 'The effective inherited setting is unknown'
    $proposed = $row.ProposedSettingsJson | ConvertFrom-Json
    Assert-Equal $proposed.ResultsPageAddress $desiredUrl 'Exact requested destination'
    Assert-True (-not $proposed.Inherit -and -not $proposed.ShowNavigation) 'Custom results page option'
}
Test-Case 'Inherited settings are overridden in the proposal even when the stored URL matches' {
    $f = New-Fixture
    $f.RawSettings = [pscustomobject]@{ Inherit = $true; ResultsPageAddress = $desiredUrl; ShowNavigation = $false } | ConvertTo-Json -Compress
    $row = Invoke-Preview $f
    Assert-Equal $row.Status 'PlannedChange' 'Inheritance must be explicitly disabled'
    Assert-True $row.CurrentInherit 'Original inheritance is preserved in the report'
}
Test-Case 'An exact existing configuration is skipped' {
    $f = New-Fixture
    $f.RawSettings = [pscustomobject]@{ Inherit = $false; ResultsPageAddress = $desiredUrl; ShowNavigation = $false } | ConvertTo-Json -Compress
    $row = Invoke-Preview $f
    Assert-Equal $row.Status 'AlreadyConfigured' 'Already configured'
    Assert-True (-not $row.NeedsChange) 'No change is needed'
    Assert-Equal $row.CurrentSettingsJson $f.RawSettings 'Original JSON is preserved exactly'
}
Test-Case 'An equivalent server-relative destination is already configured' {
    $f = New-Fixture
    $f.RawSettings = '{"Inherit":false,"ResultsPageAddress":"/sites/pulse-search-fh/SitePages/Results.aspx","ShowNavigation":false}'
    $row = Invoke-Preview $f
    Assert-Equal $row.Status 'AlreadyConfigured' 'Equivalent relative URL'
    Assert-Equal $row.ResolvedCurrentResultsPageUrl $desiredUrl 'Resolved destination'
}
Test-Case 'An equivalent web-relative destination is already configured' {
    $f = New-Fixture
    $f.SiteUrl = 'https://example.sharepoint.com/sites/sample-522bdc7d'
    $f.Connection.Url = $f.SiteUrl
    $f.RawSettings = '{"Inherit":false,"ResultsPageAddress":"SitePages/Results.aspx","ShowNavigation":false}'
    $row = Invoke-Preview $f
    Assert-Equal $row.Status 'AlreadyConfigured' 'Equivalent web-relative URL'
}
Test-Case 'Another destination is reported before the proposed replacement' {
    $f = New-Fixture
    $f.RawSettings = '{"Inherit":false,"ResultsPageAddress":"https://example.org/search","ShowNavigation":false}'
    $row = Invoke-Preview $f
    Assert-Equal $row.Status 'PlannedChange' 'Different destination'
    Assert-Equal $row.CurrentResultsPageUrl 'https://example.org/search' 'Current setting remains visible'
    Assert-Equal $row.ProposedResultsPageUrl $desiredUrl 'Proposed setting is explicit'
}
Test-Case 'Navigation mode must also change for the custom results page option' {
    $f = New-Fixture
    $f.RawSettings = [pscustomobject]@{ Inherit = $false; ResultsPageAddress = $desiredUrl; ShowNavigation = $true } | ConvertTo-Json -Compress
    $row = Invoke-Preview $f
    Assert-Equal $row.Status 'PlannedChange' 'Navigation mode is not the requested custom-page mode'
    Assert-True $row.CurrentShowNavigation 'Existing navigation setting is recorded'
    Assert-True (-not $row.ProposedShowNavigation) 'Proposed navigation setting'
}
Test-Case 'Null results-page addresses and legacy single-quoted JSON are supported' {
    $f = New-Fixture
    $f.RawSettings = "{'Inherit':true,'ResultsPageAddress':null,'ShowNavigation':false}"
    $row = Invoke-Preview $f
    Assert-Equal $row.Status 'PlannedChange' 'Legacy valid property value'
    Assert-Equal $row.CurrentResultsPageUrl '' 'Null destination'
}
Test-Case 'Unknown JSON fields survive in the proposal and the original remains unchanged' {
    $f = New-Fixture
    $f.RawSettings = '{"Inherit":true,"ResultsPageAddress":null,"ShowNavigation":true,"OtherOption":{"Enabled":true}}'
    $before = $f.RawSettings
    $row = Invoke-Preview $f
    $proposed = $row.ProposedSettingsJson | ConvertFrom-Json
    Assert-True $proposed.OtherOption.Enabled 'Other fields must be preserved'
    Assert-Equal $f.RawSettings $before 'Reading and planning cannot change the stored value'
}
Test-Case 'Malformed JSON is reported without proposing a guessed replacement' {
    $f = New-Fixture
    $f.RawSettings = '{invalid json'
    $row = Invoke-Preview $f
    Assert-Equal $row.Status 'Failed' 'Malformed setting'
    Assert-Equal $row.CurrentSettingsJson $f.RawSettings 'Malformed original is retained for review'
    Assert-Equal $row.ProposedSettingsJson '' 'No guessed proposal'
    Assert-True ($null -eq $row.NeedsChange) 'The change assessment is unknown'
}
Test-Case 'JSON arrays and scalar roots are rejected' {
    foreach ($json in @('[]', '[{"Inherit":true,"ResultsPageAddress":null,"ShowNavigation":false}]', 'null', 'true', '123', '"text"')) {
        $f = New-Fixture
        $f.RawSettings = $json
        Assert-Equal (Invoke-Preview $f).Status 'Failed' "Invalid root: $json"
    }
}
Test-Case 'Incomplete objects are reported rather than filled using assumptions' {
    foreach ($key in @('Inherit', 'ResultsPageAddress', 'ShowNavigation')) {
        $f = New-Fixture
        $settings = @{ Inherit = $true; ResultsPageAddress = $null; ShowNavigation = $false }
        $settings.Remove($key)
        $f.RawSettings = $settings | ConvertTo-Json -Compress
        Assert-Equal (Invoke-Preview $f).Status 'Failed' "Missing field: $key"
    }
}
Test-Case 'String Boolean values and non-string addresses are rejected' {
    foreach ($json in @(
        '{"Inherit":"false","ResultsPageAddress":null,"ShowNavigation":false}',
        '{"Inherit":false,"ResultsPageAddress":null,"ShowNavigation":"false"}',
        '{"Inherit":false,"ResultsPageAddress":42,"ShowNavigation":false}'
    )) {
        $f = New-Fixture
        $f.RawSettings = $json
        Assert-Equal (Invoke-Preview $f).Status 'Failed' 'Unexpected field type'
    }
}
Test-Case 'A non-string property bag value is rejected' {
    $f = New-Fixture
    $f.RawSettings = 42
    Assert-Equal (Invoke-Preview $f).Status 'Failed' 'Unexpected property type'
}
Test-Case 'An outside-hub site is skipped before its search settings are read' {
    $f = New-Fixture
    $f.ActualHubId = [guid]::Empty
    $row = Invoke-Preview $f
    Assert-Equal $row.Status 'SkippedNotInHub' 'Outside hub'
    Assert-Equal $f.ReadCalls.Count 1 'Only site membership was read'
}
Test-Case 'The hub itself is validated using its site ID and registration' {
    $f = New-Fixture
    $f.SiteUrl = $f.HubUrl
    $f.Connection.Url = $f.HubUrl
    $f.SiteId = $f.HubSiteId
    $f.IsHubSite = $true
    Assert-Equal (Invoke-Preview $f).Status 'PlannedChange' 'Registered hub root is eligible'
}
Test-Case 'An unregistered or replaced hub is rejected before reading settings' {
    foreach ($registered in @($false, $true)) {
        $f = New-Fixture
        $f.SiteUrl = $f.HubUrl
        $f.Connection.Url = $f.HubUrl
        $f.IsHubSite = $registered
        if (-not $registered) { $f.SiteId = $f.HubSiteId }
        Assert-Equal (Invoke-Preview $f).Status 'Failed' 'Unregistered or wrong hub ID'
        Assert-Equal $f.ReadCalls.Count 1 'No settings read for an invalid hub'
    }
}
Test-Case 'A subweb target is rejected using the actual site collection URL' {
    $f = New-Fixture
    $f.ActualSiteUrl = $f.SiteUrl
    $f.SiteUrl += '/subweb'
    $f.Connection.Url = $f.SiteUrl
    Assert-Equal (Invoke-Preview $f).Status 'Failed' 'Subweb must not be treated as a site collection'
    Assert-Equal $f.ReadCalls.Count 1 'No settings read after a root identity mismatch'
}
Test-Case 'The current web must also be the validated site collection root' {
    $f = New-Fixture
    $f.ActualWebUrl = $f.SiteUrl + '/subweb'
    Assert-Equal (Invoke-Preview $f).Status 'Failed' 'Wrong web context'
    Assert-Equal $f.ReadCalls.Count 2 'Property bag must not be read from a wrong web'
}
Test-Case 'Invalid URL inputs are rejected before any SharePoint reads' {
    foreach ($options in @(
        @{ SiteUrl = 'https://example.sharepoint.com/sites/sample-9f86d081' },
        @{ ResultsPageUrl = 'https://example.sharepoint.com/sites/sample-9f86d081/Results.aspx' },
        @{ ResultsPageUrl = 'https://example.sharepoint.com/sites/sample-24193290/Results.aspx' },
        @{ SiteUrl = 'https://example.sharepoint.com/sites/sample-9f86d081' },
        @{ SiteUrl = 'https://example.org/' },
        @{ SiteUrl = 'https://example.sharepoint.com/sites/sample-9f86d081' }
    )) {
        $f = New-Fixture
        $rejected = $false
        try { Invoke-Preview $f $options | Out-Null } catch { $rejected = $true }
        Assert-True $rejected 'Unsafe input must be rejected'
        Assert-Equal $f.ReadCalls.Count 0 'Input validation precedes reads'
    }
}
Test-Case 'A mismatched connection is rejected before reads' {
    $f = New-Fixture
    $f.Connection.Url = $f.HubUrl
    $rejected = $false
    try { Invoke-Preview $f | Out-Null } catch { $rejected = $_.Exception.Message -like '*connection URL*' }
    Assert-True $rejected 'Connection identity mismatch'
    Assert-Equal $f.ReadCalls.Count 0 'No use of an unrelated connection'
}
Test-Case 'Empty hub identities are rejected before reads' {
    foreach ($key in @('HubId', 'HubSiteId')) {
        $f = New-Fixture
        $rejected = $false
        try { Invoke-Preview $f @{ $key = [guid]::Empty } | Out-Null } catch { $rejected = $true }
        Assert-True $rejected 'Hub identity is required'
        Assert-Equal $f.ReadCalls.Count 0 'Empty IDs must not reach SharePoint'
    }
}
Test-Case 'Install and Apply modes cannot be selected' {
    foreach ($mode in @('Install', 'Apply')) {
        $f = New-Fixture
        $rejected = $false
        try { Invoke-Preview $f @{ Mode = $mode } | Out-Null } catch { $rejected = $true }
        Assert-True $rejected 'Write modes are not implemented'
        Assert-Equal $f.ReadCalls.Count 0 'Invalid mode is rejected at parameter binding'
    }
}
Test-Case 'Non-terminating access errors produce Failed results' {
    $f = New-Fixture
    $f.NonTerminatingPropertyError = $true
    $row = Invoke-Preview $f
    Assert-Equal $row.Status 'Failed' 'A failed read cannot be reported as a planned change'
    Assert-True ($row.Message -like '*access denied*') 'Original error remains visible'
}
Test-Case 'Transient reads use three attempts with bounded delays' {
    $f = New-Fixture
    $f.PropertyFailuresRemaining = 2
    Assert-Equal (Invoke-Preview $f).Status 'PlannedChange' 'Transient read eventually succeeds'
    Assert-Equal @($f.ReadCalls | Where-Object { $_ -eq 'Get-PnPPropertyBag' }).Count 3 'Read attempt count'
    Assert-Equal ($f.SleepSeconds -join ',') '2,4' 'Retry delays'
}
Test-Case 'Repeated transient failures stop after three attempts' {
    $f = New-Fixture
    $f.PropertyFailuresRemaining = 5
    Assert-Equal (Invoke-Preview $f).Status 'Failed' 'Exhausted read retries'
    Assert-Equal @($f.ReadCalls | Where-Object { $_ -eq 'Get-PnPPropertyBag' }).Count 3 'Maximum attempts'
}
Test-Case 'Permanent read errors are not retried' {
    $f = New-Fixture
    $f.PropertyFailuresRemaining = 5
    $f.PropertyError = 'Access denied'
    Assert-Equal (Invoke-Preview $f).Status 'Failed' 'Permanent read error'
    Assert-Equal $f.SleepSeconds.Count 0 'No retry delay for a permanent failure'
}
Test-Case 'Previously rejected sites can be reported without a connection or any reads' {
    foreach ($status in @('SiteUnavailable', 'InsufficientPermissions', 'SkippedNotInHub')) {
        $f = New-Fixture
        $row = Invoke-Preview $f @{ SiteStatus = $status; SiteMessage = 'Site was rejected by the caller.' }
        Assert-Equal $row.Status $status 'Caller rejection is preserved'
        Assert-Equal $row.Action 'Skip' 'Rejected site is not assessed'
        Assert-Equal $row.Mode 'DryRun' 'No write mode'
        Assert-Equal $row.ProposedSettingsJson '' 'No proposal for an unread site'
        Assert-Equal $f.ReadCalls.Count 0 'No fallback to a default connection'
    }
}
Test-Case 'Legacy assessment Plan mode reports the canonical DryRun name' {
    $f=New-Fixture
    $row=Invoke-Preview $f @{Mode='Plan'}
    Assert-Equal $row.Mode 'DryRun' 'Compatibility alias is normalized'
    Assert-Equal $row.Status 'PlannedChange' 'Stable result status is preserved'
    Assert-Equal $f.ForbiddenCalls.Count 0 'The alias remains read-only'
}
Test-Case 'The helper contains only the three approved PnP read commands' {
    $tokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($helperPath, [ref]$tokens, [ref]$parseErrors)
    Assert-Equal @($parseErrors).Count 0 'Helper must parse'
    $ast = $ast.Find({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Get-PulseSearchAssessment' }, $true)
    $pnpCommands = @($ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] }, $true) |
        ForEach-Object { $_.GetCommandName() } | Where-Object { $_ -like '*-PnP*' } | Sort-Object -Unique)
    Assert-Equal ($pnpCommands -join ',') 'Get-PnPPropertyBag,Get-PnPSite,Get-PnPWeb' 'Read-only command boundary'
}

foreach ($context in $contexts) { $context.Dispose() }
Remove-Module $mockModule
$testRoot = Join-Path $OutputDirectory ('SearchSettings-' + [guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path $testRoot -Force
$reportPath = Join-Path $testRoot 'Tests.json'
$cases | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $reportPath -Encoding utf8
$failed = @($cases | Where-Object { -not $_.Passed })
$cases | Format-Table Name, Passed, Error -AutoSize -Wrap
Write-Output ('{0}/{1} offline search tests passed. Results: {2}' -f ($cases.Count - $failed.Count), $cases.Count, $reportPath)
if ($failed.Count) { throw "$($failed.Count) offline search tests failed." }



