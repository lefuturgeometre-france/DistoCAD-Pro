import CoreBluetooth
import Flutter
import Foundation

/// Leica DISTO X4 / DST 360 BLE GATT Driver for iOS (Xcode-ready).
public class LeicaDistoPlugin: NSObject, FlutterPlugin, FlutterStreamHandler,
  CBCentralManagerDelegate, CBPeripheralDelegate
{
  static let methodChannelName = "com.distocad/leica_disto"
  static let eventChannelName = "com.distocad/leica_disto_events"

  static let distoServiceUUID = CBUUID(string: "3AB10100-F831-4395-B29D-570977D5BF94")
  static let distoDistCharUUID = CBUUID(string: "3AB10101-F831-4395-B29D-570977D5BF94")
  static let distoAngleCharUUID = CBUUID(string: "3AB10102-F831-4395-B29D-570977D5BF94")
  static let distoCmdCharUUID = CBUUID(string: "3AB10109-F831-4395-B29D-570977D5BF94")

  private var centralManager: CBCentralManager?
  private var connectedPeripheral: CBPeripheral?
  private var cmdCharacteristic: CBCharacteristic?
  private var discoveredPeripherals: [String: CBPeripheral] = [:]
  private var eventSink: FlutterEventSink?

  private var lastDistM: Double = 0.0
  private var lastHzDeg: Double = 0.0
  private var lastVDeg: Double = 90.0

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
            let address = args["address"] as? String,
            let peripheral = discoveredPeripherals[address]
      else {
        result(FlutterError(code: "NOT_FOUND", message: "DISTO introuvable", details: nil))
        return
      }
      centralManager?.stopScan()
      connectedPeripheral = peripheral
      peripheral.delegate = self
      centralManager?.connect(peripheral, options: nil)
      result(true)
    case "disconnect":
      if let p = connectedPeripheral {
        centralManager?.cancelPeripheralConnection(p)
      }
      connectedPeripheral = nil
      cmdCharacteristic = nil
      result(true)
    case "triggerMeasure":
      guard let p = connectedPeripheral, let ch = cmdCharacteristic else {
        result(FlutterError(code: "NOT_CONNECTED", message: "DISTO non connecté", details: nil))
        return
      }
      let cmd = Data([UInt8(ascii: "g")])
      p.writeValue(cmd, for: ch, type: .withResponse)
      result(true)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  public func centralManagerDidUpdateState(_ central: CBCentralManager) {}

  public func centralManager(
    _ central: CBCentralManager,
    didDiscover peripheral: CBPeripheral,
    advertisementData: [String: Any],
    rssi RSSI: NSNumber
  ) {
    let name = peripheral.name ?? ""
    guard name.localizedCaseInsensitiveContains("DISTO") || name.localizedCaseInsensitiveContains("Leica") else {
      return
    }
    let id = peripheral.identifier.uuidString
    if discoveredPeripherals[id] == nil {
      discoveredPeripherals[id] = peripheral
      eventSink?([
        "type": "deviceFound",
        "name": name,
        "address": id,
        "rssi": RSSI.intValue,
      ])
    }
  }

  public func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
    eventSink?(["type": "status", "connected": true, "deviceName": peripheral.name ?? "Leica DISTO"])
    peripheral.discoverServices([Self.distoServiceUUID])
  }

  public func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
    eventSink?(["type": "status", "connected": false, "deviceName": peripheral.name ?? "DISTO"])
  }

  public func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
    guard let services = peripheral.services else { return }
    for s in services where s.uuid == Self.distoServiceUUID {
      peripheral.discoverCharacteristics(
        [Self.distoDistCharUUID, Self.distoAngleCharUUID, Self.distoCmdCharUUID],
        for: s
      )
    }
  }

  public func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
    guard let chars = service.characteristics else { return }
    for c in chars {
      if c.uuid == Self.distoCmdCharUUID {
        cmdCharacteristic = c
      } else if c.uuid == Self.distoDistCharUUID || c.uuid == Self.distoAngleCharUUID {
        peripheral.setNotifyValue(true, for: c)
      }
    }
  }

  public func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
    guard let data = characteristic.value else { return }
    if characteristic.uuid == Self.distoDistCharUUID, data.count >= 4 {
      let dist = data.withUnsafeBytes { $0.load(as: Float32.self) }
      lastDistM = Double(dist)
      eventSink?([
        "type": "measurement",
        "hzDeg": lastHzDeg,
        "vDeg": lastVDeg,
        "slopeDistM": lastDistM,
      ])
    } else if characteristic.uuid == Self.distoAngleCharUUID, data.count >= 8 {
      let hzRad = data.withUnsafeBytes { $0.load(fromByteOffset: 0, as: Float32.self) }
      let vRad = data.withUnsafeBytes { $0.load(fromByteOffset: 4, as: Float32.self) }
      lastHzDeg = Double(hzRad) * 180.0 / .pi
      lastVDeg = Double(vRad) * 180.0 / .pi
    }
  }
}
