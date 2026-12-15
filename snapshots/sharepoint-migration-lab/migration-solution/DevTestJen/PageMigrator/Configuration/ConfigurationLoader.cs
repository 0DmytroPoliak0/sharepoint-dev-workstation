using Microsoft.Extensions.Configuration;

namespace PageMigrator.Configuration;

/// <summary>
/// Loads and binds SharePoint settings from appsettings.json (and optional environment/User Secrets).
/// </summary>
public static class ConfigurationLoader
{
    /// <summary>
    /// Builds configuration from appsettings.json, appsettings.{Environment}.json, and environment variables.
    /// </summary>
    public static IConfigurationRoot BuildConfiguration(string? environment = null)
    {
        var env = environment ?? Environment.GetEnvironmentVariable("DOTNET_ENVIRONMENT") ?? "Production";
        var builder = new ConfigurationBuilder()
            .SetBasePath(Directory.GetCurrentDirectory())
            .AddJsonFile("appsettings.json", optional: false, reloadOnChange: false)
            .AddJsonFile($"appsettings.{env}.json", optional: true, reloadOnChange: false)
            .AddEnvironmentVariables("PageMigrator_");

        return builder.Build();
    }

    /// <summary>
    /// Gets SharePoint 2016 settings from config (keys: SharePoint2016:SiteUrl, UserName, Password, etc.).
    /// Passwords can be overridden via env: PageMigrator_SharePoint2016__Password
    /// </summary>
    public static SharePoint2016Settings GetSharePoint2016Settings(IConfiguration configuration)
    {
        var section = configuration.GetSection(SharePoint2016Settings.SectionName);
        var settings = new SharePoint2016Settings();
        section.Bind(settings);
        return settings;
    }

    /// <summary>
    /// Gets SharePoint Online settings from config (keys: SharePointOnline:SiteUrl, UserName, Password).
    /// Passwords can be overridden via env: PageMigrator_SharePointOnline__Password
    /// </summary>
    public static SharePointOnlineSettings GetSharePointOnlineSettings(IConfiguration configuration)
    {
        var section = configuration.GetSection(SharePointOnlineSettings.SectionName);
        var settings = new SharePointOnlineSettings();
        section.Bind(settings);
        return settings;
    }

    // new method for page mapping
    public static List<PageMappingSettings> GetPageMappings(IConfiguration configuration)
    {
        var mappings = new List<PageMappingSettings>();
        configuration.GetSection(PageMappingSettings.SectionName).Bind(mappings);
        return mappings;
    }

    public static List<MigrationJobSettings> GetMigrationJobs(IConfiguration configuration)
    {
        var jobs = new List<MigrationJobSettings>();
        configuration.GetSection(MigrationJobSettings.SectionName).Bind(jobs);

        return jobs
            .Where(j =>
                !string.IsNullOrWhiteSpace(j.SourceSiteUrl) &&
                !string.IsNullOrWhiteSpace(j.DestinationSiteUrl))
            .ToList();
    }



}
