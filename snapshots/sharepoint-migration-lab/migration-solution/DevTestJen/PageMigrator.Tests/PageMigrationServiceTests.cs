using PageMigrator.Models;
using PageMigrator.Services;
using Xunit;

namespace PageMigrator.Tests;

public class PageMigrationServiceTests
{
    [Fact]
    public void ResolveMigratedLinkUrl_Rewrites_Internal_Page_Link()
    {
        var result = PageMigrationService.ResolveMigratedLinkUrl(
            "https://pulse/test/test_migration",
            "https://example.sharepoint.com/sites/sample-e4263878",
            "https://pulse/test/test_migration/Pages/FOI.aspx");

        Assert.Equal(
            "https://example.sharepoint.com/sites/sample-e4263878/SitePages/FOI.aspx",
            result);
    }

    [Fact]
    public void ResolveMigratedLinkUrl_Preserves_Nested_Subsite_Page_Link()
    {
        var result = PageMigrationService.ResolveMigratedLinkUrl(
            "https://pulse/work-essentials/computers-technology",
            "https://example.sharepoint.com/sites/sample-0ccefa8c",
            "https://pulse/work-essentials/computers-technology/microsoft-365/Pages/Microsoft-Teams.aspx");

        Assert.Equal(
            "https://pulse/work-essentials/computers-technology/microsoft-365/Pages/Microsoft-Teams.aspx",
            result);
    }

    [Fact]
    public void ResolveMigratedLinkUrl_Rewrites_Internal_Document_Link()
    {
        var result = PageMigrationService.ResolveMigratedLinkUrl(
            "https://pulse/test/test_migration",
            "https://example.sharepoint.com/sites/sample-e4263878",
            "https://pulse/test/test_migration/DocumentsConfidentialityPrivacyResources/file.pdf");

        Assert.Equal(
            "https://example.sharepoint.com/sites/sample-e4263878/DocumentsConfidentialityPrivacyResources/file.pdf",
            result);
    }

    [Fact]
    public void ResolveMigratedLinkUrl_Leaves_External_Link_Alone()
    {
        var result = PageMigrationService.ResolveMigratedLinkUrl(
            "https://pulse/test/test_migration",
            "https://example.sharepoint.com/sites/sample-e4263878",
            "https://www.example.com/page");

        Assert.Equal("https://www.example.com/page", result);
    }

    [Fact]
    public void TryDescribePreservedInternal2016Link_Returns_True_For_Internal_CrossSite_Link()
    {
        var result = PageMigrationService.TryDescribePreservedInternal2016Link(
            "https://pulse/test/test_migration",
            "https://pulse/clinical/dst/Pages/dst.aspx",
            out var normalizedUrl,
            out var reason);

        Assert.True(result);
        Assert.Equal("https://pulse/clinical/dst/Pages/dst.aspx", normalizedUrl);
        Assert.Contains("outside current source site root", reason);
    }

    [Fact]
    public void TryDescribePreservedInternal2016Link_Returns_False_For_SameSite_Link()
    {
        var result = PageMigrationService.TryDescribePreservedInternal2016Link(
            "https://pulse/test/test_migration",
            "https://pulse/test/test_migration/Pages/FOI.aspx",
            out var _,
            out var _);

        Assert.False(result);
    }

    [Fact]
    public void TryDescribePreservedInternal2016Link_Returns_True_For_Nested_Subsite_Page_Link()
    {
        var result = PageMigrationService.TryDescribePreservedInternal2016Link(
            "https://pulse/work-essentials/computers-technology",
            "https://pulse/work-essentials/computers-technology/microsoft-365/Pages/Microsoft-Teams.aspx",
            out var normalizedUrl,
            out var reason);

        Assert.True(result);
        Assert.Equal(
            "https://pulse/work-essentials/computers-technology/microsoft-365/Pages/Microsoft-Teams.aspx",
            normalizedUrl);
        Assert.Contains("likely a subsite", reason);
    }

    [Fact]
    public void NormalizeDestinationContentTypeName_Strips_Fh_Prefix()
    {
        Assert.Equal("Generic page", PageMigrationService.NormalizeDestinationContentTypeName("FH Generic page"));
    }

    [Fact]
    public void ResolveAccordionSectionDisplayName_Uses_ContentEditor_Title_When_Tabs_Title_Matches()
    {
        var webParts = new[]
        {
            new ClassicWebPartInfo("", 0, "Email phishing", "Content Editor"),
            new ClassicWebPartInfo("", 1, "Spear phishing", "Content Editor")
        };

        var result = PageMigrationService.ResolveAccordionSectionDisplayName(
            "Email Phishing",
            webParts);

        Assert.Equal("Email phishing", result);
    }

    [Fact]
    public void MapQuickLinkIconName_Maps_Contact_To_Contact()
    {
        Assert.Equal(
            "Contact",
            PageMigrationService.MapQuickLinkIconName("Contact Service Desk", "https://pulse/test/page.aspx"));
    }

    [Fact]
    public void MapQuickLinkIconName_Maps_Dst_To_DocumentApproval()
    {
        Assert.Equal(
            "DocumentApproval",
            PageMigrationService.MapQuickLinkIconName("DST", "https://pulse/clinical/dst/pages/dst.aspx"));
    }

    [Fact]
    public void MapQuickLinkIconName_Maps_Internal_Pulse_To_PageRight()
    {
        Assert.Equal(
            "PageRight",
            PageMigrationService.MapQuickLinkIconName("Policies", "https://pulse/test/page.aspx"));
    }

    [Fact]
    public void MapQuickLinkIconName_Maps_External_To_Globe()
    {
        Assert.Equal(
            "Globe",
            PageMigrationService.MapQuickLinkIconName("Google", "https://www.google.com"));
    }

    [Fact]
    public void ShouldSkipClassicWebPartBodyMigration_Skips_List_And_DocumentLibrary()
    {
        Assert.True(PageMigrationService.ShouldSkipClassicWebPartBodyMigration(
            new ClassicWebPartInfo("", 0, "Docs", "Document Library")));

        Assert.True(PageMigrationService.ShouldSkipClassicWebPartBodyMigration(
            new ClassicWebPartInfo("", 0, "List", "List")));

        Assert.False(PageMigrationService.ShouldSkipClassicWebPartBodyMigration(
            new ClassicWebPartInfo("", 0, "CEWP", "Content Editor")));
    }
}
