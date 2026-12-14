using System.Diagnostics;
using System.Security.Cryptography;
using System.Text;
using Openfy.Windows.ViewModels;

namespace Openfy.Windows.Graphics;

/// <summary>
/// Shader bytecode, compiled away from the UI thread and kept on disk.
/// FXC unrolls the «Escenas» shader into about 320 KB of bytecode and takes 10–14 s,
/// which used to run inside the first Big Picture's Loaded handler and kept the window black.
/// DXBC does not depend on the GPU or driver, so the cache key is only the source, entry point and profile.
/// </summary>
internal static class ShaderCache
{
    internal sealed record Core(byte[] Vertex, byte[] Pixel);
    private static readonly object Gate = new();
    private static Task<Core>? core;
    private static Task<byte[]>? scene;
    private static readonly Stopwatch Clock = new();
    /// <summary>Milliseconds since the warm-up started, for the session log.</summary>
    public static double ElapsedMs => Clock.Elapsed.TotalMilliseconds;

    /// <summary>Starts compiling (or loading) every shader in the background; safe to call more than once.</summary>
    public static void Warm()
    {
        lock (Gate)
        {
            if (core != null) return;
            Clock.Start();
            // On a cache miss (first launch after a shader change) this costs 10–15 s of one core at BelowNormal, even if Big Picture never opens.
            // The scene shader waits for the core pair so the ambient background is never behind the slow compile.
            core = Task.Run(() => new Core(Load("ambient-vs", ReactiveSurface.Shader, "VS", "vs_5_0"), Load("ambient-ps", ReactiveSurface.Shader, "PS", "ps_5_0")));
            scene = core.ContinueWith(_ => {
                var thread = Thread.CurrentThread; var priority = thread.Priority;
                try { thread.Priority = ThreadPriority.BelowNormal; return Load("scenes-ps", SceneShader.Source, "PS", "ps_5_0"); }
                finally { thread.Priority = priority; }
            }, CancellationToken.None, TaskContinuationOptions.LongRunning, TaskScheduler.Default);
        }
    }
    public static Task<Core> CoreShaders { get { Warm(); return core!; } }
    public static Task<byte[]> SceneShaderBytecode { get { Warm(); return scene!; } }

    /// <summary>A cached file that the device rejected: drop it so the next launch compiles again.</summary>
    public static void Discard(string name, string source, string entry, string profile)
    {
        try { File.Delete(PathFor(name, source, entry, profile)); } catch { }
    }

    private static byte[] Load(string name, string source, string entry, string profile)
    {
        try {
            string path = PathFor(name, source, entry, profile);
            if (File.Exists(path)) {
                var cached = File.ReadAllBytes(path);
                // The write time marks the file as in use, so the age-based pruning keeps it.
                if (cached.Length > 0) { File.SetLastWriteTimeUtc(path, DateTime.UtcNow); return cached; }
            }
        }
        catch (Exception error) { Debug.WriteLine("Shader cache read: " + error.Message); }
        return Compile(name, source, entry, profile);
    }
    /// <summary>Compiles from source, bypassing the cached file, and stores the result.</summary>
    public static byte[] Compile(string name, string source, string entry, string profile)
    {
        string? path = null;
        try { path = PathFor(name, source, entry, profile); } catch (Exception error) { Debug.WriteLine("Shader cache path: " + error.Message); }
        var bytecode = Vortice.D3DCompiler.Compiler.Compile(source, entry, "openfy-" + name + ".hlsl", profile).ToArray();
        if (path != null)
        {
            try
            {
                Directory.CreateDirectory(Path.GetDirectoryName(path)!);
                string temporary = path + "." + Environment.ProcessId + ".tmp";
                File.WriteAllBytes(temporary, bytecode); File.Move(temporary, path, true);
                // Another build (installed app and --workspace share the state directory) may still use an older
                // source, so only bytecode unused for 30 days and leftover temporary files are removed.
                foreach (var stale in Directory.EnumerateFiles(Path.GetDirectoryName(path)!, name + "-*"))
                {
                    if (string.Equals(stale, path, StringComparison.OrdinalIgnoreCase)) continue;
                    var age = DateTime.UtcNow - File.GetLastWriteTimeUtc(stale);
                    if (stale.EndsWith(".tmp", StringComparison.OrdinalIgnoreCase) ? age > TimeSpan.FromHours(1) : age > TimeSpan.FromDays(30)) File.Delete(stale);
                }
            }
            catch (Exception error) { Debug.WriteLine("Shader cache write: " + error.Message); }
        }
        return bytecode;
    }
    private static string PathFor(string name, string source, string entry, string profile)
    {
        string key = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(entry + "\n" + profile + "\n" + source)))[..24].ToLowerInvariant();
        return Path.Combine(MainViewModel.StateDirectory(), "shader-cache", $"{name}-{key}.cso");
    }
}
