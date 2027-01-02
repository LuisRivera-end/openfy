package app.openfy.android.sync

import app.openfy.android.data.DiagnosticsLog
import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.os.SystemClock
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleOwner
import androidx.room.withTransaction
import androidx.work.Constraints
import androidx.work.CoroutineWorker
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.ExistingWorkPolicy
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import app.openfy.android.OpenfyApplication
import app.openfy.android.data.CollectionRules
import app.openfy.android.data.LibraryDao
import app.openfy.android.data.OutboxRow
import app.openfy.android.data.SavedAlbums
import app.openfy.android.data.applySavedAlbums
import app.openfy.android.data.PlaylistRow
import app.openfy.android.data.SyncMeta
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.flow.getAndUpdate
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.long
import kotlinx.serialization.json.longOrNull
import kotlinx.serialization.json.put
import kotlinx.serialization.json.buildJsonObject
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import java.security.KeyStore
import java.util.Base64
import java.util.UUID
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicLong
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

enum class SyncErrorKind {
    QrInvalid,
    CodeInvalid,
    PinMismatch,
    Unreachable,
    Unauthorized,
    Conflict,
}

enum class SyncConnectionStatus {
    Unlinked,
    Connecting,
    ConnectedLive,
    Synced,
    Offline,
    PinMismatch,
    AuthRequired,
}

class SyncException(
    val kind: SyncErrorKind,
    message: String,
) : IllegalStateException(message)

data class SyncUiState(
    val linked: Boolean = false,
    val serviceId: String = "",
    val pcName: String = "",
    val host: String = "",
    val port: Int = PREFERRED_SYNC_PORT,
    val syncLibrary: Boolean = true,
    val syncTelemetry: Boolean = false,
    val telemetryConfirmedAt: Long = 0L,
    val preferencesUpdatedAt: Long = 0L,
    val connectionStatus: SyncConnectionStatus = SyncConnectionStatus.Unlinked,
    val liveConnected: Boolean = false,
    val syncing: Boolean = false,
    val legacyNotice: Boolean = false,
    val lastErrorKey: String? = null,
)

private data class EndpointConfig(
    val linked: Boolean,
    val serviceId: String,
    val host: String,
    val port: Int,
    val pin: String,
    val generation: Long,
)

internal const val TELEMETRY_BACKGROUND_MS = 5 * 60_000L

/** Wait before sending saved listening; [sinceExchangeMs] is the time since the last exchange started. */
internal fun telemetrySyncDelayMs(foreground: Boolean, playing: Boolean, sinceExchangeMs: Long): Long =
    if (foreground || !playing) 0L else (TELEMETRY_BACKGROUND_MS - sinceExchangeMs).coerceIn(0L, TELEMETRY_BACKGROUND_MS)

class SyncClient(private val app: OpenfyApplication) {
    private val prefs = app.getSharedPreferences("sync", Context.MODE_PRIVATE)
    private val mutex = Mutex()
    private val events = SyncEvents(app.http)
    val discovery = LanDiscovery(app, app.scope)

    private val isForeground = MutableStateFlow(false)
    private val isPlaying = MutableStateFlow(false)
    private val hasNetwork = MutableStateFlow(checkNetworkAvailable())
    private val testLiveOverride = MutableStateFlow<Boolean?>(null)
    private val endpointGeneration = MutableStateFlow(0L)
    private val monitoringStarted = AtomicBoolean(false)

    private val remoteEventSeq = AtomicLong(0L)
    private val localEventSeq = AtomicLong(0L)
    @Volatile private var telemetryPending = false
    @Volatile private var exchangedAt = SystemClock.elapsedRealtime()
    private var telemetryJob: Job? = null
    private var remoteDebounceJob: Job? = null
    private var localDebounceJob: Job? = null

    val status = MutableStateFlow("Sin vincular")
    private val _state = MutableStateFlow(SyncUiState())
    val state: StateFlow<SyncUiState> = _state.asStateFlow()

    val linked: Boolean get() = prefs.contains("token") && !prefs.getString("pin", null).isNullOrBlank()
    val origin: String
        get() {
            val host = prefs.getString("host", "").orEmpty()
            val port = prefs.getInt("port", PREFERRED_SYNC_PORT)
            return if (host.isNotBlank()) "https://$host:$port" else ""
        }

    init {
        migrateLegacyTailscaleLinkIfNeeded()
        refreshState()
        status.value = if (linked) "Lista para sincronizar" else "Sin vincular"
    }

    private fun migrateLegacyTailscaleLinkIfNeeded() {
        val hasToken = prefs.contains("token")
        val pin = prefs.getString("pin", null)
        if (hasToken && pin.isNullOrBlank()) {
            prefs.edit()
                .remove("token")
                .remove("device")
                .remove("origin")
                .remove("serviceId")
                .remove("pin")
                .remove("host")
                .remove("port")
                .remove("name")
                .remove("syncLibrary")
                .remove("syncTelemetry")
                .remove("telemetryConfirmedAt")
                .remove("preferencesUpdatedAt")
                .remove("telemetryCursor")
                .putBoolean("legacyNotice", true)
                .apply()
            WorkManager.getInstance(app).cancelUniqueWork("openfy-sync-periodic")
        }
    }

    private fun checkNetworkAvailable(): Boolean {
        val cm = app.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager ?: return true
        val active = cm.activeNetwork ?: return false
        val caps = cm.getNetworkCapabilities(active) ?: return false
        return caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) ||
            caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) ||
            caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET)
    }

    private fun readPreferences(): SyncPreferences = SyncPreferences(
        syncLibrary = prefs.getBoolean("syncLibrary", true),
        syncTelemetry = prefs.getBoolean("syncTelemetry", false),
        telemetryConfirmedAt = prefs.getLong("telemetryConfirmedAt", 0L),
        preferencesUpdatedAt = prefs.getLong("preferencesUpdatedAt", 0L),
    )

    private fun currentEndpoint(): EndpointConfig = EndpointConfig(
        linked = linked,
        serviceId = prefs.getString("serviceId", "").orEmpty(),
        host = prefs.getString("host", "").orEmpty(),
        port = prefs.getInt("port", PREFERRED_SYNC_PORT),
        pin = prefs.getString("pin", "").orEmpty(),
        generation = endpointGeneration.value,
    )

    private fun refreshState(
        connectionStatus: SyncConnectionStatus = _state.value.connectionStatus,
        liveConnected: Boolean = _state.value.liveConnected,
        syncing: Boolean = _state.value.syncing,
        lastErrorKey: String? = _state.value.lastErrorKey,
    ) {
        val isLinked = linked
        val pref = readPreferences()
        val effectiveStatus = when {
            !isLinked -> SyncConnectionStatus.Unlinked
            connectionStatus == SyncConnectionStatus.Unlinked -> SyncConnectionStatus.Synced
            else -> connectionStatus
        }
        _state.value = SyncUiState(
            linked = isLinked,
            serviceId = prefs.getString("serviceId", "").orEmpty(),
            pcName = prefs.getString("name", "").orEmpty(),
            host = prefs.getString("host", "").orEmpty(),
            port = prefs.getInt("port", PREFERRED_SYNC_PORT),
            syncLibrary = pref.syncLibrary,
            syncTelemetry = pref.syncTelemetry,
            telemetryConfirmedAt = pref.telemetryConfirmedAt,
            preferencesUpdatedAt = pref.preferencesUpdatedAt,
            connectionStatus = effectiveStatus,
            liveConnected = isLinked && liveConnected,
            syncing = syncing,
            legacyNotice = prefs.getBoolean("legacyNotice", false),
            lastErrorKey = if (!isLinked && lastErrorKey == "lanSync.pinMismatch") lastErrorKey else if (isLinked) lastErrorKey else lastErrorKey,
        )
    }

    fun startMonitoring(processLifecycle: Lifecycle) {
        if (!monitoringStarted.compareAndSet(false, true)) return

        processLifecycle.addObserver(object : DefaultLifecycleObserver {
            override fun onStart(owner: LifecycleOwner) {
                isForeground.value = true
                if (telemetryPending) scheduleTelemetry()
                if (linked) {
                    discovery.probeOnce()
                }
            }

            override fun onStop(owner: LifecycleOwner) {
                isForeground.value = false
            }
        })

        app.scope.launch {
            app.nowPlaying
                .map { it.playing }
                .distinctUntilChanged()
                .collect { playing ->
                    isPlaying.value = playing
                    if (!playing && telemetryPending) scheduleTelemetry()
                }
        }

        val cm = app.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
        if (cm != null) {
            runCatching {
                cm.registerDefaultNetworkCallback(object : ConnectivityManager.NetworkCallback() {
                    override fun onAvailable(network: Network) {
                        val wasAvailable = hasNetwork.getAndUpdate { true }
                        if (linked) {
                            discovery.probeOnce()
                            if (!wasAvailable) {
                                endpointGeneration.value++
                            }
                            schedule()
                        }
                    }

                    override fun onLost(network: Network) {
                        hasNetwork.value = checkNetworkAvailable()
                    }

                    override fun onCapabilitiesChanged(network: Network, capabilities: NetworkCapabilities) {
                        val available = capabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) ||
                            capabilities.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) ||
                            capabilities.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET)
                        if (available && !hasNetwork.getAndUpdate { true } && linked) {
                            discovery.probeOnce()
                            endpointGeneration.value++
                            schedule()
                        }
                    }
                })
            }
        }

        // Watch resolved mDNS services to track PC IP/port changes for the linked serviceId.
        app.scope.launch {
            discovery.resolvedServices.collect { pc ->
                if (!linked) return@collect
                val savedId = prefs.getString("serviceId", "").orEmpty()
                if (savedId.isNotBlank() && pc.serviceId.equals(savedId, ignoreCase = true)) {
                    onLinkedServiceResolved(pc)
                }
            }
        }

        // Maintain live SSE while foregrounded or playing, when linked and reachable.
        app.scope.launch {
            val activeFlow = combine(isForeground, isPlaying, testLiveOverride) { fg, playing, override ->
                override ?: (fg || playing)
            }
            combine(
                _state.map { it.linked }.distinctUntilChanged(),
                activeFlow,
                hasNetwork,
                endpointGeneration,
            ) { isLinked, active, network, _ ->
                isLinked && active && network
            }.collectLatest { shouldRun ->
                if (!shouldRun) {
                    refreshState(liveConnected = false)
                    return@collectLatest
                }
                val ep = currentEndpoint()
                if (!ep.linked || ep.host.isBlank() || !isValidPort(ep.port) || !isValidSpkiPin(ep.pin)) {
                    return@collectLatest
                }
                val bearer = runCatching { token() }.getOrNull() ?: return@collectLatest
                events.listen(
                    host = ep.host,
                    port = ep.port,
                    pin = ep.pin,
                    token = bearer,
                    onConnectedChanged = { connected ->
                        val nextStatus = when {
                            connected -> SyncConnectionStatus.ConnectedLive
                            _state.value.connectionStatus == SyncConnectionStatus.PinMismatch -> SyncConnectionStatus.PinMismatch
                            _state.value.connectionStatus == SyncConnectionStatus.AuthRequired -> SyncConnectionStatus.AuthRequired
                            else -> SyncConnectionStatus.Offline
                        }
                        refreshState(
                            connectionStatus = nextStatus,
                            liveConnected = connected,
                            lastErrorKey = if (connected) null else _state.value.lastErrorKey,
                        )
                    },
                    onSyncAvailable = {
                        triggerRemoteDebounce()
                    },
                    onUnauthorized = {
                        status.value = "Vuelve a vincular el dispositivo desde Windows."
                        refreshState(
                            connectionStatus = SyncConnectionStatus.AuthRequired,
                            liveConnected = false,
                        )
                    },
                    onPinMismatch = {
                        status.value = "Este PC no coincide con el que vinculaste. Vuelve a vincularlo."
                        refreshState(
                            connectionStatus = SyncConnectionStatus.PinMismatch,
                            liveConnected = false,
                            lastErrorKey = "lanSync.pinMismatch",
                        )
                    },
                )
            }
        }

        // Observe local library outbox changes (2 s debounce).
        app.scope.launch {
            app.database.library().observeOutboxCount()
                .drop(1)
                .collect { count ->
                    if (count > 0 && linked && readPreferences().syncLibrary) {
                        triggerLocalDebounce()
                    }
                }
        }

        app.scope.launch {
            app.database.library().observePendingSavedAlbums()
                .drop(1)
                .collect { count ->
                    if (count > 0 && linked && readPreferences().syncLibrary) {
                        triggerLocalDebounce()
                    }
                }
        }

        // Observe local listening session saves (2 s debounce).
        app.scope.launch {
            app.telemetry.localChanges.collect {
                if (linked && readPreferences().syncTelemetry) {
                    telemetryPending = true
                    scheduleTelemetry()
                }
            }
        }
    }

    internal fun setLiveActiveForTest(active: Boolean?) {
        testLiveOverride.value = active
    }

    /**
     * A song saves its progress every 15 s. In the background that would wake the radio as often, so those saves travel
     * together; pausing or opening the app sends them right away. Library edits never wait.
     */
    @Synchronized private fun scheduleTelemetry() {
        telemetryJob?.cancel()
        telemetryJob = app.scope.launch {
            delay(telemetrySyncDelayMs(isForeground.value, isPlaying.value, SystemClock.elapsedRealtime() - exchangedAt))
            if (telemetryPending) triggerLocalDebounce()
        }
    }

    private fun triggerRemoteDebounce() {
        val seq = remoteEventSeq.incrementAndGet()
        remoteDebounceJob?.cancel()
        remoteDebounceJob = app.scope.launch {
            delay(1_000L)
            if (remoteEventSeq.get() == seq && linked) {
                runCatching { exchange() }
            }
        }
    }

    private fun triggerLocalDebounce() {
        val seq = localEventSeq.incrementAndGet()
        localDebounceJob?.cancel()
        localDebounceJob = app.scope.launch {
            delay(2_000L)
            if (localEventSeq.get() == seq && linked) {
                runCatching { exchange() }
            }
        }
    }

    private suspend fun onLinkedServiceResolved(pc: DiscoveredPc) {
        val prevHost = prefs.getString("host", "").orEmpty()
        val prevPort = prefs.getInt("port", PREFERRED_SYNC_PORT)
        val prevName = prefs.getString("name", "").orEmpty()
        val endpointChanged = prevHost != pc.host || prevPort != pc.port
        val nameChanged = pc.name.isNotBlank() && prevName != pc.name

        var acceptEndpoint = endpointChanged
        if (endpointChanged) {
            // Never move the link to an address that does not present the pinned certificate.
            acceptEndpoint = isValidIpv4(pc.host) && isValidPort(pc.port) &&
                verifyPinnedEndpoint(pc.host, pc.port, prefs.getString("pin", "").orEmpty())
        }

        if (acceptEndpoint || nameChanged) {
            val editor = prefs.edit()
            if (acceptEndpoint) editor.putString("host", pc.host).putInt("port", pc.port)
            if (nameChanged) editor.putString("name", pc.name)
            withContext(Dispatchers.IO) { editor.commit() }
            refreshState()
        }
        if (acceptEndpoint || (!endpointChanged && !_state.value.liveConnected)) {
            endpointGeneration.value++
            app.scope.launch { runCatching { exchange() } }
        }
    }

    /** True when a TLS handshake with [host]:[port] presents exactly the pinned certificate key. */
    private suspend fun verifyPinnedEndpoint(host: String, port: Int, pin: String): Boolean {
        if (!isValidSpkiPin(pin)) return false
        return withContext(Dispatchers.IO) {
            val tls = PinnedTls.pinnedClient(app.http, pin, connectTimeoutSeconds = 3, readTimeoutSeconds = 3)
            try {
                // Any HTTP answer proves the handshake passed the pin check; the body is irrelevant.
                tls.client.newCall(Request.Builder().url("https://$host:$port/").get().build())
                    .execute().use { true }
            } catch (error: CancellationException) {
                throw error
            } catch (error: Exception) {
                // Mismatch or unreachable: keep the saved endpoint and do not flag PinMismatch.
                android.util.Log.d("OpenfySync", "Discovered endpoint rejected (${if (tls.isPinMismatch(error)) "pin" else "unreachable"})")
                false
            }
        }
    }

    fun dismissLegacyNotice() {
        prefs.edit().putBoolean("legacyNotice", false).apply()
        refreshState()
    }

    private fun key(): SecretKey {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (store.getKey("openfy.sync", null) as? SecretKey)?.let { return it }
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").apply {
            init(
                KeyGenParameterSpec.Builder("openfy.sync", KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                    .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                    .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                    .build()
            )
        }.generateKey()
    }

    private fun seal(token: String): String {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, key())
        return Base64.getEncoder().encodeToString(cipher.iv + cipher.doFinal(token.toByteArray()))
    }

    private fun token(): String {
        val raw = prefs.getString("token", null) ?: error("Sin vincular")
        val bytes = Base64.getDecoder().decode(raw)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, bytes.copyOfRange(0, 12)))
        return String(cipher.doFinal(bytes.copyOfRange(12, bytes.size)), Charsets.UTF_8)
    }

    /** Pairs via scanned QR payload JSON string (pre-verified SPKI pin). */
    suspend fun pairWithQr(qrText: String) {
        val payload = parsePairingPayload(qrText)
            ?: throw SyncException(SyncErrorKind.QrInvalid, "Ese código QR no es de Openfy.")
        pairWithQr(payload)
    }

    /** Pairs via parsed QR payload, trying each advertised IPv4 address with the payload's pin. */
    suspend fun pairWithQr(payload: PairingPayload) = withContext(Dispatchers.IO) {
        val deviceId = UUID.randomUUID().toString()
        val tls = PinnedTls.pinnedClient(app.http, payload.pin, connectTimeoutSeconds = 5, readTimeoutSeconds = 15)
        val body = buildJsonObject {
            put("code", payload.code)
            put("deviceId", deviceId)
            put("name", android.os.Build.MODEL.take(100))
        }

        var sawPinMismatch = false
        var lastError: Exception? = null
        var pairedHost: String? = null
        var pairResponse: JsonObject? = null

        for (ip in payload.ips) {
            tls.resetVerificationState()
            try {
                val res = post(tls, ip, payload.port, "pair", body, bearer = null)
                pairedHost = ip
                pairResponse = res
                break
            } catch (error: CancellationException) {
                throw error
            } catch (error: SyncException) {
                if (error.kind == SyncErrorKind.CodeInvalid) throw error
                if (error.kind == SyncErrorKind.PinMismatch) sawPinMismatch = true
                lastError = error
            } catch (error: Exception) {
                if (tls.isPinMismatch(error)) sawPinMismatch = true
                lastError = error
            }
        }

        if (pairedHost == null || pairResponse == null) {
            if (sawPinMismatch) {
                refreshState(lastErrorKey = "lanSync.pinMismatch")
                throw SyncException(
                    SyncErrorKind.PinMismatch,
                    "Este PC no coincide con el que vinculaste. Vuelve a vincularlo.",
                )
            }
            refreshState(lastErrorKey = "lanSync.unreachable")
            throw (lastError as? SyncException) ?: SyncException(
                SyncErrorKind.Unreachable,
                "No se pudo conectar con el PC. Comprueba que ambos estén en la misma red.",
            )
        }

        completePairing(
            deviceId = deviceId,
            serviceId = pairResponse["serviceId"]?.jsonPrimitive?.contentOrNull?.takeIf(::isValidUuid) ?: payload.id,
            pin = payload.pin,
            host = pairedHost,
            port = payload.port,
            name = pairResponse["name"]?.jsonPrimitive?.contentOrNull?.takeIf { it.isNotBlank() } ?: payload.name,
            token = pairResponse.getValue("token").jsonPrimitive.content,
        )
    }

    /** Pairs via discovered PC or manual IP:port + short code using Trust-On-First-Use (TOFU). */
    suspend fun pairWithCode(
        host: String,
        port: Int,
        rawCode: String,
        expectedServiceId: String? = null,
        expectedName: String? = null,
    ) = withContext(Dispatchers.IO) {
        if (!isValidIpv4(host) || !isValidPort(port)) {
            refreshState(lastErrorKey = "lanSync.unreachable")
            throw SyncException(
                SyncErrorKind.Unreachable,
                "No se pudo conectar con el PC. Comprueba que ambos estén en la misma red.",
            )
        }
        val normalizedCode = normalizePairingCode(rawCode)
        if (!isValidPairingCode(normalizedCode)) {
            refreshState(lastErrorKey = "lanSync.codeInvalid")
            throw SyncException(SyncErrorKind.CodeInvalid, "El código no es válido o ya caducó.")
        }

        val deviceId = UUID.randomUUID().toString()
        val tls = PinnedTls.tofuClient(app.http, connectTimeoutSeconds = 10, readTimeoutSeconds = 15)
        val body = buildJsonObject {
            put("code", normalizedCode)
            put("deviceId", deviceId)
            put("name", android.os.Build.MODEL.take(100))
        }

        val result = try {
            post(tls, host, port, "pair", body, bearer = null)
        } catch (error: SyncException) {
            refreshState(lastErrorKey = errorKeyFor(error.kind))
            throw error
        }

        val observedPin = tls.observedPin?.takeIf(::isValidSpkiPin)
            ?: throw SyncException(
                SyncErrorKind.PinMismatch,
                "No se pudo verificar la identidad del PC.",
            )

        val responseServiceId = result["serviceId"]?.jsonPrimitive?.contentOrNull?.takeIf(::isValidUuid)
            ?: expectedServiceId?.takeIf(::isValidUuid)
            ?: ""
        val responseName = result["name"]?.jsonPrimitive?.contentOrNull?.takeIf { it.isNotBlank() }
            ?: expectedName.orEmpty()

        completePairing(
            deviceId = deviceId,
            serviceId = responseServiceId,
            pin = observedPin,
            host = host,
            port = port,
            name = responseName,
            token = result.getValue("token").jsonPrimitive.content,
        )
    }

    /** Pairs via manual `IPv4[:port]` input + short code using TOFU. */
    suspend fun pairManual(addressInput: String, rawCode: String) {
        val parsed = parseManualAddress(addressInput) ?: run {
            refreshState(lastErrorKey = "lanSync.unreachable")
            throw SyncException(
                SyncErrorKind.Unreachable,
                "No se pudo conectar con el PC. Comprueba que ambos estén en la misma red.",
            )
        }
        pairWithCode(parsed.host, parsed.port, rawCode)
    }

    /** Compatibility entry point for instrumentation callers passing `host:port` or `https://host:port`. */
    suspend fun pair(address: String, code: String) {
        val cleaned = address.trim().removePrefix("https://").trimEnd('/')
        pairManual(cleaned, code)
    }

    private suspend fun completePairing(
        deviceId: String,
        serviceId: String,
        pin: String,
        host: String,
        port: Int,
        name: String,
        token: String,
    ) {
        val sealedToken = withContext(Dispatchers.IO) { seal(token) }
        mutex.withLock {
            withContext(Dispatchers.IO) {
                resetAndSeedLibrary()
                // A previous link's PC history must not stay mixed into the new link's totals.
                app.telemetry.purgeRemote()
                app.telemetry.resetSent()

                prefs.edit()
                    .putString("serviceId", serviceId)
                    .putString("pin", pin)
                    .putString("host", host)
                    .putInt("port", port)
                    .putString("name", name)
                    .putString("device", deviceId)
                    .putString("token", sealedToken)
                    .putBoolean("syncLibrary", true)
                    .putBoolean("syncTelemetry", false)
                    .putLong("telemetryConfirmedAt", 0L)
                    .putLong("preferencesUpdatedAt", 0L)
                    .putLong("telemetryCursor", 0L)
                    .putBoolean("legacyNotice", false)
                    .remove("origin")
                    .commit()
            }
        }

        status.value = "Lista para sincronizar"
        refreshState(
            connectionStatus = SyncConnectionStatus.Connecting,
            liveConnected = false,
            lastErrorKey = null,
        )
        endpointGeneration.value++
        schedule()
        exchange()
    }

    /**
     * Resets the library cursor and revision metadata and enqueues every favorite and shared
     * playlist once, so edits made while sync was off (or before a new link) reach the PC.
     */
    private suspend fun resetAndSeedLibrary() {
        app.database.withTransaction {
            val dao = app.database.library()
            dao.putMeta(SyncMeta("cursor", "0"))
            dao.resetSyncRevisions()
            dao.putMeta(SyncMeta("savedAlbumsCursor", "0"))
            dao.deleteSavedAlbumTombstones()
            dao.markSavedAlbumsPending()
            // Existing local edits are already in the outbox. Seed any imported favorites/playlists once.
            var sequence = dao.meta("sequence")?.toLongOrNull() ?: 0
            for (song in dao.songs().filter { it.source == "youtube" && it.favorite }) {
                if (dao.pendingFor(song.id).isEmpty()) {
                    dao.enqueue(
                        OutboxRow(
                            UUID.randomUUID().toString(),
                            ++sequence,
                            "favorite",
                            song.id,
                            0,
                            buildJsonObject {
                                put("song", Json.parseToJsonElement(song.metadata))
                                put("favorite", true)
                            }.toString(),
                        )
                    )
                }
            }
            for (row in dao.playlists().filterNot { it.localOnly }) {
                dao.putPlaylist(row.copy(syncRevision = 0))
                dao.rebase(row.id, 0, 0)
                if (dao.pendingFor(row.id).isEmpty()) {
                    dao.enqueue(
                        OutboxRow(
                            UUID.randomUUID().toString(),
                            ++sequence,
                            "playlist",
                            row.id,
                            0,
                            app.repository.playlistPayload(row).toString(),
                        )
                    )
                }
            }
            dao.putMeta(SyncMeta("sequence", sequence.toString()))
        }
    }

    /** Saves the user's Joint/Separate choice from the post-pairing dialog and syncs it. */
    suspend fun chooseTelemetryPreference(joint: Boolean) {
        if (applyPreferenceChange(telemetry = joint, library = null)) runCatching { exchange() }
    }

    suspend fun setSyncLibrary(enabled: Boolean) {
        if (applyPreferenceChange(telemetry = null, library = enabled)) runCatching { exchange() }
    }

    suspend fun setSyncTelemetry(enabled: Boolean) {
        if (applyPreferenceChange(telemetry = enabled, library = null)) runCatching { exchange() }
    }

    /**
     * Applies a local preference toggle and its purge/reset under the same lock as [exchange], so a
     * toggle made during an in-flight exchange can never be overwritten by that exchange's response.
     */
    private suspend fun applyPreferenceChange(telemetry: Boolean?, library: Boolean?): Boolean {
        val applied = mutex.withLock {
            withContext(Dispatchers.IO) {
                if (!linked) return@withContext false
                val stored = readPreferences()
                val now = nextPreferencesTimestamp(System.currentTimeMillis(), stored.preferencesUpdatedAt)
                val editor = prefs.edit().putLong("preferencesUpdatedAt", now)
                if (telemetry != null) {
                    editor.putBoolean("syncTelemetry", telemetry)
                    editor.putLong("telemetryConfirmedAt", now)
                    if (telemetry != stored.syncTelemetry) editor.putLong("telemetryCursor", 0L)
                }
                if (library != null) editor.putBoolean("syncLibrary", library)
                editor.commit()

                if (telemetry != null) {
                    if (stored.syncTelemetry && !telemetry) {
                        app.telemetry.purgeRemote()
                    } else if (!stored.syncTelemetry && telemetry) {
                        app.telemetry.resetSent()
                    }
                }
                if (library != null && library != stored.syncLibrary) {
                    if (!library) {
                        app.database.withTransaction { clearOutboxLocked(app.database.library()) }
                    } else {
                        resetAndSeedLibrary()
                    }
                }
                true
            }
        }
        if (applied) refreshState()
        return applied
    }

    fun unlink() {
        remoteDebounceJob?.cancel()
        localDebounceJob?.cancel()
        prefs.edit()
            .remove("token")
            .remove("device")
            .remove("origin")
            .remove("serviceId")
            .remove("pin")
            .remove("host")
            .remove("port")
            .remove("name")
            .remove("syncLibrary")
            .remove("syncTelemetry")
            .remove("telemetryConfirmedAt")
            .remove("preferencesUpdatedAt")
            .remove("telemetryCursor")
            .apply()
        // Drop the previous link's PC history once any in-flight exchange has finished.
        app.scope.launch {
            mutex.withLock {
                if (!linked) runCatching { app.telemetry.purgeRemote() }
            }
        }
        WorkManager.getInstance(app).cancelUniqueWork("openfy-sync-periodic")
        WorkManager.getInstance(app).cancelUniqueWork("openfy-sync-now")
        endpointGeneration.value++
        status.value = "Sin vincular"
        refreshState(
            connectionStatus = SyncConnectionStatus.Unlinked,
            liveConnected = false,
            syncing = false,
            lastErrorKey = null,
        )
    }

    fun schedule() {
        app.scope.launch { app.downloads.syncCollections() }
        if (!linked) return
        val constraints = Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build()
        WorkManager.getInstance(app).enqueueUniquePeriodicWork(
            "openfy-sync-periodic",
            ExistingPeriodicWorkPolicy.KEEP,
            PeriodicWorkRequestBuilder<SyncWorker>(15, TimeUnit.MINUTES).setConstraints(constraints).build(),
        )
        WorkManager.getInstance(app).enqueueUniqueWork(
            "openfy-sync-now",
            ExistingWorkPolicy.APPEND_OR_REPLACE,
            OneTimeWorkRequestBuilder<SyncWorker>().setConstraints(constraints).build(),
        )
    }

    suspend fun exchange() = mutex.withLock { withContext(Dispatchers.IO) {
        if (!linked) return@withContext
        val host = prefs.getString("host", "").orEmpty()
        val port = prefs.getInt("port", PREFERRED_SYNC_PORT)
        val pin = prefs.getString("pin", "").orEmpty()
        if (!isValidIpv4(host) || !isValidPort(port) || !isValidSpkiPin(pin)) return@withContext

        val bearer = runCatching { token() }.getOrNull() ?: return@withContext
        val tls = PinnedTls.pinnedClient(app.http, pin, connectTimeoutSeconds = 15, readTimeoutSeconds = 15)
        val linkDeviceId = prefs.getString("device", "").orEmpty()

        remoteEventSeq.incrementAndGet()
        localEventSeq.incrementAndGet()
        telemetryPending = false
        exchangedAt = SystemClock.elapsedRealtime()
        status.value = "Sincronizando…"
        refreshState(syncing = true, lastErrorKey = null)

        try {
            var more: Boolean
            do {
                val dao = app.database.library()
                val currentPrefs = readPreferences()
                if (!currentPrefs.syncLibrary) {
                    app.database.withTransaction { clearOutboxLocked(dao) }
                }

                val pendingOps = if (currentPrefs.syncLibrary) dao.pending() else emptyList()
                val listeningDeviceId = app.telemetry.listeningDeviceId()
                val currentTelemetryCursor = prefs.getLong("telemetryCursor", 0L)
                val pendingSessions = if (currentPrefs.syncTelemetry) app.telemetry.pending(100) else emptyList()

                val requestBody = buildJsonObject {
                    put("deviceId", prefs.getString("device", "")!!)
                    put("cursor", dao.meta("cursor")?.toLongOrNull() ?: 0L)
                    put(
                        "operations",
                        JsonArray(pendingOps.map { op ->
                            buildJsonObject {
                                put("operationId", op.operationId)
                                put("sequence", op.sequence)
                                put("kind", op.kind)
                                put("entityId", op.entityId)
                                put("baseRevision", op.baseRevision)
                                put("payload", Json.parseToJsonElement(op.payload))
                            }
                        }),
                    )
                    put("listeningDeviceId", listeningDeviceId)
                    put("preferences", currentPrefs.toJsonObject())
                    put("telemetryCursor", currentTelemetryCursor)
                    if (currentPrefs.syncLibrary) {
                        // Older PCs ignore both fields and return nothing: the changes stay pending.
                        put("savedAlbumsCursor", dao.meta("savedAlbumsCursor")?.toLongOrNull() ?: 0L)
                        put("savedAlbums", JsonArray(dao.pendingSavedAlbums(SavedAlbums.BATCH).map(SavedAlbums::toWire)))
                    }
                    if (currentPrefs.syncTelemetry) {
                        put("sessions", JsonArray(pendingSessions))
                    }
                }

                val result = post(tls, host, port, "exchange", requestBody, bearer)

                val latestStoredPrefs = readPreferences()
                val prevTelemetry = latestStoredPrefs.syncTelemetry
                val serverPrefsObj = result["preferences"] as? JsonObject
                val mergedPrefs = if (serverPrefsObj != null) {
                    mergeSyncPreferences(latestStoredPrefs, SyncPreferences.fromJsonObject(serverPrefsObj, latestStoredPrefs))
                } else {
                    latestStoredPrefs
                }

                var nextTelemetryCursor = prefs.getLong("telemetryCursor", currentTelemetryCursor)
                var telemetryActivatedNow = false
                if (prevTelemetry && !mergedPrefs.syncTelemetry) {
                    app.telemetry.purgeRemote()
                    nextTelemetryCursor = 0L
                } else if (!prevTelemetry && mergedPrefs.syncTelemetry) {
                    app.telemetry.resetSent()
                    nextTelemetryCursor = 0L
                    telemetryActivatedNow = true
                }

                var moreSavedAlbums = false
                val libraryReenabled = !latestStoredPrefs.syncLibrary && mergedPrefs.syncLibrary
                if (!mergedPrefs.syncLibrary) {
                    app.database.withTransaction { clearOutboxLocked(dao) }
                } else if (libraryReenabled) {
                    // Edits made while sync was off must reach the PC: reseed and refetch from scratch.
                    resetAndSeedLibrary()
                } else {
                    app.database.withTransaction {
                        for (ack in result["acknowledgements"]?.jsonArray.orEmpty().map { it.jsonObject }) {
                            val operationId = ack.getValue("operationId").jsonPrimitive.content
                            val op = pendingOps.find { it.operationId == operationId } ?: continue
                            dao.acknowledge(operationId)
                            val revision = ack.getValue("revision").jsonPrimitive.long
                            dao.putMeta(SyncMeta("revision:${op.entityId}", revision.toString()))
                            dao.rebase(op.entityId, revision, op.sequence)
                            dao.playlist(op.entityId)?.let { dao.putPlaylist(it.copy(syncRevision = revision)) }
                        }
                        for (change in result["changes"]?.jsonArray.orEmpty().map { it.jsonObject }) {
                            apply(change)
                        }
                        result["cursor"]?.jsonPrimitive?.longOrNull?.let { nextCursor ->
                            dao.putMeta(SyncMeta("cursor", nextCursor.toString()))
                        }
                        (result["savedAlbums"] as? JsonObject)?.let { moreSavedAlbums = app.repository.applySavedAlbums(it) }
                    }
                }

                val telemetryObj = result["telemetry"] as? JsonObject
                var acceptedCount = 0
                if (mergedPrefs.syncTelemetry && telemetryObj != null) {
                    val accepted = telemetryObj["accepted"]?.jsonArray.orEmpty().mapNotNull { elem ->
                        val obj = elem as? JsonObject ?: return@mapNotNull null
                        val id = obj["id"]?.jsonPrimitive?.contentOrNull ?: return@mapNotNull null
                        val seq = obj["sequence"]?.jsonPrimitive?.intOrNull ?: return@mapNotNull null
                        id to seq
                    }
                    acceptedCount = accepted.size
                    if (accepted.isNotEmpty()) {
                        app.telemetry.acknowledge(accepted)
                    }
                    val remoteSessions = telemetryObj["sessions"]?.jsonArray.orEmpty().mapNotNull { it as? JsonObject }
                    if (remoteSessions.isNotEmpty()) {
                        app.telemetry.applyRemote(remoteSessions)
                    }
                    telemetryObj["cursor"]?.jsonPrimitive?.longOrNull?.let { serverTelemetryCursor ->
                        nextTelemetryCursor = serverTelemetryCursor
                    }
                }

                // The link was removed or replaced while the request ran: discard this response.
                if (!linked || prefs.getString("device", "").orEmpty() != linkDeviceId) {
                    refreshState(syncing = false)
                    return@withContext
                }
                prefs.edit()
                    .putBoolean("syncLibrary", mergedPrefs.syncLibrary)
                    .putBoolean("syncTelemetry", mergedPrefs.syncTelemetry)
                    .putLong("telemetryConfirmedAt", mergedPrefs.telemetryConfirmedAt)
                    .putLong("preferencesUpdatedAt", mergedPrefs.preferencesUpdatedAt)
                    .putLong("telemetryCursor", nextTelemetryCursor)
                    .commit()

                val libHasMore = result["hasMore"]?.jsonPrimitive?.booleanOrNull == true
                val telHasMore = mergedPrefs.syncTelemetry && (telemetryObj?.get("hasMore")?.jsonPrimitive?.booleanOrNull == true)
                val moreLibPending = mergedPrefs.syncLibrary && dao.pending().isNotEmpty()
                val moreTelPending = mergedPrefs.syncTelemetry && (
                    (telemetryActivatedNow && app.telemetry.pending(1).isNotEmpty()) ||
                        (pendingSessions.size >= 100 && acceptedCount > 0 && app.telemetry.pending(1).isNotEmpty())
                    )
                more = libHasMore || moreSavedAlbums || telHasMore || moreLibPending || moreTelPending || libraryReenabled
            } while (more)

            app.downloads.syncCollections()
            status.value = "Biblioteca al día"
            refreshState(
                connectionStatus = if (_state.value.liveConnected) SyncConnectionStatus.ConnectedLive else SyncConnectionStatus.Synced,
                syncing = false,
                lastErrorKey = null,
            )
        } catch (error: CancellationException) {
            refreshState(syncing = false)
            throw error
        } catch (error: SyncException) {
            val nextStatus = when (error.kind) {
                SyncErrorKind.PinMismatch -> SyncConnectionStatus.PinMismatch
                SyncErrorKind.Unauthorized -> SyncConnectionStatus.AuthRequired
                else -> SyncConnectionStatus.Offline
            }
            status.value = error.message ?: "Pendiente de conexión con Windows"
            refreshState(
                connectionStatus = nextStatus,
                liveConnected = if (error.kind == SyncErrorKind.PinMismatch || error.kind == SyncErrorKind.Unauthorized) false else _state.value.liveConnected,
                syncing = false,
                lastErrorKey = errorKeyFor(error.kind),
            )
            throw error
        } catch (error: Exception) {
            val isMismatch = tls.isPinMismatch(error)
            val nextStatus = if (isMismatch) SyncConnectionStatus.PinMismatch else SyncConnectionStatus.Offline
            val errKey = if (isMismatch) "lanSync.pinMismatch" else "lanSync.unreachable"
            status.value = if (isMismatch) {
                "Este PC no coincide con el que vinculaste. Vuelve a vincularlo."
            } else {
                "Pendiente de conexión con Windows"
            }
            refreshState(
                connectionStatus = nextStatus,
                liveConnected = if (isMismatch) false else _state.value.liveConnected,
                syncing = false,
                lastErrorKey = errKey,
            )
            throw error
        }
    } }

    private suspend fun clearOutboxLocked(dao: LibraryDao) {
        while (true) {
            val batch = dao.pending()
            if (batch.isEmpty()) break
            for (op in batch) {
                dao.acknowledge(op.operationId)
            }
        }
    }

    private suspend fun apply(change: JsonObject) {
        val dao = app.database.library()
        val id = change.getValue("entityId").jsonPrimitive.content
        if (dao.pendingFor(id).isNotEmpty()) return
        val revision = change.getValue("revision").jsonPrimitive.long
        val known = maxOf(dao.meta("revision:$id")?.toLongOrNull() ?: 0, dao.playlist(id)?.syncRevision ?: 0)
        if (revision < known) return
        dao.putMeta(SyncMeta("revision:$id", revision.toString()))
        if (change.getValue("kind").jsonPrimitive.content == "favorite") {
            val payload = change.getValue("payload").jsonObject
            app.repository.saveRemote(payload.getValue("song").jsonObject)
            dao.favorite(id, payload.getValue("favorite").jsonPrimitive.boolean)
            if (payload.getValue("favorite").jsonPrimitive.boolean) dao.save(id)
        } else if (change.getValue("deleted").jsonPrimitive.boolean) {
            dao.playlist(id)?.let { row ->
                val local = CollectionRules.entries(row.entries).filterNot { it.startsWith("youtube:") }
                if (local.isNotEmpty()) {
                    dao.putPlaylist(
                        PlaylistRow(
                            UUID.randomUUID().toString(),
                            "${row.name} (local)",
                            CollectionRules.encode(local),
                            localOnly = true,
                        )
                    )
                }
            }
            dao.deletePlaylist(id)
        } else {
            val payload = change.getValue("payload").jsonObject
            payload.getValue("songs").jsonArray.forEach {
                val saved = app.repository.saveRemote(it.jsonObject)
                dao.save(saved.id)
            }
            val prior = dao.playlist(id)
            val combined = CollectionRules.applyPortable(
                prior?.let { CollectionRules.entries(it.entries) } ?: emptyList(),
                payload.getValue("trackIds").jsonArray.map { it.jsonPrimitive.content },
            )
            dao.putPlaylist(
                (prior ?: PlaylistRow(id, payload.getValue("name").jsonPrimitive.content)).copy(
                    name = payload.getValue("name").jsonPrimitive.content,
                    entries = CollectionRules.encode(combined),
                    syncRevision = revision,
                )
            )
        }
    }

    private suspend fun post(
        tls: PinnedTlsHandle,
        host: String,
        port: Int,
        path: String,
        body: JsonObject,
        bearer: String?,
    ): JsonObject = withContext(Dispatchers.IO) {
        val url = "https://$host:$port/api/sync/v1/$path"
        val request = Request.Builder()
            .url(url)
            .post(body.toString().toRequestBody("application/json".toMediaType()))
        if (bearer != null) {
            request.header("Authorization", "Bearer $bearer")
        }
        try {
            tls.client.newCall(request.build()).execute().use { response ->
                val text = response.body?.string().orEmpty()
                if (!response.isSuccessful) {
                    val serverError = runCatching {
                        (Json.parseToJsonElement(text) as? JsonObject)?.get("error")?.jsonPrimitive?.contentOrNull
                    }.getOrNull()
                    throw when (response.code) {
                        400 -> if (path == "pair") {
                            SyncException(
                                SyncErrorKind.CodeInvalid,
                                serverError ?: "El código no es válido o ya caducó.",
                            )
                        } else {
                            // A rejected exchange body is a protocol problem, never a bad pairing code.
                            SyncException(
                                SyncErrorKind.Unreachable,
                                "Windows rechazó la sincronización. Se conservan los cambios pendientes.",
                            )
                        }
                        401 -> SyncException(
                            SyncErrorKind.Unauthorized,
                            serverError ?: "Vuelve a vincular el dispositivo desde Windows.",
                        )
                        409 -> SyncException(
                            SyncErrorKind.Conflict,
                            serverError ?: "Hay cambios pendientes que necesitan volver a sincronizarse.",
                        )
                        else -> SyncException(
                            SyncErrorKind.Unreachable,
                            "Windows no está disponible. Se conservan los cambios pendientes.",
                        )
                    }
                }
                Json.parseToJsonElement(text).jsonObject
            }
        } catch (error: SyncException) {
            throw error
        } catch (error: CancellationException) {
            throw error
        } catch (error: Exception) {
            if (tls.isPinMismatch(error)) {
                throw SyncException(
                    SyncErrorKind.PinMismatch,
                    "Este PC no coincide con el que vinculaste. Vuelve a vincularlo.",
                )
            }
            DiagnosticsLog.warn("SyncClient", "Request failed: $path", error)
            throw SyncException(
                SyncErrorKind.Unreachable,
                "No se pudo conectar con el PC. Comprueba que ambos estén en la misma red.",
            )
        }
    }

    private fun errorKeyFor(kind: SyncErrorKind): String? = when (kind) {
        SyncErrorKind.QrInvalid -> "lanSync.qrInvalid"
        SyncErrorKind.CodeInvalid -> "lanSync.codeInvalid"
        SyncErrorKind.PinMismatch -> "lanSync.pinMismatch"
        SyncErrorKind.Unreachable -> "lanSync.unreachable"
        SyncErrorKind.Unauthorized, SyncErrorKind.Conflict -> null
    }
}

class SyncWorker(context: Context, params: WorkerParameters) : CoroutineWorker(context, params) {
    override suspend fun doWork(): Result = try {
        (applicationContext as OpenfyApplication).sync.exchange()
        Result.success()
    } catch (error: Exception) {
        if (error is CancellationException) throw error
        if (error is SyncException && (error.kind == SyncErrorKind.PinMismatch || error.kind == SyncErrorKind.Unauthorized)) {
            Result.failure()
        } else {
            Result.retry()
        }
    }
}
