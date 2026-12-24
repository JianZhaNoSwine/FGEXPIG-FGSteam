#include "flutter_window.h"

#include "plugin_host.h"

#include <flutter/standard_method_codec.h>

#include <mmsystem.h>
#include <winhttp.h>

#include <algorithm>
#include <cmath>
#include <cstdlib>
#include <map>
#include <optional>
#include <set>
#include <string>
#include <vector>

#include "flutter/generated_plugin_registrant.h"

namespace {

std::wstring Utf8ToWide(const std::string& utf8) {
  if (utf8.empty()) {
    return std::wstring();
  }
  const int size = MultiByteToWideChar(CP_UTF8, 0, utf8.data(),
                                       static_cast<int>(utf8.size()), nullptr,
                                       0);
  std::wstring wide(size, L'\0');
  MultiByteToWideChar(CP_UTF8, 0, utf8.data(), static_cast<int>(utf8.size()),
                      wide.data(), size);
  return wide;
}

std::string WideToUtf8(const std::wstring& wide) {
  if (wide.empty()) {
    return std::string();
  }
  const int size = WideCharToMultiByte(CP_UTF8, 0, wide.data(),
                                       static_cast<int>(wide.size()), nullptr,
                                       0, nullptr, nullptr);
  std::string utf8(size, '\0');
  WideCharToMultiByte(CP_UTF8, 0, wide.data(), static_cast<int>(wide.size()),
                      utf8.data(), size, nullptr, nullptr);
  return utf8;
}

std::wstring ToFileUri(const std::wstring& path) {
  std::wstring uri = L"file:///";
  for (const wchar_t ch : path) {
    uri.push_back(ch == L'\\' ? L'/' : ch);
  }
  return uri;
}

bool RegReadStringValue(HKEY hive, const std::wstring& sub_key,
                        const std::wstring& name, std::wstring& value) {
  HKEY key = nullptr;
  if (RegOpenKeyExW(hive, sub_key.c_str(), 0, KEY_READ, &key) !=
      ERROR_SUCCESS) {
    return false;
  }
  DWORD size = 0;
  const LONG query = RegQueryValueExW(key, name.c_str(), nullptr, nullptr,
                                      nullptr, &size);
  if (query != ERROR_SUCCESS || size == 0) {
    RegCloseKey(key);
    return false;
  }
  std::vector<wchar_t> buffer(size / sizeof(wchar_t) + 1, 0);
  const LONG read = RegQueryValueExW(
      key, name.c_str(), nullptr, nullptr, reinterpret_cast<BYTE*>(buffer.data()),
      &size);
  RegCloseKey(key);
  if (read != ERROR_SUCCESS) return false;
  value.assign(buffer.data());
  return !value.empty();
}

// Format: "Windows 11 Home China Build 26200" (generation / edition /
// language / five-digit build). Windows 10 and 11 share kernel 10.0, so the
// generation is derived from CurrentBuild: >= 22000 means Windows 11.
std::string DescribeOsVersion() {
  const std::wstring key =
      L"SOFTWARE\\Microsoft\\Windows NT\\CurrentVersion";
  std::wstring product_name;
  std::wstring current_build;
  if (!RegReadStringValue(HKEY_LOCAL_MACHINE, key, L"ProductName",
                          product_name) ||
      !RegReadStringValue(HKEY_LOCAL_MACHINE, key, L"CurrentBuild",
                          current_build)) {
    return "Unknown";
  }

  const int build = std::stoi(current_build);
  const wchar_t* generation = build >= 22000 ? L"11" : L"10";

  // ProductName is e.g. "Windows 10 Home China" or "Windows 10 Pro".
  // Strip the leading "Windows <generation> " and re-prefix the detected
  // generation so Win11 machines that still report "Windows 10" are correct.
  std::wstring edition_language = product_name;
  const std::wstring win_prefix = L"Windows 10 ";
  if (edition_language.rfind(win_prefix, 0) == 0) {
    edition_language = edition_language.substr(win_prefix.size());
  } else {
    const std::wstring win11_prefix = L"Windows 11 ";
    if (edition_language.rfind(win11_prefix, 0) == 0) {
      edition_language = edition_language.substr(win11_prefix.size());
    }
  }

  std::wstring build_text = std::to_wstring(build);
  while (build_text.size() < 5) build_text.insert(build_text.begin(), L'0');
  const std::wstring label = std::wstring(L"Windows ") + generation + L" " +
                             edition_language + L" Build " + build_text;
  return WideToUtf8(label);
}

// StandardMessageCodec encodes small Dart ints as int32 and larger ones as
// int64. Reading only int64 makes every small plugin value fall back to its
// default (cursor size, prompt size and prompt id all used to become 32 or 0).
std::optional<int64_t> TryReadLong(const flutter::EncodableValue& value) {
  // "small" is a Windows SDK macro expanding to char; use neutral names.
  if (const auto* value32 = std::get_if<int32_t>(&value)) {
    return static_cast<int64_t>(*value32);
  }
  if (const auto* value64 = std::get_if<int64_t>(&value)) {
    return *value64;
  }
  if (const auto* value_double = std::get_if<double>(&value)) {
    return static_cast<int64_t>(std::llround(*value_double));
  }
  return std::nullopt;
}

int ReadIntArgument(const flutter::EncodableValue* arguments, int fallback) {
  if (arguments == nullptr) return fallback;
  const std::optional<int64_t> value = TryReadLong(*arguments);
  return value.has_value() ? static_cast<int>(*value) : fallback;
}

std::string MapString(const flutter::EncodableMap& map, const char* key,
                      const char* fallback = "") {
  const auto it = map.find(flutter::EncodableValue(std::string(key)));
  if (it == map.end()) {
    return std::string(fallback);
  }
  const auto* value = std::get_if<std::string>(&it->second);
  return value == nullptr ? std::string(fallback) : *value;
}

double MapDouble(const flutter::EncodableMap& map, const char* key,
                 double fallback) {
  const auto it = map.find(flutter::EncodableValue(std::string(key)));
  if (it == map.end()) {
    return fallback;
  }
  const auto* value = std::get_if<double>(&it->second);
  if (value != nullptr) {
    return *value;
  }
  const std::optional<int64_t> integer = TryReadLong(it->second);
  return integer.has_value() ? static_cast<double>(*integer) : fallback;
}

bool MapBool(const flutter::EncodableMap& map, const char* key,
             bool fallback = false) {
  const auto it = map.find(flutter::EncodableValue(std::string(key)));
  if (it == map.end()) {
    return fallback;
  }
  const auto* value = std::get_if<bool>(&it->second);
  return value == nullptr ? fallback : *value;
}

int64_t MapInt(const flutter::EncodableMap& map, const char* key,
               int64_t fallback = 0) {
  const auto it = map.find(flutter::EncodableValue(std::string(key)));
  if (it == map.end()) {
    return fallback;
  }
  const std::optional<int64_t> integer = TryReadLong(it->second);
  return integer.has_value() ? *integer : fallback;
}

// Enumerate every installed font family so the live-tip font picker is never
// limited to a hard-coded subset. Vertical variants (names starting with @)
// are skipped because they are not usable as normal text faces.
int CALLBACK EnumFontFamilyProc(const LOGFONTW* font, const TEXTMETRICW*,
                                DWORD, LPARAM context) {
  if (font == nullptr) return 1;
  const std::wstring name(font->lfFaceName);
  if (name.empty() || name.front() == L'@') return 1;
  auto* names = reinterpret_cast<std::set<std::wstring>*>(context);
  names->insert(name);
  return 1;
}

flutter::EncodableList InstalledFontFamilies() {
  std::set<std::wstring> names;
  LOGFONTW query = {};
  query.lfCharSet = DEFAULT_CHARSET;
  HDC dc = GetDC(nullptr);
  if (dc != nullptr) {
    EnumFontFamiliesExW(dc, &query, EnumFontFamilyProc,
                        reinterpret_cast<LPARAM>(&names), 0);
    ReleaseDC(nullptr, dc);
  }
  flutter::EncodableList result;
  for (const std::wstring& name : names) {
    result.emplace_back(flutter::EncodableValue(WideToUtf8(name)));
  }
  return result;
}

// Convert a "#RRGGBB" string into the 0x00RRGGBB value used by
// LiveTipPrompt::color. Do not use the RGB() macro here: COLORREF stores
// 0x00BBGGRR, which swaps red and blue in both the tip renderer and the
// in-place editor.
DWORD MapColor(const flutter::EncodableMap& map, const char* key) {
  const std::string hex = MapString(map, key);
  if (hex.size() != 7 || hex[0] != '#') {
    return 0x00FFFFFF;
  }
  auto nibble = [](char ch) -> int {
    if (ch >= '0' && ch <= '9') return ch - '0';
    if (ch >= 'a' && ch <= 'f') return ch - 'a' + 10;
    if (ch >= 'A' && ch <= 'F') return ch - 'A' + 10;
    return -1;
  };
  const int r = (nibble(hex[1]) << 4) | nibble(hex[2]);
  const int g = (nibble(hex[3]) << 4) | nibble(hex[4]);
  const int b = (nibble(hex[5]) << 4) | nibble(hex[6]);
  if (r < 0 || g < 0 || b < 0) return 0x00FFFFFF;
  return (static_cast<DWORD>(r) << 16) | (static_cast<DWORD>(g) << 8) |
         static_cast<DWORD>(b);
}

// Resolve %APPDATA%\FGSteam\plugins without hardcoding a user name.
std::wstring PluginsRoot() {
  wchar_t app_data[MAX_PATH] = {0};
  const DWORD size = GetEnvironmentVariableW(L"APPDATA", app_data, MAX_PATH);
  if (size == 0 || size >= MAX_PATH) {
    return L"";
  }
  return std::wstring(app_data) + L"\\FGSteam\\plugins";
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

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
  HWND flutter_view = flutter_controller_->view()->GetNativeWindow();
  SetChildContent(flutter_view);
  InstallChildResizeHook(flutter_view);

  // Re-evaluate WM_NCCALCSIZE once the Flutter content is attached so the
  // frameless client area is applied for both splash and main windows.
  SetWindowPos(GetHandle(), nullptr, 0, 0, 0, 0,
               SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE |
                   SWP_FRAMECHANGED);

  // Keep the window hidden until Flutter has painted the opening image. Showing
  // it earlier exposes the transparent native surface before the first frame.
  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
    SetForegroundWindow(GetHandle());
  });

  // Activity music: streamed from the official website through MFPlay.
  music_.Initialize(GetHandle(), WM_APP + 6);
  menu_music_.Initialize(GetHandle(), WM_APP + 7);
  // Media Foundation startup is deferred until a video is actually requested.
  // The opening video now plays inside Flutter, so doing it here only added
  // startup latency before the first frame could be shown.
  window_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "fgsteam/window",
          &flutter::StandardMethodCodec::GetInstance());
  window_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        const std::string& method = call.method_name();
        if (method == "windowMaximized") {
          result->Success(flutter::EncodableValue(IsMaximized()));
        } else if (method == "setWindowMaximized") {
          const auto* maximize = std::get_if<bool>(call.arguments());
          if (maximize == nullptr) {
            result->Error("invalid_args", "expected bool");
            return;
          }
          if (GetHandle() != nullptr) {
            ::ShowWindow(GetHandle(), *maximize ? SW_MAXIMIZE : SW_RESTORE);
          }
          result->Success();
        } else if (method == "osVersion") {
          result->Success(flutter::EncodableValue(DescribeOsVersion()));
        } else if (method == "configurePresenceExit") {
          const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
          if (args == nullptr) {
            result->Error("invalid_args", "expected map");
            return;
          }
          presence_exit_url_ = MapString(*args, "url");
          presence_exit_key_ = MapString(*args, "key");
          presence_exit_token_ = MapString(*args, "token");
          result->Success();
        } else {
          result->NotImplemented();
        }
      });
  audio_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "fgsteam/audio",
          &flutter::StandardMethodCodec::GetInstance());
  audio_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        const std::string& method = call.method_name();
        if (method == "play") {
          const auto* url = std::get_if<std::string>(call.arguments());
          if (url == nullptr || url->empty()) {
            result->Error("invalid_url", "missing url");
            return;
          }
          const HRESULT play_result = music_.Play(Utf8ToWide(*url));
          if (FAILED(play_result)) {
            result->Error(
                "play_failed",
                std::to_string(static_cast<long>(play_result)));
            return;
          }
          result->Success();
        } else if (method == "stop") {
          music_.Stop();
          result->Success();
        } else if (method == "volume") {
          const auto* volume = std::get_if<double>(call.arguments());
          if (volume != nullptr) {
            music_.SetVolume(static_cast<float>(*volume));
          }
          result->Success();
        } else if (method == "position") {
          result->Success(music_.positionSeconds());
        } else if (method == "duration") {
          result->Success(music_.durationSeconds());
        } else if (method == "seek") {
          const auto* seconds = std::get_if<double>(call.arguments());
          if (seconds != nullptr) {
            music_.SeekUser(*seconds);
            SetTimer(GetHandle(), 2, 100, nullptr);
          }
          result->Success();
        } else if (method == "progress") {
          flutter::EncodableMap info;
          info[flutter::EncodableValue("percent")] =
              flutter::EncodableValue(music_.activeProgressPercent());
          info[flutter::EncodableValue("inLoop")] =
              flutter::EncodableValue(music_.inLoop());
          result->Success(std::move(info));
        } else if (method == "seekPercent") {
          const auto* percent = std::get_if<double>(call.arguments());
          if (percent != nullptr) {
            music_.SeekPercent(*percent);
            SetTimer(GetHandle(), 2, 100, nullptr);
          }
          result->Success();
        } else if (method == "previewSeekDelta") {
          const auto* delta = std::get_if<double>(call.arguments());
          result->Success(delta != nullptr
                              ? music_.previewSeekDelta(*delta)
                              : -1.0);
        } else if (method == "seekDelta") {
          const auto* delta = std::get_if<double>(call.arguments());
          if (delta != nullptr) {
            music_.SeekDelta(*delta);
            SetTimer(GetHandle(), 2, 100, nullptr);
          }
          result->Success();
        } else if (method == "loopRange") {
          const auto* list = std::get_if<flutter::EncodableList>(call.arguments());
          if (list != nullptr && list->size() >= 2) {
            const double start = std::holds_alternative<double>((*list)[0])
                                     ? std::get<double>((*list)[0])
                                     : -1.0;
            const double end = std::holds_alternative<double>((*list)[1])
                                   ? std::get<double>((*list)[1])
                                   : -1.0;
            music_.SetLoopRange(start, end);
            if (start >= 0.0 || end >= 0.0) {
              SetTimer(GetHandle(), 2, 100, nullptr);
            } else {
              KillTimer(GetHandle(), 2);
            }
          }
          result->Success();
        } else if (method == "playEffect") {
          const auto* url = std::get_if<std::string>(call.arguments());
          if (url == nullptr || url->empty()) {
            result->Error("invalid_url", "missing url");
            return;
          }
          const std::wstring path = Utf8ToWide(*url);
          StopEffect();
          const std::wstring open = L"open \"" + path +
                                    L"\" type mpegvideo alias fgsteam_fortune_sfx";
          if (mciSendStringW(open.c_str(), nullptr, 0, nullptr) != 0) {
            result->Error("play_failed", "cannot open effect");
            return;
          }
          duck_music_volume_ = music_.volume();
          duck_menu_volume_ = menu_music_.volume();
          duck_phase_ = DuckPhase::kFadeOut;
          duck_ticks_ = 0;
          SetTimer(GetHandle(), 3, 50, nullptr);
          result->Success();
        } else if (method == "playMenu") {
          const auto* url = std::get_if<std::string>(call.arguments());
          if (url == nullptr || url->empty()) {
            result->Error("invalid_url", "missing url");
            return;
          }
          menu_music_.Play(Utf8ToWide(*url));
          result->Success();
        } else if (method == "stopMenu") {
          menu_music_.Stop();
          result->Success();
        } else if (method == "playVideo") {
          opening_video_.Initialize(GetHandle());
          const auto* path = std::get_if<std::string>(call.arguments());
          if (path == nullptr || path->empty()) {
            result->Error("invalid_path", "missing video path");
            return;
          }
          opening_video_.Play(ToFileUri(Utf8ToWide(*path)));
          SetTimer(GetHandle(), 1, 16, nullptr);
          result->Success();
        } else if (method == "stopVideo") {
          KillTimer(GetHandle(), 1);
          opening_video_.Stop();
          result->Success();
        } else if (method == "openUrl") {
          const auto* url = std::get_if<std::string>(call.arguments());
          if (url != nullptr && !url->empty()) {
            const std::wstring wide = Utf8ToWide(*url);
            ::ShellExecuteW(nullptr, L"open", wide.c_str(), nullptr, nullptr,
                            SW_SHOWNORMAL);
          }
          result->Success();
        } else if (method == "quit") {
          ::PostMessage(GetHandle(), WM_CLOSE, 0, 0);
          result->Success();
        } else {
          result->NotImplemented();
        }
      });

  plugin_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "fgsteam/plugin",
          &flutter::StandardMethodCodec::GetInstance());
  plugin_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        const std::string& method = call.method_name();
        if (method == "ensure") {
          result->Success(
              flutter::EncodableValue(plugin_webview_.Ensure(GetHandle())));
          return;
        }
        if (method == "show") {
          const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
          if (args == nullptr) {
            result->Error("invalid_args", "expected map");
            return;
          }
          const std::string path = MapString(*args, "path");
          const double x = MapDouble(*args, "x", 0.0);
          const double y = MapDouble(*args, "y", 0.0);
          const double width = MapDouble(*args, "width", 0.0);
          const double height = MapDouble(*args, "height", 0.0);
          const double ui_scale = MapDouble(*args, "uiScale", 1.0);
          const double scale =
              static_cast<double>(GetDpiForWindow(GetHandle())) / 96.0;
          plugin_webview_.Show(Utf8ToWide(path),
                               static_cast<int>(std::lround(x)),
                               static_cast<int>(std::lround(y)),
                               static_cast<int>(std::lround(width)),
                               static_cast<int>(std::lround(height)), scale,
                               ui_scale);
          result->Success();
          return;
        }
        if (method == "alpha") {
          const auto* alpha = std::get_if<double>(call.arguments());
          if (alpha == nullptr) {
            result->Error("invalid_args", "expected double");
            return;
          }
          plugin_webview_.SetAlpha(*alpha);
          result->Success();
          return;
        }
        if (method == "hide") {
          plugin_webview_.Hide();
          result->Success();
          return;
        }
        if (method == "setOffline") {
          const auto* offline = std::get_if<bool>(call.arguments());
          if (offline == nullptr) {
            result->Error("invalid_args", "expected bool");
            return;
          }
          plugin_webview_.SetOffline(*offline);
          result->Success();
          return;
        }
        if (method == "cursorApply") {
          const int px = ReadIntArgument(call.arguments(), 32);
          const std::wstring root = PluginsRoot();
          const std::wstring dir = root.empty() ? L"" : root + L"\\zhubiao";
          const bool ok = PluginHost::Instance().ApplyCursor(dir, px);
          result->Success(flutter::EncodableValue(ok));
          return;
        }
        if (method == "cursorRestore") {
          const bool ok = PluginHost::Instance().RestoreCursor();
          result->Success(flutter::EncodableValue(ok));
          return;
        }
        if (method == "cursorStatus") {
          const std::wstring root = PluginsRoot();
          const std::wstring dir = root.empty() ? L"" : root + L"\\zhubiao";
          const CursorState state = PluginHost::Instance().GetCursorState(dir);
          flutter::EncodableMap map;
          map[flutter::EncodableValue("active")] =
              flutter::EncodableValue(state.active);
          map[flutter::EncodableValue("size")] =
              flutter::EncodableValue(static_cast<int64_t>(state.size));
          result->Success(flutter::EncodableValue(map));
          return;
        }
        if (method == "cursorSize") {
          const int px = ReadIntArgument(call.arguments(), 32);
          const int applied = PluginHost::Instance().SetCursorSize(px);
          result->Success(flutter::EncodableValue(static_cast<int64_t>(applied)));
          return;
        }
        if (method == "liveTipSync") {
          const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
          if (args != nullptr) {
            const bool enabled = MapBool(*args, "enabled");
            const bool draggable = MapBool(*args, "draggable", true);
            std::vector<LiveTipPrompt> prompts;
            const auto prompts_it =
                args->find(flutter::EncodableValue("prompts"));
            if (prompts_it != args->end()) {
              const auto* list =
                  std::get_if<flutter::EncodableList>(&prompts_it->second);
              if (list != nullptr) {
                for (const auto& entry : *list) {
                  const auto* item =
                      std::get_if<flutter::EncodableMap>(&entry);
                  if (item == nullptr) continue;
                  LiveTipPrompt prompt;
                  prompt.id = MapInt(*item, "id");
                  prompt.text = Utf8ToWide(MapString(*item, "text"));
                  prompt.font = Utf8ToWide(MapString(*item, "font"));
                  prompt.size = static_cast<int>(
                      std::lround(MapDouble(*item, "size", 32)));
                  prompt.color = MapColor(*item, "color");
                  prompt.bold = MapBool(*item, "bold");
                  prompt.italic = MapBool(*item, "italic");
                  prompt.underline = MapBool(*item, "underline");
                  prompt.strike = MapBool(*item, "strike");
                  prompt.align = Utf8ToWide(MapString(*item, "align", "left"));
                  prompt.opacity = MapDouble(*item, "opacity", 0.55);
                  prompts.push_back(std::move(prompt));
                }
              }
            }
            PluginHost::Instance().SetLiveTip(enabled, draggable, prompts);
          }
          result->Success();
          return;
        }
        if (method == "liveTipEnabled") {
          const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
          if (args != nullptr) {
            const bool enabled = MapBool(*args, "enabled");
            PluginHost::Instance().SetLiveTip(enabled, true, {});
          }
          result->Success();
          return;
        }
        if (method == "fontList") {
          result->Success(flutter::EncodableValue(InstalledFontFamilies()));
          return;
        }
        if (method == "openUrl") {
          const auto* url = std::get_if<std::string>(call.arguments());
          if (url != nullptr) PluginHost::Instance().OpenUrl(*url);
          result->Success();
          return;
        }
        if (method == "evalScript") {
          const auto* script = std::get_if<std::string>(call.arguments());
          if (script == nullptr) {
            result->Error("invalid_args", "expected string");
            return;
          }
          plugin_webview_.EvaluateScript(*script);
          result->Success();
          return;
        }
        result->NotImplemented();
        });

  // Forward plugin page messages (window.ipc.postMessage) to Dart.
  plugin_webview_.SetMessageCallback(
      [this](const std::string& message) {
        if (plugin_channel_ == nullptr) return;
        plugin_channel_->InvokeMethod(
            "onPluginMessage",
            std::make_unique<flutter::EncodableValue>(message));
      });

  // Forward native live-tip editor saves back to Dart so the plugin page and
  // the overlay stay in sync with a single source of truth.
  PluginHost::Instance().SetEditCallback(
      [this](int64_t id, const std::wstring& text) {
        if (plugin_channel_ == nullptr) return;
        flutter::EncodableMap payload;
        payload[flutter::EncodableValue("id")] =
            flutter::EncodableValue(static_cast<int64_t>(id));
        payload[flutter::EncodableValue("text")] =
            flutter::EncodableValue(WideToUtf8(text));
        plugin_channel_->InvokeMethod(
            "onLiveTipEdit",
            std::make_unique<flutter::EncodableValue>(payload));
      });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::SendPresenceExitOffline() {
  // WM_CLOSE and WM_DESTROY both funnel here. Keep the token until a 2xx
  // response arrives so a failed first attempt is retried on window destroy.
  if (presence_exit_url_.empty() || presence_exit_key_.empty() ||
      presence_exit_token_.empty()) {
    return;
  }
  const std::string token = presence_exit_token_;

  const std::wstring wide_url = Utf8ToWide(presence_exit_url_);
  wchar_t host[256] = {};
  wchar_t path[1024] = {};
  URL_COMPONENTS parts = {};
  parts.dwStructSize = sizeof(parts);
  parts.lpszHostName = host;
  parts.dwHostNameLength = ARRAYSIZE(host);
  parts.lpszUrlPath = path;
  parts.dwUrlPathLength = ARRAYSIZE(path);
  if (!WinHttpCrackUrl(wide_url.c_str(), 0, 0, &parts)) {
    OutputDebugStringW(L"[presence] exit: invalid url\n");
    return;
  }

  // Follow the system proxy. NO_PROXY silently dropped this report on any
  // network where Supabase is only reachable through a proxy.
  HINTERNET session = WinHttpOpen(
      L"FGSteam", WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY, WINHTTP_NO_PROXY_NAME,
      WINHTTP_NO_PROXY_BYPASS, 0);
  if (session == nullptr) {
    OutputDebugStringW(L"[presence] exit: WinHttpOpen failed\n");
    return;
  }
  HINTERNET connection = WinHttpConnect(
      session, host, parts.nPort,
      parts.nScheme == INTERNET_SCHEME_HTTPS ? INTERNET_DEFAULT_HTTPS_PORT
                                             : INTERNET_DEFAULT_HTTP_PORT);
  if (connection == nullptr) {
    WinHttpCloseHandle(session);
    OutputDebugStringW(L"[presence] exit: WinHttpConnect failed\n");
    return;
  }
  const DWORD flags =
      parts.nScheme == INTERNET_SCHEME_HTTPS ? WINHTTP_FLAG_SECURE : 0;
  HINTERNET request = WinHttpOpenRequest(
      connection, L"POST", path, nullptr, WINHTTP_NO_REFERER,
      WINHTTP_DEFAULT_ACCEPT_TYPES, flags);
  if (request == nullptr) {
    WinHttpCloseHandle(connection);
    WinHttpCloseHandle(session);
    OutputDebugStringW(L"[presence] exit: WinHttpOpenRequest failed\n");
    return;
  }
  // DNS/connect/send/receive: give a cold proxy enough time to resolve.
  WinHttpSetTimeouts(request, 5000, 5000, 5000, 5000);
  const std::wstring key = Utf8ToWide(presence_exit_key_);
  const std::wstring headers = L"apikey: " + key + L"\r\n" +
                               L"Authorization: Bearer " + key + L"\r\n" +
                               L"Content-Type: application/json\r\n";
  const std::string body =
      std::string("{\"p_token\":\"") + token + "\",\"p_presence\":\"offline\"}";
  bool reported = false;
  if (WinHttpSendRequest(request, headers.c_str(), static_cast<DWORD>(-1),
                         reinterpret_cast<LPVOID>(
                             const_cast<char*>(body.data())),
                         static_cast<DWORD>(body.size()),
                         static_cast<DWORD>(body.size()), 0)) {
    if (WinHttpReceiveResponse(request, nullptr)) {
      DWORD status = 0;
      DWORD status_size = sizeof(status);
      if (WinHttpQueryHeaders(
              request, WINHTTP_QUERY_STATUS_CODE | WINHTTP_QUERY_FLAG_NUMBER,
              WINHTTP_NO_HEADER_INDEX, &status, &status_size, nullptr) &&
          status >= 200 && status < 300) {
        reported = true;
      } else {
        OutputDebugStringW(L"[presence] exit: bad status\n");
      }
    }
  } else {
    OutputDebugStringW(L"[presence] exit: WinHttpSendRequest failed\n");
  }
  WinHttpCloseHandle(request);
  WinHttpCloseHandle(connection);
  WinHttpCloseHandle(session);
  if (reported) {
    // Only drop the credential after a confirmed write; WM_DESTROY will not
    // resend an already-successful report.
    presence_exit_token_.clear();
    OutputDebugStringW(L"[presence] exit: offline reported\n");
  }
}

void FlutterWindow::OnMaximizedChanged(bool maximized) {
  if (window_channel_) {
    window_channel_->InvokeMethod(
        "windowMaximizedChanged",
        std::make_unique<flutter::EncodableValue>(maximized));
  }
}

void FlutterWindow::StopEffect() {
  KillTimer(GetHandle(), 3);
  mciSendStringW(L"stop fgsteam_fortune_sfx", nullptr, 0, nullptr);
  mciSendStringW(L"close fgsteam_fortune_sfx", nullptr, 0, nullptr);
  duck_phase_ = DuckPhase::kIdle;
  duck_ticks_ = 0;
}

void FlutterWindow::TickEffectDuck() {
  // 20 ticks at 50 ms = 1 second fade in either direction.
  constexpr int kSteps = 20;
  switch (duck_phase_) {
    case DuckPhase::kFadeOut: {
      ++duck_ticks_;
      const float ratio = duck_ticks_ / static_cast<float>(kSteps);
      music_.SetVolume(duck_music_volume_ * (1.0f - ratio));
      menu_music_.SetVolume(duck_menu_volume_ * (1.0f - ratio));
      if (duck_ticks_ >= kSteps) {
        music_.SetVolume(0.0f);
        menu_music_.SetVolume(0.0f);
        mciSendStringW(L"play fgsteam_fortune_sfx", nullptr, 0, nullptr);
        duck_phase_ = DuckPhase::kPlaying;
      }
      break;
    }
    case DuckPhase::kPlaying: {
      wchar_t mode[32] = {};
      const UINT status = mciSendStringW(
          L"status fgsteam_fortune_sfx mode", mode, 32, nullptr);
      if (status != 0 || std::wstring(mode) != L"playing") {
        duck_phase_ = DuckPhase::kFadeIn;
        duck_ticks_ = 0;
      }
      break;
    }
    case DuckPhase::kFadeIn: {
      ++duck_ticks_;
      const float ratio = duck_ticks_ / static_cast<float>(kSteps);
      music_.SetVolume(duck_music_volume_ * ratio);
      menu_music_.SetVolume(duck_menu_volume_ * ratio);
      if (duck_ticks_ >= kSteps) {
        music_.SetVolume(duck_music_volume_);
        menu_music_.SetVolume(duck_menu_volume_);
        StopEffect();
      }
      break;
    }
    case DuckPhase::kIdle:
      break;
  }
}

void FlutterWindow::OnDestroy() {
  plugin_webview_.Hide();
  // Remove any live-tip layers before the process exits.
  PluginHost::Instance().SetLiveTip(false, true, {});
  plugin_channel_.reset();
  window_channel_.reset();
  audio_channel_.reset();
  KillTimer(GetHandle(), 1);
  StopEffect();
  opening_video_.Stop();
  menu_music_.Shutdown();
  music_.Shutdown();
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Resize hit tests must reach the native handler before the Flutter engine
  // hook, otherwise the engine reports HTCLIENT for the whole child surface.
  if (message == WM_NCHITTEST) {
    return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
  }

  // Opening video control must run before the Flutter message hook so the
  // video surface is always hidden when playback ends or the fade completes.
  if (message == WM_TIMER && wparam == 1) {
    if (!opening_video_.TickFade()) {
      KillTimer(hwnd, 1);
    }
    return 0;
  }
  if (message == WM_TIMER && wparam == 2) {
    if (music_.CheckLoopEnd() && audio_channel_) {
      const double target = music_.lastSeekSeconds() >= 0.0
                                ? music_.lastSeekSeconds()
                                : music_.loopStartSeconds();
      audio_channel_->InvokeMethod(
          "lyricRestart",
          std::make_unique<flutter::EncodableValue>(
              target >= 0.0 ? target : 0.0));
    }
    return 0;
  }
  if (message == WM_TIMER && wparam == 3) {
    TickEffectDuck();
    return 0;
  }
  if (message == WM_APP + 5) {
    KillTimer(hwnd, 1);
    opening_video_.Hide();
    if (audio_channel_) {
      audio_channel_->InvokeMethod("videoEnded", nullptr);
    }
    return 0;
  }

  // Send the offline report synchronously before the engine is torn down.
  // Dart's HTTP request cannot be trusted to finish once WM_CLOSE proceeds.
  // windowManager.close() may go straight to WM_DESTROY without WM_CLOSE, so
  // both messages are hooked; the credential is cleared only after a confirmed
  // write, which prevents a duplicate report while still covering both paths.
  if (message == WM_CLOSE || message == WM_DESTROY) {
    SendPresenceExitOffline();
  }

  // Presence tracking runs before the Flutter hook: the engine may consume
  // WM_ACTIVATE / WM_SIZE, which would otherwise swallow the away transition.
  if (message == WM_ACTIVATE && window_channel_) {
    const bool focused = LOWORD(wparam) != WA_INACTIVE;
    window_channel_->InvokeMethod(
        "windowFocusChanged",
        std::make_unique<flutter::EncodableValue>(focused));
  }
  if (message == WM_SIZE && window_channel_) {
    if (wparam == SIZE_MINIMIZED) {
      if (!minimized_) {
        minimized_ = true;
        window_channel_->InvokeMethod("windowMinimized", nullptr);
      }
    } else if (minimized_) {
      minimized_ = false;
      window_channel_->InvokeMethod("windowRestored", nullptr);
    }
  }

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
    case WM_SIZE: {
      // The plugin above still needs to see SIZE_MINIMIZED for lifecycle
      // events, but the view must keep its last good size: a zero-sized
      // relayout would replay every card animation when the window returns.
      if (wparam != SIZE_MINIMIZED) {
        RECT client = GetClientArea();
        opening_video_.Resize(client);
      }
      break;
    }
    case WM_TIMER:
      if (wparam == 1) {
        if (!opening_video_.TickFade()) {
          KillTimer(hwnd, 1);
        }
        return 0;
      }
      break;
    case WM_APP + 6:
      music_.Replay();
      if (audio_channel_) {
        const double start = music_.loopStartSeconds();
        audio_channel_->InvokeMethod(
            "lyricRestart",
            std::make_unique<flutter::EncodableValue>(
                start >= 0.0 ? start : 0.0));
      }
      return 0;
    case WM_APP + 7:
      menu_music_.Replay();
      return 0;
    case WM_APP + 5:
      KillTimer(hwnd, 1);
      opening_video_.Hide();
      if (audio_channel_) {
        audio_channel_->InvokeMethod("videoEnded", nullptr);
      }
      return 0;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
