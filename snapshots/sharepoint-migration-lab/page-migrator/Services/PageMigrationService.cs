using System.Text.Json;
using System.Text.Json.Nodes;
using Microsoft.SharePoint.Client;
using PnP.Framework;
using PnP.Core.Model.SharePoint;
using PageMigrator.Models;

namespace PageMigrator.Services;

/// <summary>
/// Migrates the list of pages from source (classic) to destination (modern). Creates modern pages with link to source and CEWP content.
/// Source sites are never modified; only the destination SPO site is written to.
/// </summary>
public static class PageMigrationService
{
    /// <summary>
    /// Creates modern pages on the destination for each source page: first web part is a link to the source page,
    /// then a rich text part for each Content Editor Web Part from the source. Source is never modified.
    /// </summary>
    public static async Task<int> CreateModernPagesWithContentAsync(
        ClientContext context,
        IReadOnlyList<SourcePageWithContent> sourcePagesWithContent,
        CancellationToken cancellationToken = default)
    {
        if (sourcePagesWithContent.Count == 0)
            return 0;

        var pnpContext = PnPCoreSdk.Instance.GetPnPContext(context);
        if (pnpContext == null)
            throw new InvalidOperationException("Could not obtain PnPContext from ClientContext. Ensure PnP.Framework is configured.");

        var created = 0;
        var usedNames = new HashSet<string>(StringComparer.OrdinalIgnoreCase);

        foreach (var item in sourcePagesWithContent)
        {
            cancellationToken.ThrowIfCancellationRequested();

            var page = item.Page;
            var prefix = GetPrefixFromSourceSiteRoot(item.SourceSiteRoot);
            var baseFileName = GetDestinationFileName(page.FileName);
            if (string.IsNullOrEmpty(baseFileName))
                continue;

            if (!baseFileName.EndsWith(".aspx", StringComparison.OrdinalIgnoreCase))
                baseFileName += ".aspx";
            var fileName = prefix + baseFileName;

            if (!usedNames.Add(fileName))
            {
                var baseName = System.IO.Path.GetFileNameWithoutExtension(fileName);
                var ext = System.IO.Path.GetExtension(fileName);
                for (var i = 2; ; i++)
                {
                    var candidate = $"{baseName}_{i}{ext}";
                    if (usedNames.Add(candidate))
                    {
                        fileName = candidate;
                        break;
                    }
                }
            }

            try
            {
                var newPage = await pnpContext.Web.NewPageAsync(PageLayoutType.Article).ConfigureAwait(false);
                newPage.AddSection(CanvasSectionTemplate.OneColumn, 1);
                var column = newPage.Sections[0].Columns[0];

                var sourcePageUrl = BuildSourcePageUrl(item.SourceSiteRoot, page.RelativeUrl);
                var linkHtml = $"<p><a href=\"{System.Net.WebUtility.HtmlEncode(sourcePageUrl)}\" target=\"_blank\" rel=\"noopener\">View original page (source)</a></p>";
                newPage.AddControl(newPage.NewTextPart(linkHtml), column);

                if (item.WebParts.Count > 0)
                {
                    var inventoryHtml = BuildWebPartInventoryHtml(item.WebParts);
                    if (!string.IsNullOrEmpty(inventoryHtml))
                        newPage.AddControl(newPage.NewTextPart(inventoryHtml), column);
                }

                if (item.QuickLinks is { Count: > 0 } quickLinks)
                {
                    try
                    {
                        var qlWebPart = await newPage.InstantiateDefaultWebPartAsync(DefaultWebPart.QuickLinks).ConfigureAwait(false);
                        qlWebPart.PropertiesJson = BuildQuickLinksWebPartJson(quickLinks);
                        newPage.AddControl(qlWebPart, column);
                    }
                    catch
                    {
                        // If Quick Links web part fails, continue without it
                    }
                }

                if (!string.IsNullOrWhiteSpace(item.PageBodyHtml))
                {
                    var bodyFormatted = ContentEditorHtmlFormatter.FormatForModernText(item.PageBodyHtml);
                    if (!string.IsNullOrWhiteSpace(bodyFormatted))
                    {
                        var bodyBlock = "<p><strong>Publishing / Wiki content (from source page)</strong></p>" + bodyFormatted;
                        newPage.AddControl(newPage.NewTextPart(bodyBlock), column);
                    }
                }

                foreach (var wp in item.WebParts)
                {
                    if (wp.ContentEditorHtml != null && wp.ContentEditorHtml.Length > 0)
                    {
                        var formatted = ContentEditorHtmlFormatter.FormatForModernText(wp.ContentEditorHtml);
                        if (!string.IsNullOrWhiteSpace(formatted))
                            newPage.AddControl(newPage.NewTextPart(formatted), column);
                    }
                    else if (!string.IsNullOrWhiteSpace(wp.InternalContentOrSummary))
                    {
                        var detail = $"<p><strong>{System.Net.WebUtility.HtmlEncode(wp.Type)}: {System.Net.WebUtility.HtmlEncode(wp.Title)}</strong></p><p>{System.Net.WebUtility.HtmlEncode(wp.InternalContentOrSummary)}</p>";
                        newPage.AddControl(newPage.NewTextPart(detail), column);
                    }
                }

                var pageTitle = string.IsNullOrEmpty(prefix) ? (page.Title ?? "") : (prefix + (page.Title ?? "").Trim());
                if (!string.IsNullOrWhiteSpace(pageTitle))
                    newPage.PageTitle = pageTitle;

                await newPage.SaveAsync(fileName).ConfigureAwait(false);
                created++;
            }
            catch (Exception)
            {
                // Skip this page and continue
            }
        }

        return created;
    }

    /// <summary>
    /// Builds the Quick Links web part PropertiesJson from extracted link items (e.g. from list item SP.FieldUrlValue fields).
    /// </summary>
    private static string BuildQuickLinksWebPartJson(IReadOnlyList<QuickLinkItem> links)
    {
        if (links == null || links.Count == 0) return "{}";
        var id = Guid.NewGuid().ToString("D");
        var searchablePlainTexts = new JsonObject { ["title"] = "Related links" };
        var linksObj = new JsonObject { ["baseUrl"] = "" };
        var propertiesItems = new JsonArray();
        for (var i = 0; i < links.Count; i++)
        {
            var link = links[i];
            searchablePlainTexts[$"items[{i}].title"] = link.Title ?? link.Url;
            linksObj[$"items[{i}].sourceItem.url"] = link.Url;
            propertiesItems.Add(new JsonObject
            {
                ["sourceItem"] = new JsonObject
                {
                    ["itemType"] = 2,
                    ["fileExtension"] = "",
                    ["progId"] = ""
                },
                ["thumbnailType"] = 3,
                ["id"] = links.Count - i,
                ["description"] = "",
                ["altText"] = ""
            });
        }
        var serverProcessedContent = new JsonObject
        {
            ["htmlStrings"] = new JsonObject(),
            ["searchablePlainTexts"] = searchablePlainTexts,
            ["imageSources"] = new JsonObject(),
            ["links"] = linksObj,
            ["componentDependencies"] = new JsonObject { ["layoutComponentId"] = "706e33c8-af37-4e7b-9d22-6e5694d92a6f" }
        };
        var webPartData = new JsonObject
        {
            ["id"] = "c70391ea-0b10-4ee9-b2b4-006d3fcad0cd",
            ["instanceId"] = id,
            ["title"] = "Related links",
            ["description"] = "Add links to important documents and pages.",
            ["serverProcessedContent"] = serverProcessedContent,
            ["dataVersion"] = "2.2",
            ["properties"] = new JsonObject
            {
                ["items"] = propertiesItems,
                ["isMigrated"] = true,
                ["layoutId"] = "List",
                ["shouldShowThumbnail"] = true,
                ["hideWebPartWhenEmpty"] = true,
                ["dataProviderId"] = "QuickLinks",
                ["webId"] = "00000000-0000-0000-0000-000000000000",
                ["siteId"] = "00000000-0000-0000-0000-000000000000"
            }
        };
        var control = new JsonObject
        {
            ["controlType"] = 3,
            ["id"] = id,
            ["position"] = new JsonObject { ["zoneIndex"] = 1, ["sectionIndex"] = 1, ["controlIndex"] = 1, ["layoutIndex"] = 1 },
            ["webPartId"] = "c70391ea-0b10-4ee9-b2b4-006d3fcad0cd",
            ["webPartData"] = webPartData,
            ["emphasis"] = new JsonObject(),
            ["reservedHeight"] = 164,
            ["reservedWidth"] = 744,
            ["addedFromPersistedData"] = true
        };
        return control.ToJsonString(new JsonSerializerOptions { WriteIndented = false });
    }

    /// <summary>
    /// Builds HTML listing web part zones and web part names/types for display on the destination page (below the source link).
    /// </summary>
    private static string BuildWebPartInventoryHtml(IReadOnlyList<ClassicWebPartInfo> webParts)
    {
        if (webParts == null || webParts.Count == 0) return "";
        var lines = new List<string> { "<p><strong>Source page web parts</strong></p><ul>" };
        foreach (var wp in webParts)
        {
            var zone = string.IsNullOrWhiteSpace(wp.ZoneId) ? "—" : System.Net.WebUtility.HtmlEncode(wp.ZoneId);
            var title = string.IsNullOrWhiteSpace(wp.Title) ? "—" : System.Net.WebUtility.HtmlEncode(wp.Title);
            var type = string.IsNullOrWhiteSpace(wp.Type) ? "—" : System.Net.WebUtility.HtmlEncode(wp.Type);
            var summary = wp.InternalContentOrSummary ?? "";
            var detail = string.IsNullOrWhiteSpace(summary) ? "" : " — " + System.Net.WebUtility.HtmlEncode(summary.Length > 120 ? summary[..120] + "…" : summary);
            lines.Add($"<li>Zone: {zone}, Index: {wp.ZoneIndex}, Title: \"{title}\", Type: {type}{detail}</li>");
        }
        lines.Add("</ul>");
        return string.Join("", lines);
    }

    /// <summary>
    /// Builds the full URL to the source page (read-only; used for the link on the destination).
    /// Uses authority (scheme + host) + path so the path is not duplicated when RelativeUrl is site-relative.
    /// </summary>
    private static string BuildSourcePageUrl(string sourceSiteRoot, string relativeOrServerRelativePath)
    {
        if (string.IsNullOrWhiteSpace(sourceSiteRoot)) return "";
        var baseUri = new Uri(sourceSiteRoot.TrimEnd('/') + "/", UriKind.Absolute);
        var authority = baseUri.GetLeftPart(UriPartial.Authority);
        var path = (relativeOrServerRelativePath ?? "").Trim().TrimStart('/');
        if (string.IsNullOrEmpty(path)) return sourceSiteRoot.TrimEnd('/');
        return authority + "/" + path;
    }

    private static string GetDestinationFileName(string sourceFileName)
    {
        if (string.IsNullOrWhiteSpace(sourceFileName))
            return string.Empty;
        var name = sourceFileName.Trim();
        if (name.Equals("Default.aspx", StringComparison.OrdinalIgnoreCase))
            return "Default.aspx";
        return name;
    }

    /// <summary>
    /// Derives a filename-safe prefix from the source site URL (e.g. "https://pulse/work-essentials/privacy" -> "privacy_").
    /// </summary>
    private static string GetPrefixFromSourceSiteRoot(string? sourceSiteRoot)
    {
        if (string.IsNullOrWhiteSpace(sourceSiteRoot))
            return "";
        try
        {
            var uri = new Uri(sourceSiteRoot.TrimEnd('/'), UriKind.Absolute);
            var path = uri.AbsolutePath.Trim('/');
            if (string.IsNullOrEmpty(path))
                return "";
            var segment = path.Split('/').LastOrDefault()?.Trim();
            if (string.IsNullOrEmpty(segment))
                return "";
            var safe = new string(segment.Select(c => char.IsLetterOrDigit(c) || c == '-' ? c : '_').ToArray()).Trim('_');
            if (string.IsNullOrEmpty(safe))
                return "";
            return safe + "_";
        }
        catch
        {
            return "";
        }
    }
}
