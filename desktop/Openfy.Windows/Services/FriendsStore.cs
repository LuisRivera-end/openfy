using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using Windows.Security.Cryptography;
using Windows.Security.Cryptography.DataProtection;

namespace Openfy.Windows.Services;

// The file name never uses a path from the client. Bind each protected record to its logical key.
internal sealed class FriendsStore(string state)
{
    private readonly string folder = Path.Combine(state, "social-native");
    private readonly SemaphoreSlim gate = new(1, 1);
    internal string Marker => Path.Combine(folder, "imported");
    internal async Task<object?> AccessAsync(string op, string name, JsonElement value = default)
    {
        if (name.Length is < 1 or > 2048) throw new InvalidDataException();
        bool media = name.StartsWith("media:", StringComparison.Ordinal);
        var file = (media ? "image-" : "record-") + Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(name)));
        var path = Path.Combine(folder, file);
        await gate.WaitAsync();
        try
        {
            Directory.CreateDirectory(folder);
            if (op == "purge" && name == "media:") {
                foreach (var image in Directory.EnumerateFiles(folder, "image-*")) File.Delete(image);
            } else if (op == "delete") File.Delete(path);
            else if (op == "read")
            {
                if (!File.Exists(path)) return null;
                var data = CryptographicBuffer.CreateFromByteArray(await File.ReadAllBytesAsync(path));
                var plain = await new DataProtectionProvider().UnprotectAsync(data);
                var row = JsonSerializer.Deserialize<JsonElement>(CryptographicBuffer.ConvertBinaryToString(BinaryStringEncoding.Utf8, plain));
                if (row.GetProperty("name").GetString() != name) throw new InvalidDataException();
                return row.GetProperty("value");
            }
            else if (op == "write")
            {
                var plain = CryptographicBuffer.CreateFromByteArray(JsonSerializer.SerializeToUtf8Bytes(new { name, value }));
                var data = await new DataProtectionProvider("LOCAL=user").ProtectAsync(plain);
                CryptographicBuffer.CopyToByteArray(data, out var bytes);
                await File.WriteAllBytesAsync(path + ".tmp", bytes);
                File.Move(path + ".tmp", path, true);
                if (media) foreach (var image in new DirectoryInfo(folder).EnumerateFiles("image-*")
                    .Where(x => x.Name != file).OrderByDescending(x => x.LastWriteTimeUtc).Skip(69)) image.Delete();
            }
            else throw new InvalidDataException();
            return null;
        }
        finally { gate.Release(); }
    }
}
