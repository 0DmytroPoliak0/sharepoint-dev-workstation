# Running the Pulse scripts

Use PowerShell 7.4 or later with PnP.PowerShell 3.2.0 or later. Open PowerShell in this folder and sign in with the authorized SharePoint account. Contact **Dmytro Poliak via Teams** if you need help.

Automatic hub discovery needs SharePoint tenant administration access. Specific site URLs avoid that discovery API but still require access to the hub and the appropriate Site Owner / Full Control permissions on the targets. Running Windows as administrator does not grant SharePoint permissions.

## Search settings

Use **Set-PulseSearchSettings.ps1** for every search run. DryRun is the default. Both commands also accept `-DryRun`; older `-Mode Plan` commands still work. The configured destination is:

`https://example.sharepoint.com/sites/sample-522bdc7d/SitePages/Results.aspx`

**1. Dry run: the test site:**

```powershell
$testSite = 'https://example.sharepoint.com/sites/sample-e4263878'
.\Set-PulseSearchSettings.ps1 -Mode DryRun -SiteUrl $testSite -ForceAuthentication
```

Review the printed summary, **Sites.csv**, and **SearchSettings.csv**. Confirm there is exactly one target, the destination is correct, and there are no errors. DryRun makes no SharePoint changes.

**2. Change that same test site:**

```powershell
.\Set-PulseSearchSettings.ps1 -Mode Apply -SiteUrl $testSite -ForceAuthentication
```

Look for one verified change and **Applied / Verified: True** in the site's report row. Already configured sites are skipped. Then search from the test site in a fresh browser session and check the destination. UI changes may take up to 30 minutes to appear.

**3. Dry run: the entire hub:**

```powershell
.\Set-PulseSearchSettings.ps1 -Mode DryRun -ForceAuthentication
```

Omitting `-SiteUrl` selects the configured hub and its directly associated sites. Review the target list, per-site results, and summary. Share those reports with Jen before rollout.

**4. After Jen approves, apply to the entire hub:**

```powershell
.\Set-PulseSearchSettings.ps1 -Mode Apply -ForceAuthentication
```

These are the same script and workflow throughout. `-SiteUrl` also accepts several sites. Use `-SiteListPath` for a CSV with a **SiteUrl** column, `-ExcludeSiteUrl` for exclusions, and `-ExcludeHubSite` to omit the hub. `-DryRun` prevents changes even with Apply or Install selected. `-WhatIf` also remains supported.

Each run creates a new folder under **Reports**, prints its location, and saves **Summary.txt**, **Summary.json**, **Sites.csv**, **SiteChecks.csv**, and **SearchSettings.csv** when available. Apply also keeps per-site **Before.json**, **After.json** when available, and **Result.json** under **SearchSnapshots**. Preserve these records. A verification or network error after an attempted write requires checking the actual site state before retrying.

The search command changes only the requested results-page setting. It does not edit the destination page, change search scope, install apps, grant permissions, or enable custom scripts.

## Apps

Double-click **Run.cmd**, or run `.\Run.ps1` in PowerShell 7.

- **Enter / 1:** check apps and search settings across the hub (dry run).
- **2:** install missing selected apps across the hub.
- **3:** choose particular apps and sites, then dry run or install.
- **4:** inventory the app catalogue.
- **0:** exit.

The full-hub command-line equivalents are:

```powershell
.\Install-PulseHubApps.ps1 -Mode DryRun -RequireAllApps -ForceAuthentication
.\Install-PulseHubApps.ps1 -Mode Install -RequireAllApps -ForceAuthentication
```

The seven enabled selections include Homepage Quick Links and Power Apps Query Bridge, with IDs verified from the 4 November inventory. Admin Tools can only be installed on Pulse Intranet Operations. The three older Favourites/DST/Panel entries are disabled because they were not returned in that inventory. `-RequireAllApps` stops the run before installations if any selection is unresolved. Existing apps are skipped, including older installed versions. Install runs also preview search settings. **Run.cmd / Run.ps1** are optional menu launchers, and **PulseSites.example.csv** is an optional example.

### Admin Tools cleanup

Run the preview and review its **Results.csv**. When ready, run the second command to uninstall the Admin app from the hub and its direct members where it is installed. Both commands protect Pulse Intranet Operations.

```powershell
.\Install-PulseHubApps.ps1 -Mode PreviewAdminRemoval
.\Install-PulseHubApps.ps1 -Mode RemoveAdmin
```

See [Admin cleanup details](README.md#clean-up-existing-admin-installs) for site filters, tenant-wide deployment, and reporting.

## Help

Contact **Dmytro Poliak via Teams** with the command/menu choices, affected site/app, report folder, and error. Do not send passwords or authentication tokens. **README.md** contains configuration, behavior, and maintenance details.




