# SharePoint developer workstation

Set up a Windows laptop for SharePoint Framework, PowerShell automation, and .NET migration projects. The script uses package IDs from WinGet so each installer can be retrieved when needed.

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

## SharePoint projects

- [Homepage Quick Links](https://github.com/0DmytroPoliak0/sharepoint-my-favorites-solution) is an SPFx web part for arranging personal favorites and browsing a shared catalogue.
- [SharePoint Page Migrator](https://github.com/0DmytroPoliak0/SP2016-to-SPO-migration-app) converts SharePoint 2016 page content into modern SharePoint Online pages.
- [SharePoint analytics automation](https://github.com/0DmytroPoliak0/Automated-SharePoint-analytics-GA4-Python) uses GA4, Python, and PowerShell for recurring reporting.

## Additional SharePoint source

Browse the dedicated source repositories for their own build instructions and configuration.

- [sharepoint-homepage-quick-links-toolkit](https://github.com/0DmytroPoliak0/sharepoint-homepage-quick-links-toolkit). SharePoint Framework homepage favorites, mobile variants, and homepage and catalogue setup scripts.
- [sharepoint-news-page-migrator](https://github.com/0DmytroPoliak0/sharepoint-news-page-migrator). A .NET SharePoint page and news migration toolkit with offline checks.
- [sharepoint-page-publishing](https://github.com/0DmytroPoliak0/sharepoint-page-publishing). PowerShell utilities for batch page publication and search visibility.
- [sharepoint-dst-toolkit](https://github.com/0DmytroPoliak0/sharepoint-dst-toolkit). SharePoint Framework catalogue browsing, panel integration, and a Power Apps query bridge.
- [sharepoint-news-page-info](https://github.com/0DmytroPoliak0/sharepoint-news-page-info). SPFx project collection featuring a news page information web part.
- [sharepoint-admin-web-part](https://github.com/0DmytroPoliak0/sharepoint-admin-web-part). SharePoint Framework administration web part.
- [sharepoint-contact-web-part](https://github.com/0DmytroPoliak0/sharepoint-contact-web-part). SharePoint Framework contact and address web part.
- [sharepoint-pnp-modern-search-customizations](https://github.com/0DmytroPoliak0/sharepoint-pnp-modern-search-customizations). PnP Modern Search customization source for SharePoint Online.
- [sharepoint-ga4-analysis-tools](https://github.com/0DmytroPoliak0/sharepoint-ga4-analysis-tools). Python and JavaScript utilities for analyzing SharePoint usage with Google Analytics.

## Source snapshots in this repository

These folders contain separate projects. Project-specific licenses are included in the relevant folders.

- [sharepoint-footer](snapshots/sharepoint-footer/). SharePoint Framework footer extension and page-footer web part.
- [sharepoint-pnp-migration-tools](snapshots/sharepoint-pnp-migration-tools/). PnP Search cutover, PnP site provisioning scripts, and reusable migration runners.
- [sharepoint-hub-and-directory-tools](snapshots/sharepoint-hub-and-directory-tools/). Hub app management, search configuration, and user profile import scripts.
- [sharepoint-migration-lab](snapshots/sharepoint-migration-lab/). Earlier page migration and SPFx projects kept as separate development snapshots.
