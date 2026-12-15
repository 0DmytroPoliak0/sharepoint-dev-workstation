namespace PageMigrator.Configuration;

/// <summary>
/// SharePoint 2016 (on-premises) connection settings.
/// </summary>
public class SharePoint2016Settings
{
    public const string SectionName = "SharePoint2016";

    /// <summary>Source site collection URLs (site or web root, e.g. https://sp2016/sites/YourSite). </summary>
    public List<string> SiteUrls { get; set; } = new();

    /// <summary>Use Windows (NTLM/Kerberos) authentication. If false, use UserName/Password/Domain. </summary>
    public bool UseWindowsAuth { get; set; } = true;

    /// <summary>User name for non-Windows auth (or when UseWindowsAuth is false). </summary>
    public string? UserName { get; set; }

    /// <summary>Password. Prefer storing in User Secrets or environment variables. </summary>
    public string? Password { get; set; }

    /// <summary>Domain for the user (optional). </summary>
    public string? Domain { get; set; }
}

/// <summary>
/// SharePoint Online connection settings.
/// </summary>
public class SharePointOnlineSettings
{
    public const string SectionName = "SharePointOnline";

    /// <summary>Full site URL, e.g. https://example.sharepoint.com/sites/sample-f4c39056 </summary>
    public string SiteUrl { get; set; } = string.Empty;

    /// <summary>Azure AD app (client) ID for authentication. Use PnP Management Shell ID or your own app registration. </summary>
    public string? ClientId { get; set; }

    /// <summary>User principal name, e.g. user-485944ce@example.org </summary>
    public string? UserName { get; set; }

    /// <summary>Password. Prefer storing in User Secrets or environment variables. </summary>
    public string? Password { get; set; }

    /// <summary>Optional redirect URL for the Azure AD app (e.g. https://localhost). </summary>
    public string? RedirectUrl { get; set; }
}
