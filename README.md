# SharePoint Developer Toolkit and Windows Workstation Setup

Find SharePoint Online projects for intranet web parts, Power Apps integration, SharePoint 2016 migration, PnP PowerShell automation, and Google Analytics 4 reporting. The Windows setup below covers the tools used to build or run them.

## SharePoint projects

### Intranet web parts

- [Homepage Quick Links and My Favorites](https://github.com/0DmytroPoliak0/sharepoint-my-favorites-solution). SPFx and React web parts for personal shortcuts and a shared links catalogue.
- [Quick Links and Homepage Provisioning Toolkit](https://github.com/0DmytroPoliak0/sharepoint-homepage-quick-links-toolkit). Mobile editing variants and PowerShell setup for a shared catalogue.
- [Document Catalogue and Power Apps Query Bridge](https://github.com/0DmytroPoliak0/sharepoint-dst-toolkit). Large-library browsing, a details panel, and query parameters for an embedded canvas app.
- [News Page Metadata Web Part](https://github.com/0DmytroPoliak0/sharepoint-news-page-info). Editorial dates, bylines, and categories on SharePoint News.
- [Contact Page Info Web Part](https://github.com/0DmytroPoliak0/sharepoint-contact-web-part). Contact and address information for intranet pages.
- [SharePoint Footer for SPFx](snapshots/sharepoint-footer/). Application customizer and page-footer web part.

### Migration, search, and administration

- [SharePoint 2016 to SharePoint Online Page Migrator](https://github.com/0DmytroPoliak0/SP2016-to-SPO-migration-app). C# and .NET tool for turning classic publishing and wiki pages into modern pages.
- [SharePoint News Page Migrator](https://github.com/0DmytroPoliak0/sharepoint-news-page-migrator). Inventory legacy news, stage drafts, carry links forward, and verify publication.
- [Bulk Page Publishing with PnP PowerShell](https://github.com/0DmytroPoliak0/sharepoint-page-publishing). Batch Site Pages publication and search visibility.
- [PnP Modern Search Customizations](https://github.com/0DmytroPoliak0/sharepoint-pnp-modern-search-customizations). Downstream SPFx source for a side-by-side search cutover.
- [PnP Search Cutover and Site Provisioning](snapshots/sharepoint-pnp-migration-tools/). Migration runners, inventory, and site template utilities.
- [SharePoint Admin Tools Web Part](https://github.com/0DmytroPoliak0/sharepoint-admin-web-part). Contact list and document library provisioning.
- [Hub and Directory Administration](snapshots/sharepoint-hub-and-directory-tools/). Hub app deployment, search configuration, and profile maintenance.
- [SharePoint Migration Lab](snapshots/sharepoint-migration-lab/). Archived .NET migration and SPFx examples.

- [Link to a Document Migration](https://github.com/0DmytroPoliak0/sharepoint-link-to-document-migration). Export classic link items and recreate them in SharePoint Online with taxonomy.
- [Intranet URL Mapping Workbook](https://github.com/0DmytroPoliak0/intranet-url-mapping-workbook). Rank proposed destination sites in Excel with Python and review the suggestions.

### Analytics and reporting

- [GA4 SharePoint Usage Analysis](https://github.com/0DmytroPoliak0/sharepoint-ga4-analysis-tools). Python and JavaScript scripts for click reporting and traffic-source analysis.
- [Automated GA4 Excel Reports for SharePoint](https://github.com/0DmytroPoliak0/Automated-SharePoint-analytics-GA4-Python). Generate reports with Python and upload them with PowerShell.

## Power Platform and Power BI

- [Power Platform Automation Examples](https://github.com/0DmytroPoliak0/power-platform-automation-examples). Power Apps forms, Forms approvals, and scheduled SharePoint contact inventory.
- [Power BI Migration Progress Report](https://github.com/0DmytroPoliak0/power-bi-migration-progress-report). PBIP, Power Query, and DAX for tracking site and page progress with synthetic data.

## Base tools

Open PowerShell and run the setup script from this folder. With no install switch, it prints the proposed commands.

```powershell
.\Install-DevelopmentTools.ps1 -WithNodeVersionManager -DotNetSdk 8
.\Install-DevelopmentTools.ps1 -WithNodeVersionManager -DotNetSdk 8 -Install -WhatIf
.\Install-DevelopmentTools.ps1 -WithNodeVersionManager -DotNetSdk 8 -Install
```

Git, GitHub CLI, PowerShell 7, and Visual Studio Code are included by default. Add `-WithNodeVersionManager` for SPFx. Choose the .NET SDK major version specified by the solution or its `global.json`. Start a new terminal after installing tools. [WinGet installation documentation](https://learn.microsoft.com/en-us/windows/package-manager/winget/install)

## Restore a project

1. **GitHub**. Run `gh auth login` in the new terminal and verify the intended account with `gh api user --jq .login`. Clone the project into your development workspace.
2. **SPFx**. Read the project’s Node version file, `package.json`, or README. Use the matching Node version with fnm and run `npm ci` from the directory with the lockfile. Follow the project build instructions. [SPFx compatibility reference](https://learn.microsoft.com/en-us/sharepoint/dev/spfx/compatibility) · [fnm shell setup](https://github.com/Schniz/fnm#shell-setup)
3. **PnP PowerShell**. In a compatible `pwsh` session, install the project’s version of `PnP.PowerShell` with `Install-Module PnP.PowerShell -RequiredVersion <version> -Scope CurrentUser`. Configure a development tenant and an Entra app registration issued for that tenant. [PnP installation guide](https://pnp.github.io/powershell/articles/installation.html) · [PnP authentication guide](https://pnp.github.io/powershell/articles/registerapplication.html)
4. **.NET**. Verify the SDK with `dotnet --list-sdks`. Run `dotnet restore` and `dotnet build` from the solution or project directory. Save local settings using the project’s configuration guidance.
5. **Python**. Use the project’s documented Python version and create a project-local environment with `python -m venv .venv`. Restore the project’s documented dependencies. [Python downloads](https://www.python.org/downloads/)
