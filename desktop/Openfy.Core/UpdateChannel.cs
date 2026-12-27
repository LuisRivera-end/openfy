using System.Text.RegularExpressions;

namespace Openfy.Core;

public static class UpdateChannel
{
    private const string VersionPattern = @"[0-9]{1,9}\.[0-9]{1,9}\.[0-9]{1,9}";
    public record Candidate(string Tag, bool Draft, bool Prerelease);

    public static bool Offers(ReleaseInfo installed, Candidate candidate)
    {
        if (candidate.Draft || (candidate.Prerelease && installed.Channel != "beta")) return false;
        if (!Regex.IsMatch(installed.Version, @"\A" + VersionPattern + @"\z")) return false;
        var match = Regex.Match(candidate.Tag, @"\Av(" + VersionPattern + @")-build\.([0-9]{1,15})\z");
        return match.Success && new ReleaseInfo(match.Groups[1].Value, long.Parse(match.Groups[2].Value))
            .CompareTo(installed) > 0;
    }
}
