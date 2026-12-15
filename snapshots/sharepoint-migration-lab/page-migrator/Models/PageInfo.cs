namespace PageMigrator.Models;

/// <summary>
/// Lightweight info about a page for listing (source or destination).
/// </summary>
public record PageInfo(string Title, string FileName, string RelativeUrl, int? Id = null);
