using System.Net;
using PageMigrator.Configuration;

namespace PageMigrator.Auth;

/// <summary>
/// Authenticates to SharePoint 2016 (on-premises) for REST API calls.
/// Uses Windows (NTLM/Kerberos) or basic credentials from config.
/// For full CSOM on 2016 from .NET Core, consider a separate .NET Framework helper or REST-only usage.
/// </summary>
public static class SharePoint2016Auth
{
    /// <summary>
    /// Creates an <see cref="HttpClient"/> configured to authenticate to the SP 2016 site.
    /// Use this for REST calls (e.g. /_api/web, /_api/site/pages). Pass the site root URL for the target site.
    /// </summary>
    public static HttpClient CreateAuthenticatedClient(SharePoint2016Settings settings, string siteUrl)
    {
        if (string.IsNullOrWhiteSpace(siteUrl))
            throw new ArgumentException("Site URL is required.", nameof(siteUrl));

        var baseAddress = siteUrl.TrimEnd('/') + "/";
        var handler = new HttpClientHandler
        {
            UseDefaultCredentials = settings.UseWindowsAuth && string.IsNullOrWhiteSpace(settings.UserName),
        };

        if (!handler.UseDefaultCredentials)
        {
            var user = settings.UserName ?? string.Empty;
            var domain = settings.Domain;
            if (!string.IsNullOrWhiteSpace(domain) && !user.Contains('\\'))
                user = domain + "\\" + user;
            handler.Credentials = new NetworkCredential(
                settings.UserName ?? string.Empty,
                settings.Password ?? string.Empty,
                settings.Domain ?? string.Empty);
            handler.UseDefaultCredentials = false;
        }

        var client = new HttpClient(handler) { BaseAddress = new Uri(baseAddress) };
        client.DefaultRequestHeaders.TryAddWithoutValidation("Accept", "application/json;odata=verbose");
        return client;
    }

    /// <summary>
    /// Validates the connection by calling SP 2016 REST _api/web and reading title.
    /// </summary>
    public static async Task ValidateConnectionAsync(HttpClient client, CancellationToken cancellationToken = default)
    {
        var response = await client.GetAsync("_api/web?$select=Title", cancellationToken).ConfigureAwait(false);
        response.EnsureSuccessStatusCode();
    }
}
