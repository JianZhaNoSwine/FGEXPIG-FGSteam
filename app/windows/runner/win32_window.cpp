#include "win32_window.h"

#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstdlib>

#include <dwmapi.h>
#include <flutter_windows.h>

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

// One base window size (33 x 20 blocks, 32 logical pixels per block). Every
// interactive resize keeps this ratio; maximized is the only state that is
// allowed to break it, and Flutter then centers the scaled canvas in the work
// area instead of stretching content.
constexpr double kWindowAspect =
    static_cast<double>(Win32Window::kBaseWidth) / Win32Window::kBaseHeight;

// Force a RECT to the base aspect ratio, anchored so the edge the user is not
// dragging stays put. Width drives left/right/corner drags; height drives
// top/bottom drags. This is the same behavior as an Android emulator's frame.
void ConstrainAspectRect(RECT* rect, UINT edge, int min_w, int min_h) {
  LONG width = rect->right - rect->left;
  LONG height = rect->bottom - rect->top;
  const bool width_driven = edge != WMSZ_TOP && edge != WMSZ_BOTTOM;
  if (width_driven) {
    width = std::max(width, static_cast<LONG>(min_w));
    height = static_cast<LONG>(std::lround(width / kWindowAspect));
    if (height < min_h) {
      height = min_h;
      width = static_cast<LONG>(std::lround(height * kWindowAspect));
    }
  } else {
    height = std::max(height, static_cast<LONG>(min_h));
    width = static_cast<LONG>(std::lround(height * kWindowAspect));
    if (width < min_w) {
      width = min_w;
      height = static_cast<LONG>(std::lround(width / kWindowAspect));
    }
  }
  // WMSZ_* values are enumerated constants, not bit flags; match them exactly.
  switch (edge) {
    case WMSZ_LEFT:
    case WMSZ_TOPLEFT:
    case WMSZ_BOTTOMLEFT:
      rect->left = rect->right - width;
      break;
    case WMSZ_RIGHT:
    case WMSZ_TOPRIGHT:
    case WMSZ_BOTTOMRIGHT:
      rect->right = rect->left + width;
      break;
  }
  switch (edge) {
    case WMSZ_TOP:
    case WMSZ_TOPLEFT:
    case WMSZ_TOPRIGHT:
      rect->top = rect->bottom - height;
      break;
    case WMSZ_BOTTOM:
    case WMSZ_BOTTOMLEFT:
    case WMSZ_BOTTOMRIGHT:
      rect->bottom = rect->top + height;
      break;
  }
}

// Persisted window state lives in the same file the old small/large preset
// mechanism used. Format: "<logical width> <logical height> <0|1>". Two-number
// files written by older builds are still accepted as windowed state.
std::wstring WindowStatePath() {
  wchar_t app_data[MAX_PATH] = {0};
  const DWORD length = ::GetEnvironmentVariableW(L"APPDATA", app_data, MAX_PATH);
  if (length == 0 || length >= MAX_PATH) {
    return L"";
  }
  const std::wstring directory = std::wstring(app_data) + L"\\FGSteam";
  ::CreateDirectoryW(directory.c_str(), nullptr);
  return directory + L"\\window.txt";
}

void SaveWindowState(HWND hwnd) {
  if (hwnd == nullptr) {
    return;
  }
  const std::wstring path = WindowStatePath();
  if (path.empty()) {
    return;
  }
  WINDOWPLACEMENT placement{};
  placement.length = sizeof(placement);
  if (!::GetWindowPlacement(hwnd, &placement)) {
    return;
  }
  // rcNormalPosition keeps the restored size even while the window is zoomed.
  const RECT& normal = placement.rcNormalPosition;
  const double dpr = ::GetDpiForWindow(hwnd) / 96.0;
  if (dpr <= 0.0) {
    return;
  }
  const int width = std::max(
      static_cast<int>(std::lround((normal.right - normal.left) / dpr)),
      Win32Window::kBaseWidth);
  const int height = std::max(
      static_cast<int>(std::lround((normal.bottom - normal.top) / dpr)),
      Win32Window::kBaseHeight);

  FILE* file = nullptr;
  if (_wfopen_s(&file, path.c_str(), L"w") != 0 || file == nullptr) {
    return;
  }
  std::fwprintf(file, L"%d %d %d\n", width, height,
                ::IsZoomed(hwnd) ? 1 : 0);
  std::fclose(file);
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

// WM_NCCALCSIZE returns 0, so the Flutter child covers every pixel of the
// window and the native sizing border is never hit. The child must pass corner
// hits through to the parent; the parent reports HTTOPLEFT/HTTOPRIGHT/
// HTBOTTOMLEFT/HTBOTTOMRIGHT so Windows starts its resize loop (WM_SIZING then
// enforces the aspect ratio). Side and top/bottom edges deliberately stay
// HTCLIENT: resizing is only possible from the four corners.
WNDPROC g_original_child_proc = nullptr;

// True between WM_ENTERSIZEMOVE and WM_EXITSIZEMOVE. During an interactive
// resize Windows sends WM_SIZE on every mouse move; forwarding each one to the
// Flutter engine forces a full tree relayout + re-rasterization of every glass
// BackdropFilter, which is what makes dragging feel laggy. Instead we resize
// only the native child HWND so DWM stretches the last composited frame (the
// MuMu-emulator behaviour), and deliver one real resize when the drag ends.
bool g_interactive_resize = false;
// Whether at least one WM_SIZE was suppressed during the drag. Plain window
// moves also fire ENTER/EXITSIZEMOVE; they must not force a relayout on exit.
bool g_resize_during_drag = false;

LRESULT HitTestResizeEdge(HWND window, LPARAM lparam) {
  if (window == nullptr || IsZoomed(window)) {
    return HTCLIENT;
  }
  const POINT screen = {
      static_cast<LONG>(static_cast<short>(LOWORD(lparam))),
      static_cast<LONG>(static_cast<short>(HIWORD(lparam))),
  };
  POINT local = screen;
  ScreenToClient(window, &local);
  RECT client{};
  GetClientRect(window, &client);

  const UINT dpi = GetDpiForWindow(window);
  const double dpr = dpi > 0 ? dpi / 96.0 : 1.0;
  const int system_margin = GetSystemMetrics(SM_CXSIZEFRAME) +
                            GetSystemMetrics(SM_CXPADDEDBORDER);
  int margin = std::max(2, static_cast<int>(std::lround(system_margin * dpr)));
  const int half_extent =
      std::min(static_cast<int>(client.right), static_cast<int>(client.bottom));
  margin = std::min(margin, std::max(1, half_extent / 4));

  // Corners get a slightly larger grab zone than the old single-edge margin,
  // so they remain easy to grab after the four edges stop resizing.
  const int corner = std::min(std::max(margin * 2, 6), half_extent / 3);
  const bool left = local.x < corner;
  const bool right = local.x > client.right - corner;
  const bool top = local.y < corner;
  const bool bottom = local.y > client.bottom - corner;

  if (top && left) return HTTOPLEFT;
  if (top && right) return HTTOPRIGHT;
  if (bottom && left) return HTBOTTOMLEFT;
  if (bottom && right) return HTBOTTOMRIGHT;
  return HTCLIENT;
}

LRESULT CALLBACK ChildResizeProc(HWND window, UINT message, WPARAM wparam,
                                 LPARAM lparam) noexcept {
  if (message == WM_NCHITTEST) {
    HWND parent = GetParent(window);
    if (parent != nullptr && HitTestResizeEdge(parent, lparam) != HTCLIENT) {
      return HTTRANSPARENT;
    }
  }
  // Drag-resize: keep the Flutter engine at its last layout size. The child
  // HWND still follows the window, so DWM stretches the cached frame at GPU
  // cost only. One final WM_SIZE on WM_EXITSIZEMOVE re-lays out the real UI.
  if (message == WM_SIZE && g_interactive_resize &&
      wparam != SIZE_MINIMIZED) {
    g_resize_during_drag = true;
    return 0;
  }
  if (g_original_child_proc == nullptr) {
    return DefWindowProc(window, message, wparam, lparam);
  }
  return CallWindowProc(g_original_child_proc, window, message, wparam, lparam);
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

  // Keep the standard resizable frame so the native corner/edge hit tests work
  // (WM_SIZING locks them to the base ratio). WM_NCCALCSIZE still lets Flutter
  // own the entire client area, including the custom caption buttons.
  // WS_CLIPCHILDREN: the Flutter child covers the whole client area, so the
  // parent must never paint under it.
  const DWORD style = WS_OVERLAPPEDWINDOW | WS_CLIPCHILDREN;

  HWND window = CreateWindow(
      window_class, title.c_str(), style,
      Scale(origin.x, scale_factor), Scale(origin.y, scale_factor),
      Scale(size.width, scale_factor), Scale(size.height, scale_factor),
      nullptr, nullptr, GetModuleHandle(nullptr), this);

  if (!window) {
    return false;
  }

  // Windows 11 rounded corners; ignored on older Windows versions.
  const DWORD corner_preference = DWMWCP_ROUND;
  DwmSetWindowAttribute(window, DWMWA_WINDOW_CORNER_PREFERENCE,
                        &corner_preference, sizeof(corner_preference));

  UpdateTheme(window);

  return OnCreate();
}

Win32Window::PersistedState Win32Window::LoadPersistedState() {
  PersistedState state;
  const std::wstring path = WindowStatePath();
  if (path.empty()) {
    return state;
  }
  FILE* file = nullptr;
  if (_wfopen_s(&file, path.c_str(), L"r") != 0 || file == nullptr) {
    return state;
  }
  int width = 0;
  int height = 0;
  int maximized = 0;
  if (::fscanf_s(file, "%d %d %d", &width, &height, &maximized) >= 2) {
    if (width >= kBaseWidth && height >= kBaseHeight) {
      state.size = Size(static_cast<unsigned int>(width),
                        static_cast<unsigned int>(height));
    }
    state.maximized = maximized == 1;
  }
  std::fclose(file);
  return state;
}

bool Win32Window::Show() {
  return ShowWindow(window_handle_, start_maximized_ ? SW_MAXIMIZE
                                                     : SW_SHOWNORMAL) != 0;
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
      // Let Flutter own the whole client area. When maximized, keep the window
      // inside the monitor work area so the taskbar stays visible; the top bar
      // then sits on the very top edge of that client area.
      if (wparam == TRUE) {
        if (IsZoomed(hwnd)) {
          auto* params = reinterpret_cast<NCCALCSIZE_PARAMS*>(lparam);
          HMONITOR monitor = MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST);
          MONITORINFO info{};
          info.cbSize = sizeof(info);
          if (GetMonitorInfo(monitor, &info)) {
            params->rgrc[0] = info.rcWork;
            return 0;
          }
        }
        return 0;
      }
      break;

    case WM_NCHITTEST:
      // The Flutter child forwards edge hits here (HTTRANSPARENT). Report the
      // native sizing hit value so Windows owns the drag; WM_SIZING then keeps
      // the aspect ratio.
      return HitTestResizeEdge(hwnd, lparam);

    case WM_GETMINMAXINFO: {
      // Minimum size is the base window; there is no upper limit, so dragging
      // to any size (and Snap) stays available.
      auto* info = reinterpret_cast<MINMAXINFO*>(lparam);
      const double dpr = GetDpiForWindow(hwnd) / 96.0;
      if (dpr > 0.0) {
        info->ptMinTrackSize.x = Scale(kBaseWidth, dpr);
        info->ptMinTrackSize.y = Scale(kBaseHeight, dpr);
        return 0;
      }
      break;
    }

    case WM_SIZING: {
      // Lock interactive resizing to the base ratio. A maximized window is
      // exempt: Flutter centers a scaled base canvas inside it instead.
      if (!IsZoomed(hwnd)) {
        const double dpr = GetDpiForWindow(hwnd) / 96.0;
        if (dpr > 0.0) {
          ConstrainAspectRect(reinterpret_cast<RECT*>(lparam),
                              static_cast<UINT>(wparam),
                              Scale(kBaseWidth, dpr), Scale(kBaseHeight, dpr));
          return TRUE;
        }
      }
      break;
    }

    case WM_ENTERSIZEMOVE:
      g_interactive_resize = true;
      g_resize_during_drag = false;
      break;

    case WM_EXITSIZEMOVE: {
      g_interactive_resize = false;
      // Deliver the final size to the engine exactly once. WM_SIZE messages
      // sent during the drag were swallowed by ChildResizeProc, so the engine
      // is still laid out at the pre-drag size until this call.
      if (g_resize_during_drag && child_content_ != nullptr) {
        g_resize_during_drag = false;
        RECT rect = GetClientArea();
        SendMessage(child_content_, WM_SIZE,
                    IsZoomed(hwnd) ? SIZE_MAXIMIZED : SIZE_RESTORED,
                    MAKELPARAM(rect.right - rect.left,
                               rect.bottom - rect.top));
      }
      SaveWindowState(hwnd);
      break;
    }

    case WM_DESTROY:
      SaveWindowState(hwnd);
      window_handle_ = nullptr;
      Destroy();
      if (quit_on_close_) {
        PostQuitMessage(0);
      }
      return 0;

    case WM_DPICHANGED: {
      // Windows suggests a rect at the new DPI. Keep its center but reapply the
      // base ratio so a DPI move never leaves a non-standard aspect ratio.
      auto* suggested = reinterpret_cast<RECT*>(lparam);
      RECT corrected = *suggested;
      ConstrainAspectRect(&corrected, WMSZ_BOTTOMRIGHT,
                          Scale(kBaseWidth, LOWORD(wparam) / 96.0),
                          Scale(kBaseHeight, LOWORD(wparam) / 96.0));
      SetWindowPos(hwnd, nullptr, corrected.left, corrected.top,
                   corrected.right - corrected.left,
                   corrected.bottom - corrected.top,
                   SWP_NOZORDER | SWP_NOACTIVATE);
      SaveWindowState(hwnd);
      return 0;
    }

    case WM_SIZE: {
      // Ignore the zero-sized client reported while minimizing: resizing the
      // child here would make Flutter relayout cards and replay animations
      // when the window is restored.
      if (wparam == SIZE_MINIMIZED) {
        return 0;
      }
      const bool now_maximized = IsZoomed(hwnd) != FALSE;
      if (now_maximized != maximized_) {
        maximized_ = now_maximized;
        OnMaximizedChanged(maximized_);
      }
      RECT rect = GetClientArea();
      if (child_content_ != nullptr) {
        MoveWindow(child_content_, rect.left, rect.top, rect.right - rect.left,
                   rect.bottom - rect.top, FALSE);
      }
      // During a corner drag WM_SIZE fires every mouse move. Writing the file
      // there would hit disk hundreds of times; WM_EXITSIZEMOVE stores the
      // final size instead.
      if (!g_interactive_resize) {
        SaveWindowState(hwnd);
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

void Win32Window::Destroy() {
  OnDestroy();

  if (window_handle_) {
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

void Win32Window::InstallChildResizeHook(HWND child) {
  if (child == nullptr || g_original_child_proc != nullptr) {
    return;
  }
  g_original_child_proc = reinterpret_cast<WNDPROC>(SetWindowLongPtr(
      child, GWLP_WNDPROC, reinterpret_cast<LONG_PTR>(&ChildResizeProc)));
}

RECT Win32Window::GetClientArea() {
  RECT frame;
  GetClientRect(window_handle_, &frame);
  return frame;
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
