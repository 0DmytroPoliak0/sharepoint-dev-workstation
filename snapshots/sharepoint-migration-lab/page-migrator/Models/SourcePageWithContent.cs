using PageMigrator.Models;

namespace PageMigrator.Models;

/// <summary>
/// A source page plus its web part definition, optional list-item body (wiki/publishing content), and quick links from list item URL fields. Used for migration; source is never modified.
/// </summary>
public record SourcePageWithContent(
    PageInfo Page,
    string SourceSiteRoot,
    IReadOnlyList<ClassicWebPartInfo> WebParts,
    string? PageBodyHtml = null,
    IReadOnlyList<QuickLinkItem>? QuickLinks = null
);
