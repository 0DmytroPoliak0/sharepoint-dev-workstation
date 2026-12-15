# Pulse DST and Panel Package

Builds the DST Catalogue and Panel Opener SPFx package.

## Contains

- DST Catalogue web part
- Panel opener field customizer
- Panel opener provisioning XML: `sharepoint/assets/FieldCustomizer.PanelOpener.xml`

## Setup

```powershell
npm ci
```

If needed:

```powershell
npm install
```

Do not run `npm audit fix --force`.

## Build

```powershell
npm run build
```

Output:

```text
sharepoint/solution/sl-pulse-dst-panel.sppkg
```

## Notes

- The field customizer must be associated with the target field/list before users see it.
- Feature XML applies only when the app is installed on the target site.
