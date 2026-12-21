using Openfy.Core;
using Xunit;

namespace Openfy.Tests;

public class BugReportTests
{
    [Fact]
    public void MailtoIncludesOnlyTheReleaseAndEditableTemplate()
    {
        var draft = BugReport.Mailto(new("0.19.1", 42), "Reportar un error", "¿Qué pasó? & #1\n\nPasos");
        Assert.Equal("mailto:leliezerrivera@gmail.com", draft.OriginalString.Split('?')[0]);
        Assert.Empty(draft.Fragment);
        Assert.Equal(new[]
        {
            "subject=[Openfy · Windows] Reportar un error",
            "body=Windows · Openfy 0.19.1 (42)\r\n\r\n¿Qué pasó? & #1\r\n\r\nPasos"
        }, draft.Query[1..].Split('&').Select(Uri.UnescapeDataString));
    }
}
