using Microsoft.SharePoint.Client;
using PageMigrator.Models;

namespace PageMigrator.Services;

/// <summary>
/// Enumerates pages from SharePoint Online (Site Pages library) via CSOM.
/// </summary>
public static class DestinationPageEnumerator
{
    private const string SitePagesListTitle = "Site Pages";

    /// <summary>
    /// Gets all pages from the destination SPO site's Site Pages library.
    /// </summary>
    public static IReadOnlyList<PageInfo> GetPages(ClientContext context)
    {
        var web = context.Web;
        var list = web.Lists.GetByTitle(SitePagesListTitle);
        context.Load(list, l => l.Id, l => l.RootFolder.ServerRelativeUrl);

        var query = CamlQuery.CreateAllItemsQuery(5000);
        var items = list.GetItems(query);
        context.Load(items,
            i => i.Include(
                it => it.Id,
                it => it["Title"],
                it => it["FileLeafRef"],
                it => it["FileRef"]
            ));
        context.ExecuteQuery();

        var pages = new List<PageInfo>();
        foreach (var item in items)
        {
            var title = item["Title"]?.ToString() ?? "";
            var fileRef = item["FileRef"]?.ToString() ?? "";
            var fileLeafRef = item["FileLeafRef"]?.ToString() ?? "";
            var name = !string.IsNullOrEmpty(fileLeafRef) ? fileLeafRef : System.IO.Path.GetFileName(fileRef);
            pages.Add(new PageInfo(title, name, fileRef, item.Id));
        }
        return pages;
    }
}
