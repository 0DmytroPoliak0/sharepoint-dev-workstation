using System.Text.RegularExpressions;

namespace PageMigrator.Services;

/// <summary>
/// Writes raw source analysis data to the Analysis subfolder of the project for inspection before parsing.
/// </summary>
public static class AnalysisWriter
{
    private static readonly Lazy<string> AnalysisRoot = new(() =>
    {
        var dir = Path.Combine(Directory.GetCurrentDirectory(), "Analysis");
        if (!Directory.Exists(dir))
            Directory.CreateDirectory(dir);
        return dir;
    });

    /// <summary>
    /// Returns a filesystem-safe slug from a URL or path (e.g. "https://pulse/sites/x" -> "pulse_sites_x").
    /// </summary>
    public static string SanitizeSlug(string? urlOrPath)
    {
        if (string.IsNullOrWhiteSpace(urlOrPath)) return "unknown";
        var u = urlOrPath.Trim();
        try
        {
            if (u.StartsWith("http", StringComparison.OrdinalIgnoreCase))
            {
                var uri = new Uri(u);
                u = uri.Host + uri.AbsolutePath;
            }
        }
        catch { }
        u = u.TrimStart('/').Replace("\\", "/");
        u = Regex.Replace(u, @"[^\w\-./]", "_");
        u = Regex.Replace(u, @"_+", "_").Trim('_');
        return string.IsNullOrEmpty(u) ? "unknown" : u;
    }

    /// <summary>
    /// Returns a safe filename from a server-relative path (e.g. "/sites/x/Pages/p.aspx" -> "sites_x_Pages_p.aspx").
    /// </summary>
    public static string SlugFromPagePath(string? serverRelativePath)
    {
        if (string.IsNullOrWhiteSpace(serverRelativePath)) return "unknown";
        var p = serverRelativePath.Trim().TrimStart('/').Replace("/", "_");
        p = Regex.Replace(p, @"[^\w\-.]", "_");
        p = Regex.Replace(p, @"_+", "_").Trim('_');
        return string.IsNullOrEmpty(p) ? "unknown" : p;
    }

    /// <summary>
    /// Ensures Analysis folder exists and returns its path.
    /// </summary>
    public static string EnsureAnalysisFolder() => AnalysisRoot.Value;

    /// <summary>
    /// Writes raw content to Analysis/{siteSlug}/{fileName}. Creates subfolder if needed.
    /// </summary>
    public static void Write(string siteSlug, string fileName, string content)
    {
        if (string.IsNullOrEmpty(content)) return;
        var root = AnalysisRoot.Value;
        var slug = SanitizeSlug(siteSlug);
        var dir = Path.Combine(root, slug);
        if (!Directory.Exists(dir))
            Directory.CreateDirectory(dir);
        var path = Path.Combine(dir, fileName);
        try
        {
            File.WriteAllText(path, content, System.Text.Encoding.UTF8);
        }
        catch
        {
            // Best effort; don't fail the run
        }
    }
}
