# Full UserProfiles read-only Check

Completed 2026-11-04 against the configured DEV list using the supplied 54,344-row attachment and the reviewed config. **No SharePoint data, settings, users, terms or content types were changed. Apply has not been run.**

| Result | Profiles |
| --- | ---: |
| Eligible Create plans | 50,723 |
| Eligible Update plans | 3,477 |
| Unchanged | 92 |
| Blocked | 52 |
| Total compared | 54,344 |
| Applied | 0 |
| Runtime failures | 0 |

The Check completed successfully as a read-only comparison, but the dataset is **not ready for a full Apply**: the importer blocks writes while unresolved rows remain.

## Assistant references to resolve

All 52 blocked rows have the same issue: the exported Assistant email has no matching entry in this site's User Information List. These rows refer to **47 distinct assistants**. Seven blocked profiles already exist in the destination and 45 would otherwise be new-profile candidates.

All 47 assistant references also appear as profile emails in the source export. That does not prove that the accounts are active in Entra or identify their current UPNs. No matching site-user login claims were found either. This was not an ambiguous-email case: the site email match count was zero for every blocked row.

Of the 59 populated Assistant cells in the source, seven resolved and 52 did not. The script did not provision users, substitute a different person, clear an Assistant field, or skip the blocker.

- [Blocked profiles](Logs/Import-PulseUserProfiles_20261104_163145_38c2539f/BlockedRows.csv)
- [47 assistant reference groups](Logs/Import-PulseUserProfiles_20261104_163145_38c2539f/AssistantReferencesToReview.csv)
- [All Assistant lookup diagnostics](Logs/Import-PulseUserProfiles_20261104_163145_38c2539f/AssistantResolutionReview.csv)

The reports use source row numbers and reference groups rather than employee values. Use the source's Assistant column at the recorded row to identify the corresponding reference.

## Existing values requiring review

All 3,477 eligible updates include adding the source's domain prefix to Login; the current username portions match. Other proposed updates mostly populate previously blank Company, HR, phone or override fields.

**Three profiles also have nonblank Name and/or Email values that would be replaced.** Review those source/destination differences against the intended source snapshot before approving any writes:

| Source row | Destination item ID | Existing values to review |
| ---: | ---: | --- |
| 1807 | 938 | Name; Email |
| 14268 | 2682 | Email |
| 16209 | 2486 | Name; Email |

- [Three profile changes requiring review](Logs/Import-PulseUserProfiles_20261104_163145_38c2539f/NonBlankValueChanges.csv)
- [Per-field update classification](Logs/Import-PulseUserProfiles_20261104_163145_38c2539f/UpdateFieldReview.csv)

No existing Title was included in an update plan. All 50,723 eligible Create plans included the required Title from Name. The conservative blank policy remains Preserve; this run found no source-blank/destination-nonblank mapped value that needed preservation.

## Validated references and reports

All four Company labels and all 151 WorkSite labels resolved. There were no taxonomy, field schema, content-type, text-length or duplicate-key blockers. Title remained required on the exact reviewed content type, whose definition was only read.

The final report contains 54,344 distinct source rows. Actions.csv contains the same 54,344 rows with matching statuses, and the summary totals reconcile. This includes the final partial batch of local log records.

- [Complete comparison](Logs/Import-PulseUserProfiles_20261104_163145_38c2539f/Comparison.csv)
- [Aggregate review](Logs/Import-PulseUserProfiles_20261104_163145_38c2539f/FullCheckReview.json)
- [Report integrity checks](Logs/Import-PulseUserProfiles_20261104_163145_38c2539f/ReportIntegrity.json)

## Execution and remaining work

To make a full Check practical, it compares the validated paged destination snapshot and batches local CSV action records in groups of 250, flushing the remainder in finally. Apply retains ID rereads and version checks and flushes each action immediately before/after writes. Both changes were checked against the original eleven-row representative comparison; comparison and action records matched exactly.

The initial full read-only attempt was stopped for the local logging improvement. Its partial reports in `Logs/Import-PulseUserProfiles_20261104_162609_f91da353` are marked interrupted in RunDisposition.json and are not final results. The completed full run is `Logs/Import-PulseUserProfiles_20261104_163145_38c2539f`.

Next: review the 47 assistant identities and determine how their Person references should be resolved, then review the three existing Name/Email changes. Any site-user provisioning or list Apply would be a separate write action requiring explicit authorization. Actual writes, write permissions and post-write verification remain untested. The source snapshot's completeness, freshness and account activity are not established by these read-only checks.
