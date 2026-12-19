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
import android.media.AudioManager
import android.media.ToneGenerator
import android.os.Handler
import android.view.WindowManager
import android.os.Looper
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.ArrayDeque
import java.util.UUID
import kotlin.math.asin
import kotlin.math.atan2
import kotlin.math.sqrt

class LeicaDistoPlugin(
    private val activity: Activity
) : MethodChannel.MethodCallHandler, EventChannel.StreamHandler {

    companion object {
        const val METHOD_CHANNEL = "distocad/hardware_cmd"
        const val EVENT_CHANNEL = "distocad/hardware_stream"
        private const val REQ_PERMS = 4041
        private const val RAD_TO_DEG = 180.0 / Math.PI

        val DISTO_SERVICE_UUID: UUID = UUID.fromString("3ab10100-f831-4395-b29d-570977d5bf94")
        val DISTO_DIST_CHAR_UUID: UUID = UUID.fromString("3ab10101-f831-4395-b29d-570977d5bf94")
        val DISTO_INCL_CHAR_UUID: UUID = UUID.fromString("3ab10103-f831-4395-b29d-570977d5bf94")
        val DISTO_DIR_CHAR_UUID: UUID = UUID.fromString("3ab10105-f831-4395-b29d-570977d5bf94")
        val DISTO_CMD_CHAR_UUID: UUID = UUID.fromString("3ab10109-f831-4395-b29d-570977d5bf94")
        val IMU_BASIC_UUID: UUID = UUID.fromString("3ab1010d-f831-4395-b29d-570977d5bf94")
        val IMU_P2P_UUID: UUID = UUID.fromString("3ab1010f-f831-4395-b29d-570977d5bf94")
        val IMU_QUAT_UUID: UUID = UUID.fromString("3ab10110-f831-4395-b29d-570977d5bf94")
        val IMU_ACC_ROT_UUID: UUID = UUID.fromString("3ab10111-f831-4395-b29d-570977d5bf94")
        val IMU_MAG_UUID: UUID = UUID.fromString("3ab10112-f831-4395-b29d-570977d5bf94")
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
    private var distocomRxChar: BluetoothGattCharacteristic? = null
    private var isYeti = false
    private var isScanning = false
    private var userRequestedDisconnect = false
    private var lastConnectedAddress: String? = null
    private val foundDevices = mutableMapOf<String, BluetoothDevice>()

    private var lastDistM = 0.0
    private var lastHzDeg = 0.0
    private var lastVDeg = 90.0
    private var lastTiltX = 0.0
    private var lastTiltY = 0.0
    private var hasQuatYaw = false
    private var imuYawDeg = 0.0
    private var lastAccRotNs = 0L
    private var hasTilt = false
    private var tiltSource = "none"
    private var tiltAtMs = 0L
    private var inclinationStatus = 0
    private var batteryPercent = 100
    private var laserOn = false
    private var isTracking = false
    private var dst360Attached = false
    private val cccdQueue = ArrayDeque<BluetoothGattCharacteristic>()
    private var cccdWriting = false
    private var servicesDiscoveredStarted = false
    private var lastImuBasicMeasMs = 0L

    private fun emitBleDbg(msg: String) {
        emitEvent(mapOf("type" to "ble_dbg", "message" to msg))
    }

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
                "tiltValid" to hasTilt,
                "tiltAgeMs" to if (hasTilt) System.currentTimeMillis() - tiltAtMs else -1L,
                "tiltSource" to tiltSource,
                "inclinationStatus" to inclinationStatus,
                "batteryPercent" to batteryPercent,
                "laserOn" to laserOn,
                "isTracking" to isTracking,
                "dst360Attached" to dst360Attached,
                "errorCode" to 0
            )
        )
    }

    private fun resetTilt() {
        lastTiltX = 0.0
        lastTiltY = 0.0
        hasTilt = false
        tiltSource = "none"
        tiltAtMs = 0L
        inclinationStatus = 0
    }

    private fun normalizeTiltAxisDeg(angleDeg: Double): Double {
        if (!angleDeg.isFinite()) return 0.0
        var a = angleDeg % 360.0
        if (a > 180.0) a -= 360.0
        if (a < -180.0) a += 360.0
        return when {
            a in 45.0..135.0 -> a - 90.0
            a in -135.0..-45.0 -> a + 90.0
            else -> a
        }
    }

    private fun setTilt(xDeg: Double, yDeg: Double, source: String) {
        if (!xDeg.isFinite() || !yDeg.isFinite()) return
        lastTiltX = normalizeTiltAxisDeg(xDeg)
        lastTiltY = normalizeTiltAxisDeg(yDeg)
        tiltSource = source
        hasTilt = true
        tiltAtMs = System.currentTimeMillis()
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
                result.success(triggerMeasurement())
            }
            "startP2PMode" -> {
                val ok = writeDistocom("raiseEvent 100\r\n")
                result.success(ok)
            }
            "startSmartRoomMode" -> {
                val ok = writeDistocom("raiseEvent 200\r\n")
                result.success(ok)
            }
            "startBaseMode" -> {
                val ok = writeDistocom("raiseEvent 300\r\n")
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
            "refreshTilt" -> {
                val qChar = bluetoothGatt?.getService(DISTO_SERVICE_UUID)?.getCharacteristic(IMU_QUAT_UUID)
                val ok = if (qChar != null) bluetoothGatt?.readCharacteristic(qChar) ?: false else false
                result.success(ok)
            }
            "setWakelock" -> {
                val enabled = call.argument<Boolean>("enabled") ?: false
                activity.runOnUiThread {
                    if (enabled) {
                        activity.window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    } else {
                        activity.window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    }
                }
                result.success(true)
            }
            "playBeep" -> {
                try {
                    ToneGenerator(AudioManager.STREAM_MUSIC, 80)
                        .startTone(ToneGenerator.TONE_PROP_BEEP, 120)
                } catch (_: Exception) {}
                result.success(true)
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
        resetTilt()
        bluetoothGatt?.close()
        bluetoothGatt = dev.connectGatt(activity, false, gattCallback, BluetoothDevice.TRANSPORT_LE)
        result?.success(true)
    }

    @SuppressLint("MissingPermission")
    private fun disconnectDevice() {
        isTracking = false
        laserOn = false
        isYeti = false
        dst360Attached = false
        resetTilt()
        bluetoothGatt?.disconnect()
        bluetoothGatt?.close()
        bluetoothGatt = null
        cmdChar = null
        distocomRxChar = null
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
    @Suppress("DEPRECATION")
    private fun writeCharacteristicBytes(
        gatt: BluetoothGatt,
        ch: BluetoothGattCharacteristic,
        data: ByteArray
    ): Boolean {
        val writeType =
            if ((ch.properties and BluetoothGattCharacteristic.PROPERTY_WRITE_NO_RESPONSE) != 0) {
                BluetoothGattCharacteristic.WRITE_TYPE_NO_RESPONSE
            } else {
                BluetoothGattCharacteristic.WRITE_TYPE_DEFAULT
            }
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            gatt.writeCharacteristic(ch, data, writeType) == BluetoothStatusCodes.SUCCESS
        } else {
            ch.writeType = writeType
            ch.value = data
            gatt.writeCharacteristic(ch)
        }
    }

    @SuppressLint("MissingPermission")
    private fun writeCommandByte(cmd: Byte): Boolean {
        val gatt = bluetoothGatt ?: return false
        val ch = cmdChar ?: return false
        return writeCharacteristicBytes(gatt, ch, byteArrayOf(cmd))
    }

    @SuppressLint("MissingPermission")
    private fun writeDistocom(command: String): Boolean {
        val gatt = bluetoothGatt ?: return false
        val ch = distocomRxChar ?: return false
        return writeCharacteristicBytes(gatt, ch, command.toByteArray(Charsets.UTF_8))
    }

    private fun triggerMeasurement(): Boolean {
        // Official commands.json: Yeti (X3/X4) ALWAYS uses DistanceDC = raiseEvent 10 via DISTOCOM_RX.
        // Sending legacy 'g' on DS_COMMAND (3AB10109) on X4 causes Error 245.
        return if (isYeti && distocomRxChar != null) {
            writeDistocom("raiseEvent 10\r\n")
        } else if (cmdChar != null) {
            writeCommandByte('g'.code.toByte())
        } else if (distocomRxChar != null) {
            writeDistocom("raiseEvent 10\r\n")
        } else {
            false
        }
    }

    private val gattCallback = object : BluetoothGattCallback() {
        @SuppressLint("MissingPermission")
        override fun onConnectionStateChange(gatt: BluetoothGatt, status: Int, newState: Int) {
            if (newState == BluetoothProfile.STATE_CONNECTED) {
                servicesDiscoveredStarted = false
                cccdQueue.clear()
                cccdWriting = false
                hasQuatYaw = false
                dst360Attached = false
                lastDistM = 0.0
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
                val mtuOk = gatt.requestMtu(247)
                if (!mtuOk) {
                    servicesDiscoveredStarted = true
                    gatt.discoverServices()
                } else {
                    mainHandler.postDelayed({
                        if (!servicesDiscoveredStarted && bluetoothGatt == gatt) {
                            servicesDiscoveredStarted = true
                            gatt.discoverServices()
                        }
                    }, 800L)
                }
            } else if (newState == BluetoothProfile.STATE_DISCONNECTED) {
                cccdQueue.clear()
                cccdWriting = false
                servicesDiscoveredStarted = false
                hasQuatYaw = false
                dst360Attached = false
                resetTilt()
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
        override fun onMtuChanged(gatt: BluetoothGatt, mtu: Int, status: Int) {
            emitBleDbg("MTU negotiated: $mtu (status=$status)")
            if (!servicesDiscoveredStarted) {
                servicesDiscoveredStarted = true
                gatt.discoverServices()
            }
        }

        @SuppressLint("MissingPermission")
        override fun onServicesDiscovered(gatt: BluetoothGatt, status: Int) {
            if (status != BluetoothGatt.GATT_SUCCESS) {
                emitBleDbg("onServicesDiscovered failed status=$status")
                return
            }
            // Look the characteristics up in every service: some firmware
            // revisions expose the IMU stream outside the main DISTO service.
            fun findChar(uuid: UUID): BluetoothGattCharacteristic? =
                gatt.services.firstNotNullOfOrNull { it.getCharacteristic(uuid) }

            cmdChar = findChar(DISTO_CMD_CHAR_UUID)
            distocomRxChar = findChar(DISTOCOM_RX_UUID)
            val distChar = findChar(DISTO_DIST_CHAR_UUID)
            val inclChar = findChar(DISTO_INCL_CHAR_UUID)
            val dirChar = findChar(DISTO_DIR_CHAR_UUID)
            val imuBasicChar = findChar(IMU_BASIC_UUID)
            val imuP2pChar = findChar(IMU_P2P_UUID)
            val imuQuatChar = findChar(IMU_QUAT_UUID)
            val imuAccRotChar = findChar(IMU_ACC_ROT_UUID)
            val imuMagChar = findChar(IMU_MAG_UUID)
            val distocomTx = findChar(DISTOCOM_TX_UUID)
            val distocomEv = findChar(DISTOCOM_EV_UUID)
            if (cmdChar == null && distChar == null && imuBasicChar == null) return

            isYeti = imuBasicChar != null || imuP2pChar != null || distocomRxChar != null
            dst360Attached = false
            cccdQueue.clear()
            cccdWriting = false

            listOfNotNull(
                distocomTx,
                distocomEv,
                imuBasicChar,
                imuP2pChar,
                imuQuatChar,
                imuAccRotChar,
                imuMagChar,
                inclChar,
                dirChar,
                distChar
            ).forEach { cccdQueue.add(it) }
            emitBleDbg("Subscribing ${cccdQueue.size} GATT characteristics sequentially (isYeti=$isYeti)")
            subscribeNextCccd(gatt)
        }

        @SuppressLint("MissingPermission")
        @Suppress("DEPRECATION")
        private fun subscribeNextCccd(gatt: BluetoothGatt) {
            if (cccdWriting) return
            while (cccdQueue.isNotEmpty()) {
                val ch = cccdQueue.removeFirst()
                gatt.setCharacteristicNotification(ch, true)
                val desc = ch.getDescriptor(CCCD_UUID) ?: continue
                val indicate =
                    (ch.properties and BluetoothGattCharacteristic.PROPERTY_INDICATE) != 0
                val value = if (indicate) {
                    BluetoothGattDescriptor.ENABLE_INDICATION_VALUE
                } else {
                    BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE
                }
                cccdWriting = true
                val started = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    gatt.writeDescriptor(desc, value) == BluetoothStatusCodes.SUCCESS
                } else {
                    desc.value = value
                    gatt.writeDescriptor(desc)
                }
                if (started) {
                    // Safety fallback if a stack drops onDescriptorWrite
                    mainHandler.postDelayed({
                        if (cccdWriting && bluetoothGatt == gatt) {
                            cccdWriting = false
                            subscribeNextCccd(gatt)
                        }
                    }, 1200L)
                    return
                }
                cccdWriting = false
            }

            // All CCCDs subscribed: query firmware & battery
            if (distocomRxChar != null) {
                mainHandler.postDelayed({
                    writeDistocom("getSoftwareVersion fta\r\n")
                }, 400L)
            }
            val batSvc = gatt.getService(BATTERY_SERVICE_UUID)
            val batChar = batSvc?.getCharacteristic(BATTERY_CHAR_UUID)
            if (batChar != null) {
                mainHandler.postDelayed({ gatt.readCharacteristic(batChar) }, 700L)
            }
        }

        override fun onDescriptorWrite(
            gatt: BluetoothGatt,
            descriptor: BluetoothGattDescriptor,
            status: Int
        ) {
            cccdWriting = false
            mainHandler.post { subscribeNextCccd(gatt) }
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
            characteristic: BluetoothGattCharacteristic,
            value: ByteArray
        ) {
            handleCharacteristicChanged(characteristic, value)
        }

        @Deprecated("Deprecated in Java")
        override fun onCharacteristicChanged(
            gatt: BluetoothGatt,
            characteristic: BluetoothGattCharacteristic
        ) {
            val bytes = characteristic.value ?: return
            handleCharacteristicChanged(characteristic, bytes)
        }

        private fun handleCharacteristicChanged(
            characteristic: BluetoothGattCharacteristic,
            bytes: ByteArray
        ) {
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

                IMU_BASIC_UUID -> if (bytes.size >= 12) {
                    val bb = ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN)
                    val dist = bb.getFloat(0).toDouble()
                    val incl = bb.getFloat(4).toDouble()
                    val dir = bb.getFloat(8).toDouble()
                    val inclUnit = if (bytes.size >= 16) bb.getShort(14).toInt() else 0
                    val dirUnit = if (bytes.size >= 18) bb.getShort(16).toInt() else 0
                    val validDist = dist.isFinite() && dist > 0.0 && dist < 1000.0
                    val validIncl = incl.isFinite() && kotlin.math.abs(incl) < 1000.0
                    val inclDeg = if (validIncl) {
                        if (inclUnit == 0) incl * RAD_TO_DEG else incl
                    } else 0.0
                    if (validDist) {
                        lastDistM = dist
                    }
                    if (validIncl && !hasQuatYaw) {
                        // IMU_BASIC inclination is 0°-centered elevation; convert to zenithal V (90° = horizontal).
                        lastVDeg = 90.0 - inclDeg
                    }
                    if (dir.isFinite() && kotlin.math.abs(dir) < 1000.0 && kotlin.math.abs(dir) > 1e-4) {
                        lastHzDeg = if (dirUnit == 0) dir * RAD_TO_DEG else dir
                    }
                    // One-axis fallback only: never overwrite the DST 360 level.
                    if (validIncl && validDist &&
                        (!hasTilt || tiltSource != "quaternion")
                    ) {
                        setTilt(0.0, normalizeTiltAxisDeg(inclDeg), "inclination")
                    }
                    emitTelemetry()
                    if (validDist) {
                        lastImuBasicMeasMs = System.currentTimeMillis()
                        emitBleDbg("IMU_BASIC: Di=${"%.4f".format(lastDistM)}m Hz=${"%.2f".format(lastHzDeg)}° V=${"%.2f".format(lastVDeg)}°")
                        // Always announced, including during the 1 s loop: the
                        // Dart side uses it to release its in-flight lock.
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

                IMU_P2P_UUID -> if (bytes.size >= 8) {
                    val bb = ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN)
                    val hzRad = bb.getFloat(0).toDouble()
                    val vRad = bb.getFloat(4).toDouble()
                    if (hzRad.isFinite() && vRad.isFinite()) {
                        lastHzDeg = hzRad * RAD_TO_DEG
                        lastVDeg = vRad * RAD_TO_DEG
                    }
                    if (bytes.size >= 10) {
                        inclinationStatus = bb.getShort(8).toInt()
                    }
                    if (hzRad.isFinite() && kotlin.math.abs(hzRad) > 1e-4) {
                        dst360Attached = true
                    }
                    emitTelemetry()
                }

                IMU_QUAT_UUID -> handleQuaternion(bytes)

                IMU_ACC_ROT_UUID -> handleAccRot(bytes)

                IMU_MAG_UUID -> if (bytes.size >= 12) {
                    val bb = ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN)
                    val mx = bb.getFloat(0).toDouble()
                    val my = bb.getFloat(4).toDouble()
                    if (mx.isFinite() && my.isFinite() &&
                        (kotlin.math.abs(mx) > 1e-4 || kotlin.math.abs(my) > 1e-4) &&
                        !dst360Attached && !hasQuatYaw && lastAccRotNs == 0L
                    ) {
                        var h = atan2(my, mx) * RAD_TO_DEG
                        if (h < 0.0) h += 360.0
                        lastHzDeg = h
                        emitTelemetry()
                    }
                }

                DISTO_INCL_CHAR_UUID -> if (bytes.size >= 4) {
                    val vRad = ByteBuffer.wrap(bytes, 0, 4)
                        .order(ByteOrder.LITTLE_ENDIAN)
                        .float
                        .toDouble()
                    if (vRad.isFinite()) {
                        lastVDeg = vRad * RAD_TO_DEG
                        if (!hasTilt || tiltSource != "quaternion") {
                            setTilt(0.0, normalizeTiltAxisDeg(lastVDeg), "inclination")
                        }
                        emitTelemetry()
                    }
                }

                DISTO_DIR_CHAR_UUID -> if (bytes.size >= 4) {
                    val hzRad = ByteBuffer.wrap(bytes, 0, 4)
                        .order(ByteOrder.LITTLE_ENDIAN)
                        .float
                        .toDouble()
                    if (hzRad.isFinite()) {
                        lastHzDeg = hzRad * RAD_TO_DEG
                        emitTelemetry()
                    }
                }

                DISTO_DIST_CHAR_UUID -> if (bytes.size >= 4) {
                    val dist = ByteBuffer.wrap(bytes, 0, 4)
                        .order(ByteOrder.LITTLE_ENDIAN)
                        .float
                        .toDouble()
                    if (dist.isFinite() && dist > 0.0 && dist < 1000.0) {
                        lastDistM = dist
                        emitTelemetry()
                        val now = System.currentTimeMillis()
                        if (now - lastImuBasicMeasMs > 250L) {
                            emitBleDbg("DS_DISTANCE: Di=${"%.4f".format(lastDistM)}m Hz=${"%.2f".format(lastHzDeg)}° V=${"%.2f".format(lastVDeg)}°")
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

        /**
         * YetiQuaternion packet: float qX, qY, qZ, qW (little-endian) then
         * int16 timestampAndFlags. The quaternion is unitless, so the two axis
         * angles are computed in degrees here.
         */
        private fun handleQuaternion(bytes: ByteArray) {
            if (bytes.size < 16) return
            val bb = ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN)
            var x = bb.getFloat(0).toDouble()
            var y = bb.getFloat(4).toDouble()
            var z = bb.getFloat(8).toDouble()
            var w = bb.getFloat(12).toDouble()
            if (!x.isFinite() || !y.isFinite() || !z.isFinite() || !w.isFinite()) return
            val norm = sqrt(x * x + y * y + z * z + w * w)
            if (norm < 1e-6) return
            x /= norm
            y /= norm
            z /= norm
            w /= norm

            val roll = atan2(2.0 * (w * x + y * z), 1.0 - 2.0 * (x * x + y * y)) * RAD_TO_DEG
            val sinPitch = (2.0 * (w * y - z * x)).coerceIn(-1.0, 1.0)
            val pitch = asin(sinPitch) * RAD_TO_DEG
            // Verified on real Leica DISTO X4 quaternions (Y-up world frame):
            // Laser vector L = R(q) * (0,0,1) => Hz = atan2(Lx, Lz), Elev = asin(-Ly).
            // Invariant to holding the DISTO flat or lying on its left/right side!
            val lx = 2.0 * (x * z + w * y)
            val lz = 1.0 - 2.0 * (x * x + y * y)
            var hzCw = (atan2(lx, lz) * RAD_TO_DEG) % 360.0
            if (hzCw < 0.0) hzCw += 360.0
            val r10 = (2.0 * (x * y + w * z)).coerceIn(-1.0, 1.0)
            val elevDeg = kotlin.math.acos(kotlin.math.abs(r10)) * RAD_TO_DEG
            setTilt(roll, pitch, "quaternion")
            if (!dst360Attached) {
                lastHzDeg = hzCw
                lastVDeg = 90.0 - elevDeg
                hasQuatYaw = true
            }
            emitTelemetry()
        }

        private fun handleAccRot(bytes: ByteArray) {
            if (bytes.size < 18) return
            val bb = ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN)
            val rotSens = bb.getFloat(0)
            val accX = bb.getShort(4).toDouble()
            val accY = bb.getShort(6).toDouble()
            val accZ = bb.getShort(8).toDouble()
            val rotX = bb.getShort(12).toDouble()
            val rotY = bb.getShort(14).toDouble()
            val rotZ = bb.getShort(16).toDouble()
            if (!rotSens.isFinite() || rotSens <= 0f) return
            val nowNs = System.nanoTime()
            var shouldEmit = false
            val norm = sqrt(accX * accX + accY * accY + accZ * accZ)
            if (lastAccRotNs > 0L && !dst360Attached && !hasQuatYaw && norm > 100.0) {
                val dt = (nowNs - lastAccRotNs) / 1e9
                if (dt > 0.0 && dt < 0.5) {
                    val scaleG = if (rotSens > 1.0f) {
                        1.0 / rotSens.toDouble()
                    } else if (rotSens < 0.01f) {
                        rotSens.toDouble() * RAD_TO_DEG
                    } else {
                        rotSens.toDouble()
                    }
                    val gx = rotX * scaleG
                    val gy = rotY * scaleG
                    val gz = rotZ * scaleG
                    val yawRateDegS = (gx * accX + gy * accY + gz * accZ) / norm
                    if (kotlin.math.abs(yawRateDegS) > 1.5) {
                        imuYawDeg = (imuYawDeg - yawRateDegS * dt) % 360.0
                        if (imuYawDeg < 0.0) imuYawDeg += 360.0
                        lastHzDeg = imuYawDeg
                        shouldEmit = true
                    }
                }
            }
            if ((!hasTilt || tiltSource == "inclination") && norm > 100.0) {
                val pitchDeg = atan2(accY, sqrt(accX * accX + accZ * accZ)) * RAD_TO_DEG
                lastVDeg = 90.0 - pitchDeg
            }
            lastAccRotNs = nowNs
            if (shouldEmit) {
                emitTelemetry()
            }
        }
    }
}
