# FH-DTS-CollabTech-PulseMigration2026

Source code and supporting documentation for migrating classic Pulse content from SharePoint 2016 to modern SharePoint Online sites.

## Current Shareable Branch

Use [`change/contact-metadata-internal-names`](https://github.com/0DmytroPoliak0) when reviewing or sharing the current code.

This branch combines the latest PageMigrator work with the latest SPFx source and split-package changes. The repository's `main` branch does not currently contain the complete migration solution.

To obtain the branch:

```powershell
git clone https://github.com/0DmytroPoliak0
cd FH-DTS-CollabTech-PulseMigration2026
git switch change/contact-metadata-internal-names
git pull
```

## Repository Contents

| Path | Purpose |
| --- | --- |
| `DevTestJen/PageMigrator` | .NET 8 console application that migrates classic SharePoint 2016 pages to modern SharePoint Online pages. |
| `DevTestJen/PageMigrator.Tests` | PageMigrator regression tests. |
| `spfx` | Combined SPFx solution containing all Pulse customizations. |
| `spfx-footer-package` | Split package containing the Pulse footer application customizer. |
| `spfx-dst-panel-package` | Split package containing the DST Catalogue web part and Panel Opener field customizer. |
| `spfx-contact-package` | Standalone package containing only the Contact Page Info web part. |

The combined and split SPFx projects are both kept intentionally. Use the combined package when all customizations should be deployed together, or use the split packages when the components need independent deployment and lifecycle management.

## Prerequisites

- Git
- .NET 8 SDK; `global.json` currently selects SDK `8.0.416` and permits compatible feature-band roll-forward
- Node.js 22.x and npm for SPFx development
- FH network or VPN access when the SharePoint 2016 source is not otherwise reachable
- Authorized access to the SharePoint 2016 source and SharePoint Online destination

Install the .NET 8 SDK from the [official Microsoft download page](https://dotnet.microsoft.com/download/dotnet/8.0) or, where `winget` is available:

```powershell
winget install --id Microsoft.DotNet.SDK.8 --exact --source winget
dotnet --version
```

## PageMigrator

PageMigrator reads source pages and metadata from SharePoint 2016, creates modern pages in SharePoint Online, and writes logs and analysis output for review.

From the repository root:

```powershell
dotnet restore DevTestJen/PageMigrator.Tests/PageMigrator.Tests.csproj
dotnet build DevTestJen/PageMigrator.Tests/PageMigrator.Tests.csproj --configuration Release --no-restore
dotnet test DevTestJen/PageMigrator.Tests/PageMigrator.Tests.csproj --configuration Release --no-build
dotnet run --project DevTestJen/PageMigrator/PageMigrator.csproj
```

See the [PageMigrator runbook](DevTestJen/PageMigrator/README.md) for configuration, authentication, execution, outputs, troubleshooting, and the operator checklist.

### Migration Safety

- The SharePoint 2016 source is read-only.
- The SharePoint Online destination is modified.
- Destination cleanup can delete existing pages before migration. Keep `DeleteExistingPagesBeforeMigration` set to `false` unless cleanup has been explicitly approved.
- Use a disposable or approved test destination when validating migration behavior.
- `Home.aspx`, the `Templates` folder, and files under `Site Pages/Templates/` are preserved by the current cleanup logic.

## SPFx Solutions

Each SPFx folder has its own lockfile and README. Install and build from within the package being used:

```powershell
cd spfx
npm ci
npm run build
```

Repeat the same commands from `spfx-footer-package`, `spfx-dst-panel-package`, or `spfx-contact-package` to build a split package.

Production packages are written to:

| Project | Package output |
| --- | --- |
| `spfx` | `spfx/sharepoint/solution/sl-pulse-customization.sppkg` |
| `spfx-footer-package` | `spfx-footer-package/sharepoint/solution/sl-pulse-footer.sppkg` |
| `spfx-dst-panel-package` | `spfx-dst-panel-package/sharepoint/solution/sl-pulse-dst-panel.sppkg` |
| `spfx-contact-package` | `spfx-contact-package/sharepoint/solution/sl-pulse-contact.sppkg` |

The SPFx build may report inherited lint and dependency warnings. Do not run `npm audit fix --force`; it can introduce breaking dependency changes. Review and test dependency upgrades separately.

### Deployment Notes

- Upload the selected `.sppkg` file to the SharePoint tenant app catalog.
- Install the app on each target site when its feature XML must be provisioned.
- The Panel Opener field customizer must also be associated with the intended SharePoint field or list before users can see it.
- Footer links are read from `SiteAssets/footer.json`; local sample data is stored in each applicable project's `footer.json`.

## Sharing the Code

For normal review or handoff, share the current branch URL rather than copying a local working directory. GitHub contains the tracked source and documentation without local dependency folders or build intermediates.

Before committing or sharing changes:

- Confirm `git status` is clean and the branch is synchronized with `origin/change/contact-metadata-internal-names`.
- Do not commit usernames, passwords, client secrets, tenant-specific credentials, or real production configuration.
- Do not include generated folders such as `node_modules`, `bin`, `obj`, `lib`, `dist`, `release`, `temp`, `Logs`, or `Analysis`.
- Build and test the affected PageMigrator or SPFx project before handoff.

## Latest Verification

The combined branch was verified on August 4, 2026:

- PageMigrator regression tests: 19 passed, 0 failed
- Combined SPFx production build: succeeded
- Footer split-package production build: succeeded
- DST and Panel split-package production build: succeeded
- Contact-only production build: succeeded

These results confirm that the repository builds in the verification environment; they do not replace validation against approved SharePoint test sites.
