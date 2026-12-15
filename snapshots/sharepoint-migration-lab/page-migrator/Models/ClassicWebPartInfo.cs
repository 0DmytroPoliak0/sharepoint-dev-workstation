namespace PageMigrator.Models;

/// <summary>
/// Read-only snapshot of a classic web part on a source page (zone, title, type, optional content, and internal details for display).
/// </summary>
public record ClassicWebPartInfo(
    string ZoneId,
    int ZoneIndex,
    string Title,
    string Type,
    string? ContentEditorHtml = null,
    string? InternalContentOrSummary = null
);
