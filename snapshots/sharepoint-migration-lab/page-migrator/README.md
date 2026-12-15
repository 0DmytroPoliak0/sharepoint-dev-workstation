# PageMigrator

.NET 8 console application for migrating and modernizing pages from **SharePoint 2016** to **SharePoint Online**, with support for converting Content Editor Web Part (CEWP) HTML into modern text web parts with rich text.

## Current Features

- **Configuration-driven auth** for both SP 2016 and SPO via `appsettings.json` (and optional `appsettings.Development.json`).
- **SharePoint Online**: CSOM (Microsoft.SharePointOnline.CSOM) with username/password (SharePointOnlineCredentials).
- **SharePoint 2016**: Authenticated REST client (Windows or username/password) for on-premises; page migration and CEWP→text modernization will be added next.

## Configuration

Edit `appsettings.json` or `appsettings.Development.json`:

```json
{
  "SharePoint2016": {
    "SiteUrl": "https://sp2016-server/sites/YourSite",
    "UseWindowsAuth": true,
    "UserName": null,
    "Password": null,
    "Domain": null
  },
  "SharePointOnline": {
    "SiteUrl": "https://example.sharepoint.com/sites/sample-f4c39056",
    "UserName": "user-485944ce@example.org",
    "Password": null
  }
}
```

- **SP 2016**: Set `UseWindowsAuth: true` to use current Windows identity; otherwise set `UserName`, `Password`, and optionally `Domain`.
- **SPO**: Set `UserName` and `Password` (for non-MFA accounts). For MFA, consider app-only auth or PnP Core SDK later.
- Prefer storing passwords in **User Secrets** or **environment variables**, e.g. `PageMigrator_SharePointOnline__Password`.

## Run

```bash
dotnet run
```

Or with Development settings (loads `appsettings.Development.json`):

```bash
set DOTNET_ENVIRONMENT=Development
dotnet run
```

## Planned

- Page enumeration and migration from SP 2016 to SPO.
- Modernization rules: CEWP HTML → modern text web parts with rich text (aligned with PnP PowerShell “modernize page” behavior).
