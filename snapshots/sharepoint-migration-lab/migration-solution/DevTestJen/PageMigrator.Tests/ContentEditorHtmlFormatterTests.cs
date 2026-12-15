using PageMigrator.Services;
using Xunit;

namespace PageMigrator.Tests;

public class ContentEditorHtmlFormatterTests
{
    [Fact]
    public void FormatForModernText_Removes_ZeroWidth_And_Replaces_Nbsp()
    {
        var input = "<p>\u200BHello\u00A0world</p>";

        var result = ContentEditorHtmlFormatter.FormatForModernText(input);

        Assert.Equal("<p>Hello world</p>", result);
    }
}
