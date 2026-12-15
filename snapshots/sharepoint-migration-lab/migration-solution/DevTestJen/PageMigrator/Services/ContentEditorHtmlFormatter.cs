using System.Text.RegularExpressions;

namespace PageMigrator.Services;

/// <summary>
/// Formats Content Editor Web Part HTML for use in modern text web parts (rich text). Keeps safe structure and formatting.
/// </summary>
public static class ContentEditorHtmlFormatter
{
    private static readonly Regex StripScript = new(@"<script\b[^>]*>[\s\S]*?</script>", RegexOptions.IgnoreCase);
    private static readonly Regex StripStyle = new(@"<style\b[^>]*>[\s\S]*?</style>", RegexOptions.IgnoreCase);
    private static readonly Regex StripOnEvent = new(@"\s+on\w+\s*=\s*[""'][^""']*[""']", RegexOptions.IgnoreCase);
    private static readonly Regex StripJavascript = new(@"javascript\s*:", RegexOptions.IgnoreCase);

    /// <summary>
    /// Sanitizes and formats CEWP HTML for modern rich text: keeps paragraphs, lists, links, bold/italic, headings; strips script/style and event handlers.
    /// </summary>
    public static string FormatForModernText(string? html)
    {
        if (string.IsNullOrWhiteSpace(html))
            return string.Empty;

        var s = html;
        s = StripScript.Replace(s, "");
        s = StripStyle.Replace(s, "");
        s = StripOnEvent.Replace(s, "");
        s = StripJavascript.Replace(s, "");

        /*
        s = System.Net.WebUtility.HtmlDecode(s);
        s = s.Replace("\r\n", "\n").Replace("\r", "\n");
        s = Regex.Replace(s, @"\n{3,}", "\n\n");
        s = s.Trim();
        */

        s = System.Net.WebUtility.HtmlDecode(s);

        // Clean up hidden/legacy whitespace artifacts from classic pages.
        // \u200B = zero-width space
        // \uFEFF = zero-width no-break space / BOM
        // \u00A0 = non-breaking space, which Jen wants turned into a normal space
        s = s.Replace("\u200B", "");
        s = s.Replace("\uFEFF", "");
        s = s.Replace("\u00A0", " ");

        s = s.Replace("\r\n", "\n").Replace("\r", "\n");
        s = Regex.Replace(s, @"\n{3,}", "\n\n");
        s = s.Trim();


        if (string.IsNullOrWhiteSpace(s))
            return string.Empty;

        return s;
    }
}
