param(
    [Parameter(Mandatory = $true)]
    [string]$SourceSiteUrl,

    [Parameter(Mandatory = $false)]
    [string]$OutputTemplatePath = ".\Templates\Generated\SiteTemplate.Draft.xml",

    [Parameter(Mandatory = $false)]
    [switch]$Interactive,

    # Some tenants / PnP.PowerShell configurations require an explicit AAD app registration.
    [Parameter(Mandatory = $false)]
    [string]$ClientId
)

$ErrorActionPreference = "Stop"

function Ensure-PnPPowerShell {
    if (-not (Get-Module -ListAvailable -Name "PnP.PowerShell")) {
        Write-Host "PnP.PowerShell module not found. Installing for current user..." -ForegroundColor Yellow
        Install-Module -Name PnP.PowerShell -Scope CurrentUser -Force -AllowClobber
    }

    Import-Module PnP.PowerShell -ErrorAction Stop
}

function Resolve-OutputPath([string]$Path) {
    $parent = Split-Path -Path $Path -Parent
    if (-not [string]::IsNullOrWhiteSpace($parent) -and -not (Test-Path -Path $parent)) {
        New-Item -Path $parent -ItemType Directory -Force | Out-Null
    }
}

Ensure-PnPPowerShell
Resolve-OutputPath -Path $OutputTemplatePath

Write-Host "Connecting to source site: $SourceSiteUrl" -ForegroundColor Cyan
if ($Interactive) {
    if (-not [string]::IsNullOrWhiteSpace($ClientId)) {
        Connect-PnPOnline -Url $SourceSiteUrl -Interactive -ClientId $ClientId
    }
    else {
        Connect-PnPOnline -Url $SourceSiteUrl -Interactive
    }
}
else {
    if (-not [string]::IsNullOrWhiteSpace($ClientId)) {
        Connect-PnPOnline -Url $SourceSiteUrl -DeviceLogin -ClientId $ClientId
    }
    else {
        Connect-PnPOnline -Url $SourceSiteUrl -DeviceLogin
    }
}

Write-Host "Extracting provisioning template to: $OutputTemplatePath" -ForegroundColor Cyan
Get-PnPSiteTemplate `
    -Out $OutputTemplatePath `
    -IncludeAllPages `
    -PersistBrandingFiles `
    -PersistPublishingFiles `
    -IncludeHiddenLists `
    -Handlers Lists,Fields,ContentTypes,Files,Pages,PageContents,Navigation,CustomActions,ComposedLook,SiteSettings,RegionalSettings,SupportedUILanguages,ImageRenditions,AuditSettings,Features,PropertyBagEntries,SiteSecurity `
    -ErrorAction Stop

Write-Host "Template export completed." -ForegroundColor Green
