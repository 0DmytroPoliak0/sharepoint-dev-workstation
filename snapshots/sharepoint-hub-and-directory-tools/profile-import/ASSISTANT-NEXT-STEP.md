# Diagnose the 52 Assistant blockers

Correction on 2026-11-18: diagnostic v1 grouped a missing top-level UserType property together with non-Member accounts. PnP's User model keeps selected extra properties in AdditionalProperties, so the v1 result of 46 NonMemberAccountNeedsReview references / 51 profiles does not establish Guest status. The remaining one reference / one profile reported AccountEnabled=false. Keep that old report for history; do not use its non-member classification to change accounts or permissions.

Diagnostic v2 reads AdditionalProperties (including JsonElement values), records DirectoryUserType, and separates missing type, explicit Guest, and Member values. If the property is absent from both PnP locations, it performs a GET for the same GUID selecting userType explicitly and validates the returned ID. It never assumes Member when the type is absent. The main importer and cloud data are unchanged. Replace only Test-PulseAssistants.ps1 in the N: folder and run the same command below; its opening line must say "diagnostic v2".

The operator's full Check on SPAPPDRV001 completed for 54,344 rows: Create 41,806; Update 12,414; Unchanged 72; Blocked 52; Applied/Failed 0. The operator's grouped report confirms every blocker is Assistant:AssistantNotInSiteOrAmbiguous. This is the 2026-11-05 180159_f551a58c report, not the earlier workstation run.

Assistant is a Person field. The importer must resolve each exported Assistant email to exactly one existing site-user entry. A missing site entry does not prove the Microsoft 365 account is missing or disabled. This diagnostic checks existing site users and exact Entra mail/UPN matches, without adding users or changing profiles.

Copy only Test-PulseAssistants.ps1 into the existing ContactDirectoryImport folder on N:. Keep the copied Input\UserProfiles.txt and current Check reports there. In the operator's existing PowerShell 7 window:

```powershell
.\Test-PulseAssistants.ps1
```

The default ComparisonPath is pinned to the exact completed report in the screenshot. For a later Check, explicitly supply its Comparison.csv path with -ComparisonPath. Relative paths resolve beside this script. Do not pair a report with a different source export. The helper rejects source files modified after the report, checks the original header/row structure and records both file hashes, but the original Check did not record a source hash and cannot cryptographically prove that the supplied file is the same historical snapshot.

Sign in with the same authorized account if prompted. The helper uses the existing app; it specifies no new scopes and does not register apps or change consent/permissions. Entra user lookup requires existing Graph directory-read permission. If a new permissions/consent prompt appears, stop without approving it and report the prompt. An access/query failure is reported as unverified, never as a missing account. The helper stops further directory lookups after the first query failure, rather than repeating an authorization failure for every reference.

Share the final status table. The new Logs\AssistantReview_* folder contains aggregate StatusCounts.csv/Summary.json and AssistantDetails.csv with work email, directory ID/UPN and source rows for authorized identity review. It does not log raw API exceptions or employee values to the console.

- EnabledAccountMissingFromSite: one enabled Member account with matching primary email was found. Review before a separate site-user registration step. No user is registered by this helper.
- NowResolvableInSite: one matching site user is now present; rerun the importer Check to verify the current plan.
- NoExactMailOrUpnMatch / DisabledDirectoryAccount / GuestAccountNeedsReview / AccountTypeNeedsReview / DirectoryMailDiffersFromExport / ambiguous matches: review identity/source data; no substitutions are inferred.
- AccountTypeNotReturned / EnabledStateNotReturned: the selected property was not available. It is not evidence of Guest status or a disabled account.
- DirectoryAccessUnavailable / DirectoryQueryUnavailable: the directory lookup could not establish existence/activity. Report the status; do not widen permissions automatically.

The helper's local classification checks use only synthetic fixtures and do not execute its connection or main body. The user retains control of server and Microsoft 365 execution. The main importer, field policies, existing packages, content types and cloud data were not changed for this diagnostic. User registration or profile Apply remains a separate write step after the identities and operation have been reviewed.

Primary references: [PnP User model and AdditionalProperties](https://github.com/pnp/powershell/blob/dev/src/Commands/Model/AzureAD/User.cs), [Get-PnPEntraIDUser](https://pnp.github.io/powershell/cmdlets/Get-PnPEntraIDUser.html), [Graph Get user and explicit property selection](https://learn.microsoft.com/en-us/graph/api/user-get?view=graph-rest-1.0), [New-PnPUser](https://pnp.github.io/powershell/cmdlets/New-PnPUser.html).
