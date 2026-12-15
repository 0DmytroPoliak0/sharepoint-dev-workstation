using PageMigrator.Auth;
using PageMigrator.Configuration;
using PageMigrator.Services;

Console.Clear();

// Load configuration (use appsettings.Development.json when DOTNET_ENVIRONMENT=Development)
var config = ConfigurationLoader.BuildConfiguration();
var sp2016Settings = ConfigurationLoader.GetSharePoint2016Settings(config);
var spoSettings = ConfigurationLoader.GetSharePointOnlineSettings(config);

Console.WriteLine("PageMigrator - SharePoint 2016 → SharePoint Online");
Console.WriteLine();

// --- 1) SOURCE: enumerate pages and web parts (read-only). Collect for migration. Never modify source. ---
var allSourcePagesWithContent = new List<PageMigrator.Models.SourcePageWithContent>();
if (sp2016Settings.SiteUrls is not { Count: > 0 })
{
    Console.WriteLine("No source site URLs configured under SharePoint2016:SiteUrls.");
}
else
{
    Console.WriteLine("--- SOURCE (SharePoint 2016, read-only) ---");
    foreach (var siteUrl in sp2016Settings.SiteUrls)
    {
        var root = SourcePageEnumerator.GetSiteRoot(siteUrl);
        Console.WriteLine();
        Console.WriteLine("  Site: {0}", root);
        try
        {
            using var client = SharePoint2016Auth.CreateAuthenticatedClient(sp2016Settings, root);
            await SharePoint2016Auth.ValidateConnectionAsync(client);
            var pages = await SourcePageEnumerator.GetPagesAsync(client, root);
            Console.WriteLine("  Pages ({0}):", pages.Count);
            foreach (var p in pages.OrderBy(x => x.RelativeUrl))
            {
                Console.WriteLine("    - [{0}] {1}  ({2})", p.Id, p.Title, p.FileName);
                var serverRelativeUrl = p.RelativeUrl.StartsWith("/", StringComparison.Ordinal) ? p.RelativeUrl : "/" + p.RelativeUrl.TrimStart('/');
                var analysisSiteSlug = AnalysisWriter.SanitizeSlug(root);
                var webParts = await SourceWebPartReader.GetWebPartsAsync(client, serverRelativeUrl, CancellationToken.None, analysisSiteSlug);
                var listItemResult = await SourceWebPartReader.GetPageListItemContentAsync(client, serverRelativeUrl, CancellationToken.None, analysisSiteSlug);
                webParts = await SourceWebPartReader.EnrichWebPartsFromRenderedPageAsync(client, root, serverRelativeUrl, webParts, listItemResult.BodyHtml, analysisSiteSlug, CancellationToken.None);
                if (webParts.Count > 0)
                {
                    Console.WriteLine("      Web part zones and web parts:");
                    foreach (var wp in webParts)
                        Console.WriteLine("        Zone: {0}, Index: {1}, Title: \"{2}\", Type: {3}{4}", wp.ZoneId, wp.ZoneIndex, wp.Title, wp.Type, wp.ContentEditorHtml != null ? " (has content)" : "");
                }
                if (!string.IsNullOrWhiteSpace(listItemResult.BodyHtml))
                    Console.WriteLine("      Page body (wiki/publishing): {0} chars", listItemResult.BodyHtml.Length);
                if (listItemResult.QuickLinks.Count > 0)
                    Console.WriteLine("      Quick links (from list item): {0}", listItemResult.QuickLinks.Count);
                allSourcePagesWithContent.Add(new PageMigrator.Models.SourcePageWithContent(p, root, webParts, listItemResult.BodyHtml, listItemResult.QuickLinks));
            }
            if (pages.Count == 0)
                Console.WriteLine("    (none or list not found)");
        }
        catch (Exception ex)
        {
            Console.WriteLine("  Failed: {0}", ex.Message);
        }
    }
}

Console.WriteLine();

// --- 2) CLEANUP: DESTINATION ONLY. Delete existing pages (except Home.aspx). Source is never modified. ---
Console.WriteLine("--- CLEANUP (destination SPO only) ---");
Console.WriteLine("  Site: {0}", spoSettings.SiteUrl);
try
{
    using (var spoContext = SharePointOnlineAuth.CreateContext(spoSettings))
    {
        SharePointOnlineAuth.ValidateConnection(spoContext);
        DestinationCleanup.DeleteExistingPagesExceptHome(spoContext);
        Console.WriteLine("  Deleted existing pages (except Home.aspx).");
    }
}
catch (Exception ex)
{
    Console.WriteLine("  Failed: {0}", ex.Message);
}

Console.WriteLine();

// --- 3) MIGRATE: create modern pages on destination with link to source + CEWP content. Destination only; source never modified. ---
Console.WriteLine("--- MIGRATE (destination SPO only: modern pages with source link + rich text from CEWPs) ---");
Console.WriteLine("  Site: {0}", spoSettings.SiteUrl);
try
{
    using (var spoContext = SharePointOnlineAuth.CreateContext(spoSettings))
    {
        SharePointOnlineAuth.ValidateConnection(spoContext);
        var created = await PageMigrationService.CreateModernPagesWithContentAsync(spoContext, allSourcePagesWithContent);
        Console.WriteLine("  Created {0} modern page(s) with content.", created);
    }
}
catch (Exception ex)
{
    Console.WriteLine("  Failed: {0}", ex.Message);
}

Console.WriteLine();

// --- 4) DESTINATION: list pages after migration ---
Console.WriteLine("--- DESTINATION (SharePoint Online) ---");
Console.WriteLine("  Site: {0}", spoSettings.SiteUrl);
try
{
    using var spoContextForList = SharePointOnlineAuth.CreateContext(spoSettings);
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
