# Pulse Footer Technical Documentation

This SPFx package includes a Pulse footer Application Customizer. The footer is installed through the SPFx package and reads its editable footer content from a JSON file in the SharePoint site's Site Assets library.

## Test Tenant Location

Test site:

```text
https://example.sharepoint.com/sites/sample-a58bc5e9
```

Test page:

```text
https://example.sharepoint.com/sites/sample-a58bc5e9/SitePages/FH-Landing-Page.aspx
```

Footer data file:

```text
/sites/PulseTemplateTest01/SiteAssets/footer.json
```

Footer logo:

```text
/sites/PulseTemplateTest01/SiteAssets/PulseLogos/Pulse-footer-logo.png
```

## Footer Data Format

The footer data file must be named `footer.json` and must use this structure:

```json
{
  "sections": [
    {
      "id": "fraser-health",
      "title": "Fraser Health",
      "links": [
        {
          "id": "about-us",
          "text": "About us",
          "url": "https://legacy-6e54aef6.example.org/"
        },
        {
          "id": "careers",
          "text": "Careers",
          "url": "https://legacy-6e54aef6.example.org/"
        }
      ]
    },
    {
      "id": "resources",
      "title": "Resources",
      "links": [
        {
          "id": "pulse-home",
          "text": "Pulse home",
          "url": "/sites/PulseTemplateTest01"
        },
        {
          "id": "contact",
          "text": "Contact",
          "url": "/sites/PulseTemplateTest01"
        }
      ]
    }
  ]
}
```

Each section requires:

- `id`: stable unique identifier for the section
- `title`: section heading shown in the footer
- `links`: list of footer links

Each link requires:

- `id`: stable unique identifier for the link
- `text`: link text shown to users
- `url`: destination URL

Important: `footer.json` must be an object with a top-level `sections` property. A bare array will not load correctly.

## Updating Footer Content

To update footer links:

1. Open the test site.
2. Go to `Site contents`.
3. Open `Site Assets`.
4. Replace or edit `footer.json`.
5. Refresh the SharePoint page.
6. Expand the footer using the arrow button in the bottom-right of the footer.

To confirm SharePoint can read the file, run this in the browser console:

```js
fetch("https://example.sharepoint.com/sites/sample-a58bc5e9/SiteAssets/footer.json" + Date.now())
  .then(r => r.json())
  .then(console.log);
```

Expected result:

```js
{ sections: Array(2) }
```

## Footer Package Configuration

The installed footer custom action receives these properties:

```json
{
  "logoImageUrl": "https://example.sharepoint.com/sites/sample-a58bc5e9/SiteAssets/PulseLogos/Pulse-footer-logo.png",
  "dataJsonUrl": "/sites/PulseTemplateTest01/SiteAssets/footer.json",
  "editorsGroupName": "PulseTemplateTest01 Owners"
}
```

These values are configured in:

```text
sharepoint/assets/AppExtension.Footer.xml
```

The same values should be mirrored for local SPFx debug testing in:

```text
config/serve.json
```

## Local Debug Testing

Start the local SPFx dev server:

```powershell
cd "workspace"
$env:Path = "C:\Program Files\nodejs;$env:Path"
& "C:\Program Files\nodejs\npm.cmd" start
```

Then open the test page with debug manifests:

```text
https://example.sharepoint.com/sites/sample-a58bc5e9/SitePages/FH-Landing-Page.aspx
```

If the debug manifest fails to load, confirm this URL opens in the browser:

```text
https://localhost:4321/temp/build/manifests.js
```

## Build And Deploy

Build the package:

```powershell
cd "workspace"
$env:Path = "C:\Program Files\nodejs;$env:Path"
& "C:\Program Files\nodejs\npm.cmd" run build
```

The generated package is:

```text
workspace
```

Upload this package to the tenant app catalog:

```text
https://example.sharepoint.com/sites/sample-2cc446ea/_layouts/15/tenantAppCatalog.aspx/manageApps
```

After upload, test without local debug parameters:

```text
https://example.sharepoint.com/sites/sample-a58bc5e9/SitePages/FH-Landing-Page.aspx
```

This confirms the site is using the deployed app package, not `localhost:4321`.

## Production Notes

For production or for additional migrated sites, avoid hard-coding the test tenant paths unless the package is only meant for that one site.

Recommended production approach:

- Place `footer.json` in each site's `Site Assets` library.
- Place the footer logo in each site's `Site Assets/PulseLogos` folder, or use a shared location that all target sites can access.
- Update `dataJsonUrl`, `logoImageUrl`, and `editorsGroupName` for each site.
- Consider making these values configurable so the same footer package can be reused across multiple sites.

## Current Test Status

Confirmed on `PulseTemplateTest01`:

- Footer loads on the page without local debug parameters.
- Footer logo displays from the test tenant.
- Footer expands and displays links from `SiteAssets/footer.json`.
- Copyright text displays without reduced opacity.
- Contact metadata web part displays page metadata from Site Pages columns.
