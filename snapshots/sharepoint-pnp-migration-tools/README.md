# SharePoint PnP Search Cutover and Site Provisioning Tools

PowerShell tools for PnP Modern Search cutover, page preparation, and site template provisioning in SharePoint Online.

**Built with** PowerShell, PnP.PowerShell, SharePoint Online.

## Start here

- Use [cutover](cutover/) for inventory and draft migration workflows. Use [migration-runner](migration-runner/) for an example site list and runnable structure.
- Browse [site template tools](site-template-tools/) for provisioning and merging templates across development sites.

This source snapshot uses example environment settings. Supply the development tenant and app registration required by the project. Review deployment scripts in a test environment and use preview or inventory modes where available.

## Source folders

- [cutover](cutover/)
- [migration-runner](migration-runner/)
- [variants/automation-prototype](variants/automation-prototype/)
- [variants/delivery](variants/delivery/)
- [site-template-tools](site-template-tools/)

## Related projects

- [SharePoint developer workstation](https://github.com/0DmytroPoliak0/sharepoint-dev-workstation)

## Example site list

Copy Sites.example.json from the runner folder to Sites.json and replace the example entries with development tenant URLs and page paths.
