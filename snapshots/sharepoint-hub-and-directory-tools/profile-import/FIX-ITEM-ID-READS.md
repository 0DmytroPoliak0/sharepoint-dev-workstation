# Correct the blank returned item ID

The operator's targeted read for source row 1807 returned the correct SID and exact content type for audited item 938, but its separate ListItem.Id property displayed blank. The review helper incorrectly treated that blank property as an identity mismatch. The content type itself matched; its typed StringValue and string conversion were both the exact configured ID. No content-type requirement is relaxed.

PnP's single-item -Fields path loads the requested indexer values individually. An indexed ID field and the object's separate Id property must not be assumed to be equally populated. The corrected reads request -Includes Id explicitly and verify a positive numerical ID from the returned ID field or actual typed Id. Missing IDs are rejected; conflicting positive IDs are rejected; the requested ID is never substituted as proof of identity. Real SID, target ID and content-type mismatches still stop the review with distinct messages.

The main importer uses the same returned-ID validation for inventory/planning, single-item reads and creation responses. It rechecks the SID after retrieving an existing item. The field mappings, one-record Assistant policy, exact content-type checks and actual Add/Set-PnPListItem commands are unchanged.

The operator also encountered an unsupported -Connection parameter on Disconnect-PnPOnline. The helper cleanup now clears its own ReturnConnection variable, as PnP documents, rather than disconnecting the user's global session or swallowing a parameter error. The completed registration/diagnostic helpers have the same cleanup correction for future runs.

## Install and retry the focused review

Extract ContactDirectoryImport-Fix-20261118.zip directly into the existing N: ContactDirectoryImport folder and replace the four scripts:

- Review-PulseProfileChanges.ps1
- Import-PulseUserProfiles.ps1
- Test-PulseAssistants.ps1
- Register-PulseAssistants.ps1

The package also contains this guide and checksums. It contains no config, employee export or logs, and does not change cloud data. Keep the current reviewed config and existing reports.

Run only the focused read-only review again:

```powershell
.\Review-PulseProfileChanges.ps1
```

No full 54,344-row Check is needed merely to retry this corrected read. The expected review scope is still 47 profiles / 95 field changes. Open the printed ReviewReport.html after completion and review the actual current/export values before a profile write pilot. If a new guard error appears, report its exact message rather than treating every mismatch as a missing Id.

## Validation

Offline checks passed: 13 focused review checks, 26 planning/audit/exception checks, 10 registration checks, and 20 classification checks. These use synthetic PnP functions/data only. They include a blank typed Id with a valid ID field, correct report links/IDs, rejection of conflicting/missing actual IDs, real SID/type mismatch guards, unchanged plan/action parity, source-bound Assistant preservation, existing write gates, and no unsupported global disconnect calls. The main scripts were not connected to any server or tenant by Codex. Actual profile writes remain untested.

Primary sources: [PnP GetListItem implementation](https://github.com/pnp/powershell/blob/dev/src/Commands/Lists/GetListItem.cs), [Disconnect-PnPOnline and ReturnConnection cleanup](https://pnp.github.io/powershell/cmdlets/Disconnect-PnPOnline.html).
