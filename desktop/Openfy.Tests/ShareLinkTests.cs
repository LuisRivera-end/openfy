using Openfy.Core;
using Xunit;

public sealed class ShareLinkTests
{
    [Theory]
    [InlineData("youtube:AZ_9-x", null, "AZ_9-x")]
    [InlineData("a /?&é", "youtube", "a%20%2F%3F%26%C3%A9")]
    [InlineData("youtube:abc", "youtube", "abc")]
    public void EncodesOnlyTheVideoId(string id, string? source, string encoded)
        => Assert.Equal("https://music.youtube.com/watch?v=" + encoded, ShareLink.YouTubeMusicUrl(id, source));

    [Theory]
    [InlineData(null, "youtube")]
    [InlineData("youtube:", null)]
    [InlineData("  ", "youtube")]
    [InlineData("abc", "local")]
    [InlineData("abc", null)]
    public void RejectsMissingOrLocalIds(string? id, string? source)
        => Assert.Null(ShareLink.YouTubeMusicUrl(id, source));
}
