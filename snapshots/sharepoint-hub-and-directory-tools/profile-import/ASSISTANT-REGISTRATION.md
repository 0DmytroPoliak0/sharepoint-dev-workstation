# Register the 46 enabled Assistant identities in DEV

The operator's corrected v2 diagnostic on 2026-11-18 completed without cloud changes. Report folder: Logs\AssistantReview_20261118_142347_27dcf250. It found 46 enabled Member identities missing from the DEV site's User Information List, used by 51 profiles, and one disabled identity used by one profile.

Register-PulseAssistants.ps1 is a separate operation that registers those existing enabled identities in the site's User Information List. It does not create Entra accounts, assign permissions, add group members, import profile items or change content types. The disabled identity and all other diagnostic statuses are excluded. Full profile Apply is a later operation.

Copy only Register-PulseAssistants.ps1 into the existing N: ContactDirectoryImport folder. Keep the source file, reviewed config and v2 reports intact. Its defaults point to this exact completed v2 report and Input\UserProfiles.txt. By default it expects exactly 46 eligible references; a different count stops before connection. For a different reviewed report/count, explicitly supply DetailsPath and ExpectedReferences.

## Preview first

In the operator's PowerShell 7 window inside ContactDirectoryImport:

```powershell
.\Register-PulseAssistants.ps1
```

This writes local reports only. It binds the report to the unchanged source hash, checks each candidate's original source rows, verifies the exact DEV list, and rereads each directory account by GUID using GET. The current GUID, UPN, primary mail, accountEnabled=true and userType=Member must still match. Site-email or login conflicts block the operation. Review the printed summary and Plan.csv; the expected initial result is AddSiteEntry=46, AlreadyPresent=0, Blocked=0, Registered=0, Excluded=1.

## Separate write command, after reviewing/approving the preview

```powershell
.\Register-PulseAssistants.ps1 -Apply -Confirm
```

This is a SharePoint write. It rebuilds live validation, refreshes the site-user inventory before writing, and prompts for each proposed registration. Plan.csv identifies each reference and its exact work identity. It uses New-PnPUser for the existing UPN, then rereads the returned numerical site-user ID and verifies its email/login. A final inventory verifies unique email/login matches. The source, content type, profile items, account enabled state and permission assignments are not edited. No additional auth scopes are specified.

Any blocked live candidate prevents all writes in the run. A changed identity or uncertain write/verification failure stops the run; earlier site-user entries remain and are not rolled back. Inspect Actions.csv before retrying. A repeat with the same report should classify successfully registered identities as AlreadyPresent and avoid further setters. NotApplied is a count of planned registrations not verified as completed; after a FailedOrUncertain event it does not prove that the corresponding server-side operation did not happen.

After registration, rerun the normal full profile Check using the explicit copied input:

```powershell
.\Run.ps1 -InputPath '.\Input\UserProfiles.txt'
```

If the data/state are otherwise unchanged, the 51 profiles using enabled assistants should no longer have the Assistant lookup blocker. The single disabled reference remains a separate review with Jen: determine the intended Assistant value rather than silently dropping a person or changing account status. A full profile Apply will still stop if any blockers remain. Confirm the intended/current export and review current changes before approving any profile writes; the copied export used for the first Check was the October 26 snapshot.

The registration helper passed 10 offline checks using synthetic PnP functions only: default Check/WhatIf made zero setter calls, changed disabled/Guest identities blocked all writes, Apply registered only enabled candidates, repeat Apply added nothing, uncertain writes/post-write mismatch stopped, source hash changes blocked, and New-PnPUser was the sole PnP setter. No server connection, sign-in or cloud registration was performed by Codex. The operator retains control of execution.

Primary references: [New-PnPUser](https://pnp.github.io/powershell/cmdlets/New-PnPUser.html), [implementation uses EnsureUser without permission assignments](https://github.com/pnp/powershell/blob/dev/src/Commands/Principals/NewUser.cs), [Get-PnPUser](https://pnp.github.io/powershell/cmdlets/Get-PnPUser.html).
