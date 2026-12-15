Set-StrictMode -Version Latest
$script:FailureStatuses = @('Failed', 'SiteUnavailable', 'InsufficientPermissions', 'ValidationFailed', 'Declined')
$script:UnavailableAppStatuses = @('SkippedNoCatalogueId', 'SkippedNotInCatalogue', 'SkippedNotDeployed')
$script:PulseAdminSiteUrl = 'https://example.sharepoint.com/sites/sample-0fd982a2'
$script:PulseAdminAppId = 'fba32d59-3a7e-5d1f-8a6a-1babc510248e'
$script:PulseAdminAppTitle = 'FraserHealth Pulse Admin'

function Get-PulseProperty {
    param($Object, [string]$Name, $Default = $null)
    if ($null -ne $Object -and $null -ne $Object.PSObject.Properties[$Name]) { return $Object.$Name }
    return $Default
}

function Resolve-PulseModeName {
    param([string]$Mode)
    switch ($Mode) {
        'Plan' { return 'DryRun' } # Compatibility with existing commands.
        'DryRun' { return 'DryRun' }
        'Inventory' { return 'Inventory' }
        'Install' { return 'Install' }
        'PreviewAdminRemoval' { return 'PreviewAdminRemoval' }
        'RemoveAdmin' { return 'RemoveAdmin' }
        'Apply' { return 'Apply' }
        default { throw "Unsupported mode '$Mode'." }
    }
}
function ConvertTo-PulseUrl {
    param([string]$Value, [string]$RequiredHost)
    $uri = $null
    if (-not [uri]::TryCreate($Value, [UriKind]::Absolute, [ref]$uri) -or
        $uri.Scheme -ne 'https' -or -not $uri.IsDefaultPort -or
        $uri.UserInfo -or $uri.Query -or $uri.Fragment) {
        throw "Expected an absolute HTTPS site URL without credentials, query, fragment, or custom port: '$Value'."
    }
    if ($RequiredHost -and $uri.Host -ne $RequiredHost) { throw "Site '$Value' is outside tenant host '$RequiredHost'." }
    return $uri.AbsoluteUri.TrimEnd('/')
}

function ConvertTo-PulseVersion {
    param($Value)
    if ($null -eq $Value -or [string]::IsNullOrWhiteSpace([string]$Value)) { return $null }
    $version = $null
    if (-not [version]::TryParse([string]$Value, [ref]$version)) { throw "Invalid app version '$Value'." }
    if ($version.Major -eq 0 -and $version.Minor -eq 0 -and $version.Build -le 0 -and $version.Revision -le 0) { return $null }
    return $version
}

function Test-PulseTrue {
    param($Value)
    return ($Value -is [bool] -and $Value) -or ($Value -is [string] -and $Value -eq 'True')
}

function Read-PulseSelection {
    param([string]$Path, [string[]]$AppKey)
    $config = Get-Content -LiteralPath $Path -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
    if ((Get-PulseProperty $config 'schemaVersion') -ne 1) { throw 'Unsupported Pulse manifest schemaVersion.' }
    $keys = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $ids = [System.Collections.Generic.HashSet[guid]]::new()
    $enabled = [System.Collections.Generic.List[object]]::new()
    foreach ($app in @(Get-PulseProperty $config 'apps' @())) {
        $key = [string](Get-PulseProperty $app 'key')
        if ($key -notmatch '^[a-z0-9]+(?:-[a-z0-9]+)*$' -or -not $keys.Add($key)) { throw "Invalid or duplicate app key '$key'." }
        if ((Get-PulseProperty $app 'enabled') -isnot [bool]) { throw "App '$key' requires a Boolean enabled value." }
        if (-not $app.enabled) { continue }
        $idText = [string](Get-PulseProperty $app 'appId')
        if (-not [string]::IsNullOrWhiteSpace($idText)) {
            $id = [guid]::Empty
            if (-not [guid]::TryParse($idText, [ref]$id) -or $id -eq [guid]::Empty -or -not $ids.Add($id)) {
                throw "App '$key' requires a valid, unique catalogue item appId."
            }
        }
        if ([string]::IsNullOrWhiteSpace([string](Get-PulseProperty $app 'displayName')) -or
            [string]::IsNullOrWhiteSpace([string](Get-PulseProperty $app 'expectedTitle'))) {
            throw "App '$key' requires displayName and expectedTitle."
        }
        $enabled.Add($app)
    }
    if ($AppKey) {
        foreach ($key in $AppKey) {
            if ($key -notin @($enabled | ForEach-Object { $_.key })) { throw "Unknown or disabled app key '$key'." }
        }
        $enabled = @($enabled | Where-Object { $_.key -in $AppKey })
    }
    if ($enabled.Count -eq 0) { throw 'Select at least one enabled Pulse app.' }
    return ($enabled | ForEach-Object { $_ })
}

function Invoke-PulseRead {
    param([scriptblock]$Operation)
    for ($attempt = 0; $attempt -lt 3; $attempt++) {
        try { return (& $Operation) }
        catch {
            if ($attempt -eq 2 -or $_.Exception.Message -notmatch '(?i)\b(429|503|504)\b|throttl|temporarily unavailable') { throw }
            Start-Sleep -Seconds ([int][math]::Pow(2, $attempt + 1))
        }
    }
}

function Open-PulseConnection {
    param([string]$Url, [guid]$ClientId, [switch]$AdminConnection, [switch]$ForceAuthentication, $CleanupWarnings)
    # Validate regular site contexts. The admin endpoint is validated by the
    # actual Tenant/hub query, not by attempting to read its Site.Id as a web.
    $options = @{
        Url = $Url
        ClientId = $ClientId
        Interactive = $true
        ReturnConnection = $true
        ValidateConnection = -not $AdminConnection
        ForceAuthentication = $ForceAuthentication
        ErrorAction = 'Stop'
    }
    $connection = Connect-PnPOnline @options
    if ($null -eq $connection) { throw "No connection was returned for '$Url'." }
    try {
        if ((ConvertTo-PulseUrl ([string](Get-PulseProperty $connection 'Url'))) -ne $Url) {
            throw "Connection URL does not match '$Url'."
        }
    } catch {
        Close-PulseConnection $connection -Warnings $CleanupWarnings
        throw
    }
    return $connection
}

function Close-PulseConnection {
    param($Connection, $Warnings)
    # ReturnConnection does not replace the user's default PnP connection. Dispose
    # only the context created here; Disconnect-PnPOnline targets the default one.
    $context = Get-PulseProperty $Connection 'Context'
    if ($context -isnot [IDisposable]) { return }
    try { $context.Dispose() }
    catch {
        $message = "Could not dispose connection context for '$([string](Get-PulseProperty $Connection 'Url'))': $($_.Exception.Message)"
        if ($null -ne $Warnings) { $Warnings.Add($message) }
        Write-Warning $message -WarningAction Continue
    }
}

function Get-PulseAppProblem {
    param($App, $Selection, [version]$ExpectedVersion)
    if ([string]::IsNullOrWhiteSpace([string](Get-PulseProperty $Selection 'appId'))) { return 'Catalogue appId is not set. Set it from the live Get-PnPApp inventory after publishing this solution.' }
    if ($null -eq $App) { return 'App ID was not found in the live tenant catalogue.' }
    if ([string](Get-PulseProperty $App 'Id') -ne [string]$Selection.appId) { return 'Catalogue returned a different app ID.' }
    if ([string](Get-PulseProperty $App 'Title') -ne [string]$Selection.expectedTitle) {
        return "Catalogue title '$([string](Get-PulseProperty $App 'Title'))' does not match expected title '$($Selection.expectedTitle)'. Review the manifest identity."
    }
    if (-not (Test-PulseTrue (Get-PulseProperty $App 'IsClientSideSolution'))) { return 'Selected app is not identified as an SPFx solution.' }
    if (-not (Test-PulseTrue (Get-PulseProperty $App 'Deployed'))) { return 'Selected app is not deployed in the tenant catalogue.' }
    $version = ConvertTo-PulseVersion (Get-PulseProperty $App 'AppCatalogVersion')
    if ($null -eq $version) { return 'Selected app has no valid catalogue version.' }
    if ($null -ne $ExpectedVersion -and $version -ne $ExpectedVersion) { return 'Catalogue version changed after preflight. Run a new dry run.' }
    return $null
}

function Get-PulseAppAvailability {
    param([object[]]$Apps, $Selection, [version]$ExpectedVersion)
    $app = if ($Apps.Count -eq 1) { $Apps[0] } else { $null }
    $state = 'Ready'
    $problem = $null
    try {
        $problem = Get-PulseAppProblem $app $Selection $ExpectedVersion
        if ($Apps.Count -gt 1) { $problem = 'Duplicate catalogue IDs were returned.' }
        if ($problem) {
            if ([string]::IsNullOrWhiteSpace([string]$Selection.appId)) { $state = 'SkippedNoCatalogueId' }
            elseif ($Apps.Count -eq 0) { $state = 'SkippedNotInCatalogue' }
            elseif ($Apps.Count -eq 1 -and [string]$app.Id -eq [string]$Selection.appId -and
                [string]$app.Title -eq [string]$Selection.expectedTitle -and
                (Test-PulseTrue (Get-PulseProperty $app 'IsClientSideSolution')) -and
                -not (Test-PulseTrue (Get-PulseProperty $app 'Deployed'))) { $state = 'SkippedNotDeployed' }
            else { $state = 'ValidationFailed' }
        }
    } catch {
        $state = 'ValidationFailed'
        $problem = $_.Exception.Message
    }
    return [pscustomobject]@{ App = $app; State = $state; Message = [string]$problem }
}

function Resolve-PulseCatalogueSelection {
    param([object[]]$Selection, [object[]]$Catalogue)
    foreach ($chosen in $Selection) {
        $matches = @($Catalogue | Where-Object { [string]$_.Id -eq [string]$chosen.appId })
        $availability = Get-PulseAppAvailability -Apps $matches -Selection $chosen
        [pscustomobject]@{
            Key = $chosen.key
            DisplayName = $chosen.displayName
            AppId = $chosen.appId
            ExpectedTitle = $chosen.expectedTitle
            CatalogueTitle = [string](Get-PulseProperty $availability.App 'Title')
            CatalogueVersion = [string](Get-PulseProperty $availability.App 'AppCatalogVersion')
            State = $availability.State
            Message = $availability.Message
            IdentitySource = [string](Get-PulseProperty $chosen 'identitySource')
        }
    }
}

function Test-PulseHubMembership {
    param($Connection, [string]$SiteUrl, [string]$HubUrl, [guid]$HubId, [guid]$HubSiteId)
    $site = Invoke-PulseRead { Get-PnPSite -Includes HubSiteId, Id, Url, IsHubSite -Connection $Connection -ErrorAction Stop }
    if ((ConvertTo-PulseUrl ([string](Get-PulseProperty $site 'Url')) ([uri]$HubUrl).Host) -ne $SiteUrl) {
        throw 'Connected site identity does not match the target site collection URL.'
    }
    if ($SiteUrl -eq $HubUrl) {
        if ([guid](Get-PulseProperty $site 'Id') -ne $HubSiteId -or
            -not (Test-PulseTrue (Get-PulseProperty $site 'IsHubSite'))) {
            throw 'Connected hub site identity or registration no longer matches the selected hub.'
        }
        return $true
    }
    return [guid](Get-PulseProperty $site 'HubSiteId') -eq $HubId
}

function Wait-PulseAppState {
    param($Connection, $Selection, [version]$ExpectedVersion, [int]$TimeoutSeconds, [int]$PollIntervalSeconds, [switch]$Removing)
    $timer = [System.Diagnostics.Stopwatch]::StartNew()
    do {
        $apps = @(Invoke-PulseRead { Get-PnPApp -Identity $Selection.appId -Scope Tenant -Connection $Connection -ErrorAction Stop })
        if ($apps.Count -ne 1) { throw 'Could not read a unique app state after the operation.' }
        $problem = Get-PulseAppProblem $apps[0] $Selection $ExpectedVersion
        if ($problem) { throw $problem }
        $installedVersion = ConvertTo-PulseVersion (Get-PulseProperty $apps[0] 'InstalledVersion')
        if ($Removing -and $null -eq $installedVersion) { return }
        if (-not $Removing -and $installedVersion -eq $ExpectedVersion) { return $installedVersion }
        $remainingMilliseconds = ($TimeoutSeconds * 1000) - $timer.ElapsedMilliseconds
        if ($remainingMilliseconds -le 0) {
            if ($Removing) { throw 'Uninstallation was submitted but removal was not verified before the timeout. Recheck the site before retrying.' }
            throw 'Installation was submitted but the expected installed version was not verified before the timeout. Recheck the site before retrying.'
        }
        Start-Sleep -Milliseconds ([int][math]::Min($PollIntervalSeconds * 1000, $remainingMilliseconds))
    } while ($true)
}

function Write-PulseResult {
    param($Result, $Results, [string]$Path)
    # A report write failure stops the run before the next install can start.
    $Result | Export-Csv -LiteralPath $Path -NoTypeInformation -Encoding utf8 -Append -WhatIf:$false -ErrorAction Stop
    $Results.Add($Result)
}

function Test-PulseSiteManageWebPermission {
    param($Connection)
    $web = Invoke-PulseRead { Get-PnPWeb -Includes EffectiveBasePermissions -Connection $Connection -ErrorAction Stop }
    return [bool]$web.EffectiveBasePermissions.Has('ManageWeb')
}

function Invoke-PulseHubApps {
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
    param(
        [ValidateSet('Inventory', 'DryRun', 'Plan', 'Install', 'PreviewAdminRemoval', 'RemoveAdmin')][string]$Mode = 'DryRun',
        [switch]$DryRun,
        [switch]$SearchOnly,
        [ValidateSet('DryRun', 'Plan', 'Apply')][string]$SearchMode = 'DryRun',
        [string]$HubSiteUrl = 'https://example.sharepoint.com/sites/sample-6a32ecd0',
        [string]$AdminUrl = 'https://example-admin.sharepoint.com',
        [guid]$ClientId = 'ec318d33-5d9e-5cc5-931d-0962596087e7',
        [string]$ManifestPath = (Join-Path $PSScriptRoot 'PulseApps.json'),
        [string[]]$AppKey,
        [string[]]$SiteUrl,
        [string[]]$ExcludeSiteUrl,
        [switch]$ExcludeHubSite,
        [string]$SiteListPath,
        [switch]$RequireAllApps,
        [switch]$ForceAuthentication,
        [string]$ReportDirectory = (Join-Path $PSScriptRoot 'Reports'),
        [ValidateRange(1, 3600)][int]$VerificationTimeoutSeconds = 180,
        [ValidateRange(1, 60)][int]$PollIntervalSeconds = 3
    )
    $ErrorActionPreference = 'Stop'
    $Mode = Resolve-PulseModeName $Mode
    $SearchMode = Resolve-PulseModeName $SearchMode
    $adminRemoval = $Mode -in @('PreviewAdminRemoval', 'RemoveAdmin')
    if ($DryRun) {
        if ($SearchOnly) { $SearchMode = 'DryRun' }
        elseif ($adminRemoval) { $Mode = 'PreviewAdminRemoval' }
        elseif ($Mode -ne 'Inventory') { $Mode = 'DryRun' }
    }
    if ($SearchOnly) {
        if ($Mode -ne 'DryRun') { throw 'SearchOnly requires app Mode DryRun.' }
        foreach ($name in @('ManifestPath', 'AppKey', 'RequireAllApps')) {
            if ($PSBoundParameters.ContainsKey($name)) { throw "$name does not apply to a search-only run." }
        }
    }
    if (-not $SearchOnly -and $SearchMode -ne 'DryRun') { throw 'Search Apply is available only through the standalone search command.' }
    # An empty filter supplied by a caller must not expand into a full-hub run.
    foreach ($name in @('AppKey', 'SiteUrl', 'ExcludeSiteUrl')) {
        if ($PSBoundParameters.ContainsKey($name)) {
            $values = @($PSBoundParameters[$name])
            if ($values.Count -eq 0 -or @($values | Where-Object { [string]::IsNullOrWhiteSpace([string]$_) }).Count -gt 0) {
                throw "$name was supplied without a value. Omit the parameter to use the default scope."
            }
        }
    }
    if ($PSBoundParameters.ContainsKey('SiteListPath') -and [string]::IsNullOrWhiteSpace($SiteListPath)) {
        throw 'SiteListPath was supplied without a path. No run was started.'
    }
    if ($adminRemoval) {
        if ($PSBoundParameters.ContainsKey('AppKey')) { throw 'Admin removal modes select only the Admin app. Omit AppKey.' }
        $AppKey = @('admin')
    }
    $hubUrl = ConvertTo-PulseUrl $HubSiteUrl
    $tenantHost = ([uri]$hubUrl).Host
    if ($tenantHost -notmatch '^[a-z0-9-]+\.sharepoint\.com$') { throw 'This script targets standard SharePoint Online tenant URLs.' }
    $admin = ConvertTo-PulseUrl $AdminUrl
    $expectedAdmin = 'https://' + $tenantHost.Replace('.sharepoint.com', '-admin.sharepoint.com')
    if ($admin -ne $expectedAdmin) { throw "Expected administration URL '$expectedAdmin'." }
    if ($ClientId -eq [guid]::Empty) { throw 'ClientId cannot be empty.' }
    $searchResultsPageUrl = 'https://example.sharepoint.com/sites/sample-522bdc7d/SitePages/Results.aspx'
    $runMode = if ($SearchOnly) { $SearchMode } else { $Mode }
    $selection = @(if (-not $SearchOnly) { Read-PulseSelection -Path $ManifestPath -AppKey $AppKey })
    if ($adminRemoval -and ($selection[0].appId -ne $script:PulseAdminAppId -or
        $selection[0].expectedTitle -ne $script:PulseAdminAppTitle)) {
        throw 'The Admin app identity in the manifest does not match the FraserHealth Pulse Admin catalogue entry.'
    }
    $providedSites = @()
    if ($SiteListPath) {
        $siteRows = @(Import-Csv -LiteralPath $SiteListPath -ErrorAction Stop)
        if ($siteRows.Count -eq 0 -or $null -eq $siteRows[0].PSObject.Properties['SiteUrl']) { throw 'Site list must contain a SiteUrl column and at least one site.' }
        $providedSites = @($siteRows | ForEach-Object { ConvertTo-PulseUrl ([string]$_.SiteUrl) $tenantHost } | Sort-Object -Unique)
    }
    $requested = @(if ($SiteUrl) { $SiteUrl | ForEach-Object { ConvertTo-PulseUrl $_ $tenantHost } | Sort-Object -Unique })
    $excluded = @(if ($ExcludeSiteUrl) { $ExcludeSiteUrl | ForEach-Object { ConvertTo-PulseUrl $_ $tenantHost } | Sort-Object -Unique })
    $targetSource = if ($SiteListPath) { 'ProvidedSiteList' } elseif ($requested.Count -gt 0) { 'ExplicitSites' } else { 'HubDiscovery' }
    $reportLabel = if ($SearchOnly) { 'Search' + $SearchMode } else { $Mode }
    $runPath = Join-Path $ReportDirectory ('{0}-{1}-{2}' -f (Get-Date -Format 'yyyyMMdd-HHmmss'), $reportLabel, [guid]::NewGuid().ToString('N').Substring(0, 8))
    # Local report creation is intentional in DryRun and WhatIf modes too.
    $null = New-Item -ItemType Directory -Path $runPath -Force -WhatIf:$false -ErrorAction Stop
    $runPath = (Get-Item -LiteralPath $runPath).FullName
    $resultsPath = Join-Path $runPath 'Results.csv'
    $summaryPath = Join-Path $runPath 'Summary.json'
    $searchSettingsPath = Join-Path $runPath 'SearchSettings.csv'
    $results = [System.Collections.Generic.List[object]]::new()
    $searchResults = [System.Collections.Generic.List[object]]::new()
    $siteChecks = [System.Collections.Generic.List[object]]::new()
    $cleanupWarnings = [System.Collections.Generic.List[string]]::new()
    $targets = @()
    $hubConnection = $null
    $adminConnection = $null
    $fatalError = $null
    $fatalErrorType = $null
    $stage = 'Initialize'
    $unresolved = 0
    $invalidApps = 0
    $startedUtc = [datetime]::UtcNow.ToString('o')
    $summary = $null
    try {
        $modeLabel = if ($runMode -eq 'DryRun') { 'Dry run' } else { $runMode }
        Write-Host "Mode: $modeLabel. Reports: $runPath"
        $stage = if ($SearchOnly) { 'ConnectHubSite' } else { 'ConnectCatalogueSite' }
        $hubConnection = Open-PulseConnection $hubUrl $ClientId -ForceAuthentication:$ForceAuthentication -CleanupWarnings $cleanupWarnings
        $resolvedByKey = @{}
        if (-not $SearchOnly) {
            $selection | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $runPath 'Selection.json') -Encoding utf8 -WhatIf:$false
            $stage = 'ReadCatalogue'
            $catalogue = @(Invoke-PulseRead { Get-PnPApp -Scope Tenant -Connection $hubConnection -ErrorAction Stop })
            $catalogue | Select-Object Id, Title, AppCatalogVersion, Deployed, IsClientSideSolution |
                Export-Csv -LiteralPath (Join-Path $runPath 'Catalogue.csv') -NoTypeInformation -Encoding utf8 -WhatIf:$false
            $resolved = @(Resolve-PulseCatalogueSelection -Selection $selection -Catalogue $catalogue)
            $unresolved = @($resolved | Where-Object State -ne 'Ready').Count
            $invalidApps = @($resolved | Where-Object State -eq 'ValidationFailed').Count
            foreach ($entry in $resolved) { $resolvedByKey[$entry.Key] = $entry }
            $resolved | Export-Csv -LiteralPath (Join-Path $runPath 'SelectedApps.csv') -NoTypeInformation -Encoding utf8 -WhatIf:$false
        }
        if ($Mode -ne 'Inventory') {
            $stage = 'ValidateSelection'
            if ($adminRemoval -and $unresolved -gt 0) { throw 'Could not verify the Admin app in the live catalogue. Review SelectedApps.csv.' }
            if ($RequireAllApps -and $unresolved -gt 0) { throw "$unresolved selected apps are not ready and RequireAllApps is set. Review SelectedApps.csv; no target sites were changed." }
            if ($SiteListPath -or $requested.Count -gt 0) {
                $stage = 'ValidateProvidedSiteListHub'
                $hubSite = Invoke-PulseRead { Get-PnPSite -Includes Id, Url, IsHubSite -Connection $hubConnection -ErrorAction Stop }
                if ((ConvertTo-PulseUrl ([string](Get-PulseProperty $hubSite 'Url')) $tenantHost) -ne $hubUrl -or
                    -not (Test-PulseTrue (Get-PulseProperty $hubSite 'IsHubSite'))) { throw 'Provided hub URL is not verified as a registered hub site.' }
                $hubSiteId = [guid](Get-PulseProperty $hubSite 'Id')
                $hubId = $hubSiteId
                if ($hubId -eq [guid]::Empty) { throw 'Hub site returned an empty ID.' }
                $children = if ($SiteListPath) { $providedSites } else { $requested }
            } else {
                $stage = 'ConnectAdminSite'
                $adminConnection = Open-PulseConnection $admin $ClientId -AdminConnection -ForceAuthentication:$ForceAuthentication -CleanupWarnings $cleanupWarnings
                $stage = 'DiscoverHubSites'
                $hubs = @(Invoke-PulseRead { Get-PnPHubSite -Identity $hubUrl -Connection $adminConnection -ErrorAction Stop })
                if ($hubs.Count -ne 1) { throw "Expected exactly one registered hub for '$hubUrl'." }
                if ((ConvertTo-PulseUrl ([string](Get-PulseProperty $hubs[0] 'SiteUrl')) $tenantHost) -ne $hubUrl) { throw 'Hub lookup returned a different site URL.' }
                $hubId = [guid](Get-PulseProperty $hubs[0] 'ID')
                $hubSiteId = [guid](Get-PulseProperty $hubs[0] 'SiteId')
                if ($hubId -eq [guid]::Empty -or $hubSiteId -eq [guid]::Empty) { throw 'Hub lookup returned an empty hub or site ID.' }
                $children = @(Invoke-PulseRead { Get-PnPHubSiteChild -Identity $hubUrl -Connection $adminConnection -ErrorAction Stop })
            }
            $members = @(
                foreach ($child in $children) {
                    $childUrl = if ($child -is [string]) { $child } else { Get-PulseProperty $child 'SiteUrl' (Get-PulseProperty $child 'Url') }
                    ConvertTo-PulseUrl ([string]$childUrl) $tenantHost
                }
                if (-not $ExcludeHubSite) { $hubUrl }
            ) | Sort-Object -Unique
            if ($ExcludeHubSite) { $members = @($members | Where-Object { $_ -ne $hubUrl }) }
            foreach ($url in $requested) { if ($url -notin $members) { throw "Requested site '$url' is not in the discovered hub target set." } }
            $targets = @($members | Where-Object { (-not $requested -or $_ -in $requested) -and $_ -notin $excluded })
            if ($targets.Count -eq 0) { throw 'No hub sites remain after target filtering.' }
            $targets | ForEach-Object { [pscustomobject]@{ SiteUrl = $_; IsHub = ($_ -eq $hubUrl) } } |
                Export-Csv -LiteralPath (Join-Path $runPath 'Sites.csv') -NoTypeInformation -Encoding utf8 -WhatIf:$false

            $targetNumber = 0
            foreach ($target in $targets) {
                $targetNumber++
                $stage = 'ProcessTargetSites'
                Write-Host "[$targetNumber/$($targets.Count)] Reading $target"
                $siteConnection = $null
                $siteProblem = $null
                $siteStatus = 'Ready'
                $canManageWeb = $null
                $protectedSite = $adminRemoval -and $target -eq $script:PulseAdminSiteUrl
                try {
                    if ($protectedSite) {
                        $siteStatus = 'ProtectedSite'
                    } else {
                        $siteConnection = Open-PulseConnection $target $ClientId -CleanupWarnings $cleanupWarnings
                        $membershipOptions = @{
                            Connection = $siteConnection
                            SiteUrl = $target
                            HubUrl = $hubUrl
                            HubId = $hubId
                            HubSiteId = $hubSiteId
                        }
                        if (-not (Test-PulseHubMembership @membershipOptions)) {
                            $siteStatus = 'SkippedNotInHub'
                            throw 'Site is no longer a direct member of this hub.'
                        }
                        $canManageWeb = Test-PulseSiteManageWebPermission $siteConnection
                        if (-not $canManageWeb) {
                            $siteStatus = 'InsufficientPermissions'
                            throw 'Current site permissions do not include ManageWeb. Use an account with the required Site Owner/Full Control access; a dry run cannot grant those rights.'
                        }
                    }
                } catch {
                    $siteProblem = $_.Exception.Message
                    if ($siteStatus -eq 'Ready') { $siteStatus = 'SiteUnavailable' }
                }
                try {
                    $siteCheck = [pscustomobject]@{
                        SiteUrl = $target
                        Status = $siteStatus
                        CanManageWeb = $canManageWeb
                        Message = [string]$siteProblem
                    }
                    $siteCheck | Export-Csv -LiteralPath (Join-Path $runPath 'SiteChecks.csv') -NoTypeInformation -Encoding utf8 -Append -WhatIf:$false -ErrorAction Stop
                    $siteChecks.Add($siteCheck)
                    if (-not $adminRemoval) {
                        $searchOptions = @{
                            Mode = 'DryRun'
                            SiteUrl = $target
                            HubSiteUrl = $hubUrl
                            HubId = $hubId
                            HubSiteId = $hubSiteId
                            ResultsPageUrl = $searchResultsPageUrl
                        }
                        if ($siteProblem) {
                            $searchOptions.SiteStatus = $siteStatus
                            $searchOptions.SiteMessage = $siteProblem
                            $searchRows = @(Get-PulseSearchAssessment @searchOptions)
                            $searchRows[0].Mode = $SearchMode
                        } else {
                            $searchOptions.Connection = $siteConnection
                            $searchOptions.Mode = $SearchMode
                            foreach ($name in @('WhatIf', 'Confirm')) {
                                if ($PSBoundParameters.ContainsKey($name)) { $searchOptions[$name] = $PSBoundParameters[$name] }
                            }
                            $searchRows = @(Invoke-PulseSearchSite @searchOptions -SnapshotDirectory (Join-Path $runPath 'SearchSnapshots'))
                        }
                        if ($searchRows.Count -ne 1 -or $searchRows[0].Mode -ne $SearchMode -or
                            $searchRows[0].SiteUrl -ne $target -or $searchRows[0].HubSiteUrl -ne $hubUrl -or
                            $searchRows[0].Status -notin @('PlannedChange', 'AlreadyConfigured', 'Applied', 'WhatIf', 'Declined', 'SkippedNotInHub', 'Failed', 'SiteUnavailable', 'InsufficientPermissions')) {
                            throw 'The search operation returned an unexpected result. No further sites or apps will be processed.'
                        }
                        Write-PulseResult $searchRows[0] $searchResults $searchSettingsPath
                        if ($searchRows[0].Status -eq 'SkippedNotInHub') {
                            $siteStatus = 'SkippedNotInHub'
                            $siteProblem = $searchRows[0].Message
                        }
                    }
                    foreach ($chosen in $selection) {
                        $preflight = $resolvedByKey[$chosen.key]
                        $row = [pscustomobject][ordered]@{
                            TimestampUtc = [datetime]::UtcNow.ToString('o')
                            Mode = $Mode
                            HubSiteUrl = $hubUrl
                            SiteUrl = $target
                            AppKey = $chosen.key
                            DisplayName = $chosen.displayName
                            AppId = $chosen.appId
                            CatalogueTitle = $preflight.CatalogueTitle
                            CatalogueVersion = $preflight.CatalogueVersion
                            InstalledBefore = ''
                            InstalledAfter = ''
                            UpgradeAvailable = $false
                            InstallAttempted = $false
                            Action = 'Read'
                            Status = ''
                            Message = ''
                        }
                        try {
                            if ($protectedSite) {
                                $row.Action = 'Skip'
                                $row.Status = 'ProtectedSite'
                                $row.Message = 'Pulse Intranet Operations is the designated Admin site.'
                                continue
                            }
                            $isAdminApp = $chosen.key -eq 'admin' -or $chosen.appId -eq $script:PulseAdminAppId -or
                                $chosen.expectedTitle -eq $script:PulseAdminAppTitle
                            if (-not $adminRemoval -and -not $siteProblem -and $isAdminApp -and $target -ne $script:PulseAdminSiteUrl) {
                                $row.Action = 'Skip'
                                $row.Status = 'OutsideAppScope'
                                $row.Message = "Admin Tools is scoped to $script:PulseAdminSiteUrl."
                                continue
                            }
                            if ($preflight.State -ne 'Ready') {
                                $row.Action = 'Skip'
                                $row.Status = $preflight.State
                                $row.Message = $preflight.Message
                                continue
                            }
                            if ($siteProblem) { throw $siteProblem }
                            $apps = @(Invoke-PulseRead { Get-PnPApp -Identity $chosen.appId -Scope Tenant -Connection $siteConnection -ErrorAction Stop })
                            $availability = Get-PulseAppAvailability -Apps $apps -Selection $chosen -ExpectedVersion ([version]$preflight.CatalogueVersion)
                            if ($availability.State -ne 'Ready') {
                                if (-not $adminRemoval -and $availability.State -like 'Skipped*') {
                                    $row.Action = 'Skip'
                                    $row.Status = $availability.State
                                    $row.Message = $availability.Message
                                    continue
                                }
                                throw $availability.Message
                            }
                            $before = ConvertTo-PulseVersion (Get-PulseProperty $apps[0] 'InstalledVersion')
                            $row.InstalledBefore = [string]$before
                            if ($adminRemoval) {
                                if ($null -eq $before) {
                                    $row.Action = 'Skip'
                                    $row.Status = 'AlreadyAbsent'
                                } else {
                                    $row.Action = 'Uninstall'
                                    if ($Mode -eq 'PreviewAdminRemoval') { $row.Status = 'PlannedRemoval' }
                                    elseif (-not $PSCmdlet.ShouldProcess($target, "Uninstall '$($chosen.expectedTitle)' ($($chosen.appId))")) {
                                        $row.Status = if ($WhatIfPreference) { 'WhatIf' } else { 'Declined' }
                                    } elseif (-not (Test-PulseHubMembership @membershipOptions)) {
                                        $row.Action = 'Skip'
                                        $row.Status = 'SkippedNotInHub'
                                        $row.Message = 'Site left the selected hub before uninstallation.'
                                    } else {
                                        Uninstall-PnPApp -Identity $chosen.appId -Scope Tenant -Connection $siteConnection -ErrorAction Stop | Out-Null
                                        Wait-PulseAppState -Connection $siteConnection -Selection $chosen -ExpectedVersion ([version]$preflight.CatalogueVersion) -TimeoutSeconds $VerificationTimeoutSeconds -PollIntervalSeconds $PollIntervalSeconds -Removing
                                        $row.Status = 'Removed'
                                    }
                                }
                                continue
                            }
                            if ($null -ne $before) {
                                $row.InstalledAfter = [string]$before
                                $row.UpgradeAvailable = $before -lt [version]$preflight.CatalogueVersion
                                $row.Action = 'Skip'
                                $row.Status = 'AlreadyInstalled'
                                if ($row.UpgradeAvailable) { $row.Message = 'An older version is installed. This add-only script does not upgrade existing apps.' }
                            } else {
                                $row.Action = 'Install'
                                if ($Mode -eq 'DryRun') { $row.Status = 'PlannedInstall' }
                                elseif (-not $PSCmdlet.ShouldProcess($target, "Install Pulse app '$($chosen.displayName)' ($($chosen.appId))")) {
                                    $row.Status = if ($WhatIfPreference) { 'WhatIf' } else { 'Declined' }
                                } else {
                                    # Discovery is a snapshot. Recheck membership before each write.
                                    if (-not (Test-PulseHubMembership @membershipOptions)) {
                                        $siteStatus = 'SkippedNotInHub'
                                        $siteProblem = 'Site left the selected hub before installation. Remaining apps on this site were skipped.'
                                        $row.Action = 'Skip'
                                        $row.Status = $siteStatus
                                        $row.Message = $siteProblem
                                        continue
                                    }
                                    # Submit once; retrying a write after an uncertain response can duplicate it.
                                    $row.InstallAttempted = $true
                                    Install-PnPApp -Identity $chosen.appId -Scope Tenant -Connection $siteConnection -ErrorAction Stop | Out-Null
                                    $verificationOptions = @{
                                        Connection = $siteConnection
                                        Selection = $chosen
                                        ExpectedVersion = [version]$preflight.CatalogueVersion
                                        TimeoutSeconds = $VerificationTimeoutSeconds
                                        PollIntervalSeconds = $PollIntervalSeconds
                                    }
                                    $row.InstalledAfter = [string](Wait-PulseAppState @verificationOptions)
                                    $row.Status = 'Installed'
                                }
                            }
                        } catch {
                            $row.Status = if ($siteProblem) { $siteStatus } else { 'Failed' }
                            $row.Message = $_.Exception.Message
                        } finally {
                            # Also runs for skipped entries. Keep persistence outside
                            # the action catch so a write failure stops the next app.
                            Write-PulseResult $row $results $resultsPath
                        }
                    }
                } finally { Close-PulseConnection $siteConnection -Warnings $cleanupWarnings }
            }
        }
    } catch {
        $fatalError = $_.Exception.Message
        $fatalErrorType = $_.Exception.GetType().FullName
        @("Stage: $stage", "Exception type: $fatalErrorType", "Message: $fatalError", "PowerShell stack: $($_.ScriptStackTrace)") |
            Set-Content -LiteralPath (Join-Path $runPath 'ErrorDetails.txt') -Encoding utf8 -WhatIf:$false -ErrorAction Stop
    } finally {
        Close-PulseConnection $adminConnection -Warnings $cleanupWarnings
        Close-PulseConnection $hubConnection -Warnings $cleanupWarnings
        $failed = @($results | Where-Object { $_.Status -in $script:FailureStatuses }).Count
        $badSites = @($siteChecks | Where-Object { $_.Status -in @('SiteUnavailable', 'InsufficientPermissions') }).Count
        $skipped = @($results | Where-Object { $_.Status -like 'Skipped*' }).Count
        $searchFailures = @($searchResults | Where-Object { $_.Status -in $script:FailureStatuses }).Count
        $searchSkipped = @($searchResults | Where-Object Status -eq 'SkippedNotInHub').Count
        $hasFailures = ([bool]$fatalError -or $failed -gt 0 -or $badSites -gt 0 -or $searchFailures -gt 0 -or ($Mode -ne 'Inventory' -and $invalidApps -gt 0))
        $hasWarnings = ($unresolved -gt 0 -or $skipped -gt 0 -or $searchSkipped -gt 0 -or $cleanupWarnings.Count -gt 0 -or @($results | Where-Object UpgradeAvailable -eq $true).Count -gt 0)
        $summary = [pscustomobject][ordered]@{
            Operation = if ($SearchOnly) { 'SearchOnly' } elseif ($adminRemoval) { 'AdminRemoval' } else { 'AppsAndSearch' }
            Mode = $runMode
            HubSiteUrl = $hubUrl
            StartedUtc = $startedUtc
            FinishedUtc = [datetime]::UtcNow.ToString('o')
            TargetSource = $targetSource
            SiteListPath = $SiteListPath
            RequireAllApps = $RequireAllApps.IsPresent
            SelectedAppCount = $selection.Count
            TargetSiteCount = $targets.Count
            ResultCount = $results.Count
            UnresolvedApps = $unresolved
            InvalidApps = $invalidApps
            FailedActions = $failed
            FailedSites = $badSites
            PlannedInstalls = @($results | Where-Object Status -eq 'PlannedInstall').Count
            Installed = @($results | Where-Object Status -eq 'Installed').Count
            AlreadyInstalled = @($results | Where-Object Status -eq 'AlreadyInstalled').Count
            SkippedUnavailableApps = @($results | Where-Object { $_.Status -in $script:UnavailableAppStatuses }).Count
            SkippedNotInHub = @($results | Where-Object Status -eq 'SkippedNotInHub').Count
            WhatIfActions = @($results | Where-Object Status -eq 'WhatIf').Count
            SearchSettingsMode = if ($Mode -eq 'Inventory' -or $adminRemoval) { 'NotRun' } else { $SearchMode }
            SearchResultsPageUrl = $searchResultsPageUrl
            SearchResultCount = $searchResults.Count
            SearchPlannedChanges = @($searchResults | Where-Object Status -eq 'PlannedChange').Count
            SearchAlreadyConfigured = @($searchResults | Where-Object Status -eq 'AlreadyConfigured').Count
            SearchSkippedNotInHub = $searchSkipped
            SearchFailedSites = $searchFailures
            SearchChangesApplied = @($searchResults | Where-Object Status -eq 'Applied').Count
            SearchWhatIfActions = @($searchResults | Where-Object Status -eq 'WhatIf').Count
            HasFailures = $hasFailures
            HasWarnings = $hasWarnings
            Outcome = if ($hasFailures) { 'CompletedWithErrors' } elseif ($hasWarnings) { 'CompletedWithWarnings' } else { 'Completed' }
            FatalError = $fatalError
            FatalStage = if ($fatalError) { $stage } else { $null }
            FatalErrorType = $fatalErrorType
            ReportDirectory = $runPath
            CleanupWarnings = @($cleanupWarnings.ToArray())
            ResultsPath = if ($results.Count) { $resultsPath } else { $null }
            SearchSettingsPath = if ($searchResults.Count) { $searchSettingsPath } else { $null }
            SummaryPath = $summaryPath
            SiteChecksPath = if ($siteChecks.Count) { Join-Path $runPath 'SiteChecks.csv' } else { $null }
            SelectedAppsPath = if ($SearchOnly) { $null } else { Join-Path $runPath 'SelectedApps.csv' }
            TerminalSummaryPath = Join-Path $runPath 'Summary.txt'
        }
        if ($adminRemoval) {
            $summary | Add-Member -NotePropertyMembers @{
                ProtectedSiteUrl = $script:PulseAdminSiteUrl
                PlannedRemovals = @($results | Where-Object Status -eq 'PlannedRemoval').Count
                Removed = @($results | Where-Object Status -eq 'Removed').Count
                AlreadyAbsent = @($results | Where-Object Status -eq 'AlreadyAbsent').Count
            }
        }
        $summary | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $summaryPath -Encoding utf8 -WhatIf:$false -ErrorAction Stop
    }
    return $summary
}

function Format-PulseRunSummary {
    [CmdletBinding()]
    param([Parameter(Mandatory)]$Summary)
    $lines = [System.Collections.Generic.List[string]]::new()
    $searchOnly = (Get-PulseProperty $Summary 'Operation') -eq 'SearchOnly'
    $adminRemoval = (Get-PulseProperty $Summary 'Operation') -eq 'AdminRemoval'
    $mode = if ($Summary.Mode -eq 'DryRun') { 'Dry run' } else { [string]$Summary.Mode }
    if ((Get-PulseProperty $Summary 'WhatIfActions' 0) -gt 0 -or
        (Get-PulseProperty $Summary 'SearchWhatIfActions' 0) -gt 0) { $mode += ' (WhatIf)' }
    $scope = switch ($Summary.TargetSource) {
        'HubDiscovery' { 'All directly associated hub sites, plus the hub unless excluded' }
        'ExplicitSites' { 'Only the site URLs supplied to this command' }
        'ProvidedSiteList' { 'Sites from the supplied CSV, with any requested filters' }
        default { [string]$Summary.TargetSource }
    }
    $lines.Add('')
    $title = if ($searchOnly) { 'PULSE SEARCH SETTINGS - RUN SUMMARY' } else { 'PULSE APPS - RUN SUMMARY' }
    $lines.Add($title)
    $lines.Add("Mode: $mode | Outcome: $($Summary.Outcome)")
    $lines.Add("Hub: $($Summary.HubSiteUrl)")
    if ($Summary.Mode -eq 'Inventory') { $scope = 'Catalogue inventory only; no target site processing' }
    $lines.Add("Scope: $scope")
    if ($searchOnly) {
        $lines.Add("Target sites: $($Summary.TargetSiteCount)")
    } elseif ($adminRemoval) {
        $lines.Add("Protected site: $($Summary.ProtectedSiteUrl)")
        $lines.Add(("Target sites: {0} | Would remove: {1} | Removed: {2} | Already absent: {3} | WhatIf: {4}" -f
            $Summary.TargetSiteCount, $Summary.PlannedRemovals, $Summary.Removed, $Summary.AlreadyAbsent, $Summary.WhatIfActions))
        $lines.Add("Outside-hub skips: $($Summary.SkippedNotInHub) | Failed actions: $($Summary.FailedActions) | Failed sites: $($Summary.FailedSites)")
    } else {
        $lines.Add("Target sites: $($Summary.TargetSiteCount) | Selected apps: $($Summary.SelectedAppCount) | Site/app results: $($Summary.ResultCount)")
        $lines.Add(('Installed: {0} | Already present: {1} | Would install: {2} | WhatIf: {3}' -f $Summary.Installed, $Summary.AlreadyInstalled, $Summary.PlannedInstalls, (Get-PulseProperty $Summary 'WhatIfActions' 0)))
        $lines.Add(('Unavailable app selections: {0} | Unavailable app skips: {1} | Outside-hub skips: {2}' -f $Summary.UnresolvedApps, $Summary.SkippedUnavailableApps, $Summary.SkippedNotInHub))
        $lines.Add("Failed site/app actions: $($Summary.FailedActions) | Failed sites: $($Summary.FailedSites)")
    }
    $rows = @()
    if ($Summary.ResultsPath -and (Test-Path -LiteralPath $Summary.ResultsPath)) { $rows = @(Import-Csv -LiteralPath $Summary.ResultsPath -ErrorAction Stop) }
    if ($rows.Count -and -not $adminRemoval) {
        $table = @($rows | Group-Object AppKey | ForEach-Object {
            $group = @($_.Group)
            [pscustomobject][ordered]@{
                App = $_.Name
                Installed = @($group | Where-Object Status -eq 'Installed').Count
                Present = @($group | Where-Object Status -eq 'AlreadyInstalled').Count
                Planned = @($group | Where-Object { $_.Status -in @('PlannedInstall','WhatIf') }).Count
                Skipped = @($group | Where-Object { $_.Status -like 'Skipped*' -or $_.Status -eq 'OutsideAppScope' }).Count
                Errors = @($group | Where-Object { $_.Status -in $script:FailureStatuses }).Count
            }
        })
        $lines.Add('')
        $lines.Add(($table | Format-Table -AutoSize | Out-String -Width 140).Trim())
    }
    if ($rows.Count) {
        $errors = @($rows | Where-Object { $_.Status -in $script:FailureStatuses })
        if ($errors.Count) {
            $lines.Add('Errors (first 10; see Results.csv for all details):')
            foreach ($row in @($errors | Select-Object -First 10)) { $lines.Add("  $($row.SiteUrl) | $($row.AppKey): $($row.Message)") }
        }
    }
    if ((Get-PulseProperty $Summary 'SearchSettingsMode') -in @('DryRun', 'Apply')) {
        $lines.Add('')
        if ($Summary.SearchSettingsMode -eq 'DryRun') {
            $lines.Add('SEARCH SETTINGS - DRY RUN (no search settings changed)')
        } else {
            $lines.Add(('SEARCH SETTINGS - APPLY | Verified changes: {0} | WhatIf: {1}' -f $Summary.SearchChangesApplied, $Summary.SearchWhatIfActions))
        }
        $lines.Add("Results page: $($Summary.SearchResultsPageUrl)")
        $lines.Add(('Site results: {0} | Would change: {1} | Already configured: {2} | Outside-hub skips: {3} | Failed: {4}' -f
            $Summary.SearchResultCount, $Summary.SearchPlannedChanges, $Summary.SearchAlreadyConfigured,
            $Summary.SearchSkippedNotInHub, $Summary.SearchFailedSites))
        if ($Summary.SearchSettingsPath -and (Test-Path -LiteralPath $Summary.SearchSettingsPath)) {
            $searchErrors = @(Import-Csv -LiteralPath $Summary.SearchSettingsPath -ErrorAction Stop |
                Where-Object { $_.Status -in $script:FailureStatuses })
            if ($searchErrors.Count) {
                $lines.Add('Search errors (first 10; see SearchSettings.csv):')
                foreach ($row in @($searchErrors | Select-Object -First 10)) {
                    $lines.Add("  $($row.SiteUrl): $($row.Message)")
                }
            }
        }
    }
    $selectedPath = Join-Path $Summary.ReportDirectory 'SelectedApps.csv'
    if (Test-Path -LiteralPath $selectedPath) {
        $pending = @(Import-Csv -LiteralPath $selectedPath | Where-Object State -ne 'Ready')
        if ($pending.Count) {
            $lines.Add('')
            $lines.Add('Selections not ready:')
            foreach ($app in $pending) { $lines.Add("  $($app.Key) | $($app.State): $($app.Message)") }
        }
    }
    if ($Summary.FatalError) {
        $lines.Add('')
        $lines.Add("Stopped at $($Summary.FatalStage): $($Summary.FatalError)")
        if ($Summary.FatalStage -in @('ConnectAdminSite','DiscoverHubSites')) {
            $lines.Add('Automatic hub discovery needs tenant administration access. Use -ForceAuthentication to choose the authorized account, or supply -SiteUrl / -SiteListPath for known targets.')
        }
    }
    foreach ($warning in @(Get-PulseProperty $Summary 'CleanupWarnings' @())) {
        $lines.Add("Connection cleanup: $warning")
    }
    $lines.Add('')
    $lines.Add("Logs: $($Summary.ReportDirectory)")
    if ($searchOnly) {
        $lines.Add('Review Summary.txt, SearchSettings.csv, SiteChecks.csv, Sites.csv, and Summary.json when present.')
    } elseif ($adminRemoval) {
        $lines.Add('Review Summary.txt, Results.csv, SiteChecks.csv, and Summary.json when present.')
    } else {
        $lines.Add('Review Summary.txt, Results.csv, SiteChecks.csv, SearchSettings.csv, and Summary.json when present.')
    }
    return ($lines -join [Environment]::NewLine)
}

function Get-PulseSearchAssessment {
    [CmdletBinding(DefaultParameterSetName = 'Connected')]
    param(
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$SiteUrl,
        [Parameter(Mandatory, ParameterSetName = 'Connected')][ValidateNotNull()]$Connection,
        [Parameter(Mandatory, ParameterSetName = 'Unavailable')]
        [ValidateSet('SiteUnavailable', 'InsufficientPermissions', 'SkippedNotInHub')][string]$SiteStatus,
        [Parameter(Mandatory, ParameterSetName = 'Unavailable')][ValidateNotNullOrEmpty()][string]$SiteMessage,
        [Parameter(Mandatory)][guid]$HubId,
        [Parameter(Mandatory)][guid]$HubSiteId,
        [string]$HubSiteUrl = 'https://example.sharepoint.com/sites/sample-6a32ecd0',
        [string]$ResultsPageUrl = 'https://example.sharepoint.com/sites/sample-522bdc7d/SitePages/Results.aspx',
        [ValidateSet('DryRun', 'Plan')][string]$Mode = 'DryRun'
    )

    $ErrorActionPreference = 'Stop'
    Set-StrictMode -Version Latest
    $Mode = Resolve-PulseModeName $Mode

    $hubUrl = ConvertTo-PulseUrl $HubSiteUrl
    $tenantHost = ([uri]$hubUrl).Host
    if ($tenantHost -notmatch '^[a-z0-9-]+\.sharepoint\.com$') {
        throw 'This script targets standard SharePoint Online tenant URLs.'
    }
    $targetUrl = ConvertTo-PulseUrl $SiteUrl $tenantHost
    $proposedUrl = ConvertTo-PulseUrl $ResultsPageUrl $tenantHost
    if ($HubId -eq [guid]::Empty -or $HubSiteId -eq [guid]::Empty) {
        throw 'HubId and HubSiteId must contain the hub identities verified by the caller.'
    }
    if ($PSCmdlet.ParameterSetName -eq 'Connected') {
        if ($null -eq $Connection.PSObject.Properties['Url'] -or
            (ConvertTo-PulseUrl ([string]$Connection.Url) $tenantHost) -ne $targetUrl) {
            throw 'The supplied connection URL does not match the target site.'
        }
    }

    $result = [pscustomobject][ordered]@{
        TimestampUtc = [datetime]::UtcNow.ToString('o')
        Mode = $Mode
        HubSiteUrl = $hubUrl
        SiteUrl = $targetUrl
        SiteId = ''
        SettingKey = 'SRCH_SB_SET_SITE'
        WriteAttempted = $false
        Verified = $false
        BeforePath = ''
        AfterPath = ''
        CurrentSettingPresent = $false
        CurrentSettingsJson = ''
        CurrentInherit = $null
        CurrentResultsPageUrl = ''
        ResolvedCurrentResultsPageUrl = ''
        CurrentShowNavigation = $null
        ProposedInherit = $false
        ProposedResultsPageUrl = $proposedUrl
        ProposedShowNavigation = $false
        ProposedSettingsJson = ''
        NeedsChange = $null
        Action = 'Read'
        Status = 'Failed'
        Message = ''
    }

    if ($PSCmdlet.ParameterSetName -eq 'Unavailable') {
        $result.Action = 'Skip'
        $result.Status = $SiteStatus
        $result.Message = $SiteMessage
        return $result
    }

    try {
        $site = Invoke-PulseRead {
            Get-PnPSite -Includes Id, Url, HubSiteId, IsHubSite -Connection $Connection -ErrorAction Stop
        }
        if ((ConvertTo-PulseUrl ([string]$site.Url) $tenantHost) -ne $targetUrl) {
            throw 'Connected site identity does not match the target site collection URL.'
        }
        $siteId = [guid]$site.Id
        if ($siteId -eq [guid]::Empty) { throw 'The connected site returned an empty ID.' }
        $result.SiteId = $siteId.ToString()
        if ($targetUrl -eq $hubUrl) {
            if ($siteId -ne $HubSiteId -or $site.IsHubSite -isnot [bool] -or -not $site.IsHubSite) {
                throw 'Connected hub site identity or registration does not match the selected hub.'
            }
        } elseif ([guid]$site.HubSiteId -ne $HubId) {
            $result.Action = 'Skip'
            $result.Status = 'SkippedNotInHub'
            $result.Message = 'Site is no longer a direct member of the selected hub.'
            return $result
        }

        $web = Invoke-PulseRead { Get-PnPWeb -Includes Url -Connection $Connection -ErrorAction Stop }
        if ((ConvertTo-PulseUrl ([string]$web.Url) $tenantHost) -ne $targetUrl) {
            throw 'The property bag connection must address the site collection root web.'
        }
        $rawSettings = Invoke-PulseRead {
            Get-PnPPropertyBag -Key $result.SettingKey -Connection $Connection -ErrorAction Stop
        }
        if ($null -ne $rawSettings -and $rawSettings -isnot [string]) {
            throw 'The site collection search setting is not a JSON string.'
        }

        $result.CurrentSettingsJson = [string]$rawSettings
        $result.CurrentSettingPresent = -not [string]::IsNullOrWhiteSpace($rawSettings)
        $settings = [ordered]@{}
        if ($result.CurrentSettingPresent) {
            $settings = ConvertFrom-Json -InputObject $rawSettings -AsHashtable -NoEnumerate -ErrorAction Stop
            if ($settings -isnot [System.Collections.IDictionary]) {
                throw 'The site collection search setting must be a JSON object.'
            }
            foreach ($key in @('Inherit', 'ResultsPageAddress', 'ShowNavigation')) {
                if (-not $settings.Contains($key)) { throw "The existing search setting is missing '$key'." }
            }
            if ($settings['Inherit'] -isnot [bool] -or $settings['ShowNavigation'] -isnot [bool]) {
                throw 'The existing Inherit and ShowNavigation values must be JSON Booleans.'
            }
            $currentUrl = $settings['ResultsPageAddress']
            if ($null -ne $currentUrl -and $currentUrl -isnot [string]) {
                throw 'The existing ResultsPageAddress must be a string or null.'
            }
            $result.CurrentInherit = $settings['Inherit']
            $result.CurrentShowNavigation = $settings['ShowNavigation']
            $result.CurrentResultsPageUrl = [string]$currentUrl
            if (-not [string]::IsNullOrWhiteSpace($currentUrl)) {
                $resolvedUrl = $null
                if ([uri]::TryCreate([uri]($targetUrl + '/'), $currentUrl, [ref]$resolvedUrl)) {
                    $result.ResolvedCurrentResultsPageUrl = $resolvedUrl.AbsoluteUri
                }
            }
        }

        $sameUrl = [string]::Equals($result.ResolvedCurrentResultsPageUrl, $proposedUrl, [StringComparison]::OrdinalIgnoreCase)
        $result.NeedsChange = -not ($result.CurrentSettingPresent -and
            $result.CurrentInherit -eq $false -and $result.CurrentShowNavigation -eq $false -and $sameUrl)

        # Change only the three fields represented by the requested UI selection.
        # Preserve any other fields in the proposed snapshot for later review.
        $settings['Inherit'] = $false
        $settings['ResultsPageAddress'] = $proposedUrl
        $settings['ShowNavigation'] = $false
        $result.ProposedSettingsJson = ConvertTo-Json -InputObject $settings -Depth 100 -Compress -WarningAction Stop -ErrorAction Stop
        if ($result.NeedsChange) {
            $result.Action = 'DryRun'
            $result.Status = 'PlannedChange'
            $result.Message = 'Would select the custom results page and disable inheritance. No changes were made.'
            if (-not $result.CurrentSettingPresent) {
                $result.Message += ' No explicit site collection value is stored; effective inherited settings were not resolved.'
            }
        } else {
            $result.Action = 'Skip'
            $result.Status = 'AlreadyConfigured'
            $result.Message = 'The custom results page is already selected with inheritance and navigation disabled.'
        }
    } catch {
        $result.Status = 'Failed'
        $result.Message = $_.Exception.Message
    }

    return $result
}


function Get-PulseSearchSnapshot {
    param($Connection, [string]$SiteUrl, [string]$HubSiteUrl, [guid]$HubId, [guid]$HubSiteId, [string]$ResultsPageUrl)
    $options = @{ SiteUrl=$SiteUrl; Connection=$Connection; HubSiteUrl=$HubSiteUrl; HubId=$HubId; HubSiteId=$HubSiteId; ResultsPageUrl=$ResultsPageUrl }
    $web = Invoke-PulseRead { Get-PnPWeb -Includes Url, AllProperties -Connection $Connection -ErrorAction Stop }
    if ((ConvertTo-PulseUrl ([string]$web.Url)) -ne $SiteUrl) { throw 'Search connection does not address the target site collection root.' }
    # PnP can return cached properties. Refresh before evaluating or verifying a write.
    Invoke-PulseRead {
        $web.AllProperties.RefreshLoad()
        $Connection.Context.ExecuteQuery()
    } | Out-Null
    $assessment = Get-PulseSearchAssessment @options
    if ($assessment.Status -notin @('PlannedChange', 'AlreadyConfigured')) { throw "Search assessment failed. $($assessment.Message)" }
    $properties = $web.AllProperties.FieldValues
    [pscustomobject]@{
        Assessment = $assessment
        Web = $web
        SearchCenterPresent = $properties.ContainsKey('SRCH_ENH_FTR_URL_SITE')
        SearchCenterUrl = if ($properties.ContainsKey('SRCH_ENH_FTR_URL_SITE')) { [string]$properties['SRCH_ENH_FTR_URL_SITE'] } else { $null }
    }
}

function Save-PulseSearchSnapshot {
    param($Snapshot, [string]$Path)
    [pscustomobject]@{
        CapturedUtc = [datetime]::UtcNow.ToString('o')
        SearchCenterPresent = $Snapshot.SearchCenterPresent
        SearchCenterUrl = $Snapshot.SearchCenterUrl
        SearchSettings = $Snapshot.Assessment
    } | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $Path -Encoding utf8 -WhatIf:$false -ErrorAction Stop
}

function Write-PulseSearchValue {
    param($Web, [string]$SiteUrl, [string]$ResultsPageUrl, [string]$Value)
    if ((ConvertTo-PulseUrl ([string]$Web.Url)) -ne $SiteUrl -or
        (ConvertTo-PulseUrl ([string]$Web.Context.Url)) -ne $SiteUrl) {
        throw 'Search write context does not match the validated target site.'
    }
    $setting = ConvertFrom-Json -InputObject $Value -AsHashtable -ErrorAction Stop
    if ($setting -isnot [System.Collections.IDictionary] -or $setting['Inherit'] -isnot [bool] -or $setting['Inherit'] -or
        $setting['ShowNavigation'] -isnot [bool] -or $setting['ShowNavigation'] -or
        $setting['ResultsPageAddress'] -ne $ResultsPageUrl) {
        throw 'Search write does not match the requested custom results-page setting.'
    }
    $Web.AllProperties['SRCH_SB_SET_SITE'] = $Value
    $Web.Update()
    # Submit once. Do not change NoScript policy or retry an uncertain write.
    $Web.Context.ExecuteQuery()
}

function Invoke-PulseSearchSite {
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
    param(
        [ValidateSet('DryRun', 'Plan', 'Apply')][string]$Mode = 'DryRun',
        [Parameter(Mandatory)]$Connection,
        [Parameter(Mandatory)][string]$SiteUrl,
        [Parameter(Mandatory)][string]$HubSiteUrl,
        [Parameter(Mandatory)][guid]$HubId,
        [Parameter(Mandatory)][guid]$HubSiteId,
        [Parameter(Mandatory)][string]$ResultsPageUrl,
        [Parameter(Mandatory)][string]$SnapshotDirectory
    )
    $Mode = Resolve-PulseModeName $Mode
    $options = @{ Connection=$Connection; SiteUrl=$SiteUrl; HubSiteUrl=$HubSiteUrl; HubId=$HubId; HubSiteId=$HubSiteId; ResultsPageUrl=$ResultsPageUrl }
    $row = Get-PulseSearchAssessment @options
    $row.Mode = $Mode
    if ($Mode -eq 'DryRun' -or $row.Status -notin @('PlannedChange', 'AlreadyConfigured')) { return $row }
    $stage = 'ReadBefore'
    $resultPath = $null
    try {
        $before = Get-PulseSearchSnapshot @options
        $row = $before.Assessment
        $row.Mode = $Mode
        $stage = 'SaveBefore'
        $sitePath = Join-Path $SnapshotDirectory $row.SiteId
        $null = New-Item -ItemType Directory -Path $sitePath -Force -WhatIf:$false -ErrorAction Stop
        $row.BeforePath = Join-Path $sitePath 'Before.json'
        $resultPath = Join-Path $sitePath 'Result.json'
        Save-PulseSearchSnapshot $before $row.BeforePath
        if ($row.Status -eq 'AlreadyConfigured') {
            $row.Verified = $true
            $row.Message = 'The requested search setting is already present. No write was submitted.'
        } elseif (-not $PSCmdlet.ShouldProcess($SiteUrl, "Set the search results page to $ResultsPageUrl")) {
            $row.Action = 'Skip'
            $row.Status = if ($WhatIfPreference) { 'WhatIf' } else { 'Declined' }
            $row.Message = 'No search-setting write was submitted.'
        } else {
            $stage = 'RevalidateBeforeApply'
            $current = Get-PulseSearchSnapshot @options
            if ($current.Assessment.SiteId -ne $row.SiteId) { throw 'Site identity changed after preflight.' }
            if ($current.Assessment.Status -eq 'AlreadyConfigured') {
                $row.Status = 'AlreadyConfigured'
                $row.Verified = $true
                $row.Message = 'The requested setting appeared after preflight. No write was needed.'
            } else {
                if ($current.Assessment.CurrentSettingsJson -cne $row.CurrentSettingsJson -or
                    $current.SearchCenterPresent -ne $before.SearchCenterPresent -or $current.SearchCenterUrl -cne $before.SearchCenterUrl) {
                    throw 'Search settings changed after preflight. Run a new dry run before retrying.'
                }
                $stage = 'SaveAttempt'
                $row.Action = 'Apply'
                $row.Status = 'ApplyAttempted'
                $row.WriteAttempted = $true
                $row | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $resultPath -Encoding utf8 -WhatIf:$false -ErrorAction Stop
                $stage = 'ApplySearchSetting'
                Write-PulseSearchValue -Web $current.Web -SiteUrl $SiteUrl -ResultsPageUrl $ResultsPageUrl -Value $current.Assessment.ProposedSettingsJson
                $stage = 'VerifySearchSetting'
                $after = Get-PulseSearchSnapshot @options
                $row.AfterPath = Join-Path $sitePath 'After.json'
                $stage = 'SaveAfter'
                Save-PulseSearchSnapshot $after $row.AfterPath
                $stage = 'VerifySearchSetting'
                if ($after.Assessment.SiteId -ne $row.SiteId -or $after.Assessment.Status -ne 'AlreadyConfigured') {
                    throw 'The expected saved search setting could not be verified.'
                }
                if ($after.SearchCenterPresent -ne $before.SearchCenterPresent -or $after.SearchCenterUrl -cne $before.SearchCenterUrl) {
                    throw 'The separate Search Center URL changed during this operation. Review the snapshots.'
                }
                $row.Status = 'Applied'
                $row.Verified = $true
                $row.Message = 'The custom results-page setting was saved and read back from SharePoint.'
            }
        }
    } catch {
        $row.Status = 'Failed'
        $row.Message = "$stage`: $($_.Exception.Message)"
        if ($row.WriteAttempted) { $row.Message += ' A write was attempted; check the site state before retrying.' }
        # Stop on report storage failure before another site can be changed.
        if ($stage -like 'Save*') { throw }
    } finally {
        if ($resultPath) {
            $row | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $resultPath -Encoding utf8 -WhatIf:$false -ErrorAction Stop
        }
    }
    return $row
}

Export-ModuleMember -Function Invoke-PulseHubApps, Format-PulseRunSummary




