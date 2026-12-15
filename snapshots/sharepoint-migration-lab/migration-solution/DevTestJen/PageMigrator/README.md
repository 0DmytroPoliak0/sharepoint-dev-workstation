# PageMigrator Runbook

If something goes bad and you need the older checkpoint:

```powershell
git checkout -b restore/stable-before-jen-changes stable-before-jen-changes-2026-05-14
```

This tool migrates pages from **SharePoint 2016** to **SharePoint Online**.

It is a console app. You do not need to know C# to run it.

## What This Tool Does

When you run it, the tool does these steps:

1. Prompts for one or more migration site pairs.
2. Reads each source SharePoint 2016 site.
3. Lists the source pages and metadata.
4. Optionally cleans up each destination SharePoint Online site.
5. Creates migrated modern pages in SharePoint Online.
6. Lists the destination pages at the end of each job.
7. Prints an operator summary at the end.

Important:

- The **source site is read-only**. The tool does not edit SharePoint 2016.
- The **destination site is modified**.
- If you enter multiple site pairs, the tool processes them **one by one**, not in parallel.

## Before You Start

You need:

- A local copy of the full `PageMigrator` folder
- Internet access
- Access to the SharePoint 2016 source site
- Access to the SharePoint Online destination site
- The **.NET 8 SDK** installed
- A web browser for SharePoint Online sign-in

You do not need to install anything else besides `.NET 8 SDK`.

If the source SharePoint 2016 site is only available on the FH network, you also need FH network/VPN access.

## Install .NET 8 SDK

If `dotnet` is not already installed, install the **.NET 8 SDK** from Microsoft:

- [Download .NET 8 SDK](https://dotnet.microsoft.com/en-us/download/dotnet/8.0)

PowerShell install command:

```powershell
winget install --id Microsoft.DotNet.SDK.8 --exact --source winget
```

After that, close PowerShell and open it again.

If `winget` is not available on that computer, use the Microsoft download link above instead.

You can confirm the install with:

```powershell
dotnet --version
```

## Folder To Run

Open PowerShell and go to the folder that contains `PageMigrator.csproj`.

Example:

```powershell
cd "workspace"
```

If you are using the project in this repo, the folder is:

```powershell
cd "C:\Path\To\FH-DTS-CollabTech-PulseMigration2026\DevTestJen\PageMigrator"
```

## Settings To Change

The tool starts with a guided setup in the console, so in most cases teammates do not need to edit `appsettings.json` manually.

The guided setup asks for:

- how many migration site pairs to run
- source SharePoint 2016 site URL for each pair
- destination SharePoint Online site URL for each pair
- source authentication method
- whether destination cleanup should run

`appsettings.json` is still used as the default source of values, so if someone presses Enter, the current saved values are kept for that run.

Open this file only if you need to check or change saved defaults:

- `appsettings.json`

Only change the values below unless Dmytro tells you otherwise.

### 1. Migration site pairs

Saved default site pairs now live under:

- `MigrationJobs`

Example:

```json
"MigrationJobs": [
  {
    "Name": "Privacy",
    "SourceSiteUrl": "https://pulse/test/test_migration",
    "DestinationSiteUrl": "https://example.sharepoint.com/sites/sample-e4263878"
  },
  {
    "Name": "Microsoft 365",
    "SourceSiteUrl": "https://pulse/work-essentials/computers-technology/microsoft-365",
    "DestinationSiteUrl": "https://example.sharepoint.com/sites/sample-fb69759f"
  }
]
```

This is a **one-to-one** pattern:

- one source site
- one destination site
- repeated for as many jobs as needed

The tool does **not** merge multiple SharePoint 2016 sites into one SharePoint Online site.

### 2. Source authentication

Under `SharePoint2016`, these control the SharePoint 2016 sign-in:

- `UseWindowsAuth`
- `UserName`
- `Password`
- `Domain`

Usually:

- If you are on the FH network/VPN and Windows auth works, leave:

```json
"UseWindowsAuth": true
```

- If you were given a specific source account, use:

```json
"UseWindowsAuth": false
```

and fill in:

- `UserName`
- `Password`
- `Domain`

### 3. Do not change these unless asked

Leave these alone unless Dmytro tells you to update them:

- `SharePointOnline.ClientId`
- `SharePointOnline.TenantId`
- `PageMappings`

### 4. Destination cleanup

This setting controls whether the tool deletes destination pages before migrating:

```json
"DeleteExistingPagesBeforeMigration": false
```

Keep this as `false` unless you were explicitly told to clean the destination site first.

If you rerun the tool with cleanup off, duplicate pages may be created with timestamps added to the file name.

Cleanup safety notes:

- `Home.aspx` is preserved
- the `Templates` folder is preserved
- files under `Site Pages/Templates/` are preserved

## Build The Tool

From the `PageMigrator` folder, run:

```powershell
dotnet build
```

If build succeeds, you should see:

```text
Build succeeded.
```

## Optional Validation Tests

If you want to verify the current code before running migration, you can also run the regression tests:

```powershell
cd "..\PageMigrator.Tests"
dotnet test --no-restore
cd "..\PageMigrator"
```

These tests do **not** replace a real migration, but they help catch logic regressions.

## Run The Tool

From the same folder, run:

```powershell
dotnet run
```

## SharePoint Online Sign-In

During the run, the tool will print:

```text
Open this URL to sign in:
```

It may also open your browser automatically.

If the browser does not open:

1. Copy the URL from the PowerShell window
2. Paste it into a browser
3. Sign in with your FH Microsoft 365 account

You may be asked to sign in more than once during the run. That is normal.

## What Success Looks Like

At the end of the run, the tool prints:

- a per-job destination page list
- a per-job job summary
- a final `OPERATOR SUMMARY`

You should see output like:

```text
JOB 1/2: Privacy
```

and later:

```text
--- OPERATOR SUMMARY ---
```

## Output Files

The tool writes troubleshooting output into:

- `Analysis\`
- `Logs\`

Useful outputs include:

- source page metadata report
- rendered page HTML snapshots
- web part analysis files
- saved run log

If someone asks for evidence or troubleshooting files, send the relevant files from:

- `Logs`
- `Analysis`

## Known Behavior

- Some pages use collapsible sections copied from classic accordion-style web parts.
- Quick Links icons are mapped using the current migration rules.
- `Contact Leaders` is currently **not** reliably migrated and is intentionally left unresolved.

## Common Issues

### `dotnet` is not recognized

Install the .NET 8 SDK, then close and reopen PowerShell.

### Browser sign-in does not open

Copy the sign-in URL from the console and open it manually in a browser.

### Pages were created but the tool showed warnings

Some warnings happen after the page is already created.

If you see warnings about:

- destination content type not found
- metadata not applied

the page may still exist in SharePoint Online.

Check the destination site's `Site Pages` library before assuming the page failed completely.

### Duplicate pages with timestamps

This happens when:

- the destination already has a page with the same name
- cleanup is disabled

This is expected behavior and is meant to avoid overwriting existing pages.

### Access denied / source connection failure

Check:

- VPN/network access
- `UseWindowsAuth`
- username/password/domain values if using non-Windows auth

### One job failed but later jobs still ran

That is expected in batch mode. The tool processes site pairs one by one and continues where possible.

Review the per-job output and the final operator summary.

## Recommended Run Checklist

Before running:

1. Confirm how many migration site pairs you need.
2. Confirm each source site URL.
3. Confirm each destination site URL.
4. Confirm cleanup should stay off unless explicitly approved.
5. Run `dotnet build`.
6. Optionally run `dotnet test --no-restore`.
7. Run `dotnet run`.

After running:

1. Review warnings in the console.
2. Review the `OPERATOR SUMMARY`.
3. Check the destination site's `Site Pages`.
4. Save the run log if there were problems.
5. Save the `Analysis` folder if troubleshooting is needed.

## Files In This Folder

Main files teammates may need:

- `appsettings.json` - saved defaults and migration jobs
- `README.md` - this runbook
- `Logs\` - saved run logs
- `Analysis\` - troubleshooting output

## If Something Goes Wrong

Send these to Dmytro:

1. The source site URL
2. The destination site URL
3. The full PowerShell output
4. The saved run log from `Logs`
5. Any relevant files from `Analysis`

That is usually enough to troubleshoot the run quickly.
