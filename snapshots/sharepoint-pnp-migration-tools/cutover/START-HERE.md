# Start here: how to run the PnP migration tools

**Read this file first. Do not double-click the PowerShell scripts.**

This guide is for someone receiving the ZIP for the first time. The conversion tool changes an already-configured HealthBC PnP page to official PnP. Installing apps and copying Aequos settings happen beforehand.

## 1. Extract the files

1. Save the ZIP to your computer.
2. In File Explorer, right-click the ZIP and choose **Extract All → Extract**.
3. Open the extracted release folder. If you see another release folder, open it too.
4. You are in the correct folder when you see **Invoke-PnPPageIdCutover.ps1**, **Invoke-PnPCutoverBatch.ps1**, and **Get-PnPMigrationInventory.ps1** together. These are the only three files in the scripts-only ZIP.
5. Open the separately supplied **START-HERE.html** in your browser. Keep that browser tab open. Instructions and SharePoint app packages are supplied separately, not inside the scripts ZIP.

**Which file is for what?** The first two guides, app packages and detailed documents below are separate resources; only the three operator scripts are in the scripts-only ZIP.

- **START-HERE.html** — these instructions.
- **TEST-SITE.html** — our current isolated test-site rehearsal.
- **packages/pnp-modern-search-parts-v4-healthbc.sppkg** — transitional HealthBC PnP, version 4.23.3.1.
- **packages/pnp-modern-search-parts-v4.sppkg** — official PnP, version 4.23.3.0.
- **Invoke-PnPPageIdCutover.ps1** — the script you will run for ONE page.
- **Get-PnPMigrationInventory.ps1** — lists relevant pages on the connected site.
- **Invoke-PnPCutoverBatch.ps1** — optional batch tool; instructions are in HANDOFF.md.
- **HANDOFF.md / TEST-EVIDENCE.md** — technical detail and test results; open with a text editor.

## 2. Get the page ready before running the script

For the **production rollout**, the app administrator and page operator perform these steps:

1. Administrator: open the organization's **tenant App Catalog → Apps for SharePoint → Upload**. Select the separately supplied **pnp-modern-search-parts-v4-healthbc.sppkg**. Deploy for targeted site installation; leave automatic availability to all sites unchecked.
2. Operator: open the target SharePoint site → **Settings → Add an app**. Add the HealthBC PnP package. If identical titles appear, have the administrator confirm the package/version before selecting.
3. Operator: edit the page. Add **PnP – Search Box** and **PnP – Search Results**, copy/adapt the Aequos settings and connect the new Results part to the new Search Box. Test a known match, a no-match query and clearing the search. Remove the Aequos parts only after comparison, then publish.
4. Administrator: after ALL affected sites/pages have cleared Aequos dependencies, uninstall Aequos site instances and retire its tenant package. Deploy **packages/pnp-modern-search-parts-v4.sppkg**, then install official PnP on the target sites. Keep HealthBC PnP installed.
5. Operator: now run the page conversion below.

The central catalog URL and production client ID must come from your administrator; they are not universal links. Aequos and official PnP share a package ID, which is why their central deployment order matters.

**For our one-site rehearsal, use TEST-SITE.html instead of the production catalog retirement step. Do not remove the shared tenant Aequos package for one test.**

**Optional backups:** the original Aequos page export is a separate manual choice. The conversion script retains NO original-page backup by default. Later, add **-CreateBackup** only if you want a local recovery export. Neither option creates a duplicate SharePoint page.

## 3. Open PowerShell in the extracted folder

1. In File Explorer, open the folder containing **Invoke-PnPPageIdCutover.ps1**.
2. Click the File Explorer address bar.
3. Type **pwsh** and press **Enter**.
4. A PowerShell window opens. Keep this SAME window for all commands below.

Paste this check:

    Get-Item .\Invoke-PnPPageIdCutover.ps1
    $PSVersionTable.PSVersion
    Get-Module -ListAvailable PnP.PowerShell | Select-Object Name, Version

**Expected:** the script file is listed; PowerShell is version 7; a PnP.PowerShell module is listed. Use the organization's approved compatible versions. Current PnP installation guidance requires PowerShell 7.4 or later.

If pwsh is not found, the module is missing, or scripts are blocked, have IT provide the approved PowerShell/PnP environment and script permissions. Do not change execution policy to bypass a block.

## 4. Connect to your site

Paste this whole block into that PowerShell window:

    $ErrorActionPreference = 'Stop'
    $siteUrl = Read-Host 'Paste the target site URL, without /SitePages/...'
    $clientId = Read-Host 'Paste the approved PnP sign-in client ID'
    $pageName = Read-Host 'Enter the page filename, for example TopicHome.aspx'
    $catalogScope = Read-Host 'Where is OFFICIAL PnP installed from? Enter Tenant or Site'
    if ($catalogScope -notin @('Tenant', 'Site')) { throw 'Enter Tenant or Site.' }
    Import-Module PnP.PowerShell -ErrorAction Stop
    Connect-PnPOnline -Url $siteUrl -Interactive -ClientId $clientId -ErrorAction Stop
    Get-PnPWeb | Select-Object Url

Sign in when the browser opens. Return to PowerShell.

**Expected:** the displayed URL is the site you intend to change. If it differs or a red error appears, stop and resolve that first. Tenant means the central catalog; Site means that site's own catalog. This setting identifies the official package source, not the page's location.

## 5. Check the page without changing it

Paste:

    & .\Invoke-PnPPageIdCutover.ps1 -PageName $pageName -OutputDirectory '.\runs' -OfficialPackageScope $catalogScope

**Expected:** Status is **PreparedOnly**. You will also see the site, page, number of components and log path. This creates local working files but makes no SharePoint page changes.

If it says **AlreadyOfficial**, this page is already converted; choose a HealthBC PnP page to test a real conversion. If it errors, stop and send the full error to the migration owner. Do not remove apps to guess at a fix.

## 6. Convert the page with an operator checkpoint

Paste:

    & .\Invoke-PnPPageIdCutover.ps1 -PageName $pageName -OutputDirectory '.\runs' -OfficialPackageScope $catalogScope -Apply -StepByStep -Confirm:$false

1. Read the site and page displayed.
2. At the prompt, type **CONTINUE** and press Enter to change that page. Any other answer stops before the change.
3. Watch the stages: **Applying → Imported → ConnectionsRepaired → Verified → Complete**.
4. Wait for **Status: ConvertedAndVerified**.

The script imports the page and repairs its connections together. It does not pause in the middle of that operation. It leaves publication to you.

**Want an optional backup?** Add **-CreateBackup** to the end of the command above before running it. Otherwise no original export is retained. The converted template and logs are still saved locally.

## 7. Inspect and publish

1. Open the target page in SharePoint and enter **Edit** to inspect the saved draft. An ordinary reader view may still show the previous published version.
2. Test the same matching query, no-match query and clear/reset behavior used before conversion.
3. Check layout and links.
4. If correct, click **Publish changes**.
5. Reload the published page and repeat the searches.

**If something fails:** stop; do not publish. Keep the packages installed. Send the error, page URL and run log to the migration owner. Recovery details are in HANDOFF.md. No automatic rollback is performed.

## 8. Find the logs

In the PowerShell window, paste:

    Invoke-Item .\runs

File Explorer opens the **runs** folder beside the script. Open the newest **TopicHome-events-....jsonl** (or your page name) with **Notepad**. It contains the stage-by-stage record. The terminal also prints this file's full path. Initial precheck errors appear in PowerShell before a per-page log exists.

Only after every target page passes and inventory confirms no HealthBC references remain should the administrator uninstall HealthBC PnP and remove its catalog package.

## Where we are now

Our current rehearsal has a working Aequos page. We have NOT yet added/configured HealthBC PnP on that page. Follow **TEST-SITE.html** for that next step; do not run the conversion command yet.

References: [PnP installation](https://pnp.github.io/powershell/articles/installation.html), [PnP connection](https://pnp.github.io/powershell/cmdlets/Connect-PnPOnline.html).
