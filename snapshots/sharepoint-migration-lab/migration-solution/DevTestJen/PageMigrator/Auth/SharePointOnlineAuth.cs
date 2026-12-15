using Microsoft.SharePoint.Client;
using PnP.Framework;
using PageMigrator.Configuration;
//new based on the migration script
using System.Diagnostics;

namespace PageMigrator.Auth;

/// <summary>
/// Creates and validates SharePoint Online (SPO) connection using PnP.Framework (works on .NET Core; CSOM .NET Standard does not expose SharePointOnlineCredentials).
/// </summary>
public static class SharePointOnlineAuth
{
    /// <summary>
    /// Creates a CSOM <see cref="ClientContext"/> for the given SPO site using settings.
    /// Uses PnP AuthenticationManager with username/password (Azure AD app required). For MFA use certificate or interactive login.
    /// </summary>
    /// 

    //previous

    /*
    public static ClientContext CreateContext(SharePointOnlineSettings settings)
    {
        if (string.IsNullOrWhiteSpace(settings.SiteUrl))
            throw new ArgumentException("SharePointOnline:SiteUrl is required.", nameof(settings));
        if (string.IsNullOrWhiteSpace(settings.ClientId))
            throw new ArgumentException("SharePointOnline:ClientId (Azure AD app ID) is required.", nameof(settings));
        if (string.IsNullOrWhiteSpace(settings.UserName) || string.IsNullOrWhiteSpace(settings.Password))
            throw new ArgumentException("SharePointOnline:UserName and Password are required.", nameof(settings));

        var password = new System.Security.SecureString();
        foreach (char c in settings.Password!)
            password.AppendChar(c);
        password.MakeReadOnly();

        var authManager = AuthenticationManager.CreateWithCredentials(
            settings.ClientId!,
            settings.UserName!,
            password,
            settings.RedirectUrl);

        return authManager.GetContext(settings.SiteUrl);
    }
    */
    
    // dima test version of auth

    public static ClientContext CreateContext(SharePointOnlineSettings settings)
    {
        if (string.IsNullOrWhiteSpace(settings.SiteUrl))
            throw new ArgumentException("SharePointOnline:SiteUrl is required.", nameof(settings));
        if (string.IsNullOrWhiteSpace(settings.ClientId))
            throw new ArgumentException("SharePointOnline:ClientId is required.", nameof(settings));
        if (string.IsNullOrWhiteSpace(settings.TenantId))
            throw new ArgumentException("SharePointOnline:TenantId is required.", nameof(settings));

        var authManager = AuthenticationManager.CreateWithInteractiveLogin(
            settings.ClientId!,
            (url, port) =>
            {
                Console.WriteLine();
                Console.WriteLine("Open this URL to sign in:");
                Console.WriteLine(url);
                Console.WriteLine();

                Process.Start(new ProcessStartInfo
                {
                    FileName = url,
                    UseShellExecute = true
                });
            },
            settings.TenantId!);

        return authManager.GetContext(settings.SiteUrl);
    }





    /// <summary>
    /// Executes a single request to validate the connection (e.g. load web title).
    /// </summary>
    /// 

    public static void ValidateConnection(ClientContext context)
    {
        context.Load(context.Web, w => w.Title);
        context.ExecuteQuery();
    }

}
