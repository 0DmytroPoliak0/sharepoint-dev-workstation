# Start here: review before running

For the automatic source setup and short commands, use [RUN-GUIDE.md](RUN-GUIDE.md). The updated Run.ps1 finds the newest timestamped export in SourceDirectory from the reviewed config: no parameters means Check; -Apply means check then import in one run. Replace the package files using ContactDirectoryImport-AutomaticSource.zip once; routine export copying/renaming is no longer required. Source-share access and the upstream export schedule still need verification. Earlier staged commands below remain available for explicitly selected snapshots.

**Discover, sample Checks and the full 54,344-row Check were approved and completed on 2026-11-04. Apply has not been approved or executed.** No SharePoint writes were made. The full Check found 52 Assistant blockers; read [FULL-CHECK-RESULTS.md](FULL-CHECK-RESULTS.md) before any further stage. Commands for later stages remain operator instructions, not steps already completed.

The successful discovery reports are in `Logs/Import-PulseUserProfiles_20261104_151902_c966af57`. All 17 field mappings have been checked locally and saved as `Import-PulseUserProfiles.reviewed.json`. The starter config is retained separately. No additional schema discovery run is necessary unless the target schema or configuration changes.

The initial Check reports are in `Logs/Import-PulseUserProfiles_20261104_154952_ff934a25`. The Login difference is a missing domain prefix in the destination; the username portion matches the source. That sample covered one Company label and three WorkSite labels but no populated Assistant, populated overrides or new-profile cases. CheckReview.json records that initial coverage. It does not verify all 54,344 profiles or write behavior.

The representative sample is complete. Its reports are in `Logs/Import-PulseUserProfiles_20261104_160930_0de5288a`: 6 Create plans, 1 proposed Login update and 4 Unchanged, with 0 Blocked/Failed/Applied. All four Company labels, five WorkSite labels, populated Assistant values, populated overrides and new-profile planning were covered. The selection manifest in Validation records eleven original source row numbers, not copies of employee data. SourceRowNumber is available only in Check mode.

The final full Check reports are in `Logs/Import-PulseUserProfiles_20261104_163145_38c2539f`: 50,723 eligible Create plans, 3,477 eligible Update plans, 92 Unchanged and 52 Blocked, with 0 Applied/Failed. The 52 blocked profiles refer to 47 distinct Assistant references missing from the site's user list. Review those references and the three nonblank Name/Email replacement cases before planning any write. The older `162609_f91da353` run was stopped for a local logging improvement and is marked interrupted; its partial summary is not a final result.

1. Read `ANALYSIS-AND-PLAN.md`. Confirm the target DEV list, SID matching, optional blank policies, Title behavior and omitted fields.
2. The config uses the existing client ID from the supplied HealthBC scripts. Read access has been verified by Discover and Checks; write access remains untested. Choose the intended completed export file explicitly for any future Check/Apply run. InputPath remains unfilled to avoid silently selecting an old snapshot.
3. When authorized, discover the schema. This signs in and reads SharePoint, writes local reports, and makes no list changes:

```powershell
# Run in PowerShell 7.4+ from the ContactDirectoryImport folder.
$approvedClientId = 'ec318d33-5d9e-5cc5-931d-0962596087e7'
.\Import-PulseUserProfiles.ps1 -Mode Discover -ClientId $approvedClientId
```

4. Review the generated `Fields.csv`, `ContentTypes.csv`, `ContentTypeFields.csv` and `Config.suggested.json`. Confirm the GUID/path match the intended list and the complete ContentTypeId matches the reviewed list content type. Save a reviewed config, for example `Import-PulseUserProfiles.reviewed.json`, beside the script. Do not automatically replace the starter config. The draft supplies the required Title from Name for new profiles only and preserves existing Titles. Optional blanks preserve current values; review those reported fields before any Apply. No content-type settings need to be changed.
5. When authorized, check ten rows. Substitute the real completed export path. Check is read-only in SharePoint; it writes local reports:

```powershell
$reviewedConfig = '.\Import-PulseUserProfiles.reviewed.json'
$exportPath = 'C:\Exports\UserProfiles_yyyy-MM-dd-HH-mm-ss.txt'
.\Import-PulseUserProfiles.ps1 -Mode Check -ConfigPath $reviewedConfig `
    -InputPath $exportPath -ClientId $approvedClientId -MaxRows 10
```

6. Review `Comparison.csv`, especially Blocked and PreservedBlankFields. Confirm expected changes manually against a few existing records. Include examples with overrides, no overrides, Assistant, taxonomy, empty optional fields, and a new SID. The first ten rows may not cover all of those cases; prepare a reviewed sample file with the original header if necessary. Then Check the full file by omitting MaxRows.
7. If the user explicitly requests a WhatIf check of the Apply configuration, this also makes no list writes:

```powershell
.\Import-PulseUserProfiles.ps1 -Mode Apply -WhatIf -ConfigPath $reviewedConfig `
    -InputPath $exportPath -ClientId $approvedClientId -MaxRows 10
```

This checks the mappings and comparison using Apply's internal-name requirement. It does not prove write permissions, write-only requirements, event/flow behavior, server-side validation or post-write verification. In particular the versioning gate is enforced only during an actual Apply.

8. **Only after separate approval for writes**, and with list versioning already enabled, apply the reviewed sample. Avoid simultaneous imports or manual edits to imported fields:

```powershell
# WRITES TO THE CONFIGURED SHAREPOINT LIST.
.\Import-PulseUserProfiles.ps1 -Mode Apply -Confirm -ConfigPath $reviewedConfig `
    -InputPath $exportPath -ClientId $approvedClientId -MaxRows 10
```

9. Inspect the created/updated values and version history, check taxonomy and Assistant rendering, and verify calculated JobTitle/Department/ReportsTo results. Run Check again with exactly the same sample and configuration: those records should now be Unchanged, apart from separately reported preserved blanks. An unchanged rerun should not create versions or change Modified.
10. A full Apply remains a separate decision after sample validation. If any write is uncertain or verification fails, stop, inspect SharePoint and the source row, and resolve the cause before rerunning. The script does not roll back prior successful changes.

Discovery, both small Checks and the full-file Check are complete. Next: review and resolve the Assistant references and the three Name/Email changes. Any user provisioning or Apply remains a separate, unapproved write stage.
