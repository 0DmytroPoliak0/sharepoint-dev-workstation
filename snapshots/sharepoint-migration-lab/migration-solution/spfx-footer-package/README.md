# Pulse Footer Package

Builds the footer-only SPFx package.

## Contains

- Pulse footer application customizer
- Footer provisioning XML: `sharepoint/assets/AppExtension.Footer.xml`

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
sharepoint/solution/sl-pulse-footer.sppkg
```

## Notes

- Footer links are read from `SiteAssets/footer.json`.
- Footer styling puts the SharePoint-loaded BC Sans font face names first, then falls back to `BC Sans`, `Segoe UI`, and system fonts.
- Local sample data is in `footer.json`.
- More footer details are in `FOOTER.md`.
