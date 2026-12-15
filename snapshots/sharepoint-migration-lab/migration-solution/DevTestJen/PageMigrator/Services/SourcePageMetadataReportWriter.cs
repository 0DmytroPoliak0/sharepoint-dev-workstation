using System.Text;
using PageMigrator.Models;

namespace PageMigrator.Services;

/// <summary>
/// Writes a compact CSV report of source page metadata to help validate page-layout and content-type mappings.
/// </summary>
public static class SourcePageMetadataReportWriter
{
    private const string ReportFileName = "source-page-metadata-report.csv";

    public static string Write(IReadOnlyList<SourcePageWithContent> sourcePages)
    {
        var analysisRoot = AnalysisWriter.EnsureAnalysisFolder();
        var reportPath = Path.Combine(analysisRoot, ReportFileName);

        var csv = new StringBuilder();
        csv.AppendLine("SourceSiteRoot,FileName,Title,SourcePageLayout,SourcePageLayoutUrl,SourceContentTypeName,SourceContentTypeId");

        foreach (var item in sourcePages.OrderBy(p => p.SourceSiteRoot).ThenBy(p => p.Page.FileName))
        {
            var metadata = item.Metadata;
            csv.AppendLine(string.Join(",",
                Escape(item.SourceSiteRoot),
                Escape(item.Page.FileName),
                Escape(item.Page.Title),
                Escape(metadata?.PageLayoutName),
                Escape(metadata?.PageLayoutUrl),
                Escape(metadata?.ContentTypeName),
                Escape(metadata?.ContentTypeId)));
        }

        File.WriteAllText(reportPath, csv.ToString(), Encoding.UTF8);
        return reportPath;
    }

    private static string Escape(string? value)
    {
        if (string.IsNullOrEmpty(value))
            return "";

        var escaped = value.Replace("\"", "\"\"");
        if (escaped.Contains(',') || escaped.Contains('"') || escaped.Contains('\n') || escaped.Contains('\r'))
            return $"\"{escaped}\"";

        return escaped;
    }
}
