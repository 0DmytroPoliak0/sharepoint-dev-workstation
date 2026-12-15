# Pulse Contact Package

Builds the production Contact Page Info SPFx package.

## Contains

- Contact Page Info web part

This package intentionally contains no Admin Tools, Footer, DST Catalogue, or field customizer code.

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
sharepoint/solution/sl-pulse-contact.sppkg
```

## Notes

- Contact Page Info reads metadata from the current SharePoint page/list item.
- SharePoint URLs are derived from the current page context; there are no tenant- or site-specific production URLs.
- The SharePoint solution ID remains `b8dfb4b3-dcd9-4c49-920a-f663cc113c67` for upgrade continuity.
- The Contact Page Info component ID remains `ed04adad-1a04-41c5-bb01-23799a76ea00` so existing page instances continue to resolve.
- Contact Page Info styling puts the SharePoint-loaded BC Sans font face names first, then falls back to `BC Sans`, `Segoe UI`, and system fonts.

## Deployment handoff

Artifact:

```text
sharepoint/solution/sl-pulse-contact.sppkg
```

Before uploading, check whether the App Catalog already contains solution ID
`b8dfb4b3-dcd9-4c49-920a-f663cc113c67`.

- If it exists, upload this package as its replacement. This preserves existing Contact Page Info web parts.
- This replacement intentionally contains no Admin Tools component. Admin Tools will be delivered later as a separate package.
- If the solution is not installed, upload and deploy it as a new package.
- The package requests no additional API permissions.

After deployment, open a page containing Contact Page Info and verify Phone, Toll-free, Fax, Email, Address, Hours, and Leaders. Empty metadata fields should remain hidden.
