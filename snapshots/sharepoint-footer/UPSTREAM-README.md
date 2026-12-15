# Pulse Footer

The current **FHA test** candidate is the existing **FraserHealth Pulse Footer** extension, version **1.0.0.30**. It uses the same catalog filename, product ID, feature ID, component ID and registration properties as v29. It is not the separate web-part pilot.

## Current test upgrade: no per-page web parts

- Test artifact: `sharepoint/solution/candidates/1.0.0.30/test/sl-pulse-footer.sppkg`. Build with `npm ci` and `npm run build:footer-test`; the script stages only the extension and test settings, not the old pilot or production ZIP.
- In the FHA **test** catalog, upload and **Replace** the existing FraserHealth Pulse Footer package. Confirm version 1.0.0.30 and **Valid app package: Yes**, then enable if prompted. Check the bundle on already-registered sites, and apply an app update where SharePoint offers one. If the catalog already has 1.0.0.30 or newer, do not overwrite it with this candidate. An app replacement does not register the footer on new sites.
- Leave the separate **Pulse Page Footer TEST** app disabled. Existing pages do not need a web part or an edit.
- The footer always shows its links and logo when available. There is no expand/collapse control. The copyright line follows the links and logo, and only users with permission to edit the shared file see the editor. Links display as soon as they load, even if the edit-permission check hasn't resolved.
- The footer remains in normal page flow with no inner scrollbar. Native and canvas placements must be below page content; a resize of a SharePoint canvas wrapper triggers a new placement check, even if the canvas itself does not resize. Site Contents and list/library/settings views are excluded.
- If a guest can open the page but sees the footer access message, verify that their account can read the test footer JSON and logo. If the whole footer is missing, check that the extension bundle loaded and can find an eligible in-flow host. The upgrade neither grants access nor changes other page components.
- This relies on SharePoint DOM conventions, not a Microsoft-supported in-flow extension point. A future or different layout can cause the footer to be absent; it will not dock as a fallback. This is a test build only. Verify at the top and end of long pages on desktop and a real phone, plus on a page with the native footer disabled, before considering production. See tests/RELEASE-CHECKLIST.md.

## Archived page-flow web-part pilot — do not use for the upgrade

Run `npm ci` and `npm run build:page-footer-pilot`. The isolated build packages only **Pulse Page Footer (TEST)** as `sharepoint/solution/candidates/page-flow-test/1.0.0.1/sl-pulse-page-footer-test.sppkg`. Version 1.0.0.1 corrects the invalid internal name in 1.0.0.0, keeping the pilot's filename, app ID and compiled code. No extension, site registration, page provisioner, or new API permission request is included. The build leaves older packages and the normal extension build configuration untouched. It refuses to overwrite an existing pilot artifact of the same version. On Windows, the build uses a temporary junction to the project's installed dependencies.

1. Upload the corrected 1.0.0.1 pilot in the **FHA test** app catalog. If SharePoint prompts for a replacement, replace only the rejected `sl-pulse-page-footer-test.sppkg` entry. Confirm **Valid app package** is **Yes**, then enable it. Don't replace or delete the separate v27 footer extension. Add the pilot app to the selected test site if required.
2. Use a test page/site without the old docked or native footer active, so you don't mistake a duplicate for the pilot. Edit the page, add **Pulse Page Footer (TEST)** to the last section, and publish the test page. A full-width section uses the page width where SharePoint offers one.
3. Reload at the top, scroll to the end, expand, and swipe or wheel over the links. Only the page should scroll. Scroll back up: the footer must leave the viewport. Repeat on a real phone and check that the existing page content and navigation are unaffected. SharePoint comments or other host chrome may still render after the canvas.
4. The pilot reads the existing central TEST footer JSON and logo. An authorized file editor in page read mode can save the shared test JSON, which also affects other test pages using that file. Confirm before changing it. If the file is missing, the pilot reports the error; it does not create files. Outside `intranet.example.org`, it does not render or access footer data.

## Build and checks

Use Node.js 22.14 or a newer 22.x version allowed by package.json.

```powershell
npm ci
npm run test:footer
npm run test:footer-browser
npm run build
```

Set `FOOTER_BROWSER_PATH` explicitly to an installed Chromium executable before running the browser checks. They run headlessly with an isolated temporary profile and local fixture, never a signed-in browser session. `npm run test:footer-browser` exercises the extension with native and canvas placement, including the reproduced catalogue geometry; `npm run test:footer-page-flow` runs the old web-part pilot fixture. Screenshots/results are written under `temp/footer-browser-*`. These do not replace live SharePoint/iPhone acceptance checks.

The production build writes sharepoint/solution/sl-pulse-footer-prod.sppkg. Built packages, dependencies and generated folders remain excluded from Git. The build runs the footer regression suite before SPFx compilation/packaging.

The prior v27, v28 and v29 TEST packages are preserved in their version folders. Do not upload those archives expecting v30, or deploy a production-configured package to TEST.

## Archived v27 docked behavior

- Production settings: sharepoint/assets/AppExtension.Footer.xml.
- Central content: https://example.sharepoint.com/sites/sample-6a32ecd0/code/footer.json.
- Central logo: https://example.sharepoint.com/sites/sample-6a32ecd0/SiteAssets/PulseLogos/Pulse-footer-logo.png.
- The root footer.json is a test sample; do not copy it over approved production content.
- Only Site Pages items/news and their site-root welcome URLs are eligible. Site Contents, lists, libraries, settings, library forms, page authoring and dialogs are excluded; SPA navigation rechecks the scope and disposes the footer on excluded routes.
- Every viewport starts collapsed. Data/permission updates, saves and viewport resizing never change the selected state. Navigation to a different page starts collapsed again.
- The normal collapsed strip is 52px high in the local fixture. Expanded content is capped at the smaller of 420px or 50% of the viewport. Only links/editor scroll; copyright, Expand/Collapse and Edit controls remain outside that scrolling panel.
- File edit permissions continue to determine editor access. Add/rename/delete/reorder, cancel, save/retry and the shared JSON shape remain. Drafts survive background data updates and collapse/expand. Navigation/reload is not draft persistence.
- URLs are limited to ordinary HTTP(S), relative, mailto and tel links. Invalid/duplicate data fails safely instead of becoming executable links or unstable React keys. REST paths escape apostrophes correctly; a missing-file fallback cannot overwrite a concurrently recreated file.

Enable the extension once per target site using the existing app installation/registration procedure. Do not add footer web parts to individual pages. Once the new footer is verified on a site, disable that site's built-in SharePoint footer to avoid a second footer. Making the app available in the catalog does not activate this site's feature everywhere.

The Bottom version can remain visible as a docked strip while the page scrolls. It is NOT an exact replacement for native page-end footer placement. If that is unacceptable, keep 1.0.0.25 and re-enable the native SharePoint footer; its mobile limitation returns. See FOOTER-REVIEW.md for known risks, PRODUCTION-HANDOFF.md for environment settings, and tests/RELEASE-CHECKLIST.md for the mandatory live acceptance gate.
