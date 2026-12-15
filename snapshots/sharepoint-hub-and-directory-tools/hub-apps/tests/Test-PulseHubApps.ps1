#Requires -Version 7.4
<# Offline behavior tests. PnP commands are replaced inside the module scope.
   No PnP module is imported, no authentication occurs, and no tenant is changed. #>
[CmdletBinding()]
param(
    [string]$OutputDirectory = (Join-Path $PSScriptRoot 'TestResults'),
    [string]$InstallerDirectory = (Join-Path (Split-Path -Parent $PSScriptRoot) 'PulseHubApps')
)

class PulseTestContext : System.IDisposable {
    [bool]$Disposed
    [bool]$FailOnDispose
    [void]Dispose() {
        $this.Disposed = $true
        if ($this.FailOnDispose) { throw 'Simulated context disposal failure' }
    }
}

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$InstallerDirectory = (Resolve-Path -LiteralPath $InstallerDirectory -ErrorAction Stop).Path
$module = Import-Module (Join-Path $InstallerDirectory 'PulseHubApps.psm1') -Force -PassThru
$manifestPath = Join-Path $InstallerDirectory 'PulseApps.json'
$apps = @((Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json).apps | Where-Object enabled -eq $true)
$testRoot = Join-Path $OutputDirectory ([guid]::NewGuid().ToString('N'))
$null = New-Item -Path $testRoot -ItemType Directory -Force
# Unpublished production selections have no catalogue ID. Give these test-only
# entries synthetic IDs so the complete selection can be simulated offline.
foreach ($app in $apps) { if (-not $app.appId) { $app.appId = [guid]::NewGuid().ToString() } }
$manifestPath = Join-Path $testRoot 'SimulatedPulseApps.json'
[pscustomobject]@{ schemaVersion = 1; apps = $apps } | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $manifestPath -Encoding utf8
$cases = [System.Collections.Generic.List[object]]::new()

$mockModule = New-Module -Name PulseHubAppTestMocks -ScriptBlock {
    $script:Fixture = $null
    function script:Connect-PnPOnline {
        [CmdletBinding()]
        param($Url, $ClientId, [switch]$Interactive, [switch]$ReturnConnection, [switch]$ValidateConnection, [switch]$ForceAuthentication)
        $script:Fixture.ConnectCalls.Add($Url)
        if ($ForceAuthentication) { $script:Fixture.AccountPrompts.Add($Url) }
        if ($Url -like 'https://example-admin.sharepoint.com' -and $ValidateConnection) { throw 'The admin endpoint must be validated through the actual Tenant API.' }
        if ($Url -in $script:Fixture.FailedConnections) {
            $PSCmdlet.WriteError([System.Management.Automation.ErrorRecord]::new(
                [InvalidOperationException]::new('Simulated non-terminating connection failure'),
                'OfflineConnectionFailure', [System.Management.Automation.ErrorCategory]::ConnectionError, $Url))
            return
        }
        $actualUrl = if ($script:Fixture.ConnectionOverrides.ContainsKey($Url)) { $script:Fixture.ConnectionOverrides[$Url] } else { $Url }
        $context = [PulseTestContext]::new()
        $context.FailOnDispose = $script:Fixture.FailOnDispose
        $script:Fixture.Contexts.Add($context)
        [pscustomobject]@{ Url = $actualUrl; Context = $context }
    }
    function script:Get-PnPHubSite {
        [CmdletBinding()]param($Identity, $Connection)
        if ($script:Fixture.DenyHubDiscovery) { throw 'Access denied to the hub administration API.' }
        [pscustomobject]@{ SiteUrl = $script:Fixture.Hub; ID = $script:Fixture.HubId; SiteId = $script:Fixture.HubSiteId }
    }
    function script:Get-PnPHubSiteChild {
        [CmdletBinding()]param($Identity, $Connection)
        $script:Fixture.MembershipReads++
        $script:Fixture.Members
    }
    function script:Get-PnPSite {
        [CmdletBinding()]param($Includes, $Connection)
        if (-not $script:Fixture.SiteReads.ContainsKey($Connection.Url)) { $script:Fixture.SiteReads[$Connection.Url] = 0 }
        $script:Fixture.SiteReads[$Connection.Url]++
        $hubId = if ($script:Fixture.HubOverrides.ContainsKey($Connection.Url)) { $script:Fixture.HubOverrides[$Connection.Url] } else { $script:Fixture.HubId }
        if ($script:Fixture.LeaveAfterSiteRead.ContainsKey($Connection.Url) -and
            $script:Fixture.SiteReads[$Connection.Url] -gt $script:Fixture.LeaveAfterSiteRead[$Connection.Url]) {
            $hubId = '00000000-0000-0000-0000-000000000000'
        }
        if ($script:Fixture.LeaveAfterInstalls.ContainsKey($Connection.Url) -and
            @($script:Fixture.InstallCalls | Where-Object SiteUrl -eq $Connection.Url).Count -ge $script:Fixture.LeaveAfterInstalls[$Connection.Url]) {
            $hubId = '00000000-0000-0000-0000-000000000000'
        }
        $siteUrl = if ($script:Fixture.SiteUrlOverrides.ContainsKey($Connection.Url)) { $script:Fixture.SiteUrlOverrides[$Connection.Url] } else { $Connection.Url }
        [pscustomobject]@{ Url = $siteUrl; Id = $script:Fixture.HubSiteId; HubSiteId = $hubId; IsHubSite = ($Connection.Url -eq $script:Fixture.Hub -and $script:Fixture.HubRegistered) }
    }
    function script:Get-PnPWeb {
        [CmdletBinding()]param($Includes, $Connection)
        $permissions = [pscustomobject]@{ Allowed = ($Connection.Url -notin $script:Fixture.ReadOnlySites) }
        $permissions | Add-Member -MemberType ScriptMethod -Name Has -Value { param($PermissionName) [bool]$this.Allowed }
        [pscustomobject]@{ Url = $Connection.Url; EffectiveBasePermissions = $permissions }
    }
    function script:Get-PnPPropertyBag {
        [CmdletBinding()]param($Key, $Connection)
        if ($Key -ne 'SRCH_SB_SET_SITE') { throw 'Unexpected search setting key.' }
        $script:Fixture.SearchReads.Add($Connection.Url)
        if ($Connection.Url -in $script:Fixture.FailedSearchSites) { Write-Error 'Simulated search setting access denied'; return }
        if ($script:Fixture.SearchSettings.ContainsKey($Connection.Url)) { return $script:Fixture.SearchSettings[$Connection.Url] }
        return $null
    }
    function script:Set-PnPSearchSettings { throw 'Search settings must remain read-only in every main-script mode.' }
    function script:Set-PnPPropertyBag { throw 'Property bag writes are forbidden in the search preview.' }
    function script:Set-PnPTenantSite { throw 'Tenant site setting writes are forbidden in the search preview.' }
    function script:Get-PnPApp {
        [CmdletBinding()]param($Identity, $Scope, $Connection)
        $script:Fixture.AppReads.Add($Connection.Url)
        if ($Scope -ne 'Tenant') { throw 'Test expected explicit Tenant scope.' }
        if (-not $Identity) { return $script:Fixture.Catalogue }
        $found = @($script:Fixture.Catalogue | Where-Object { [string]$_.Id -eq [string]$Identity })
        if ($found.Count -ne 1) { return $found }
        $app = $found[0]
        $key = $Connection.Url + '|' + $Identity
        if ($script:Fixture.Pending.ContainsKey($key)) {
            $script:Fixture.Pending[$key]--
            if ($script:Fixture.Pending[$key] -le 0) {
                $script:Fixture.Installed[$key] = $app.AppCatalogVersion
                $script:Fixture.Pending.Remove($key)
            }
        }
        $catalogueVersion = if ($script:Fixture.VersionOverrides.ContainsKey($key)) { $script:Fixture.VersionOverrides[$key] } else { $app.AppCatalogVersion }
        [pscustomobject]@{
            Id = $app.Id; Title = $app.Title; AppCatalogVersion = $catalogueVersion
            Deployed = $app.Deployed; IsClientSideSolution = $app.IsClientSideSolution
            InstalledVersion = if ($script:Fixture.Installed.ContainsKey($key)) { $script:Fixture.Installed[$key] } else { $null }
        }
    }
    function script:Install-PnPApp {
        [CmdletBinding()]param($Identity, $Scope, $Connection)
        if ($Scope -ne 'Tenant' -or $null -eq $Connection) { throw 'Install must use explicit tenant scope and a site connection.' }
        $script:Fixture.InstallCalls.Add([pscustomobject]@{ SiteUrl = $Connection.Url; AppId = [string]$Identity })
        $key = $Connection.Url + '|' + $Identity
        if ($key -in $script:Fixture.FailedInstalls) {
            $PSCmdlet.WriteError([System.Management.Automation.ErrorRecord]::new(
                [InvalidOperationException]::new('Simulated non-terminating installation failure'),
                'OfflineInstallFailure', [System.Management.Automation.ErrorCategory]::InvalidOperation, $Identity))
            return
        }
        if ($script:Fixture.NeverComplete) { return }
        $script:Fixture.Pending[$key] = $script:Fixture.CompletionReads
    }
    function script:Uninstall-PnPApp {
        [CmdletBinding()]param($Identity, $Scope, $Connection)
        if ($Scope -ne 'Tenant' -or $null -eq $Connection) { throw 'Uninstall must use explicit tenant scope and a site connection.' }
        $script:Fixture.UninstallCalls.Add([pscustomobject]@{ SiteUrl = $Connection.Url; AppId = [string]$Identity })
        if (-not $script:Fixture.NeverComplete) { $script:Fixture.Installed.Remove($Connection.Url + '|' + $Identity) }
    }
    Export-ModuleMember -Function Connect-PnPOnline, Get-PnPHubSite, Get-PnPHubSiteChild,
        Get-PnPSite, Get-PnPWeb, Get-PnPPropertyBag, Set-PnPSearchSettings, Set-PnPPropertyBag,
        Set-PnPTenantSite, Get-PnPApp, Install-PnPApp, Uninstall-PnPApp
}
# A separate mock module keeps its script state when the real helper is called.
& $module { param($Mocks) Import-Module $Mocks -Force } $mockModule

function New-Fixture {
    $catalogue = @(
        foreach ($app in $apps) {
            [pscustomobject]@{ Id = $app.appId; Title = $app.expectedTitle; AppCatalogVersion = '1.2.3.4'; Deployed = $true; IsClientSideSolution = $true }
        }
        [pscustomobject]@{ Id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'; Title = 'Unrelated catalogue app'; AppCatalogVersion = '9.9.9.9'; Deployed = $true; IsClientSideSolution = $true }
    )
    @{
        Hub = 'https://example.sharepoint.com/sites/sample-6a32ecd0'
        HubId = '11111111-1111-1111-1111-111111111111'
        HubSiteId = '11111111-1111-1111-1111-111111111111'
        Members = @('https://example.sharepoint.com/sites/sample-0fd982a2', 'https://example.sharepoint.com/sites/sample-b9df5c3b')
        Catalogue = $catalogue; Installed = @{}; Pending = @{}; CompletionReads = 1; NeverComplete = $false
        HubOverrides = @{}; VersionOverrides = @{}; ConnectionOverrides = @{}
        FailedConnections = @(); FailedInstalls = @(); MembershipReads = 0; DenyHubDiscovery = $false
        ReadOnlySites = @(); HubRegistered = $true
        SiteReads = @{}; LeaveAfterSiteRead = @{}; SiteUrlOverrides = @{}; FailOnDispose = $false
        LeaveAfterInstalls = @{}; SearchSettings = @{}; FailedSearchSites = @()
        SearchReads = [System.Collections.Generic.List[string]]::new()
        AppReads = [System.Collections.Generic.List[string]]::new()
        Contexts = [System.Collections.Generic.List[object]]::new()
        ConnectCalls = [System.Collections.Generic.List[string]]::new()
        AccountPrompts = [System.Collections.Generic.List[string]]::new()
        InstallCalls = [System.Collections.Generic.List[object]]::new()
        UninstallCalls = [System.Collections.Generic.List[object]]::new()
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
function Invoke-Run {
    param($Fixture, [hashtable]$Options = @{})
    & $mockModule { param($Fixture) $script:Fixture = $Fixture } $Fixture
    $parameters = @{ ReportDirectory = $testRoot; PollIntervalSeconds = 1; VerificationTimeoutSeconds = 1 }
    if (-not ($Options.ContainsKey('SearchOnly') -and $Options['SearchOnly'])) { $parameters.ManifestPath = $manifestPath }
    foreach ($name in $Options.Keys) { $parameters[$name] = $Options[$name] }
    Invoke-PulseHubApps @parameters 6>$null
}
function Test-Case {
    param([string]$Name, [scriptblock]$Body)
    try { & $Body; $cases.Add([pscustomobject]@{ Name = $Name; Passed = $true; Error = '' }) }
    catch { $cases.Add([pscustomobject]@{ Name = $Name; Passed = $false; Error = $_.Exception.Message }) }
}
function New-ProvidedSiteList {
    param([string[]]$Sites)
    $path = Join-Path $testRoot ('ProvidedSites-' + [guid]::NewGuid().ToString('N') + '.csv')
    $Sites | ForEach-Object { [pscustomobject]@{ SiteUrl = $_ } } | Export-Csv -LiteralPath $path -NoTypeInformation
    return $path
}

Test-Case 'Manifest includes the selected core and new solution packages' {
    foreach ($key in @('contact','admin','footer','banner','search','homepage-quick-links','query-bridge')) {
        Assert-True ($key -in $apps.key) "Selection contains $key"
    }
    Assert-Equal @($apps | Where-Object key -eq 'search').Count 1 'All four Search parts share one solution'
    Assert-True ($apps[0].appId -ne $apps[1].appId) 'Contact and Admin must have distinct solution IDs'
}
Test-Case 'The two new app keys support exact targeted installs without other apps' {
    $f=New-Fixture
    $s=Invoke-Run $f @{Mode='Install'; AppKey=@('homepage-quick-links','query-bridge'); SiteUrl=@($f.Members[0]); RequireAllApps=$true}
    Assert-True (-not $s.HasFailures) $s.FatalError
    Assert-Equal $s.Installed 2 'Two selected new packages'
    $expectedIds=@($apps | Where-Object key -in @('homepage-quick-links','query-bridge') | ForEach-Object appId)
    Assert-Equal @($f.InstallCalls | Where-Object AppId -notin $expectedIds).Count 0 'No other app is touched'
}
Test-Case 'Plan discovers members plus hub, without installing anything' {
    $f = New-Fixture
    $s = Invoke-Run $f
    Assert-True (-not $s.HasFailures) $s.FatalError
    Assert-Equal $s.TargetSiteCount 3 'Target count'
    Assert-Equal $s.PlannedInstalls (3 * ($apps.Count - 1) + 1) 'Only Operations plans Admin'
    $adminRows = @(Import-Csv $s.ResultsPath | Where-Object AppKey -eq 'admin')
    Assert-Equal @($adminRows | Where-Object Status -eq 'OutsideAppScope').Count 2 'Admin is skipped on the hub and other member'
    Assert-Equal $f.InstallCalls.Count 0 'Plan must not install'
}
Test-Case 'Inventory checks catalogue without enumerating or changing target sites' {
    $f = New-Fixture
    $s = Invoke-Run $f @{ Mode = 'Inventory' }
    Assert-True (-not $s.HasFailures) $s.FatalError
    Assert-Equal $f.MembershipReads 0 'Inventory must not enumerate sites'
    Assert-Equal $f.ConnectCalls.Count 1 'Inventory connects only to the hub catalogue view'
    Assert-Equal @(Import-Csv (Join-Path $s.ReportDirectory 'SelectedApps.csv')).Count $apps.Count 'Only Pulse selections in selection report'
    Assert-Equal $f.InstallCalls.Count 0 'Inventory must not install'
}
Test-Case 'Missing catalogue app is skipped and the other selected apps continue' {
    $f = New-Fixture
    $f.Catalogue = @($f.Catalogue | Where-Object Id -ne $apps[0].appId)
    $s = Invoke-Run $f @{ Mode = 'Install' }
    Assert-True (-not $s.HasFailures) $s.FatalError
    Assert-True $s.HasWarnings 'Expected missing app must be visible as a warning'
    Assert-Equal $s.Installed (3 * ($apps.Count - 2) + 1) 'Other apps are installed on all sites and Admin on Operations'
    Assert-Equal $s.SkippedUnavailableApps 3 'Missing app has one skipped result per site'
    Assert-Equal @($f.InstallCalls | Where-Object AppId -eq $apps[0].appId).Count 0 'Missing app is never submitted'
}
Test-Case 'Inventory reports unresolved identities for correction' {
    $f = New-Fixture
    $f.Catalogue[0].Title = 'Old combined Contact and Admin package'
    $s = Invoke-Run $f @{ Mode = 'Inventory' }
    Assert-Equal $s.UnresolvedApps 1 'Title mismatch must be visible'
    Assert-True (-not $s.HasFailures) 'Inventory should still return reports'
}
Test-Case 'Unpublished selection without catalogue ID is logged and skipped' {
    $f = New-Fixture
    $missingConfig = Get-Content -Raw -LiteralPath $manifestPath | ConvertFrom-Json
    $missingConfig.apps[0].appId = $null
    $missingPath = Join-Path $testRoot 'UnpublishedPulseApps.json'
    $missingConfig | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $missingPath -Encoding utf8
    $inventory = Invoke-Run $f @{ Mode = 'Inventory'; ManifestPath = $missingPath }
    Assert-Equal $inventory.UnresolvedApps 1 'Unset catalogue ID is reported'
    $install = Invoke-Run $f @{ Mode = 'Install'; ManifestPath = $missingPath }
    Assert-True (-not $install.HasFailures) $install.FatalError
    Assert-Equal $install.SkippedUnavailableApps 3 'Unset ID is skipped on every site'
    Assert-Equal $install.Installed (3 * ($apps.Count - 2) + 1) 'Ready in-scope apps continue'
    Assert-Equal @($f.InstallCalls | Where-Object AppId -eq $apps[0].appId).Count 0 'No substitution of source solution ID'
}
Test-Case 'Uploaded but undeployed app is skipped while other apps continue' {
    $f = New-Fixture
    $f.Catalogue[2].Deployed = $false
    $s = Invoke-Run $f @{ Mode = 'Install' }
    Assert-True (-not $s.HasFailures) $s.FatalError
    Assert-Equal $s.SkippedUnavailableApps 3 'Undeployed app is skipped per site'
    Assert-Equal $s.Installed (3 * ($apps.Count - 2) + 1) 'Ready in-scope apps still install'
    Assert-Equal @($f.InstallCalls | Where-Object AppId -eq $apps[2].appId).Count 0 'Undeployed app is not installed'
}
Test-Case 'Invalid app type is logged as an error without being installed' {
    $f = New-Fixture
    $f.Catalogue[0].IsClientSideSolution = $false
    $s = Invoke-Run $f @{ Mode = 'Install' }
    Assert-True $s.HasFailures 'Unexpected app type must be reported as a real error'
    Assert-Equal $s.FailedActions 3 'Invalid identity recorded per target'
    Assert-Equal @($f.InstallCalls | Where-Object AppId -eq $apps[0].appId).Count 0 'Invalid app is never installed'
    Assert-Equal $s.Installed (3 * ($apps.Count - 2) + 1) 'Other valid in-scope entries continue'
}
Test-Case 'Pilot installs only missing selected app and skips older installed app' {
    $f = New-Fixture
    $f.Installed[$f.Members[0] + '|' + $apps[0].appId] = '1.0.0.0'
    $s = Invoke-Run $f @{ Mode = 'Install'; AppKey = @('contact','admin'); SiteUrl = @($f.Members[0]) }
    Assert-True (-not $s.HasFailures) $s.FatalError
    Assert-Equal $s.Installed 1 'Missing Admin app installed'
    Assert-Equal $s.AlreadyInstalled 1 'Existing Contact app skipped'
    Assert-Equal $f.InstallCalls.Count 1 'Exactly one mutating command'
    Assert-Equal $f.InstallCalls[0].AppId $apps[1].appId 'Only the selected missing app is installed'
    $rows = @(Import-Csv $s.ResultsPath)
    Assert-Equal $rows[0].UpgradeAvailable 'True' 'Older app is reported without upgrading'
}
Test-Case 'Install succeeds for the complete selection and never touches unrelated catalogue app' {
    $f = New-Fixture
    $s = Invoke-Run $f @{ Mode = 'Install'; SiteUrl = @($f.Members[0]) }
    Assert-True (-not $s.HasFailures) $s.FatalError
    Assert-Equal $s.Installed $apps.Count 'One install per selected package'
    Assert-Equal @($f.InstallCalls | Where-Object AppId -eq 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa').Count 0 'Unrelated app is never installed'
    $again = Invoke-Run $f @{ Mode = 'Install'; SiteUrl = @($f.Members[0]) }
    Assert-Equal $again.AlreadyInstalled $apps.Count 'Rerun reads actual installed state'
    Assert-Equal $f.InstallCalls.Count $apps.Count 'Rerun does not repeat installs'
}
Test-Case 'WhatIf suppresses app changes while preserving local reports' {
    $f = New-Fixture
    $s = Invoke-Run $f @{ Mode = 'Install'; WhatIf = $true }
    Assert-True (-not $s.HasFailures) $s.FatalError
    Assert-Equal $f.InstallCalls.Count 0 'WhatIf must not install'
    Assert-Equal @(Import-Csv $s.ResultsPath | Where-Object Status -eq 'WhatIf').Count (3 * ($apps.Count - 1) + 1) 'WhatIf report includes in-scope actions'
    Assert-True (Test-Path $s.SummaryPath) 'WhatIf summary must exist'
}
Test-Case 'Admin cannot be installed on a different site even when selected explicitly' {
    $f = New-Fixture
    $s = Invoke-Run $f @{ Mode = 'Install'; AppKey = @('admin'); SiteUrl = @($f.Members[1]) }
    Assert-True (-not $s.HasFailures) $s.FatalError
    Assert-Equal (Import-Csv $s.ResultsPath).Status 'OutsideAppScope' 'Dry run and Install share the Admin site policy'
    Assert-Equal $f.InstallCalls.Count 0 'No Admin installation outside Operations'
}
Test-Case 'Admin preview and write suppression preserve all site installs' {
    $f = New-Fixture
    $adminId = ($apps | Where-Object key -eq 'admin').appId
    $f.Installed[$f.Members[0] + '|' + $adminId] = '1.2.3.0'
    $f.Installed[$f.Members[1] + '|' + $adminId] = '1.2.3.0'
    $f.FailedConnections = @($f.Members[0])
    $plan = Invoke-Run $f @{ Mode = 'PreviewAdminRemoval' }
    Assert-True (-not $plan.HasFailures) $plan.FatalError
    Assert-Equal $plan.PlannedRemovals 1 'Only the installed non-Operations site is planned'
    Assert-Equal $plan.AlreadyAbsent 1 'The hub is already clear'
    $rows = Import-Csv $plan.ResultsPath
    Assert-Equal ($rows | Where-Object SiteUrl -eq $f.Members[0]).Status 'ProtectedSite' 'Operations is protected without connecting'
    Assert-Equal $f.SearchReads.Count 0 'Cleanup requires no search reads'
    $dryRun = Invoke-Run $f @{ Mode = 'RemoveAdmin'; DryRun = $true }
    Assert-Equal $dryRun.PlannedRemovals 1 'DryRun selects a removal preview'
    $whatIf = Invoke-Run $f @{ Mode = 'RemoveAdmin'; WhatIf = $true }
    Assert-Equal $whatIf.WhatIfActions 1 'WhatIf reports a suppressed removal'
    Assert-Equal $f.UninstallCalls.Count 0 'Every preview path leaves the apps installed'
    Assert-True ((Format-PulseRunSummary $plan) -match 'Would remove: 1') 'Terminal summary reports planned removals'
}
Test-Case 'Admin cleanup removes only the Admin app on the hub and other member and can be rerun' {
    $f = New-Fixture
    $adminId = ($apps | Where-Object key -eq 'admin').appId
    $contactId = ($apps | Where-Object key -eq 'contact').appId
    $protectedKey = $f.Members[0] + '|' + $adminId
    $contactKey = $f.Members[1] + '|' + $contactId
    foreach ($site in @($f.Hub) + $f.Members) { $f.Installed[$site + '|' + $adminId] = '1.2.3.0' }
    $f.Installed[$contactKey] = '1.2.3.0'
    $s = Invoke-Run $f @{ Mode = 'RemoveAdmin' }
    Assert-True (-not $s.HasFailures) $s.FatalError
    Assert-Equal $s.Removed 2 'Both site removals are verified'
    Assert-Equal $f.UninstallCalls.Count 2 'Exactly one request per installed target site'
    Assert-Equal @($f.UninstallCalls | Where-Object AppId -ne $adminId).Count 0 'No other app identity was submitted'
    Assert-True ($f.Installed.ContainsKey($protectedKey)) 'Operations retains the Admin app'
    Assert-True ($f.Installed.ContainsKey($contactKey)) 'Contact app stays installed'
    $again = Invoke-Run $f @{ Mode = 'RemoveAdmin' }
    Assert-Equal $again.AlreadyAbsent 2 'Rerun finds both removals already done'
    Assert-Equal $f.UninstallCalls.Count 2 'Rerun does not submit duplicate uninstalls'
}
Test-Case 'Admin removal rechecks hub membership and reports unverified removal as a failure' {
    $f = New-Fixture
    $adminId = ($apps | Where-Object key -eq 'admin').appId
    $target = $f.Members[1]
    $f.Installed[$target + '|' + $adminId] = '1.2.3.0'
    $f.LeaveAfterSiteRead[$target] = 1
    $s = Invoke-Run $f @{ Mode = 'RemoveAdmin'; SiteUrl = @($target) }
    Assert-Equal $s.SkippedNotInHub 1 'A late hub departure is reported'
    Assert-Equal $f.UninstallCalls.Count 0 'A site that left is protected'
    $f.LeaveAfterSiteRead.Clear()
    $f.NeverComplete = $true
    $s = Invoke-Run $f @{ Mode = 'RemoveAdmin'; SiteUrl = @($target) }
    Assert-True $s.HasFailures 'Unverified removal fails'
    Assert-Equal $s.Removed 0 'Unverified removal is not counted'
    Assert-Equal $f.UninstallCalls.Count 1 'Uninstall is submitted once'
}
Test-Case 'Explicit site outside the hub is skipped before any installs' {
    $f = New-Fixture
    $outsider = 'https://example.sharepoint.com/sites/sample-727fbd22'
    $f.HubOverrides[$outsider] = '99999999-9999-9999-9999-999999999999'
    $s = Invoke-Run $f @{ Mode = 'Install'; SiteUrl = @($outsider) }
    Assert-Equal $s.SkippedNotInHub $apps.Count 'Non-member pilot must be skipped'
    Assert-Equal $f.InstallCalls.Count 0 'Non-member must not be touched'
}
Test-Case 'Site that has left the hub is skipped with a warning result' {
    $f = New-Fixture
    $f.HubOverrides[$f.Members[0]] = '22222222-2222-2222-2222-222222222222'
    $s = Invoke-Run $f @{ Mode = 'Install'; SiteUrl = @($f.Members[0]) }
    Assert-Equal $s.SkippedNotInHub $apps.Count 'Each selected app records the hub exclusion'
    Assert-True (-not $s.HasFailures) 'Non-member is skipped as a warning'
    Assert-Equal $f.InstallCalls.Count 0 'Revalidated non-member must not be changed'
}
Test-Case 'Non-terminating connection failure cannot reuse the previous site' {
    $f = New-Fixture
    $f.FailedConnections = @($f.Members[1])
    $s = Invoke-Run $f @{ Mode = 'Install'; ExcludeHubSite = $true }
    Assert-Equal $s.Installed $apps.Count 'First member succeeds'
    Assert-Equal $s.FailedActions $apps.Count 'Second member records connection failures'
    Assert-Equal $f.InstallCalls.Count $apps.Count 'No duplicate installs against previous context'
    Assert-Equal @($f.InstallCalls | Where-Object SiteUrl -eq $f.Members[1]).Count 0 'Failed target has no installs'
}
Test-Case 'Wrong returned connection URL blocks installation' {
    $f = New-Fixture
    $f.ConnectionOverrides[$f.Members[0]] = $f.Members[1]
    $s = Invoke-Run $f @{ Mode = 'Install'; AppKey = @('contact'); SiteUrl = @($f.Members[0]) }
    Assert-Equal $s.FailedActions 1 'Wrong context must fail'
    Assert-Equal $f.InstallCalls.Count 0 'Wrong context cannot mutate'
}
Test-Case 'Non-terminating install error is recorded as failure and is not retried blindly' {
    $f = New-Fixture
    $f.FailedInstalls = @($f.Members[0] + '|' + $apps[0].appId)
    $s = Invoke-Run $f @{ Mode = 'Install'; AppKey = @('contact'); SiteUrl = @($f.Members[0]) }
    Assert-Equal $s.FailedActions 1 'Failed install must not report success'
    Assert-Equal $s.Installed 0 'No false Installed result'
    Assert-Equal $f.InstallCalls.Count 1 'Mutating command is submitted once'
}
Test-Case 'Asynchronous installation is polled until verified' {
    $f = New-Fixture
    $f.CompletionReads = 2
    $s = Invoke-Run $f @{ Mode = 'Install'; AppKey = @('contact'); SiteUrl = @($f.Members[0]); VerificationTimeoutSeconds = 4 }
    Assert-Equal $s.Installed 1 'Delayed install must be verified'
    Assert-Equal (Import-Csv $s.ResultsPath).InstalledAfter '1.2.3.4' 'Verified version is recorded'
}
Test-Case 'Unverified installation times out without claiming success' {
    $f = New-Fixture
    $f.NeverComplete = $true
    $s = Invoke-Run $f @{ Mode = 'Install'; AppKey = @('contact'); SiteUrl = @($f.Members[0]) }
    Assert-Equal $s.FailedActions 1 'Unverified install must fail'
    Assert-Equal $s.Installed 0 'Unverified install must not be marked installed'
}
Test-Case 'Zero installed version is treated as missing' {
    $f = New-Fixture
    $f.Installed[$f.Members[0] + '|' + $apps[0].appId] = '0.0.0.0'
    $s = Invoke-Run $f @{ Mode = 'Install'; AppKey = @('contact'); SiteUrl = @($f.Members[0]) }
    Assert-Equal $s.Installed 1 'Zero version must not cause a skip'
}
Test-Case 'Catalogue version change after preflight prevents an install' {
    $f = New-Fixture
    $f.VersionOverrides[$f.Members[0] + '|' + $apps[0].appId] = '2.0.0.0'
    $s = Invoke-Run $f @{ Mode = 'Install'; AppKey = @('contact'); SiteUrl = @($f.Members[0]) }
    Assert-Equal $s.FailedActions 1 'Catalogue drift must be visible'
    Assert-Equal $f.InstallCalls.Count 0 'Changed catalogue version must not be installed'
}
Test-Case 'Hub exclusion, site exclusion, and duplicate membership are respected' {
    $f = New-Fixture
    $f.Members += $f.Members[0] + '/'
    $s = Invoke-Run $f @{ ExcludeHubSite = $true; ExcludeSiteUrl = @($f.Members[1]); AppKey = @('search') }
    Assert-Equal $s.TargetSiteCount 1 'Duplicate member and exclusions must be resolved'
    Assert-Equal $s.PlannedInstalls 1 'Single Search solution planned'
}
Test-Case 'Invalid app selection is rejected before authentication' {
    $f = New-Fixture
    $threw = $false
    try { $null = Invoke-Run $f @{ AppKey = @('all-catalogue-apps') } } catch { $threw = $true }
    Assert-True $threw 'Unknown keys must fail'
    Assert-Equal $f.ConnectCalls.Count 0 'Invalid selection must not authenticate'
}
Test-Case 'Cross-tenant target is rejected before authentication' {
    $f = New-Fixture
    $threw = $false
    try { $null = Invoke-Run $f @{ SiteUrl = @('https://example.sharepoint.com/sites/sample-e31ab643') } } catch { $threw = $true }
    Assert-True $threw 'Cross-tenant URL must fail'
    Assert-Equal $f.ConnectCalls.Count 0 'Invalid target must not authenticate'
}
Test-Case 'Denied hub administration API stops before target sites or installs' {
    $f = New-Fixture
    $f.DenyHubDiscovery = $true
    $s = Invoke-Run $f @{ Mode = 'Install' }
    Assert-True $s.HasFailures 'Denied discovery must fail'
    Assert-Equal $s.FatalStage 'DiscoverHubSites' 'Failure stage distinguishes admin API access from regular site validation'
    Assert-Equal $f.InstallCalls.Count 0 'No installs after denied discovery'
}
Test-Case 'Dry run continues with available apps and logs all expected catalogue skips' {
    $f = New-Fixture
    $f.Catalogue = @($f.Catalogue | Where-Object Id -ne $apps[0].appId)
    $f.Catalogue[1].Deployed = $false
    $s = Invoke-Run $f
    Assert-True (-not $s.HasFailures) $s.FatalError
    Assert-Equal $s.PlannedInstalls (3 * ($apps.Count - 3) + 1) 'Available selections follow the Admin site scope'
    Assert-Equal $s.SkippedUnavailableApps 6 'Both unavailable selections logged per site'
    Assert-Equal $f.InstallCalls.Count 0 'Dry run never installs'
}
Test-Case 'RequireAllApps retains optional strict preflight behavior' {
    $f = New-Fixture
    $f.Catalogue = @($f.Catalogue | Where-Object Id -ne $apps[0].appId)
    $s = Invoke-Run $f @{ Mode = 'Install'; RequireAllApps = $true }
    Assert-True $s.HasFailures 'Strict mode must stop on a missing selection'
    Assert-Equal $f.InstallCalls.Count 0 'Strict mode makes no site changes'
}
Test-Case 'Site list supports normal site-owner execution without admin discovery' {
    $f = New-Fixture
    $f.HubSiteId = $f.HubId
    $f.DenyHubDiscovery = $true
    $path = New-ProvidedSiteList $f.Members
    $s = Invoke-Run $f @{ SiteListPath = $path }
    Assert-True (-not $s.HasFailures) $s.FatalError
    Assert-Equal $s.TargetSource 'ProvidedSiteList' 'Site list target mode'
    Assert-Equal $s.TargetSiteCount 3 'Provided members plus hub'
    Assert-Equal $f.MembershipReads 0 'No tenant enumeration'
    Assert-Equal @($f.ConnectCalls | Where-Object { $_ -like '*-admin.sharepoint.com' }).Count 0 'No admin URL connection'
    Assert-Equal $f.InstallCalls.Count 0 'Site-list dry run is read-only'
}
Test-Case 'Site list still rejects non-member sites before any app installation' {
    $f = New-Fixture
    $f.HubSiteId = $f.HubId
    $outsider = 'https://example.sharepoint.com/sites/sample-91412fd8'
    $f.HubOverrides[$outsider] = '99999999-9999-9999-9999-999999999999'
    $path = New-ProvidedSiteList @($f.Members[0], $outsider)
    $s = Invoke-Run $f @{ Mode = 'Install'; SiteListPath = $path; ExcludeHubSite = $true }
    Assert-Equal $s.Installed $apps.Count 'Valid provided site succeeds'
    Assert-Equal $s.SkippedNotInHub $apps.Count 'Non-member is skipped'
    Assert-Equal @($f.InstallCalls | Where-Object SiteUrl -eq $outsider).Count 0 'No mutation outside hub'
}
Test-Case 'Read-only access is reported as insufficient for installation and batch continues' {
    $f = New-Fixture
    $f.ReadOnlySites = @($f.Members[0])
    $s = Invoke-Run $f @{ Mode = 'Install'; ExcludeHubSite = $true }
    Assert-True $s.HasFailures 'Insufficient site permissions are a real reported error'
    Assert-Equal $s.FailedSites 1 'Permission failure recorded in site report'
    Assert-Equal $s.FailedActions $apps.Count 'App results show the site permission issue'
    Assert-Equal $s.Installed ($apps.Count - 1) 'Other member receives its in-scope apps'
    Assert-Equal @($f.InstallCalls | Where-Object SiteUrl -eq $f.Members[0]).Count 0 'No install attempted on read-only site'
}
Test-Case 'Site list requires the configured hub to be registered' {
    $f = New-Fixture
    $f.HubRegistered = $false
    $path = New-ProvidedSiteList $f.Members
    $s = Invoke-Run $f @{ Mode = 'Install'; SiteListPath = $path }
    Assert-True $s.HasFailures 'Unregistered hub must be rejected'
    Assert-Equal $f.InstallCalls.Count 0 'No mutation after hub validation failure'
}
Test-Case 'Log write failure on a skipped entry stops before the next install' {
    $f = New-Fixture
    $f.Catalogue = @($f.Catalogue | Where-Object Id -ne $apps[0].appId)
    & $module {
        $script:SavedResultWriter = (Get-Command Write-PulseResult).ScriptBlock
        function script:Write-PulseResult { param($Result, $Results, [string]$Path) throw 'Simulated report write failure' }
    }
    try {
        $s = Invoke-Run $f @{ Mode = 'Install'; SiteUrl = @($f.Members[0]) }
        Assert-True $s.HasFailures 'Lost reporting must stop the run'
        Assert-True ($s.FatalError -like '*report write failure*') 'Write failure must be preserved'
        Assert-Equal $f.InstallCalls.Count 0 'No next install after a skipped-entry log fails'
    } finally {
        & $module { Set-Item -Path Function:script:Write-PulseResult -Value $script:SavedResultWriter }
    }
}
Test-Case 'Explicit one-app one-site command avoids hub discovery and never adds the hub' {
    $f = New-Fixture
    $f.DenyHubDiscovery = $true
    $s = Invoke-Run $f @{ Mode = 'Install'; AppKey = @('admin'); SiteUrl = @($f.Members[0]) }
    Assert-True (-not $s.HasFailures) $s.FatalError
    Assert-Equal $s.TargetSource 'ExplicitSites' 'Explicit target source is recorded'
    Assert-Equal $s.TargetSiteCount 1 'Hub must not be implicitly installed for an explicit member'
    Assert-Equal $s.Installed 1 'Exactly one site/app is installed'
    Assert-Equal $f.InstallCalls[0].SiteUrl $f.Members[0] 'Exact requested target'
    Assert-Equal $f.InstallCalls[0].AppId $apps[1].appId 'Exact requested Admin app'
    Assert-Equal $f.MembershipReads 0 'No tenant enumeration for selected sites'
    Assert-Equal @($f.ConnectCalls | Where-Object { $_ -like '*-admin.sharepoint.com' }).Count 0 'No admin connection'
}
Test-Case 'Automatic hub discovery keeps hub registration and site IDs distinct' {
    $f = New-Fixture
    $f.HubSiteId = '55555555-5555-5555-5555-555555555555'
    $s = Invoke-Run $f
    Assert-True (-not $s.HasFailures) $s.FatalError
    Assert-Equal $s.TargetSiteCount 3 'Automatic mode validates the hub site ID and member hub IDs separately'
}
Test-Case 'Account selection is forced initially but not for every target site' {
    $f = New-Fixture
    $s = Invoke-Run $f @{ ForceAuthentication = $true }
    Assert-True (-not $s.HasFailures) $s.FatalError
    Assert-Equal $f.AccountPrompts.Count 2 'Only initial catalogue and admin connections force account selection'
}
Test-Case 'Terminal summary matches the run totals and does not contact SharePoint' {
    $f = New-Fixture
    $f.Catalogue = @($f.Catalogue | Where-Object Id -ne $apps[0].appId)
    $s = Invoke-Run $f
    $connections = $f.ConnectCalls.Count
    $display = Format-PulseRunSummary -Summary $s
    Assert-True ($display -match ('Would install: ' + (3 * ($apps.Count - 2) + 1))) 'Planned total includes in-scope apps'
    Assert-True ($display -match 'Unavailable app skips: 3') 'Skipped total must match real result rows'
    Assert-True ($display -match 'Selections not ready:') 'Missing catalogue selection is explained'
    Assert-True ($display -match 'All directly associated hub sites') 'Default scope is explicit'
    Assert-Equal $f.ConnectCalls.Count $connections 'Formatting must not issue tenant calls'
}
Test-Case 'Terminal summary makes a discovery access failure visible' {
    $f = New-Fixture
    $f.DenyHubDiscovery = $true
    $s = Invoke-Run $f
    $display = Format-PulseRunSummary -Summary $s
    Assert-True ($display -match 'Stopped at DiscoverHubSites') 'Fatal stage is printed'
    Assert-True ($display -match 'tenant administration access') 'Operator sees the required access'
}

Test-Case 'Empty explicit filters never expand into a full-hub or all-app run' {
    foreach ($name in @('SiteUrl', 'AppKey', 'ExcludeSiteUrl', 'SiteListPath')) {
        foreach ($value in @($null, '', '   ')) {
            $f = New-Fixture
            $rejected = $false
            try { Invoke-Run $f @{ Mode = 'Install'; $name = $value } | Out-Null }
            catch { $rejected = $_.Exception.Message -like "*$name was supplied*" }
            Assert-True $rejected "$name must reject an empty explicit value"
            Assert-Equal $f.ConnectCalls.Count 0 'Filter validation runs before authentication'
        }
    }
    foreach ($name in @('SiteUrl', 'AppKey', 'ExcludeSiteUrl')) {
        $f = New-Fixture
        $rejected = $false
        try { Invoke-Run $f @{ Mode = 'Install'; $name = @() } | Out-Null }
        catch { $rejected = $_.Exception.Message -like "*$name was supplied*" }
        Assert-True $rejected "$name must reject an empty array"
        Assert-Equal $f.ConnectCalls.Count 0 'Empty arrays must not authenticate'
    }
}
Test-Case 'A site leaving the hub after validation receives no installations' {
    $f = New-Fixture
    $f.LeaveAfterSiteRead[$f.Members[0]] = 1
    $s = Invoke-Run $f @{ Mode = 'Install'; SiteUrl = @($f.Members[0]) }
    Assert-Equal $s.SkippedNotInHub $apps.Count 'Each selected app records the changed site scope'
    Assert-Equal $f.InstallCalls.Count 0 'Membership must be checked again before the first write'
    Assert-True $s.HasWarnings 'The skipped site must be visible'
}
Test-Case 'A site leaving the hub between apps receives no further installations' {
    $f = New-Fixture
    $f.LeaveAfterInstalls[$f.Members[0]] = 1
    $s = Invoke-Run $f @{ Mode = 'Install'; SiteUrl = @($f.Members[0]) }
    Assert-Equal $s.Installed 1 'Only the app installed before membership changed is retained'
    Assert-Equal $s.SkippedNotInHub ($apps.Count - 1) 'Remaining apps are skipped'
    Assert-Equal $f.InstallCalls.Count 1 'There must be no write after the membership change'
}
Test-Case 'A subweb URL cannot redirect installations away from the site collection root' {
    $f = New-Fixture
    $subweb = $f.Members[0] + '/subweb'
    $f.SiteUrlOverrides[$subweb] = $f.Members[0]
    $s = Invoke-Run $f @{ Mode = 'Install'; SiteUrl = @($subweb) }
    Assert-True $s.HasFailures 'A target identity mismatch must be reported'
    Assert-Equal $f.InstallCalls.Count 0 'No app is installed through a mismatched web context'
}
Test-Case 'Connection cleanup failures preserve installation results and remain visible' {
    $f = New-Fixture
    $f.FailOnDispose = $true
    $s = Invoke-Run $f @{ Mode = 'Install'; SiteUrl = @($f.Members[0]); AppKey = @('admin') }
    Assert-Equal $s.Installed 1 'Cleanup must not hide a verified installation'
    Assert-True (-not $s.HasFailures) 'A cleanup warning must not rewrite a successful app result'
    Assert-True $s.HasWarnings 'Cleanup problems must be visible'
    Assert-Equal $s.CleanupWarnings.Count 2 'Both owned contexts must be attempted'
    Assert-True ((Format-PulseRunSummary $s) -match 'Connection cleanup:') 'Cleanup warnings appear in the terminal summary'
    Assert-Equal @($f.Contexts | Where-Object Disposed -eq $true).Count 2 'All owned connections were closed'
}
Test-Case 'A mismatched returned connection is disposed before it is rejected' {
    $f = New-Fixture
    $f.ConnectionOverrides[$f.Members[0]] = $f.Members[1]
    $s = Invoke-Run $f @{ Mode = 'Install'; SiteUrl = @($f.Members[0]) }
    Assert-True $s.HasFailures 'Wrong connection URL must fail'
    Assert-Equal $f.InstallCalls.Count 0 'Wrong context must not receive any app'
    Assert-Equal @($f.Contexts | Where-Object Disposed -eq $true).Count 2 'Rejected and catalogue connections are both disposed'
}
Test-Case 'Polling timeout is independent of a longer configured poll interval' {
    $f = New-Fixture
    $f.NeverComplete = $true
    $timer = [System.Diagnostics.Stopwatch]::StartNew()
    $s = Invoke-Run $f @{ Mode = 'Install'; SiteUrl = @($f.Members[0]); AppKey = @('admin'); PollIntervalSeconds = 60 }
    Assert-True $s.HasFailures 'An unverified install must be reported as a failure'
    Assert-True ($timer.Elapsed.TotalSeconds -lt 10) 'A one-second deadline must not wait through a sixty-second poll interval'
    $row = @(Import-Csv -LiteralPath $s.ResultsPath)[0]
    Assert-Equal $row.InstallAttempted 'True' 'The report distinguishes a submitted request from a preflight failure'
}
Test-Case 'All-zero installed version variants are treated as missing' {
    foreach ($version in @('0.0', '0.0.0', '0.0.0.0')) {
        $f = New-Fixture
        $f.Installed[$f.Members[0] + '|' + $apps[1].appId] = $version
        $s = Invoke-Run $f @{ Mode = 'DryRun'; SiteUrl = @($f.Members[0]); AppKey = @('admin') }
        Assert-Equal $s.PlannedInstalls 1 "Version $version represents no installed version"
        Assert-Equal $f.InstallCalls.Count 0 'Preview remains read-only'
    }
}

Test-Case 'Plan previews search settings once per target without changing app result counts' {
    $f = New-Fixture
    $s = Invoke-Run $f
    Assert-True (-not $s.HasFailures) $s.FatalError
    Assert-Equal $s.SearchSettingsMode 'DryRun' 'Search mode is fixed'
    Assert-Equal $s.SearchResultCount 3 'One search result per site'
    Assert-Equal $s.SearchPlannedChanges 3 'Unconfigured search settings are planned'
    Assert-Equal $s.SearchChangesApplied 0 'No search writes'
    Assert-Equal $f.SearchReads.Count 3 'Property bag read once per site, outside the app loop'
    Assert-Equal $s.ResultCount (3 * $apps.Count) 'Existing app results are separate'
    Assert-Equal $s.PlannedInstalls (3 * ($apps.Count - 1) + 1) 'App planning follows the Admin site scope'
    $rows = @(Import-Csv -LiteralPath $s.SearchSettingsPath)
    Assert-Equal $rows.Count 3 'Separate CSV has one row per site'
    Assert-Equal @($rows | Where-Object Mode -ne 'DryRun').Count 0 'Every search result is Plan'
}
Test-Case 'App Install mode still performs only a search preview' {
    $f = New-Fixture
    $s = Invoke-Run $f @{ Mode = 'Install'; SiteUrl = @($f.Members[0]) }
    Assert-True (-not $s.HasFailures) $s.FatalError
    Assert-Equal $s.Installed $apps.Count 'App installation remains enabled'
    Assert-Equal $s.SearchPlannedChanges 1 'Search change is only proposed'
    Assert-Equal $s.SearchChangesApplied 0 'No search setting is applied'
    Assert-Equal $f.SearchReads.Count 1 'One borrowed-connection search read'
    Assert-Equal @(Import-Csv -LiteralPath $s.SearchSettingsPath)[0].Mode 'DryRun' 'Search CSV mode remains Plan during app Install'
}
Test-Case 'WhatIf keeps the search preview and writes its separate report' {
    $f = New-Fixture
    $s = Invoke-Run $f @{ Mode = 'Install'; WhatIf = $true; SiteUrl = @($f.Members[0]) }
    Assert-Equal $s.WhatIfActions $apps.Count 'App changes remain suppressed'
    Assert-Equal $s.SearchPlannedChanges 1 'Search preview is not suppressed'
    Assert-True (Test-Path -LiteralPath $s.SearchSettingsPath) 'Search report is saved during WhatIf'
    Assert-Equal $f.InstallCalls.Count 0 'No app mutations'
}
Test-Case 'Inventory never reads site search settings' {
    $f = New-Fixture
    $s = Invoke-Run $f @{ Mode = 'Inventory' }
    Assert-Equal $f.SearchReads.Count 0 'Inventory does not inspect target properties'
    Assert-Equal $s.SearchSettingsMode 'NotRun' 'No search stage in Inventory'
    Assert-True ($null -eq $s.SearchSettingsPath) 'No misleading search report path'
}
Test-Case 'An already configured site is counted separately from planned search changes' {
    $f = New-Fixture
    $f.SearchSettings[$f.Members[0]] = '{"Inherit":false,"ResultsPageAddress":"https://example.sharepoint.com/sites/sample-522bdc7d/SitePages/Results.aspx","ShowNavigation":false}'
    $s = Invoke-Run $f
    Assert-True (-not $s.HasFailures) $s.FatalError
    Assert-Equal $s.SearchAlreadyConfigured 1 'Matching search setting'
    Assert-Equal $s.SearchPlannedChanges 2 'Only the other sites need changes'
}
Test-Case 'Search read failures are visible while eligible app processing continues' {
    $f = New-Fixture
    $f.FailedSearchSites = @($f.Members[0])
    $s = Invoke-Run $f @{ Mode = 'Install' }
    Assert-True $s.HasFailures 'A search read failure must be visible'
    Assert-Equal $s.SearchFailedSites 1 'Failed search site is counted'
    Assert-Equal $s.Installed (3 * ($apps.Count - 1) + 1) 'Independent in-scope app installations continue'
    Assert-Equal $s.FailedActions 0 'Search errors do not inflate app failure counts'
    Assert-True ($null -eq $s.FatalError) 'A recoverable search read failure is not fatal'
    $display = Format-PulseRunSummary $s
    Assert-True ($display -match 'Search errors') 'Terminal summary includes the search failure'
}
Test-Case 'Malformed search settings do not stop other sites or app planning' {
    $f = New-Fixture
    $f.SearchSettings[$f.Members[0]] = '{invalid json'
    $s = Invoke-Run $f
    Assert-Equal $s.SearchFailedSites 1 'Malformed setting is a search assessment failure'
    Assert-Equal $s.SearchPlannedChanges 2 'Other sites are still assessed'
    Assert-Equal $s.PlannedInstalls (3 * ($apps.Count - 1) + 1) 'In-scope app planning continues'
    Assert-Equal $s.FailedActions 0 'App counts remain separate'
}
Test-Case 'Rejected sites get search results without reading their property bags' {
    $f = New-Fixture
    $f.HubOverrides[$f.Members[0]] = [guid]::Empty
    $f.ReadOnlySites = @($f.Members[1])
    $s = Invoke-Run $f
    Assert-Equal $s.SearchResultCount 3 'Every target has a search report row'
    Assert-Equal $s.SearchSkippedNotInHub 1 'Outside-hub site is skipped'
    Assert-Equal $s.SearchFailedSites 1 'Insufficient permissions remain visible'
    Assert-Equal $f.SearchReads.Count 1 'Only the eligible hub property bag is read'
}
Test-Case 'Membership loss found by the search helper also prevents app installations' {
    $f = New-Fixture
    $f.LeaveAfterSiteRead[$f.Members[0]] = 1
    $s = Invoke-Run $f @{ Mode = 'Install'; SiteUrl = @($f.Members[0]) }
    Assert-Equal $s.SearchSkippedNotInHub 1 'Search helper detects changed membership'
    Assert-Equal $s.SkippedNotInHub $apps.Count 'App rows use the same scope decision'
    Assert-Equal $f.SearchReads.Count 0 'No property bag read outside the hub'
    Assert-Equal $f.InstallCalls.Count 0 'No app writes after membership loss'
}
Test-Case 'Search report write failure stops before app installation' {
    $f = New-Fixture
    & $module {
        $script:SavedResultWriter = (Get-Command Write-PulseResult).ScriptBlock
        function script:Write-PulseResult {
            param($Result, $Results, [string]$Path)
            if ([IO.Path]::GetFileName($Path) -eq 'SearchSettings.csv') { throw 'Simulated search report write failure' }
            & $script:SavedResultWriter $Result $Results $Path
        }
    }
    try {
        $s = Invoke-Run $f @{ Mode = 'Install'; SiteUrl = @($f.Members[0]) }
        Assert-True $s.HasFailures 'Search report loss stops the run'
        Assert-True ($s.FatalError -like '*search report write failure*') 'Report failure remains visible'
        Assert-Equal $f.InstallCalls.Count 0 'No subsequent mutation without reporting'
    } finally {
        & $module { Set-Item -Path Function:script:Write-PulseResult -Value $script:SavedResultWriter }
    }
}
Test-Case 'Terminal summary labels search settings as Plan only with separate totals' {
    $f = New-Fixture
    $s = Invoke-Run $f @{ Mode = 'Install'; SiteUrl = @($f.Members[0]); AppKey = @('admin') }
    $display = Format-PulseRunSummary $s
    Assert-True ($display -match 'SEARCH SETTINGS - DRY RUN') 'Read-only search mode is explicit'
    Assert-True ($display -match 'Site results: 1 \| Would change: 1') 'Search counts match the CSV'
    Assert-True ($display -match 'SearchSettings.csv') 'Operator sees the search report'
    Assert-True ($display -match 'Installed: 1') 'App install counts are still visible'
}

Test-Case 'Standalone search mode discovers the full hub without reading apps or producing app reports' {
    $f = New-Fixture
    $s = Invoke-Run $f @{ SearchOnly = $true }
    Assert-True (-not $s.HasFailures) $s.FatalError
    Assert-Equal $s.Operation 'SearchOnly' 'Operation is explicit'
    Assert-Equal $s.TargetSiteCount 3 'Hub and direct members'
    Assert-Equal $s.SearchResultCount 3 'One search row per site'
    Assert-Equal $s.SelectedAppCount 0 'No app selection is loaded'
    Assert-Equal $s.ResultCount 0 'No app results'
    Assert-Equal $f.AppReads.Count 0 'No catalogue or installed-app calls'
    Assert-Equal $f.InstallCalls.Count 0 'No app writes'
    foreach ($name in @('Selection.json', 'Catalogue.csv', 'SelectedApps.csv', 'Results.csv')) {
        Assert-True (-not (Test-Path -LiteralPath (Join-Path $s.ReportDirectory $name))) "Search-only run must not create $name"
    }
}
Test-Case 'Standalone search supports explicit sites without adding the hub or using admin discovery' {
    $f = New-Fixture
    $f.DenyHubDiscovery = $true
    $s = Invoke-Run $f @{ SearchOnly = $true; SiteUrl = @($f.Members[0]) }
    Assert-True (-not $s.HasFailures) $s.FatalError
    Assert-Equal $s.SearchResultCount 1 'Only the requested site'
    Assert-Equal $f.SearchReads[0] $f.Members[0] 'Exact search target'
    Assert-Equal $f.MembershipReads 0 'No admin discovery'
    Assert-Equal $f.AppReads.Count 0 'No app calls'
}
Test-Case 'Standalone search supports CSV scope and site exclusions' {
    $f = New-Fixture
    $csv = New-ProvidedSiteList @($f.Hub, $f.Members[0], $f.Members[1])
    $s = Invoke-Run $f @{ SearchOnly = $true; SiteListPath = $csv; ExcludeHubSite = $true; ExcludeSiteUrl = @($f.Members[1]) }
    Assert-True (-not $s.HasFailures) $s.FatalError
    Assert-Equal $s.SearchResultCount 1 'CSV and exclusions narrow the same validated target set'
    Assert-Equal $f.SearchReads[0] $f.Members[0] 'Remaining target'
    Assert-Equal $f.AppReads.Count 0 'No catalogue reads'
}
Test-Case 'Standalone search rejects app modes and parameters before authentication' {
    foreach ($options in @(
        @{ SearchOnly = $true; Mode = 'Install' },
        @{ SearchOnly = $true; Mode = 'Inventory' },
        @{ SearchOnly = $true; AppKey = @('admin') },
        @{ SearchOnly = $true; ManifestPath = $manifestPath },
        @{ SearchOnly = $true; RequireAllApps = $true }
    )) {
        $f = New-Fixture
        $rejected = $false
        try { Invoke-Run $f $options | Out-Null } catch { $rejected = $true }
        Assert-True $rejected 'App operations do not belong in the search-only path'
        Assert-Equal $f.ConnectCalls.Count 0 'Validation runs before authentication'
    }
}
Test-Case 'App processing cannot enable search Apply' {
    $f = New-Fixture
    $rejected = $false
    try { Invoke-Run $f @{ Mode='Install'; SearchMode='Apply' } | Out-Null } catch { $rejected=$true }
    Assert-True $rejected 'Search Apply requires the standalone search-only path'
    Assert-Equal $f.ConnectCalls.Count 0 'Rejected before authentication'
    Assert-Equal $f.InstallCalls.Count 0 'No app writes'
}
Test-Case 'Standalone search failures are reported without entering any app path' {
    $f = New-Fixture
    $f.FailedSearchSites = @($f.Members[0])
    $s = Invoke-Run $f @{ SearchOnly = $true }
    Assert-True $s.HasFailures 'Search failure is visible'
    Assert-Equal $s.SearchFailedSites 1 'Failed site count'
    Assert-Equal $s.SearchPlannedChanges 2 'Other sites continue'
    Assert-Equal $f.AppReads.Count 0 'No app calls even on error'
    Assert-Equal $f.InstallCalls.Count 0 'No installations on error'
}
Test-Case 'Standalone search terminal summary omits app counts and catalogue warnings' {
    $f = New-Fixture
    $s = Invoke-Run $f @{ SearchOnly = $true }
    $display = Format-PulseRunSummary $s
    Assert-True ($display -match 'PULSE SEARCH SETTINGS - RUN SUMMARY') 'Standalone heading'
    Assert-True ($display -match 'Would change: 3') 'Search totals'
    Assert-True ($display -notmatch 'Selected apps:|Unavailable app|Installed:|Results.csv') 'No misleading app totals or reports'
}

Test-Case 'Legacy app Plan mode is normalized to DryRun in reports' {
    $f=New-Fixture
    $s=Invoke-Run $f @{Mode='Plan'; SiteUrl=@($f.Members[0])}
    Assert-True (-not $s.HasFailures) $s.FatalError
    Assert-Equal $s.Mode 'DryRun' 'Canonical mode name'
    Assert-Equal $f.InstallCalls.Count 0 'Legacy mode remains read-only'
    Assert-Equal @(Import-Csv -LiteralPath $s.ResultsPath)[0].Mode 'DryRun' 'CSV uses canonical terminology'
}
Test-Case 'DryRun switch overrides app Install and still creates assessment reports' {
    $f=New-Fixture
    $s=Invoke-Run $f @{Mode='Install'; DryRun=$true; SiteUrl=@($f.Members[0])}
    Assert-True (-not $s.HasFailures) $s.FatalError
    Assert-Equal $s.Mode 'DryRun' 'Effective mode'
    Assert-Equal $f.InstallCalls.Count 0 'No installations under DryRun'
    Assert-Equal $s.PlannedInstalls $apps.Count 'Normal assessment still runs'
    Assert-True (Test-Path -LiteralPath $s.SearchSettingsPath) 'Search dry run is retained'
}
Test-Case 'Legacy search Plan mode is normalized to DryRun' {
    $f=New-Fixture
    $s=Invoke-Run $f @{SearchOnly=$true; SearchMode='Plan'; SiteUrl=@($f.Members[0])}
    Assert-True (-not $s.HasFailures) $s.FatalError
    Assert-Equal $s.Mode 'DryRun' 'Search mode alias'
    Assert-Equal $s.SearchSettingsMode 'DryRun' 'Search summary mode'
    Assert-Equal @(Import-Csv -LiteralPath $s.SearchSettingsPath)[0].Mode 'DryRun' 'Search CSV mode'
}
Test-Case 'DryRun switch overrides search Apply before entering any write path' {
    $f=New-Fixture
    $s=Invoke-Run $f @{SearchOnly=$true; SearchMode='Apply'; DryRun=$true; SiteUrl=@($f.Members[0])}
    Assert-True (-not $s.HasFailures) $s.FatalError
    Assert-Equal $s.Mode 'DryRun' 'Effective search mode'
    Assert-Equal $s.SearchChangesApplied 0 'No search changes'
    Assert-Equal $s.SearchPlannedChanges 1 'Assessment still runs'
    Assert-Equal $f.InstallCalls.Count 0 'No app processing'
}
Test-Case 'DryRun does not expand catalogue Inventory into a site run' {
    $f=New-Fixture
    $s=Invoke-Run $f @{Mode='Inventory'; DryRun=$true}
    Assert-True (-not $s.HasFailures) $s.FatalError
    Assert-Equal $s.Mode 'Inventory' 'Inventory scope is preserved'
    Assert-Equal $s.TargetSiteCount 0 'No site processing'
    Assert-Equal $f.MembershipReads 0 'No hub discovery'
}
Test-Case 'Dry run summaries use operator wording while mode fields stay machine-readable' {
    $f=New-Fixture
    $s=Invoke-Run $f @{Mode='dryrun'; SiteUrl=@($f.Members[0])}
    $display=Format-PulseRunSummary $s
    Assert-Equal $s.Mode 'DryRun' 'Mode casing is normalized'
    Assert-True ($display -match 'Mode: Dry run') 'Readable mode label'
    Assert-True ($display -match 'SEARCH SETTINGS - DRY RUN') 'Consistent search section'
    Assert-True ($display -notmatch 'PLAN ONLY') 'No stale mode label'
}
function Invoke-MenuFixture {
    param([string[]]$Answers, [switch]$ForceAuthentication)
    $menuPath = Join-Path $testRoot ('menu-' + [guid]::NewGuid().ToString('N'))
    $null = New-Item -ItemType Directory -Path $menuPath
    Copy-Item -LiteralPath (Join-Path $InstallerDirectory 'Run.ps1') -Destination (Join-Path $menuPath 'Run.ps1')
    Copy-Item -LiteralPath (Join-Path $InstallerDirectory 'Run.settings.json') -Destination (Join-Path $menuPath 'Run.settings.json')
    Copy-Item -LiteralPath $manifestPath -Destination (Join-Path $menuPath 'PulseApps.json')
    $fakeEntryPoint = @'
[CmdletBinding()]
param($Mode,$HubSiteUrl,$AdminUrl,$ClientId,$ManifestPath,$ReportDirectory,[string[]]$AppKey,[string[]]$SiteUrl,$SiteListPath,[switch]$ForceAuthentication)
$PSBoundParameters | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $PSScriptRoot 'Routing.json') -Encoding utf8
'@
    $fakeEntryPoint | Set-Content -LiteralPath (Join-Path $menuPath 'Install-PulseHubApps.ps1') -Encoding utf8
    $answerQueue = [System.Collections.Generic.Queue[string]]::new()
    foreach ($answer in $Answers) { $answerQueue.Enqueue($answer) }
    function Read-Host {
        param([string]$Prompt)
        if (-not $answerQueue.Count) { throw "Unexpected menu prompt: $Prompt" }
        return $answerQueue.Dequeue()
    }
    & (Join-Path $menuPath 'Run.ps1') -ForceAuthentication:$ForceAuthentication 6>$null
    $routePath = Join-Path $menuPath 'Routing.json'
    if (Test-Path -LiteralPath $routePath) { return (Get-Content -LiteralPath $routePath -Raw | ConvertFrom-Json) }
    return $null
}
Test-Case 'Menu Enter defaults to a full-hub preview' {
    $route = Invoke-MenuFixture -Answers @('')
    Assert-Equal $route.Mode 'DryRun' 'Default action must be read-only'
    Assert-True ($null -eq $route.PSObject.Properties['SiteUrl']) 'Default scope must allow live hub discovery'
    Assert-True ([IO.Path]::IsPathRooted($route.ManifestPath)) 'Relative settings paths must resolve next to the settings file'
}
Test-Case 'Menu install-all explicitly selects Install mode' {
    $route = Invoke-MenuFixture -Answers @('2')
    Assert-Equal $route.Mode 'Install' 'Install menu action must be explicit'
}
Test-Case 'Menu custom app and site selection forwards only the selected scope' {
    $url = 'https://example.sharepoint.com/sites/sample-1c59e3c8'
    $route = Invoke-MenuFixture -Answers @('3','admin','2',$url,'1')
    Assert-Equal $route.Mode 'DryRun' 'Custom scope still defaults to preview'
    Assert-Equal @($route.AppKey).Count 1 'One app selected'
    Assert-Equal $route.AppKey[0] 'admin' 'Admin key forwarded'
    Assert-Equal @($route.SiteUrl).Count 1 'One site selected'
    Assert-Equal $route.SiteUrl[0] $url 'Exact site forwarded'
}
Test-Case 'Menu exit makes no installer call' {
    $route = Invoke-MenuFixture -Answers @('0')
    Assert-True ($null -eq $route) 'Exit must not dispatch a run'
}
Test-Case 'Menu inventory and account selection are forwarded' {
    $route = Invoke-MenuFixture -Answers @('4') -ForceAuthentication
    Assert-Equal $route.Mode 'Inventory' 'Inventory is separate from site processing'
    Assert-True ([bool]$route.ForceAuthentication.IsPresent) 'Account selection option is forwarded'
}
Test-Case 'Menu punctuation-only app selection is rejected instead of selecting every app' {
    $rejected = $false
    try { Invoke-MenuFixture -Answers @('3',', ;') | Out-Null }
    catch { $rejected = $_.Exception.Message -like '*at least one app key*' }
    Assert-True $rejected 'A nonempty input with no keys must not broaden the selection'
}

$failed = @($cases | Where-Object { -not $_.Passed })
Remove-Module $mockModule
$reportPath = Join-Path $testRoot 'Tests.json'
$cases | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $reportPath -Encoding utf8
$cases | Format-Table Name, Passed, Error -AutoSize -Wrap
Write-Output ("{0}/{1} offline tests passed. Results: {2}" -f ($cases.Count - $failed.Count), $cases.Count, $reportPath)
if ($failed.Count) { throw "$($failed.Count) offline tests failed." }






