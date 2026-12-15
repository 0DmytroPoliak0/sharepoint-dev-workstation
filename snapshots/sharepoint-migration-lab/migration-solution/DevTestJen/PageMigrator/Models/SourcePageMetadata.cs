namespace PageMigrator.Models;

/// <summary>
/// Source SharePoint 2016 page metadata used for template/content-type mapping.
/// </summary>
public record SourcePageMetadata(
    string? ContentTypeName = null,
    string? ContentTypeId = null,
    string? PageLayoutName = null,
    string? PageLayoutUrl = null
);
