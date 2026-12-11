#include "leica_disto_plugin.h"

#include <flutter/encodable_value.h>
#include <flutter/event_channel.h>
#include <flutter/event_stream_handler_functions.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <windows.h>
#include <winrt/Windows.Devices.Bluetooth.Advertisement.h>
#include <winrt/Windows.Devices.Bluetooth.GenericAttributeProfile.h>
#include <winrt/Windows.Devices.Bluetooth.h>
#include <winrt/Windows.Devices.Radios.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Storage.Streams.h>

#include <cmath>
#include <cstring>
#include <exception>
#include <memory>
#include <mutex>
#include <queue>
#include <string>
#include <unordered_map>

using namespace winrt;
using namespace Windows::Devices::Bluetooth;
using namespace Windows::Devices::Bluetooth::Advertisement;
using namespace Windows::Devices::Bluetooth::GenericAttributeProfile;
using namespace Windows::Storage::Streams;

namespace {

constexpr UINT WM_DISTO_EVENT = WM_APP + 201;

const winrt::guid kDistoServiceUuid{
    0x3ab10100, 0xf831, 0x4395, {0xb2, 0x9d, 0x57, 0x09, 0x77, 0xd5, 0xbf, 0x94}};
const winrt::guid kDistoDistUuid{
    0x3ab10101, 0xf831, 0x4395, {0xb2, 0x9d, 0x57, 0x09, 0x77, 0xd5, 0xbf, 0x94}};
const winrt::guid kDistoAngleUuid{
    0x3ab10102, 0xf831, 0x4395, {0xb2, 0x9d, 0x57, 0x09, 0x77, 0xd5, 0xbf, 0x94}};
const winrt::guid kDistoCmdUuid{
    0x3ab10109, 0xf831, 0x4395, {0xb2, 0x9d, 0x57, 0x09, 0x77, 0xd5, 0xbf, 0x94}};

std::string WideToUtf8(const winrt::hstring& ws) {
  if (ws.empty()) return "";
  int len = WideCharToMultiByte(CP_UTF8, 0, ws.c_str(), -1, nullptr, 0, nullptr, nullptr);
  if (len <= 1) return "";
  std::string out(len - 1, '\0');
  WideCharToMultiByte(CP_UTF8, 0, ws.c_str(), -1, out.data(), len, nullptr, nullptr);
  return out;
}

std::string FormatMacAddress(uint64_t addr) {
  char buf[32];
  snprintf(buf, sizeof(buf), "%02llX:%02llX:%02llX:%02llX:%02llX:%02llX",
           (addr >> 40) & 0xFF, (addr >> 32) & 0xFF, (addr >> 24) & 0xFF,
           (addr >> 16) & 0xFF, (addr >> 8) & 0xFF, addr & 0xFF);
  return std::string(buf);
}

void SafeInitWinRt() noexcept {
  try {
    winrt::init_apartment(winrt::apartment_type::single_threaded);
  } catch (...) {
    // Already initialized (e.g. CoInitializeEx in main.cpp) - safe to ignore
  }
}

class LeicaDistoBridge {
 public:
  LeicaDistoBridge() {
    SafeInitWinRt();
    WNDCLASSW wc{};
    wc.lpfnWndProc = &LeicaDistoBridge::WndProc;
    wc.hInstance = GetModuleHandleW(nullptr);
    wc.lpszClassName = L"DistoCadBleBridgeWnd";
    RegisterClassW(&wc);
    hwnd_ = CreateWindowExW(0, wc.lpszClassName, L"", 0, 0, 0, 0, 0,
                            HWND_MESSAGE, nullptr, wc.hInstance, this);
  }

  ~LeicaDistoBridge() {
    user_disconnected_ = true;
    Disconnect();
    if (hwnd_) {
      DestroyWindow(hwnd_);
      hwnd_ = nullptr;
    }
  }

  void SetSink(std::unique_ptr<flutter::EventSink<flutter::EncodableValue>> sink) {
    std::lock_guard<std::mutex> lock(mutex_);
    sink_ = std::move(sink);
  }

  void ClearSink() {
    std::lock_guard<std::mutex> lock(mutex_);
    sink_.reset();
  }

  void EmitError(int code, const std::string& msg) {
    flutter::EncodableMap ev;
    ev[flutter::EncodableValue("type")] = flutter::EncodableValue("error");
    ev[flutter::EncodableValue("code")] = flutter::EncodableValue(code);
    ev[flutter::EncodableValue("message")] = flutter::EncodableValue(msg);
    PostEvent(flutter::EncodableValue(ev));
  }

  bool StartScan(bool show_all, std::string& out_error) {
    SafeInitWinRt();
    StopScan();
    {
      std::lock_guard<std::mutex> lock(mutex_);
      discovered_.clear();
    }
    try {
      watcher_ = BluetoothLEAdvertisementWatcher();
      watcher_.ScanningMode(BluetoothLEScanningMode::Active);
      watcher_.Received([this, show_all](const auto&, const BluetoothLEAdvertisementReceivedEventArgs& args) {
        try {
          auto name = WideToUtf8(args.Advertisement().LocalName());
          bool has_disto_uuid = false;
          for (const auto& u : args.Advertisement().ServiceUuids()) {
            if (u == kDistoServiceUuid) {
              has_disto_uuid = true;
              break;
            }
          }
          if (!show_all) {
            if (name.empty() && !has_disto_uuid) return;
            std::string lower = name;
            for (auto& c : lower) c = static_cast<char>(tolower(static_cast<unsigned char>(c)));
            if (!has_disto_uuid &&
                lower.find("disto") == std::string::npos &&
                lower.find("leica") == std::string::npos) {
              return;
            }
          } else if (name.empty() && !has_disto_uuid) {
            return;
          }
          std::string display_name = name.empty() ? "Leica DISTO (BLE)" : name;
          uint64_t addr = args.BluetoothAddress();
          std::string mac = FormatMacAddress(addr);
          {
            std::lock_guard<std::mutex> lock(mutex_);
            if (discovered_.count(mac)) return;
            discovered_[mac] = addr;
          }
          flutter::EncodableMap ev;
          ev[flutter::EncodableValue("type")] = flutter::EncodableValue("deviceFound");
          ev[flutter::EncodableValue("id")] = flutter::EncodableValue(mac);
          ev[flutter::EncodableValue("name")] = flutter::EncodableValue(display_name);
          ev[flutter::EncodableValue("address")] = flutter::EncodableValue(mac);
          ev[flutter::EncodableValue("rssi")] =
              flutter::EncodableValue(static_cast<int>(args.RawSignalStrengthInDBm()));
          PostEvent(flutter::EncodableValue(ev));
        } catch (...) {
        }
      });
      watcher_.Start();
      return true;
    } catch (const winrt::hresult_error& e) {
      out_error = "Bluetooth Windows indisponible (" + WideToUtf8(e.message()) + ")";
      EmitError(static_cast<int>(e.code()), out_error);
      return false;
    } catch (const std::exception& e) {
      out_error = std::string("Erreur scan BLE: ") + e.what();
      EmitError(-1, out_error);
      return false;
    } catch (...) {
      out_error = "Erreur inconnue lors du scan Bluetooth Windows.";
      EmitError(-1, out_error);
      return false;
    }
  }

  void StopScan() noexcept {
    try {
      if (watcher_) {
        watcher_.Stop();
        watcher_ = nullptr;
      }
    } catch (...) {
      watcher_ = nullptr;
    }
  }

  bool Connect(const std::string& mac, std::string& out_error) {
    SafeInitWinRt();
    StopScan();
    user_disconnected_ = false;
    last_mac_ = mac;
    uint64_t addr = 0;
    {
      std::lock_guard<std::mutex> lock(mutex_);
      auto it = discovered_.find(mac);
      if (it == discovered_.end()) {
        out_error = "Appareil BLE introuvable: " + mac;
        EmitError(-2, out_error);
        return false;
      }
      addr = it->second;
    }
    try {
      device_ = BluetoothLEDevice::FromBluetoothAddressAsync(addr).get();
      if (!device_) {
        out_error = "Impossible d'ouvrir l'appareil BLE: " + mac;
        EmitError(-3, out_error);
        return false;
      }

      device_.ConnectionStatusChanged([this](const BluetoothLEDevice& dev, const auto&) {
        try {
          bool conn = dev.ConnectionStatus() == BluetoothConnectionStatus::Connected;
          flutter::EncodableMap ev;
          ev[flutter::EncodableValue("type")] = flutter::EncodableValue("status");
          ev[flutter::EncodableValue("connected")] = flutter::EncodableValue(conn);
          ev[flutter::EncodableValue("state")] = flutter::EncodableValue(
              conn ? "connected" : (user_disconnected_ ? "disconnected" : "reconnecting"));
          ev[flutter::EncodableValue("deviceName")] = flutter::EncodableValue(WideToUtf8(dev.Name()));
          ev[flutter::EncodableValue("batteryPercent")] = flutter::EncodableValue(battery_percent_);
          ev[flutter::EncodableValue("dst360Attached")] = flutter::EncodableValue(dst360_attached_);
          PostEvent(flutter::EncodableValue(ev));
        } catch (...) {
        }
      });

      auto services_res = device_.GetGattServicesForUuidAsync(kDistoServiceUuid).get();
      if (services_res.Status() != GattCommunicationStatus::Success ||
          services_res.Services().Size() == 0) {
        out_error = "Service GATT Leica DISTO introuvable sur l'appareil.";
        EmitError(-4, out_error);
        return false;
      }
      auto service = services_res.Services().GetAt(0);

      auto cmd_res = service.GetCharacteristicsForUuidAsync(kDistoCmdUuid).get();
      if (cmd_res.Status() == GattCommunicationStatus::Success &&
          cmd_res.Characteristics().Size() > 0) {
        cmd_char_ = cmd_res.Characteristics().GetAt(0);
      }

      auto dist_res = service.GetCharacteristicsForUuidAsync(kDistoDistUuid).get();
      if (dist_res.Status() == GattCommunicationStatus::Success &&
          dist_res.Characteristics().Size() > 0) {
        dist_char_ = dist_res.Characteristics().GetAt(0);
        dist_char_.ValueChanged([this](const GattCharacteristic&, const GattValueChangedEventArgs& args) {
          try {
            auto reader = DataReader::FromBuffer(args.CharacteristicValue());
            uint32_t len = reader.UnconsumedBufferLength();
            if (len >= 4) {
              std::vector<uint8_t> buf(len);
              reader.ReadBytes(buf);
              float dist_m = 0.0f;
              std::memcpy(&dist_m, buf.data(), sizeof(float));
              last_dist_m_ = static_cast<double>(dist_m);
              EmitTelemetry();

              if (!is_tracking_) {
                flutter::EncodableMap ev;
                ev[flutter::EncodableValue("type")] = flutter::EncodableValue("measurement");
                ev[flutter::EncodableValue("hzDeg")] = flutter::EncodableValue(last_hz_deg_);
                ev[flutter::EncodableValue("vDeg")] = flutter::EncodableValue(last_v_deg_);
                ev[flutter::EncodableValue("slopeDistM")] = flutter::EncodableValue(last_dist_m_);
                ev[flutter::EncodableValue("fromDeviceButton")] = flutter::EncodableValue(true);
                PostEvent(flutter::EncodableValue(ev));
              }
            }
          } catch (...) {
          }
        });
        dist_char_.WriteClientCharacteristicConfigurationDescriptorAsync(
            GattClientCharacteristicConfigurationDescriptorValue::Notify).get();
      }

      auto ang_res = service.GetCharacteristicsForUuidAsync(kDistoAngleUuid).get();
      if (ang_res.Status() == GattCommunicationStatus::Success &&
          ang_res.Characteristics().Size() > 0) {
        ang_char_ = ang_res.Characteristics().GetAt(0);
        ang_char_.ValueChanged([this](const GattCharacteristic&, const GattValueChangedEventArgs& args) {
          try {
            auto reader = DataReader::FromBuffer(args.CharacteristicValue());
            uint32_t len = reader.UnconsumedBufferLength();
            if (len >= 8) {
              std::vector<uint8_t> buf(len);
              reader.ReadBytes(buf);
              float hz_rad = 0.0f, v_rad = 0.0f;
              std::memcpy(&hz_rad, buf.data(), sizeof(float));
              std::memcpy(&v_rad, buf.data() + 4, sizeof(float));
              last_hz_deg_ = hz_rad * 180.0 / 3.14159265358979323846;
              last_v_deg_ = v_rad * 180.0 / 3.14159265358979323846;
              dst360_attached_ = true;
              if (len >= 16) {
                float tx = 0.0f, ty = 0.0f;
                std::memcpy(&tx, buf.data() + 8, sizeof(float));
                std::memcpy(&ty, buf.data() + 12, sizeof(float));
                last_tilt_x_ = tx * 180.0 / 3.14159265358979323846;
                last_tilt_y_ = ty * 180.0 / 3.14159265358979323846;
              }
              EmitTelemetry();
            }
          } catch (...) {
          }
        });
        ang_char_.WriteClientCharacteristicConfigurationDescriptorAsync(
            GattClientCharacteristicConfigurationDescriptorValue::Notify).get();
      }

      flutter::EncodableMap ev;
      ev[flutter::EncodableValue("type")] = flutter::EncodableValue("status");
      ev[flutter::EncodableValue("connected")] = flutter::EncodableValue(true);
      ev[flutter::EncodableValue("state")] = flutter::EncodableValue("connected");
      ev[flutter::EncodableValue("deviceName")] = flutter::EncodableValue(WideToUtf8(device_.Name()));
      ev[flutter::EncodableValue("batteryPercent")] = flutter::EncodableValue(battery_percent_);
      ev[flutter::EncodableValue("dst360Attached")] = flutter::EncodableValue(dst360_attached_);
      PostEvent(flutter::EncodableValue(ev));
      return true;
    } catch (const winrt::hresult_error& e) {
      out_error = "Erreur connexion GATT (" + WideToUtf8(e.message()) + ")";
      EmitError(static_cast<int>(e.code()), out_error);
      return false;
    } catch (const std::exception& e) {
      out_error = std::string("Erreur connexion BLE: ") + e.what();
      EmitError(-1, out_error);
      return false;
    } catch (...) {
      out_error = "Erreur inconnue lors de la connexion BLE.";
      EmitError(-1, out_error);
      return false;
    }
  }

  void Disconnect() noexcept {
    try {
      user_disconnected_ = true;
      is_tracking_ = false;
      laser_on_ = false;
      StopScan();
      dist_char_ = nullptr;
      ang_char_ = nullptr;
      cmd_char_ = nullptr;
      if (device_) {
        device_.Close();
        device_ = nullptr;
      }
      flutter::EncodableMap ev;
      ev[flutter::EncodableValue("type")] = flutter::EncodableValue("status");
      ev[flutter::EncodableValue("connected")] = flutter::EncodableValue(false);
      ev[flutter::EncodableValue("state")] = flutter::EncodableValue("disconnected");
      ev[flutter::EncodableValue("deviceName")] = flutter::EncodableValue("DISTO");
      PostEvent(flutter::EncodableValue(ev));
    } catch (...) {
    }
  }

  bool WriteCmdByte(uint8_t cmd) noexcept {
    if (!cmd_char_) return false;
    try {
      DataWriter writer;
      writer.WriteByte(cmd);
      auto status = cmd_char_.WriteValueAsync(writer.DetachBuffer()).get();
      return status == GattCommunicationStatus::Success;
    } catch (const winrt::hresult_error& e) {
      EmitError(static_cast<int>(e.code()), "Erreur commande BLE: " + WideToUtf8(e.message()));
      return false;
    } catch (...) {
      EmitError(-1, "Erreur écriture commande BLE.");
      return false;
    }
  }

  bool SetLaser(bool on) noexcept {
    laser_on_ = on;
    EmitTelemetry();
    return WriteCmdByte(static_cast<uint8_t>(on ? 'o' : 'p'));
  }

  bool TriggerMeasure() noexcept {
    laser_on_ = true;
    return WriteCmdByte(static_cast<uint8_t>('g'));
  }

  bool StartTracking() noexcept {
    laser_on_ = true;
    is_tracking_ = true;
    EmitTelemetry();
    return WriteCmdByte(static_cast<uint8_t>('h'));
  }

  bool StopTracking() noexcept {
    is_tracking_ = false;
    EmitTelemetry();
    return WriteCmdByte(static_cast<uint8_t>('p'));
  }

  bool ClearDevice() noexcept {
    is_tracking_ = false;
    laser_on_ = false;
    EmitTelemetry();
    return WriteCmdByte(static_cast<uint8_t>('c'));
  }

 private:
  void EmitTelemetry() noexcept {
    try {
      flutter::EncodableMap ev;
      ev[flutter::EncodableValue("type")] = flutter::EncodableValue("telemetry");
      ev[flutter::EncodableValue("distance")] = flutter::EncodableValue(last_dist_m_);
      ev[flutter::EncodableValue("hz")] = flutter::EncodableValue(last_hz_deg_);
      ev[flutter::EncodableValue("v")] = flutter::EncodableValue(last_v_deg_);
      ev[flutter::EncodableValue("tiltX")] = flutter::EncodableValue(last_tilt_x_);
      ev[flutter::EncodableValue("tiltY")] = flutter::EncodableValue(last_tilt_y_);
      ev[flutter::EncodableValue("batteryPercent")] = flutter::EncodableValue(battery_percent_);
      ev[flutter::EncodableValue("laserOn")] = flutter::EncodableValue(laser_on_);
      ev[flutter::EncodableValue("isTracking")] = flutter::EncodableValue(is_tracking_);
      ev[flutter::EncodableValue("dst360Attached")] = flutter::EncodableValue(dst360_attached_);
      ev[flutter::EncodableValue("errorCode")] = flutter::EncodableValue(0);
      PostEvent(flutter::EncodableValue(ev));
    } catch (...) {
    }
  }

  void PostEvent(flutter::EncodableValue val) noexcept {
    try {
      {
        std::lock_guard<std::mutex> lock(mutex_);
        if (!sink_) return;
        queue_.push(std::move(val));
      }
      if (hwnd_ && IsWindow(hwnd_)) {
        PostMessageW(hwnd_, WM_DISTO_EVENT, 0, 0);
      }
    } catch (...) {
    }
  }

  void DrainEvents() noexcept {
    try {
      std::queue<flutter::EncodableValue> local_q;
      {
        std::lock_guard<std::mutex> lock(mutex_);
        std::swap(local_q, queue_);
      }
      while (!local_q.empty()) {
        std::lock_guard<std::mutex> lock(mutex_);
        if (sink_) {
          sink_->Success(local_q.front());
        }
        local_q.pop();
      }
    } catch (...) {
    }
  }

  static LRESULT CALLBACK WndProc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) {
    if (msg == WM_NCCREATE) {
      auto* cs = reinterpret_cast<CREATESTRUCTW*>(lp);
      SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(cs->lpCreateParams));
      return TRUE;
    }
    auto* self = reinterpret_cast<LeicaDistoBridge*>(GetWindowLongPtrW(hwnd, GWLP_USERDATA));
    if (self && msg == WM_DISTO_EVENT) {
      self->DrainEvents();
      return 0;
    }
    return DefWindowProcW(hwnd, msg, wp, lp);
  }

  HWND hwnd_ = nullptr;
  std::mutex mutex_;
  std::unique_ptr<flutter::EventSink<flutter::EncodableValue>> sink_;
  std::queue<flutter::EncodableValue> queue_;
  std::unordered_map<std::string, uint64_t> discovered_;

  BluetoothLEAdvertisementWatcher watcher_{nullptr};
  BluetoothLEDevice device_{nullptr};
  GattCharacteristic dist_char_{nullptr};
  GattCharacteristic ang_char_{nullptr};
  GattCharacteristic cmd_char_{nullptr};

  std::string last_mac_;
  bool user_disconnected_ = false;
  double last_dist_m_ = 0.0;
  double last_hz_deg_ = 0.0;
  double last_v_deg_ = 90.0;
  double last_tilt_x_ = 0.0;
  double last_tilt_y_ = 0.0;
  int battery_percent_ = 100;
  bool laser_on_ = false;
  bool is_tracking_ = false;
  bool dst360_attached_ = false;
};

std::unique_ptr<LeicaDistoBridge> g_bridge;

}  // namespace

void RegisterLeicaDistoPlugin(flutter::FlutterEngine* engine) {
  g_bridge = std::make_unique<LeicaDistoBridge>();

  auto method_channel = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      engine->messenger(), "distocad/hardware_cmd",
      &flutter::StandardMethodCodec::GetInstance());

  method_channel->SetMethodCallHandler(
      [](const flutter::MethodCall<flutter::EncodableValue>& call,
         std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
        try {
          if (call.method_name() == "requestPermissions") {
            result->Success(flutter::EncodableValue(true));
          } else if (call.method_name() == "scan") {
            bool show_all = false;
            if (const auto* args = std::get_if<flutter::EncodableMap>(call.arguments())) {
              auto it = args->find(flutter::EncodableValue("showAll"));
              if (it != args->end() && std::holds_alternative<bool>(it->second)) {
                show_all = std::get<bool>(it->second);
              }
            }
            std::string err;
            if (g_bridge->StartScan(show_all, err)) {
              result->Success(flutter::EncodableValue(true));
            } else {
              result->Error("BLE_SCAN_ERROR", err);
            }
          } else if (call.method_name() == "connect") {
            const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
            if (!args) {
              result->Error("ARG_ERROR", "Expected map");
              return;
            }
            auto it = args->find(flutter::EncodableValue("deviceId"));
            if (it == args->end()) {
              it = args->find(flutter::EncodableValue("address"));
            }
            if (it == args->end() || !std::holds_alternative<std::string>(it->second)) {
              result->Error("ARG_ERROR", "Missing deviceId");
              return;
            }
            std::string addr = std::get<std::string>(it->second);
            std::string err;
            if (g_bridge->Connect(addr, err)) {
              result->Success(flutter::EncodableValue(true));
            } else {
              result->Error("BLE_CONNECT_ERROR", err);
            }
          } else if (call.method_name() == "disconnect") {
            g_bridge->Disconnect();
            result->Success(flutter::EncodableValue(true));
          } else if (call.method_name() == "setLaser") {
            bool on = false;
            if (const auto* args = std::get_if<flutter::EncodableMap>(call.arguments())) {
              auto it = args->find(flutter::EncodableValue("on"));
              if (it != args->end() && std::holds_alternative<bool>(it->second)) {
                on = std::get<bool>(it->second);
              }
            }
            result->Success(flutter::EncodableValue(g_bridge->SetLaser(on)));
          } else if (call.method_name() == "triggerSingleMeasurement" ||
                     call.method_name() == "triggerMeasure") {
            result->Success(flutter::EncodableValue(g_bridge->TriggerMeasure()));
          } else if (call.method_name() == "startContinuousMeasurement") {
            result->Success(flutter::EncodableValue(g_bridge->StartTracking()));
          } else if (call.method_name() == "stopContinuousMeasurement") {
            result->Success(flutter::EncodableValue(g_bridge->StopTracking()));
          } else if (call.method_name() == "clearDevice") {
            result->Success(flutter::EncodableValue(g_bridge->ClearDevice()));
          } else {
            result->NotImplemented();
          }
        } catch (const std::exception& e) {
          result->Error("NATIVE_ERR", e.what());
        } catch (...) {
          result->Error("NATIVE_ERR", "Unexpected C++ exception");
        }
      });

  auto event_channel = std::make_unique<flutter::EventChannel<flutter::EncodableValue>>(
      engine->messenger(), "distocad/hardware_stream",
      &flutter::StandardMethodCodec::GetInstance());

  auto handler = std::make_unique<flutter::StreamHandlerFunctions<flutter::EncodableValue>>(
      [](const flutter::EncodableValue*,
         std::unique_ptr<flutter::EventSink<flutter::EncodableValue>>&& events)
          -> std::unique_ptr<flutter::StreamHandlerError<flutter::EncodableValue>> {
        g_bridge->SetSink(std::move(events));
        return nullptr;
      },
      [](const flutter::EncodableValue*)
          -> std::unique_ptr<flutter::StreamHandlerError<flutter::EncodableValue>> {
        g_bridge->ClearSink();
        return nullptr;
      });
  event_channel->SetStreamHandler(std::move(handler));
}
