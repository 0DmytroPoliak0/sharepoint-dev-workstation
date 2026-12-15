# Pulse hub apps and search settings

Installs selected Pulse SPFx solutions from the tenant app catalogue on the Pulse hub and its directly associated sites. It performs the site-level equivalent of **Site contents → Add an app** for the approved selection in `PulseApps.json`.

Admin Tools is scoped to [Pulse Intranet Operations](https://example.sharepoint.com/sites/sample-0fd982a2). The installer reports `OutsideAppScope` for Admin Tools on other sites, including when the key is explicitly selected.

For routine use, start with [RUN-GUIDE.md](RUN-GUIDE.md). This document covers configuration, scope, error handling, and maintenance.

Use `Set-PulseSearchSettings.ps1` for search settings independently of apps. The same command supports one site, a supplied list, or the full hub, with DryRun as the default and Apply for explicit changes.

## What it changes

In `Install` mode, the only SharePoint write command is `Install-PnPApp`, with an explicit catalogue app ID, tenant catalogue scope, and target site connection. An existing installation is skipped, including an older installed version.

In `RemoveAdmin` mode, the only SharePoint write is `Uninstall-PnPApp` against the Admin app on the target site. The command verifies the site installation is gone before reporting a removal.

`DryRun`, `Inventory`, and `PreviewAdminRemoval` make no SharePoint changes. All modes create local reports, including `Install -WhatIf` and `RemoveAdmin -WhatIf`.

## Terminology and compatibility

Use **dry run** for an assessment that reads SharePoint and writes local reports without making SharePoint changes. Both commands default to `-Mode DryRun` and also accept the shorter `-DryRun` switch. This matches the `-DryRun` terminology in the page-publishing tools.

| Term | Meaning |
| --- | --- |
| `DryRun` | Default mode for both Pulse commands; no SharePoint changes. |
| `Install` | Adds missing selected apps through the app command. |
| `PreviewAdminRemoval` | Lists site installations of Admin Tools that the cleanup would remove. |
| `RemoveAdmin` | Uninstalls Admin Tools from targeted sites outside Operations and verifies the site installation is gone. |
| `Apply` | Saves search settings through the search command. |
| `Inventory` | Reads the app catalogue without processing target sites. |
| `WhatIf` | PowerShell's standard option to suppress writes in an action mode; local reports are still created. |

`-DryRun` prevents changes even when combined with `-Mode Install` or `-Mode Apply`. It leaves catalogue-only Inventory scope unchanged. `-Mode Plan` remains a supported compatibility alias: new summaries, CSV mode fields, and report-folder names use `DryRun`. Existing historical reports are unchanged. Stable result statuses such as `PlannedInstall` and `PlannedChange` and count fields such as `PlannedInstalls` retain their names so existing report filters continue to work.

## Requirements and access

- PowerShell 7.4 or later. Windows PowerShell 5.1 is not supported.
- PnP.PowerShell 3.2.0 or later. Local command compatibility was checked against 3.4.1.
- An interactive account allowed to use the configured Entra application. App operations also require access to read the tenant app catalogue.
- Installation rights on each target site, normally Site Owner / Full Control. Read or Edit access alone is insufficient.
- SharePoint tenant administration access for automatic hub discovery.

Both workflows check `ManageWeb` on each site to assess readiness, including during a dry run. This is a prerequisite check; SharePoint can still reject a write because of other permission, catalogue, or policy restrictions. A successful dry run cannot guarantee that a later write will succeed.

Explicit `-SiteUrl` targets and `-SiteListPath` avoid the tenant administration API. They still validate the configured hub and each target's current hub association. Use these options for known sites when the operator has site-owner access without tenant administration access. Discovery never falls back to potentially incomplete search results.

Windows **Run as administrator** does not grant SharePoint permissions. Sign in with the appropriate SharePoint account. Use `-ForceAuthentication` to choose the account again if needed.

Check the local prerequisites in PowerShell 7:

```powershell
$PSVersionTable.PSVersion
Get-Module -ListAvailable PnP.PowerShell | Select-Object Name, Version
```

If the module is missing, arrange installation through your normal IT process. The installer does not install dependencies, change execution policy, or grant permissions.

## Files and configuration

The complete folder supports app deployment and independent search settings runs. The required files depend on the entry point:

| File | Purpose and requirement |
| --- | --- |
| `PulseHubApps.psm1` | Shared workflow; required by both commands. |
| `Set-PulseSearchSettings.ps1` | The single search entry point: DryRun/Apply for one site, a list, or the whole hub. |
| `Run.settings.json` | Defaults for the search command and app menu; contains no credentials. |
| `Install-PulseHubApps.ps1` | Entry point for app planning/installation plus search dry runs. |
| `PulseApps.json` | Approved package selection; required for app processing only. |
| `Run.ps1`, `Run.cmd` | Optional guided menu and Windows launcher. Keep for operators who prefer the menu. |
| `README.md`, `RUN-GUIDE.md` | Recommended reference and operator instructions; not runtime dependencies. |
| `PulseSites.example.csv` | Optional CSV example; never loaded automatically. |

Keep the full bundle for normal handover. A search-only copy needs just the search entry point, shared module, and settings JSON. There are no separate dry run or pilot scripts; per-site assessment and write handling are private functions in the shared module. Historical pilot records, previous development reports, offline tests, test results, and the distribution ZIP are kept separately in the development workspace's sibling `PulseHubApps-Archive` folder. A fresh `Reports` folder is created automatically when a run starts. Retain existing server reports as the execution record.

`Run.settings.json` contains the hub URL, administration URL, Entra client ID, manifest path, and report directory. Relative paths are resolved beside that settings file, so the folder can be moved without changing personal paths. The configured hub is:

`https://example.sharepoint.com/sites/sample-6a32ecd0`

`Install-PulseHubApps.ps1` has its own defaults and does **not** automatically read `Run.settings.json`; supply overrides if those defaults need to change. `Run.ps1` and `Set-PulseSearchSettings.ps1` read the shared settings. The search command accepts `-SettingsPath` and command-line overrides for hub, admin URL, client ID, and report directory. The client ID identifies the approved application and is not a secret. Authentication uses PnP interactive sign-in; credentials and tokens are not written to these reports.

## App selection

Only enabled entries in `PulseApps.json` are considered. `-AppKey` narrows that selection further.

| Key | Enabled solution |
| --- | --- |
| `contact` | Contact Page Info |
| `admin` | Admin Tools |
| `footer` | Pulse Footer |
| `banner` | Alert / Announcement Banner |
| `search` | HealthBC PnP Modern Search: Box, Results, Filters, Verticals |
| `homepage-quick-links` | Homepage Quick Links |
| `query-bridge` | Power Apps Query Bridge |

The earlier `favourites`, `dst-catalogue`, and `panel-opener` entries remain in the manifest with `enabled: false` because they were not returned in the 4 November inventory. They are excluded from installation selection. Re-enable one only after confirming that it is still required and verifying its live catalogue ID and title. Disabling a selection does not uninstall anything from existing sites.
Contact, Admin, Homepage Quick Links, and Power Apps Query Bridge are separate packages. The four Search web parts share one package.

Each enabled entry requires a unique `key`, a `displayName`, an `expectedTitle`, and either a valid, unique `appId` or `null` while awaiting publication. The script checks the catalogue ID, exact title, SPFx flag, deployment state, and catalogue version. It never selects a replacement using a similar title.

**`appId` must come from the live `Get-PnPApp` catalogue inventory.** A package's `solution.id` / `sourceSolutionId` is a separate identity and is never used as an installation fallback.

The seven enabled entries were verified against the owner-supplied live Inventory output from 4 November 2026 (`20261104-141222-Inventory-4eb27719`). Every selected entry was deployed and identified as an SPFx solution. Homepage Quick Links and Power Apps Query Bridge now have their actual catalogue IDs and exact titles; source package IDs are retained separately. A null ID on an inactive entry does not affect the seven enabled selections.

For this rollout, use `-RequireAllApps` with both DryRun and Install so an unresolved selection prevents any target installation. Existing app installations, including older versions, are skipped. This operation adds missing packages; it does not upgrade apps already present.

## Search settings: test, review, and rollout

`Set-PulseSearchSettings.ps1` is the only search command. It uses the shared module's hub discovery, target filtering, identity checks, and reporting. It never loads the app manifest, queries the app catalogue, or installs apps.

The destination is fixed to:

`https://example.sharepoint.com/sites/sample-522bdc7d/SitePages/Results.aspx`

Use the following sequence from PowerShell 7 in the installer folder. Only the parameters change between testing and rollout.

### 1. Dry run: one test site

```powershell
$testSite = 'https://example.sharepoint.com/sites/sample-e4263878'
.\Set-PulseSearchSettings.ps1 -Mode DryRun -SiteUrl $testSite -ForceAuthentication
```

Review `Summary.txt`, `Sites.csv`, and `SearchSettings.csv`. There should be one target: the supplied site. Check the current and proposed URL, inheritance and navigation values, and any errors. DryRun is the default and makes no SharePoint changes.

### 2. Apply to the same test site

```powershell
.\Set-PulseSearchSettings.ps1 -Mode Apply -SiteUrl $testSite -ForceAuthentication
```

Look for one verified change in the terminal summary and `Status: Applied`, `WriteAttempted: True`, and `Verified: True` in the site's CSV row. An already configured site is skipped and verified. Search from the test site in a fresh browser session to check the destination and page functionality.

### 3. Dry run: the whole hub, followed by review

```powershell
.\Set-PulseSearchSettings.ps1 -Mode DryRun -ForceAuthentication
```

With no site filter, the command discovers the hub and directly associated sites. Review `Sites.csv` for the complete target set, `SearchSettings.csv` for per-site actions, and `Summary.txt` for totals and errors. Give these reports to Jen for review. The destination page must be functioning before the hub-wide change.

### 4. Apply to the whole hub after Jen's approval

```powershell
.\Set-PulseSearchSettings.ps1 -Mode Apply -ForceAuthentication
```

Apply reads current membership and settings again; a dry run does not freeze a later target set. Repeat the dry run if the scope or configuration changes before rollout. Keep both runs' reports. Existing correct settings are skipped, so the test site will not be changed a second time.

### Options and behavior

`-SiteUrl` accepts one or more site URLs. `-SiteListPath` reads a CSV with a `SiteUrl` column; when both are supplied, `-SiteUrl` filters that list. `-ExcludeSiteUrl` removes named sites, and `-ExcludeHubSite` removes the hub itself. An explicitly empty filter is rejected and never expands into a full-hub run. Explicit URLs and CSVs avoid tenant-admin discovery but still check that each site is the configured hub or one of its direct members.

`-Mode Apply -WhatIf` performs validation and produces reports without submitting a search write. `-Confirm` requests confirmation for each proposed change. `-SettingsPath`, hub/admin/client-ID overrides, and `-ReportDirectory` support different approved configurations. The results-page URL must use the same SharePoint domain as the source sites; see [Microsoft's custom results-page guidance](https://learn.microsoft.com/en-us/microsoftsearch/create-search-results-pages).

The setting is `SRCH_SB_SET_SITE` on the site collection root web. It corresponds to **Site settings > Search Settings > Send queries to a custom results page URL**:

```json
{
  "Inherit": false,
  "ResultsPageAddress": "https://example.sharepoint.com/sites/sample-522bdc7d/SitePages/Results.aspx",
  "ShowNavigation": false
}
```

Other fields in that JSON are preserved. The separate Search Center URL (`SRCH_ENH_FTR_URL_SITE`), all other property bag entries, search scope, pages, apps, and permissions are left alone. This setting does not create the results page or restrict its results to Pulse content. The mapping follows the [PnP search settings implementation](https://github.com/pnp/pnpframework/blob/dev/src/lib/PnP.Framework/Extensions/SearchExtensions.cs).

Apply saves a before snapshot, rechecks site identity, membership, and concurrent settings, submits one update, and refreshes the property bag from SharePoint before declaring success. Each site has `Before.json`, `After.json` when available, and `Result.json` under `SearchSnapshots/<site-id>/` in its run folder. The per-site result records attempted and verified writes. Only the relevant setting is serialized; connection objects and the full property bag are not saved.

The write uses the validated web context directly. It never enables custom scripts, changes tenant policy, or invokes convenience setters that can temporarily alter NoScript. A blocked write is reported as failed; see the [PnP property bag setter implementation](https://github.com/pnp/powershell/blob/v3.4.1/src/Commands/Web/SetPropertyBagValue.cs) for the policy behavior avoided here. A network or verification error after submission can mean the setting changed: inspect the site state before retrying. Writes are not automatically retried.

Malformed settings or invalid field types fail that site's assessment. Outside-hub sites are skipped. Other eligible sites continue after a site-level failure, and the overall result reports errors. A report-storage failure stops the run before another site can be changed. Successful changes remain in place; there is no automatic rollback. Keep the before snapshot if restoring a test setting through Search Settings is necessary.

Saved-setting verification does not prove page functionality. UI changes can take up to 30 minutes to take effect; see [Microsoft's search settings guidance](https://learn.microsoft.com/en-us/sharepoint/override-default-search-center).

### Search dry runs within app runs

The app workflow invokes the same search assessment once per site, outside the app loop. Its search mode remains fixed to **DryRun**, including during app `-Mode Install`. App Inventory and `-ListApps` do not inspect search settings. Use the standalone search command for every actual search-setting change.

## Guided operation

Double-click `Run.cmd`, or run `.\Run.ps1` from PowerShell 7 in this folder. The menu offers:

| Choice | Action |
| --- | --- |
| Enter or 1 | Dry run all Pulse hub sites; no SharePoint changes. |
| 2 | Install missing selected apps across the hub. |
| 3 | Choose app keys and sites, then dry run or install. |
| 4 | Inventory the catalogue without processing target sites. |
| 0 | Exit without starting a run. |

For a different authorized account:

```powershell
.\Run.ps1 -ForceAuthentication
```

The all-hub scope includes the hub and its direct associated sites at discovery time. A dry run is not a frozen installation plan: a later Install run reads current catalogue and site state again. Review a fresh dry run before rollout and verify the printed scope.

## Command-line operation

Run these examples from the installer folder in PowerShell 7. The default mode is DryRun.

```powershell
# Dry run the current hub scope.
.\Install-PulseHubApps.ps1

# Install missing selected apps across the hub.
.\Install-PulseHubApps.ps1 -Mode Install

# Show configured app keys locally; no sign-in.
.\Install-PulseHubApps.ps1 -ListApps

# Read the catalogue and validate the selection.
.\Install-PulseHubApps.ps1 -Mode Inventory
```

To dry run, then install, Admin Tools on Pulse Intranet Operations:

```powershell
$target = 'https://example.sharepoint.com/sites/sample-0fd982a2'
.\Install-PulseHubApps.ps1 -AppKey admin -SiteUrl $target
.\Install-PulseHubApps.ps1 -Mode Install -AppKey admin -SiteUrl $target
```

### Clean up existing Admin installs

```powershell
.\Install-PulseHubApps.ps1 -Mode PreviewAdminRemoval
.\Install-PulseHubApps.ps1 -Mode RemoveAdmin
```

Review `Results.csv` in the preview report before running removal. `PlannedRemoval` identifies sites where the tenant catalogue app is installed. The hub itself is included unless excluded, and the Operations site is protected even when explicitly targeted. Use `-SiteUrl` or `-SiteListPath` to narrow the scope, `-WhatIf` to preview the removal command, or `-Confirm` to confirm each operation. Reruns report `AlreadyAbsent` for sites with no installed version.

The Admin package supports tenant-wide deployment. Check **Added to all sites** for **FraserHealth Pulse Admin** in the tenant App Catalog. If enabled, the web part can remain available after a site uninstall, and the catalogue deployment must be addressed separately. If a page outside Operations already contains this web part, review that page before uninstalling its app. [Microsoft's tenant-scoped deployment guidance](https://learn.microsoft.com/en-us/sharepoint/dev/spfx/tenant-scoped-deployment)

Use arrays for multiple keys or sites. Explicit URLs target **only** those sites; the hub is not implicitly added. A URL must identify the site collection root, not a page or subweb.

A supplied CSV must contain a `SiteUrl` column and at least one nonempty URL:

```csv
SiteUrl
https://example.sharepoint.com/sites/sample-6a32ecd0
https://example.sharepoint.com/sites/sample-1c59e3c8
```

```powershell
.\Install-PulseHubApps.ps1 -SiteListPath .\PilotSites.csv
.\Install-PulseHubApps.ps1 -Mode Install -SiteListPath .\PilotSites.csv
```

CSV mode targets only listed sites; include the hub explicitly if wanted. When both `-SiteListPath` and `-SiteUrl` are supplied, the URLs must be in the supplied list and narrow it further.

| Other parameter | Behavior |
| --- | --- |
| `-ExcludeSiteUrl <urls>` | Removes specific URLs from the target set. |
| `-ExcludeHubSite` | Excludes the hub itself. |
| `-RequireAllApps` | Stops before target processing if any selected app is unavailable or invalid. |
| `-ForceAuthentication` | Forces account selection on initial catalogue and administration connections. |
| `-ManifestPath <path>` | Uses another explicit selection, such as a frozen pilot manifest. |
| `-ReportDirectory <path>` | Sets the parent of the unique run folder. |
| `-VerificationTimeoutSeconds <n>` | Verification deadline after submission; default 180, range 1–3600. |
| `-PollIntervalSeconds <n>` | Delay between verification reads; default 3, range 1–60. |
| `-WhatIf` | With Install, reports writes without submitting them. |
| `-PassThru` | Also emits the structured summary for PowerShell automation. |

Empty explicitly supplied filters are rejected before authentication. This prevents a missing variable from silently becoming an all-hub or all-app run.

## Validation and failure handling

The run validates configuration and URL hosts before authentication. It snapshots the selection and catalogue, validates the hub, builds the target set, and records each site's initial identity, membership, and `ManageWeb` check. Every PnP call receives an explicit connection. Only contexts opened by this tool are disposed; the caller's default PnP connection is not disconnected.

Before installation, the tool reads app state on the target, rechecks catalogue identity and version against preflight, and skips existing installations. Immediately before the write, it reads the site's identity and hub association again. A site that has left the hub is skipped for the remaining apps. SharePoint reads and writes are separate requests, so the membership check and installation cannot be atomic.

Each install request is attempted once. The script then polls for the expected installed version and records `Installed` only when that version is observed. It uses its own timeout instead of `Install-PnPApp -Wait`; the PnP 3.4.1 implementation has no bounded wait. Individual network calls and their retries can extend elapsed time beyond the verification deadline.

Transient reads matching throttling / HTTP 429, 503, or 504 are retried up to three attempts, with two- and four-second delays. Install requests are not automatically retried after an uncertain response. Check actual site state before rerunning a failed or timed-out installation.

| Condition | Result |
| --- | --- |
| Already installed, even at an older version | Skip; older versions are flagged for separate upgrade work. |
| Unset ID, missing catalogue entry, or undeployed package | Log a warning and continue with available selections. |
| Wrong ID/title/type, duplicate identity, or changed catalogue version | Report an error for that selection; do not install it. |
| Site outside the hub | Skip it and record the reason. |
| Access failure or installation failure | Report the error and continue with other eligible site/app pairs. |
| Hub discovery or strict preflight failure | Stop before target installations. |
| Result log cannot be written | Stop before another installation starts. |
| Connection disposal fails | Preserve app results and include a cleanup warning. |

Independent successful installations remain in place if another action fails. There is no automatic rollback. After correcting a problem, perform a dry run before installing in the affected scope again; existing installations will be skipped.

## Reports and review

Each started run creates `Reports/<timestamp>-<mode>-<id>/` unless another directory is supplied. Normal completion prints a readable summary and saves it in `Summary.txt`.

| Report | Contents |
| --- | --- |
| `Summary.txt` | Totals, per-app counts, pending selections, errors, and report location. |
| `Summary.json` | Structured totals, outcome, fatal stage, paths, and cleanup warnings. |
| `Results.csv` | One row per processed site/app pair: versions, action, status, and reason. |
| `SearchSettings.csv` | One search result per targeted site, with original/proposed settings, status, WriteAttempted, Verified, and snapshot paths. |
| `SiteChecks.csv` | Initial identity, membership, and permission checks. Later membership changes appear in Results. |
| `SelectedApps.csv` | Preflight validation of the chosen manifest entries. |
| `Catalogue.csv` | Read-only inventory for identity verification. |
| `Sites.csv` | Target set after filtering. |
| `Selection.json` | Snapshot of the selected manifest entries. |
| `ErrorDetails.txt` | Fatal exception details when applicable. |

`InstallAttempted` in Results means a request was attempted; it does not prove SharePoint accepted or completed it. Use the status and observed version to assess the outcome. `CompletedWithWarnings` can be expected while the three unpublished packages remain selected. `CompletedWithErrors` requires investigation; the command-line entry point throws after printing the summary.

App counts are site/app pairs unless labeled as sites or app selections. Search counts are per site and do not change app totals. Three unavailable app selections on two sites produce six skipped app rows and two separate search rows. `SearchChangesApplied` counts verified search changes in standalone Apply runs and remains zero during app runs. `SearchWhatIfActions` counts suppressed search writes. Reports that require later stages are absent if the run stops earlier. Invalid configuration is rejected before a report folder is created. Storage failures can prevent complete reports; preserve the terminal error in that case.

Standalone search runs set `Operation: SearchOnly` in `Summary.json` and omit app reports (`Selection.json`, `Catalogue.csv`, `SelectedApps.csv`, and `Results.csv`). They save `SearchSettings.csv`, `SiteChecks.csv`, `Sites.csv`, `Summary.json`, and `Summary.txt` when their corresponding stages complete.

Check extension behavior in the browser after a pilot. Installation alone does not prove a footer/banner displays correctly, a field customizer is bound to the intended column, or a web part is configured on a page. Share the pilot reports for review before extending the rollout.

## Maintenance and support

Maintainers should run the separately stored regression suite after changing code or the shared selection. From the installer folder in the development workspace:

```powershell
..\PulseHubApps-Archive\Test-PulseHubApps.ps1

# Read-only search helper tests; no tenant connection.
..\PulseHubApps-Archive\Test-PulseSearchResultsPage.ps1

# Standalone command routing and summary/error handling.
..\PulseHubApps-Archive\Test-PulseSearchSettingsRunner.ps1

# Single-site and whole-hub search Apply, verification, and failure handling.
..\PulseHubApps-Archive\Test-PulseSearchApply.ps1
```

The suite replaces PnP calls with local fixtures. It checks scope restrictions, reruns, unavailable apps, permissions, timeouts, reporting failures, cleanup, and menu routing. It makes no tenant connections. Results are saved beneath the archive's `TestResults` folder. To test a different copy, supply `-InstallerDirectory <path>`. The test suite is not required for routine server runs. Offline checks complement the user-run pilot; they do not validate live tenant permissions or package behavior.

Contact **Dmytro Poliak via Teams** if a run fails or its scope is unclear. Include the command/menu choices, report folder, affected site/app, and relevant error. Do not send passwords or authentication tokens.

Implementation references: [PnP Get-PnPSite 3.4.1](https://github.com/pnp/powershell/blob/v3.4.1/src/Commands/Site/GetSite.cs) loads requested properties on each call; [PnP Install-PnPApp 3.4.1](https://github.com/pnp/powershell/blob/v3.4.1/src/Commands/Apps/InstallApp.cs) shows the installation and wait behavior checked during this review.





