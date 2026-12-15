using PageMigrator.Models;
using PageMigrator.Configuration;

namespace PageMigrator.Models;

/// <summary>
/// A source page plus its web part definition, optional list-item body (wiki/publishing content), and quick links from list item URL fields. Used for migration; source is never modified.
/// </summary>
/// <summary>
/// A source page plus everything we extracted from it for migration.
/// We carry this object from source analysis into destination page creation.
/// </summary>
/// 
public record SourcePageWithContent(
    PageInfo Page,
    string SourceSiteRoot,
    IReadOnlyList<ClassicWebPartInfo> WebParts,
    string? PageBodyHtml = null,
    IReadOnlyList<QuickLinkItem>? QuickLinks = null,
    SourcePageMetadata? Metadata = null,
    PageMappingSettings? ResolvedMapping = null,

    // Service-page-specific fields such as phone/email/hours.
    // These are used only when the destination page is a Contact page.
    ServicePageMetadata? ServiceMetadata = null
);

/* old
public record SourcePageWithContent(
    PageInfo Page,
    string SourceSiteRoot,
    IReadOnlyList<ClassicWebPartInfo> WebParts,
    string? PageBodyHtml = null,
    IReadOnlyList<QuickLinkItem>? QuickLinks = null,
    SourcePageMetadata? Metadata = null,
    PageMappingSettings? ResolvedMapping = null
);
*/
