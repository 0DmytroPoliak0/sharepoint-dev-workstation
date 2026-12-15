using Microsoft.SharePoint.Client;

namespace PageMigrator.Services;

/// <summary>
/// Cleanup for the destination SPO site only: deletes existing pages (except Home.aspx).
/// This class is the ONLY place in the app that modifies any SharePoint content. It is ever only called with
/// an SPO ClientContext (destination). Source (SP 2016) is never passed here and is never modified.
/// </summary>
public static class DestinationCleanup
{
    private const string SitePagesListTitle = "Site Pages";
    private static readonly StringComparison IgnoreCase = StringComparison.OrdinalIgnoreCase;

    /// <summary>
    /// Deletes each page in the destination Site Pages library, except Home.aspx.
    /// Only file items (not folders) are processed; items with null File are skipped.
    /// </summary>
    public static void DeleteExistingPagesExceptHome(ClientContext context)
    {
        var web = context.Web;
        var list = web.Lists.GetByTitle(SitePagesListTitle);
        context.Load(list, l => l.RootFolder.ServerRelativeUrl);

        // Query only files (FSObjType=0); folders (FSObjType=1) have no File and can cause null reference
        var query = new CamlQuery
        {
            ViewXml = "<View Scope='RecursiveAll'><Query><Where><Eq><FieldRef Name='FSObjType'/><Value Type='Integer'>0</Value></Eq></Where></Query><RowLimit>5000</RowLimit></View>"
        };
        var items = list.GetItems(query);
        context.Load(items, i => i.Include(it => it.Id, it => it["FileRef"], it => it["FileLeafRef"], it => it.File));
        context.ExecuteQuery();

        // Copy to list so we don't modify the collection while iterating (DeleteObject + ExecuteQuery invalidates the enumerator)
        var itemsToProcess = items.ToList();

        foreach (var item in itemsToProcess)
        {
            try
            {
                if (item.File == null)
                    continue;

                var fileLeafRef = item["FileLeafRef"]?.ToString() ?? "";
                var fileRef = item["FileRef"]?.ToString() ?? "";
                var fileName = !string.IsNullOrEmpty(fileLeafRef) ? fileLeafRef : System.IO.Path.GetFileName(fileRef);
                var templatesFolderPrefix = list.RootFolder.ServerRelativeUrl.TrimEnd('/') + "/Templates/";

                if (string.IsNullOrEmpty(fileName)) continue;
                if (fileName.Equals("Home.aspx", IgnoreCase)) continue;
                if (fileRef.StartsWith(templatesFolderPrefix, IgnoreCase)) continue;



                item.DeleteObject();
                context.ExecuteQuery();
            }
            catch (Exception)
            {
                // Skip this item and continue with others
            }
        }
    }

    public static int DeletePagesByFileName(ClientContext context, IReadOnlyCollection<string> fileNames)
    {
        if (fileNames.Count == 0)
            return 0;

        var requestedNames = fileNames
            .Where(name => !string.IsNullOrWhiteSpace(name))
            .Select(name => name.Trim())
            .Where(name => !name.Equals("Home.aspx", IgnoreCase))
            .ToHashSet(StringComparer.OrdinalIgnoreCase);

        if (requestedNames.Count == 0)
            return 0;

        var web = context.Web;
        var list = web.Lists.GetByTitle(SitePagesListTitle);
        context.Load(list, l => l.RootFolder.ServerRelativeUrl);

        var query = new CamlQuery
        {
            ViewXml = "<View Scope='RecursiveAll'><Query><Where><Eq><FieldRef Name='FSObjType'/><Value Type='Integer'>0</Value></Eq></Where></Query><RowLimit>5000</RowLimit></View>"
        };

        var items = list.GetItems(query);
        context.Load(items, i => i.Include(it => it.Id, it => it["FileRef"], it => it["FileLeafRef"], it => it.File));
        context.ExecuteQuery();

        var deleted = 0;
        var templatesFolderPrefix = list.RootFolder.ServerRelativeUrl.TrimEnd('/') + "/Templates/";

        foreach (var item in items.ToList())
        {
            var fileLeafRef = item["FileLeafRef"]?.ToString() ?? "";
            var fileRef = item["FileRef"]?.ToString() ?? "";
            var fileName = !string.IsNullOrEmpty(fileLeafRef) ? fileLeafRef : System.IO.Path.GetFileName(fileRef);

            if (string.IsNullOrWhiteSpace(fileName))
                continue;

            if (!requestedNames.Contains(fileName))
                continue;

            if (fileRef.StartsWith(templatesFolderPrefix, IgnoreCase))
                continue;

            item.DeleteObject();
            deleted++;
        }

        if (deleted > 0)
            context.ExecuteQuery();

        return deleted;
    }


}
