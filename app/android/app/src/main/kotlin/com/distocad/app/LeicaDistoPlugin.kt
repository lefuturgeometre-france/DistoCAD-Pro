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
        const val METHOD_CHANNEL = "distocad/hardware_cmd"
        const val EVENT_CHANNEL = "distocad/hardware_stream"
        private const val REQ_PERMS = 4041

        val DISTO_SERVICE_UUID: UUID = UUID.fromString("3ab10100-f831-4395-b29d-570977d5bf94")
        val DISTO_DIST_CHAR_UUID: UUID = UUID.fromString("3ab10101-f831-4395-b29d-570977d5bf94")
        val DISTO_CMD_CHAR_UUID: UUID = UUID.fromString("3ab10109-f831-4395-b29d-570977d5bf94")
        val IMU_BASIC_UUID: UUID = UUID.fromString("3ab1010d-f831-4395-b29d-570977d5bf94")
        val IMU_P2P_UUID: UUID = UUID.fromString("3ab1010f-f831-4395-b29d-570977d5bf94")
        val DISTOCOM_RX_UUID: UUID = UUID.fromString("3ab10120-f831-4395-b29d-570977d5bf94")
        val DISTOCOM_TX_UUID: UUID = UUID.fromString("3ab10121-f831-4395-b29d-570977d5bf94")
        val DISTOCOM_EV_UUID: UUID = UUID.fromString("3ab10122-f831-4395-b29d-570977d5bf94")
        val BATTERY_SERVICE_UUID: UUID = UUID.fromString("0000180f-0000-1000-8000-00805f9b34fb")
        val BATTERY_CHAR_UUID: UUID = UUID.fromString("00002a19-0000-1000-8000-00805f9b34fb")
        val CCCD_UUID: UUID = UUID.fromString("00002902-0000-1000-8000-00805f9b34fb")
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private var eventSink: EventChannel.EventSink? = null
    private var bluetoothGatt: BluetoothGatt? = null
    private var cmdChar: BluetoothGattCharacteristic? = null
    private var isScanning = false
    private var userRequestedDisconnect = false
    private var lastConnectedAddress: String? = null
    private val foundDevices = mutableMapOf<String, BluetoothDevice>()

    private var lastDistM = 0.0
    private var lastHzDeg = 0.0
    private var lastVDeg = 90.0
    private var lastTiltX = 0.0
    private var lastTiltY = 0.0
    private var batteryPercent = 100
    private var laserOn = false
    private var isTracking = false
    private var dst360Attached = false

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

    private fun emitTelemetry() {
        emitEvent(
            mapOf(
                "type" to "telemetry",
                "distance" to lastDistM,
                "hz" to lastHzDeg,
                "v" to lastVDeg,
                "tiltX" to lastTiltX,
                "tiltY" to lastTiltY,
                "batteryPercent" to batteryPercent,
                "laserOn" to laserOn,
                "isTracking" to isTracking,
                "dst360Attached" to dst360Attached,
                "errorCode" to 0
            )
        )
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
                val address = call.argument<String>("deviceId") ?: call.argument<String>("address")
                if (address == null) {
                    result.error("ARG_ERROR", "Missing deviceId", null)
                } else {
                    userRequestedDisconnect = false
                    connectDevice(address, result)
                }
            }
            "disconnect" -> {
                userRequestedDisconnect = true
                disconnectDevice()
                result.success(true)
            }
            "setLaser" -> {
                val on = call.argument<Boolean>("on") ?: false
                laserOn = on
                val ok = writeCommandByte(if (on) 'o'.code.toByte() else 'p'.code.toByte())
                emitTelemetry()
                result.success(ok)
            }
            "triggerSingleMeasurement", "triggerMeasure" -> {
                laserOn = true
                val ok = writeCommandByte('g'.code.toByte())
                result.success(ok)
            }
            "startContinuousMeasurement" -> {
                laserOn = true
                isTracking = true
                val ok = writeCommandByte('t'.code.toByte())
                emitTelemetry()
                result.success(ok)
            }
            "stopContinuousMeasurement" -> {
                isTracking = false
                val ok = writeCommandByte('s'.code.toByte())
                emitTelemetry()
                result.success(ok)
            }
            "clearDevice" -> {
                isTracking = false
                laserOn = false
                val ok = writeCommandByte('p'.code.toByte())
                emitTelemetry()
                result.success(ok)
            }
            else -> result.notImplemented()
        }
    }

    @SuppressLint("MissingPermission")
    private fun startScan(result: MethodChannel.Result) {
        if (!hasPermissions()) {
            result.error("PERM_ERROR", "Bluetooth/Location permissions missing", null)
            return
        }
        val manager = activity.getSystemService(Context.BLUETOOTH_SERVICE) as BluetoothManager
        val scanner = manager.adapter?.bluetoothLeScanner
        if (scanner == null) {
            result.error("BT_OFF", "Bluetooth LE scanner unavailable", null)
            return
        }
        foundDevices.clear()
        if (!isScanning) {
            isScanning = true
            scanner.startScan(scanCallback)
            mainHandler.postDelayed({
                if (isScanning) {
                    scanner.stopScan(scanCallback)
                    isScanning = false
                }
            }, 10000)
        }
        result.success(true)
    }

    private val scanCallback = object : ScanCallback() {
        @SuppressLint("MissingPermission")
        override fun onScanResult(callbackType: Int, result: ScanResult) {
            val dev = result.device ?: return
            val name = dev.name ?: return
            if (!name.contains("DISTO", ignoreCase = true) &&
                !name.contains("Leica", ignoreCase = true)
            ) {
                return
            }
            foundDevices[dev.address] = dev
            emitEvent(
                mapOf(
                    "type" to "deviceFound",
                    "id" to dev.address,
                    "name" to name,
                    "address" to dev.address,
                    "rssi" to result.rssi
                )
            )
        }
    }

    @SuppressLint("MissingPermission")
    private fun connectDevice(address: String, result: MethodChannel.Result?) {
        val manager = activity.getSystemService(Context.BLUETOOTH_SERVICE) as BluetoothManager
        val dev = foundDevices[address] ?: manager.adapter?.getRemoteDevice(address)
        if (dev == null) {
            result?.error("NOT_FOUND", "Device not found: $address", null)
            return
        }
        lastConnectedAddress = address
        bluetoothGatt?.close()
        bluetoothGatt = dev.connectGatt(activity, false, gattCallback, BluetoothDevice.TRANSPORT_LE)
        result?.success(true)
    }

    @SuppressLint("MissingPermission")
    private fun disconnectDevice() {
        isTracking = false
        laserOn = false
        bluetoothGatt?.disconnect()
        bluetoothGatt?.close()
        bluetoothGatt = null
        cmdChar = null
        emitEvent(
            mapOf(
                "type" to "status",
                "connected" to false,
                "state" to "disconnected",
                "deviceName" to "DISTO",
                "batteryPercent" to batteryPercent,
                "dst360Attached" to false
            )
        )
    }

    @SuppressLint("MissingPermission")
    private fun writeCommandByte(cmd: Byte): Boolean {
        val gatt = bluetoothGatt ?: return false
        val ch = cmdChar ?: return false
        ch.value = byteArrayOf(cmd)
        return gatt.writeCharacteristic(ch)
    }

    private val gattCallback = object : BluetoothGattCallback() {
        @SuppressLint("MissingPermission")
        override fun onConnectionStateChange(gatt: BluetoothGatt, status: Int, newState: Int) {
            if (newState == BluetoothProfile.STATE_CONNECTED) {
                emitEvent(
                    mapOf(
                        "type" to "status",
                        "connected" to true,
                        "state" to "connected",
                        "deviceName" to (gatt.device.name ?: "Leica DISTO"),
                        "batteryPercent" to batteryPercent,
                        "dst360Attached" to dst360Attached
                    )
                )
                gatt.discoverServices()
            } else if (newState == BluetoothProfile.STATE_DISCONNECTED) {
                if (!userRequestedDisconnect && lastConnectedAddress != null) {
                    emitEvent(
                        mapOf(
                            "type" to "status",
                            "connected" to false,
                            "state" to "reconnecting",
                            "deviceName" to (gatt.device.name ?: "Leica DISTO"),
                            "batteryPercent" to batteryPercent,
                            "dst360Attached" to dst360Attached
                        )
                    )
                    mainHandler.postDelayed({
                        lastConnectedAddress?.let { addr ->
                            if (!userRequestedDisconnect) connectDevice(addr, null)
                        }
                    }, 2000)
                } else {
                    emitEvent(
                        mapOf(
                            "type" to "status",
                            "connected" to false,
                            "state" to "disconnected",
                            "deviceName" to (gatt.device.name ?: "Leica DISTO"),
                            "batteryPercent" to batteryPercent,
                            "dst360Attached" to false
                        )
                    )
                }
            }
        }

        @SuppressLint("MissingPermission")
        override fun onServicesDiscovered(gatt: BluetoothGatt, status: Int) {
            if (status != BluetoothGatt.GATT_SUCCESS) return
            val service = gatt.getService(DISTO_SERVICE_UUID) ?: return
            cmdChar = service.getCharacteristic(DISTO_CMD_CHAR_UUID)
            val distChar = service.getCharacteristic(DISTO_DIST_CHAR_UUID)
            val imuBasicChar = service.getCharacteristic(IMU_BASIC_UUID)
            val imuP2pChar = service.getCharacteristic(IMU_P2P_UUID)
            val distocomTx = service.getCharacteristic(DISTOCOM_TX_UUID)
            val distocomEv = service.getCharacteristic(DISTOCOM_EV_UUID)
            val distocomRx = service.getCharacteristic(DISTOCOM_RX_UUID)

            var delayMs = 150L
            distocomTx?.let { mainHandler.postDelayed({ enableNotify(gatt, it) }, delayMs); delayMs += 200L }
            distocomEv?.let { mainHandler.postDelayed({ enableNotify(gatt, it) }, delayMs); delayMs += 200L }
            imuBasicChar?.let { mainHandler.postDelayed({ enableNotify(gatt, it) }, delayMs); delayMs += 200L }
            imuP2pChar?.let { mainHandler.postDelayed({ enableNotify(gatt, it) }, delayMs); delayMs += 200L }
            if (imuBasicChar == null && distChar != null) {
                mainHandler.postDelayed({ enableNotify(gatt, distChar) }, delayMs)
                delayMs += 200L
            }
            if (distocomRx != null) {
                mainHandler.postDelayed({
                    distocomRx.value = "raiseEvent 100\r\n".toByteArray(Charsets.UTF_8)
                    gatt.writeCharacteristic(distocomRx)
                }, delayMs + 1500L)
            }

            val batSvc = gatt.getService(BATTERY_SERVICE_UUID)
            val batChar = batSvc?.getCharacteristic(BATTERY_CHAR_UUID)
            if (batChar != null) {
                mainHandler.postDelayed({ gatt.readCharacteristic(batChar) }, delayMs + 300L)
            }
        }

        @SuppressLint("MissingPermission")
        private fun enableNotify(gatt: BluetoothGatt, ch: BluetoothGattCharacteristic) {
            gatt.setCharacteristicNotification(ch, true)
            val desc = ch.getDescriptor(CCCD_UUID) ?: return
            desc.value = BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE
            gatt.writeDescriptor(desc)
        }

        override fun onCharacteristicRead(
            gatt: BluetoothGatt,
            characteristic: BluetoothGattCharacteristic,
            status: Int
        ) {
            if (characteristic.uuid == BATTERY_CHAR_UUID && status == BluetoothGatt.GATT_SUCCESS) {
                val bytes = characteristic.value ?: return
                if (bytes.isNotEmpty()) {
                    batteryPercent = bytes[0].toInt() and 0xFF
                    emitTelemetry()
                }
            }
        }

        override fun onCharacteristicChanged(
            gatt: BluetoothGatt,
            characteristic: BluetoothGattCharacteristic
        ) {
            val bytes = characteristic.value ?: return
            when (characteristic.uuid) {
                DISTOCOM_TX_UUID, DISTOCOM_EV_UUID -> {
                    val txt = String(bytes, Charsets.UTF_8)
                    if (txt.contains("245")) {
                        emitEvent(
                            mapOf(
                                "type" to "error",
                                "code" to 245,
                                "message" to "Erreur 245 Leica : Conflit d'état P2P/DST 360 ou commande invalide."
                            )
                        )
                    }
                }
                IMU_BASIC_UUID -> if (bytes.size >= 16) {
                    val bb = ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN)
                    val dist = bb.getFloat(0).toDouble()
                    if (dist > 0.0) {
                        lastDistM = dist
                        emitTelemetry()
                        if (!isTracking) {
                            emitEvent(
                                mapOf(
                                    "type" to "measurement",
                                    "hzDeg" to lastHzDeg,
                                    "vDeg" to lastVDeg,
                                    "slopeDistM" to lastDistM,
                                    "fromDeviceButton" to true
                                )
                            )
                        }
                    }
                }
                IMU_P2P_UUID -> if (bytes.size >= 8) {
                    val bb = ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN)
                    val hzRad = bb.getFloat(0).toDouble()
                    val vRad = bb.getFloat(4).toDouble()
                    lastHzDeg = Math.toDegrees(hzRad)
                    lastVDeg = Math.toDegrees(vRad)
                    dst360Attached = true
                    emitTelemetry()
                }
                DISTO_DIST_CHAR_UUID -> if (bytes.size >= 4) {
                    val dist = ByteBuffer.wrap(bytes, 0, 4)
                        .order(ByteOrder.LITTLE_ENDIAN)
                        .float
                        .toDouble()
                    lastDistM = dist
                    emitTelemetry()
                    if (!isTracking) {
                        emitEvent(
                            mapOf(
                                "type" to "measurement",
                                "hzDeg" to lastHzDeg,
                                "vDeg" to lastVDeg,
                                "slopeDistM" to lastDistM,
                                "fromDeviceButton" to true
                            )
                        )
                    }
                }
            }
        }
    }
}
