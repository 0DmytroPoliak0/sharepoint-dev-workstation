using System.Text.Json;
using System.Text.RegularExpressions;
using System.Xml.Linq;
using HtmlAgilityPack;
using PageMigrator.Models;

namespace PageMigrator.Services;

/// <summary>
/// Reads web part zones and web parts from classic SharePoint pages via REST. Read-only (GET only); never modifies source.
/// </summary>
public static class SourceWebPartReader
{
    private const int SharedScope = 1;

    /// <summary>
    /// Gets wiki/publishing list-item body content and quick links (SP.FieldUrlValue fields) for a page. Read-only GET.
    /// Fetches full ListItemAllFields so we can parse both body and link fields (e.g. OwlGenericPageRL1–6). Writes raw JSON to Analysis when analysisSiteSlug is set.
    /// </summary>
    public static async Task<PageListItemResult> GetPageListItemContentAsync(
        HttpClient client,
        string serverRelativePageUrl,
        CancellationToken cancellationToken = default,
        string? analysisSiteSlug = null)
    {
        if (string.IsNullOrWhiteSpace(serverRelativePageUrl))
            return new PageListItemResult(null, Array.Empty<QuickLinkItem>());
        var encoded = Uri.EscapeDataString(serverRelativePageUrl);
        var pageSlug = AnalysisWriter.SlugFromPagePath(serverRelativePageUrl);
        var url = $"_api/web/GetFileByServerRelativeUrl('{encoded}')/ListItemAllFields";
        var response = await client.GetAsync(url, cancellationToken).ConfigureAwait(false);
        if (!response.IsSuccessStatusCode)
            return new PageListItemResult(null, Array.Empty<QuickLinkItem>());
        var json = await response.Content.ReadAsStringAsync(cancellationToken).ConfigureAwait(false);
        if (!string.IsNullOrEmpty(analysisSiteSlug))
            AnalysisWriter.Write(analysisSiteSlug, $"{pageSlug}.listitem.raw.json", json);
        var bodyHtml = ParseListItemContentFieldsFromRaw(json);
        var quickLinks = ParseQuickLinksFromRaw(json);
        return new PageListItemResult(bodyHtml, quickLinks);
    }

    private static string? ParseListItemContentFields(string json)
    {
        try
        {
            using var doc = JsonDocument.Parse(json);
            var d = doc.RootElement;
            if (!d.TryGetProperty("d", out var data))
                return null;
            var parts = new List<string>();
            foreach (var fieldName in new[] { "WikiField", "PublishingPageContent", "CanvasContent1", "Body", "PageContent", "Content" })
            {
                if (data.TryGetProperty(fieldName, out var el))
                {
                    var v = el.GetString();
                    if (!string.IsNullOrWhiteSpace(v))
                        parts.Add(v.Trim());
                }
            }
            if (parts.Count == 0) return null;
            if (parts.Count == 1) return parts[0];
            return string.Join("\n\n", parts);
        }
        catch { }
        return null;
    }

    private static string? ParseListItemContentFieldsFromRaw(string json)
    {
        try
        {
            using var doc = JsonDocument.Parse(json);
            if (!doc.RootElement.TryGetProperty("d", out var data))
                return null;
            var parts = new List<string>();
            foreach (var prop in data.EnumerateObject())
            {
                if (prop.Value.ValueKind != JsonValueKind.String) continue;
                var v = prop.Value.GetString();
                if (string.IsNullOrWhiteSpace(v) || v.Length < 15) continue;
                if (v.Contains("<") && (v.Contains("</") || v.Contains("/>")))
                    parts.Add(v.Trim());
            }
            if (parts.Count == 0) return null;
            if (parts.Count == 1) return parts[0];
            return string.Join("\n\n", parts);
        }
        catch { }
        return null;
    }

    /// <summary>
    /// Parses SP.FieldUrlValue fields from list item raw JSON (e.g. OwlGenericPageRL1–6). Excludes layout URLs (masterpage).
    /// </summary>
    private static IReadOnlyList<QuickLinkItem> ParseQuickLinksFromRaw(string json)
    {
        var list = new List<QuickLinkItem>();
        try
        {
            using var doc = JsonDocument.Parse(json);
            if (!doc.RootElement.TryGetProperty("d", out var data))
                return list;
            foreach (var prop in data.EnumerateObject())
            {
                if (prop.Value.ValueKind != JsonValueKind.Object) continue;
                var obj = prop.Value;
                if (!obj.TryGetProperty("__metadata", out var meta) || meta.ValueKind != JsonValueKind.Object)
                    continue;
                if (!meta.TryGetProperty("type", out var typeEl))
                    continue;
                var type = typeEl.GetString();
                if (string.IsNullOrEmpty(type) || !type.Contains("FieldUrlValue", StringComparison.OrdinalIgnoreCase))
                    continue;
                if (!obj.TryGetProperty("Url", out var urlEl))
                    continue;
                var url = urlEl.GetString();
                if (string.IsNullOrWhiteSpace(url))
                    continue;
                if (url.Contains("_catalogs", StringComparison.OrdinalIgnoreCase) || url.Contains("masterpage", StringComparison.OrdinalIgnoreCase))
                    continue;
                var title = obj.TryGetProperty("Description", out var descEl) ? descEl.GetString() ?? url : url;
                if (string.IsNullOrWhiteSpace(title)) title = url;
                list.Add(new QuickLinkItem(title.Trim(), url.Trim()));
            }
        }
        catch { }
        return list;
    }

    /// <summary>
    /// Gets web parts for a classic page. For rich text / Content Editor web parts without inline content, uses ExportWebPart REST (POST) to get the full XML and extract Content/Text. Writes raw data to Analysis when analysisSiteSlug is set.
    /// </summary>
    public static async Task<IReadOnlyList<ClassicWebPartInfo>> GetWebPartsAsync(
        HttpClient client,
        string serverRelativePageUrl,
        CancellationToken cancellationToken = default,
        string? analysisSiteSlug = null)
    {
        if (string.IsNullOrWhiteSpace(serverRelativePageUrl))
            return Array.Empty<ClassicWebPartInfo>();

        var encoded = Uri.EscapeDataString(serverRelativePageUrl);
        var url = $"_api/web/GetFileByServerRelativeUrl('{encoded}')/GetLimitedWebPartManager({SharedScope})/WebParts?$expand=WebPart,WebPart/Properties";
        var response = await client.GetAsync(url, cancellationToken).ConfigureAwait(false);
        if (!response.IsSuccessStatusCode)
            return Array.Empty<ClassicWebPartInfo>();

        var json = await response.Content.ReadAsStringAsync(cancellationToken).ConfigureAwait(false);
        var pageSlug = AnalysisWriter.SlugFromPagePath(serverRelativePageUrl);
        if (!string.IsNullOrEmpty(analysisSiteSlug))
            AnalysisWriter.Write(analysisSiteSlug, $"{pageSlug}.webparts.json", json);

        string? formDigest = await GetFormDigestAsync(client, analysisSiteSlug, pageSlug, cancellationToken).ConfigureAwait(false);
        return await ParseWebPartsResponseAsync(client, json, serverRelativePageUrl, formDigest, analysisSiteSlug, pageSlug, cancellationToken).ConfigureAwait(false);
    }

    /// <summary>
    /// When ExportWebPart is not available (e.g. SP 2016), fetches the rendered page HTML and extracts web part content. Uses placeholder div ids from bodyHtml when present (e.g. OwlGenericPageContent); otherwise scans the page for div_guid or ms-rtestate-read containers. Fills ContentEditorHtml for web parts that are still empty.
    /// </summary>
    public static async Task<IReadOnlyList<ClassicWebPartInfo>> EnrichWebPartsFromRenderedPageAsync(
        HttpClient client,
        string siteRoot,
        string serverRelativePageUrl,
        IReadOnlyList<ClassicWebPartInfo> webParts,
        string? bodyHtmlWithPlaceholders,
        string? analysisSiteSlug,
        CancellationToken cancellationToken = default)
    {
        if (webParts.Count == 0)
            return webParts;
        var needContent = webParts.Any(w => string.IsNullOrWhiteSpace(w.ContentEditorHtml));
        if (!needContent)
            return webParts;

        var pageSlug = AnalysisWriter.SlugFromPagePath(serverRelativePageUrl);
        var pageHtml = await FetchRenderedPageHtmlAsync(client, siteRoot, serverRelativePageUrl, analysisSiteSlug, pageSlug, cancellationToken).ConfigureAwait(false);
        if (string.IsNullOrWhiteSpace(pageHtml))
            return webParts;

        List<string> contentsByIndex;
        var guids = !string.IsNullOrWhiteSpace(bodyHtmlWithPlaceholders) ? ExtractPlaceholderGuidsFromBody(bodyHtmlWithPlaceholders) : new List<string>();
        if (guids.Count > 0)
            contentsByIndex = ParseWebPartContentFromRenderedHtml(pageHtml, guids);
        else
            contentsByIndex = ParseWebPartContentFromRenderedHtmlByScan(pageHtml, webParts.Count);

        if (contentsByIndex.Count == 0)
            return webParts;

        var list = new List<ClassicWebPartInfo>();
        for (var i = 0; i < webParts.Count; i++)
        {
            var wp = webParts[i];
            if (string.IsNullOrWhiteSpace(wp.ContentEditorHtml) && i < contentsByIndex.Count && !string.IsNullOrWhiteSpace(contentsByIndex[i]))
                wp = wp with { ContentEditorHtml = ContentEditorHtmlFormatter.FormatForModernText(contentsByIndex[i]) };
            list.Add(wp);
        }
        return list;
    }

    private static List<string> ExtractPlaceholderGuidsFromBody(string bodyHtml)
    {
        var guids = new List<string>();
        var matches = Regex.Matches(bodyHtml, @"id=[""]div_([a-fA-F0-9\-]{36})[""]", RegexOptions.IgnoreCase);
        foreach (Match m in matches)
            if (m.Success && m.Groups.Count > 1)
                guids.Add(m.Groups[1].Value);
        return guids;
    }

    private static async Task<string?> FetchRenderedPageHtmlAsync(
        HttpClient client,
        string siteRoot,
        string serverRelativePageUrl,
        string? analysisSiteSlug,
        string pageSlug,
        CancellationToken cancellationToken)
    {
        string? html = null;
        int statusCode = 0;
        string? fullUrlString = null;
        try
        {
            var baseUri = new Uri(siteRoot.TrimEnd('/') + "/", UriKind.Absolute);
            var serverPath = serverRelativePageUrl.Trim();
            if (serverPath.Length > 0 && serverPath[0] != '/')
                serverPath = "/" + serverPath;
            var fullUrl = new Uri(baseUri, serverPath);
            fullUrlString = fullUrl.ToString();
            var response = await client.GetAsync(fullUrl, cancellationToken).ConfigureAwait(false);
            statusCode = (int)response.StatusCode;
            html = await response.Content.ReadAsStringAsync(cancellationToken).ConfigureAwait(false);
            if (!string.IsNullOrEmpty(analysisSiteSlug))
            {
                var toWrite = $"<!-- Page fetch: {fullUrlString} | Status: {statusCode} -->\n{html}";
                AnalysisWriter.Write(analysisSiteSlug, $"{pageSlug}.page.html", toWrite);
            }
            if (!response.IsSuccessStatusCode)
                return null;
            return html;
        }
        catch (Exception ex)
        {
            if (!string.IsNullOrEmpty(analysisSiteSlug))
            {
                var errContent = $"<!-- Page fetch failed. URL: {fullUrlString ?? "null"} | Status: {statusCode} | Error: {ex.Message} -->\n{html ?? ""}";
                AnalysisWriter.Write(analysisSiteSlug, $"{pageSlug}.page.html", errContent);
            }
            return null;
        }
    }

    private static List<string> ParseWebPartContentFromRenderedHtml(string pageHtml, List<string> guids)
    {
        var contents = new List<string>();
        var doc = new HtmlDocument { OptionUseIdAttribute = true };
        try
        {
            doc.LoadHtml(pageHtml);
        }
        catch
        {
            return contents;
        }
        foreach (var guid in guids)
        {
            var id = "div_" + guid;
            var node = doc.GetElementbyId(id);
            if (node == null)
            {
                contents.Add("");
                continue;
            }
            var inner = node.InnerHtml?.Trim() ?? "";
            contents.Add(inner);
        }
        return contents;
    }

    /// <summary>
    /// When body has no placeholder guids, scan the rendered page: first for div_[guid]; if none found, for WebPartWPQ* containers and their .ms-rtestate-field content (default.aspx / classic zone layout).
    /// </summary>
    private static List<string> ParseWebPartContentFromRenderedHtmlByScan(string pageHtml, int maxCount)
    {
        var contents = ParseWebPartContentByDivGuid(pageHtml, maxCount);
        if (contents.Count > 0)
            return contents;
        return ParseWebPartContentByWebPartWPQ(pageHtml, maxCount);
    }

    private static List<string> ParseWebPartContentByDivGuid(string pageHtml, int maxCount)
    {
        var contents = new List<string>();
        var doc = new HtmlDocument { OptionUseIdAttribute = true };
        try
        {
            doc.LoadHtml(pageHtml);
        }
        catch
        {
            return contents;
        }
        var guidPattern = new Regex(@"^div_[a-fA-F0-9\-]{36}$", RegexOptions.Compiled);
        var candidates = doc.DocumentNode.Descendants()
            .Where(n => n.Id != null && guidPattern.IsMatch(n.Id))
            .ToList();
        var topLevel = candidates
            .Where(n =>
            {
                var p = n.ParentNode;
                while (p != null)
                {
                    if (p is HtmlNode hn && hn.Id != null && guidPattern.IsMatch(hn.Id))
                        return false;
                    p = p.ParentNode;
                }
                return true;
            })
            .Take(maxCount)
            .ToList();
        foreach (var node in topLevel)
        {
            var inner = node.InnerHtml?.Trim() ?? "";
            contents.Add(inner);
        }
        return contents;
    }

    /// <summary>
    /// Classic layout (e.g. default.aspx): web part content is in div[id^='WebPartWPQ'] with a child div.ms-rtestate-field. Collect those in document order.
    /// </summary>
    private static List<string> ParseWebPartContentByWebPartWPQ(string pageHtml, int maxCount)
    {
        var contents = new List<string>();
        var doc = new HtmlDocument { OptionUseIdAttribute = true };
        try
        {
            doc.LoadHtml(pageHtml);
        }
        catch
        {
            return contents;
        }
        var wpqPattern = new Regex(@"^WebPartWPQ\d+$", RegexOptions.Compiled);
        var wpqDivs = doc.DocumentNode.Descendants()
            .Where(n => n.Id != null && wpqPattern.IsMatch(n.Id))
            .Take(maxCount)
            .ToList();
        foreach (var wpq in wpqDivs)
        {
            var contentDiv = wpq.Descendants().FirstOrDefault(n =>
                n.Name.Equals("div", StringComparison.OrdinalIgnoreCase) &&
                n.GetAttributeValue("class", "").Split(' ', StringSplitOptions.RemoveEmptyEntries).Contains("ms-rtestate-field"));
            var inner = contentDiv?.InnerHtml?.Trim() ?? wpq.InnerHtml?.Trim() ?? "";
            contents.Add(inner);
        }
        return contents;
    }

    /// <summary>
    /// Gets X-RequestDigest for POST requests (e.g. ExportWebPart). Writes contextinfo response to Analysis when slug is set.
    /// </summary>
    private static async Task<string?> GetFormDigestAsync(
        HttpClient client,
        string? analysisSiteSlug,
        string pageSlug,
        CancellationToken cancellationToken)
    {
        try
        {
            using var post = new StringContent("", System.Text.Encoding.UTF8, "application/json");
            var response = await client.PostAsync("_api/contextinfo", post, cancellationToken).ConfigureAwait(false);
            var json = await response.Content.ReadAsStringAsync(cancellationToken).ConfigureAwait(false);
            if (!string.IsNullOrEmpty(analysisSiteSlug))
                AnalysisWriter.Write(analysisSiteSlug, $"{pageSlug}.contextinfo.json", json);
            if (!response.IsSuccessStatusCode)
                return null;
            using var doc = JsonDocument.Parse(json);
            if (!doc.RootElement.TryGetProperty("d", out var d))
                return null;
            if (d.TryGetProperty("GetContextWebInformation", out var info) && info.TryGetProperty("FormDigestValue", out var fdv))
                return fdv.GetString();
            if (d.TryGetProperty("FormDigestValue", out var fd))
                return fd.GetString();
            return null;
        }
        catch
        {
            return null;
        }
    }

    private static async Task<IReadOnlyList<ClassicWebPartInfo>> ParseWebPartsResponseAsync(
        HttpClient client,
        string json,
        string serverRelativePageUrl,
        string? formDigest,
        string? analysisSiteSlug,
        string pageSlug,
        CancellationToken cancellationToken)
    {
        var list = new List<ClassicWebPartInfo>();
        try
        {
            using var doc = JsonDocument.Parse(json);
            var root = doc.RootElement;
            if (!root.TryGetProperty("d", out var d))
                return list;

            JsonElement results;
            if (d.TryGetProperty("results", out results))
            {
                var idx = 0;
                foreach (var wp in results.EnumerateArray())
                {
                    var (info, webPartId) = ParseWebPartElement(wp, idx);
                    if (info != null)
                    {
                        if (string.IsNullOrWhiteSpace(info.ContentEditorHtml) && !string.IsNullOrEmpty(webPartId) && !string.IsNullOrEmpty(formDigest))
                        {
                            var contentFromExport = await ExportWebPartAndExtractContentAsync(client, serverRelativePageUrl, webPartId, formDigest, analysisSiteSlug, pageSlug, idx, cancellationToken).ConfigureAwait(false);
                            if (!string.IsNullOrWhiteSpace(contentFromExport))
                                info = info with { ContentEditorHtml = contentFromExport };
                        }
                        list.Add(info);
                    }
                    idx++;
                }
            }
            else if (d.TryGetProperty("Id", out var _))
            {
                var (info, webPartId) = ParseWebPartElement(d, 0);
                if (info != null)
                {
                    if (string.IsNullOrWhiteSpace(info.ContentEditorHtml) && !string.IsNullOrEmpty(webPartId) && !string.IsNullOrEmpty(formDigest))
                    {
                        var contentFromExport = await ExportWebPartAndExtractContentAsync(client, serverRelativePageUrl, webPartId, formDigest, analysisSiteSlug, pageSlug, 0, cancellationToken).ConfigureAwait(false);
                        if (!string.IsNullOrWhiteSpace(contentFromExport))
                            info = info with { ContentEditorHtml = contentFromExport };
                    }
                    list.Add(info);
                }
            }
        }
        catch
        {
            // Return what we have
        }

        return list;
    }

    /// <summary>
    /// POSTs to ExportWebPart to get web part XML, saves response to Analysis, and extracts Content/Text from the XML.
    /// </summary>
    private static async Task<string?> ExportWebPartAndExtractContentAsync(
        HttpClient client,
        string serverRelativePageUrl,
        string webPartId,
        string formDigest,
        string? analysisSiteSlug,
        string pageSlug,
        int webPartIndex,
        CancellationToken cancellationToken)
    {
        var encoded = Uri.EscapeDataString(serverRelativePageUrl);
        var url = $"_api/web/GetFileByServerRelativeUrl('{encoded}')/GetLimitedWebPartManager({SharedScope})/ExportWebPart";
        string? responseBody = null;
        int statusCode = 0;
        try
        {
            using var content = new StringContent("{\"webPartId\":\"" + webPartId + "\"}", System.Text.Encoding.UTF8, "application/json");
            var request = new HttpRequestMessage(HttpMethod.Post, url) { Content = content };
            request.Headers.TryAddWithoutValidation("X-RequestDigest", formDigest);
            request.Headers.TryAddWithoutValidation("Accept", "application/json;odata=nometadata");
            var response = await client.SendAsync(request, cancellationToken).ConfigureAwait(false);
            statusCode = (int)response.StatusCode;
            responseBody = await response.Content.ReadAsStringAsync(cancellationToken).ConfigureAwait(false);
            if (!response.IsSuccessStatusCode)
            {
                if (!string.IsNullOrEmpty(analysisSiteSlug))
                    AnalysisWriter.Write(analysisSiteSlug, $"{pageSlug}.webpart_{webPartIndex}.export.json", System.Text.Json.JsonSerializer.Serialize(new { error = true, statusCode, body = responseBody }));
                return null;
            }
            if (!string.IsNullOrEmpty(analysisSiteSlug))
                AnalysisWriter.Write(analysisSiteSlug, $"{pageSlug}.webpart_{webPartIndex}.export.json", responseBody);
            return ExtractContentFromExportWebPartResponse(responseBody);
        }
        catch (Exception ex)
        {
            if (!string.IsNullOrEmpty(analysisSiteSlug))
                AnalysisWriter.Write(analysisSiteSlug, $"{pageSlug}.webpart_{webPartIndex}.export.json", System.Text.Json.JsonSerializer.Serialize(new { error = true, exception = ex.Message, statusCode, body = responseBody ?? "" }));
            return null;
        }
    }

    private static string? ExtractContentFromExportWebPartResponse(string responseBody)
    {
        if (string.IsNullOrWhiteSpace(responseBody))
            return null;
        var trimmed = responseBody.Trim();
        if (trimmed.StartsWith("<", StringComparison.Ordinal))
            return ExtractContentOrTextFromWebPartXml(trimmed);
        try
        {
            using var doc = JsonDocument.Parse(responseBody);
            if (doc.RootElement.TryGetProperty("d", out var d))
            {
                if (d.ValueKind == JsonValueKind.String)
                    return ExtractContentOrTextFromWebPartXml(d.GetString());
                foreach (var name in new[] { "value", "ExportWebPart", "Value" })
                {
                    if (d.TryGetProperty(name, out var v))
                    {
                        var s = v.GetString();
                        if (!string.IsNullOrWhiteSpace(s) && s.TrimStart().StartsWith("<", StringComparison.Ordinal))
                            return ExtractContentOrTextFromWebPartXml(s);
                    }
                }
                foreach (var prop in d.EnumerateObject())
                {
                    if (prop.Value.ValueKind == JsonValueKind.String)
                    {
                        var s = prop.Value.GetString();
                        if (!string.IsNullOrWhiteSpace(s) && s.Contains("<") && s.Contains("Content", StringComparison.Ordinal))
                            return ExtractContentOrTextFromWebPartXml(s);
                    }
                }
            }
        }
        catch { }
        return null;
    }

    private static (ClassicWebPartInfo? Info, string? WebPartId) ParseWebPartElement(JsonElement wp, int zoneIndex)
    {
        var zoneId = wp.TryGetProperty("ZoneId", out var z) ? z.GetString() ?? "" : "";
        if (string.IsNullOrEmpty(zoneId) && wp.TryGetProperty("ZoneLabel", out var zl))
            zoneId = zl.GetString() ?? "";

        var webPart = default(JsonElement);
        if (!wp.TryGetProperty("WebPart", out webPart) && !wp.TryGetProperty("Webpart", out webPart))
            return (null, null);

        var title = webPart.TryGetProperty("Title", out var t) ? t.GetString() ?? "" : "";
        var wpType = GetWebPartType(wp, webPart);

        var webPartId = wp.TryGetProperty("Id", out var idEl) ? idEl.GetString() : null;

        // Extract content from CEWP or any web part that has Content/Text in expanded Properties (when not deferred)
        string? contentHtml = ExtractContentFromWebPart(webPart, ref wpType);
        string? internalSummary = ExtractInternalContentOrSummary(wp, webPart, wpType);

        return (new ClassicWebPartInfo(zoneId, zoneIndex, title, wpType, contentHtml, internalSummary), webPartId);
    }

    private static readonly string[] GenericTypePatterns = { "SP.WebParts.WebPart", "WebPart", "WebPartDefinition", "SP.WebPartDefinition", "Microsoft.SharePoint.WebPartPages.WebPart", "System.Web.UI.WebControls.WebParts.WebPart" };

    private static bool IsGenericWebPartType(string? t)
    {
        if (string.IsNullOrWhiteSpace(t)) return true;
        var u = t.Trim();
        foreach (var g in GenericTypePatterns)
            if (u.Equals(g, StringComparison.OrdinalIgnoreCase) || u.EndsWith("." + g, StringComparison.OrdinalIgnoreCase))
                return true;
        return false;
    }

    private static string ToFriendlyWebPartType(string? typeNameOrAssembly)
    {
        if (string.IsNullOrWhiteSpace(typeNameOrAssembly)) return "Web Part";
        var u = typeNameOrAssembly.Trim();
        if (u.Contains("ContentEditor", StringComparison.OrdinalIgnoreCase)) return "Content Editor";
        if (u.Contains("ListViewWebPart", StringComparison.OrdinalIgnoreCase) || u.Contains("XsltListView", StringComparison.OrdinalIgnoreCase)) return "List View";
        if (u.Contains("ScriptEditor", StringComparison.OrdinalIgnoreCase)) return "Script Editor";
        if (u.Contains("TabWebPart", StringComparison.OrdinalIgnoreCase)) return "Tabbed Web Part";
        if (u.Contains("ImageWebPart", StringComparison.OrdinalIgnoreCase) || u.Contains("ImageViewer", StringComparison.OrdinalIgnoreCase)) return "Image";
        if (u.Contains("XmlWebPart", StringComparison.OrdinalIgnoreCase)) return "XML";
        if (u.Contains("PageViewer", StringComparison.OrdinalIgnoreCase)) return "Page Viewer";
        if (u.Contains("Silverlight", StringComparison.OrdinalIgnoreCase)) return "Silverlight";
        var last = u.Split('.', ',', ';').LastOrDefault();
        if (!string.IsNullOrWhiteSpace(last) && !IsGenericWebPartType(last)) return last!.Trim();
        return "Web Part";
    }

    private static string GetWebPartType(JsonElement definition, JsonElement webPart)
    {
        string? fromAssembly = null;
        if (webPart.TryGetProperty("Assembly", out var a) || definition.TryGetProperty("Assembly", out a))
        {
            var assem = a.GetString() ?? "";
            if (webPart.TryGetProperty("TypeName", out var tn) || definition.TryGetProperty("TypeName", out tn))
            {
                var typeName = tn.GetString() ?? "";
                if (!string.IsNullOrWhiteSpace(typeName))
                    fromAssembly = ToFriendlyWebPartType(typeName);
                if (fromAssembly == "Web Part" && !string.IsNullOrWhiteSpace(assem))
                    fromAssembly = ToFriendlyWebPartType(assem);
            }
            else if (!string.IsNullOrWhiteSpace(assem))
                fromAssembly = ToFriendlyWebPartType(assem);
        }
        if (!string.IsNullOrWhiteSpace(fromAssembly) && fromAssembly != "Web Part")
            return fromAssembly;

        // Only use inner WebPart for Type/__metadata (definition wrapper has Type=WebPartDefinition which we ignore)
        foreach (var key in new[] { "Type", "WebPartType", "TypeName", "WebPartTypeName" })
        {
            if (webPart.TryGetProperty(key, out var prop))
            {
                var s = prop.GetString()?.Trim();
                if (!string.IsNullOrWhiteSpace(s) && !IsGenericWebPartType(s))
                    return ToFriendlyWebPartType(s);
            }
        }
        if (webPart.TryGetProperty("__metadata", out var meta) && meta.TryGetProperty("type", out var metaType))
        {
            var s = metaType.GetString()?.Trim();
            if (!string.IsNullOrWhiteSpace(s) && !IsGenericWebPartType(s))
                return ToFriendlyWebPartType(s);
        }
        var fromXml = GetWebPartTypeFromDefinitionXml(webPart) ?? GetWebPartTypeFromDefinitionXml(definition);
        if (!string.IsNullOrWhiteSpace(fromXml) && !IsGenericWebPartType(fromXml))
            return ToFriendlyWebPartType(fromXml);
        return "Web Part";
    }

    private static string? GetWebPartTypeFromDefinitionXml(JsonElement el)
    {
        string? xml = null;
        if (el.TryGetProperty("Properties", out var p) && p.ValueKind == JsonValueKind.String) xml = p.GetString();
        if (string.IsNullOrWhiteSpace(xml) && el.TryGetProperty("Definition", out var d)) xml = d.GetString();
        if (string.IsNullOrWhiteSpace(xml)) return null;
        try
        {
            var doc = XDocument.Parse(xml);
            var typeName = doc.Descendants().FirstOrDefault(e => e.Name.LocalName == "TypeName")?.Value?.Trim();
            if (!string.IsNullOrWhiteSpace(typeName)) return typeName;
            var root = doc.Root?.Name.LocalName;
            if (!string.IsNullOrWhiteSpace(root)) return root;
        }
        catch { }
        return null;
    }

    private static string? ExtractInternalContentOrSummary(JsonElement definition, JsonElement webPart, string wpType)
    {
        var sb = new List<string>();

        foreach (var el in new[] { webPart, definition })
        {
            if (el.TryGetProperty("Properties", out var p))
            {
                if (p.ValueKind == JsonValueKind.Object)
                {
                    foreach (var prop in p.EnumerateObject())
                    {
                        var key = prop.Name;
                        if (key.Equals("Content", StringComparison.OrdinalIgnoreCase) || key.Equals("Text", StringComparison.OrdinalIgnoreCase))
                        {
                            var v = prop.Value.GetString();
                            if (!string.IsNullOrWhiteSpace(v)) sb.Add(v.Length <= 300 ? v : v[..300] + "…");
                        }
                        else if (key.Equals("ListName", StringComparison.OrdinalIgnoreCase) || key.Equals("ListId", StringComparison.OrdinalIgnoreCase) || key.Equals("ViewId", StringComparison.OrdinalIgnoreCase) || key.Equals("ViewName", StringComparison.OrdinalIgnoreCase) || key.Equals("ImageLink", StringComparison.OrdinalIgnoreCase) || key.Equals("ContentLink", StringComparison.OrdinalIgnoreCase) || key.Equals("TitleUrl", StringComparison.OrdinalIgnoreCase) || key.Equals("Description", StringComparison.OrdinalIgnoreCase) || key.Equals("ListTitle", StringComparison.OrdinalIgnoreCase))
                        {
                            var v = prop.Value.GetString();
                            if (!string.IsNullOrWhiteSpace(v) && v.Length < 500) sb.Add($"{key}: {v}");
                        }
                    }
                }
                else if (p.ValueKind == JsonValueKind.String)
                {
                    var xml = p.GetString();
                    if (!string.IsNullOrWhiteSpace(xml))
                    {
                        var fromXml = ExtractInternalContentFromXml(xml);
                        if (!string.IsNullOrWhiteSpace(fromXml)) sb.Add(fromXml);
                    }
                }
            }
        }

        if (sb.Count > 0) return string.Join(" | ", sb);

        string? definitionXml = null;
        if (webPart.TryGetProperty("Properties", out var px) && px.ValueKind == JsonValueKind.String) definitionXml = px.GetString();
        if (string.IsNullOrWhiteSpace(definitionXml) && webPart.TryGetProperty("Definition", out var dx)) definitionXml = dx.GetString();
        if (string.IsNullOrWhiteSpace(definitionXml) && definition.TryGetProperty("Definition", out var defx)) definitionXml = defx.GetString();
        if (!string.IsNullOrWhiteSpace(definitionXml))
        {
            var content = ExtractContentOrTextFromWebPartXml(definitionXml);
            if (!string.IsNullOrWhiteSpace(content)) return content.Length <= 300 ? content : content[..300] + "…";
        }
        return null;
    }

    private static string? ExtractInternalContentFromXml(string xml)
    {
        try
        {
            var doc = XDocument.Parse(xml);
            var sb = new List<string>();
            foreach (var name in new[] { "ListName", "ListId", "ViewId", "ViewName", "ImageLink", "ContentLink", "TitleUrl", "Description", "ListTitle" })
            {
                var el = doc.Descendants().FirstOrDefault(e => e.Name.LocalName == name || (e.Name.LocalName == "property" && (e.Attribute("name")?.Value ?? "").Equals(name, StringComparison.OrdinalIgnoreCase)));
                var val = el?.Value?.Trim();
                if (string.IsNullOrWhiteSpace(val) && el != null)
                    val = string.Concat(el.Nodes().Select(n => n is XCData c ? c.Value : n.ToString())).Trim();
                if (!string.IsNullOrWhiteSpace(val) && val.Length < 500)
                    sb.Add($"{name}: {val}");
            }
            if (sb.Count > 0) return string.Join(" | ", sb);
        }
        catch { }
        return null;
    }

    private static bool IsContentEditorWebPart(JsonElement webPart, ref string wpType)
    {
        if (webPart.TryGetProperty("Type", out var t))
            wpType = t.GetString() ?? wpType;
        if (webPart.TryGetProperty("WebPartType", out var wpt))
            wpType = wpt.GetString() ?? wpType;
        if (webPart.TryGetProperty("Assembly", out var a))
        {
            var assem = a.GetString() ?? "";
            if (assem.Contains("ContentEditor", StringComparison.OrdinalIgnoreCase) || assem.Contains("Microsoft.SharePoint.WebPartPages.ContentEditorWebPart", StringComparison.OrdinalIgnoreCase))
            {
                if (string.IsNullOrEmpty(wpType)) wpType = "Content Editor";
                return true;
            }
        }
        if (wpType.IndexOf("Content Editor", StringComparison.OrdinalIgnoreCase) >= 0)
            return true;
        return false;
    }

    /// <summary>
    /// Extracts content from CEWP, plain text, script editor, or any web part with Content/Text in Properties or definition XML.
    /// </summary>
    private static string? ExtractContentFromWebPart(JsonElement webPart, ref string wpType)
    {
        if (IsContentEditorWebPart(webPart, ref wpType))
            return ExtractContentFromPropertiesOrDefinition(webPart);

        // Try to get content from any web part (plain text, script editor, etc.)
        var content = ExtractContentFromPropertiesOrDefinition(webPart);
        if (!string.IsNullOrWhiteSpace(content))
            return content;

        // Try XML for Content or Text element
        if (webPart.TryGetProperty("Properties", out var props) && props.ValueKind == JsonValueKind.String)
            return ExtractContentOrTextFromWebPartXml(props.GetString());
        if (webPart.TryGetProperty("Definition", out var def))
            return ExtractContentOrTextFromWebPartXml(def.GetString());
        return null;
    }

    private static string? ExtractContentFromPropertiesOrDefinition(JsonElement webPart)
    {
        if (webPart.TryGetProperty("Properties", out var props))
        {
            if (props.ValueKind == JsonValueKind.String)
            {
                var xml = props.GetString();
                return ExtractContentOrTextFromWebPartXml(xml);
            }
            if (props.TryGetProperty("Content", out var c))
                return c.GetString();
            if (props.TryGetProperty("Text", out var t))
                return t.GetString();
        }
        if (webPart.TryGetProperty("Definition", out var def))
            return ExtractContentOrTextFromWebPartXml(def.GetString());
        return null;
    }

    /// <summary>
    /// Extracts Content or Text from web part definition XML (CEWP, plain text, script editor, etc.).
    /// </summary>
    private static string? ExtractContentOrTextFromWebPartXml(string? xml)
    {
        if (string.IsNullOrWhiteSpace(xml)) return null;
        try
        {
            var doc = XDocument.Parse(xml);
            foreach (var name in new[] { "Content", "Text" })
            {
                var el = doc.Descendants().FirstOrDefault(e =>
                    string.Equals(e.Name.LocalName, name, StringComparison.OrdinalIgnoreCase) ||
                    (e.Name.LocalName == "property" && (e.Attribute("name")?.Value ?? "").Equals(name, StringComparison.OrdinalIgnoreCase)));
                if (el != null)
                {
                    var value = el.Value?.Trim();
                    if (string.IsNullOrEmpty(value))
                        value = string.Concat(el.Nodes().Select(n => n is XCData c ? c.Value : n.ToString())).Trim();
                    if (!string.IsNullOrWhiteSpace(value))
                        return value;
                }
            }
            return null;
        }
        catch
        {
            return null;
        }
    }
}
