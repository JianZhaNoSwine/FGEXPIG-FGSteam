#ifndef RUNNER_PLUGIN_HOST_H_
#define RUNNER_PLUGIN_HOST_H_

#include <windows.h>

#include <cstdint>
#include <functional>
#include <map>
#include <string>
#include <vector>

// Style and content of a single live-tip text layer.
struct LiveTipPrompt {
  int64_t id = 0;
  std::wstring text;
  std::wstring font;
  int size = 32;
  DWORD color = 0xFFFFFF;  // 0x00RRGGBB
  bool bold = false;
  bool italic = false;
  bool underline = false;
  bool strike = false;
  std::wstring align = L"left";
  double opacity = 0.55;
};

struct CursorState {
  bool active = false;
  int size = 32;
};

// Renders live-tip prompts as always-on-top layered windows. Every prompt
// owns one window, so the layers stay visible even when FGSteam is minimized.
class LiveTipOverlay {
 public:
  ~LiveTipOverlay();

  // Reconcile visible layers with the latest plugin state.
  void Update(bool enabled, bool draggable,
              const std::vector<LiveTipPrompt>& prompts);

  // Store the dragged position of a layer.
  void RememberPosition(int64_t id, int x, int y);

  // Destroy every layer (used on app shutdown).
  void Shutdown();

  // Edit the prompt in place inside its own tip window.
  void BeginEdit(int64_t id);

  // Finish an in-place edit, saving the text when |save| is true.
  void EndEdit(int64_t id, bool save);

  // Resize the in-place editor and its tip layer when wrapped text grows.
  void ResizeEdit(int64_t id, int width, int height);

  // Called by the native editor when the user saves an edit.
  void NotifyEdit(int64_t id, const std::wstring& text) {
    if (edit_callback_) edit_callback_(id, text);
  }

  // Invoked with (prompt id, edited text) when the native editor is saved.
  void SetEditCallback(
      std::function<void(int64_t, const std::wstring&)> callback) {
    edit_callback_ = std::move(callback);
  }

 private:
  struct Layer {
    HWND hwnd = nullptr;
    std::wstring render_key;
    POINT position = {0, 0};
    SIZE size = {0, 0};
    bool positioned = false;
  };

  bool enabled_ = false;
  bool draggable_ = true;
  int64_t editing_id_ = 0;
  std::map<int64_t, Layer> layers_;
  std::vector<LiveTipPrompt> prompts_;
  std::function<void(int64_t, const std::wstring&)> edit_callback_;

  void DestroyLayer(int64_t id);
};

// Native host capabilities used by plugin pages: Windows cursor scheme
// replacement (the "猪标" plugin) and the live-tip overlay window.
class PluginHost {
 public:
  static PluginHost& Instance();

  // Apply the cursor scheme described by plugin.json (cursor.files mapping).
  bool ApplyCursor(const std::wstring& plugin_dir, int size);
  // Restore the cursor scheme captured before ApplyCursor.
  bool RestoreCursor();
  // Current owner and OS cursor size.
  CursorState GetCursorState(const std::wstring& plugin_dir) const;
  // Change only the OS cursor size; returns the applied size.
  int SetCursorSize(int size);
  // Show, restyle or hide the live-tip overlay with the given prompts.
  void SetLiveTip(bool enabled, bool draggable,
                  const std::vector<LiveTipPrompt>& prompts);
  // Open a URL in the default browser.
  void OpenUrl(const std::string& url);

  // Native editor callback access for the Flutter window to subscribe.
  void SetEditCallback(
      std::function<void(int64_t, const std::wstring&)> callback) {
    overlay_.SetEditCallback(std::move(callback));
  }

 private:
  PluginHost() = default;
  ~PluginHost() = default;
  PluginHost(const PluginHost&) = delete;
  PluginHost& operator=(const PluginHost&) = delete;

  LiveTipOverlay overlay_;
};

#endif  // RUNNER_PLUGIN_HOST_H_
