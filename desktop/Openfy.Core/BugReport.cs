namespace Openfy.Core;

public static class BugReport
{
    public const string Address = "leliezerrivera@gmail.com";

    public static Uri Mailto(ReleaseInfo release, string title, string questions)
    {
        var subject = $"[Openfy · Windows] {title}";
        var body = $"Windows · Openfy {release.Version} ({release.Build})\n\n{questions}".ReplaceLineEndings("\r\n");
        return new Uri($"mailto:{Address}?subject={Uri.EscapeDataString(subject)}&body={Uri.EscapeDataString(body)}");
    }
}
