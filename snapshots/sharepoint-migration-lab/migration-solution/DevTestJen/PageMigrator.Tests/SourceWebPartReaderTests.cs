using PageMigrator.Models;
using PageMigrator.Services;
using Xunit;

namespace PageMigrator.Tests;

public class SourceWebPartReaderTests
{
    [Fact]
    public void EncodeServerRelativeUrlForODataStringLiteral_Doubles_Apostrophes_Before_Encoding()
    {
        var result = SourceWebPartReader.EncodeServerRelativeUrlForODataStringLiteral(
            "/employees/absence-disability-management/Pages/Manager's-role-in-attendance-support-mandate.aspx");

        Assert.Contains("Manager%27%27s-role-in-attendance-support-mandate.aspx", result);
    }
    
    [Fact]
    public void RefineListLikeWebPartType_Returns_List_For_Lists_Path()
    {
        var result = SourceWebPartReader.RefineListLikeWebPartType(
            "List View",
            "https://site/Lists/MyList/AllItems.aspx");

        Assert.Equal("List", result);
    }

    [Fact]
    public void RefineListLikeWebPartType_Returns_DocumentLibrary_For_NonLists_Path()
    {
        var result = SourceWebPartReader.RefineListLikeWebPartType(
            "List View",
            "https://site/DocumentsConfidentialityPrivacyResources");

        Assert.Equal("Document Library", result);
    }

    [Fact]
    public void ParseWebPartContentFromRenderedHtmlByWebPartId_Extracts_Cewp_Content()
    {
        const string webPartId = "21d5bd3f-638a-41ac-a8c2-b25fe11416b2";
        var html = """
            <html><body>
              <div id="WebPartWPQ2" WebPartID="21d5bd3f-638a-41ac-a8c2-b25fe11416b2">
                <div class="ms-rtestate-field">
                  <p>Self-guided learning resources are available on ClipTraining.</p>
                </div>
              </div>
            </body></html>
            """;

        var webParts = new[]
        {
            new ClassicWebPartInfo("", 1, "Self-guided learning", "Content Editor", null, null, null, webPartId)
        };

        var result = SourceWebPartReader.ParseWebPartContentFromRenderedHtmlByWebPartId(html, webParts);

        Assert.True(result.TryGetValue(webPartId, out var content));
        Assert.Contains("Self-guided learning resources", content);
    }
}
