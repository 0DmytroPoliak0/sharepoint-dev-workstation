# PnP page ID cutover

Double-click **START-HERE.html** for the operator walkthrough: extracting the ZIP, opening PowerShell, signing in, running the exact commands and finding logs. Open **TEST-SITE.html** for the current isolated rehearsal. Markdown sources are also included. Use **HANDOFF.md** for detailed instructions and **TEST-EVIDENCE.md** for test evidence.

The handoff includes inventory and batch scripts. Aequos-to-PnP configuration translation remains an operator step; this converter handles the subsequent HealthBC-to-official ID change.

`Invoke-PnPPageIdCutover.ps1` converts one modern SharePoint page from the HealthBC changed PnP Modern Search component IDs to the official PnP component IDs.

The script:

- uses the current PnP connection;
- refuses pages containing a mixture of changed and official IDs;
- verifies that the required official components are available;
- verifies the expected official package version is installed and refuses to run while Aequos is installed on the site;
- retains no backup by default; `-CreateBackup` opts into a local original-page export;
- supports `-StepByStep` to pause before application and optional publication, with console progress and a per-page event log;
- prepares a separate converted template;
- adds `{searchTerms}` when a connected Results query template lacks a query token;
- repairs dynamic connections after SharePoint generates new instance IDs;
- rejects repeated components of the same type and connections involving unrelated controls;
- verifies that changed IDs and stale instance references are gone;
- publishes only after verification when explicitly requested;
- never installs, uninstalls, publishes, unpublishes, or removes an app package.

## Prepare-only run

This exports and validates files without modifying the page:

```powershell
& ".\PnPCutover\Invoke-PnPPageIdCutover.ps1" `
    -PageName "TopicHome.aspx" `
    -OutputDirectory ".\PnPCutover\runs"
```

## Apply to one page

Run only after Aequos is uninstalled from the target site and the official PnP package is installed and available:

```powershell
& ".\PnPCutover\Invoke-PnPPageIdCutover.ps1" `
    -PageName "TopicHome.aspx" `
    -OutputDirectory ".\PnPCutover\runs" `
    -OfficialPackageScope Site `
    -OfficialPackageVersion "4.23.3.0" `
    -Apply `
    -Confirm:$false
```

Add `-Publish` only when the converted page should be published automatically. Otherwise inspect the page and publish it manually.

Use `-OfficialPackageScope Tenant` after the official package is deployed from the tenant App Catalog and installed on the target site.

The script intentionally operates on one page per run. App package removal is a separate administrative step after every converted page has been verified.

## Offline verification

```powershell
pwsh -NoProfile -File ./Test-PnPCutover.ps1
```

These tests use simulated PnP calls. They do not connect to SharePoint. Run them in a fresh PowerShell process; the test harness defines mock commands and test globals for that process.
