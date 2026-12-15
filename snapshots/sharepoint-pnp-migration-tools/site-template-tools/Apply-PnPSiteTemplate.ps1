param(
    [Parameter(Mandatory = $true)]
    [string]$TargetSiteUrl,

    [Parameter(Mandatory = $false)]
    [string]$TemplatePath = ".\Templates\Cleared\SiteTemplate.xml",

    [Parameter(Mandatory = $false)]
    [switch]$ClearNavigation,

    [Parameter(Mandatory = $false)]
    [switch]$Interactive,

    # Optional AAD app registration for PnP's interactive auth.
    [Parameter(Mandatory = $false)]
    [string]$ClientId,

    # Managed metadata: term store group and term set for "FH Document category" (must exist in the target tenant).
    [Parameter(Mandatory = $false)]
    [string]$TaxonomyDocumentCategoryGroup = "FH Terms",

    [Parameter(Mandatory = $false)]
    [string]$TaxonomyDocumentCategoryTermSet = "Document Category",

    # Optional site property bag value applied after provisioning (removed from portable template XML).
    [Parameter(Mandatory = $false)]
    [string]$HealthAuthority,

    # Optional SPFx package path (.sppkg). If provided, package is added/published before template apply.
    [Parameter(Mandatory = $false)]
    [string]$SpfxPackagePath,

    # Optional SPFx app id (GUID). If omitted and package is provided, id is resolved from app catalog by package name.
    [Parameter(Mandatory = $false)]
    [string]$SpfxAppId = "96a9718a-4b05-5889-9e63-fca3ec66bc62",

    # Optional SPFx app name in Tenant App Catalog (Title/DeployedName/FileName).
    [Parameter(Mandatory = $false)]
    [string]$SpfxAppName,

    # Installs SPFx app to target site before template apply.
    [Parameter(Mandatory = $false)]
    [switch]$InstallSpfxApp = $true
)

$ErrorActionPreference = "Stop"

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path

function Ensure-PnPPowerShell {
    if (-not (Get-Module -ListAvailable -Name "PnP.PowerShell")) {
        Write-Host "PnP.PowerShell module not found. Installing for current user..." -ForegroundColor Yellow
        Install-Module -Name PnP.PowerShell -Scope CurrentUser -Force -AllowClobber
    }

    Import-Module PnP.PowerShell -ErrorAction Stop
}

function Resolve-TemplatePath([string]$Path) {
    if ([string]::IsNullOrWhiteSpace($Path)) {
        throw "TemplatePath is empty."
    }
    if ([System.IO.Path]::IsPathRooted($Path)) {
        return $Path
    }
    return Join-Path -Path $ScriptDir -ChildPath $Path
}

function Resolve-OptionalPath([string]$Path) {
    if ([string]::IsNullOrWhiteSpace($Path)) {
        return $null
    }
    if ([System.IO.Path]::IsPathRooted($Path)) {
        return $Path
    }
    return Join-Path -Path $ScriptDir -ChildPath $Path
}

Ensure-PnPPowerShell

$resolvedTemplatePath = Resolve-TemplatePath -Path $TemplatePath
if (-not (Test-Path -LiteralPath $resolvedTemplatePath)) {
    throw "Template file not found: $resolvedTemplatePath"
}

Write-Host "Connecting to target site: $TargetSiteUrl" -ForegroundColor Cyan
if ($Interactive) {
    if (-not [string]::IsNullOrWhiteSpace($ClientId)) {
        Connect-PnPOnline -Url $TargetSiteUrl -Interactive -ClientId $ClientId
    }
    else {
        Connect-PnPOnline -Url $TargetSiteUrl -Interactive
    }
}
else {
    if (-not [string]::IsNullOrWhiteSpace($ClientId)) {
        Connect-PnPOnline -Url $TargetSiteUrl -DeviceLogin -ClientId $ClientId
    }
    else {
        Connect-PnPOnline -Url $TargetSiteUrl -DeviceLogin
    }
}

# Optional pre-step: install SPFx app from Tenant App Catalog so page webparts are available before provisioning.
if ($InstallSpfxApp -or -not [string]::IsNullOrWhiteSpace($SpfxPackagePath) -or -not [string]::IsNullOrWhiteSpace($SpfxAppId)) {
    $resolvedSpfxPackagePath = Resolve-OptionalPath -Path $SpfxPackagePath

    if (-not [string]::IsNullOrWhiteSpace($resolvedSpfxPackagePath)) {
        if (-not (Test-Path -LiteralPath $resolvedSpfxPackagePath)) {
            throw "SPFx package file not found: $resolvedSpfxPackagePath"
        }

        Write-Host "Adding/publishing SPFx package: $resolvedSpfxPackagePath" -ForegroundColor Cyan
        Add-PnPApp -Path $resolvedSpfxPackagePath -Scope Tenant -Publish -Overwrite -ErrorAction Stop | Out-Null
    }

    $effectiveSpfxAppId = $SpfxAppId
    if ([string]::IsNullOrWhiteSpace($effectiveSpfxAppId)) {
        $candidateName = $SpfxAppName
        if ([string]::IsNullOrWhiteSpace($candidateName) -and -not [string]::IsNullOrWhiteSpace($resolvedSpfxPackagePath)) {
            $candidateName = [System.IO.Path]::GetFileName($resolvedSpfxPackagePath)
        }
        if (-not [string]::IsNullOrWhiteSpace($candidateName)) {
            $app = Get-PnPApp -Scope Tenant -ErrorAction Stop | Where-Object { $_.Title -eq $candidateName -or $_.DeployedName -eq $candidateName -or $_.FileName -eq $candidateName } | Select-Object -First 1
            if ($null -ne $app) {
                $effectiveSpfxAppId = [string]$app.Id
            }
        }
    }

    if (-not [string]::IsNullOrWhiteSpace($effectiveSpfxAppId)) {
        $siteApp = $null
        try {
            $siteApp = Get-PnPApp -Identity $effectiveSpfxAppId -Scope Tenant -ErrorAction Stop
        }
        catch {
            # App may be missing from tenant catalog or inaccessible with current permissions.
        }

        if ($null -ne $siteApp -and $siteApp.InstalledVersion) {
            Write-Host "SPFx app already installed on site: $effectiveSpfxAppId (version $($siteApp.InstalledVersion))" -ForegroundColor Green
        }
        else {
            Write-Host "Installing SPFx app to site: $effectiveSpfxAppId" -ForegroundColor Cyan
            Install-PnPApp -Identity $effectiveSpfxAppId -Scope Tenant -ErrorAction Stop | Out-Null
        }
    }
    elseif ($InstallSpfxApp) {
        throw "InstallSpfxApp was requested, but SPFx app id could not be resolved. Provide -SpfxAppId or -SpfxAppName (package path is optional)."
    }
}

# Ensure Managed Metadata structure used by custom taxonomy fields exists.
# If term group / term set are missing, PnP often fails provisioning with:
#   "The field was found invalid:"
$ensureTaxonomy = $true
if ($ensureTaxonomy) {
    Write-Host "Ensuring taxonomy: '$TaxonomyDocumentCategoryGroup' / '$TaxonomyDocumentCategoryTermSet' ..." -ForegroundColor Cyan
    try {
        # Create/get site collection term store (default context).
        New-PnPSiteCollectionTermStore | Out-Null

        $termGroup = $null
        try {
            $termGroup = Get-PnPTermGroup -Identity $TaxonomyDocumentCategoryGroup -ErrorAction Stop
        }
        catch { }

        if ($null -eq $termGroup) {
            New-PnPTermGroup -Name $TaxonomyDocumentCategoryGroup | Out-Null
            Write-Host "Created term group: $TaxonomyDocumentCategoryGroup" -ForegroundColor Green
            Start-Sleep -Seconds 2
            $termGroup = Get-PnPTermGroup -Identity $TaxonomyDocumentCategoryGroup -ErrorAction Stop
        }

        $termSet = $null
        try {
            $termSet = Get-PnPTermSet -Identity $TaxonomyDocumentCategoryTermSet -TermGroup $termGroup -ErrorAction Stop
        }
        catch { }

        if ($null -eq $termSet) {
            try {
                New-PnPTermSet -Name $TaxonomyDocumentCategoryTermSet -TermGroup $termGroup -Lcid 1033 | Out-Null
            }
            catch {
                # Some tenants throw "Parameter name: index" with explicit LCID.
                # Retry without LCID before failing.
                Start-Sleep -Seconds 2
                New-PnPTermSet -Name $TaxonomyDocumentCategoryTermSet -TermGroup $termGroup | Out-Null
            }
            Write-Host "Created term set: $TaxonomyDocumentCategoryTermSet" -ForegroundColor Green
        }
    }
    catch {
        Write-Host "Taxonomy ensure step failed (will likely cause provisioning failure)." -ForegroundColor Yellow
        Write-Host ("Taxonomy ensure error: {0}" -f $_.Exception.Message) -ForegroundColor Yellow
        throw
    }
}

# Token in Cleared template before substitution (portable default for Fraser Health).
$taxonomyPlaceholder = "{termsetid:FH Terms:Document Category}"
$taxonomyResolved = ('{{termsetid:{0}:{1}}}' -f $TaxonomyDocumentCategoryGroup, $TaxonomyDocumentCategoryTermSet)

$templateXml = Get-Content -LiteralPath $resolvedTemplatePath -Raw -Encoding UTF8

# Remove token-based SourceID attributes from custom fields for portability.
# In exported templates these can reference source-web/list IDs and trigger:
#   "The field was found invalid:"
# We only remove SourceID values in token form {...}; built-in Microsoft schema
# values like SourceID="http://schemas.microsoft.com/sharepoint/v3" are preserved.
$templateXml = [Regex]::Replace($templateXml, '\sSourceID="\{[^"]+\}"', '')

# Contacts and Documents are created on-demand in this solution.
# Strip them from provisioning template to avoid creating them automatically.
$singleline = [System.Text.RegularExpressions.RegexOptions]::Singleline
$templateXml = [Regex]::Replace($templateXml, '<pnp:ListInstance Title="Contacts"[\s\S]*?</pnp:ListInstance>\s*', '', $singleline)
$templateXml = [Regex]::Replace($templateXml, '<pnp:ListInstance Title="Documents"[\s\S]*?</pnp:ListInstance>\s*', '', $singleline)

if ($taxonomyResolved -ne $taxonomyPlaceholder) {
    Write-Host "Using taxonomy for Document Category: $TaxonomyDocumentCategoryGroup / $TaxonomyDocumentCategoryTermSet" -ForegroundColor Cyan
    $templateXml = $templateXml.Replace($taxonomyPlaceholder, $taxonomyResolved)
}

# Temp XML must sit next to the template so <pnp:File Src="SiteAssets/..."> resolves during apply.
$templateDir = [System.IO.Path]::GetDirectoryName($resolvedTemplatePath)
$tempXml = Join-Path -Path $templateDir -ChildPath ("pnp-pulse-template-" + [Guid]::NewGuid().ToString("N") + ".xml")
$utf8NoBom = New-Object System.Text.UTF8Encoding $false
try {
    [System.IO.File]::WriteAllText($tempXml, $templateXml, $utf8NoBom)

    $invokeParams = @{
        Path = $tempXml
        ErrorAction = "Stop"
    }

    if ($ClearNavigation) {
        $invokeParams["ClearNavigation"] = $true
    }

    $testTemplateCmd = Get-Command -Name "Test-PnPSiteTemplate" -ErrorAction SilentlyContinue
    if ($null -ne $testTemplateCmd) {
        Write-Host "Validating template with Test-PnPSiteTemplate..." -ForegroundColor Cyan
        Test-PnPSiteTemplate -Path $tempXml -ErrorAction Stop | Out-Null
    }
    else {
        Write-Host "Test-PnPSiteTemplate is not available in this PnP.PowerShell version, skipping pre-validation." -ForegroundColor Yellow
    }

    Write-Host "Applying template (resolved from): $resolvedTemplatePath" -ForegroundColor Cyan
    try {
        Invoke-PnPSiteTemplate @invokeParams -Verbose -ErrorAction Stop
    }
    catch {
        Write-Host "Invoke-PnPSiteTemplate failed. Full exception details:" -ForegroundColor Red
        Write-Host ("Type: {0}" -f $_.Exception.GetType().FullName) -ForegroundColor Red
        Write-Host ("Message: {0}" -f $_.Exception.Message) -ForegroundColor Red

        $ex = $_.Exception
        $i = 0
        while ($ex -and $i -lt 10) {
            Write-Host ("--- Inner level {0} ---" -f $i) -ForegroundColor Red
            Write-Host ("Type: {0}" -f $ex.GetType().FullName) -ForegroundColor Red
            Write-Host ("Message: {0}" -f $ex.Message) -ForegroundColor Red
            if ($ex.StackTrace) {
                Write-Host ("StackTrace: {0}" -f $ex.StackTrace) -ForegroundColor Red
            }
            $ex = $ex.InnerException
            $i++
        }

        throw
    }

    # Ensure default lists that may come from base site template are not left behind.
    $defaultListCandidates = @("Documents", "Shared Documents", "Contacts")
    foreach ($listIdentity in $defaultListCandidates) {
        try {
            $list = Get-PnPList -Identity $listIdentity -Includes ItemCount -ErrorAction Stop
            if ($null -ne $list) {
                if ($list.ItemCount -eq 0) {
                    Write-Host "Removing empty default list: $listIdentity" -ForegroundColor Cyan
                    Remove-PnPList -Identity $list.Id -Force -ErrorAction Stop
                }
                else {
                    Write-Host "Skipping non-empty default list: $listIdentity (items: $($list.ItemCount))" -ForegroundColor Yellow
                }
            }
        }
        catch {
            # List does not exist under this identity in target site - ignore.
        }
    }

    if (-not [string]::IsNullOrWhiteSpace($HealthAuthority)) {
        Write-Host "Setting property bag HealthAuthority" -ForegroundColor Cyan
        Set-PnPPropertyBagValue -Key "HealthAuthority" -Value $HealthAuthority -Indexed:$false
    }
}
finally {
    Remove-Item -LiteralPath $tempXml -ErrorAction SilentlyContinue
}

Write-Host "Template apply completed." -ForegroundColor Green
