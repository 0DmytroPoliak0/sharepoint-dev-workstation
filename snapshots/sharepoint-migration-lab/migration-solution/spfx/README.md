# Pulse SPFx Customizations

SPFx solution for Pulse migration support.

## Packages

Combined package:

```text
spfx/sharepoint/solution/sl-pulse-customization.sppkg
```

Split package folders:

```text
spfx-footer-package
spfx-dst-panel-package
spfx-contact-package
```

## Components

- Pulse footer application customizer
- Panel opener field customizer
- DST Catalogue web part
- Admin Tools web part
- Contact Page Info web part

## Setup

Use Node.js 22.x.

```powershell
cd spfx
npm ci
```

If `npm ci` fails because dependencies changed, use:

```powershell
npm install
```

Do not run `npm audit fix --force`.

## Local Debug

```powershell
npm start
```

Debug site and extension settings are in:

```text
config/serve.json
```

## Build

```powershell
npm run build
```

The package is generated in:

```text
sharepoint/solution
```

## Footer Data

Footer links are stored in SharePoint:

```text
SiteAssets/footer.json
```

Local sample:

```text
footer.json
```

Footer details:

```text
FOOTER.md
```

## Deployment Notes

- Upload the `.sppkg` file to the tenant app catalog.
- Install the app on the target SharePoint site when feature XML must be applied.
- Panel opener field customizer must be associated with the target field/list.
- Contact and footer styling put the SharePoint-loaded BC Sans font face names first, then fall back to `BC Sans`, `Segoe UI`, and system fonts.
- Do not edit generated folders: `lib`, `dist`, `release`, `temp`, `sharepoint/solution/debug`.
