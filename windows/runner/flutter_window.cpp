#include "flutter_window.h"

#include <dwmapi.h>
#include <windows.h>
#include <wininet.h>

#include <cstdint>
#include <cstring>
#include <cwchar>
#include <optional>
#include <string>
#include <variant>
#include <vector>

#include "flutter/generated_plugin_registrant.h"

namespace {
constexpr wchar_t kInternetSettingsKey[] =
    L"Software\\Microsoft\\Windows\\CurrentVersion\\Internet Settings";
constexpr wchar_t kProxyValues[][16] = {L"ProxyEnable", L"ProxyServer",
                                        L"ProxyOverride", L"AutoConfigURL",
                                        L"AutoDetect"};

std::wstring Utf8ToWide(const std::string &value) {
  if (value.empty()) return {};
  const int size = MultiByteToWideChar(CP_UTF8, 0, value.data(),
                                       static_cast<int>(value.size()), nullptr,
                                       0);
  if (size <= 0) return {};
  std::wstring result(static_cast<size_t>(size), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, value.data(),
                      static_cast<int>(value.size()), result.data(), size);
  return result;
}

std::string WideToUtf8(const std::wstring &value) {
  if (value.empty()) return {};
  const int size = WideCharToMultiByte(CP_UTF8, 0, value.data(),
                                       static_cast<int>(value.size()), nullptr,
                                       0, nullptr, nullptr);
  if (size <= 0) return {};
  std::string result(static_cast<size_t>(size), '\0');
  WideCharToMultiByte(CP_UTF8, 0, value.data(),
                      static_cast<int>(value.size()), result.data(), size,
                      nullptr, nullptr);
  return result;
}

bool RefreshInternetSettings() {
  return InternetSetOptionW(nullptr, INTERNET_OPTION_SETTINGS_CHANGED,
                            nullptr, 0) != FALSE &&
         InternetSetOptionW(nullptr, INTERNET_OPTION_REFRESH, nullptr, 0) !=
             FALSE;
}

bool ReadProxySnapshot(flutter::EncodableMap *snapshot) {
  HKEY key = nullptr;
  if (RegOpenKeyExW(HKEY_CURRENT_USER, kInternetSettingsKey, 0, KEY_QUERY_VALUE,
                    &key) != ERROR_SUCCESS) {
    return false;
  }
  for (const auto &wide_name : kProxyValues) {
    DWORD type = 0;
    DWORD size = 0;
    const auto status = RegQueryValueExW(key, wide_name, nullptr, &type, nullptr,
                                         &size);
    if (status != ERROR_SUCCESS && status != ERROR_FILE_NOT_FOUND) {
      RegCloseKey(key);
      return false;
    }
    flutter::EncodableMap entry;
    entry[flutter::EncodableValue("exists")] =
        flutter::EncodableValue(status == ERROR_SUCCESS);
    if (status == ERROR_SUCCESS) {
      std::vector<BYTE> buffer(size + sizeof(wchar_t));
      if (RegQueryValueExW(key, wide_name, nullptr, &type, buffer.data(),
                           &size) != ERROR_SUCCESS) {
        RegCloseKey(key);
        return false;
      }
      if (type == REG_DWORD && size >= sizeof(DWORD)) {
        DWORD value = 0;
        memcpy(&value, buffer.data(), sizeof(DWORD));
        entry[flutter::EncodableValue("value")] =
            flutter::EncodableValue(static_cast<int32_t>(value));
      } else if ((type == REG_SZ || type == REG_EXPAND_SZ) &&
                 size >= sizeof(wchar_t)) {
        const auto *value = reinterpret_cast<const wchar_t *>(buffer.data());
        const size_t length = wcsnlen_s(value, size / sizeof(wchar_t));
        entry[flutter::EncodableValue("value")] =
            flutter::EncodableValue(WideToUtf8(std::wstring(value, length)));
      } else {
        RegCloseKey(key);
        return false;
      }
    }
    (*snapshot)[flutter::EncodableValue(WideToUtf8(wide_name))] =
        flutter::EncodableValue(entry);
  }
  RegCloseKey(key);
  return true;
}

const flutter::EncodableValue *MapValue(const flutter::EncodableMap *map,
                                        const char *name) {
  if (map == nullptr) return nullptr;
  const auto iterator = map->find(flutter::EncodableValue(name));
  return iterator == map->end() ? nullptr : &iterator->second;
}

bool WriteProxyValue(HKEY key, const std::wstring &name,
                     const flutter::EncodableValue &value) {
  if (name == L"ProxyEnable" || name == L"AutoDetect") {
    DWORD number = 0;
    if (const auto *integer = std::get_if<int32_t>(&value)) {
      number = static_cast<DWORD>(*integer);
    } else if (const auto *integer64 = std::get_if<int64_t>(&value)) {
      number = static_cast<DWORD>(*integer64);
    } else if (const auto *boolean = std::get_if<bool>(&value)) {
      number = *boolean ? 1 : 0;
    } else {
      return false;
    }
    return RegSetValueExW(key, name.c_str(), 0, REG_DWORD,
                          reinterpret_cast<const BYTE *>(&number),
                          sizeof(number)) == ERROR_SUCCESS;
  }
  const auto *utf8 = std::get_if<std::string>(&value);
  if (utf8 == nullptr) return false;
  const std::wstring wide = Utf8ToWide(*utf8);
  return RegSetValueExW(
             key, name.c_str(), 0, REG_SZ,
             reinterpret_cast<const BYTE *>(wide.c_str()),
             static_cast<DWORD>((wide.size() + 1) * sizeof(wchar_t))) ==
         ERROR_SUCCESS;
}

bool RestoreProxySnapshot(const flutter::EncodableMap *snapshot) {
  if (snapshot == nullptr) return false;
  HKEY key = nullptr;
  if (RegCreateKeyExW(HKEY_CURRENT_USER, kInternetSettingsKey, 0, nullptr, 0,
                      KEY_SET_VALUE, nullptr, &key, nullptr) != ERROR_SUCCESS) {
    return false;
  }
  for (const auto &wide_name : kProxyValues) {
    const std::string name = WideToUtf8(wide_name);
    const auto *raw_entry = MapValue(snapshot, name.c_str());
    const auto *entry = raw_entry == nullptr
                            ? nullptr
                            : std::get_if<flutter::EncodableMap>(raw_entry);
    if (entry == nullptr) {
      RegCloseKey(key);
      return false;
    }
    const auto *exists_value = MapValue(entry, "exists");
    const auto *exists = exists_value == nullptr
                             ? nullptr
                             : std::get_if<bool>(exists_value);
    if (exists == nullptr) {
      RegCloseKey(key);
      return false;
    }
    if (!*exists) {
      const auto status = RegDeleteValueW(key, wide_name);
      if (status != ERROR_SUCCESS && status != ERROR_FILE_NOT_FOUND) {
        RegCloseKey(key);
        return false;
      }
      continue;
    }
    const auto *value = MapValue(entry, "value");
    if (value == nullptr || !WriteProxyValue(key, wide_name, *value)) {
      RegCloseKey(key);
      return false;
    }
  }
  RegCloseKey(key);
  return RefreshInternetSettings();
}
}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject &project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  ApplyWindowCorners();

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  tray_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "heiyao/tray_menu",
          &flutter::StandardMethodCodec::GetInstance());
  tray_menu_ =
      std::make_unique<TrayMenuWindow>([this](const std::string &action) {
        if (tray_channel_) {
          tray_channel_->InvokeMethod(
              "onMenuAction",
              std::make_unique<flutter::EncodableValue>(action));
        }
      });
  tray_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue> &call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        if (call.method_name() == "showMenu") {
          bool connected = false;
          bool connecting = false;
          bool global_mode = false;
          std::string node_name;
          if (const auto *args =
                  std::get_if<flutter::EncodableMap>(call.arguments())) {
            const auto read_bool = [args](const char *key) {
              const auto iterator = args->find(flutter::EncodableValue(key));
              if (iterator == args->end())
                return false;
              const auto *value = std::get_if<bool>(&iterator->second);
              return value != nullptr && *value;
            };
            connected = read_bool("connected");
            connecting = read_bool("connecting");
            global_mode = read_bool("globalMode");
            const auto node = args->find(flutter::EncodableValue("nodeName"));
            if (node != args->end()) {
              if (const auto *value = std::get_if<std::string>(&node->second)) {
                node_name = *value;
              }
            }
          }
          if (tray_menu_) {
            tray_menu_->Show(connected, connecting, global_mode, node_name,
                             GetHandle());
          }
          result->Success();
          return;
        }
        if (call.method_name() == "forceExit") {
          result->Success();
          TerminateProcess(GetCurrentProcess(), 0);
          return;
        }
        result->NotImplemented();
      });

  proxy_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "heiyao/system_proxy",
          &flutter::StandardMethodCodec::GetInstance());
  proxy_channel_->SetMethodCallHandler(
      [](const flutter::MethodCall<flutter::EncodableValue> &call,
         std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
             result) {
        const auto *arguments =
            std::get_if<flutter::EncodableMap>(call.arguments());
        if (call.method_name() == "snapshot") {
          flutter::EncodableMap snapshot;
          if (!ReadProxySnapshot(&snapshot)) {
            result->Error("registry_read_failed",
                          "Could not read Internet Settings values");
            return;
          }
          result->Success(flutter::EncodableValue(snapshot));
          return;
        }
        if (call.method_name() == "enable") {
          const auto *port_value = MapValue(arguments, "port");
          const auto *bypass_value = MapValue(arguments, "bypass");
          int64_t port = 0;
          if (port_value != nullptr) {
            if (const auto *integer = std::get_if<int32_t>(port_value)) {
              port = *integer;
            } else if (const auto *integer64 = std::get_if<int64_t>(port_value)) {
              port = *integer64;
            }
          }
          const auto *bypass = bypass_value == nullptr
                                   ? nullptr
                                   : std::get_if<std::string>(bypass_value);
          if (port <= 0 || port > 65535 || bypass == nullptr) {
            result->Error("invalid_arguments", "Invalid proxy settings");
            return;
          }
          HKEY key = nullptr;
          if (RegCreateKeyExW(HKEY_CURRENT_USER, kInternetSettingsKey, 0,
                              nullptr, 0, KEY_SET_VALUE, nullptr, &key,
                              nullptr) != ERROR_SUCCESS) {
            result->Error("registry_write_failed",
                          "Could not open Internet Settings");
            return;
          }
          const std::wstring proxy =
              L"127.0.0.1:" + std::to_wstring(port);
          const std::wstring override = Utf8ToWide(*bypass);
          DWORD enabled = 1;
          DWORD auto_detect = 0;
          const bool written =
              RegSetValueExW(key, L"ProxyEnable", 0, REG_DWORD,
                             reinterpret_cast<const BYTE *>(&enabled),
                             sizeof(enabled)) == ERROR_SUCCESS &&
              RegSetValueExW(key, L"AutoDetect", 0, REG_DWORD,
                             reinterpret_cast<const BYTE *>(&auto_detect),
                             sizeof(auto_detect)) == ERROR_SUCCESS &&
              RegSetValueExW(key, L"ProxyServer", 0, REG_SZ,
                             reinterpret_cast<const BYTE *>(proxy.c_str()),
                             static_cast<DWORD>((proxy.size() + 1) *
                                                sizeof(wchar_t))) ==
                  ERROR_SUCCESS &&
              RegSetValueExW(key, L"ProxyOverride", 0, REG_SZ,
                             reinterpret_cast<const BYTE *>(override.c_str()),
                             static_cast<DWORD>((override.size() + 1) *
                                                sizeof(wchar_t))) ==
                  ERROR_SUCCESS;
          RegDeleteValueW(key, L"AutoConfigURL");
          RegCloseKey(key);
          if (!written || !RefreshInternetSettings()) {
            result->Error("proxy_enable_failed",
                          "Could not enable Windows system proxy");
            return;
          }
          result->Success();
          return;
        }
        if (call.method_name() == "restore") {
          const auto *backup_value = MapValue(arguments, "backup");
          const auto *backup = backup_value == nullptr
                                   ? nullptr
                                   : std::get_if<flutter::EncodableMap>(
                                         backup_value);
          if (!RestoreProxySnapshot(backup)) {
            result->Error("proxy_restore_failed",
                          "Could not restore Windows system proxy");
            return;
          }
          result->Success();
          return;
        }
        result->NotImplemented();
      });

  flutter_controller_->engine()->SetNextFrameCallback([&]() { this->Show(); });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  tray_menu_.reset();
  if (proxy_channel_) {
    proxy_channel_->SetMethodCallHandler(
        flutter::MethodCallHandler<flutter::EncodableValue>());
  }
  proxy_channel_.reset();
  if (tray_channel_) {
    tray_channel_->SetMethodCallHandler(
        flutter::MethodCallHandler<flutter::EncodableValue>());
  }
  tray_channel_.reset();
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (message == WM_SIZE)
    ApplyWindowCorners();
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
  case WM_FONTCHANGE:
    flutter_controller_->engine()->ReloadSystemFonts();
    break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}

void FlutterWindow::ApplyWindowCorners() {
  const HWND window = GetHandle();
  if (window == nullptr)
    return;
  constexpr DWORD kWindowCornerPreferenceAttribute = 33;
  constexpr int kRoundWindowCornerPreference = 2;
  const HRESULT result = DwmSetWindowAttribute(
      window, kWindowCornerPreferenceAttribute, &kRoundWindowCornerPreference,
      sizeof(kRoundWindowCornerPreference));
  if (result == S_OK) {
    SetWindowRgn(window, nullptr, TRUE);
    return;
  }

  RECT bounds{};
  if (!GetWindowRect(window, &bounds))
    return;
  const int width = bounds.right - bounds.left;
  const int height = bounds.bottom - bounds.top;
  if (width <= 0 || height <= 0)
    return;
  HRGN region = CreateRoundRectRgn(0, 0, width + 1, height + 1, 24, 24);
  if (region != nullptr && SetWindowRgn(window, region, TRUE) == 0) {
    DeleteObject(region);
  }
}
