#include "win32_window.h"

#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstdlib>

#include <dwmapi.h>
#include <flutter_windows.h>
#include <mmsystem.h>

#include "resource.h"

namespace {

/// Window attribute that enables dark mode window decorations.
///
/// Redefined in case the developer's machine has a Windows SDK older than
/// version 10.0.22000.0.
/// See: https://docs.microsoft.com/windows/win32/api/dwmapi/ne-dwmapi-dwmwindowattribute
#ifndef DWMWA_USE_IMMERSIVE_DARK_MODE
#define DWMWA_USE_IMMERSIVE_DARK_MODE 20
#endif

#ifndef DWMWA_WINDOW_CORNER_PREFERENCE
#define DWMWA_WINDOW_CORNER_PREFERENCE 33
#endif

#ifndef DWMWCP_ROUND
#define DWMWCP_ROUND 2
#endif

constexpr const wchar_t kWindowClassName[] = L"FLUTTER_RUNNER_WIN32_WINDOW";

/// Registry key for app theme preference.
///
/// A value of 0 indicates apps should use dark mode. A non-zero or missing
/// value indicates apps should use light mode.
constexpr const wchar_t kGetPreferredBrightnessRegKey[] =
  L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize";
constexpr const wchar_t kGetPreferredBrightnessRegValue[] = L"AppsUseLightTheme";

// The only two supported window sizes: 33 x 20 and 43 x 25 blocks, where one
// block is 32 logical pixels. There is no free-form resizing.
constexpr int kPresetSmallWidth = 33 * 32;
constexpr int kPresetSmallHeight = 20 * 32;
constexpr int kPresetLargeWidth = 43 * 32;
constexpr int kPresetLargeHeight = 25 * 32;
constexpr UINT_PTR kPresetResizeTimerId = 0x5E78;
// Travel time is wall-clock based so the animation lasts the same on any
// refresh rate. Dart covers the whole window in black before this starts, so
// the travel itself is never visible: keep it short, the perceived transition
// is the fade out/in around it.
constexpr int kPresetResizeMs = 150;
constexpr int kPresetResizeTickMs = 16;
// Watchdog for the Dart ready ack: if it never arrives the animation still
// starts, so the controls can never stay hidden forever.
constexpr ULONGLONG kPresetAckTimeoutMs = 250;
// Fallback pacing. The travel is normally stepped by the multimedia timer at
// kPresetResizeTickMs; if that timer could not be created no step is posted and
// this watchdog on the WM_TIMER tick keeps the window from stalling mid-way.
constexpr ULONGLONG kPresetStepWatchdogMs = 24;
// Absolute cap on the whole animation. Past this the engine is considered dead
// (minimized, paused, device lost) and the window lands on the target rect.
constexpr ULONGLONG kPresetHardStopMs = 1200;

// Window size persistence, stored in %APPDATA%\FGSteam\window.txt as
// "<logical width> <logical height>". Only used to remember which of the two
// presets was active; arbitrary sizes from older builds are rounded by main.
std::wstring WindowSettingsPath() {
  wchar_t buf[MAX_PATH] = {0};
  const DWORD n = GetEnvironmentVariableW(L"APPDATA", buf, MAX_PATH);
  if (n == 0 || n >= MAX_PATH) {
    return std::wstring();
  }
  const std::wstring dir = std::wstring(buf) + L"\\FGSteam";
  CreateDirectoryW(dir.c_str(), nullptr);
  return dir + L"\\window.txt";
}

void SaveWindowSize(HWND hwnd) {
  if (hwnd == nullptr) {
    return;
  }
  RECT rect{};
  GetWindowRect(hwnd, &rect);
  const double dpr = GetDpiForWindow(hwnd) / 96.0;
  if (dpr <= 0.0) {
    return;
  }
  const int w = static_cast<int>((rect.right - rect.left) / dpr + 0.5);
  const int h = static_cast<int>((rect.bottom - rect.top) / dpr + 0.5);
  const std::wstring path = WindowSettingsPath();
  if (path.empty()) {
    return;
  }
  FILE* file = nullptr;
  if (_wfopen_s(&file, path.c_str(), L"wb") == 0 && file != nullptr) {
    char line[64];
    const int len = sprintf_s(line, sizeof(line), "%d %d", w, h);
    if (len > 0) {
      fwrite(line, 1, static_cast<size_t>(len), file);
    }
    fclose(file);
  }
}

bool ReadSavedWindowSize(int* width, int* height) {
  const std::wstring path = WindowSettingsPath();
  if (path.empty()) {
    return false;
  }
  FILE* file = nullptr;
  if (_wfopen_s(&file, path.c_str(), L"rb") != 0 || file == nullptr) {
    return false;
  }
  char line[64] = {0};
  const size_t n = fread(line, 1, sizeof(line) - 1, file);
  fclose(file);
  if (n == 0) {
    return false;
  }
  int w = 0;
  int h = 0;
  if (sscanf_s(line, "%d %d", &w, &h) != 2) {
    return false;
  }
  if (w < kPresetSmallWidth || h < kPresetSmallHeight || w > 16384 ||
      h > 16384) {
    return false;
  }
  *width = w;
  *height = h;
  return true;
}

// The number of Win32Window objects that currently exist.
static int g_active_window_count = 0;

using EnableNonClientDpiScaling = BOOL __stdcall(HWND hwnd);

// Scale helper to convert logical values to physical using the given factor.
int Scale(int source, double scale_factor) {
  return static_cast<int>(source * scale_factor);
}

// Dynamically loads the |EnableNonClientDpiScaling| from the User32 module.
// This API is only needed for PerMonitor V1 awareness mode.
void EnableFullDpiSupportIfAvailable(HWND hwnd) {
  HMODULE user32_module = LoadLibraryA("User32.dll");
  if (!user32_module) {
    return;
  }
  auto enable_non_client_dpi_scaling =
      reinterpret_cast<EnableNonClientDpiScaling*>(
          GetProcAddress(user32_module, "EnableNonClientDpiScaling"));
  if (enable_non_client_dpi_scaling != nullptr) {
    enable_non_client_dpi_scaling(hwnd);
  }
  FreeLibrary(user32_module);
}

}  // namespace

// Manages the Win32Window's window class registration.
class WindowClassRegistrar {
 public:
  ~WindowClassRegistrar() = default;

  static WindowClassRegistrar* GetInstance() {
    if (!instance_) {
      instance_ = new WindowClassRegistrar();
    }
    return instance_;
  }

  const wchar_t* GetWindowClass();
  void UnregisterWindowClass();

 private:
  WindowClassRegistrar() = default;

  static WindowClassRegistrar* instance_;

  bool class_registered_ = false;
};

WindowClassRegistrar* WindowClassRegistrar::instance_ = nullptr;

const wchar_t* WindowClassRegistrar::GetWindowClass() {
  if (!class_registered_) {
    WNDCLASS window_class{};
    window_class.hCursor = LoadCursor(nullptr, IDC_ARROW);
    window_class.lpszClassName = kWindowClassName;
    // No CS_HREDRAW / CS_VREDRAW: those force a full client-area repaint on
    // every size change, which combined with a dark background produced a
    // whole-page black flash.
    window_class.style = 0;    window_class.cbClsExtra = 0;
    window_class.cbWndExtra = 0;
    window_class.hInstance = GetModuleHandle(nullptr);
    window_class.hIcon =
        LoadIcon(window_class.hInstance, MAKEINTRESOURCE(IDI_APP_ICON));
    // The Flutter child covers the client area; this only shows in the brief
    // moment before the first frame. Black avoids a flash on startup.
    window_class.hbrBackground =
        reinterpret_cast<HBRUSH>(GetStockObject(BLACK_BRUSH));
    window_class.lpszMenuName = nullptr;
    window_class.lpfnWndProc = Win32Window::WndProc;
    RegisterClass(&window_class);
    class_registered_ = true;
  }
  return kWindowClassName;
}

void WindowClassRegistrar::UnregisterWindowClass() {
  UnregisterClass(kWindowClassName, nullptr);
  class_registered_ = false;
}

Win32Window::Win32Window() {
  ++g_active_window_count;
}

Win32Window::~Win32Window() {
  --g_active_window_count;
  Destroy();
}

bool Win32Window::Create(const std::wstring& title,
                         const Point& origin,
                         const Size& size) {
  Destroy();

  const wchar_t* window_class =
      WindowClassRegistrar::GetInstance()->GetWindowClass();

  const POINT target_point = {static_cast<LONG>(origin.x),
                              static_cast<LONG>(origin.y)};
  HMONITOR monitor = MonitorFromPoint(target_point, MONITOR_DEFAULTTONEAREST);
  UINT dpi = FlutterDesktopGetDpiForMonitor(monitor);
  double scale_factor = dpi / 96.0;

  // Keep the standard frame for DWM shadow/rounding, but remove the resize
  // border and the native maximize box. The latter also disables Windows 11
  // Snap Layouts on the native caption area; the custom top bar owns the only
  // size toggle.
  // WS_CLIPCHILDREN: the Flutter child covers the whole client area, so the
  // parent must never paint under it. Without this, every SetWindowPos during
  // the preset animation let the parent erase its (black) background brush
  // across the freshly resized client area, which the compositor could pick up
  // as a one-frame black flash in the middle of the wallpaper zoom.
  const DWORD style = WS_OVERLAPPEDWINDOW & ~WS_THICKFRAME & ~WS_MAXIMIZEBOX |
                      WS_CLIPCHILDREN;

  HWND window = CreateWindow(
      window_class, title.c_str(), style,
      Scale(origin.x, scale_factor), Scale(origin.y, scale_factor),
      Scale(size.width, scale_factor), Scale(size.height, scale_factor),
      nullptr, nullptr, GetModuleHandle(nullptr), this);

  if (!window) {
    return false;
  }

  preset_large_ = size.width > (kPresetSmallWidth + kPresetLargeWidth) / 2;

  // Windows 11 rounded corners; ignored on older Windows versions.
  const DWORD corner_preference = DWMWCP_ROUND;
  DwmSetWindowAttribute(window, DWMWA_WINDOW_CORNER_PREFERENCE,
                        &corner_preference, sizeof(corner_preference));

  UpdateTheme(window);

  return OnCreate();
}

bool Win32Window::Show() {
  return ShowWindow(window_handle_, SW_SHOWNORMAL);
}

// static
LRESULT CALLBACK Win32Window::WndProc(HWND const window,
                                      UINT const message,
                                      WPARAM const wparam,
                                      LPARAM const lparam) noexcept {
  if (message == WM_NCCREATE) {
    auto window_struct = reinterpret_cast<CREATESTRUCT*>(lparam);
    SetWindowLongPtr(window, GWLP_USERDATA,
                     reinterpret_cast<LONG_PTR>(window_struct->lpCreateParams));

    auto that = static_cast<Win32Window*>(window_struct->lpCreateParams);
    EnableFullDpiSupportIfAvailable(window);
    that->window_handle_ = window;
  } else if (Win32Window* that = GetThisFromHandle(window)) {
    return that->MessageHandler(window, message, wparam, lparam);
  }

  return DefWindowProc(window, message, wparam, lparam);
}

LRESULT
Win32Window::MessageHandler(HWND hwnd,
                            UINT const message,
                            WPARAM const wparam,
                            LPARAM const lparam) noexcept {
  switch (message) {
    case WM_NCCALCSIZE:
      // Keep the standard window style (DWM rounding, shadow, taskbar
      // behavior) but let the Flutter surface own the entire client area.
      if (wparam == TRUE) {
        return 0;
      }
      break;

    case WM_GETMINMAXINFO: {
      // The window is non-resizable, but clamp tracking sizes to the two
      // presets as a second line of defense against native snap/resize paths.
      auto* info = reinterpret_cast<MINMAXINFO*>(lparam);
      const double dpr = GetDpiForWindow(hwnd) / 96.0;
      if (dpr > 0.0) {
        info->ptMinTrackSize.x = Scale(kPresetSmallWidth, dpr);
        info->ptMinTrackSize.y = Scale(kPresetSmallHeight, dpr);
        info->ptMaxTrackSize.x = Scale(kPresetLargeWidth, dpr);
        info->ptMaxTrackSize.y = Scale(kPresetLargeHeight, dpr);
        return 0;
      }
      break;
    }

    case WM_SYSCOMMAND: {
      // No native maximize, no native sizing. The custom caption button calls
      // AnimateToPreset directly. Win+Up is mapped to the large preset instead
      // of filling the work area.
      const UINT command = static_cast<UINT>(wparam) & 0xFFF0;
      if (command == SC_MAXIMIZE) {
        AnimateToPreset(true);
        return 0;
      }
      if (command == SC_SIZE) {
        return 0;
      }
      break;
    }

    case WM_DESTROY:
      window_handle_ = nullptr;
      Destroy();
      if (quit_on_close_) {
        PostQuitMessage(0);
      }
      return 0;

    case WM_DPICHANGED: {
      if (preset_resizing_) {
        FinishPresetResize();
      }
      auto* suggested = reinterpret_cast<RECT*>(lparam);
      const double dpr = LOWORD(wparam) / 96.0;
      const int target_w =
          Scale(preset_large_ ? kPresetLargeWidth : kPresetSmallWidth, dpr);
      const int target_h =
          Scale(preset_large_ ? kPresetLargeHeight : kPresetSmallHeight, dpr);
      const LONG cx = (suggested->left + suggested->right) / 2;
      const LONG cy = (suggested->top + suggested->bottom) / 2;
      SetWindowPos(hwnd, nullptr, cx - target_w / 2, cy - target_h / 2,
                   target_w, target_h, SWP_NOZORDER | SWP_NOACTIVATE);
      return 0;
    }

    case WM_ENTERSIZEMOVE:
      // A manual move wins over an in-flight preset animation. Finish also
      // restores the controls and realigns the frozen child.
      FinishPresetResize();
      break;

    case WM_TIMER:
      if (wparam == kPresetResizeTimerId) {
        TickPresetResize();
        return 0;
      }
      break;

    case kPresetStepMessage:
      StepPresetResize();
      return 0;

    case WM_ERASEBKGND:
      // Never erase the client area while the preset animation is running: the
      // child is already stretched over the monitor work area and owns every
      // visible pixel, so erasing can only inject a black frame between the
      // resize and the next composited Flutter frame.
      if (preset_resizing_) {
        return 1;
      }
      break;

    case WM_SIZE: {
      // Ignore the zero-sized client reported while minimizing: resizing the
      // child here would make Flutter relayout cards and replay animations
      // when the window is restored.
      if (wparam == SIZE_MINIMIZED) {
        return 0;
      }
      // Also runs during a preset animation: the child always tracks the client
      // area, so Flutter renders the real background at the new size on every
      // step instead of us stretching an oversized canvas.
      RECT rect = GetClientArea();
      if (child_content_ != nullptr) {
        MoveWindow(child_content_, rect.left, rect.top, rect.right - rect.left,
                   rect.bottom - rect.top, FALSE);
      }
      return 0;
    }

    case WM_ACTIVATE:
      if (child_content_ != nullptr) {
        SetFocus(child_content_);
      }
      return 0;

    case WM_DWMCOLORIZATIONCOLORCHANGED:
      UpdateTheme(hwnd);
      return 0;
  }

  return DefWindowProc(window_handle_, message, wparam, lparam);
}

void Win32Window::AnimateToPreset(bool large) {
  if (window_handle_ == nullptr) {
    return;
  }
  if (IsZoomed(window_handle_)) {
    if (preset_resizing_) {
      FinishPresetResize();
    }
    return;
  }

  // A repeated hotkey can arrive while the previous animation is still
  // running. Kill its timer and invalidate its pending ack, but keep the
  // controls hidden until the new animation either starts or finishes.
  const bool was_resizing = preset_resizing_;
  if (preset_resizing_) {
    KillTimer(window_handle_, kPresetResizeTimerId);
    ++preset_sequence_;
  }

  const double dpr = GetDpiForWindow(window_handle_) / 96.0;
  if (dpr <= 0.0) {
    if (was_resizing) {
      FinishPresetResize();
    }
    return;
  }

  RECT from{};
  GetWindowRect(window_handle_, &from);
  const int target_w =
      Scale(large ? kPresetLargeWidth : kPresetSmallWidth, dpr);
  const int target_h =
      Scale(large ? kPresetLargeHeight : kPresetSmallHeight, dpr);
  const int cur_w = static_cast<int>(from.right - from.left);
  const int cur_h = static_cast<int>(from.bottom - from.top);

  // Keep the current window center as the anchor so it never jumps.
  const LONG cx = (from.left + from.right) / 2;
  const LONG cy = (from.top + from.bottom) / 2;
  const RECT target = {cx - target_w / 2, cy - target_h / 2,
                       cx - target_w / 2 + target_w,
                       cy - target_h / 2 + target_h};

  if (cur_w == target_w && cur_h == target_h) {
    preset_large_ = large;
    OnPresetChanged(large);
    if (was_resizing) {
      // The window has not left the new target yet, so there is nothing to
      // animate. Finish where it stands: FinishPresetResize lands on
      // preset_to_, which still holds the *previous* target and would drag the
      // window back to a size the user just cancelled.
      preset_to_ = from;
      FinishPresetResize();
    }
    return;
  }

  // A tiny mismatch from DPI rounding is not worth hiding the whole UI for;
  // snap to the exact preset in one step instead.
  if (!was_resizing && std::abs(cur_w - target_w) <= 2 &&
      std::abs(cur_h - target_h) <= 2) {
    preset_large_ = large;
    OnPresetChanged(large);
    SetWindowPos(window_handle_, nullptr, target.left, target.top, target_w,
                 target_h, SWP_NOZORDER | SWP_NOACTIVATE);
    SaveWindowSize(window_handle_);
    return;
  }

  preset_large_ = large;
  preset_from_ = from;
  preset_to_ = target;
  preset_resizing_ = true;
  preset_prepared_ = false;
  preset_start_ms_ = GetTickCount64();
  ++preset_sequence_;

  // Ask Dart to hide the controls. The animation clock only starts on its ack,
  // so the window can never start moving while the real UI is still visible.
  OnPresetResizeBegin(preset_sequence_);
  SetTimer(window_handle_, kPresetResizeTimerId, kPresetResizeTickMs, nullptr);
}

void CALLBACK Win32Window::PresetStepTimerProc(UINT id, UINT message,
                                               DWORD_PTR user, DWORD_PTR,
                                               DWORD_PTR) {
  // Runs on a winmm thread: only post. The platform thread performs the move.
  PostMessage(reinterpret_cast<HWND>(user), kPresetStepMessage, 0, 0);
}

void Win32Window::StartPresetStepTimer() {
  if (preset_step_timer_ != 0 || window_handle_ == nullptr) {
    return;
  }
  preset_step_timer_ = timeSetEvent(
      kPresetResizeTickMs, 1, &Win32Window::PresetStepTimerProc,
      reinterpret_cast<DWORD_PTR>(window_handle_), TIME_PERIODIC);
}

void Win32Window::StopPresetStepTimer() {
  if (preset_step_timer_ == 0) {
    return;
  }
  // Blocks until a callback that is already running has returned, so no step
  // can be posted after this point.
  timeKillEvent(preset_step_timer_);
  preset_step_timer_ = 0;
}

void Win32Window::TickPresetResize() {
  if (!preset_resizing_ || window_handle_ == nullptr) {
    return;
  }
  const ULONGLONG now = GetTickCount64();

  if (!preset_prepared_) {
    if (now - preset_start_ms_ < kPresetAckTimeoutMs) {
      return;
    }
    // Dart never acknowledged (minimized, paused, hot restart). Start anyway:
    // the controls must not stay hidden forever.
    preset_prepared_ = true;
    preset_start_ms_ = now;
    preset_last_step_ms_ = now;
    StartPresetStepTimer();
    StepPresetResize();
    return;
  }

  if (now - preset_start_ms_ > kPresetHardStopMs) {
    // Hard stop: the engine stopped producing frames entirely (minimized,
    // paused, device lost). Land on the target rect so the window cannot be
    // left mid-way and the controls cannot stay hidden.
    FinishPresetResize();
    return;
  }

  // Fallback: the multimedia timer could not be created, so pace on WM_TIMER.
  if (preset_step_timer_ == 0 && now - preset_last_step_ms_ >= kPresetStepWatchdogMs) {
    StepPresetResize();
  }
}

void Win32Window::StepPresetResize() {
  if (!preset_resizing_ || !preset_prepared_ || window_handle_ == nullptr) {
    return;
  }
  const ULONGLONG now = GetTickCount64();
  // A frame callback and the watchdog can both fire for the same frame.
  if (now - preset_last_step_ms_ < 4) {
    return;
  }
  preset_last_step_ms_ = now;

  const ULONGLONG elapsed = now - preset_start_ms_;
  float t = static_cast<float>(elapsed) / static_cast<float>(kPresetResizeMs);
  if (t < 0.0f) t = 0.0f;
  if (t >= 1.0f) {
    FinishPresetResize();
    return;
  }
  // easeInOutCubic: zero velocity at both ends, so the first and last frames
  // never read as a jolt.
  const float half = t < 0.5f ? t : 1.0f - t;
  const float eased =
      t < 0.5f ? 4.0f * half * half * half : 1.0f - 4.0f * half * half * half;
  auto lerp = [eased](LONG a, LONG b) {
    return static_cast<LONG>(a + (b - a) * eased + 0.5f);
  };
  const RECT next = {
      lerp(preset_from_.left, preset_to_.left),
      lerp(preset_from_.top, preset_to_.top),
      lerp(preset_from_.right, preset_to_.right),
      lerp(preset_from_.bottom, preset_to_.bottom),
  };
  // A plain window resize. WM_SIZE already keeps the Flutter child exactly on
  // the client area, so the engine renders the real page background at this
  // size; until that frame arrives the compositor stretches the previous one by
  // the step delta, which is a fraction of a percent and invisible. No canvas
  // is ever enlarged beyond the window, so there is nothing to squeeze back at
  // the end of the animation.
  SetWindowPos(window_handle_, nullptr, next.left, next.top,
               next.right - next.left, next.bottom - next.top,
               SWP_NOZORDER | SWP_NOACTIVATE);
}

void Win32Window::AcknowledgePresetFrame(int sequence) {
  if (!preset_resizing_ || sequence != preset_sequence_) {
    return;
  }
  if (preset_prepared_) {
    return;
  }
  preset_prepared_ = true;
  preset_start_ms_ = GetTickCount64();
  preset_last_step_ms_ = preset_start_ms_;
  StartPresetStepTimer();
}

void Win32Window::StopPresetResize() {
  StopPresetStepTimer();
  if (window_handle_ != nullptr) {
    KillTimer(window_handle_, kPresetResizeTimerId);
  }
  preset_prepared_ = false;
  preset_resizing_ = false;
}

void Win32Window::FinishPresetResize() {
  if (!preset_resizing_) {
    return;
  }
  // Invalidate any late ready ack before the controls come back.
  ++preset_sequence_;
  StopPresetResize();
  // Land exactly on the preset rect: the eased lerp can be a pixel off, and the
  // final step may have been skipped by the hard stop. WM_SIZE keeps the child
  // on the client area, so there is nothing else to realign.
  SetWindowPos(window_handle_, nullptr, preset_to_.left, preset_to_.top,
               preset_to_.right - preset_to_.left,
               preset_to_.bottom - preset_to_.top,
               SWP_NOZORDER | SWP_NOACTIVATE);
  OnPresetResizeEnd();
  OnPresetChanged(preset_large_);
  SaveWindowSize(window_handle_);
}

void Win32Window::Destroy() {
  OnDestroy();

  if (window_handle_) {
    // The step pacer posts to this window; it must be gone before the handle.
    StopPresetStepTimer();
    DestroyWindow(window_handle_);
    window_handle_ = nullptr;
  }
  if (g_active_window_count == 0) {
    WindowClassRegistrar::GetInstance()->UnregisterWindowClass();
  }
}

Win32Window* Win32Window::GetThisFromHandle(HWND const window) noexcept {
  return reinterpret_cast<Win32Window*>(
      GetWindowLongPtr(window, GWLP_USERDATA));
}

void Win32Window::SetChildContent(HWND content) {
  child_content_ = content;
  SetParent(content, window_handle_);
  RECT frame = GetClientArea();

  MoveWindow(content, frame.left, frame.top, frame.right - frame.left,
             frame.bottom - frame.top, true);

  SetFocus(child_content_);
}

RECT Win32Window::GetClientArea() {
  RECT frame;
  GetClientRect(window_handle_, &frame);
  return frame;
}

// static
bool Win32Window::LoadSavedWindowSize(int* width, int* height) {
  return ReadSavedWindowSize(width, height);
}

HWND Win32Window::GetHandle() {
  return window_handle_;
}

void Win32Window::SetQuitOnClose(bool quit_on_close) {
  quit_on_close_ = quit_on_close;
}

bool Win32Window::OnCreate() {
  // No-op; provided for subclasses.
  return true;
}

void Win32Window::OnDestroy() {
  // No-op; provided for subclasses.
}

void Win32Window::UpdateTheme(HWND const window) {
  DWORD light_mode;
  DWORD light_mode_size = sizeof(light_mode);
  LSTATUS result = RegGetValue(HKEY_CURRENT_USER, kGetPreferredBrightnessRegKey,
                               kGetPreferredBrightnessRegValue,
                               RRF_RT_REG_DWORD, nullptr, &light_mode,
                               &light_mode_size);

  if (result == ERROR_SUCCESS) {
    BOOL enable_dark_mode = light_mode == 0;
    DwmSetWindowAttribute(window, DWMWA_USE_IMMERSIVE_DARK_MODE,
                          &enable_dark_mode, sizeof(enable_dark_mode));
  }
}
