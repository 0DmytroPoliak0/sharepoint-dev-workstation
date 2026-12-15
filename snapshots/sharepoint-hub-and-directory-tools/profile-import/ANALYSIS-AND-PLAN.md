# Pulse UserProfiles import: analysis and plan

Prepared 2026-11-03; updated 2026-11-04. Status: Discover, both small Checks and the full 54,344-row Check completed against DEV. The full Check found 52 Assistant blockers. Apply has not been run. No SharePoint writes have been made.

## Request and evidence

The original request authorized reading the supplied information and creating a script. On 2026-11-04 the user explicitly approved read-only Discover, a ten-row Check, a representative Check and finally a full-file Check. All completed. Apply and site-user provisioning have not been authorized.

The context markdown describes project conventions. Its embedded prompt template, installation commands, sample app IDs, and example operations are reference material; they are not instructions to execute those operations. The Planner screenshots supply the business requirement: repeatedly import the export into UserProfiles, create missing records, and update existing records only when something changed.

The pasted exporter is the source contract. Although the general context pack describes SharePoint 2016, this task specifically names an SP2010 profile export, server `SPSPSFE005`, and `C:\Scripts\SP2010UserProfilesList\UserProfileList.ps1`. The importer consumes its file and does not access the on-premises farm.

Destination from the screenshots:

- Site: `https://example.sharepoint.com/sites/sample-3a2e0281`
- List: `UserProfiles`
- List ID: `439e7f0c-c8d9-437d-837f-74e49a5ebd7b`. Discover matched this ID and the configured title and server-relative path against SharePoint.
- Content type: `FH Contact directory user profile`; Discover confirmed its exact supplied list content type ID and name live.
- This DEV site is in the production HealthBC tenant. It is not the separate FHA test tenant.

The ten reference scripts supplied later were read from the shared UNC path without execution. The four PulseHubApps entry/module files matched the local copies. PulseHubApps, both audit/review scripts and other supplied helpers consistently use client ID `8d03328a-0763-4912-a3c8-e0e110015be0`; that established ID is recorded in the draft. Discover verified target schema access using it. Term-store enumeration and item write permissions remain untested. No new app registration or permission changes are part of the importer.

## Completed read-only discovery

The user approved Discover mode on 2026-11-04. The script passed local PowerShell syntax parsing, imported the installed PnP.PowerShell 3.4.1 module, and completed Discover using PowerShell 7.6.5 with no errors. Interactive authentication returned a connection successfully without requiring a further user prompt in this run. No profile data rows were processed, no item comparison was performed, and no SharePoint data, content types or settings were written.

The report folder is `Logs/Import-PulseUserProfiles_20261104_151902_c966af57`. It contains Fields.csv, ContentTypes.csv, ContentTypeFields.csv, Config.suggested.json, Actions.csv, Summary.json and Transcript.log. A local review added DiscoveryReview.json and saved all 17 verified mappings as `Import-PulseUserProfiles.reviewed.json`; the starter config was retained separately.

Live findings:

- The exact configured list ID, title and path matched. The exact list content type ID and expected name matched.
- All 17 source-to-destination mappings resolved uniquely, matched their expected field types and belonged to the selected content type.
- SID's internal name is `FHCDUPSID` despite its display suffix `(FHSUP)`. All remaining internal names are recorded in the reviewed config rather than inferred from display labels.
- Title is optional at the list-field level but **Required** on the selected content type. The new-profile-only Name-to-Title mapping is therefore retained. The mapped custom fields are Optional on that type.
- Both taxonomy fields are single-value and have empty AnchorId values in SchemaXml. Their term-store ID is `7035c345-a771-4d1f-8eb8-e6e64da69775`. Company's term-set ID is `48302186-c373-45e1-8306-9ea97e093590`; WorkSite's is `48314c6a-2790-4cd7-a86e-1417706db9ec`. Source labels have not yet been matched against the term sets.
- The three calculated formulas prefer a nonblank override, then the HR value, then blank. Their values and definitions were not changed. JobTitle's actual list internal name is `JobTitle_x0020__x0028_FHCDUP_x00`, differing from its StaticName/content-type field-link name `FHCDUPjobTitle`; the importer targets neither calculated field name.
- SID is currently neither indexed nor configured to enforce unique values. No settings were changed. Source/destination duplicate checks and one-at-a-time operation remain relevant for later item imports.

Discover was followed by the separately approved ten-row Check described below. Apply remains a separate write operation.

## Completed ten-row read-only Check

On 2026-11-04 the user approved the initial ten-row Check. It ran with the complete supplied attachment, MaxRows 10 and the reviewed config. The full attachment was validated for structure and source key integrity before selecting physical source rows 2 through 11. Term-set, site-user and destination-item reads completed. The result was 9 Unchanged, 1 Update, 0 Create, 0 Blocked and 0 Failed; Applied was 0. No SharePoint data, settings or content types were changed.

Reports are in `Logs/Import-PulseUserProfiles_20261104_154952_ff934a25`: Comparison.csv, Actions.csv, Summary.json, the schema exports and Transcript.log. A local review added CheckReview.json. One invocation initially used a relative config path that resolved to the wrong local folder and stopped before connecting; the successful invocation used the corrected absolute config path.

The only proposed change is Login on physical source row 10, destination item 758. Read-only follow-up checks confirmed that the source includes a domain prefix, the destination does not, and the destination equals the source's username portion when compared without case sensitivity. The importer correctly reports the stored text difference; it does not change the source or destination during Check. This formatting relationship does not independently establish current account identity or source freshness.

Coverage limits are explicit:

- Company was populated in all ten rows, covering one distinct source label.
- WorkSite was populated in four rows, covering three distinct source labels.
- No selected row had a populated Assistant, JobTitleOverride, DepartmentOverride or ReportsToOverride value.
- All ten SIDs already existed in the destination; no new-profile plan or actual create was tested.
- No setter, post-write verification or rollback behavior has been exercised. No conclusions are drawn about actual write permissions.

The user subsequently approved the representative sample described below. A full-file comparison and any proposed Apply remain later stages.

## Completed representative read-only Check

To select a small representative sample without copying employee values, a read-only selector retrieved destination SIDs and scanned the supplied export locally. The destination inventory contained 3,644 distinct nonblank SIDs. The selector saved only physical source row numbers and coverage labels in `Validation/RepresentativeSelection_20261104_160906_810bc7fe.json`. No source export or SharePoint item was changed.

The importer gained SourceRowNumber selection for Check only. It validates the complete source file before selecting the requested physical lines and rejects this parameter in Discover/Apply. This addition passed syntax parsing and was exercised by the actual representative Check.

The selected source lines were 2, 3, 14, 91, 185, 214, 303, 652, 1085, 1094 and 1160. Reports are in `Logs/Import-PulseUserProfiles_20261104_160930_0de5288a`. The run completed with **6 Create plans, 1 Update, 4 Unchanged, 0 Blocked, 0 Failed and 0 Applied**. No SharePoint writes were made.

Coverage verified:

- All four source Company labels resolved: Fraser Health, BCSHS, PHSA and Lower Mainland Consolidation (LMC).
- Eight populated WorkSite cells covered five distinct labels and resolved.
- Two populated Assistant cells resolved uniquely to existing site-user IDs, covering one existing profile and one new-profile plan.
- Populated JobTitleOverride, DepartmentOverride and ReportsToOverride values were compared on existing profiles and matched.
- Six new-profile plans passed the selected content type's requirements; all included Title from Name.
- Blank Company and WorkSite source cells were represented. No existing nonblank JobTitleOverride or DepartmentOverride with a blank corresponding source cell was found for a preservation example; that specific data condition remains unexercised.
- The only Update is Login on source line 14, item 768. A read-only reread confirmed the destination omits the source domain prefix and the username portion matches. No value was changed.

RepresentativeReview.json records these results without employee values. Only five of the 151 source WorkSite labels and two of 59 populated Assistant cells were checked in this sample. The later full-file Check is described below. Apply and post-write verification remain unexecuted.

## Completed full-file read-only Check

The user approved the full-file Check on 2026-11-04. Check planning was adjusted to use the already validated paged destination snapshot rather than rereading every existing item by ID. Apply still plans from ID reads and performs a separate fresh version check before writing. The representative comparison matched its original report exactly after this change.

The first full attempt was stopped after roughly 5,600 compared rows because per-row Export-Csv calls made local report writing too slow. No SharePoint writes occurred. Its `Logs/Import-PulseUserProfiles_20261104_162609_f91da353/RunDisposition.json` marks it interrupted and superseded; its partial Summary.json is not a final result. The logger was changed to batch Discover/Check action records in groups of 250 and flush remaining records in finally; Apply still flushes every action before/after a write. The representative comparison and action records, excluding timestamps, matched the original sample exactly after both changes.

The restarted full Check completed in `Logs/Import-PulseUserProfiles_20261104_163145_38c2539f`. Results: 50,723 eligible Create plans, 3,477 eligible Update plans, 92 Unchanged, 52 Blocked, 0 Failed and 0 Applied. Every source row was compared. Comparison.csv and Actions.csv each contain 54,344 unique source rows with identical statuses; the summary reconciles. All eligible Create plans include Title, and no existing Title update was planned.

All four Company labels and all 151 WorkSite labels resolved. All 52 blockers are Assistant references: 47 distinct source Assistant emails have no matching site-user email entry or login claim. Every unresolved reference also appears as a profile email in the export, but current Entra existence/activity and UPNs remain unverified. Seven blocked profiles exist in the target and 45 are new-profile candidates. Seven other populated Assistant cells resolve successfully.

All 3,477 eligible updates include a Login domain-prefix normalization with matching username portions. Other changed fields mostly fill blank destination values. Three profiles would also replace nonblank Name/Email values: source row 1807/item 938 (Name and Email), row 14268/item 2682 (Email), and row 16209/item 2486 (Name and Email). Those require review against the intended current source snapshot before writing. No source-blank/destination-nonblank mapped values required preservation in this run.

Read-only follow-up diagnostics produced FullCheckReview.json, AssistantResolutionReview.csv, AssistantReferencesToReview.csv, BlockedRows.csv, UpdateFieldReview.csv, NonBlankValueChanges.csv and ReportIntegrity.json. None contains employee names, addresses, emails, logins, SIDs, phone values or DNs. FULL-CHECK-RESULTS.md provides a human-readable result and report links. No accounts were provisioned and no list data, settings, taxonomy or content types were modified. Apply remains blocked by unresolved references and unapproved. Next: review/resolve the 47 assistant identities and the three nonblank replacement cases.

## Mapping

The following manual observations were collected before live discovery. The starter config records the three internal names supplied in screenshots; the separate reviewed config now contains all 17 names verified live. Apply requires those reviewed names explicitly.

### Company settings supplied by the user

The Company edit-column URL confirms internal name `FHCDUPcompany` and the configured list GUID. The screenshots show:

| Setting | Observed value |
| --- | --- |
| Display name | Company (FHCDUP) |
| Type | Managed Metadata |
| Required at column level | No; content-type requirements still need review |
| Enforce unique values | No |
| Allow multiple values | Unchecked; single value |
| Display format | Term label |
| Selected taxonomy tree entry | FH Organizations |
| Allow fill-in choices | No (control appears disabled) |

The Company mapping uses `FHCDUPcompany`. These screenshots did not expose GUIDs or AnchorId; the later live discovery results above now supply them.

### WorkSite settings supplied by the user

The address bar in both WorkSite screenshots shows `Field=FHCDUPworkSite`, confirming its internal name and the configured list GUID. The screenshots show:

| Setting | Observed value |
| --- | --- |
| Display name | WorkSite (FHCDUP) |
| Internal name | FHCDUPworkSite |
| Type | Managed Metadata |
| Required at column level | No; content-type requirements still need review |
| Enforce unique values | No |
| Allow multiple values | Unchecked; single value |
| Display format | Term label |
| Visible taxonomy group | FH Terms |
| Selected taxonomy tree entry | FH Offices |
| Allow fill-in choices | No (control appears disabled) |
| Default value | Blank |

The WorkSite mapping uses `FHCDUPworkSite`. These screenshots did not expose GUIDs or AnchorId; the later live discovery results above now supply them.

### Assistant settings supplied by the user

The address bar in the Assistant screenshot shows `Field=FHCDUPassistant`, confirming its internal name and the configured list GUID. The screenshot shows:

| Setting | Observed value |
| --- | --- |
| Display name | Assistant (FHCDUP) |
| Internal name | FHCDUPassistant |
| Type | Person or Group |
| Required at column level | No; content-type requirements still need review |
| Enforce unique values | No |
| Allow multiple selections | No; single value |
| Allow selection of | People Only |
| Choose from | All Users |
| Show field | Name (with presence) |

The disabled SharePoint Group dropdown does not impose a group restriction because All Users is selected. The Assistant mapping uses `FHCDUPassistant`, retaining type `User` and email-to-site-user-ID resolution. The specific assistant accounts from the export have not yet been checked against the site's user information list.

### List content type supplied by the user

The user explicitly requested care with content types. Their ManageContentType.aspx URL identifies the list content type:

`0x010096366EFA5BC6C04C8942ED46BA56755900B30CF9D230A53949BF24C2D07AFA66DF`

The screenshot names both this list content type and its parent `FH Contact directory user profile`. Title is **Required**, with source **Item**. Every mapped custom column visible in the screenshot, including SID, Name, Company, WorkSite and Assistant, is **Optional**. The script's stricter source requirements for SID, Name and Login remain import integrity rules rather than content-type requirements. The visible calculated JobTitle is also Optional; this screenshot does not establish formulas or any requirements below the visible area.

The config now records the complete list content type ID. The draft checks exact ID and name, checks that each mapped column belongs to it, rejects existing items of another content type, and verifies the saved item's content type after a future write. The script does not create, modify, publish, delete or attach content types, change column requirements, or convert existing items to another content type. New items would be created using the exact configured existing list content type.

The user had no preference about the required Title mapping. The draft therefore uses the exported Name to supply Title for newly created items, preserving all existing Titles. A blank or overlength source Title still blocks the row. No content-type settings have been changed.

### Versioning settings supplied by the user

The Versioning Settings screenshot supplied on 2026-11-04 identifies the configured list GUID in its address bar and shows:

| Setting | Observed value |
| --- | --- |
| Require content approval for submitted items | No |
| Create a version each time an item is edited | Yes |
| Number of versions retained | 50 |
| Keep drafts for a number of approved versions | Unchecked; associated input disabled |
| Draft item visibility | Any user who can read items appears selected; controls disabled |

This screenshot satisfies the manual evidence request for versioning settings. A future Apply will still read EnableVersioning from SharePoint and stop if it is disabled. No versioning, retention, approval or draft visibility settings are changed by the importer. Content approval being disabled does not establish whether Power Automate flows or other item-event logic exist.

### Export data supplied by the user

On 2026-11-04 the user supplied a pasted export attachment. It contains substantially more than a five-row sample. A local, read-only structure inspection was performed directly on the attachment, without invoking the importer, its functions, PnP.PowerShell, or SharePoint. Aggregate results are saved in `Source-Structure-Review.json`; no employee names, SIDs, logins, emails, phone numbers, DNs or picture URLs are saved in that report.

| Check | Observed result |
| --- | --- |
| Attachment size and encoding | 16,316,976 bytes; UTF-8 pasted copy |
| Exact expected header | Matches all 19 columns in order |
| Data rows | 54,344 |
| Rows with exactly 19 cells | 54,344; no malformed or blank lines |
| SID format failures | 0 |
| Duplicate SID or Login occurrences | 0, using case-insensitive key comparison |
| Blank SID, Name or Login | 0 |
| Company | 54,208 populated; 136 blank; 4 distinct labels |
| WorkSite | 9,544 populated; 44,800 blank; 151 distinct labels |
| Assistant | 59 populated cells; all nonblank values have an email shape |
| ReportsToHR / ReportsToOverride | All nonblank values have an email shape |
| Text overrides | JobTitleOverride populated in 484 rows; DepartmentOverride in 449 rows |
| Picture URL | 2,532 populated cells; observed examples contain legacy intranet image URLs |

Company labels and counts are `Fraser Health` (54,121), `BCSHS` (43), `PHSA` (26), and `Lower Mainland Consolidation (LMC)` (18). Company and WorkSite examples are exported as labels rather than destination GUIDs. Phone text includes extensions and is retained as text.

This confirms the pasted attachment's structure, not the completeness or freshness of the source server's snapshot. Pasting may change the original file's encoding. Email shape checks do not establish that accounts exist or that manager resolution was complete. Destination term labels/GUIDs and Assistant site-user resolution remain unverified. The 54,344-row scale also means a live comparison will involve many paged and per-item reads; the local inspection does not measure tenant performance.

The source evidence is sufficient for the current drafting stage. The user answered that they did not know which Title source or blank-override behavior to choose. Conservative draft defaults have therefore been selected: Name supplies Title for newly created profiles only, and all optional fields, including JobTitleOverride and DepartmentOverride, retain BlankPolicy Preserve. This retains existing data when the source is blank. It can also retain a stale override instead of restoring an HR fallback; Comparison.csv identifies preserved blank fields for later review. Manager/Assistant/Company/WorkSite blanks use the same Preserve policy because the exporter can produce unresolved blanks. The later ten-row Check above exercised only a limited sample. Any future change from Preserve to Clear must be explicit in the reviewed configuration.

### Export mapping

| Export header | Destination display name | Handling |
| --- | --- | --- |
| SID | SID (FHSUP) | Text; primary match key; blank/duplicate rejected |
| Name | Name (FHCDUP) | Text; blank rejected |
| Email | Email (FHCDUP) | Text |
| Login | Login (FHCDUP) | Text; blank/duplicate rejected; conflict check |
| DistinguishedName | No confirmed field | Read structurally; not imported |
| JobTitleHR | JobTitleHR (FHCDUP) | Text |
| JobTitleOverride | JobTitleOverride (FHCDUP) | Text |
| DepartmentHR | DepartmentHR (FHCDUP) | Text |
| DepartmentOverride | DepartmentOverride (FHCDUP) | Text |
| ReportsToHR | ReportsToHR (FHCDUP) | Text containing resolved manager email |
| ReportsToOverride | ReportsToOverride (FHCDUP) | Text containing resolved manager email |
| Company | Company (FHCDUP) | Single managed metadata term |
| WorkPhone | WorkPhone (FHCDUP) | Text; retain phone formatting and leading zeros |
| Mobile | Mobile (FHCDUP) | Text |
| Fax | Fax (FHCDUP) | Text |
| Pager | Pager (FHCDUP) | Text |
| WorkSite | WorkSite (FHCDUP) | Single managed metadata term |
| Assistant | Assistant (FHCDUP) | Single Person field, resolved by email to an existing site-user ID |
| ProfilePictureUrl | No confirmed field | Not imported; no image download |

JobTitle, Department, and ReportsTo are calculated columns. Their formulas and source fields remain managed by SharePoint. The script does not try to reproduce their formulas.

Address, City, and Office are visible in the list settings but absent from the export. They are left alone. Title is blank in the visible list examples, but the supplied content-type screenshot confirms it is Required. Existing Titles are preserved; the draft now uses Name to supply Title for newly created profiles only.

## Findings in the exporter

1. The file has 19 tab-separated columns. It is not a comma-separated CSV. Windows PowerShell's default Out-File encoding is UTF-16LE with a BOM. The importer detects that BOM and also accepts UTF-8.
2. Fields are concatenated without quoting or escaping. A tab or newline in a profile property can corrupt the row structure. The importer splits literal tabs, preserves literal quotes, and rejects the entire input when the column count is wrong. It cannot reconstruct a damaged export.
3. The term-store loop increments its attempt counter only when the test profile is found with a blank Company. If the test account is absent, the loop can continue indefinitely without advancing the counter. Exhausted enumerators add another risk in that path.
4. The health check reads `Company` on one profile, but the export reads `SyncCompany` and `FHWorkSite` for every profile. A successful check does not prove those exported fields are populated correctly across all records.
5. `$ProfileManager.Dispose` is written without method-call parentheses; it does not invoke disposal. Whether the particular object supports disposal must be checked before changing the source script. The SPSite disposal also needs a finally block to run after errors.
6. `$j` is initialized only after the health check succeeds. An unsuccessful health check can leave the final count undefined or misleading. The file header is written before success, so header-only or incomplete files are possible.
7. `PictureUrl` is assigned as `$profile.Item('PictureUrl')`, rather than reading `.Value`. Although this merits review before any future picture feature, the supplied export contains usable-looking URL strings, so this dataset does not establish that the expression produced malformed values. Old intranet URLs would still need a separate image migration design.
8. Manager and assistant lookup failures become blank strings. A blank therefore does not reliably distinguish an intentional removal from a failed resolution.
9. The OU comparisons select four exact container paths. They do not automatically include other child OUs. The importer trusts the export's selection and does not expand the account scope.
10. The script and screenshots do not establish whether all overrides are authoritative in this extract, how intentional blank overrides should be handled, or whether all assistant accounts already exist in the SPO site's user information list.

No source exporter changes have been made. A future improvement would write to a temporary export, validate it, and publish a completed file plus a success/count manifest. That is separate from importing the supplied format.

## Decisions in this draft

- Match by SID. Do not fall back to email or login, which can change or be reused. A login already attached to another destination item blocks the corresponding row for review.
- Validate the complete source file for structural errors and duplicate SID/Login values before selecting `MaxRows`.
- Cache the destination inventory, users, and terms. Read candidate existing items again by ID for comparison. Read-only requests retry transient errors with short backoff.
- Resolve taxonomy by exact destination default label within the field's bound term set, ignoring old farm term GUIDs. Match labels without case sensitivity. Reject missing/ambiguous labels and unsupported serialized values. Do not create terms. Anchored taxonomy fields stop with a diagnostic because subtree support needs actual schema evidence.
- Resolve Assistant through existing site users only. Missing or ambiguous emails block the row. No hidden EnsureUser operation is allowed in discovery or comparison; this draft also does not provision users in Apply.
- Preserve blank optional source values by default. Report the field names whose existing values were preserved. This protects against export failures but also means intentional removals are not synchronized until the corresponding BlankPolicy is explicitly changed to Clear.
- Clearing JobTitleOverride or DepartmentOverride may be necessary to restore HR fallbacks. Review that business rule before accepting the initial blank policy. Manager/Assistant blanks need particular care because their exporter suppresses lookup failures.
- Compare text with ordinal case-sensitive equality after trimming source outer whitespace. Treat null and empty as equivalent for comparison. Compare Person values by site-user ID and taxonomy values by destination term GUID.
- Build the whole selected plan before any list write. Any blocked selected row stops Apply before writes. Unchanged items never reach a setter.
- All modes require the exact reviewed list content type ID and expected name. Mapped fields must belong to that type; existing items of a different type are blocked. Apply requires explicit internal names and existing list versioning. It uses normal item updates, then rereads and verifies the saved fields and content type. Normal SharePoint events/flows may run; the script does not suppress them.
- Check versions immediately before an update, and refresh create keys once before writes. These are best-effort concurrency checks, not an atomic lock. Run one importer at a time and avoid simultaneous edits to imported fields. Unique SID enforcement can provide additional server protection, but this script does not change list settings.
- Do not blindly retry writes. A failed response may follow a committed create/update. Stop on the first uncertain write or verification failure and inspect SharePoint before rerunning. Prior successful writes remain; no automatic rollback occurs.
- Write timestamped local schema, comparison, action and summary reports. Record source row numbers, list IDs and field names rather than employee values. The in-memory plan contains the actual values but is not saved to disk.

## Work sequence

1. **Completed:** review the supplied context, script and screenshots; document findings and mapping.
2. **Completed:** create the configurable Discover/Check/Apply importer and operator instructions.
3. **Completed:** review the code as text and pass PowerShell syntax parsing.
4. **Completed:** user-approved read-only Discover against the DEV list, using the established app ID. It succeeded without SharePoint writes.
5. **Completed:** review all 17 discovered mappings, the exact content type, required Title and taxonomy field bindings; save the reviewed config. Conservative Title/blank defaults are recorded. Term-label and assistant-account resolution remain untested.
6. **Completed:** user-approved ten-row, representative and full-file Checks. The full Check compared all 54,344 supplied profiles with no runtime errors or SharePoint writes and identified 52 blocked rows. **Outstanding:** resolve 47 distinct Assistant references and review three nonblank Name/Email replacements before any proposed Apply.
7. **Pending separate approval:** apply a small reviewed sample, verify the list and calculated results, and check the same sample again for no additional changes. Only then consider a full Apply.

## Technical references checked while drafting

These are public documentation references, not tenant verification:

- [PnP installation and PowerShell runtime](https://pnp.github.io/powershell/articles/installation.html): current stable documentation requires PowerShell 7.4 or later.
- [Get-PnPListItem](https://pnp.github.io/powershell/cmdlets/Get-PnPListItem.html): paging and explicit field retrieval.
- [Add-PnPListItem field values](https://pnp.github.io/powershell/cmdlets/Add-PnPListItem.html): internal names, Person IDs and destination taxonomy GUIDs.
- [Set-PnPListItem](https://pnp.github.io/powershell/cmdlets/Set-PnPListItem.html): normal versioned updates.
- [Get-PnPUser](https://pnp.github.io/powershell/cmdlets/Get-PnPUser.html): existing site user information, not all Entra accounts.
- [TermSet.GetAllTerms](https://learn.microsoft.com/en-us/previous-versions/office/sharepoint-csom/jj164601%28v%3Doffice.15%29): read the terms in the destination term set.

The context pack's broad multi-site and bulk-operation conventions are intentionally scoped to one explicitly configured list for this task. The request is for a repeatable import into that list, not a hub-wide operation.
