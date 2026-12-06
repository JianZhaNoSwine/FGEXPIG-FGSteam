#ifndef RUNNER_PLUGIN_WEBVIEW_H_
#define RUNNER_PLUGIN_WEBVIEW_H_

#include <windows.h>

#include <WebView2.h>
#include <wrl/client.h>

#include <functional>
#include <string>

// Hosts a WebView2 instance inside a child HWND of the Flutter window.
// Dart drives geometry and opacity through fgsteam/plugin so the embedded
// plugin page follows the plugin card during the one-shot transition.
class PluginWebView {
 public:
  PluginWebView();
  ~PluginWebView();

  PluginWebView(const PluginWebView&) = delete;
  PluginWebView& operator=(const PluginWebView&) = delete;

  // Callback invoked with the raw message string posted by plugin pages via
  // window.ipc.postMessage (forwarded to Dart by FlutterWindow).
  using MessageCallback = std::function<void(const std::string&)>;
  void SetMessageCallback(MessageCallback callback) {
    message_callback_ = std::move(callback);
  }

  bool Ensure(HWND parent);
  void Show(const std::wstring& path, int x, int y, int width, int height,
            double scale, double ui_scale);
  void SetAlpha(double alpha);
  // While the offline overlay is active, force the native WebView transparent
  // and ignore Dart-side alpha updates, otherwise this sibling HWND would stay
  // above the Flutter overlay and remain interactive.
  void SetOffline(bool offline);
  void Hide();
  // Evaluate a JavaScript expression in the current page (used to deliver
  // host protocol replies back into plugin pages).
  void EvaluateScript(const std::string& script);

 private:
  void OnEnvironmentCreated(HRESULT result, ICoreWebView2Environment* env);
  void OnControllerCreated(HRESULT result, ICoreWebView2Controller* controller);
  void EnsureLayeredChild();
  void ApplyAlpha();
  void ApplyBounds();
  void NavigatePending();

  HWND parent_ = nullptr;
  HWND container_ = nullptr;
  HWND webview_window_ = nullptr;
  bool co_initialized_ = false;
  bool ready_ = false;

  Microsoft::WRL::ComPtr<ICoreWebView2Environment> environment_;
  Microsoft::WRL::ComPtr<ICoreWebView2Controller> controller_;
  Microsoft::WRL::ComPtr<ICoreWebView2> webview_;
  Microsoft::WRL::ComPtr<ICoreWebView2ContextMenuRequestedEventHandler>
      context_menu_handler_;
  EventRegistrationToken context_menu_token_{};

  MessageCallback message_callback_;
  Microsoft::WRL::ComPtr<ICoreWebView2WebMessageReceivedEventHandler>
      message_handler_;
  EventRegistrationToken message_token_{};

  std::wstring pending_path_;
  std::wstring current_path_;
  int x_ = 0;
  int y_ = 0;
  int width_ = 0;
  int height_ = 0;
  double scale_ = 1.0;
  // Flutter canvas scale; keeps the rounded corners proportional when the
  // app window is larger than the base canvas.
  double ui_scale_ = 1.0;
  // Last alpha requested by Dart. While offline only the effective alpha is
  // forced to zero; reconnect restores it without interrupting animations.
  double last_alpha_ = 0.0;
  bool offline_ = false;
};

#endif  // RUNNER_PLUGIN_WEBVIEW_H_
