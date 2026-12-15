namespace PageMigrator.Models;

/// <summary>
/// A single quick link (title + URL), e.g. from list item fields like OwlGenericPageRL1 (SP.FieldUrlValue).
/// </summary>
public record QuickLinkItem(string Title, string Url);
