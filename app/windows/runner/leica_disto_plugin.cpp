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
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Storage.Streams.h>

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cmath>
#include <cstring>
#include <exception>
#include <functional>
#include <memory>
#include <mutex>
#include <queue>
#include <string>
#include <thread>
#include <unordered_map>

using namespace winrt;
using namespace Windows::Devices::Bluetooth;
using namespace Windows::Devices::Bluetooth::Advertisement;
using namespace Windows::Devices::Bluetooth::GenericAttributeProfile;
using namespace Windows::Storage::Streams;

namespace {

constexpr UINT WM_DISTO_EVENT = WM_APP + 201;

// Official Leica DISTO Service & Characteristics from Leica.Sdk.Resources.commands.json
const winrt::guid kDistoServiceUuid{
    0x3ab10100, 0xf831, 0x4395, {0xb2, 0x9d, 0x57, 0x09, 0x77, 0xd5, 0xbf, 0x94}};

// Classic BLE characteristics
const winrt::guid kDsDistanceUuid{
    0x3ab10101, 0xf831, 0x4395, {0xb2, 0x9d, 0x57, 0x09, 0x77, 0xd5, 0xbf, 0x94}};
const winrt::guid kDsInclinationUuid{
    0x3ab10103, 0xf831, 0x4395, {0xb2, 0x9d, 0x57, 0x09, 0x77, 0xd5, 0xbf, 0x94}};
const winrt::guid kDsDirectionUuid{
    0x3ab10105, 0xf831, 0x4395, {0xb2, 0x9d, 0x57, 0x09, 0x77, 0xd5, 0xbf, 0x94}};
const winrt::guid kDsCommandUuid{
    0x3ab10109, 0xf831, 0x4395, {0xb2, 0x9d, 0x57, 0x09, 0x77, 0xd5, 0xbf, 0x94}};
const winrt::guid kDsResponseUuid{
    0x3ab1010a, 0xf831, 0x4395, {0xb2, 0x9d, 0x57, 0x09, 0x77, 0xd5, 0xbf, 0x94}};

// Yeti (DISTO X3 / X4 / DST 360) characteristics
const winrt::guid kImuBasicMeasurementsUuid{
    0x3ab1010d, 0xf831, 0x4395, {0xb2, 0x9d, 0x57, 0x09, 0x77, 0xd5, 0xbf, 0x94}};
const winrt::guid kImuP2PUuid{
    0x3ab1010f, 0xf831, 0x4395, {0xb2, 0x9d, 0x57, 0x09, 0x77, 0xd5, 0xbf, 0x94}};
// DST 360 / X4 inertial unit: float qX, qY, qZ, qW (little-endian) + int16 flags.
const winrt::guid kImuQuaternionUuid{
    0x3ab10110, 0xf831, 0x4395, {0xb2, 0x9d, 0x57, 0x09, 0x77, 0xd5, 0xbf, 0x94}};
// Yeti Acceleration & Rotation (gyroscope): float rotSens, 7*int16 (rotZ at [16..18]), int16 flags.
const winrt::guid kImuAccRotUuid{
    0x3ab10111, 0xf831, 0x4395, {0xb2, 0x9d, 0x57, 0x09, 0x77, 0xd5, 0xbf, 0x94}};
// Yeti Magnetometer: float magX, float magY, float magZ, int16 flags.
const winrt::guid kImuMagUuid{
    0x3ab10112, 0xf831, 0x4395, {0xb2, 0x9d, 0x57, 0x09, 0x77, 0xd5, 0xbf, 0x94}};
const winrt::guid kImuDistocomReceiveUuid{
    0x3ab10120, 0xf831, 0x4395, {0xb2, 0x9d, 0x57, 0x09, 0x77, 0xd5, 0xbf, 0x94}};
const winrt::guid kImuDistocomTransmitUuid{
    0x3ab10121, 0xf831, 0x4395, {0xb2, 0x9d, 0x57, 0x09, 0x77, 0xd5, 0xbf, 0x94}};
const winrt::guid kImuDistocomEventUuid{
    0x3ab10122, 0xf831, 0x4395, {0xb2, 0x9d, 0x57, 0x09, 0x77, 0xd5, 0xbf, 0x94}};

// Standard Battery Service
const winrt::guid kBatteryServiceUuid{
    0x0000180f, 0x0000, 0x1000, {0x80, 0x00, 0x00, 0x80, 0x5f, 0x9b, 0x34, 0xfb}};
const winrt::guid kBatteryLevelUuid{
    0x00002a19, 0x0000, 0x1000, {0x80, 0x00, 0x00, 0x80, 0x5f, 0x9b, 0x34, 0xfb}};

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

std::string GuidToString(const winrt::guid& g) {
  char buf[40];
  snprintf(buf, sizeof(buf),
           "%08lx-%04x-%04x-%02x%02x-%02x%02x%02x%02x%02x%02x",
           static_cast<unsigned long>(g.Data1), g.Data2, g.Data3,
           g.Data4[0], g.Data4[1], g.Data4[2], g.Data4[3],
           g.Data4[4], g.Data4[5], g.Data4[6], g.Data4[7]);
  return std::string(buf);
}

std::string GattStatusToString(GattCommunicationStatus s) {
  switch (s) {
    case GattCommunicationStatus::Success:
      return "Success";
    case GattCommunicationStatus::Unreachable:
      return "Unreachable";
    case GattCommunicationStatus::ProtocolError:
      return "ProtocolError";
    case GattCommunicationStatus::AccessDenied:
      return "AccessDenied";
    default:
      return "Unknown";
  }
}

std::string FormatHex(const std::vector<uint8_t>& buf) {
  std::string out;
  out.reserve(buf.size() * 3);
  char hex[4];
  for (size_t i = 0; i < buf.size(); ++i) {
    snprintf(hex, sizeof(hex), i + 1 < buf.size() ? "%02X " : "%02X", buf[i]);
    out += hex;
  }
  return out;
}

std::string DescribeProperties(GattCharacteristicProperties props) {
  std::string s;
  auto has = [props](GattCharacteristicProperties p) {
    return (props & p) != GattCharacteristicProperties::None;
  };
  if (has(GattCharacteristicProperties::Read)) s += "Read|";
  if (has(GattCharacteristicProperties::Write)) s += "Write|";
  if (has(GattCharacteristicProperties::WriteWithoutResponse)) s += "WriteNoRsp|";
  if (has(GattCharacteristicProperties::Notify)) s += "Notify|";
  if (has(GattCharacteristicProperties::Indicate)) s += "Indicate|";
  if (!s.empty()) s.pop_back();
  return s.empty() ? "None" : s;
}

void SafeInitMta() noexcept {
  try {
    winrt::init_apartment(winrt::apartment_type::multi_threaded);
  } catch (...) {
  }
}

class LeicaDistoBridge : public std::enable_shared_from_this<LeicaDistoBridge> {
 public:
  LeicaDistoBridge() {
    WNDCLASSW wc{};
    wc.lpfnWndProc = &LeicaDistoBridge::WndProc;
    wc.hInstance = GetModuleHandleW(nullptr);
    wc.lpszClassName = L"DistoCadBleBridgeWnd";
    RegisterClassW(&wc);
    hwnd_ = CreateWindowExW(0, wc.lpszClassName, L"", 0, 0, 0, 0, 0,
                            HWND_MESSAGE, nullptr, wc.hInstance, this);
  }

  ~LeicaDistoBridge() {
    alive_ = false;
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

  void EmitBleDbg(const std::string& msg) noexcept {
    flutter::EncodableMap ev;
    ev[flutter::EncodableValue("type")] = flutter::EncodableValue("bleDbg");
    ev[flutter::EncodableValue("message")] = flutter::EncodableValue(msg);
    PostEvent(flutter::EncodableValue(ev));
  }

  void EmitError(int code, const std::string& msg) noexcept {
    flutter::EncodableMap ev;
    ev[flutter::EncodableValue("type")] = flutter::EncodableValue("error");
    ev[flutter::EncodableValue("code")] = flutter::EncodableValue(code);
    ev[flutter::EncodableValue("message")] = flutter::EncodableValue(msg);
    PostEvent(flutter::EncodableValue(ev));
  }

  bool StartScan(bool show_all, std::string& out_error) {
    StopScan();
    {
      std::lock_guard<std::mutex> lock(mutex_);
      discovered_.clear();
    }
    try {
      watcher_ = BluetoothLEAdvertisementWatcher();
      watcher_.ScanningMode(BluetoothLEScanningMode::Active);
      auto self = shared_from_this();
      watcher_.Received([self, show_all](const auto&, const BluetoothLEAdvertisementReceivedEventArgs& args) {
        if (!self->alive_) return;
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
            std::lock_guard<std::mutex> lock(self->mutex_);
            if (self->discovered_.count(mac)) return;
            self->discovered_[mac] = addr;
          }
          flutter::EncodableMap ev;
          ev[flutter::EncodableValue("type")] = flutter::EncodableValue("deviceFound");
          ev[flutter::EncodableValue("id")] = flutter::EncodableValue(mac);
          ev[flutter::EncodableValue("name")] = flutter::EncodableValue(display_name);
          ev[flutter::EncodableValue("address")] = flutter::EncodableValue(mac);
          ev[flutter::EncodableValue("rssi")] =
              flutter::EncodableValue(static_cast<int>(args.RawSignalStrengthInDBm()));
          self->PostEvent(flutter::EncodableValue(ev));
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

  void ConnectAsync(
      const std::string& mac,
      std::shared_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
    StopScan();
    user_disconnected_ = false;
    last_mac_ = mac;

    uint64_t addr = 0;
    {
      std::lock_guard<std::mutex> lock(mutex_);
      auto it = discovered_.find(mac);
      if (it == discovered_.end()) {
        const std::string err = "Appareil BLE introuvable: " + mac;
        EmitError(-2, err);
        result->Error("BLE_CONNECT_ERROR", err);
        return;
      }
      addr = it->second;
    }

    auto self = shared_from_this();
    std::thread([self, addr, mac, result]() {
      SafeInitMta();
      std::string err;
      bool ok = self->ConnectOnMtaThread(addr, mac, err);
      self->PostUiTask([result, ok, err]() {
        if (ok) {
          result->Success(flutter::EncodableValue(true));
        } else {
          result->Error("BLE_CONNECT_ERROR", err);
        }
      });
    }).detach();
  }

  void Disconnect() noexcept {
    try {
      user_disconnected_ = true;
      is_tracking_ = false;
      laser_on_ = false;
      is_yeti_ = false;
      StopScan();
      {
        std::lock_guard<std::mutex> lock(gatt_mutex_);
        for (auto& sub : subscriptions_) {
          try {
            if (sub.ch && sub.has_token) {
              sub.ch.ValueChanged(sub.token);
            }
          } catch (...) {
          }
        }
        subscriptions_.clear();
        if (device_ && has_conn_token_) {
          try {
            device_.ConnectionStatusChanged(conn_token_);
          } catch (...) {
          }
          has_conn_token_ = false;
        }
        ds_dist_char_ = nullptr;
        ds_cmd_char_ = nullptr;
        imu_basic_char_ = nullptr;
        imu_p2p_char_ = nullptr;
        imu_quat_char_ = nullptr;
        distocom_rx_char_ = nullptr;
        distocom_tx_char_ = nullptr;
        distocom_ev_char_ = nullptr;
        if (device_) {
          device_.Close();
          device_ = nullptr;
        }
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

  void WriteDsCommandAsync(
      uint8_t cmd,
      std::shared_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
    auto self = shared_from_this();
    std::thread([self, cmd, result]() {
      SafeInitMta();
      bool ok = self->WriteDsCommandSync(cmd);
      self->PostUiTask([result, ok]() {
        result->Success(flutter::EncodableValue(ok));
      });
    }).detach();
  }

  void WriteDistocomAsync(
      const std::string& cmd,
      std::shared_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
    auto self = shared_from_this();
    std::thread([self, cmd, result]() {
      SafeInitMta();
      bool ok = self->WriteDistocomSync(cmd);
      self->PostUiTask([result, ok]() {
        result->Success(flutter::EncodableValue(ok));
      });
    }).detach();
  }

  void TriggerMeasureAsync(std::shared_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
    laser_on_ = true;
    if (is_yeti_) {
      // Official commands.json: Yeti (X3/X4) ALWAYS uses DistanceDC = raiseEvent 10 via IMU_DISTOCOM_RECEIVE (3AB10120).
      // Sending legacy 'g' on DS_COMMAND (3AB10109) on X4 causes Error 245.
      WriteDistocomAsync("raiseEvent 10\r\n", std::move(result));
    } else {
      WriteDsCommandAsync(static_cast<uint8_t>('g'), std::move(result));
    }
  }

  void RefreshTiltAsync(std::shared_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
    auto self = shared_from_this();
    std::thread([self, result]() {
      SafeInitMta();
      bool updated = false;
      try {
        GattCharacteristic qch{nullptr}, pch{nullptr};
        {
          std::lock_guard<std::mutex> lock(self->gatt_mutex_);
          qch = self->imu_quat_char_;
          pch = self->imu_p2p_char_;
        }
        if (qch && (qch.CharacteristicProperties() & GattCharacteristicProperties::Read) !=
                       GattCharacteristicProperties::None) {
          auto res = qch.ReadValueAsync(BluetoothCacheMode::Uncached).get();
          if (res.Status() == GattCommunicationStatus::Success && res.Value().Length() >= 16) {
            auto r = DataReader::FromBuffer(res.Value());
            std::vector<uint8_t> buf(r.UnconsumedBufferLength());
            r.ReadBytes(buf);
            double roll_deg = 0.0, pitch_deg = 0.0, hz_deg = 0.0, elev_deg = 0.0;
            if (DecodeQuaternionLeicaYUp(buf, roll_deg, pitch_deg, hz_deg, elev_deg)) {
              self->SetTilt(roll_deg, pitch_deg, "quaternion");
              if (!self->dst360_attached_.load()) {
                std::lock_guard<std::mutex> lock(self->tel_mutex_);
                self->last_hz_deg_ = hz_deg;
                self->last_v_deg_ = 90.0 - elev_deg;
                self->has_quat_yaw_ = true;
              }
              updated = true;
            }
          }
        }
        if (pch && (pch.CharacteristicProperties() & GattCharacteristicProperties::Read) !=
                       GattCharacteristicProperties::None) {
          auto res = pch.ReadValueAsync(BluetoothCacheMode::Uncached).get();
          if (res.Status() == GattCommunicationStatus::Success && res.Value().Length() >= 10) {
            auto r = DataReader::FromBuffer(res.Value());
            std::vector<uint8_t> buf(r.UnconsumedBufferLength());
            r.ReadBytes(buf);
            int16_t incl_status = 0;
            std::memcpy(&incl_status, buf.data() + 8, 2);
            std::lock_guard<std::mutex> lock(self->tel_mutex_);
            self->inclination_status_ = static_cast<int>(incl_status);
          }
        }
        if (updated) {
          self->EmitTelemetry();
        }
      } catch (...) {
      }
      self->PostUiTask([result, updated]() {
        result->Success(flutter::EncodableValue(updated));
      });
    }).detach();
  }

  void StartP2PAsync(std::shared_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
    // Official commands.json: StartMeasurePlan = raiseEvent 100
    WriteDistocomAsync("raiseEvent 100\r\n", std::move(result));
  }

  void StartSmartRoomAsync(std::shared_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
    // Official commands.json: StartSmartRoom = raiseEvent 200
    WriteDistocomAsync("raiseEvent 200\r\n", std::move(result));
  }

  void StartBaseModeAsync(std::shared_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
    // Official commands.json: StartBaseMode = raiseEvent 300
    WriteDistocomAsync("raiseEvent 300\r\n", std::move(result));
  }

  void StartTrackingAsync(std::shared_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
    laser_on_ = true;
    is_tracking_ = true;
    EmitTelemetry();
    // Official commands.json: StartTracking = 't' on DS_COMMAND (3AB10109)
    WriteDsCommandAsync(static_cast<uint8_t>('t'), std::move(result));
  }

  void StopTrackingAsync(std::shared_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
    is_tracking_ = false;
    EmitTelemetry();
    // Official commands.json: StopTracking = 's' on DS_COMMAND (3AB10109)
    WriteDsCommandAsync(static_cast<uint8_t>('s'), std::move(result));
  }

  void ClearDeviceAsync(std::shared_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
    is_tracking_ = false;
    laser_on_ = false;
    EmitTelemetry();
    // Official commands.json: ble Clear = 'p' on DS_COMMAND (3AB10109)
    WriteDsCommandAsync(static_cast<uint8_t>('p'), std::move(result));
  }

 private:
  bool WriteDsCommandSync(uint8_t cmd) noexcept {
    try {
      GattCharacteristic ch{nullptr};
      {
        std::lock_guard<std::mutex> lock(gatt_mutex_);
        ch = ds_cmd_char_;
      }
      if (!ch) return false;
      DataWriter writer;
      writer.WriteByte(cmd);
      auto status = ch.WriteValueAsync(writer.DetachBuffer()).get();
      EmitBleDbg(std::string("DS_COMMAND ('") + static_cast<char>(cmd) + "') -> " + GattStatusToString(status));
      return status == GattCommunicationStatus::Success;
    } catch (const winrt::hresult_error& e) {
      EmitError(static_cast<int>(e.code()), "Erreur DS_COMMAND: " + WideToUtf8(e.message()));
      return false;
    } catch (...) {
      return false;
    }
  }

  bool WriteDistocomSync(const std::string& cmd) noexcept {
    try {
      GattCharacteristic ch{nullptr};
      {
        std::lock_guard<std::mutex> lock(gatt_mutex_);
        ch = distocom_rx_char_;
      }
      if (!ch) return false;
      DataWriter writer;
      for (unsigned char c : cmd) {
        writer.WriteByte(c);
      }
      auto status = ch.WriteValueAsync(writer.DetachBuffer()).get();
      std::string clean = cmd;
      while (!clean.empty() && (clean.back() == '\r' || clean.back() == '\n')) clean.pop_back();
      EmitBleDbg("DISTOCOM [" + clean + "] -> " + GattStatusToString(status));
      return status == GattCommunicationStatus::Success;
    } catch (const winrt::hresult_error& e) {
      EmitError(static_cast<int>(e.code()), "Erreur DISTOCOM: " + WideToUtf8(e.message()));
      return false;
    } catch (...) {
      return false;
    }
  }

  void HandleDistocomText(const std::string& source, const std::string& text) noexcept {
    EmitBleDbg(source + ": " + text);
    if (source == "DISTOCOM_TX" && fta_probe_pending_.exchange(false)) {
      const bool is_err = text.empty() ||
                          text.find("@E") != std::string::npos ||
                          text.find("Err") != std::string::npos;
      bool has_digit = false;
      for (unsigned char c : text) {
        if (c >= '0' && c <= '9') {
          has_digit = true;
          break;
        }
      }
      if (!is_err && has_digit) {
        dst360_attached_ = true;
        EmitBleDbg("DST 360 détecté (FTA=" + text + ") -> activation Mode P2P (raiseEvent 100)");
        auto self = shared_from_this();
        std::thread([self]() {
          SafeInitMta();
          self->WriteDistocomSync("raiseEvent 100\r\n");
        }).detach();
      } else {
        dst360_attached_ = false;
        EmitBleDbg("DST 360 non détecté (réponse FTA négative) -> Mode DISTO X4 seul actif.");
      }
      EmitTelemetry();
    }
    if (text.find("243") != std::string::npos) {
      EmitError(
          243,
          "Erreur 243 Leica : Mode de mesure incompatible (Distance simple demandée hors mode). "
          "Laissez le DISTO X4 en mode P2P (raiseEvent 100) avec le DST 360, ou déclenchez la mesure sur le bouton du DISTO.");
    }
    if (text.find("245") != std::string::npos) {
      EmitError(
          245,
          "Erreur 245 Leica : Conflit d'état P2P/DST 360 ou commande invalide. "
          "Vérifiez que le DISTO X4 est posé sur le DST 360, nivelé, puis cliquez sur Clear et relancez le mode P2P.");
    }
  }

  bool SubscribeCharacteristic(
      const GattCharacteristic& ch,
      const std::string& label,
      std::function<void(const std::vector<uint8_t>&)> handler) noexcept {
    if (!ch) return false;
    try {
      const auto props = ch.CharacteristicProperties();
      const bool supports_indicate =
          (props & GattCharacteristicProperties::Indicate) != GattCharacteristicProperties::None;
      const bool supports_notify =
          (props & GattCharacteristicProperties::Notify) != GattCharacteristicProperties::None;

      if (!supports_indicate && !supports_notify) {
        EmitBleDbg("Skip " + label + " (props=" + DescribeProperties(props) + " : ni Indicate ni Notify)");
        return false;
      }

      const auto cccd_val = supports_indicate
          ? GattClientCharacteristicConfigurationDescriptorValue::Indicate
          : GattClientCharacteristicConfigurationDescriptorValue::Notify;
      const std::string mode_str = supports_indicate ? "Indicate" : "Notify";

      auto self = shared_from_this();
      const winrt::guid uuid = ch.Uuid();
      winrt::event_token tok = ch.ValueChanged(
          [self, uuid, handler](const GattCharacteristic&, const GattValueChangedEventArgs& args) {
            if (!self->alive_) return;
            try {
              auto r = DataReader::FromBuffer(args.CharacteristicValue());
              uint32_t len = r.UnconsumedBufferLength();
              std::vector<uint8_t> buf(len);
              if (len > 0) {
                r.ReadBytes(buf);
              }
              self->EmitBleDbg("[BLE_RAW] Char=" + GuidToString(uuid) +
                               " Len=" + std::to_string(len) +
                               " Hex=" + FormatHex(buf));
              handler(buf);
            } catch (...) {
            }
          });

      auto st = ch.WriteClientCharacteristicConfigurationDescriptorAsync(cccd_val).get();
      EmitBleDbg(mode_str + " " + label + " (props=" + DescribeProperties(props) + ") -> " +
                 GattStatusToString(st));
      if (st == GattCommunicationStatus::Success) {
        std::lock_guard<std::mutex> lock(gatt_mutex_);
        subscriptions_.push_back(SubscribedChar{ch, tok, true});
        std::this_thread::sleep_for(std::chrono::milliseconds(120));
        return true;
      } else {
        ch.ValueChanged(tok);
        return false;
      }
    } catch (const winrt::hresult_error& e) {
      EmitBleDbg("Subscribe " + label + " exception: " + WideToUtf8(e.message()));
      return false;
    } catch (...) {
      return false;
    }
  }

  bool ConnectOnMtaThread(uint64_t addr, const std::string& mac, std::string& out_error) {
    try {
      EmitBleDbg("SDK Init -> Connexion BLE vers " + mac + "...");
      auto dev = BluetoothLEDevice::FromBluetoothAddressAsync(addr).get();
      if (!dev) {
        out_error = "Impossible d'ouvrir l'appareil BLE: " + mac;
        EmitError(-3, out_error);
        return false;
      }

      auto self = shared_from_this();
      auto conn_tok = dev.ConnectionStatusChanged([self](const BluetoothLEDevice& d, const auto&) {
        if (!self->alive_) return;
        try {
          bool conn = d.ConnectionStatus() == BluetoothConnectionStatus::Connected;
          flutter::EncodableMap ev;
          ev[flutter::EncodableValue("type")] = flutter::EncodableValue("status");
          ev[flutter::EncodableValue("connected")] = flutter::EncodableValue(conn);
          ev[flutter::EncodableValue("state")] = flutter::EncodableValue(
              conn ? "connected" : (self->user_disconnected_ ? "disconnected" : "reconnecting"));
          ev[flutter::EncodableValue("deviceName")] = flutter::EncodableValue(WideToUtf8(d.Name()));
          ev[flutter::EncodableValue("batteryPercent")] = flutter::EncodableValue(self->battery_percent_.load());
          ev[flutter::EncodableValue("dst360Attached")] = flutter::EncodableValue(self->dst360_attached_.load());
          self->PostEvent(flutter::EncodableValue(ev));
        } catch (...) {
        }
      });
      {
        std::lock_guard<std::mutex> lock(gatt_mutex_);
        conn_token_ = conn_tok;
        has_conn_token_ = true;
      }

      EmitBleDbg("Découverte GATT (BluetoothCacheMode::Uncached)...");
      auto services_res = dev.GetGattServicesAsync(BluetoothCacheMode::Uncached).get();
      if (services_res.Status() != GattCommunicationStatus::Success) {
        out_error = "Découverte GATT échouée (Statut: " + GattStatusToString(services_res.Status()) + ")";
        EmitBleDbg(out_error);
        EmitError(-4, out_error);
        dev.Close();
        return false;
      }

      GattCharacteristic ds_cmd{nullptr}, ds_dist{nullptr}, ds_incl{nullptr}, ds_dir{nullptr}, ds_resp{nullptr};
      GattCharacteristic imu_basic{nullptr}, imu_p2p{nullptr}, imu_quat{nullptr}, imu_acc_rot{nullptr}, imu_mag{nullptr};
      GattCharacteristic distocom_rx{nullptr}, distocom_tx{nullptr}, distocom_ev{nullptr};
      GattCharacteristic bat_ch{nullptr};

      for (const auto& svc : services_res.Services()) {
        const auto svc_uuid = svc.Uuid();
        EmitBleDbg("Service trouvé : " + GuidToString(svc_uuid));
        auto chars_res = svc.GetCharacteristicsAsync(BluetoothCacheMode::Uncached).get();
        if (chars_res.Status() != GattCommunicationStatus::Success) {
          EmitBleDbg("  GetCharacteristicsAsync statut: " + GattStatusToString(chars_res.Status()));
          continue;
        }
        for (const auto& ch : chars_res.Characteristics()) {
          const auto cu = ch.Uuid();
          EmitBleDbg("  Caractéristique : " + GuidToString(cu) +
                     " [" + DescribeProperties(ch.CharacteristicProperties()) + "]");
          if (cu == kDsCommandUuid) ds_cmd = ch;
          else if (cu == kDsDistanceUuid) ds_dist = ch;
          else if (cu == kDsInclinationUuid) ds_incl = ch;
          else if (cu == kDsDirectionUuid) ds_dir = ch;
          else if (cu == kDsResponseUuid) ds_resp = ch;
          else if (cu == kImuBasicMeasurementsUuid) imu_basic = ch;
          else if (cu == kImuP2PUuid) imu_p2p = ch;
          else if (cu == kImuQuaternionUuid) imu_quat = ch;
          else if (cu == kImuAccRotUuid) imu_acc_rot = ch;
          else if (cu == kImuMagUuid) imu_mag = ch;
          else if (cu == kImuDistocomReceiveUuid) distocom_rx = ch;
          else if (cu == kImuDistocomTransmitUuid) distocom_tx = ch;
          else if (cu == kImuDistocomEventUuid) distocom_ev = ch;
          else if (cu == kBatteryLevelUuid) bat_ch = ch;
        }
      }

      if (!imu_basic && !imu_p2p && !ds_dist && !ds_cmd) {
        out_error = "Aucune caractéristique Leica DISTO trouvée parmi " +
                    std::to_string(services_res.Services().Size()) + " services.";
        EmitError(-4, out_error);
        dev.Close();
        return false;
      }

      is_yeti_ = (imu_basic != nullptr || imu_p2p != nullptr || distocom_rx != nullptr);
      dst360_attached_ = false;
      fta_probe_pending_ = false;

      // Read Battery Level if available
      if (bat_ch) {
        try {
          auto read_res = bat_ch.ReadValueAsync(BluetoothCacheMode::Uncached).get();
          if (read_res.Status() == GattCommunicationStatus::Success && read_res.Value().Length() > 0) {
            auto r = DataReader::FromBuffer(read_res.Value());
            battery_percent_ = static_cast<int>(r.ReadByte());
          }
        } catch (...) {
        }
      }

      // Subscribe checking Indicate vs Notify on each characteristic, retaining GattCharacteristic + event_token
      if (distocom_tx) {
        SubscribeCharacteristic(distocom_tx, "IMU_DISTOCOM_TRANSMIT (3AB10121)",
            [self](const std::vector<uint8_t>& buf) {
              std::string txt(buf.begin(), buf.end());
              self->HandleDistocomText("DISTOCOM_TX", txt);
            });
      }

      if (distocom_ev) {
        SubscribeCharacteristic(distocom_ev, "IMU_DISTOCOM_EVENT (3AB10122)",
            [self](const std::vector<uint8_t>& buf) {
              std::string txt(buf.begin(), buf.end());
              self->HandleDistocomText("DISTOCOM_EVENT", txt);
            });
      }

      if (ds_resp) {
        SubscribeCharacteristic(ds_resp, "DS_RESPONSE (3AB1010A)",
            [self](const std::vector<uint8_t>& buf) {
              std::string txt(buf.begin(), buf.end());
              self->HandleDistocomText("DS_RESPONSE", txt);
            });
      }

      if (imu_basic) {
        SubscribeCharacteristic(imu_basic, "IMU_BASIC_MEASUREMENTS (3AB1010D)",
            [self](const std::vector<uint8_t>& buf) {
              // Exact layout from ReceivedYetiDataPacket$YetiBasicMeasurements (Little-Endian):
              // [0..4]   float distance
              // [4..8]   float inclination
              // [8..12]  float direction
              // [12..14] int16 distanceUnit
              // [14..16] int16 inclinationUnit
              // [16..18] int16 directionUnit
              // [18..20] int16 timestampAndFlags
              if (buf.size() < 12) return;
              float dist_m = -9999.0f, incl_rad = 0.0f, dir_rad = 0.0f;
              int16_t dist_unit = 0, incl_unit = 0, dir_unit = 0, flags = 0;
              std::memcpy(&dist_m, buf.data(), 4);
              std::memcpy(&incl_rad, buf.data() + 4, 4);
              std::memcpy(&dir_rad, buf.data() + 8, 4);
              if (buf.size() >= 14) std::memcpy(&dist_unit, buf.data() + 12, 2);
              if (buf.size() >= 16) std::memcpy(&incl_unit, buf.data() + 14, 2);
              if (buf.size() >= 18) std::memcpy(&dir_unit, buf.data() + 16, 2);
              if (buf.size() >= 20) std::memcpy(&flags, buf.data() + 18, 2);

              constexpr double kRadToDeg = 180.0 / 3.14159265358979323846;
              const bool valid_dist = std::isfinite(dist_m) && dist_m > 0.0f && dist_m < 1000.0f;
              const bool valid_incl = std::isfinite(incl_rad) && std::abs(incl_rad) < 1000.0f;
              const bool valid_dir = std::isfinite(dir_rad) &&
                                     std::abs(dir_rad) < 1000.0f &&
                                     std::abs(dir_rad) > 1e-4f;
              const double incl_deg = valid_incl
                  ? (incl_unit == 0 ? static_cast<double>(incl_rad) * kRadToDeg
                                    : static_cast<double>(incl_rad))
                  : 0.0;
              // IMU_BASIC inclination is elevation relative to horizontal (0° = flat,
              // +90° = straight up, -90° = straight down), whereas DistoCAD Pro and
              // IMU_P2P use zenithal angle V (90° = horizontal, 0° = up, 180° = down).
              const double zenith_v_deg = 90.0 - incl_deg;
              const double dir_deg = valid_dir
                  ? (dir_unit == 0 ? static_cast<double>(dir_rad) * kRadToDeg
                                   : static_cast<double>(dir_rad))
                  : 0.0;
              {
                std::lock_guard<std::mutex> lock(self->tel_mutex_);
                if (valid_dist) {
                  self->last_dist_m_ = static_cast<double>(dist_m);
                }
                if (valid_incl && !self->has_quat_yaw_) {
                  self->last_v_deg_ = zenith_v_deg;
                }
                if (valid_dir) {
                  self->last_hz_deg_ = dir_deg;
                }
              }
              self->EmitBleDbg("IMU_BASIC: Di=" + std::to_string(dist_m) +
                               "m (unit=" + std::to_string(dist_unit) +
                               ") incl=" + std::to_string(incl_rad) +
                               " dir=" + std::to_string(dir_rad) +
                               " flags=" + std::to_string(flags));

              // The X4 alone sends no continuous tilt: the inclination belongs
              // to the last measurement. Used only as a labelled fallback and
              // never over the DST 360 quaternion level.
              bool allow_fallback = true;
              {
                std::lock_guard<std::mutex> lock(self->tel_mutex_);
                allow_fallback =
                    !self->has_tilt_ || self->tilt_source_ != "quaternion";
              }
              if (allow_fallback && valid_incl && valid_dist) {
                self->SetTilt(0.0, NormalizeTiltAxisDeg(incl_deg), "inclination");
              }
              self->EmitTelemetry();

              if (valid_dist) {
                double hz = 0.0, v = 90.0, d = 0.0;
                {
                  std::lock_guard<std::mutex> lock(self->tel_mutex_);
                  hz = self->last_hz_deg_;
                  v = self->last_v_deg_;
                  d = self->last_dist_m_;
                }
                flutter::EncodableMap ev;
                ev[flutter::EncodableValue("type")] = flutter::EncodableValue("measurement");
                ev[flutter::EncodableValue("hzDeg")] = flutter::EncodableValue(hz);
                ev[flutter::EncodableValue("vDeg")] = flutter::EncodableValue(v);
                ev[flutter::EncodableValue("slopeDistM")] = flutter::EncodableValue(d);
                ev[flutter::EncodableValue("fromDeviceButton")] = flutter::EncodableValue(true);
                self->PostEvent(flutter::EncodableValue(ev));
              }
            });
      }

      if (imu_p2p) {
        SubscribeCharacteristic(imu_p2p, "IMU_P2P (3AB1010F)",
            [self](const std::vector<uint8_t>& buf) {
              // Exact layout from ReceivedYetiDataPacket$YetiP2P (Little-Endian):
              // [0..4]  float hzAngle (rad)
              // [4..8]  float veAngle (rad)
              // [8..10] int16 inclinationStatus
              // [10..12] int16 timestampAndFlags
              if (buf.size() < 8) return;
              float hz_rad = 0.0f, ve_rad = 0.0f;
              int16_t incl_status = 0, flags = 0;
              std::memcpy(&hz_rad, buf.data(), 4);
              std::memcpy(&ve_rad, buf.data() + 4, 4);
              if (buf.size() >= 10) std::memcpy(&incl_status, buf.data() + 8, 2);
              if (buf.size() >= 12) std::memcpy(&flags, buf.data() + 10, 2);

              constexpr double kRadToDeg = 180.0 / 3.14159265358979323846;
              if (std::isfinite(hz_rad) && std::isfinite(ve_rad)) {
                std::lock_guard<std::mutex> lock(self->tel_mutex_);
                self->last_hz_deg_ = static_cast<double>(hz_rad) * kRadToDeg;
                self->last_v_deg_ = static_cast<double>(ve_rad) * kRadToDeg;
                self->inclination_status_ = static_cast<int>(incl_status);
              }
              if (std::isfinite(hz_rad) && std::abs(hz_rad) > 1e-4f) {
                self->dst360_attached_ = true;
              }
              self->EmitBleDbg("IMU_P2P: Hz=" + std::to_string(self->last_hz_deg_) +
                               "° V=" + std::to_string(self->last_v_deg_) +
                               "° InclStatus=" + std::to_string(incl_status) +
                               " flags=" + std::to_string(flags));
              self->EmitTelemetry();
            });
      }

      if (imu_quat) {
        SubscribeCharacteristic(imu_quat, "IMU_QUATERNION (3AB10110)",
            [self](const std::vector<uint8_t>& buf) {
              double roll_deg = 0.0, pitch_deg = 0.0, hz_deg = 0.0, elev_deg = 0.0;
              if (!DecodeQuaternionLeicaYUp(buf, roll_deg, pitch_deg, hz_deg, elev_deg)) return;
              self->SetTilt(roll_deg, pitch_deg, "quaternion");
              if (!self->dst360_attached_.load()) {
                std::lock_guard<std::mutex> lock(self->tel_mutex_);
                self->last_hz_deg_ = hz_deg;
                self->last_v_deg_ = 90.0 - elev_deg;
                self->has_quat_yaw_ = true;
              }
              self->EmitBleDbg("IMU_QUATERNION: Hz=" + std::to_string(hz_deg) +
                               "° Elev=" + std::to_string(elev_deg) +
                               "° X=" + std::to_string(roll_deg) +
                               "° Y=" + std::to_string(pitch_deg) + "°");
              self->EmitTelemetry();
            });
      }

      if (imu_acc_rot) {
        SubscribeCharacteristic(imu_acc_rot, "IMU_ACC_ROT (3AB10111)",
            [self](const std::vector<uint8_t>& buf) {
              // YetiAccelerationAndRotation (Little-Endian, 20 bytes):
              // [0..4] float rotationSensitivity, [4..12] accX/Y/Z/Sens,
              // [12..14] rotX, [14..16] rotY, [16..18] rotZ, [18..20] flags
              if (buf.size() < 18) return;
              float rot_sens = 0.0f;
              int16_t acc_x = 0, acc_y = 0, acc_z = 0;
              int16_t rot_x = 0, rot_y = 0, rot_z = 0;
              std::memcpy(&rot_sens, buf.data(), 4);
              std::memcpy(&acc_x, buf.data() + 4, 2);
              std::memcpy(&acc_y, buf.data() + 6, 2);
              std::memcpy(&acc_z, buf.data() + 8, 2);
              std::memcpy(&rot_x, buf.data() + 12, 2);
              std::memcpy(&rot_y, buf.data() + 14, 2);
              std::memcpy(&rot_z, buf.data() + 16, 2);
              if (!std::isfinite(rot_sens) || rot_sens <= 0.0f) return;

              const auto now = std::chrono::steady_clock::now();
              double dt = 0.0;
              bool should_emit = false;
              bool first_log = false;
              {
                std::lock_guard<std::mutex> lock(self->tel_mutex_);
                if (!self->has_acc_rot_time_) {
                  first_log = true;
                } else {
                  dt = std::chrono::duration<double>(now - self->acc_rot_at_).count();
                }
                self->acc_rot_at_ = now;
                self->has_acc_rot_time_ = true;
                const double ax = static_cast<double>(acc_x);
                const double ay = static_cast<double>(acc_y);
                const double az = static_cast<double>(acc_z);
                const double norm = std::sqrt(ax * ax + ay * ay + az * az);
                if (dt > 0.0 && dt < 0.5 && !self->dst360_attached_.load() && !self->has_quat_yaw_ && norm > 100.0) {
                  // Project 3D gyro vector onto normalized gravity vector => true world vertical yaw rate!
                  const double scale_g = (rot_sens > 1.0f)
                      ? (1.0 / static_cast<double>(rot_sens))
                      : (rot_sens < 0.01f
                             ? static_cast<double>(rot_sens) * 180.0 / 3.14159265358979323846
                             : static_cast<double>(rot_sens));
                  const double gx = static_cast<double>(rot_x) * scale_g;
                  const double gy = static_cast<double>(rot_y) * scale_g;
                  const double gz = static_cast<double>(rot_z) * scale_g;
                  const double yaw_rate_deg_s = (gx * ax + gy * ay + gz * az) / norm;
                  if (std::abs(yaw_rate_deg_s) > 1.5) {
                    self->imu_yaw_deg_ = std::fmod(self->imu_yaw_deg_ - yaw_rate_deg_s * dt, 360.0);
                    if (self->imu_yaw_deg_ < 0.0) self->imu_yaw_deg_ += 360.0;
                    self->last_hz_deg_ = self->imu_yaw_deg_;
                    should_emit = true;
                  }
                }
                // Live tilt fallback from accelerometer if no quaternion is streaming
                if ((!self->has_tilt_ || self->tilt_source_ == "inclination") && norm > 100.0) {
                  const double pitch_deg = std::atan2(ay, std::sqrt(ax * ax + az * az)) * 180.0 / 3.14159265358979323846;
                  self->last_v_deg_ = 90.0 - pitch_deg;
                }
              }
              if (first_log) {
                self->EmitBleDbg("IMU_ACC_ROT actif: rotSens=" + std::to_string(rot_sens) +
                                 " rot=(" + std::to_string(rot_x) + "," + std::to_string(rot_y) + "," + std::to_string(rot_z) + ")" +
                                 " acc=(" + std::to_string(acc_x) + "," + std::to_string(acc_y) + "," + std::to_string(acc_z) + ")");
              }
              if (should_emit) {
                self->EmitTelemetry();
              }
            });
      }

      if (imu_mag) {
        SubscribeCharacteristic(imu_mag, "IMU_MAGNETOMETER (3AB10112)",
            [self](const std::vector<uint8_t>& buf) {
              if (buf.size() < 12) return;
              float mx = 0.0f, my = 0.0f, mz = 0.0f;
              std::memcpy(&mx, buf.data(), 4);
              std::memcpy(&my, buf.data() + 4, 4);
              std::memcpy(&mz, buf.data() + 8, 4);
              if (!std::isfinite(mx) || !std::isfinite(my) ||
                  (std::abs(mx) < 1e-4f && std::abs(my) < 1e-4f)) return;
              if (!self->dst360_attached_.load()) {
                double heading = std::atan2(static_cast<double>(my), static_cast<double>(mx)) *
                                 180.0 / 3.14159265358979323846;
                if (heading < 0.0) heading += 360.0;
                bool updated = false;
                {
                  std::lock_guard<std::mutex> lock(self->tel_mutex_);
                  if (!self->has_quat_yaw_ && !self->has_acc_rot_time_) {
                    self->last_hz_deg_ = heading;
                    updated = true;
                  }
                }
                if (updated) self->EmitTelemetry();
              }
            });
      }

      if (ds_dist) {
        SubscribeCharacteristic(ds_dist, "DS_DISTANCE (3AB10101)",
            [self](const std::vector<uint8_t>& buf) {
              if (buf.size() < 4) return;
              float dist_m = 0.0f;
              std::memcpy(&dist_m, buf.data(), 4);
              if (!std::isfinite(dist_m) || dist_m <= 0.0f || dist_m > 1000.0f) return;
              {
                std::lock_guard<std::mutex> lock(self->tel_mutex_);
                self->last_dist_m_ = static_cast<double>(dist_m);
              }
              self->EmitTelemetry();
              {
                flutter::EncodableMap ev;
                ev[flutter::EncodableValue("type")] = flutter::EncodableValue("measurement");
                ev[flutter::EncodableValue("hzDeg")] = flutter::EncodableValue(self->last_hz_deg_);
                ev[flutter::EncodableValue("vDeg")] = flutter::EncodableValue(self->last_v_deg_);
                ev[flutter::EncodableValue("slopeDistM")] = flutter::EncodableValue(self->last_dist_m_);
                ev[flutter::EncodableValue("fromDeviceButton")] = flutter::EncodableValue(true);
                self->PostEvent(flutter::EncodableValue(ev));
              }
            });
      }

      if (ds_incl) {
        SubscribeCharacteristic(ds_incl, "DS_INCLINATION (3AB10103)",
            [self](const std::vector<uint8_t>& buf) {
              if (buf.size() < 4) return;
              float v_rad = 0.0f;
              std::memcpy(&v_rad, buf.data(), 4);
              if (std::isfinite(v_rad)) {
                const double v_deg =
                    static_cast<double>(v_rad) * 180.0 / 3.14159265358979323846;
                {
                  std::lock_guard<std::mutex> lock(self->tel_mutex_);
                  self->last_v_deg_ = v_deg;
                }
                // One-axis inclination of the X4 (last measured value).
                self->SetTilt(0.0, NormalizeTiltAxisDeg(v_deg), "inclination");
              }
              self->EmitTelemetry();
            });
      }

      if (ds_dir) {
        SubscribeCharacteristic(ds_dir, "DS_DIRECTION (3AB10105)",
            [self](const std::vector<uint8_t>& buf) {
              if (buf.size() < 4) return;
              float hz_rad = 0.0f;
              std::memcpy(&hz_rad, buf.data(), 4);
              if (std::isfinite(hz_rad)) {
                std::lock_guard<std::mutex> lock(self->tel_mutex_);
                self->last_hz_deg_ = static_cast<double>(hz_rad) * 180.0 / 3.14159265358979323846;
              }
              self->EmitTelemetry();
            });
      }

      {
        std::lock_guard<std::mutex> lock(gatt_mutex_);
        device_ = dev;
        ds_cmd_char_ = ds_cmd;
        ds_dist_char_ = ds_dist;
        imu_basic_char_ = imu_basic;
        imu_p2p_char_ = imu_p2p;
        imu_quat_char_ = imu_quat;
        distocom_rx_char_ = distocom_rx;
        distocom_tx_char_ = distocom_tx;
        distocom_ev_char_ = distocom_ev;
      }

      // Official Leica Quickstart p.22: allow ~1.5s for HID mode transition / notifications ready
      if (is_yeti_ && distocom_rx) {
        EmitBleDbg("Attente stabilisation HID (1.5s)...");
        std::this_thread::sleep_for(std::chrono::milliseconds(1500));
        EmitBleDbg("Vérification présence DST 360 (getSoftwareVersion fta)...");
        fta_probe_pending_ = true;
        WriteDistocomSync("getSoftwareVersion fta\r\n");
      }

      flutter::EncodableMap ev;
      ev[flutter::EncodableValue("type")] = flutter::EncodableValue("status");
      ev[flutter::EncodableValue("connected")] = flutter::EncodableValue(true);
      ev[flutter::EncodableValue("state")] = flutter::EncodableValue("connected");
      ev[flutter::EncodableValue("deviceName")] = flutter::EncodableValue(WideToUtf8(dev.Name()));
      ev[flutter::EncodableValue("batteryPercent")] = flutter::EncodableValue(battery_percent_.load());
      ev[flutter::EncodableValue("dst360Attached")] = flutter::EncodableValue(dst360_attached_.load());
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

  // Normalizes a tilt/inclination angle (deg) around 0.0° at horizontal:
  // handles both 0°-centered elevation and ±90°-centered zenithal/nadir frames.
  static double NormalizeTiltAxisDeg(double angle_deg) noexcept {
    if (!std::isfinite(angle_deg)) return 0.0;
    double a = std::fmod(angle_deg, 360.0);
    if (a > 180.0) a -= 360.0;
    if (a < -180.0) a += 360.0;
    if (a >= 45.0 && a <= 135.0) return a - 90.0;
    if (a <= -45.0 && a >= -135.0) return a + 90.0;
    return a;
  }

  // YetiQuaternion packet (little-endian, from ReceivedYetiDataPacket):
  // [0..4] float qX  [4..8] float qY  [8..12] float qZ  [12..16] float qW
  // [16..18] int16 timestampAndFlags
  // Verified on real Leica DISTO X4 quaternion data:
  // World vertical axis is +Y (Y-up frame); horizontal plane is (X, Z).
  // Laser vector (body +Z) in world frame:
  //   Lx = 2*(x*z + w*y), Ly = 2*(y*z - w*x), Lz = 1 - 2*(x*x + y*y).
  // Horizontal clockwise azimuth Hz = atan2(Lx, Lz) (invariant to 90° roll!).
  // Vertical elevation = asin(-Ly) (~0° on walls, >= +45° when aiming up at ceiling).
  static bool DecodeQuaternionLeicaYUp(const std::vector<uint8_t>& buf,
                                       double& roll_deg,
                                       double& pitch_deg,
                                       double& hz_deg,
                                       double& elev_deg) {
    if (buf.size() < 16) return false;
    float q[4] = {0.0f, 0.0f, 0.0f, 0.0f};
    std::memcpy(q, buf.data(), 16);
    double x = q[0], y = q[1], z = q[2], w = q[3];
    if (!std::isfinite(x) || !std::isfinite(y) || !std::isfinite(z) ||
        !std::isfinite(w)) {
      return false;
    }
    const double norm = std::sqrt(x * x + y * y + z * z + w * w);
    if (norm < 1e-6) return false;
    x /= norm;
    y /= norm;
    z /= norm;
    w /= norm;

    constexpr double kRadToDeg = 180.0 / 3.14159265358979323846;
    roll_deg = NormalizeTiltAxisDeg(
        std::atan2(2.0 * (w * x + y * z), 1.0 - 2.0 * (x * x + y * y)) *
        kRadToDeg);
    double sin_pitch = 2.0 * (w * y - z * x);
    sin_pitch = std::max(-1.0, std::min(1.0, sin_pitch));
    pitch_deg = NormalizeTiltAxisDeg(std::asin(sin_pitch) * kRadToDeg);

    const double lx = 2.0 * (x * z + w * y);
    const double lz = 1.0 - 2.0 * (x * x + y * y);
    hz_deg = std::fmod(std::atan2(lx, lz) * kRadToDeg + 360.0, 360.0);
    // R[1][0] = 2*(x*y + w*z) is the Y-component of local X (the laser axis).
    // acos(|R[1][0]|) is invariant to roll and gives ~4-9 deg on horizontal
    // wall shots and ~89 deg on vertical ceiling shots.
    const double r10 = std::max(-1.0, std::min(1.0, 2.0 * (x * y + w * z)));
    elev_deg = std::acos(std::abs(r10)) * kRadToDeg;
    return true;
  }

  void SetTilt(double tilt_x_deg, double tilt_y_deg,
               const char* source) noexcept {
    if (!std::isfinite(tilt_x_deg) || !std::isfinite(tilt_y_deg)) return;
    try {
      std::lock_guard<std::mutex> lock(tel_mutex_);
      last_tilt_x_ = tilt_x_deg;
      last_tilt_y_ = tilt_y_deg;
      tilt_source_ = source == nullptr ? "none" : source;
      has_tilt_ = true;
      tilt_at_ = std::chrono::steady_clock::now();
    } catch (...) {
    }
  }

  void EmitTelemetry() noexcept {
    try {
      double d, hz, v, tx, ty;
      bool has_tilt;
      int64_t tilt_age_ms;
      std::string tilt_source;
      int incl_status;
      {
        std::lock_guard<std::mutex> lock(tel_mutex_);
        d = last_dist_m_;
        hz = last_hz_deg_;
        v = last_v_deg_;
        tx = last_tilt_x_;
        ty = last_tilt_y_;
        has_tilt = has_tilt_;
        tilt_source = tilt_source_;
        incl_status = inclination_status_;
        tilt_age_ms = has_tilt_
            ? std::chrono::duration_cast<std::chrono::milliseconds>(
                  std::chrono::steady_clock::now() - tilt_at_)
                  .count()
            : -1;
      }
      flutter::EncodableMap ev;
      ev[flutter::EncodableValue("type")] = flutter::EncodableValue("telemetry");
      ev[flutter::EncodableValue("distance")] = flutter::EncodableValue(d);
      ev[flutter::EncodableValue("hz")] = flutter::EncodableValue(hz);
      ev[flutter::EncodableValue("v")] = flutter::EncodableValue(v);
      ev[flutter::EncodableValue("tiltX")] = flutter::EncodableValue(tx);
      ev[flutter::EncodableValue("tiltY")] = flutter::EncodableValue(ty);
      ev[flutter::EncodableValue("tiltValid")] = flutter::EncodableValue(has_tilt);
      ev[flutter::EncodableValue("tiltAgeMs")] = flutter::EncodableValue(tilt_age_ms);
      ev[flutter::EncodableValue("tiltSource")] = flutter::EncodableValue(tilt_source);
      ev[flutter::EncodableValue("inclinationStatus")] = flutter::EncodableValue(incl_status);
      ev[flutter::EncodableValue("batteryPercent")] = flutter::EncodableValue(battery_percent_.load());
      ev[flutter::EncodableValue("laserOn")] = flutter::EncodableValue(laser_on_.load());
      ev[flutter::EncodableValue("isTracking")] = flutter::EncodableValue(is_tracking_.load());
      ev[flutter::EncodableValue("dst360Attached")] = flutter::EncodableValue(dst360_attached_.load());
      ev[flutter::EncodableValue("errorCode")] = flutter::EncodableValue(0);
      PostEvent(flutter::EncodableValue(ev));
    } catch (...) {
    }
  }

  void PostEvent(flutter::EncodableValue val) noexcept {
    if (!alive_) return;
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

  void PostUiTask(std::function<void()> task) noexcept {
    if (!alive_) return;
    try {
      {
        std::lock_guard<std::mutex> lock(mutex_);
        ui_tasks_.push(std::move(task));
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
      std::queue<std::function<void()>> local_tasks;
      {
        std::lock_guard<std::mutex> lock(mutex_);
        std::swap(local_q, queue_);
        std::swap(local_tasks, ui_tasks_);
      }
      while (!local_tasks.empty()) {
        local_tasks.front()();
        local_tasks.pop();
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
  std::atomic<bool> alive_{true};
  std::mutex mutex_;
  std::mutex gatt_mutex_;
  std::mutex tel_mutex_;

  std::unique_ptr<flutter::EventSink<flutter::EncodableValue>> sink_;
  std::queue<flutter::EncodableValue> queue_;
  std::queue<std::function<void()>> ui_tasks_;
  std::unordered_map<std::string, uint64_t> discovered_;

  struct SubscribedChar {
    GattCharacteristic ch{nullptr};
    winrt::event_token token{};
    bool has_token = false;
  };
  std::vector<SubscribedChar> subscriptions_;
  winrt::event_token conn_token_{};
  bool has_conn_token_ = false;

  BluetoothLEAdvertisementWatcher watcher_{nullptr};
  BluetoothLEDevice device_{nullptr};
  GattCharacteristic ds_dist_char_{nullptr};
  GattCharacteristic ds_cmd_char_{nullptr};
  GattCharacteristic imu_basic_char_{nullptr};
  GattCharacteristic imu_p2p_char_{nullptr};
  GattCharacteristic imu_quat_char_{nullptr};
  GattCharacteristic distocom_rx_char_{nullptr};
  GattCharacteristic distocom_tx_char_{nullptr};
  GattCharacteristic distocom_ev_char_{nullptr};

  std::string last_mac_;
  std::atomic<bool> user_disconnected_{false};
  std::atomic<bool> is_yeti_{false};
  double last_dist_m_ = 0.0;
  double last_hz_deg_ = 0.0;
  double last_v_deg_ = 90.0;
  double last_tilt_x_ = 0.0;
  double last_tilt_y_ = 0.0;
  bool has_tilt_ = false;
  bool has_quat_yaw_ = false;
  bool has_acc_rot_time_ = false;
  double imu_yaw_deg_ = 0.0;
  std::chrono::steady_clock::time_point acc_rot_at_{};
  int inclination_status_ = 0;
  std::string tilt_source_ = "none";
  std::chrono::steady_clock::time_point tilt_at_{};
  std::atomic<int> battery_percent_{100};
  std::atomic<bool> laser_on_{false};
  std::atomic<bool> is_tracking_{false};
  std::atomic<bool> dst360_attached_{false};
  std::atomic<bool> fta_probe_pending_{false};
};

std::shared_ptr<LeicaDistoBridge> g_bridge;

}  // namespace

void RegisterLeicaDistoPlugin(flutter::FlutterEngine* engine) {
  g_bridge = std::make_shared<LeicaDistoBridge>();

  auto method_channel = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      engine->messenger(), "distocad/hardware_cmd",
      &flutter::StandardMethodCodec::GetInstance());

  method_channel->SetMethodCallHandler(
      [](const flutter::MethodCall<flutter::EncodableValue>& call,
         std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> raw_result) {
        std::shared_ptr<flutter::MethodResult<flutter::EncodableValue>> result(std::move(raw_result));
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
            g_bridge->ConnectAsync(addr, result);
          } else if (call.method_name() == "disconnect") {
            g_bridge->Disconnect();
            result->Success(flutter::EncodableValue(true));
          } else if (call.method_name() == "triggerSingleMeasurement" ||
                     call.method_name() == "triggerMeasure") {
            g_bridge->TriggerMeasureAsync(result);
          } else if (call.method_name() == "startP2PMode") {
            g_bridge->StartP2PAsync(result);
          } else if (call.method_name() == "startSmartRoomMode") {
            g_bridge->StartSmartRoomAsync(result);
          } else if (call.method_name() == "startBaseMode") {
            g_bridge->StartBaseModeAsync(result);
          } else if (call.method_name() == "startContinuousMeasurement") {
            g_bridge->StartTrackingAsync(result);
          } else if (call.method_name() == "stopContinuousMeasurement") {
            g_bridge->StopTrackingAsync(result);
          } else if (call.method_name() == "clearDevice") {
            g_bridge->ClearDeviceAsync(result);
          } else if (call.method_name() == "refreshTilt") {
            g_bridge->RefreshTiltAsync(result);
          } else if (call.method_name() == "setWakelock") {
            bool enabled = false;
            if (const auto* args = std::get_if<flutter::EncodableMap>(call.arguments())) {
              auto it = args->find(flutter::EncodableValue("enabled"));
              if (it != args->end() && std::holds_alternative<bool>(it->second)) {
                enabled = std::get<bool>(it->second);
              }
            }
            SetThreadExecutionState(enabled
                ? (ES_CONTINUOUS | ES_DISPLAY_REQUIRED | ES_SYSTEM_REQUIRED)
                : ES_CONTINUOUS);
            result->Success(flutter::EncodableValue(true));
          } else if (call.method_name() == "playBeep") {
            MessageBeep(MB_OK);
            result->Success(flutter::EncodableValue(true));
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
