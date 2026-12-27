package app.openfy.android.sync

import android.content.Context
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.os.Build
import androidx.annotation.RequiresApi
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.channels.BufferOverflow
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asSharedFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withTimeoutOrNull
import java.net.Inet4Address
import java.net.InetAddress
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import kotlin.coroutines.resume

data class DiscoveredPc(
    val serviceName: String,
    val serviceId: String,
    val name: String,
    val host: String,
    val port: Int,
)

class LanDiscovery(
    context: Context,
    private val scope: CoroutineScope,
) {
    private val nsdManager = context.applicationContext.getSystemService(Context.NSD_SERVICE) as? NsdManager
    private val executor = Executors.newSingleThreadExecutor()
    private val stateLock = Any()

    private val _discovered = MutableStateFlow<List<DiscoveredPc>>(emptyList())
    val discovered: StateFlow<List<DiscoveredPc>> = _discovered.asStateFlow()

    private val _discovering = MutableStateFlow(false)
    val discovering: StateFlow<Boolean> = _discovering.asStateFlow()

    private val _resolvedServices = MutableSharedFlow<DiscoveredPc>(
        extraBufferCapacity = 32,
        onBufferOverflow = BufferOverflow.DROP_OLDEST,
    )
    val resolvedServices: SharedFlow<DiscoveredPc> = _resolvedServices.asSharedFlow()

    private var uiConsumers = 0
    private var probing = false
    private var probeJob: Job? = null
    private var activeDiscoveryListener: NsdManager.DiscoveryListener? = null
    private val entriesByServiceName = ConcurrentHashMap<String, DiscoveredPc>()
    private val api34Callbacks = ConcurrentHashMap<String, Any>()
    private val legacyResolveChannel = Channel<NsdServiceInfo>(capacity = 32, onBufferOverflow = BufferOverflow.DROP_OLDEST)
    private var legacyWorkerJob: Job? = null

    fun acquireUiDiscovery() {
        synchronized(stateLock) {
            uiConsumers++
            ensureStartedLocked()
        }
    }

    fun releaseUiDiscovery() {
        synchronized(stateLock) {
            if (uiConsumers > 0) uiConsumers--
            if (uiConsumers == 0 && !probing) {
                stopLocked()
            }
        }
    }

    fun probeOnce(durationMs: Long = 12_000L) {
        synchronized(stateLock) {
            probeJob?.cancel()
            probing = true
            ensureStartedLocked()
            probeJob = scope.launch {
                delay(durationMs)
                synchronized(stateLock) {
                    probing = false
                    if (uiConsumers == 0) stopLocked()
                }
            }
        }
    }

    fun stopAll() {
        synchronized(stateLock) {
            uiConsumers = 0
            probing = false
            probeJob?.cancel()
            probeJob = null
            stopLocked()
        }
    }

    private fun ensureStartedLocked() {
        val manager = nsdManager ?: return
        if (activeDiscoveryListener != null) return

        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.UPSIDE_DOWN_CAKE && legacyWorkerJob?.isActive != true) {
            legacyWorkerJob = scope.launch(Dispatchers.IO) {
                for (info in legacyResolveChannel) {
                    if (activeDiscoveryListener == null) break
                    val resolved = withTimeoutOrNull(5_000L) {
                        resolveLegacy(manager, info)
                    }
                    if (resolved != null) {
                        onResolved(resolved)
                    }
                }
            }
        }

        val listener = object : NsdManager.DiscoveryListener {
            override fun onDiscoveryStarted(regType: String) {
                _discovering.value = true
            }

            override fun onServiceFound(serviceInfo: NsdServiceInfo) {
                if (!serviceInfo.serviceType.contains("_openfy._tcp")) return
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                    registerInfoCallbackApi34(manager, serviceInfo)
                } else {
                    legacyResolveChannel.trySend(serviceInfo)
                }
            }

            override fun onServiceLost(serviceInfo: NsdServiceInfo) {
                val key = serviceInfo.serviceName
                entriesByServiceName.remove(key)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                    unregisterInfoCallbackApi34(manager, key)
                }
                publishList()
            }

            override fun onDiscoveryStopped(serviceType: String) {
                _discovering.value = false
            }

            override fun onStartDiscoveryFailed(serviceType: String, errorCode: Int) {
                _discovering.value = false
                synchronized(stateLock) {
                    if (activeDiscoveryListener === this) activeDiscoveryListener = null
                }
            }

            override fun onStopDiscoveryFailed(serviceType: String, errorCode: Int) {
                _discovering.value = false
            }
        }

        activeDiscoveryListener = listener
        _discovering.value = true
        runCatching {
            manager.discoverServices(SYNC_SERVICE_TYPE, NsdManager.PROTOCOL_DNS_SD, listener)
        }.onFailure {
            activeDiscoveryListener = null
            _discovering.value = false
        }
    }

    private fun stopLocked() {
        val manager = nsdManager
        val listener = activeDiscoveryListener
        activeDiscoveryListener = null
        _discovering.value = false

        if (manager != null && listener != null) {
            runCatching { manager.stopServiceDiscovery(listener) }
        }
        if (manager != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            for (key in api34Callbacks.keys.toList()) {
                unregisterInfoCallbackApi34(manager, key)
            }
        }
        legacyWorkerJob?.cancel()
        legacyWorkerJob = null
        while (legacyResolveChannel.tryReceive().isSuccess) {
            // Drain stale pending entries.
        }
        entriesByServiceName.clear()
        publishList()
    }

    @RequiresApi(Build.VERSION_CODES.UPSIDE_DOWN_CAKE)
    private fun registerInfoCallbackApi34(manager: NsdManager, serviceInfo: NsdServiceInfo) {
        val key = serviceInfo.serviceName
        unregisterInfoCallbackApi34(manager, key)
        val callback = object : NsdManager.ServiceInfoCallback {
            override fun onServiceInfoCallbackRegistrationFailed(errorCode: Int) {
                api34Callbacks.remove(key)
            }

            override fun onServiceUpdated(updatedInfo: NsdServiceInfo) {
                parseDiscovered(updatedInfo)?.let(::onResolved)
            }

            override fun onServiceLost() {
                entriesByServiceName.remove(key)
                publishList()
            }

            override fun onServiceInfoCallbackUnregistered() {
                api34Callbacks.remove(key)
            }
        }
        api34Callbacks[key] = callback
        runCatching {
            manager.registerServiceInfoCallback(serviceInfo, executor, callback)
        }.onFailure {
            api34Callbacks.remove(key)
        }
    }

    @RequiresApi(Build.VERSION_CODES.UPSIDE_DOWN_CAKE)
    private fun unregisterInfoCallbackApi34(manager: NsdManager, serviceName: String) {
        val callback = api34Callbacks.remove(serviceName) as? NsdManager.ServiceInfoCallback ?: return
        runCatching { manager.unregisterServiceInfoCallback(callback) }
    }

    @Suppress("DEPRECATION")
    private suspend fun resolveLegacy(manager: NsdManager, serviceInfo: NsdServiceInfo): DiscoveredPc? =
        suspendCancellableCoroutine { cont ->
            val listener = object : NsdManager.ResolveListener {
                override fun onResolveFailed(info: NsdServiceInfo, errorCode: Int) {
                    if (cont.isActive) cont.resume(null)
                }

                override fun onServiceResolved(info: NsdServiceInfo) {
                    if (cont.isActive) cont.resume(parseDiscovered(info))
                }
            }
            try {
                manager.resolveService(serviceInfo, listener)
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                if (cont.isActive) cont.resume(null)
            }
        }

    private fun parseDiscovered(info: NsdServiceInfo): DiscoveredPc? {
        val attrs = info.attributes.orEmpty()
        val id = attrs["id"]?.toString(Charsets.UTF_8)?.trim()
            ?.takeIf(::isValidUuid)
            ?: return null
        val displayName = attrs["name"]?.toString(Charsets.UTF_8)?.trim()
            ?.takeIf { it.isNotEmpty() }
            ?: info.serviceName.removePrefix("Openfy ").trim().ifEmpty { info.serviceName }
        val host = selectIpv4Host(info) ?: return null
        val port = info.port.takeIf(::isValidPort) ?: return null
        return DiscoveredPc(
            serviceName = info.serviceName,
            serviceId = id,
            name = displayName,
            host = host,
            port = port,
        )
    }

    @Suppress("DEPRECATION")
    private fun selectIpv4Host(info: NsdServiceInfo): String? {
        val candidates: List<InetAddress> = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            info.hostAddresses
        } else {
            listOfNotNull(info.host)
        }
        val ipv4 = candidates.filterIsInstance<Inet4Address>()
        val preferred = ipv4.firstOrNull { !it.isLoopbackAddress && !it.isLinkLocalAddress }
            ?: ipv4.firstOrNull { !it.isLoopbackAddress }
            ?: ipv4.firstOrNull()
        return preferred?.hostAddress?.takeIf(::isValidIpv4)
    }

    private fun onResolved(pc: DiscoveredPc) {
        entriesByServiceName[pc.serviceName] = pc
        publishList()
        _resolvedServices.tryEmit(pc)
    }

    private fun publishList() {
        _discovered.value = entriesByServiceName.values
            .distinctBy { it.serviceId }
            .sortedWith(compareBy({ it.name.lowercase() }, { it.host }))
    }
}
