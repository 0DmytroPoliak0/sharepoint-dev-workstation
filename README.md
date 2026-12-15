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

