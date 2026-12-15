namespace PageMigrator.Models;

/// <summary>
/// Read-only snapshot of a classic web part on a source page.
/// TargetUrl is used for things like document library/list web parts where
/// reviewers need the original destination URL, not just the web part title.
/// </summary>
public record ClassicWebPartInfo(
    string ZoneId,
    int ZoneIndex,
    string Title,
    string Type,
    string? ContentEditorHtml = null,
    string? InternalContentOrSummary = null,

    // Keep the original web part target URL when SharePoint exposes one
    // (for example TitleUrl on a document library web part).
    string? TargetUrl = null,

    // This matches the classic placeholder GUID like div_56d539d5-...
    // and lets us match rendered HTML back to the correct web part.
    string? WebPartId = null,

    // When a Bonzai tabbed web part is really acting as an accordion,
    // keep the ordered list of accordion item titles so we can recreate
    // them as separate collapsible sections on the modern page.
    IReadOnlyList<string>? AccordionItemTitles = null
);
