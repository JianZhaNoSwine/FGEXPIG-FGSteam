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

// Window grid: one block is 32 logical pixels. The 33 x 20 base size is both
// the default and the minimum; every interactive resize keeps this ratio.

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

  // Ask for a 1 ms system timer. Without it the engine's frame wake-ups and
  // the in-app animation timers land on the default 15.6 ms granularity, which
  // makes continuous resize and video fades visibly uneven.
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

  // Restore the last windowed size and maximized state. The file is written
  // by the native window on resize, maximize/restore and shutdown.
  const Win32Window::PersistedState saved = Win32Window::LoadPersistedState();
  window.SetStartMaximized(saved.maximized);

  Win32Window::Point origin(10, 10);
  int window_w = static_cast<int>(saved.size.width);
  int window_h = static_cast<int>(saved.size.height);
  POINT point{0, 0};
  HMONITOR monitor = ::MonitorFromPoint(point, MONITOR_DEFAULTTOPRIMARY);
  MONITORINFO info{};
  info.cbSize = sizeof(info);
  if (::GetMonitorInfo(monitor, &info)) {
    const UINT dpi = FlutterDesktopGetDpiForMonitor(monitor);
    const double scale = dpi / 96.0;
    const double work_width = (info.rcWork.right - info.rcWork.left) / scale;
    const double work_height = (info.rcWork.bottom - info.rcWork.top) / scale;
    window_w = std::min(
        window_w,
        std::max(Win32Window::kBaseWidth, static_cast<int>(work_width)));
    window_h = std::min(
        window_h,
        std::max(Win32Window::kBaseHeight, static_cast<int>(work_height)));
    origin = Win32Window::Point(
        static_cast<unsigned int>(
            info.rcWork.left / scale + (work_width - window_w) / 2),
        static_cast<unsigned int>(
            info.rcWork.top / scale + (work_height - window_h) / 2));
  }
  const Win32Window::Size size(static_cast<unsigned int>(window_w),
                               static_cast<unsigned int>(window_h));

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
