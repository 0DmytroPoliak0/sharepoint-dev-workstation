using PageMigrator.Configuration;
using PageMigrator.Models;

namespace PageMigrator.Services;

public static class PageMappingResolver
{
    /*
    public static PageMappingSettings Resolve(
        SourcePageMetadata metadata,
        IReadOnlyCollection<PageMappingSettings> mappings)
    {
        if (metadata == null)
            throw new ArgumentNullException(nameof(metadata));

        var match = mappings.FirstOrDefault(m =>
            string.Equals(m.SourcePageLayout, metadata.PageLayoutName, StringComparison.OrdinalIgnoreCase) &&
            string.Equals(m.SourceContentType, metadata.ContentTypeName, StringComparison.OrdinalIgnoreCase));

        if (match == null)
        {
            throw new InvalidOperationException(
                $"No page mapping found for layout '{metadata.PageLayoutName}' and content type '{metadata.ContentTypeName}'.");
        }

        return match;
    }
    */
    public static PageMappingSettings Resolve(
        SourcePageMetadata metadata,
        IReadOnlyCollection<PageMappingSettings> mappings)
    {
        if (metadata == null)
            throw new ArgumentNullException(nameof(metadata));

        var pageLayoutName = metadata.PageLayoutName?.Trim() ?? string.Empty;
        var contentTypeName = metadata.ContentTypeName?.Trim() ?? string.Empty;

        // Keep strict matching for normal page types.
        // This preserves the current behavior for Generic and Service pages.
        var exactMatch = mappings.FirstOrDefault(m =>
            string.Equals(m.SourcePageLayout, pageLayoutName, StringComparison.OrdinalIgnoreCase) &&
            string.Equals(m.SourceContentType, contentTypeName, StringComparison.OrdinalIgnoreCase));

        if (exactMatch != null)
            return exactMatch;

        // Landing pages are special.
        // to map to our modern Landing page template, even when the
        // full source layout name varies.
        //
        // For this fallback rule, we allow a mapping whose content type
        // is blank, which means "ignore content type for this rule".
        var landingPrefixMatch = mappings.FirstOrDefault(m =>
            pageLayoutName.StartsWith("Landing Page", StringComparison.OrdinalIgnoreCase) &&
            m.SourcePageLayout.StartsWith("Landing Page", StringComparison.OrdinalIgnoreCase) &&
            string.IsNullOrWhiteSpace(m.SourceContentType));

        if (landingPrefixMatch != null)
            return landingPrefixMatch;

        throw new InvalidOperationException(
            $"No page mapping found for layout '{metadata.PageLayoutName}' and content type '{metadata.ContentTypeName}'.");
    }

}
