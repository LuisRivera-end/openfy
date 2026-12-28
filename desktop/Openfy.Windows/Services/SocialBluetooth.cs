using Microsoft.UI.Dispatching;
using Openfy.Core;
using Windows.Devices.Bluetooth;
using Windows.Devices.Bluetooth.Advertisement;
using Windows.Devices.Bluetooth.GenericAttributeProfile;
using Windows.Storage.Streams;

namespace Openfy.Windows.Services;

/// <summary>One foreground discovery interval. A new, opaque token gets a new interval.</summary>
internal sealed class SocialBluetooth(DispatcherQueue queue, Action<string> receive) : IDisposable
{
    private const string Fallback = "Bluetooth no está disponible en este equipo. Puedes usar el código QR.";
    private readonly Dictionary<ulong, long> seen = [];
    private readonly CancellationTokenSource lifetime = new();
    private GattServiceProvider? provider;
    private GattLocalCharacteristic? characteristic;
    private BluetoothLEAdvertisementWatcher? watcher;
    private byte[]? token;
    private string current = "";
    private int connecting;
    private volatile bool closed;
    private long expires;

    public async Task StartAsync(string value)
    {
        if (closed || token != null || SocialContract.Beacon(value) is not { } bytes) return;
        token = bytes;
        current = value;
        expires = Environment.TickCount64 + 86_000;
        _ = TimeoutAsync();
        try
        {
            var adapter = await BluetoothAdapter.GetDefaultAsync();
            if (closed) return;
            if (adapter == null || !adapter.IsCentralRoleSupported || !adapter.IsPeripheralRoleSupported) { Failed(); return; }
            var result = await GattServiceProvider.CreateAsync(SocialContract.Service);
            if (closed) return;
            if (result.Error != BluetoothError.Success) { Failed(); return; }
            provider = result.ServiceProvider;
            var added = await provider.Service.CreateCharacteristicAsync(SocialContract.Characteristic,
                new GattLocalCharacteristicParameters
                {
                    CharacteristicProperties = GattCharacteristicProperties.Read,
                    ReadProtectionLevel = GattProtectionLevel.Plain
                });
            if (closed) return;
            if (added.Error != BluetoothError.Success) { Failed(); return; }
            characteristic = added.Characteristic;
            characteristic.ReadRequested += ReadRequested;
            provider.AdvertisementStatusChanged += AdvertisingChanged;
            // IsDiscoverable would add the computer's friendly name. Only the service is needed.
            provider.StartAdvertising(new GattServiceProviderAdvertisingParameters { IsConnectable = true, IsDiscoverable = false });
            watcher = new BluetoothLEAdvertisementWatcher { ScanningMode = BluetoothLEScanningMode.Active };
            watcher.AdvertisementFilter.Advertisement.ServiceUuids.Add(SocialContract.Service);
            watcher.Received += Received;
            watcher.Stopped += Stopped;
            watcher.Start();
        }
        catch (Exception) { Failed(); }
    }

    private async Task TimeoutAsync()
    {
        try { await Task.Delay(TimeSpan.FromSeconds(86), lifetime.Token); Dispose(); }
        catch (OperationCanceledException) { }
    }

    private async void ReadRequested(GattLocalCharacteristic sender, GattReadRequestedEventArgs args)
    {
        var hold = args.GetDeferral();
        try
        {
            var request = await args.GetRequestAsync();
            if (request == null) return;
            if (closed || Environment.TickCount64 >= expires || token is not { } bytes || request.Offset != 0)
            {
                request.RespondWithProtocolError(GattProtocolError.ReadNotPermitted);
                return;
            }
            using var writer = new DataWriter();
            writer.WriteBytes(bytes);
            request.RespondWithValue(writer.DetachBuffer());
        }
        catch (Exception) { /* A peer may have closed its panel while the read was pending. */ }
        finally { hold.Complete(); }
    }

    private void AdvertisingChanged(GattServiceProvider sender, GattServiceProviderAdvertisementStatusChangedEventArgs args)
    {
        if (args.Status is GattServiceProviderAdvertisementStatus.Aborted or GattServiceProviderAdvertisementStatus.StartedWithoutAllAdvertisementData)
            queue.TryEnqueue(Failed);
    }

    private void Stopped(BluetoothLEAdvertisementWatcher sender, BluetoothLEAdvertisementWatcherStoppedEventArgs args)
    {
        if (!closed) queue.TryEnqueue(Failed);
    }

    private void Received(BluetoothLEAdvertisementWatcher sender, BluetoothLEAdvertisementReceivedEventArgs args)
    {
        if (closed || !args.Advertisement.ServiceUuids.Contains(SocialContract.Service)) return;
        var address = args.BluetoothAddress;
        var kind = args.BluetoothAddressType;
        queue.TryEnqueue(() => _ = ConnectAsync(address, kind));
    }

    private async Task ConnectAsync(ulong address, BluetoothAddressType kind)
    {
        long now = Environment.TickCount64;
        if (closed || now >= expires || connecting >= 4 ||
            seen.TryGetValue(address, out var when) && now - when < 15_000) return;
        if (seen.Count >= 64) seen.Remove(seen.MinBy(pair => pair.Value).Key);
        seen[address] = now;
        connecting++;
        try
        {
            using var timeout = CancellationTokenSource.CreateLinkedTokenSource(lifetime.Token);
            timeout.CancelAfter(TimeSpan.FromSeconds(10));
            var cancelled = timeout.Token;
            using var device = await BluetoothLEDevice.FromBluetoothAddressAsync(address, kind).AsTask(cancelled);
            if (device == null || closed) return;
            var services = await device.GetGattServicesForUuidAsync(SocialContract.Service, BluetoothCacheMode.Uncached).AsTask(cancelled);
            try
            {
                if (closed || services.Status != GattCommunicationStatus.Success || services.Services.Count == 0) return;
                var fields = await services.Services[0].GetCharacteristicsForUuidAsync(SocialContract.Characteristic, BluetoothCacheMode.Uncached).AsTask(cancelled);
                if (closed || fields.Status != GattCommunicationStatus.Success || fields.Characteristics.Count == 0) return;
                var result = await fields.Characteristics[0].ReadValueAsync(BluetoothCacheMode.Uncached).AsTask(cancelled);
                if (closed || result.Status != GattCommunicationStatus.Success || result.Value.Length != SocialContract.TokenLength) return;
                using var reader = DataReader.FromBuffer(result.Value);
                byte[] bytes = new byte[SocialContract.TokenLength];
                reader.ReadBytes(bytes);
                if (!closed && Environment.TickCount64 < expires && SocialContract.Peer(bytes, current) is { } peer)
                    receive(peer);
            }
            finally { foreach (var service in services.Services) service.Dispose(); }
        }
        catch (Exception) { /* An out-of-range device does not interrupt other encounters. */ }
        finally { connecting--; }
    }

    private void Failed()
    {
        if (closed) return;
        Dispose();
        receive(Fallback);
    }

    public void Dispose()
    {
        if (closed) return;
        closed = true;
        token = null;
        current = "";
        seen.Clear();
        lifetime.Cancel();
        lifetime.Dispose();
        if (watcher != null)
        {
            watcher.Received -= Received;
            watcher.Stopped -= Stopped;
            try { watcher.Stop(); } catch (Exception) { }
            watcher = null;
        }
        if (characteristic != null) characteristic.ReadRequested -= ReadRequested;
        characteristic = null;
        if (provider != null)
        {
            provider.AdvertisementStatusChanged -= AdvertisingChanged;
            try { provider.StopAdvertising(); } catch (Exception) { }
            provider = null;
        }
    }
}
