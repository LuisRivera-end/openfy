using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using System.Text.Json;
using Openfy.Core;

namespace Openfy.Windows.Services;

/// <summary>Persistent LAN sync identity: UUID serviceId, DPAPI-protected ECDSA P-256 certificate, and SPKI pin.</summary>
public sealed class SyncIdentity : IDisposable
{
    private const string IdentityFileName = "sync-identity.json";
    private const uint CryptProtectUiForbidden = 0x1;

    private sealed record StoredIdentity(string ServiceId, string PfxProtected, string Pin);

    public string ServiceId { get; }
    public string Pin { get; }
    public X509Certificate2 Certificate { get; }
    public bool Regenerated { get; }

    private SyncIdentity(string serviceId, string pin, X509Certificate2 certificate, bool regenerated)
    {
        ServiceId = serviceId;
        Pin = pin;
        Certificate = certificate;
        Regenerated = regenerated;
    }

    public static SyncIdentity LoadOrCreate(string stateDirectory)
    {
        Directory.CreateDirectory(stateDirectory);
        string path = Path.Combine(stateDirectory, IdentityFileName);

        bool regenerated = false;
        if (File.Exists(path))
        {
            try
            {
                var loaded = TryLoad(path);
                if (loaded != null) return loaded;
                regenerated = true;
                SessionLog.Write("sync.identity", "regenerated", "invalid");
            }
            catch (Exception error)
            {
                regenerated = true;
                SessionLog.Write("sync.identity", "regenerated", error: error);
            }
        }
        else
        {
            SessionLog.Write("sync.identity", "created");
        }

        return CreateAndSave(path, regenerated);
    }

    private static SyncIdentity? TryLoad(string path)
    {
        string raw = File.ReadAllText(path);
        var stored = JsonSerializer.Deserialize<StoredIdentity>(raw, Contracts.Json);
        if (stored == null
            || string.IsNullOrWhiteSpace(stored.ServiceId)
            || !Guid.TryParseExact(stored.ServiceId, "D", out _)
            || string.IsNullOrWhiteSpace(stored.PfxProtected)
            || !LanSync.IsValidPin(stored.Pin))
        {
            return null;
        }

        byte[] protectedBytes = Convert.FromBase64String(stored.PfxProtected);
        byte[] pfxBytes = DpapiUnprotect(protectedBytes);
        try
        {
            var certificate = X509CertificateLoader.LoadPkcs12(
                pfxBytes,
                ReadOnlySpan<char>.Empty,
                X509KeyStorageFlags.UserKeySet);

            if (!certificate.HasPrivateKey || certificate.NotAfter <= DateTimeOffset.UtcNow.AddDays(7))
            {
                certificate.Dispose();
                return null;
            }

            string computedPin = LanSync.ComputePin(certificate.PublicKey.ExportSubjectPublicKeyInfo());
            if (!string.Equals(computedPin, stored.Pin, StringComparison.Ordinal))
            {
                certificate.Dispose();
                return null;
            }

            return new SyncIdentity(stored.ServiceId, computedPin, certificate, regenerated: false);
        }
        finally
        {
            CryptographicOperations.ZeroMemory(pfxBytes);
        }
    }

    private static SyncIdentity CreateAndSave(string path, bool regenerated)
    {
        string serviceId = Guid.NewGuid().ToString("D");
        using var ecdsa = ECDsa.Create(ECCurve.NamedCurves.nistP256);
        var request = new CertificateRequest("CN=Openfy", ecdsa, HashAlgorithmName.SHA256);
        request.CertificateExtensions.Add(new X509BasicConstraintsExtension(false, false, 0, true));
        request.CertificateExtensions.Add(new X509KeyUsageExtension(X509KeyUsageFlags.DigitalSignature, true));
        request.CertificateExtensions.Add(new X509EnhancedKeyUsageExtension(new OidCollection { new("1.3.6.1.5.5.7.3.1") }, false));
        request.CertificateExtensions.Add(new X509SubjectKeyIdentifierExtension(request.PublicKey, false));

        var now = DateTimeOffset.UtcNow;
        using var generated = request.CreateSelfSigned(now.AddDays(-1), now.AddYears(20));
        byte[] pfxBytes = generated.Export(X509ContentType.Pfx);
        try
        {
            byte[] protectedBytes = DpapiProtect(pfxBytes);
            var certificate = X509CertificateLoader.LoadPkcs12(
                pfxBytes,
                ReadOnlySpan<char>.Empty,
                X509KeyStorageFlags.UserKeySet);
            string pin = LanSync.ComputePin(certificate.PublicKey.ExportSubjectPublicKeyInfo());

            var payload = new StoredIdentity(serviceId, Convert.ToBase64String(protectedBytes), pin);
            string tempPath = path + "." + Guid.NewGuid().ToString("N") + ".tmp";
            File.WriteAllText(tempPath, JsonSerializer.Serialize(payload, Contracts.Json));
            File.Move(tempPath, path, overwrite: true);

            return new SyncIdentity(serviceId, pin, certificate, regenerated);
        }
        finally
        {
            CryptographicOperations.ZeroMemory(pfxBytes);
        }
    }

    public void Dispose() => Certificate.Dispose();

    [StructLayout(LayoutKind.Sequential)]
    private struct DataBlob
    {
        public uint cbData;
        public nint pbData;
    }

    private static unsafe byte[] DpapiProtect(byte[] data)
    {
        fixed (byte* ptr = data)
        {
            var input = new DataBlob { cbData = (uint)data.Length, pbData = (nint)ptr };
            if (!CryptProtectData(ref input, null, nint.Zero, nint.Zero, nint.Zero, CryptProtectUiForbidden, out var output))
                throw new CryptographicException(Marshal.GetLastWin32Error());
            try
            {
                var result = new byte[output.cbData];
                Marshal.Copy(output.pbData, result, 0, result.Length);
                return result;
            }
            finally
            {
                if (output.pbData != nint.Zero) LocalFree(output.pbData);
            }
        }
    }

    private static unsafe byte[] DpapiUnprotect(byte[] data)
    {
        fixed (byte* ptr = data)
        {
            var input = new DataBlob { cbData = (uint)data.Length, pbData = (nint)ptr };
            if (!CryptUnprotectData(ref input, nint.Zero, nint.Zero, nint.Zero, nint.Zero, CryptProtectUiForbidden, out var output))
                throw new CryptographicException(Marshal.GetLastWin32Error());
            try
            {
                var result = new byte[output.cbData];
                Marshal.Copy(output.pbData, result, 0, result.Length);
                return result;
            }
            finally
            {
                if (output.pbData != nint.Zero)
                {
                    CryptographicOperations.ZeroMemory(new Span<byte>((void*)output.pbData, (int)output.cbData));
                    LocalFree(output.pbData);
                }
            }
        }
    }

    [DllImport("crypt32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    private static extern bool CryptProtectData(
        ref DataBlob pDataIn,
        string? szDataDescr,
        nint pOptionalEntropy,
        nint pvReserved,
        nint pPromptStruct,
        uint dwFlags,
        out DataBlob pDataOut);

    [DllImport("crypt32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    private static extern bool CryptUnprotectData(
        ref DataBlob pDataIn,
        nint ppszDataDescr,
        nint pOptionalEntropy,
        nint pvReserved,
        nint pPromptStruct,
        uint dwFlags,
        out DataBlob pDataOut);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern nint LocalFree(nint hMem);
}
