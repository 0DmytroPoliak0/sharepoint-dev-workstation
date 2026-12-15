# Repeated confirmation prompts

The previous scripts allowed `-Confirm` to affect internal commands, including logging and property reads. Answering A applies to an individual command's confirmation context; another internal command could ask again.

## Finish the reviewed 100-record pilot with the existing files

Stop the prompting run with Ctrl+C. In the same PowerShell window and ContactDirectoryImport folder, run:

```powershell
.\Run.ps1 -InputPath '.\Input\UserProfiles.txt' -MaxRows 100 -Apply -Confirm:$false
```

This explicitly authorizes the first 100 source records without action-confirmation prompts. It still performs source/schema checks, rebuilds the comparison, checks for blockers, and verifies saved profiles. Microsoft sign-in may still be required. No package replacement is needed for this command.

The last successful pilot Check planned 1 create, 93 updates and 6 unchanged records, with no existing-value replacements or clears. A fresh comparison may differ if another run or person changed the list. If writes fail, earlier successful writes remain; restarting rebuilds the plan from the current destination.

After Apply finishes, verify the same scope:

```powershell
.\Run.ps1 -InputPath '.\Input\UserProfiles.txt' -MaxRows 100
```

With no intervening changes, this should report 100 unchanged, zero creates, zero updates, zero blocked and zero failed. Keep the full import pending review of the 47 profiles with existing-value replacements.

## Fixed scripts for future runs

The updated `Run.ps1` and `Import-PulseUserProfiles.ps1` keep internal commands quiet. With `-Apply -Confirm`, the importer asks once after preflight, showing the destination, selected-record count and planned creates/updates. Yes approves that entire selected batch. No declines all profile writes. `-Confirm:$false` skips that one approval; `-WhatIf` remains read-only.

Only these two scripts need replacing to install this fix. Preserve the existing reviewed JSON, Input files and Logs, including the diagnostic report used by the Assistant exception. This update does not execute the importer or modify the shared N: folder.

## Local verification

Ten full-entry cases passed with a synthetic PowerShell host and mocked PnP commands: Check, WhatIf, batch acceptance/decline, explicit confirmation suppression, launcher forwarding, and the previous distributed scripts with `-Confirm:$false`. No Microsoft 365 connection was made. The 26 update-audit/exception checks and 19 launcher checks also passed.
