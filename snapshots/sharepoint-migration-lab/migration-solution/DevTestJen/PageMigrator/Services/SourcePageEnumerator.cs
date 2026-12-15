using System.Net;
using System.Text.Json;
using PageMigrator.Configuration;
using PageMigrator.Models;

namespace PageMigrator.Services;

/// <summary>
/// Enumerates pages from SharePoint 2016 (on-premises) via REST API. Read-only (GET requests only).
/// Does not modify source sites. Tries "Site Pages" and "Pages" (publishing) libraries.
/// </summary>
public static class SourcePageEnumerator
{
    private const int MaxItems = 5000;

    /// <summary>
    /// Gets the site root URL (strips /Pages/default.aspx, trailing path segments after the site).
    /// </summary>
    public static string GetSiteRoot(string url)
    {
        if (string.IsNullOrWhiteSpace(url)) return url;
        var u = url.TrimEnd('/');
        // Strip common page paths to get site/web root
        var pagesIdx = u.IndexOf("/Pages/", StringComparison.OrdinalIgnoreCase);
        if (pagesIdx > 0)
            u = u[..pagesIdx];
        var sitePagesIdx = u.IndexOf("/SitePages/", StringComparison.OrdinalIgnoreCase);
        if (sitePagesIdx > 0)
            u = u[..sitePagesIdx];
        return u.TrimEnd('/');
    }

    /// <summary>
    /// Enumerates pages from one SharePoint 2016 site using the given authenticated client.
    /// When analysis is enabled, raw REST responses are written to the Analysis folder.
    /// </summary>
    public static async Task<IReadOnlyList<PageInfo>> GetPagesAsync(HttpClient client, string siteUrl, CancellationToken cancellationToken = default)
    {
        var listNames = new[] { "Site Pages", "Pages" };
        foreach (var listName in listNames)
        {
            var list = await GetPagesFromListAsync(client, listName, siteUrl, cancellationToken).ConfigureAwait(false);
            if (list.Count > 0)
                return list;
        }
        return Array.Empty<PageInfo>();
    }

    private static async Task<IReadOnlyList<PageInfo>> GetPagesFromListAsync(HttpClient client, string listTitle, string siteUrl, CancellationToken cancellationToken = default)
    {
        var query = $"_api/web/lists/getbytitle('{Uri.EscapeDataString(listTitle)}')/items?$top={MaxItems}&$select=Id,Title,FileLeafRef,FileRef&$expand=File";
        var response = await client.GetAsync(query, cancellationToken).ConfigureAwait(false);
        if (!response.IsSuccessStatusCode)
            return Array.Empty<PageInfo>();

        var json = await response.Content.ReadAsStringAsync(cancellationToken).ConfigureAwait(false);
        var siteSlug = AnalysisWriter.SanitizeSlug(siteUrl);
        var safeListName = string.Join("_", listTitle.Split(Path.GetInvalidFileNameChars()));
        AnalysisWriter.Write(siteSlug, $"pages_{safeListName}.json", json);
        return ParsePageItems(json);
    }

    private static IReadOnlyList<PageInfo> ParsePageItems(string json)
    {
        try
        {
            using var doc = JsonDocument.Parse(json);
            var root = doc.RootElement;
            if (root.TryGetProperty("d", out var d) && d.TryGetProperty("results", out var results))
            {
                var list = new List<PageInfo>();
                foreach (var item in results.EnumerateArray())
                {
                    var id = item.TryGetProperty("ID", out var idProp) ? idProp.GetInt32() : (int?)null;
                    var title = item.TryGetProperty("Title", out var t) ? t.GetString() ?? "" : "";
                    var fileRef = item.TryGetProperty("FileRef", out var fr) ? fr.GetString() ?? "" : "";
                    var fileLeafRef = item.TryGetProperty("FileLeafRef", out var flr) ? flr.GetString() ?? "" : "";
                    if (string.IsNullOrEmpty(fileLeafRef) && item.TryGetProperty("File", out var file))
                    {
                        fileLeafRef = file.TryGetProperty("Name", out var fn) ? fn.GetString() ?? "" : "";
                        if (string.IsNullOrEmpty(fileRef) && file.TryGetProperty("ServerRelativeUrl", out var sru))
                            fileRef = sru.GetString() ?? "";
                    }
                    var name = !string.IsNullOrEmpty(fileLeafRef) ? fileLeafRef : System.IO.Path.GetFileName(fileRef);
                    list.Add(new PageInfo(title, name, fileRef, id));
                }
                return list;
            }
            if (root.TryGetProperty("d", out var d2) && d2.TryGetProperty("results", out var _) == false && d2.TryGetProperty("Id", out var _))
            {
                var single = d2;
                var id = single.TryGetProperty("ID", out var idProp) ? idProp.GetInt32() : (int?)null;
                var title = single.TryGetProperty("Title", out var t) ? t.GetString() ?? "" : "";
                var fileRef = single.TryGetProperty("FileRef", out var fr) ? fr.GetString() ?? "" : "";
                var fileLeafRef = single.TryGetProperty("FileLeafRef", out var flr) ? flr.GetString() ?? "" : "";
                var name = !string.IsNullOrEmpty(fileLeafRef) ? fileLeafRef : System.IO.Path.GetFileName(fileRef);
                return new List<PageInfo> { new PageInfo(title, name, fileRef, id) };
            }
        }
        catch
        {
            // Return empty on parse error
        }
        return Array.Empty<PageInfo>();
    }
}
