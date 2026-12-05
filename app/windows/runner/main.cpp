#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <flutter_windows.h>
#include <timeapi.h>
#include <windows.h>

#include <algorithm>
#include <string>
#include <vector>

#include "flutter_window.h"
#include "utils.h"

namespace {

// Window grid: one block is 32 logical pixels. Only two sizes exist:
// small 33 x 20 and large 43 x 25.
constexpr int kSmallWindowWidth = 33 * 32;
constexpr int kSmallWindowHeight = 20 * 32;
constexpr int kLargeWindowWidth = 43 * 32;
constexpr int kLargeWindowHeight = 25 * 32;

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  // Ask for a 1 ms system timer. Without it every timer the engine and the
  // window animation rely on (vsync wake-ups, SetTimer ticks) lands on the
  // default 15.6 ms granularity, so the preset window animation steps unevenly
  // no matter how the interpolation is written.
  timeBeginPeriod(1);

  // Single instance: a shortcut click focuses the running window instead of
  // starting a second copy (which would double the background music).
  HANDLE instance_mutex =
      ::CreateMutexW(nullptr, FALSE, L"FGSteam_Flutter_SingleInstance");
  const bool already_running =
      instance_mutex != nullptr && ::GetLastError() == ERROR_ALREADY_EXISTS;
  if (already_running) {
    HWND existing = ::FindWindowW(nullptr, L"FGSteam");
    if (existing != nullptr) {
      if (::IsIconic(existing)) {
        ::ShowWindow(existing, SW_RESTORE);
      } else {
        ::ShowWindow(existing, SW_SHOW);
      }
      ::SetForegroundWindow(existing);
    }
    ::CloseHandle(instance_mutex);
    timeEndPeriod(1);
    ::CoUninitialize();
    return EXIT_SUCCESS;
  }

  flutter::DartProject project(L"data");
  std::vector<std::string> command_line_arguments = GetCommandLineArguments();
  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);

  // Start at one of the two fixed presets, centered on the primary work area.
  Win32Window::Point origin(10, 10);
  bool large = true;
  int saved_w = 0;
  int saved_h = 0;
  if (Win32Window::LoadSavedWindowSize(&saved_w, &saved_h)) {
    // Older builds could store arbitrary sizes. Round the saved size to the
    // nearest of the two supported presets instead of restoring it verbatim.
    large = saved_w > (kSmallWindowWidth + kLargeWindowWidth) / 2;
  }
  const int window_w = large ? kLargeWindowWidth : kSmallWindowWidth;
  const int window_h = large ? kLargeWindowHeight : kSmallWindowHeight;
  Win32Window::Size size(static_cast<unsigned int>(window_w),
                         static_cast<unsigned int>(window_h));
  POINT point{0, 0};
  HMONITOR monitor = ::MonitorFromPoint(point, MONITOR_DEFAULTTOPRIMARY);
  MONITORINFO info{};
  info.cbSize = sizeof(info);
  if (::GetMonitorInfo(monitor, &info)) {
    const UINT dpi = FlutterDesktopGetDpiForMonitor(monitor);
    const double scale = dpi / 96.0;
    const double work_width = (info.rcWork.right - info.rcWork.left) / scale;
    const double work_height = (info.rcWork.bottom - info.rcWork.top) / scale;
    origin = Win32Window::Point(
        static_cast<unsigned int>(
            info.rcWork.left / scale + (work_width - window_w) / 2),
        static_cast<unsigned int>(
            info.rcWork.top / scale + (work_height - window_h) / 2));
  }

  if (!window.Create(L"FGSteam", origin, size)) {
    if (instance_mutex != nullptr) {
      ::CloseHandle(instance_mutex);
    }
    timeEndPeriod(1);
    ::CoUninitialize();
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  if (instance_mutex != nullptr) {
    ::CloseHandle(instance_mutex);
  }
  timeEndPeriod(1);
  ::CoUninitialize();
  return EXIT_SUCCESS;
}
