# Pulse UserProfiles importer

Latest operator Check on 2026-11-18: **9,007 Create plans, 45,328 Update plans, 8 Unchanged and 1 Assistant blocker; no profile Apply performed.** The operator separately registered/verified 46 existing enabled identities in the DEV site's user list. The current draft adds a replacement audit and proposes preserving Assistant only for source row 8402 / existing item 32514, bound to the reviewed source/diagnostic. Start with [UPDATE-AUDIT-AND-EXCEPTION.md](UPDATE-AUDIT-AND-EXCEPTION.md). Earlier findings remain in [FULL-CHECK-RESULTS.md](FULL-CHECK-RESULTS.md), [START-HERE.md](START-HERE.md) and [ANALYSIS-AND-PLAN.md](ANALYSIS-AND-PLAN.md).

## Files

- `Review-PulseProfileChanges.ps1`: focused read-only HTML report of current versus exported values for the 47 profiles with existing-value changes; see EXISTING-VALUE-REVIEW.md. Queries only the affected items and contains no cloud setters.
- `Run.ps1`: automatic-source launcher. Default Check; -Apply checks and imports in one run. Finds the newest timestamped export in the reviewed config's SourceDirectory; no routine copying or renaming. See RUN-GUIDE.md for source access, freshness and pilot instructions.
- `ContactDirectoryImport-AutomaticSource.zip`: updated package for the existing N: folder. Replaces the earlier manual-input portable package. Contains no employee data or prior logs.
- `Import-PulseUserProfiles.ps1`: one-list Discover, Check and Apply operations.
- `Import-PulseUserProfiles.config.json`: destination and field mappings; confirmed internal names are recorded as supplied, and unconfirmed names remain blank. It uses the client ID found consistently in the supplied HealthBC reference scripts.
- `Import-PulseUserProfiles.reviewed.json`: locally reviewed output from the successful DEV discovery, with all 17 internal names filled. This config was used for the successful ten-row Check.
- `ANALYSIS-AND-PLAN.md`: source findings, complete mapping, decisions and pending stages.
- `START-HERE.md`: staged instructions for a future approved run.
- `Source-Structure-Review.json`: aggregate results from read-only inspection of the supplied 54,344-row attachment; this is not an importer test or tenant dry run.
- `FULL-CHECK-RESULTS.md`: full-file comparison findings, blockers, review items and links to final reports.

## Prerequisites

Use PowerShell 7.4 or later with an approved installed PnP.PowerShell version of at least 3.2.0; the selected module's own requirements also apply. The script does not install anything. Do not run the SPO importer inside the SP2010 server's legacy Windows PowerShell session.

Interactive sign-in uses the existing HealthBC client ID `8d03328a-0763-4912-a3c8-e0e110015be0`, found consistently in the supplied shared reference scripts. DEV schema reads, term enumeration and site-user resolution were exercised in Discover and Checks; the full Check found 52 Assistant blockers. Item write permissions remain untested. The importer does not register an app or modify permissions. Authentication uses `-Interactive -ReturnConnection`, and PnP operations use the explicit connection.

The source must be a completed 19-column legacy export with the exact header. BOM-marked UTF-16LE and UTF-8 are supported; BOM-less input must be UTF-8. Copy the finished file to the package's Input folder or another approved location without opening/saving it through Excel. This importer reads the whole file; it does not modify it.

The default destination is a DEV site **inside the HealthBC production tenant**. Check its site URL, list GUID, title and path before future execution. Use a separate reviewed config if testing against a different list. The script accepts only HealthBC and FHA test tenant HTTPS site roots.

## Configuration

| Setting | Meaning |
| --- | --- |
| SiteUrl / ListId | Exact target. No list is created automatically. |
| ExpectedListTitle / ExpectedListPath | Both must match the target list. |
| ClientId | Approved app GUID; may instead be supplied as a parameter. |
| ContentTypeId / ContentTypeName | Exact reviewed list content type ID and expected name. Both must match; mapped columns must belong to this type. New items use this existing type, and existing items are never converted. |
| InputPath | Optional default; the parameter overrides it. |
| SourceDirectory / MaxExportAgeHours | Run.ps1 only: newest timestamped export folder and automatic Apply's freshness limit (24 hours). Source access must work for the running Windows account. The launcher does not run the old exporter or create scheduled tasks. |
| OutputDirectory | Local report root. Relative paths resolve beside the script. |
| TitleSourceColumn | Defaults to Name; optionally Login or SID. Supplies Title on newly created profiles only; every existing Title is preserved. |
| FieldMappings | Source header, expected display name, actual internal name, expected type, blank policy. |

Discover and Check can resolve an unfilled InternalName through one exact display-name match and validate the field type. Apply requires all configured InternalName values to be filled explicitly. Display names and types must still match. Calculated and protected system fields cannot be mapped.

BlankPolicy values:

- `Reject`: blank is an error. Required for SID, Name and Login.
- `Preserve`: blank source leaves the current value alone. This is the default for all optional fields.
- `Clear`: blank source clears the mapped value; required destination fields cannot be cleared.

Review override fields in particular: preserving an old override can keep a calculated column from falling back to HR. Set Clear only when a blank is known to mean an intentional removal. New records also need explicit values for required list/content-type fields; the importer does not assume defaults will fill them.

The supplied content-type screenshot confirms **Title is required**. The draft uses Name to populate it for newly created profiles and preserves all existing Titles. Since the user had no preference about blank overrides, optional fields retain BlankPolicy Preserve. That conservative policy retains existing values, including possible stale overrides, and identifies preserved blanks in Comparison.csv for review. The importer reads content-type definitions and requirements without changing them, and verifies the exact content type after a future item write.

## Modes and parameters

| Parameter | Behavior |
| --- | --- |
| `-Mode Discover` | Read list schema; write local fields/content type reports and a suggested config. No input file required. |
| `-Mode Check` | Default. Read source and SPO; report Create, Update, Unchanged or Blocked. No SPO writes. |
| `-Mode Apply` | Rebuild a current comparison and apply eligible changes only after all selected rows pass preflight. |
| `-WhatIf` | Even with Apply, branch to comparison only. Authentication and reads still happen, and local reports are still written. |
| `-Confirm` | In Apply, ask through ShouldProcess for each planned create/update. |
| `-MaxRows 10` | Process the first ten data rows, after validating the full file structure and duplicate keys. Default: all rows. |
| `-SourceRowNumber 185,214,1094` | Check only: select original physical source lines; the header is line 1. Validate the entire file before selection. MaxRows, if supplied, limits the selected rows afterward. Unsupported in Discover/Apply. |
| `-ConfigPath` | Config file; relative paths resolve beside the script. |
| `-InputPath` | Export file; relative paths resolve beside the script. |
| `-ClientId` | Approved app GUID, overriding config. |

Apply rebuilds its own plan; it does not replay an earlier Check report. A change between the two runs can change the plan. Use a stable export and review a new Check whenever the config or destination changes materially.

## Reports and troubleshooting

Each future run creates a unique folder under `Logs/Import-PulseUserProfiles_yyyyMMdd_HHmmss_<suffix>` containing:

- `Transcript.log`, `Actions.csv`, `Summary.json`.
- `Fields.csv`, `ContentTypes.csv`, `ContentTypeFields.csv` when schema discovery reaches those stages.
- `Config.suggested.json` in a successful Discover run.
- `Comparison.csv` after a completed comparison: physical source row, target item ID, status, changed field names, preserved blank field names, and issue codes.

Routine reports exclude employee values. Use the source file's physical row number to investigate an issue; its header is line 1. Protect the export and reports using the team's normal access controls. Source contents remain in memory during a run. Raw service exception messages are suppressed because they can contain personal data. Discover/Check action records are written locally in batches of 250 and flushed in finally. Apply flushes every action, including WriteAttempt before the setter.

Check uses one paged destination snapshot after verifying that all requested fields are present. It fails closed if a field is omitted. Apply retains per-item ID reads for planning and fresh version checks before writing; it does not replay a Check report.

Common report issues:

| Issue | Action before Apply |
| --- | --- |
| `Company:TermNotFound` / `WorkSite:TermNotFound` | Compare the source label with the destination field's bound term set. Default labels only are supported. |
| `TermAmbiguous` | Review the duplicate label. Do not pick the first term; an explicit GUID mapping extension may be needed. |
| `UnsupportedTaxonomySerialization` | Review the actual export format; this draft supports single labels and common single-term serialization only. |
| `Assistant:AssistantNotInSiteOrAmbiguous` | Review the source email and site-user entry. This script does not provision site users or search all Entra users. |
| `RequiredForCreate:<field>` | Supply a reviewed mapping/value, or configure TitleSourceColumn if Title is required. |
| `LoginBelongsToAnotherItem` | Investigate SID/login reassignment or existing duplicates. No email/login fallback merges are performed. |
| `UnexpectedContentType` | Review the matched item's content type. Existing items are not converted automatically. |
| `TextTooLong` | Correct the export or mapping. Values are never silently truncated. |

A global input or duplicate-SID failure stops the run. A blocked selected row prevents every Apply write. A write or verification failure stops immediately; previous successful writes remain. `FailedOrUncertain` means inspect the item and version history before any retry. An unsuccessful create response may have created an item even if no ID was returned.

List versioning must already be enabled for Apply. The script does not enable it. A normal update may trigger SharePoint events or flows. Use one importer at a time and avoid concurrent edits to imported fields: rereads/version checks are best effort, not transactional locking. Unique SID enforcement, if already configured, adds server protection.

## Deliberate scope limits

No deletes or deactivations for absent source accounts; no AD updates; no source exporter execution or changes; no downloads/uploads of profile pictures; no term creation or site-user provisioning; no writes to calculated fields, DN, Address, City or Office. Anchored or multi-value taxonomy fields require a reviewed extension based on actual schema. Term synonyms/localized labels are not inferred.

The importer passed PowerShell syntax parsing and completed Discover on 2026-11-04 using PowerShell 7.6.5 and PnP.PowerShell 3.4.1. Discover matched the exact DEV list and content type, validated all 17 mappings and exported local reports without SharePoint writes. Reports are under `Logs/Import-PulseUserProfiles_20261104_151902_c966af57`; `DiscoveryReview.json` records the reviewed taxonomy bindings and calculated formulas.

A subsequent user-approved ten-row Check succeeded with 9 Unchanged, 1 Update, 0 Create, 0 Blocked and 0 Failed. No changes were applied. Reports are under `Logs/Import-PulseUserProfiles_20261104_154952_ff934a25`; `Comparison.csv` identifies source row 10, item 758, field Login. A read-only follow-up confirmed that the stored Login omits the domain prefix present in the source, while the username portion matches. The sample resolved one Company label and three WorkSite labels. It contained no populated Assistant values, populated override values or new-profile cases; the later representative sample below expanded that coverage. `CheckReview.json` records the initial coverage and Login classification without employee values. Full-file Check and Apply remain later stages.

The later approved representative Check selected eleven original rows without copying employee data into a sample file. It completed with 6 Create plans, 1 Update, 4 Unchanged, 0 Blocked/Failed and 0 Applied. All four source Company labels and five WorkSite labels resolved, as did two populated Assistant cells (one existing profile, one new profile). Populated JobTitleOverride, DepartmentOverride and ReportsToOverride were checked. Every Create plan included Title. The one Update is another stored Login missing the source domain prefix; its username portion matches. Reports and RepresentativeReview.json are under `Logs/Import-PulseUserProfiles_20261104_160930_0de5288a`. The row-number/coverage selection manifest is `Validation/RepresentativeSelection_20261104_160906_810bc7fe.json` and contains no employee values. No actual create, update or post-write verification has been tested.

The approved full Check completed for all 54,344 supplied profiles. Final reports are under `Logs/Import-PulseUserProfiles_20261104_163145_38c2539f`. All 52 blocked profiles reference Assistant emails missing from this site's user list, involving 47 distinct assistants; broader directory account existence remains unverified. All four Company labels and 151 WorkSite labels resolved. Three eligible updates would replace nonblank Name/Email values and need review. See FULL-CHECK-RESULTS.md. The snapshot/logging performance changes were rechecked against the representative comparison and action records with identical results. Full comparison, action and summary record counts reconcile. Apply remains blocked by unresolved references and is untested.

The supplied data attachment separately passed local structural inspection: all 54,344 rows have 19 columns, with no duplicate SID/Login keys or blank SID/Name/Login values. This does not establish source snapshot completeness or destination data correctness.
