import CoreBluetooth
import Flutter
import Foundation

/// Leica DISTO X4 / DST 360 BLE GATT Driver for iOS (Xcode-ready).
public class LeicaDistoPlugin: NSObject, FlutterPlugin, FlutterStreamHandler,
  CBCentralManagerDelegate, CBPeripheralDelegate
{
  static let methodChannelName = "distocad/hardware_cmd"
  static let eventChannelName = "distocad/hardware_stream"

  static let distoServiceUUID = CBUUID(string: "3AB10100-F831-4395-B29D-570977D5BF94")
  static let distoDistCharUUID = CBUUID(string: "3AB10101-F831-4395-B29D-570977D5BF94")
  static let distoAngleCharUUID = CBUUID(string: "3AB10102-F831-4395-B29D-570977D5BF94")
  static let distoCmdCharUUID = CBUUID(string: "3AB10109-F831-4395-B29D-570977D5BF94")
  static let batteryServiceUUID = CBUUID(string: "180F")
  static let batteryCharUUID = CBUUID(string: "2A19")

  private var centralManager: CBCentralManager?
  private var connectedPeripheral: CBPeripheral?
  private var cmdCharacteristic: CBCharacteristic?
  private var discoveredPeripherals: [String: CBPeripheral] = [:]
  private var eventSink: FlutterEventSink?
  private var userDisconnected = false

  private var lastDistM: Double = 0.0
  private var lastHzDeg: Double = 0.0
  private var lastVDeg: Double = 90.0
  private var lastTiltX: Double = 0.0
  private var lastTiltY: Double = 0.0
  private var batteryPercent: Int = 100
  private var laserOn: Bool = false
  private var isTracking: Bool = false
  private var dst360Attached: Bool = false

  public static func register(with registrar: FlutterPluginRegistrar) {
    let instance = LeicaDistoPlugin()
    let methodChannel = FlutterMethodChannel(
      name: methodChannelName,
      binaryMessenger: registrar.messenger()
    )
    registrar.addMethodCallDelegate(instance, channel: methodChannel)

    let eventChannel = FlutterEventChannel(
      name: eventChannelName,
      binaryMessenger: registrar.messenger()
    )
    eventChannel.setStreamHandler(instance)
  }

  public func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    self.eventSink = events
    return nil
  }

  public func onCancel(withArguments arguments: Any?) -> FlutterError? {
    self.eventSink = nil
    return nil
  }

  private func emitTelemetry() {
    eventSink?([
      "type": "telemetry",
      "distance": lastDistM,
      "hz": lastHzDeg,
      "v": lastVDeg,
      "tiltX": lastTiltX,
      "tiltY": lastTiltY,
      "batteryPercent": batteryPercent,
      "laserOn": laserOn,
      "isTracking": isTracking,
      "dst360Attached": dst360Attached,
      "errorCode": 0,
    ])
  }

  private func writeCmdByte(_ ascii: UInt8) -> Bool {
    guard let p = connectedPeripheral, let ch = cmdCharacteristic else { return false }
    p.writeValue(Data([ascii]), for: ch, type: .withResponse)
    return true
  }

  public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "requestPermissions":
      if centralManager == nil {
        centralManager = CBCentralManager(delegate: self, queue: .main)
      }
      result(true)
    case "scan":
      if centralManager == nil {
        centralManager = CBCentralManager(delegate: self, queue: .main)
      }
      discoveredPeripherals.removeAll()
      centralManager?.scanForPeripherals(withServices: nil, options: nil)
      result(true)
    case "connect":
      guard let args = call.arguments as? [String: Any],
            let addr = (args["deviceId"] ?? args["address"]) as? String,
            let peripheral = discoveredPeripherals[addr] else {
        result(FlutterError(code: "NOT_FOUND", message: "Peripheral not found", details: nil))
        return
      }
      userDisconnected = false
      centralManager?.stopScan()
      connectedPeripheral = peripheral
      peripheral.delegate = self
      centralManager?.connect(peripheral, options: nil)
      result(true)
    case "disconnect":
      userDisconnected = true
      isTracking = false
      laserOn = false
      if let p = connectedPeripheral {
        centralManager?.cancelPeripheralConnection(p)
      }
      result(true)
    case "setLaser":
      let on = (call.arguments as? [String: Any])?["on"] as? Bool ?? false
      laserOn = on
      let ok = writeCmdByte(on ? 0x6F : 0x70) // 'o' / 'p'
      emitTelemetry()
      result(ok)
    case "triggerSingleMeasurement", "triggerMeasure":
      laserOn = true
      result(writeCmdByte(0x67)) // 'g'
    case "startContinuousMeasurement":
      laserOn = true
      isTracking = true
      let ok = writeCmdByte(0x68) // 'h'
      emitTelemetry()
      result(ok)
    case "stopContinuousMeasurement":
      isTracking = false
      let ok = writeCmdByte(0x70) // 'p'
      emitTelemetry()
      result(ok)
    case "clearDevice":
      isTracking = false
      laserOn = false
      let ok = writeCmdByte(0x63) // 'c'
      emitTelemetry()
      result(ok)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  public func centralManagerDidUpdateState(_ central: CBCentralManager) {
    if central.state == .poweredOn {
      central.scanForPeripherals(withServices: nil, options: nil)
    }
  }

  public func centralManager(
    _ central: CBCentralManager,
    didDiscover peripheral: CBPeripheral,
    advertisementData: [String: Any],
    rssi RSSI: NSNumber
  ) {
    guard let name = peripheral.name,
          name.localizedCaseInsensitiveContains("DISTO") ||
          name.localizedCaseInsensitiveContains("Leica") else { return }
    let key = peripheral.identifier.uuidString
    discoveredPeripherals[key] = peripheral
    eventSink?([
      "type": "deviceFound",
      "id": key,
      "name": name,
      "address": key,
      "rssi": RSSI.intValue,
    ])
  }

  public func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
    eventSink?([
      "type": "status",
      "connected": true,
      "state": "connected",
      "deviceName": peripheral.name ?? "Leica DISTO",
      "batteryPercent": batteryPercent,
      "dst360Attached": dst360Attached,
    ])
    peripheral.discoverServices([Self.distoServiceUUID, Self.batteryServiceUUID])
  }

  public func centralManager(
    _ central: CBCentralManager,
    didDisconnectPeripheral peripheral: CBPeripheral,
    error: Error?
  ) {
    if !userDisconnected {
      eventSink?([
        "type": "status",
        "connected": false,
        "state": "reconnecting",
        "deviceName": peripheral.name ?? "Leica DISTO",
      ])
      central.connect(peripheral, options: nil)
    } else {
      eventSink?([
        "type": "status",
        "connected": false,
        "state": "disconnected",
        "deviceName": peripheral.name ?? "Leica DISTO",
      ])
    }
  }

  public func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
    guard let services = peripheral.services else { return }
    for s in services {
      if s.uuid == Self.distoServiceUUID {
        peripheral.discoverCharacteristics(
          [Self.distoDistCharUUID, Self.distoAngleCharUUID, Self.distoCmdCharUUID],
          for: s
        )
      } else if s.uuid == Self.batteryServiceUUID {
        peripheral.discoverCharacteristics([Self.batteryCharUUID], for: s)
      }
    }
  }

  public func peripheral(
    _ peripheral: CBPeripheral,
    didDiscoverCharacteristicsFor service: CBService,
    error: Error?
  ) {
    guard let chars = service.characteristics else { return }
    for ch in chars {
      if ch.uuid == Self.distoCmdCharUUID {
        cmdCharacteristic = ch
      } else if ch.uuid == Self.distoDistCharUUID || ch.uuid == Self.distoAngleCharUUID {
        peripheral.setNotifyValue(true, for: ch)
      } else if ch.uuid == Self.batteryCharUUID {
        peripheral.readValue(for: ch)
      }
    }
  }

  public func peripheral(
    _ peripheral: CBPeripheral,
    didUpdateValueFor characteristic: CBCharacteristic,
    error: Error?
  ) {
    guard let data = characteristic.value else { return }
    if characteristic.uuid == Self.batteryCharUUID, let first = data.first {
      batteryPercent = Int(first)
      emitTelemetry()
      return
    }
    if characteristic.uuid == Self.distoDistCharUUID && data.count >= 4 {
      let dist = data.withUnsafeBytes { $0.load(as: Float32.self) }
      lastDistM = Double(dist)
      emitTelemetry()
      if !isTracking {
        eventSink?([
          "type": "measurement",
          "hzDeg": lastHzDeg,
          "vDeg": lastVDeg,
          "slopeDistM": lastDistM,
          "fromDeviceButton": true,
        ])
      }
    } else if characteristic.uuid == Self.distoAngleCharUUID && data.count >= 8 {
      let hzRad = data.subdata(in: 0..<4).withUnsafeBytes { $0.load(as: Float32.self) }
      let vRad = data.subdata(in: 4..<8).withUnsafeBytes { $0.load(as: Float32.self) }
      lastHzDeg = Double(hzRad) * 180.0 / Double.pi
      lastVDeg = Double(vRad) * 180.0 / Double.pi
      dst360Attached = true
      if data.count >= 16 {
        let tx = data.subdata(in: 8..<12).withUnsafeBytes { $0.load(as: Float32.self) }
        let ty = data.subdata(in: 12..<16).withUnsafeBytes { $0.load(as: Float32.self) }
        lastTiltX = Double(tx) * 180.0 / Double.pi
        lastTiltY = Double(ty) * 180.0 / Double.pi
      }
      emitTelemetry()
    }
  }
}
