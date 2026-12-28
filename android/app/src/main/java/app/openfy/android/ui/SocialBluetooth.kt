package app.openfy.android.ui

import android.Manifest
import android.annotation.SuppressLint
import android.bluetooth.*
import android.bluetooth.le.*
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.ParcelUuid
import androidx.core.content.ContextCompat

/** Foreground BLE only. The advertisement contains a common service identifier, never an account or device name. */
@SuppressLint("MissingPermission")
@Suppress("DEPRECATION")
internal class SocialBluetooth(private val context: Context, private val receive: (String) -> Unit) {
    companion object {
        val permissions: Array<String> get() = if (Build.VERSION.SDK_INT >= 31)
            arrayOf(Manifest.permission.BLUETOOTH_SCAN, Manifest.permission.BLUETOOTH_ADVERTISE, Manifest.permission.BLUETOOTH_CONNECT)
        else arrayOf(Manifest.permission.ACCESS_FINE_LOCATION)
    }
    fun allowed() = permissions.all { ContextCompat.checkSelfPermission(context, it) == PackageManager.PERMISSION_GRANTED }
    private val handler = Handler(Looper.getMainLooper())
    private val manager get() = context.getSystemService(BluetoothManager::class.java)
    private val service = ParcelUuid(SocialWire.service)
    private var scanner: BluetoothLeScanner? = null
    private var scan: ScanCallback? = null
    private var server: BluetoothGattServer? = null
    private var advertiser: BluetoothLeAdvertiser? = null
    private var advertise: AdvertiseCallback? = null
    private val connections = mutableSetOf<BluetoothGatt>()
    private val seen = mutableMapOf<BluetoothDevice, Long>()
    @Volatile private var serial = 0

    fun stop() {
        serial++
        scan?.let { runCatching { scanner?.stopScan(it) } }
        advertise?.let { runCatching { advertiser?.stopAdvertising(it) } }
        runCatching { server?.close() }
        connections.toList().forEach { finish(it) }
        seen.clear()
        scan = null
        scanner = null
        advertise = null
        advertiser = null
        server = null
        handler.removeCallbacksAndMessages(null)
    }

    fun start(raw: String) {
        stop()
        val token = SocialWire.bytes(raw) ?: return
        if (!allowed()) { receive("Permite la detección cercana o usa el código QR."); return }
        val run = serial
        val adapter = manager?.adapter
        if (adapter == null || !adapter.isEnabled) { receive("Activa Bluetooth o comparte una invitación por QR."); return }
        try {
            val broadcaster = adapter.bluetoothLeAdvertiser
            val receiver = adapter.bluetoothLeScanner
            if (broadcaster == null || receiver == null) {
                receive("Este dispositivo no admite detección en ambos sentidos. Usa el código QR.")
                return
            }
            scanner = receiver
            advertiser = broadcaster
            val ad = object : AdvertiseCallback() {
                override fun onStartFailure(errorCode: Int) {
                    handler.post { if (serial == run) fail() }
                }
            }
            advertise = ad
            val peripheral = object : BluetoothGattServerCallback() {
                override fun onServiceAdded(status: Int, item: BluetoothGattService) {
                    handler.post {
                        if (run != serial || item.uuid != SocialWire.service) return@post
                        if (status != BluetoothGatt.GATT_SUCCESS) { fail(); return@post }
                        runCatching {
                            val settings = AdvertiseSettings.Builder().setConnectable(true)
                                .setAdvertiseMode(AdvertiseSettings.ADVERTISE_MODE_BALANCED)
                                .setTxPowerLevel(AdvertiseSettings.ADVERTISE_TX_POWER_LOW).build()
                            val data = AdvertiseData.Builder().setIncludeDeviceName(false)
                                .setIncludeTxPowerLevel(false).addServiceUuid(service).build()
                            broadcaster.startAdvertising(settings, data, ad)
                        }.onFailure { fail() }
                    }
                }

                override fun onCharacteristicReadRequest(device: BluetoothDevice, requestId: Int, offset: Int,
                                                         field: BluetoothGattCharacteristic) {
                    handler.post {
                        if (run != serial) return@post
                        val valid = offset == 0 && field.uuid == SocialWire.characteristic
                        runCatching { server?.sendResponse(device, requestId,
                            if (valid) BluetoothGatt.GATT_SUCCESS else BluetoothGatt.GATT_READ_NOT_PERMITTED,
                            0, if (valid) token else null) }
                    }
                }
            }
            server = manager?.openGattServer(context, peripheral)
            val item = BluetoothGattService(SocialWire.service, BluetoothGattService.SERVICE_TYPE_PRIMARY)
            item.addCharacteristic(BluetoothGattCharacteristic(SocialWire.characteristic,
                BluetoothGattCharacteristic.PROPERTY_READ, BluetoothGattCharacteristic.PERMISSION_READ))
            if (server?.addService(item) != true) { fail(); return }
            val callback = object : ScanCallback() {
                override fun onScanFailed(errorCode: Int) { handler.post { if (run == serial) fail() } }
                override fun onScanResult(callbackType: Int, result: ScanResult) {
                    handler.post {
                        if (run != serial || connections.size >= 4) return@post
                        val now = android.os.SystemClock.elapsedRealtime()
                        val previous = seen[result.device]
                        if (previous != null && now - previous < 15_000) return@post
                        if (seen.size >= 64 && previous == null) return@post
                        seen[result.device] = now
                        connect(result.device, run, token)
                    }
                }
            }
            scan = callback
            receiver.startScan(listOf(ScanFilter.Builder().setServiceUuid(service).build()),
                ScanSettings.Builder().setScanMode(ScanSettings.SCAN_MODE_BALANCED).build(), callback)
            // Also expire advertising if the embedded page is suspended or crashes.
            handler.postDelayed({ if (run == serial) stop() }, 86_000)
        } catch (_: Exception) { fail() }
    }

    private fun fail() {
        stop()
        receive("No se pudo iniciar Bluetooth. Usa el código QR o vuelve a intentarlo.")
    }

    private fun finish(gatt: BluetoothGatt) {
        if (!connections.remove(gatt)) return
        runCatching { gatt.disconnect() }
        runCatching { gatt.close() }
    }

    private fun connect(device: BluetoothDevice, run: Int, token: ByteArray) {
        val callback = object : BluetoothGattCallback() {
            override fun onConnectionStateChange(gatt: BluetoothGatt, status: Int, newState: Int) {
                handler.post {
                    if (serial != run || gatt !in connections) return@post
                    if (status != BluetoothGatt.GATT_SUCCESS || newState != BluetoothProfile.STATE_CONNECTED ||
                        runCatching { gatt.discoverServices() }.getOrNull() != true) finish(gatt)
                }
            }
            override fun onServicesDiscovered(gatt: BluetoothGatt, status: Int) {
                handler.post {
                    if (serial != run || gatt !in connections) return@post
                    val field = gatt.getService(SocialWire.service)?.getCharacteristic(SocialWire.characteristic)
                    if (field == null || status != BluetoothGatt.GATT_SUCCESS ||
                        runCatching { gatt.readCharacteristic(field) }.getOrNull() != true) finish(gatt)
                }
            }
            private fun read(gatt: BluetoothGatt, field: BluetoothGattCharacteristic, value: ByteArray?, status: Int) {
                handler.post {
                    if (serial != run || gatt !in connections) return@post
                    finish(gatt)
                    if (status == BluetoothGatt.GATT_SUCCESS && field.uuid == SocialWire.characteristic &&
                        value?.size == 16 && !value.contentEquals(token)) {
                        receive(value.joinToString("") { "%02x".format(it.toInt() and 255) })
                    }
                }
            }
            override fun onCharacteristicRead(gatt: BluetoothGatt, characteristic: BluetoothGattCharacteristic, status: Int) =
                read(gatt, characteristic, characteristic.value, status)
            override fun onCharacteristicRead(gatt: BluetoothGatt, characteristic: BluetoothGattCharacteristic, value: ByteArray, status: Int) =
                read(gatt, characteristic, value, status)
        }
        val gatt = runCatching { device.connectGatt(context, false, callback, BluetoothDevice.TRANSPORT_LE) }.getOrNull() ?: return
        connections.add(gatt)
        handler.postDelayed({ finish(gatt) }, 6_000)
    }
}
