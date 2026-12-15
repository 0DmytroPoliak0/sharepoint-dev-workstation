namespace PageMigrator.Models;

/// <summary>
/// Minimal identity data for a Service page leader.
/// We keep both display text and identity fields because the destination
/// Contact Leaders column is a people field, not plain text.
/// </summary>
public record ServicePageLeader(
    int Id,
    string? Title = null,
    string? Email = null,
    string? LoginName = null
);
