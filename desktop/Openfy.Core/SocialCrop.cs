namespace Openfy.Core;

/// <summary>Twin of social/client/crop.ts. The preview and every encoded frame use this same rectangle.</summary>
public readonly record struct SocialCrop(double X, double Y, double Zoom)
{
    public const double MaxZoom = 3;
    public static readonly SocialCrop Centered = new(50, 50, 1);
    public readonly record struct Box(double X, double Y, double Width, double Height);

    public Box Place(double w, double h, double width, double height)
    {
        double scale = Math.Max(width / w, height / h) * Math.Clamp(Zoom, 1, MaxZoom);
        return new((width - w * scale) * Math.Clamp(X, 0, 100) / 100, (height - h * scale) * Math.Clamp(Y, 0, 100) / 100, w * scale, h * scale);
    }

    /// <summary>Keeps the point under the cursor or between two fingers in the same place.</summary>
    public SocialCrop Move(double w, double h, double width, double height, double requested, (double X, double Y) from, (double X, double Y)? target = null)
    {
        var to = target ?? from;
        var before = Place(w, h, width, height);
        double zoom = Math.Clamp(requested, 1, MaxZoom), ratio = zoom / Zoom;
        static double Position(double space, double offset) => space < 1e-6 ? 50 : Math.Clamp(-offset * 100 / space, 0, 100);
        return new(Position(before.Width * ratio - width, to.X - (from.X - before.X) * ratio),
            Position(before.Height * ratio - height, to.Y - (from.Y - before.Y) * ratio), zoom);
    }
}
