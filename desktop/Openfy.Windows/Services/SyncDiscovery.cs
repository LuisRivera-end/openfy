using System.Collections.Concurrent;
using System.Runtime.InteropServices;
using Openfy.Core;

namespace Openfy.Windows.Services;

/// <summary>Registers and unregisters Openfy's LAN sync service over mDNS via dnsapi.dll.</summary>
public sealed class SyncDiscovery : IDisposable
{
    private const uint DnsQueryRequestVersion1 = 0x1;
    private const uint DnsRequestPending = 9506;

    private static readonly DnsServiceRegisterComplete RegisterCallback = OnRegisterComplete;
    private static readonly nint RegisterCallbackPtr = Marshal.GetFunctionPointerForDelegate(RegisterCallback);
    private static readonly ConcurrentDictionary<nint, RegistrationState> Registrations = new();
    private static long nextContextId;

    private sealed class RegistrationState
    {
        public readonly object Gate = new();
        public readonly ManualResetEventSlim DeregisterCompleted = new(false);
        public nint ServiceInstance;
        public bool Deregistering;
        public bool DeregisterCallbackReceived;
        public bool TimedOut;
    }

    private nint contextId;
    private RegistrationState? activeState;
    private DnsServiceRegisterRequest registerRequest;
    private bool registered;
    private bool disposed;

    public bool Registered => registered;

    public bool Start(string serviceId, int port, string? machineName = null)
    {
        if (disposed || registered || port <= 0) return false;
        string deviceName = string.IsNullOrWhiteSpace(machineName) ? Environment.MachineName : machineName.Trim();
        string instanceName = $"Openfy {deviceName}.{LanSync.ServiceType}.local";
        string hostName = $"{deviceName}.local";

        string[] keys = ["v", "id", "name"];
        string[] values = ["1", serviceId, deviceName];

        nint instance = nint.Zero;
        nint id = nint.Zero;
        RegistrationState? state = null;
        try
        {
            instance = DnsServiceConstructInstance(
                instanceName,
                hostName,
                nint.Zero,
                nint.Zero,
                (ushort)port,
                0,
                0,
                (uint)keys.Length,
                keys,
                values);

            if (instance == nint.Zero)
            {
                SessionLog.Write("sync.mdns", "failed", "DnsServiceConstructInstance returned null");
                return false;
            }

            id = (nint)Interlocked.Increment(ref nextContextId);
            state = new RegistrationState { ServiceInstance = instance };
            Registrations[id] = state;

            registerRequest = new DnsServiceRegisterRequest
            {
                Version = DnsQueryRequestVersion1,
                InterfaceIndex = 0,
                pServiceInstance = instance,
                pRegisterCompletionCallback = RegisterCallbackPtr,
                pQueryContext = id,
                hCredentials = nint.Zero,
                unicastEnabled = 0,
            };

            uint status = DnsServiceRegister(ref registerRequest, nint.Zero);
            if (status != 0 && status != DnsRequestPending)
            {
                SessionLog.Write("sync.mdns", "failed", $"DnsServiceRegister status={status}");
                Registrations.TryRemove(id, out _);
                state.DeregisterCompleted.Dispose();
                DnsServiceFreeInstance(instance);
                return false;
            }

            contextId = id;
            activeState = state;
            registered = true;
            SessionLog.Write("sync.mdns", "started", $"port={port}");
            return true;
        }
        catch (Exception error)
        {
            SessionLog.Write("sync.mdns", "failed", error: error);
            if (id != nint.Zero)
                Registrations.TryRemove(id, out _);
            state?.DeregisterCompleted.Dispose();
            if (instance != nint.Zero)
            {
                try { DnsServiceFreeInstance(instance); } catch { }
            }
            return false;
        }
    }

    private static void OnRegisterComplete(uint status, nint queryContext, nint instance)
    {
        if (!Registrations.TryGetValue(queryContext, out var state))
        {
            if (instance != nint.Zero)
            {
                try { DnsServiceFreeInstance(instance); } catch { }
            }
            return;
        }

        bool freeDeferred = false;
        nint instanceToFree = nint.Zero;
        lock (state.Gate)
        {
            if (instance != nint.Zero && instance != state.ServiceInstance)
            {
                try { DnsServiceFreeInstance(instance); } catch { }
            }

            if (!state.Deregistering)
            {
                if (status != 0)
                    SessionLog.Write("sync.mdns", "callback", $"status={status}");
                return;
            }

            state.DeregisterCallbackReceived = true;
            if (state.TimedOut)
            {
                instanceToFree = state.ServiceInstance;
                state.ServiceInstance = nint.Zero;
                freeDeferred = true;
            }
            else
            {
                state.DeregisterCompleted.Set();
            }
        }

        if (freeDeferred)
        {
            Registrations.TryRemove(queryContext, out _);
            if (instanceToFree != nint.Zero)
            {
                try { DnsServiceFreeInstance(instanceToFree); } catch { }
            }
            state.DeregisterCompleted.Dispose();
        }
    }

    public void Dispose()
    {
        if (disposed) return;
        disposed = true;
        if (!registered || activeState is not { } state) return;

        registered = false;
        nint id = contextId;
        contextId = nint.Zero;
        activeState = null;

        uint status = 0;
        bool deregisterCalled = false;
        lock (state.Gate)
        {
            state.Deregistering = true;
        }

        try
        {
            status = DnsServiceDeRegister(ref registerRequest, nint.Zero);
            deregisterCalled = true;
            if (status == DnsRequestPending)
                state.DeregisterCompleted.Wait(TimeSpan.FromMilliseconds(500));
        }
        catch (Exception error)
        {
            SessionLog.Write("sync.mdns", "deregister-failed", error: error);
        }

        nint instanceToFree = nint.Zero;
        bool canFree;
        lock (state.Gate)
        {
            canFree = state.DeregisterCallbackReceived;
            if (canFree)
            {
                instanceToFree = state.ServiceInstance;
                state.ServiceInstance = nint.Zero;
            }
            else
            {
                // Keep serviceInstance alive if dnsapi has not called back yet; OnRegisterComplete frees it if it arrives later.
                state.TimedOut = true;
            }
        }

        if (canFree)
        {
            Registrations.TryRemove(id, out _);
            if (instanceToFree != nint.Zero)
            {
                try { DnsServiceFreeInstance(instanceToFree); } catch { }
            }
            state.DeregisterCompleted.Dispose();
        }
        else if (deregisterCalled)
        {
            SessionLog.Write("sync.mdns", "deregister-pending", $"status={status}");
        }
    }

    [UnmanagedFunctionPointer(CallingConvention.Winapi)]
    private delegate void DnsServiceRegisterComplete(uint status, nint pQueryContext, nint pInstance);

    [StructLayout(LayoutKind.Sequential)]
    private struct DnsServiceRegisterRequest
    {
        public uint Version;
        public uint InterfaceIndex;
        public nint pServiceInstance;
        public nint pRegisterCompletionCallback;
        public nint pQueryContext;
        public nint hCredentials;
        public int unicastEnabled;
    }

    [DllImport("dnsapi.dll", CharSet = CharSet.Unicode)]
    private static extern nint DnsServiceConstructInstance(
        string pServiceName,
        string pHostName,
        nint pIp4,
        nint pIp6,
        ushort wPort,
        ushort wPriority,
        ushort wWeight,
        uint dwPropertiesCount,
        [In] string[] keys,
        [In] string[] values);

    [DllImport("dnsapi.dll")]
    private static extern void DnsServiceFreeInstance(nint pInstance);

    [DllImport("dnsapi.dll")]
    private static extern uint DnsServiceRegister(ref DnsServiceRegisterRequest pRequest, nint pCancel);

    [DllImport("dnsapi.dll")]
    private static extern uint DnsServiceDeRegister(ref DnsServiceRegisterRequest pRequest, nint pCancel);
}
