#ifndef RUNNER_WIN32_WINDOW_H_
#define RUNNER_WIN32_WINDOW_H_

#include <windows.h>

#include <functional>
#include <memory>
#include <string>

// A class abstraction for a high DPI-aware Win32 Window. Intended to be
// inherited from by classes that wish to specialize with custom
// rendering and input handling
class Win32Window {
 public:
  struct Point {
    unsigned int x;
    unsigned int y;
    Point(unsigned int x, unsigned int y) : x(x), y(y) {}
  };

  struct Size {
    unsigned int width;
    unsigned int height;
    Size(unsigned int width, unsigned int height)
        : width(width), height(height) {}
  };

  Win32Window();
  virtual ~Win32Window();

  // Creates a win32 window with |title| that is positioned and sized using
  // |origin| and |size|. New windows are created on the default monitor. Window
  // sizes are specified to the OS in physical pixels, hence to ensure a
  // consistent size this function will scale the inputted width and height as
  // as appropriate for the default monitor. The window is invisible until
  // |Show| is called. Returns true if the window was created successfully.
  bool Create(const std::wstring& title, const Point& origin, const Size& size);

  // Show the current window. Returns true if the window was successfully shown.
  bool Show();

  // Release OS resources associated with window.
  void Destroy();

  // Inserts |content| into the window tree.
  void SetChildContent(HWND content);

  // Returns the backing Window handle to enable clients to set icon and other
  // window properties. Returns nullptr if the window has been destroyed.
  HWND GetHandle();

  // If true, closing this window will quit the application.
  void SetQuitOnClose(bool quit_on_close);

  // Return a RECT representing the bounds of the current client area.
  RECT GetClientArea();

  // Loads the last preset (small/large) saved on a previous run. The saved
  // value is a logical window size; callers must round it to one of the two
  // fixed presets. Returns false when there is no valid saved size.
  static bool LoadSavedWindowSize(int* width, int* height);

  // Switch to the fixed small (33 x 20 blocks) or large (43 x 25 blocks)
  // window. Only these two sizes exist; user resizing is disabled.
  void AnimateToPreset(bool large);

  // True when the current intent is the large preset.
  bool IsLargePreset() const { return preset_large_; }

  // Dart acknowledges that the controls have been hidden for |sequence|. Only
  // then does the animation clock start, so the window never moves while the
  // real UI is still on screen.
  void AcknowledgePresetFrame(int sequence);

 protected:
  // Processes and route salient window messages for mouse handling,
  // size change and DPI. Delegates handling of these to member overloads that
  // inheriting classes can handle.
  virtual LRESULT MessageHandler(HWND window,
                                 UINT const message,
                                 WPARAM const wparam,
                                 LPARAM const lparam) noexcept;

  // Called when CreateAndShow is called, allowing subclass window-related
  // setup. Subclasses should return false if setup fails.
  virtual bool OnCreate();

  // Called when Destroy is called.
  virtual void OnDestroy();

  // Called once at the start of a preset animation. Dart hides the controls
  // and echoes |sequence| back through AcknowledgePresetFrame; only after that
  // ack does the native side start moving the window.
  //
  // There is deliberately no per-frame viewport message: the page background
  // stays in the tree during the animation and simply fills the new client
  // area on every step, so nothing has to be painted on top of it.
  virtual void OnPresetResizeBegin(int sequence) {}

  // Called once at the end of a preset animation so Dart can show the controls
  // again.
  virtual void OnPresetResizeEnd() {}

  // Called when the active preset changes (including immediately on start),
  // so the custom caption button can show the correct large/windowed icon.
  virtual void OnPresetChanged(bool large) {}

 private:
  friend class WindowClassRegistrar;

  // OS callback called by message pump. Handles the WM_NCCREATE message which
  // is passed when the non-client area is being created and enables automatic
  // non-client DPI scaling so that the non-client area automatically
  // responds to changes in DPI. All other messages are handled by
  // MessageHandler.
  static LRESULT CALLBACK WndProc(HWND const window,
                                  UINT const message,
                                  WPARAM const wparam,
                                  LPARAM const lparam) noexcept;

  // Retrieves a class instance pointer for |window|
  static Win32Window* GetThisFromHandle(HWND const window) noexcept;

  // Update the window frame's theme to match the system theme.
  static void UpdateTheme(HWND const window);

  bool quit_on_close_ = false;

  // window handle for top level window.
  HWND window_handle_ = nullptr;

  // window handle for hosted content.
  HWND child_content_ = nullptr;

  // Fixed preset state. The Flutter child always tracks the client area, so
  // every step of the animation is a plain window resize: the engine renders
  // the real page background at the new size and the desktop compositor
  // stretches the previous frame by the (tiny) step delta until it arrives.
  // The child is never enlarged beyond the window, because resizing it out to
  // the work area made the compositor squeeze that oversized surface into the
  // final client rect for one frame at the end of every switch.
  bool preset_resizing_ = false;
  bool preset_large_ = true;
  bool preset_prepared_ = false;
  int preset_sequence_ = 0;
  ULONGLONG preset_start_ms_ = 0;
  ULONGLONG preset_last_step_ms_ = 0;
  RECT preset_from_{};
  RECT preset_to_{};

  // Animation tick on the window timer: ack timeout, hard stop and a pacing
  // fallback. The normal pacing comes from the multimedia timer.
  void TickPresetResize();
  void StopPresetResize();
  void FinishPresetResize();

  // Compute the eased rect for the current time and apply it.
  void StepPresetResize();

  // Multimedia timer callback. Runs on a winmm thread and only posts
  // kPresetStepMessage, so the step itself always happens on the platform
  // thread's message loop.
  static void CALLBACK PresetStepTimerProc(UINT id, UINT message,
                                           DWORD_PTR user, DWORD_PTR, DWORD_PTR);

  // Step pacer. A periodic multimedia timer is used instead of WM_TIMER
  // because WM_TIMER is a generated, lowest-priority message: while the window
  // is busy resizing (WM_SIZE + engine bookkeeping every step) it is only
  // delivered every other period, halving the animation to ~30 fps.
  UINT preset_step_timer_ = 0;
  void StartPresetStepTimer();
  void StopPresetStepTimer();
};

// Posted by the step pacer. The step is always executed from the platform
// thread's message loop, never from a timer thread or an engine callback.
constexpr UINT kPresetStepMessage = WM_APP + 0x51;

#endif  // RUNNER_WIN32_WINDOW_H_
