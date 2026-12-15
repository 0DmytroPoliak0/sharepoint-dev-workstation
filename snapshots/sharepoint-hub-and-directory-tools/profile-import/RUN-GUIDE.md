# One-command UserProfiles import

**Current workflow:** SPAPPDRV001 cannot reach the old server's export share. Use the copied snapshot explicitly: `-InputPath '.\Input\UserProfiles.txt'`. For the current 100-record pilot and the repeated-confirmation fix, follow [FIX-CONFIRMATION-PROMPTS.md](FIX-CONFIRMATION-PROMPTS.md). Automatic selection below requires a reachable source folder.

## What to tell Jen

"The importer reads the newest existing profile export from the old server automatically. It matches people by SID, creates missing profiles, updates changed fields and skips unchanged records. We can run it repeatedly without copying files or creating duplicate profiles."

The old SP2010 script produces the source data. This importer uses its newest export; it does not run that old script or generate a fresh export. The old export must finish before the import starts. Whether the exporter already runs on a schedule has not been established.

## One-time update

Extract **ContactDirectoryImport-AutomaticSource.zip** into the existing ContactDirectoryImport folder on N:, replacing the package files. This update includes the launcher and reviewed config; both must be replaced. No employee data is included.

The reviewed config now contains:

```json
"SourceDirectory": "\\\\SPSPSFE005\\c$\\Scripts\\SP2010UserProfilesList",
"MaxExportAgeHours": 24
```

That source path comes from the supplied server/path information. Access could not be verified from Codex's Windows session: the folder read failed. Test it from the Windows account and machine that will run the importer. The c$ share requires appropriate Windows access; do not change permissions or supply credentials in the script. If a normal team-readable export share exists, its confirmed path can be configured instead.

The Input folder is now optional. No copying or renaming of exports is needed for the normal workflow. A source error stops the run; it never silently falls back to an old Input file.

## Normal commands

Open PowerShell 7.4 or later, with compatible PnP.PowerShell 3.2.0 or later installed. In the N: ContactDirectoryImport folder:

```powershell
# Find the newest export and check only. No SharePoint writes.
.\Run.ps1
```

When writes are ready, the same command with Apply checks and imports in one run:

```powershell
# Initial write pilot: first 100 records, with one batch confirmation in the fixed scripts.
.\Run.ps1 -Apply -MaxRows 100 -Confirm

# Check those records after inspecting their saved values/version history.
.\Run.ps1 -MaxRows 100

# Full import only after blockers/review and pilot verification.
.\Run.ps1 -Apply
```

There is no required separate Check before every future Apply. Apply rebuilds its own comparison, validates all selected rows, then writes if none are blocked. To preview Apply without writing, use `.\Run.ps1 -Apply -WhatIf`.

## Automatic source selection

The launcher finds timestamped files named UserProfiles_yyyy-MM-dd-HH-mm-ss.txt in SourceDirectory. It chooses the newest by UTC modification time, ignores TEST/unrelated files, and prints the chosen filename and modification time. It does not rename, copy or modify the source export. Relative package paths still resolve beside the launcher, independently of the current folder.

If the newest file was modified in the last two minutes, the run stops to allow the exporter to finish. This settling check does not prove that an interrupted export is complete. The importer also validates the entire source structure, nonempty data and duplicate keys before selecting a sample or connecting to SharePoint. An empty, malformed or ambiguous newest export stops the run; an older export is not substituted.

Automatic Apply refuses an export older than MaxExportAgeHours (24 by default), based on file modification time. Check/WhatIf can still inspect it with a warning. Agree the intended freshness requirement and upstream export schedule with Jen before unattended operation. The script does not create or change scheduled tasks.

For an intentionally selected historical snapshot, the existing explicit override remains available:

```powershell
.\Run.ps1 -InputPath 'C:\Exports\UserProfiles_2026-10-26-16-17-53.txt'
```

An explicit InputPath bypasses automatic source selection and its age/settling checks; the importer's full validation and write protections still apply. Relative explicit paths resolve beside Run.ps1. This override is optional, not a required manual step.

## What the import changes

Profiles match by SID. New profiles get the required Title from Name; existing Titles are preserved. Only different mapped values are written. Blank optional source values preserve existing values, including overrides. Nonblank source overrides can update destination overrides. Company and WorkSite must resolve to existing destination terms; Assistant must resolve to an existing site user.

The importer uses the exact reviewed list content type without changing its definition or converting existing items. Calculated-column formulas remain in SharePoint. No profiles are deleted, AD changed, pictures imported, terms created or users provisioned. Saved items are reread and verified. Results go to unique folders under Logs.

On a write or verification failure, the importer stops. Earlier successful writes remain; there is no automatic rollback. Normal SharePoint versions/events/flows can occur. Run only one importer at a time and avoid overlapping the old export with the new import.

## Current readiness

The figures below describe the earlier November 4 snapshot comparison. The latest full Check on November 18 planned 9,007 creates, 45,329 updates, 8 unchanged and zero blocked records, with one Assistant value preserved by the reviewed exception. The current 100-record pilot planned 1 create, 93 updates and 6 unchanged, with zero existing-value replacements/clears. The full run remains pending review of 47 profiles with existing-value replacements. Site-user registration completed for 46 Assistant references; profile-import completion has not yet been verified. See the confirmation-fix guide above for current pilot commands.

The supplied 54,344-row snapshot's full Check on 2026-11-04 produced 50,723 Create plans, 3,477 Update plans, 92 Unchanged and 52 Blocked; zero applied. The 52 blockers involve 47 Assistant references missing from this site's user list. Full Apply with those blockers stops before profile writes. Three existing profiles also need review before replacing nonblank Name/Email values: source rows 1807 (item 938, Name/Email), 14268 (item 2682, Email), and 16209 (item 2486, Name/Email).

The first 100 records in that snapshot had 9 Create plans, 9 Update plans and 82 Unchanged, without blockers. They contained no populated Assistant values; a separate small Assistant write pilot is also needed. A different/newer automatically selected export can produce different results, so inspect its Check before the first write.

The automatic-source launcher passed 19 local simulated-importer checks, including relocation, file selection, stale/recent/unavailable sources, and Apply/WhatIf/Confirm forwarding. The core importer was unchanged. No real importer run or SharePoint write was performed during this update; real source-share access, fresh source generation and write permissions remain unverified. The N: package has not been modified by Codex.
