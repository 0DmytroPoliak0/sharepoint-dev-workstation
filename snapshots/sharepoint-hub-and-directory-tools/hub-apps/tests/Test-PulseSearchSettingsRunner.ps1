#Requires -Version 7.4
<# Tests the standalone entry point with a fake workflow module. No PnP module
   is imported and no tenant connection is made. App scripts are not copied. #>
[CmdletBinding()]
param(
    [string]$InstallerDirectory = (Join-Path (Split-Path -Parent $PSScriptRoot) 'PulseHubApps'),
    [string]$OutputDirectory = (Join-Path $PSScriptRoot 'TestResults')
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$testRoot = Join-Path $OutputDirectory ('SearchRunner-' + [guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path $testRoot -Force
$cases = [System.Collections.Generic.List[object]]::new()

function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { throw $Message }
}
function Assert-Equal {
    param($Actual, $Expected, [string]$Message)
    if ($Actual -ne $Expected) { throw "$Message. Expected '$Expected', got '$Actual'." }
}
function Test-Case {
    param([string]$Name, [scriptblock]$Body)
    try { & $Body; $cases.Add([pscustomobject]@{ Name=$Name; Passed=$true; Error='' }) }
    catch { $cases.Add([pscustomobject]@{ Name=$Name; Passed=$false; Error=$_.Exception.Message }) }
}

function Invoke-RunnerFixture {
    param([hashtable]$Options = @{}, [switch]$Fail, [string]$EntryPoint = 'Set-PulseSearchSettings.ps1')
    $fixtureRoot = Join-Path $testRoot ([guid]::NewGuid().ToString('N'))
    $null = New-Item -ItemType Directory -Path $fixtureRoot
    Copy-Item -LiteralPath (Join-Path $InstallerDirectory $EntryPoint) -Destination $fixtureRoot
    Copy-Item -LiteralPath (Join-Path $InstallerDirectory 'Run.settings.json') -Destination $fixtureRoot
    $fakeModule = @'
function Invoke-PulseHubApps {
    [CmdletBinding(SupportsShouldProcess)]
    param($Mode,$SearchMode,[switch]$SearchOnly,$HubSiteUrl,$AdminUrl,$ClientId,$ReportDirectory,
        [string[]]$SiteUrl,[string[]]$ExcludeSiteUrl,[switch]$ExcludeHubSite,$SiteListPath,[switch]$ForceAuthentication,[switch]$DryRun)
    $null = New-Item -ItemType Directory -Path $ReportDirectory -Force -WhatIf:$false
    $PSBoundParameters | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $ReportDirectory 'Routing.json') -Encoding utf8 -WhatIf:$false
    [pscustomobject]@{ ReportDirectory=$ReportDirectory; TerminalSummaryPath=(Join-Path $ReportDirectory 'Summary.txt'); HasFailures=__FAIL__; HasWarnings=$false }
}
function Format-PulseRunSummary {
    param($Summary)
    return 'SEARCH PREVIEW FIXTURE - DRY RUN'
}
Export-ModuleMember -Function Invoke-PulseHubApps, Format-PulseRunSummary
'@
    $fakeModule = $fakeModule.Replace('__FAIL__', $(if ($Fail) { '$true' } else { '$false' }))
    $modulePath = Join-Path $fixtureRoot 'PulseHubApps.psm1'
    $fakeModule | Set-Content -LiteralPath $modulePath -Encoding utf8

    function Import-Module {
        [CmdletBinding()]
        param([Parameter(Position=0)]$Name, [switch]$Force, [version]$MinimumVersion)
        if ($Name -eq 'PnP.PowerShell') { return }
        if ([IO.Path]::GetFileName([string]$Name) -ne 'PulseHubApps.psm1') { throw 'Unexpected import in the entry-point fixture.' }
        Microsoft.PowerShell.Core\Import-Module -Name $Name -Force:$Force -Global -ErrorAction Stop
    }

    $message = $null
    try { & (Join-Path $fixtureRoot $EntryPoint) @Options 6>$null | Out-Null }
    catch { $message = $_.Exception.Message }
    finally {
        Get-Module | Where-Object Path -eq $modulePath | Remove-Module
    }
    $reportRoot = if ($Options.ContainsKey('ReportDirectory')) { $Options.ReportDirectory } else { Join-Path $fixtureRoot 'Reports' }
    $routePath = Join-Path $reportRoot 'Routing.json'
    return [pscustomobject]@{
        Error = $message
        Route = if (Test-Path -LiteralPath $routePath) { Get-Content -LiteralPath $routePath -Raw | ConvertFrom-Json } else { $null }
        SummaryExists = Test-Path -LiteralPath (Join-Path $reportRoot 'Summary.txt')
        FixtureRoot = $fixtureRoot
    }
}

Test-Case 'Default standalone invocation selects only search and resolves settings paths' {
    $result = Invoke-RunnerFixture
    Assert-True (-not $result.Error) $result.Error
    Assert-Equal $result.Route.Mode 'DryRun' 'Read-only mode'
    Assert-True $result.Route.SearchOnly.IsPresent 'Search-only workflow'
    Assert-True ($null -eq $result.Route.PSObject.Properties['SiteUrl']) 'No filter means full-hub discovery'
    Assert-True ([IO.Path]::IsPathRooted($result.Route.ReportDirectory)) 'Report path resolves beside settings'
    Assert-True $result.SummaryExists 'Readable summary is saved'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $result.FixtureRoot 'PulseApps.json'))) 'No app manifest is needed'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $result.FixtureRoot 'Install-PulseHubApps.ps1'))) 'No app entry point is needed'
}
Test-Case 'Standalone invocation forwards explicit sites and account selection' {
    $sites = @('https://example.sharepoint.com/sites/sample-6a32ecd0', 'https://example.sharepoint.com/sites/sample-1c59e3c8')
    $result = Invoke-RunnerFixture @{ SiteUrl=$sites; ForceAuthentication=$true }
    Assert-True (-not $result.Error) $result.Error
    Assert-Equal ($result.Route.SiteUrl -join ',') ($sites -join ',') 'Exact target scope'
    Assert-True $result.Route.ForceAuthentication.IsPresent 'Account selection is forwarded'
}
Test-Case 'Standalone invocation forwards CSV and exclusions' {
    $result = Invoke-RunnerFixture @{ SiteListPath='known-sites.csv'; ExcludeHubSite=$true; ExcludeSiteUrl=@('https://example.sharepoint.com/sites/sample-973a0888') }
    Assert-True (-not $result.Error) $result.Error
    Assert-Equal $result.Route.SiteListPath 'known-sites.csv' 'CSV path'
    Assert-True $result.Route.ExcludeHubSite.IsPresent 'Hub exclusion'
    Assert-Equal $result.Route.ExcludeSiteUrl[0] 'https://example.sharepoint.com/sites/sample-973a0888' 'Site exclusion'
}
Test-Case 'Command-line settings override the shared configuration' {
    $reportDirectory = Join-Path $testRoot 'CustomReports'
    $result = Invoke-RunnerFixture @{ HubSiteUrl='https://example.sharepoint.com/sites/sample-08d33503'; AdminUrl='https://example-admin.sharepoint.com'; ClientId=[guid]'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'; ReportDirectory=$reportDirectory }
    Assert-True (-not $result.Error) $result.Error
    Assert-Equal $result.Route.HubSiteUrl 'https://example.sharepoint.com/sites/sample-08d33503' 'Hub override'
    Assert-Equal $result.Route.ReportDirectory $reportDirectory 'Report override'
    Assert-True $result.SummaryExists 'Summary uses the overridden report path'
}
Test-Case 'Install mode is rejected before the workflow is invoked' {
    $result = Invoke-RunnerFixture @{ Mode='Install' }
    Assert-True ([bool]$result.Error) 'Invalid mode must fail'
    Assert-True ($null -eq $result.Route) 'No workflow call for a write mode'
}
Test-Case 'An empty explicit site filter reaches validation instead of being dropped' {
    $result = Invoke-RunnerFixture @{ SiteUrl=@() }
    Assert-True (-not $result.Error) $result.Error
    Assert-True ($null -ne $result.Route.PSObject.Properties['SiteUrl']) 'Module must see the explicitly empty filter'
    Assert-Equal @($result.Route.SiteUrl).Count 0 'No default target expansion in the wrapper'
}
Test-Case 'Workflow errors are reported after the readable summary is saved' {
    $result = Invoke-RunnerFixture -Fail
    Assert-True ($result.Error -like '*Search settings run recorded errors*') 'Failure is visible to the operator'
    Assert-True $result.SummaryExists 'Summary is retained on an assessed failure'
}
Test-Case 'Apply uses the same workflow and forwards WhatIf and account selection' {
    $result = Invoke-RunnerFixture -Options @{ Mode='Apply'; SiteUrl=@('https://example.sharepoint.com/sites/sample-e4263878'); WhatIf=$true; ForceAuthentication=$true }
    Assert-True (-not $result.Error) $result.Error
    Assert-Equal $result.Route.Mode 'DryRun' 'App workflow remains in Plan'
    Assert-Equal $result.Route.SearchMode 'Apply' 'Explicit search Apply'
    Assert-True $result.Route.WhatIf.IsPresent 'WhatIf reaches the shared workflow'
    Assert-True $result.Route.ForceAuthentication.IsPresent 'Account selection is forwarded'
    Assert-True $result.SummaryExists 'WhatIf saves a local summary'
}
Test-Case 'Search entry point forwards the DryRun override with Apply mode' {
    $result=Invoke-RunnerFixture -Options @{Mode='Apply'; DryRun=$true}
    Assert-True (-not $result.Error) $result.Error
    Assert-True $result.Route.DryRun.IsPresent 'DryRun reaches the shared write guard'
    Assert-True $result.SummaryExists 'DryRun still saves a summary'
}
Test-Case 'App entry point forwards the DryRun override with Install mode' {
    $result=Invoke-RunnerFixture -EntryPoint 'Install-PulseHubApps.ps1' -Options @{Mode='Install'; DryRun=$true; ReportDirectory=(Join-Path $testRoot 'AppDryRun')}
    Assert-True (-not $result.Error) $result.Error
    Assert-True $result.Route.DryRun.IsPresent 'App DryRun reaches the shared write guard'
    Assert-True $result.SummaryExists 'App dry run saves a summary'
}
Test-Case 'Explicit DryRun mode is accepted by both entry points' {
    foreach ($entryPoint in @('Install-PulseHubApps.ps1','Set-PulseSearchSettings.ps1')) {
        $result=Invoke-RunnerFixture -EntryPoint $entryPoint -Options @{Mode='DryRun'; ReportDirectory=(Join-Path $testRoot ([guid]::NewGuid().ToString('N')))}
        Assert-True (-not $result.Error) $result.Error
        Assert-Equal $result.Route.Mode 'DryRun' 'Accepted effective app mode'
        Assert-True $result.SummaryExists 'Summary retained'
    }
}
$reportPath = Join-Path $testRoot 'Tests.json'
$cases | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $reportPath -Encoding utf8
$failed = @($cases | Where-Object { -not $_.Passed })
$cases | Format-Table Name,Passed,Error -AutoSize -Wrap
Write-Output ('{0}/{1} standalone entry-point tests passed. Results: {2}' -f ($cases.Count - $failed.Count),$cases.Count,$reportPath)
if ($failed.Count) { throw "$($failed.Count) standalone entry-point tests failed." }



