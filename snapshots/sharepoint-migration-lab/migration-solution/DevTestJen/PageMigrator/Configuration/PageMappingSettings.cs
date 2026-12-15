namespace PageMigrator.Configuration;

// for page mapping we created a class with getters and setters

public class PageMappingSettings
{
    public const string SectionName = "PageMappings";

    public string SourcePageLayout { get; set; } = string.Empty;
    public string SourceContentType { get; set; } = string.Empty;

    public string DestinationTemplateName { get; set; } = string.Empty;
    public string DestinationTemplateFileName { get; set; } = string.Empty;

    public string DestinationContentType { get; set; } = string.Empty;
}
