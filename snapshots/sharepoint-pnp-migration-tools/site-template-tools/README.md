# Site Template Provisioning

This folder contains PnP provisioning scripts for generating and applying a site template.

## Files

- `Generate-PnPSiteTemplate.ps1`: Exports a PnP template from an existing site.
- `Apply-PnPSiteTemplate.ps1`: Applies a template to a target site collection.
- `Templates/SiteTemplate.Draft.xml`: Starter XML structure for manual template authoring.

## Prerequisites

- PowerShell 7+ recommended
- Permissions to source/target SharePoint sites
- PnP PowerShell module (`PnP.PowerShell`)

The scripts auto-install `PnP.PowerShell` for current user if missing.

## Generate a template from an existing site

```powershell
cd ".\SiteTemplate"
.\Generate-PnPSiteTemplate.ps1 `
  -SourceSiteUrl "https://example.sharepoint.com/sites/sample-9f2b0c1e" `
  -OutputTemplatePath ".\Templates\SiteTemplate.xml" `
  -Interactive
```

## Apply template to a new site collection

```powershell
cd ".\SiteTemplate"
.\Apply-PnPSiteTemplate.ps1 `
  -TargetSiteUrl "https://example.sharepoint.com/sites/sample-eed320ab" `
  -TemplatePath ".\Templates\SiteTemplate.xml" `
  -Interactive
```

Optional:

- Add `-ClearNavigation` to clear existing navigation before applying.

## Notes

- Keep generated and hand-authored templates under `Templates/`.
- Start with `SiteTemplate.Draft.xml` if you want to design template sections before extraction.
