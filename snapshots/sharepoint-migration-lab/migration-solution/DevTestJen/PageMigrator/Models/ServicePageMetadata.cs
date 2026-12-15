namespace PageMigrator.Models;

/// <summary>
/// Service-page-specific source metadata copied from classic Bonzai fields.
/// This is separate from SourcePageMetadata, which is only used for mapping.
/// </summary>
public record ServicePageMetadata(
    string? Phone = null,
    string? TollFree = null,
    string? Fax = null,
    string? Email = null,
    string? Hours = null,
    string? HelpsWithHtml = null,
    string? AddressHtml = null,
    string? ContentHtml = null,

    // Leaders is a people field on the destination Contact page, so we keep
    // user identity data rather than flattening it to plain text only.
    IReadOnlyList<ServicePageLeader>? Leaders = null
);
