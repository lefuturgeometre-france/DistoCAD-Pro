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

#include <atomic>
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

const winrt::guid kDistoServiceUuid{
    0x3ab10100, 0xf831, 0x4395, {0xb2, 0x9d, 0x57, 0x09, 0x77, 0xd5, 0xbf, 0x94}};
const winrt::guid kDistoAltServiceUuid1{
    0x2f57d720, 0xdc0a, 0x4861, {0xac, 0xc7, 0xc3, 0x12, 0x18, 0x19, 0x25, 0xf5}};
const winrt::guid kDistoAltServiceUuid2{
    0xbb7bb05e, 0x5972, 0x42b5, {0x94, 0xfc, 0x76, 0xea, 0xa7, 0x08, 0x4d, 0x49}};
const winrt::guid kDistoDistUuid{
    0x3ab10101, 0xf831, 0x4395, {0xb2, 0x9d, 0x57, 0x09, 0x77, 0xd5, 0xbf, 0x94}};
const winrt::guid kDistoAngleUuid{
    0x3ab10102, 0xf831, 0x4395, {0xb2, 0x9d, 0x57, 0x09, 0x77, 0xd5, 0xbf, 0x94}};
const winrt::guid kDistoCmdUuid{
    0x3ab10109, 0xf831, 0x4395, {0xb2, 0x9d, 0x57, 0x09, 0x77, 0xd5, 0xbf, 0x94}};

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

  /// Runs all WinRT async .get() calls on a dedicated MTA background thread (never on STA UI thread).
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
      StopScan();
      {
        std::lock_guard<std::mutex> lock(gatt_mutex_);
        dist_char_ = nullptr;
        ang_char_ = nullptr;
        cmd_char_ = nullptr;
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

  void WriteCmdByteAsync(
      uint8_t cmd,
      std::shared_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
    auto self = shared_from_this();
    std::thread([self, cmd, result]() {
      SafeInitMta();
      bool ok = false;
      try {
        GattCharacteristic ch{nullptr};
        {
          std::lock_guard<std::mutex> lock(self->gatt_mutex_);
          ch = self->cmd_char_;
        }
        if (ch) {
          DataWriter writer;
          writer.WriteByte(cmd);
          auto status = ch.WriteValueAsync(writer.DetachBuffer()).get();
          ok = (status == GattCommunicationStatus::Success);
        }
      } catch (const winrt::hresult_error& e) {
        self->EmitError(static_cast<int>(e.code()), "Erreur commande BLE: " + WideToUtf8(e.message()));
      } catch (...) {
        self->EmitError(-1, "Erreur écriture commande BLE.");
      }
      self->PostUiTask([result, ok]() {
        result->Success(flutter::EncodableValue(ok));
      });
    }).detach();
  }

  void SetLaserAsync(bool on, std::shared_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
    laser_on_ = on;
    EmitTelemetry();
    WriteCmdByteAsync(static_cast<uint8_t>(on ? 'o' : 'p'), std::move(result));
  }

  void TriggerMeasureAsync(std::shared_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
    laser_on_ = true;
    WriteCmdByteAsync(static_cast<uint8_t>('g'), std::move(result));
  }

  void StartTrackingAsync(std::shared_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
    laser_on_ = true;
    is_tracking_ = true;
    EmitTelemetry();
    WriteCmdByteAsync(static_cast<uint8_t>('h'), std::move(result));
  }

  void StopTrackingAsync(std::shared_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
    is_tracking_ = false;
    EmitTelemetry();
    WriteCmdByteAsync(static_cast<uint8_t>('p'), std::move(result));
  }

  void ClearDeviceAsync(std::shared_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
    is_tracking_ = false;
    laser_on_ = false;
    EmitTelemetry();
    WriteCmdByteAsync(static_cast<uint8_t>('c'), std::move(result));
  }

 private:
  bool ConnectOnMtaThread(uint64_t addr, const std::string& mac, std::string& out_error) {
    try {
      auto dev = BluetoothLEDevice::FromBluetoothAddressAsync(addr).get();
      if (!dev) {
        out_error = "Impossible d'ouvrir l'appareil BLE: " + mac;
        EmitError(-3, out_error);
        return false;
      }

      auto self = shared_from_this();
      dev.ConnectionStatusChanged([self](const BluetoothLEDevice& d, const auto&) {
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

      EmitBleDbg("Découverte GATT (BluetoothCacheMode::Uncached) sur " + mac + "...");
      auto services_res = dev.GetGattServicesAsync(BluetoothCacheMode::Uncached).get();
      if (services_res.Status() != GattCommunicationStatus::Success) {
        out_error = "Découverte GATT échouée (Statut: " + GattStatusToString(services_res.Status()) + ")";
        EmitBleDbg(out_error);
        EmitError(-4, out_error);
        dev.Close();
        return false;
      }

      GattDeviceService disto_service{nullptr};
      GattCharacteristic cmd_ch{nullptr};
      GattCharacteristic dist_ch{nullptr};
      GattCharacteristic ang_ch{nullptr};

      for (const auto& svc : services_res.Services()) {
        const auto svc_uuid = svc.Uuid();
        EmitBleDbg("Service trouvé : " + GuidToString(svc_uuid));

        auto chars_res = svc.GetCharacteristicsAsync(BluetoothCacheMode::Uncached).get();
        if (chars_res.Status() != GattCommunicationStatus::Success) {
          EmitBleDbg("  GetCharacteristicsAsync statut: " + GattStatusToString(chars_res.Status()));
          continue;
        }
        for (const auto& ch : chars_res.Characteristics()) {
          const auto ch_uuid = ch.Uuid();
          EmitBleDbg("  Caractéristique : " + GuidToString(ch_uuid));
          if (ch_uuid == kDistoCmdUuid) cmd_ch = ch;
          if (ch_uuid == kDistoDistUuid) dist_ch = ch;
          if (ch_uuid == kDistoAngleUuid) ang_ch = ch;
        }
        if (svc_uuid == kDistoServiceUuid ||
            svc_uuid == kDistoAltServiceUuid1 ||
            svc_uuid == kDistoAltServiceUuid2) {
          disto_service = svc;
        }
      }

      if (!disto_service && !dist_ch && !cmd_ch) {
        out_error = "Service GATT Leica DISTO introuvable parmi " +
                    std::to_string(services_res.Services().Size()) + " services.";
        EmitError(-4, out_error);
        dev.Close();
        return false;
      }

      if (dist_ch) {
        dist_ch.ValueChanged([self](const GattCharacteristic&, const GattValueChangedEventArgs& args) {
          if (!self->alive_) return;
          try {
            auto reader = DataReader::FromBuffer(args.CharacteristicValue());
            uint32_t len = reader.UnconsumedBufferLength();
            if (len >= 4) {
              std::vector<uint8_t> buf(len);
              reader.ReadBytes(buf);
              float dist_m = 0.0f;
              std::memcpy(&dist_m, buf.data(), sizeof(float));
              {
                std::lock_guard<std::mutex> lock(self->tel_mutex_);
                self->last_dist_m_ = static_cast<double>(dist_m);
              }
              self->EmitTelemetry();

              if (!self->is_tracking_) {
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
            }
          } catch (...) {
          }
        });
        auto cccd_st = dist_ch.WriteClientCharacteristicConfigurationDescriptorAsync(
            GattClientCharacteristicConfigurationDescriptorValue::Notify).get();
        EmitBleDbg("Notify Distance CCCD: " + GattStatusToString(cccd_st));
      }

      if (ang_ch) {
        ang_ch.ValueChanged([self](const GattCharacteristic&, const GattValueChangedEventArgs& args) {
          if (!self->alive_) return;
          try {
            auto reader = DataReader::FromBuffer(args.CharacteristicValue());
            uint32_t len = reader.UnconsumedBufferLength();
            if (len >= 8) {
              std::vector<uint8_t> buf(len);
              reader.ReadBytes(buf);
              float hz_rad = 0.0f, v_rad = 0.0f;
              std::memcpy(&hz_rad, buf.data(), sizeof(float));
              std::memcpy(&v_rad, buf.data() + 4, sizeof(float));
              {
                std::lock_guard<std::mutex> lock(self->tel_mutex_);
                self->last_hz_deg_ = hz_rad * 180.0 / 3.14159265358979323846;
                self->last_v_deg_ = v_rad * 180.0 / 3.14159265358979323846;
                if (len >= 16) {
                  float tx = 0.0f, ty = 0.0f;
                  std::memcpy(&tx, buf.data() + 8, sizeof(float));
                  std::memcpy(&ty, buf.data() + 12, sizeof(float));
                  self->last_tilt_x_ = tx * 180.0 / 3.14159265358979323846;
                  self->last_tilt_y_ = ty * 180.0 / 3.14159265358979323846;
                }
              }
              self->dst360_attached_ = true;
              self->EmitTelemetry();
            }
          } catch (...) {
          }
        });
        auto cccd_st = ang_ch.WriteClientCharacteristicConfigurationDescriptorAsync(
            GattClientCharacteristicConfigurationDescriptorValue::Notify).get();
        EmitBleDbg("Notify Angle CCCD: " + GattStatusToString(cccd_st));
      }

      {
        std::lock_guard<std::mutex> lock(gatt_mutex_);
        device_ = dev;
        cmd_char_ = cmd_ch;
        dist_char_ = dist_ch;
        ang_char_ = ang_ch;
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

  void EmitTelemetry() noexcept {
    try {
      double d, hz, v, tx, ty;
      {
        std::lock_guard<std::mutex> lock(tel_mutex_);
        d = last_dist_m_;
        hz = last_hz_deg_;
        v = last_v_deg_;
        tx = last_tilt_x_;
        ty = last_tilt_y_;
      }
      flutter::EncodableMap ev;
      ev[flutter::EncodableValue("type")] = flutter::EncodableValue("telemetry");
      ev[flutter::EncodableValue("distance")] = flutter::EncodableValue(d);
      ev[flutter::EncodableValue("hz")] = flutter::EncodableValue(hz);
      ev[flutter::EncodableValue("v")] = flutter::EncodableValue(v);
      ev[flutter::EncodableValue("tiltX")] = flutter::EncodableValue(tx);
      ev[flutter::EncodableValue("tiltY")] = flutter::EncodableValue(ty);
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

  BluetoothLEAdvertisementWatcher watcher_{nullptr};
  BluetoothLEDevice device_{nullptr};
  GattCharacteristic dist_char_{nullptr};
  GattCharacteristic ang_char_{nullptr};
  GattCharacteristic cmd_char_{nullptr};

  std::string last_mac_;
  std::atomic<bool> user_disconnected_{false};
  double last_dist_m_ = 0.0;
  double last_hz_deg_ = 0.0;
  double last_v_deg_ = 90.0;
  double last_tilt_x_ = 0.0;
  double last_tilt_y_ = 0.0;
  std::atomic<int> battery_percent_{100};
  std::atomic<bool> laser_on_{false};
  std::atomic<bool> is_tracking_{false};
  std::atomic<bool> dst360_attached_{false};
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
          } else if (call.method_name() == "setLaser") {
            bool on = false;
            if (const auto* args = std::get_if<flutter::EncodableMap>(call.arguments())) {
              auto it = args->find(flutter::EncodableValue("on"));
              if (it != args->end() && std::holds_alternative<bool>(it->second)) {
                on = std::get<bool>(it->second);
              }
            }
            g_bridge->SetLaserAsync(on, result);
          } else if (call.method_name() == "triggerSingleMeasurement" ||
                     call.method_name() == "triggerMeasure") {
            g_bridge->TriggerMeasureAsync(result);
          } else if (call.method_name() == "startContinuousMeasurement") {
            g_bridge->StartTrackingAsync(result);
          } else if (call.method_name() == "stopContinuousMeasurement") {
            g_bridge->StopTrackingAsync(result);
          } else if (call.method_name() == "clearDevice") {
            g_bridge->ClearDeviceAsync(result);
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
