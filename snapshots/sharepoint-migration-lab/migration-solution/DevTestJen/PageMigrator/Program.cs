using PageMigrator.Auth;
using PageMigrator.Configuration;
using PageMigrator.Services;

Console.Clear();

// Load configuration (use appsettings.Development.json when DOTNET_ENVIRONMENT=Development)
var config = ConfigurationLoader.BuildConfiguration();
var sp2016Settings = ConfigurationLoader.GetSharePoint2016Settings(config);
var spoSettings = ConfigurationLoader.GetSharePointOnlineSettings(config);
var migrationJobs = ConfigurationLoader.GetMigrationJobs(config);
var pageMappings = ConfigurationLoader.GetPageMappings(config);

var workingDirectory = Directory.GetCurrentDirectory();
var analysisDirectory = Path.Combine(workingDirectory, "Analysis");
using var runLog = RunLogSession.Start(workingDirectory);

var migrationJobCount = migrationJobs.Count;
var createdPagesCount = 0;
var totalSourcePagesCollected = 0;

Console.WriteLine("PageMigrator - SharePoint 2016 -> SharePoint Online");
Console.WriteLine();
Console.WriteLine("Run log: {0}", runLog.LogPath);
Console.WriteLine("Analysis folder: {0}", analysisDirectory);
Console.WriteLine();
Console.WriteLine("Tip: most operators only need to confirm the source site, destination site, and cleanup setting below.");
Console.WriteLine();

try
{
    InteractiveRunConfigurator.Configure(sp2016Settings, spoSettings, migrationJobs);
}
catch (OperationCanceledException)
{
    Console.WriteLine();
    Console.WriteLine("Run cancelled before migration started.");
    Console.WriteLine("Nothing was changed.");
    Console.WriteLine();
    return;
}

migrationJobCount = migrationJobs.Count;

if (migrationJobs.Count == 0)
{
    Console.WriteLine("No migration jobs configured.");
    Console.WriteLine("Add MigrationJobs in appsettings.json or enter them in the guided setup.");
    Console.WriteLine();
}
else
{
    for (var jobIndex = 0; jobIndex < migrationJobs.Count; jobIndex++)
    {
        var job = migrationJobs[jobIndex];
        var jobName = string.IsNullOrWhiteSpace(job.Name) ? $"Migration {jobIndex + 1}" : job.Name;
        var jobCreatedPagesCount = 0;
        var sourcePagesWithContent = new List<PageMigrator.Models.SourcePageWithContent>();
        var pageFilter = job.SourcePageFileNames
            .Where(x => !string.IsNullOrWhiteSpace(x))
            .Select(x => x.Trim())
            .ToHashSet(StringComparer.OrdinalIgnoreCase);

        Console.WriteLine("============================================================");
        Console.WriteLine("JOB {0}/{1}: {2}", jobIndex + 1, migrationJobs.Count, jobName);
        Console.WriteLine("  Source: {0}", job.SourceSiteUrl);
        Console.WriteLine("  Destination: {0}", job.DestinationSiteUrl);
        Console.WriteLine("============================================================");
        Console.WriteLine();

        Console.WriteLine("--- SOURCE (SharePoint 2016, read-only) ---");
        Console.WriteLine("  Site: {0}", job.SourceSiteUrl);

        try
        {
            var root = SourcePageEnumerator.GetSiteRoot(job.SourceSiteUrl);
            using var client = SharePoint2016Auth.CreateAuthenticatedClient(sp2016Settings, root);
            await SharePoint2016Auth.ValidateConnectionAsync(client);
            var pages = await SourcePageEnumerator.GetPagesAsync(client, root);

            Console.WriteLine("  Pages ({0}):", pages.Count);

            if (pageFilter.Count > 0)
            {
                Console.WriteLine("  Page filter active ({0} file(s)):", pageFilter.Count);
                foreach (var fileName in pageFilter)
                    Console.WriteLine("    - {0}", fileName);
            }

            foreach (var p in pages.OrderBy(x => x.RelativeUrl))
            {
                if (string.Equals(p.FileName, "default.aspx", StringComparison.OrdinalIgnoreCase))
                {
                    Console.WriteLine("      Skipped source default page '{0}' ({1}).", p.Title, p.FileName);
                    continue;
                }

                if (pageFilter.Count > 0 && !pageFilter.Contains(p.FileName))
                {
                    Console.WriteLine("      Skipped by page filter '{0}' ({1}).", p.Title, p.FileName);
                    continue;
                }

                try
                {
                    Console.WriteLine("    - [{0}] {1}  ({2})", p.Id, p.Title, p.FileName);

                    var serverRelativeUrl = p.RelativeUrl.StartsWith("/", StringComparison.Ordinal)
                        ? p.RelativeUrl
                        : "/" + p.RelativeUrl.TrimStart('/');

                    var analysisSiteSlug = AnalysisWriter.SanitizeSlug(root);
                    var webParts = await SourceWebPartReader.GetWebPartsAsync(client, serverRelativeUrl, CancellationToken.None, analysisSiteSlug);
                    var listItemResult = await SourceWebPartReader.GetPageListItemContentAsync(client, serverRelativeUrl, CancellationToken.None, analysisSiteSlug);
                    webParts = await SourceWebPartReader.EnrichWebPartsFromRenderedPageAsync(client, root, serverRelativeUrl, webParts, listItemResult.BodyHtml, analysisSiteSlug, CancellationToken.None);

                    if (!string.IsNullOrWhiteSpace(listItemResult.Metadata?.PageLayoutName))
                        Console.WriteLine("      Page layout: {0}", listItemResult.Metadata.PageLayoutName);

                    if (!string.IsNullOrWhiteSpace(listItemResult.Metadata?.ContentTypeName) || !string.IsNullOrWhiteSpace(listItemResult.Metadata?.ContentTypeId))
                    {
                        var contentTypeDisplay = listItemResult.Metadata?.ContentTypeName ?? "(name unavailable)";
                        if (!string.IsNullOrWhiteSpace(listItemResult.Metadata?.ContentTypeId))
                            contentTypeDisplay += $" [{listItemResult.Metadata.ContentTypeId}]";
                        Console.WriteLine("      Content type: {0}", contentTypeDisplay);
                    }

                    PageMappingSettings? resolvedMapping = null;

                    if (listItemResult.Metadata != null)
                    {
                        resolvedMapping = PageMappingResolver.Resolve(listItemResult.Metadata, pageMappings);

                        Console.WriteLine("      Destination template: {0} ({1})",
                            resolvedMapping.DestinationTemplateName,
                            resolvedMapping.DestinationTemplateFileName);

                        Console.WriteLine("      Destination content type: {0}",
                            resolvedMapping.DestinationContentType);
                    }

                    if (webParts.Count > 0)
                    {
                        Console.WriteLine("      Web part zones and web parts:");
                        foreach (var wp in webParts)
                            Console.WriteLine("        Zone: {0}, Index: {1}, Title: \"{2}\", Type: {3}{4}",
                                wp.ZoneId, wp.ZoneIndex, wp.Title, wp.Type, wp.ContentEditorHtml != null ? " (has content)" : "");
                    }

                    if (!string.IsNullOrWhiteSpace(listItemResult.BodyHtml))
                        Console.WriteLine("      Page body (wiki/publishing): {0} chars", listItemResult.BodyHtml.Length);

                    if (listItemResult.QuickLinks.Count > 0)
                        Console.WriteLine("      Quick links (from list item): {0}", listItemResult.QuickLinks.Count);

                    sourcePagesWithContent.Add(new PageMigrator.Models.SourcePageWithContent(
                        p,
                        root,
                        webParts,
                        listItemResult.BodyHtml,
                        listItemResult.QuickLinks,
                        listItemResult.Metadata,
                        resolvedMapping,
                        listItemResult.ServiceMetadata));
                }
                catch (Exception ex)
                {
                    Console.WriteLine("      Failed to analyze page '{0}' ({1}): {2}", p.Title, p.FileName, ex.Message);
                }
            }

            if (pages.Count == 0)
                Console.WriteLine("    (none or list not found)");
        }
        catch (Exception ex)
        {
            Console.WriteLine("  Failed: {0}", ex.Message);
            Console.WriteLine("  This usually means the source site URL or source authentication settings need to be checked.");
            Console.WriteLine();
            continue;
        }

        totalSourcePagesCollected += sourcePagesWithContent.Count;

        if (sourcePagesWithContent.Count > 0)
        {
            var reportPath = SourcePageMetadataReportWriter.Write(sourcePagesWithContent);
            Console.WriteLine("Source page metadata report: {0}", reportPath);
            Console.WriteLine();
        }
        else
        {
            if (pageFilter.Count > 0)
            {
                Console.WriteLine("Warning: No source pages were collected for the page filter. Check the exact filenames and any source analysis errors above.");
                Console.WriteLine("Skipping destination operations for this job.");
                Console.WriteLine();
                continue;
            }

            Console.WriteLine("No source pages were collected for this migration job.");
            Console.WriteLine("Check the source site URL and source authentication settings in the guided setup above.");
            Console.WriteLine();
        }

        var jobSpoSettings = new SharePointOnlineSettings
        {
            SiteUrl = job.DestinationSiteUrl,
            ClientId = spoSettings.ClientId,
            TenantId = spoSettings.TenantId,
            UserName = spoSettings.UserName,
            Password = spoSettings.Password,
            RedirectUrl = spoSettings.RedirectUrl,
            DeleteExistingPagesBeforeMigration = spoSettings.DeleteExistingPagesBeforeMigration
        };

        Console.WriteLine("--- CLEANUP (destination SPO only) ---");
        Console.WriteLine("  Site: {0}", jobSpoSettings.SiteUrl);

        /*
        if (!jobSpoSettings.DeleteExistingPagesBeforeMigration)
        {
            Console.WriteLine("  Skipped: destination cleanup is disabled in configuration.");
        }
        */

        if (jobSpoSettings.DeleteExistingPagesBeforeMigration)
        {
            try
            {
                using var spoContext = SharePointOnlineAuth.CreateContext(jobSpoSettings);
                SharePointOnlineAuth.ValidateConnection(spoContext);
                DestinationCleanup.DeleteExistingPagesExceptHome(spoContext);
                Console.WriteLine("  Deleted existing pages (except Home.aspx).");
            }
            catch (Exception ex)
            {
                Console.WriteLine("  Failed: {0}", ex.Message);
                Console.WriteLine("  The destination site may not be reachable, or interactive sign-in may not have completed.");
            }
        }
        else
        {
            Console.WriteLine("  Skipped: destination cleanup is disabled in configuration.");

            if (job.ReplaceExistingDestinationPages && pageFilter.Count > 0)
            {
                try
                {
                    using var spoContext = SharePointOnlineAuth.CreateContext(jobSpoSettings);
                    SharePointOnlineAuth.ValidateConnection(spoContext);
                    var deleted = DestinationCleanup.DeletePagesByFileName(spoContext, pageFilter);
                    Console.WriteLine("  Deleted {0} existing destination page(s) matching page filter.", deleted);
                }
                catch (Exception ex)
                {
                    Console.WriteLine("  Failed targeted cleanup: {0}", ex.Message);
                }
            }
        }
        Console.WriteLine();

        Console.WriteLine("--- MIGRATE (destination SPO only: modern pages with source link + rich text from CEWPs) ---");
        Console.WriteLine("  Site: {0}", jobSpoSettings.SiteUrl);

        try
        {
            using var spoContext = SharePointOnlineAuth.CreateContext(jobSpoSettings);
            SharePointOnlineAuth.ValidateConnection(spoContext);
            jobCreatedPagesCount = await PageMigrationService.CreateModernPagesWithContentAsync(spoContext, sourcePagesWithContent);
            createdPagesCount += jobCreatedPagesCount;
            Console.WriteLine("  Created {0} modern page(s) with content.", jobCreatedPagesCount);
        }
        catch (Exception ex)
        {
            Console.WriteLine("  Failed: {0}", ex.Message);
            Console.WriteLine("  This usually means the SharePoint Online site URL or interactive sign-in did not complete successfully.");
        }

        Console.WriteLine();

        Console.WriteLine("--- DESTINATION (SharePoint Online) ---");
        Console.WriteLine("  Site: {0}", jobSpoSettings.SiteUrl);

        try
        {
            using var spoContextForList = SharePointOnlineAuth.CreateContext(jobSpoSettings);
            SharePointOnlineAuth.ValidateConnection(spoContextForList);
            var pages = DestinationPageEnumerator.GetPages(spoContextForList);
            Console.WriteLine("  Pages ({0}):", pages.Count);
            foreach (var p in pages.OrderBy(x => x.RelativeUrl))
                Console.WriteLine("    - [{0}] {1}  ({2})", p.Id, p.Title, p.FileName);
            if (pages.Count == 0)
                Console.WriteLine("    (none)");
        }
        catch (Exception ex)
        {
            Console.WriteLine("  Failed: {0}", ex.Message);
        }

        Console.WriteLine();
        Console.WriteLine("Job summary");
        Console.WriteLine("  Job: {0}", jobName);
        Console.WriteLine("  Source pages collected: {0}", sourcePagesWithContent.Count);
        Console.WriteLine("  Destination pages created: {0}", jobCreatedPagesCount);
        Console.WriteLine();
    }
}

Console.WriteLine();
Console.WriteLine("--- OPERATOR SUMMARY ---");
Console.WriteLine("  Migration site pair(s): {0}", migrationJobCount);
Console.WriteLine("  Source page(s) collected for migration: {0}", totalSourcePagesCollected);
Console.WriteLine("  Destination page(s) created this run: {0}", createdPagesCount);
Console.WriteLine("  Warning line(s): {0}", runLog.WarningCount);
Console.WriteLine("  Failure line(s): {0}", runLog.FailureCount);
Console.WriteLine("  Run log: {0}", runLog.LogPath);
Console.WriteLine("  Analysis folder: {0}", analysisDirectory);
if (runLog.WarningCount > 0 || runLog.FailureCount > 0)
{
    Console.WriteLine("  Recommendation: send the run log and the relevant Analysis files to Dmytro for review.");
}
else
{
    Console.WriteLine("  Recommendation: review a few migrated pages in SharePoint Online, then save the run log for records.");
}

Console.WriteLine();
Console.WriteLine("Run complete.");
Console.WriteLine("Saved run log: {0}", runLog.LogPath);
Console.WriteLine("Analysis folder: {0}", analysisDirectory);
Console.WriteLine("If something went wrong, send both the run log and the relevant Analysis files to Dmytro.");
Console.WriteLine();
