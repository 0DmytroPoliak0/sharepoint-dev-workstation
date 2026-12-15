# Pulse Contact and Admin Package

Builds the Contact Page Info and Admin Tools SPFx package.

## Contains

- Contact Page Info web part
- Admin Tools web part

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
sharepoint/solution/sl-pulse-contact-admin.sppkg
```

## Notes

- Contact Page Info reads metadata from the current SharePoint page/list item.
- Admin Tools depends on SharePoint permissions for the current user.
