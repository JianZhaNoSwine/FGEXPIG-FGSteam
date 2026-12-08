#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/encodable_value.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>

#include <memory>
#include <string>

#include "bg_music_player.h"
#include "opening_video_player.h"
#include "plugin_webview.h"
#include "win32_window.h"

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  void OnMaximizedChanged(bool maximized) override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

 private:
  // Tracked here instead of relying on window_manager's event bridge, which
  // does not reliably deliver minimize/blur to the app on this runner.
  bool minimized_ = false;

  // Native offline report on WM_CLOSE: Dart passes the current Supabase
  // endpoint/key/token here, so the report can be sent synchronously before
  // the Flutter engine is torn down.
  std::string presence_exit_url_;
  std::string presence_exit_key_;
  std::string presence_exit_token_;
  void SendPresenceExitOffline();

  // Activity background music streamed from the official website.
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      audio_channel_;

  // Dart <-> native window channel: maximized state query/toggle and state
  // transition notifications.
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      window_channel_;

  // Plugin page WebView2 host, driven by Dart through fgsteam/plugin.
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      plugin_channel_;
  PluginWebView plugin_webview_;

  BgMusicPlayer music_;
  BgMusicPlayer menu_music_;
  OpeningVideoPlayer opening_video_;

  // Fortune one-shot effect: duck both background players with a 1s
  // fade-out / fade-in so the sound effect is always clearly audible.
  enum class DuckPhase { kIdle, kFadeOut, kPlaying, kFadeIn };
  DuckPhase duck_phase_ = DuckPhase::kIdle;
  int duck_ticks_ = 0;
  float duck_music_volume_ = 0.85f;
  float duck_menu_volume_ = 0.85f;
  void TickEffectDuck();
  void StopEffect();
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
