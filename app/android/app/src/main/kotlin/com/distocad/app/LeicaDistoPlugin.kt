package com.distocad.app

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.bluetooth.*
import android.bluetooth.le.ScanCallback
import android.bluetooth.le.ScanResult
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.UUID

class LeicaDistoPlugin(
    private val activity: Activity
) : MethodChannel.MethodCallHandler, EventChannel.StreamHandler {

    companion object {
        const val METHOD_CHANNEL = "com.distocad/leica_disto"
        const val EVENT_CHANNEL = "com.distocad/leica_disto_events"
        private const val REQ_PERMS = 4041

        val DISTO_SERVICE_UUID: UUID = UUID.fromString("3ab10100-f831-4395-b29d-570977d5bf94")
        val DISTO_DIST_CHAR_UUID: UUID = UUID.fromString("3ab10101-f831-4395-b29d-570977d5bf94")
        val DISTO_ANGLE_CHAR_UUID: UUID = UUID.fromString("3ab10102-f831-4395-b29d-570977d5bf94")
        val DISTO_CMD_CHAR_UUID: UUID = UUID.fromString("3ab10109-f831-4395-b29d-570977d5bf94")
        val CCCD_UUID: UUID = UUID.fromString("00002902-0000-1000-8000-00805f9b34fb")
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private var eventSink: EventChannel.EventSink? = null
    private var bluetoothGatt: BluetoothGatt? = null
    private var cmdChar: BluetoothGattCharacteristic? = null
    private var isScanning = false
    private val foundDevices = mutableMapOf<String, BluetoothDevice>()

    private var lastDistM = 0.0
    private var lastHzDeg = 0.0
    private var lastVDeg = 90.0

    fun registerWith(engine: FlutterEngine) {
        MethodChannel(engine.dartExecutor.binaryMessenger, METHOD_CHANNEL)
            .setMethodCallHandler(this)
        EventChannel(engine.dartExecutor.binaryMessenger, EVENT_CHANNEL)
            .setStreamHandler(this)
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        eventSink = events
    }

    override fun onCancel(arguments: Any?) {
        eventSink = null
    }

    private fun emitEvent(map: Map<String, Any?>) {
        mainHandler.post { eventSink?.success(map) }
    }

    private fun requiredPermissions(): Array<String> {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            arrayOf(
                Manifest.permission.BLUETOOTH_SCAN,
                Manifest.permission.BLUETOOTH_CONNECT,
                Manifest.permission.ACCESS_FINE_LOCATION
            )
        } else {
            arrayOf(
                Manifest.permission.ACCESS_FINE_LOCATION,
                Manifest.permission.ACCESS_COARSE_LOCATION
            )
        }
    }

    private fun hasPermissions(): Boolean {
        return requiredPermissions().all {
            ContextCompat.checkSelfPermission(activity, it) == PackageManager.PERMISSION_GRANTED
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "requestPermissions" -> {
                if (hasPermissions()) {
                    result.success(true)
                } else {
                    ActivityCompat.requestPermissions(activity, requiredPermissions(), REQ_PERMS)
                    result.success(false)
                }
            }
            "scan" -> startScan(result)
            "connect" -> {
                val address = call.argument<String>("address")
                if (address == null) {
                    result.error("ARG_ERROR", "Missing device address", null)
                } else {
                    connectDevice(address, result)
                }
            }
            "disconnect" -> {
                disconnectDevice()
                result.success(true)
            }
            "triggerMeasure" -> triggerLaser(result)
            else -> result.notImplemented()
        }
    }

    @SuppressLint("MissingPermission")
    private fun startScan(result: MethodChannel.Result) {
        if (!hasPermissions()) {
            ActivityCompat.requestPermissions(activity, requiredPermissions(), REQ_PERMS)
            result.error("PERM_DENIED", "Permissions Bluetooth/Localisation requises.", null)
            return
        }
        val manager = activity.getSystemService(Context.BLUETOOTH_SERVICE) as BluetoothManager
        val adapter = manager.adapter
        if (adapter == null || !adapter.isEnabled) {
            result.error("BT_OFF", "Bluetooth désactivé.", null)
            return
        }
        val scanner = adapter.bluetoothLeScanner ?: run {
            result.error("NO_SCANNER", "Scanner BLE indisponible.", null)
            return
        }
        if (isScanning) {
            result.success(true)
            return
        }
        foundDevices.clear()
        isScanning = true
        scanner.startScan(scanCallback)
        mainHandler.postDelayed({
            if (isScanning) {
                scanner.stopScan(scanCallback)
                isScanning = false
            }
        }, 8000)
        result.success(true)
    }

    private val scanCallback = object : ScanCallback() {
        @SuppressLint("MissingPermission")
        override fun onScanResult(callbackType: Int, res: ScanResult) {
            val device = res.device ?: return
            val name = device.name ?: return
            if (name.contains("DISTO", ignoreCase = true) || name.contains("Leica", ignoreCase = true)) {
                if (!foundDevices.containsKey(device.address)) {
                    foundDevices[device.address] = device
                    emitEvent(
                        mapOf(
                            "type" to "deviceFound",
                            "name" to name,
                            "address" to device.address,
                            "rssi" to res.rssi
                        )
                    )
                }
            }
        }
    }

    @SuppressLint("MissingPermission")
    private fun connectDevice(address: String, result: MethodChannel.Result) {
        val manager = activity.getSystemService(Context.BLUETOOTH_SERVICE) as BluetoothManager
        val device = foundDevices[address] ?: manager.adapter?.getRemoteDevice(address)
        if (device == null) {
            result.error("NOT_FOUND", "Périphérique DISTO introuvable.", null)
            return
        }
        bluetoothGatt?.close()
        bluetoothGatt = device.connectGatt(activity, false, gattCallback, BluetoothDevice.TRANSPORT_LE)
        result.success(true)
    }

    @SuppressLint("MissingPermission")
    private fun disconnectDevice() {
        bluetoothGatt?.disconnect()
        bluetoothGatt?.close()
        bluetoothGatt = null
        cmdChar = null
        emitEvent(mapOf("type" to "status", "connected" to false, "deviceName" to "DISTO"))
    }

    @SuppressLint("MissingPermission")
    private fun triggerLaser(result: MethodChannel.Result) {
        val gatt = bluetoothGatt
        val ch = cmdChar
        if (gatt == null || ch == null) {
            result.error("NOT_CONNECTED", "DISTO non connecté.", null)
            return
        }
        // 'g' command triggers distance measurement on Leica DISTO BLE protocol
        ch.value = byteArrayOf('g'.code.toByte())
        gatt.writeCharacteristic(ch)
        result.success(true)
    }

    private val gattCallback = object : BluetoothGattCallback() {
        @SuppressLint("MissingPermission")
        override fun onConnectionStateChange(gatt: BluetoothGatt, status: Int, newState: Int) {
            if (newState == BluetoothProfile.STATE_CONNECTED) {
                emitEvent(
                    mapOf(
                        "type" to "status",
                        "connected" to true,
                        "deviceName" to (gatt.device.name ?: "Leica DISTO")
                    )
                )
                gatt.discoverServices()
            } else if (newState == BluetoothProfile.STATE_DISCONNECTED) {
                emitEvent(
                    mapOf(
                        "type" to "status",
                        "connected" to false,
                        "deviceName" to (gatt.device.name ?: "Leica DISTO")
                    )
                )
            }
        }

        @SuppressLint("MissingPermission")
        override fun onServicesDiscovered(gatt: BluetoothGatt, status: Int) {
            val service = gatt.getService(DISTO_SERVICE_UUID) ?: return
            cmdChar = service.getCharacteristic(DISTO_CMD_CHAR_UUID)
            listOf(DISTO_DIST_CHAR_UUID, DISTO_ANGLE_CHAR_UUID).forEach { uuid ->
                val c = service.getCharacteristic(uuid) ?: return@forEach
                gatt.setCharacteristicNotification(c, true)
                val desc = c.getDescriptor(CCCD_UUID)
                if (desc != null) {
                    desc.value = BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE
                    gatt.writeDescriptor(desc)
                }
            }
        }

        override fun onCharacteristicChanged(
            gatt: BluetoothGatt,
            characteristic: BluetoothGattCharacteristic
        ) {
            val bytes = characteristic.value ?: return
            if (characteristic.uuid == DISTO_DIST_CHAR_UUID && bytes.size >= 4) {
                lastDistM = ByteBuffer.wrap(bytes, 0, 4).order(ByteOrder.LITTLE_ENDIAN).float.toDouble()
                emitEvent(
                    mapOf(
                        "type" to "measurement",
                        "hzDeg" to lastHzDeg,
                        "vDeg" to lastVDeg,
                        "slopeDistM" to lastDistM
                    )
                )
            } else if (characteristic.uuid == DISTO_ANGLE_CHAR_UUID && bytes.size >= 8) {
                val buf = ByteBuffer.wrap(bytes, 0, 8).order(ByteOrder.LITTLE_ENDIAN)
                lastHzDeg = Math.toDegrees(buf.float.toDouble())
                lastVDeg = Math.toDegrees(buf.float.toDouble())
            }
        }
    }
}
