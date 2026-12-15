namespace PageMigrator.Models;

/// <summary>
/// Result of reading a page list item: body HTML (wiki/publishing content), source page metadata,
/// and any link fields (e.g. SP.FieldUrlValue) for Quick Links.
/// </summary>
/// 
public record PageListItemResult(
    string? BodyHtml,
    IReadOnlyList<QuickLinkItem> QuickLinks,
    SourcePageMetadata? Metadata = null,
    ServicePageMetadata? ServiceMetadata = null
);

/* old
public record PageListItemResult(
    string? BodyHtml,
    IReadOnlyList<QuickLinkItem> QuickLinks,
    SourcePageMetadata? Metadata = null
);
*/