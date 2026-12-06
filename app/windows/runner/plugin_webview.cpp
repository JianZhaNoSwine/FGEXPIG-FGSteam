#include "plugin_webview.h"

#include <cmath>
#include <string>
#include <wrl/event.h>

namespace {

// Suppress the native WebView2 context menu so plugin pages never show the
// browser's right-click menu.
class ContextMenuGuard : public Microsoft::WRL::RuntimeClass<
    Microsoft::WRL::RuntimeClassFlags<Microsoft::WRL::ClassicCom>,
    ICoreWebView2ContextMenuRequestedEventHandler> {
 public:
  HRESULT STDMETHODCALLTYPE Invoke(
      ICoreWebView2* /*sender*/,
      ICoreWebView2ContextMenuRequestedEventArgs* args) override {
    args->put_Handled(TRUE);
    return S_OK;
  }
};

std::wstring ToFileUri(const std::wstring& path) {
  std::wstring uri = L"file:///";
  for (const wchar_t ch : path) {
    uri.push_back(ch == L'\\' ? L'/' : ch);
  }
  return uri;
}

std::wstring PluginUserDataFolder() {
  wchar_t app_data[MAX_PATH] = {0};
  const DWORD size = GetEnvironmentVariableW(L"APPDATA", app_data, MAX_PATH);
  if (size == 0 || size >= MAX_PATH) {
    return L"";
  }
  // Browser cache belongs to the plugin subsystem: keep it inside plugins,
  // where the plugin scanner explicitly ignores the webview2-cache folder.
  return std::wstring(app_data) + L"\\FGSteam\\plugins\\webview2-cache";
}

int HexDigit(wchar_t ch) {
  if (ch >= L'0' && ch <= L'9') return ch - L'0';
  if (ch >= L'a' && ch <= L'f') return ch - L'a' + 10;
  if (ch >= L'A' && ch <= L'F') return ch - L'A' + 10;
  return -1;
}

// Decode a JSON string literal from WebMessageAsJson into the original text.
// The plugin protocol embeds JSON patches inside the message, so a plain
// unquote would leave escaped quotes that Dart cannot parse.
std::wstring DecodeJsonString(const wchar_t* json) {
  if (json == nullptr) return L"";
  const std::wstring value(json);
  if (value.size() < 2 || value.front() != L'"' || value.back() != L'"') {
    return value;
  }
  std::wstring out;
  out.reserve(value.size());
  for (size_t i = 1; i + 1 < value.size(); ++i) {
    const wchar_t ch = value[i];
    if (ch != L'\\') {
      out.push_back(ch);
      continue;
    }
    if (++i >= value.size() - 1) break;
    switch (value[i]) {
      case L'"': out.push_back(L'"'); break;
      case L'\\': out.push_back(L'\\'); break;
      case L'/': out.push_back(L'/'); break;
      case L'b': out.push_back(L'\b'); break;
      case L'f': out.push_back(L'\f'); break;
      case L'n': out.push_back(L'\n'); break;
      case L'r': out.push_back(L'\r'); break;
      case L't': out.push_back(L'\t'); break;
      case L'u': {
        // Four hex digits must fit before the closing quote.
        if (i + 5 >= value.size()) break;
        int code = 0;
        for (int j = 1; j <= 4; ++j) {
          const int digit = HexDigit(value[i + j]);
          if (digit < 0) {
            code = -1;
            break;
          }
          code = code * 16 + digit;
        }
        if (code >= 0) {
          out.push_back(static_cast<wchar_t>(code));
          i += 4;
        }
        break;
      }
      default: out.push_back(value[i]); break;
    }
  }
  return out;
}

std::string WideToUtf8(const std::wstring& wide) {
  if (wide.empty()) return std::string();
  const int size = WideCharToMultiByte(CP_UTF8, 0, wide.data(),
                                       static_cast<int>(wide.size()), nullptr,
                                       0, nullptr, nullptr);
  if (size <= 0) return std::string();
  std::string utf8(static_cast<size_t>(size), '\0');
  WideCharToMultiByte(CP_UTF8, 0, wide.data(), static_cast<int>(wide.size()),
                      utf8.data(), size, nullptr, nullptr);
  return utf8;
}

}  // namespace

PluginWebView::PluginWebView() {
  const HRESULT co = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
  // S_OK and S_FALSE both increment the count and need one CoUninitialize.
  co_initialized_ = SUCCEEDED(co);
}

PluginWebView::~PluginWebView() {
  if (webview_) {
    webview_->Stop();
  }
  webview_.Reset();
  controller_.Reset();
  environment_.Reset();
  if (container_ != nullptr) {
    DestroyWindow(container_);
    container_ = nullptr;
  }
  if (co_initialized_) {
    CoUninitialize();
  }
}

bool PluginWebView::Ensure(HWND parent) {
  if (ready_ || container_ != nullptr) {
    return true;
  }
  parent_ = parent;
  if (parent_ == nullptr) {
    return false;
  }
  // Keep the container a normal HWND. Making it layered hides the WebView2
  // child content (the STATIC background shows as a white slab instead).
  // Opacity is applied to the WebView2 child window instead.
  container_ = CreateWindowExW(
      0, L"STATIC", nullptr,
      WS_CHILD | WS_CLIPCHILDREN | WS_CLIPSIBLINGS, 0, 0, 0, 0,
      parent_, nullptr, GetModuleHandle(nullptr), nullptr);
  if (container_ == nullptr) {
    return false;
  }

  const std::wstring user_data = PluginUserDataFolder();
  const wchar_t* user_data_arg = user_data.empty() ? nullptr : user_data.c_str();
  const HRESULT hr = CreateCoreWebView2EnvironmentWithOptions(
      nullptr, user_data_arg, nullptr,
      Microsoft::WRL::Callback<
          ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler>(
          [this](HRESULT result, ICoreWebView2Environment* env) -> HRESULT {
            OnEnvironmentCreated(result, env);
            return S_OK;
          })
          .Get());
  return SUCCEEDED(hr);
}

void PluginWebView::OnEnvironmentCreated(HRESULT result,
                                         ICoreWebView2Environment* env) {
  if (FAILED(result) || env == nullptr) {
    return;
  }
  environment_ = env;
  const HRESULT hr = environment_->CreateCoreWebView2Controller(
      container_,
      Microsoft::WRL::Callback<
          ICoreWebView2CreateCoreWebView2ControllerCompletedHandler>(
          [this](HRESULT controller_result,
                 ICoreWebView2Controller* controller) -> HRESULT {
            OnControllerCreated(controller_result, controller);
            return S_OK;
          })
          .Get());
  if (FAILED(hr)) {
    ready_ = false;
  }
}

void PluginWebView::OnControllerCreated(HRESULT result,
                                        ICoreWebView2Controller* controller) {
  if (FAILED(result) || controller == nullptr) {
    return;
  }
  controller_ = controller;
  if (FAILED(controller_->get_CoreWebView2(webview_.GetAddressOf()))) {
    return;
  }

  // Web messages are the only channel from plugin pages to the native host.
  // Enable them explicitly instead of relying on SDK defaults.
  Microsoft::WRL::ComPtr<ICoreWebView2Settings> settings;
  if (SUCCEEDED(webview_->get_Settings(settings.GetAddressOf()))) {
    settings->put_IsScriptEnabled(TRUE);
    settings->put_IsWebMessageEnabled(TRUE);
  }

  Microsoft::WRL::ComPtr<ICoreWebView2Controller3> controller3;
  if (SUCCEEDED(controller_->QueryInterface(IID_PPV_ARGS(
                    controller3.GetAddressOf())))) {
    controller3->put_DefaultBackgroundColor(COREWEBVIEW2_COLOR{0, 0, 0, 0});
  }

  // Native context-menu guard (CSS alone is not reliable on all builds).
  // add_ContextMenuRequested lives on ICoreWebView2_11 in this SDK.
  Microsoft::WRL::ComPtr<ICoreWebView2_11> webview11;
  if (SUCCEEDED(webview_->QueryInterface(IID_PPV_ARGS(webview11.GetAddressOf()))) &&
      SUCCEEDED(Microsoft::WRL::MakeAndInitialize<ContextMenuGuard>(
          context_menu_handler_.GetAddressOf()))) {
    webview11->add_ContextMenuRequested(context_menu_handler_.Get(),
                                        &context_menu_token_);
  }

  // Bridge window.ipc.postMessage from plugin pages to Dart. Keep the
  // callback alive in a member: WebView2 holds the raw pointer after
  // registration, so a temporary Callback would dangle.
  message_handler_ = Microsoft::WRL::Callback<
      ICoreWebView2WebMessageReceivedEventHandler>(
      [this](ICoreWebView2* /*sender*/,
             ICoreWebView2WebMessageReceivedEventArgs* args) -> HRESULT {
        LPWSTR raw = nullptr;
        // WebMessageAsJson is a JSON string literal. Decode its escapes so
        // embedded prompt patches reach Dart as valid JSON instead of a
        // backslash-escaped blob.
        if (SUCCEEDED(args->get_WebMessageAsJson(&raw)) && raw != nullptr) {
          std::wstring wide = DecodeJsonString(raw);
          CoTaskMemFree(raw);
          if (message_callback_) {
            // WideCharToMultiByte handles surrogate pairs (emoji) correctly;
            // the previous manual 3-byte encoder only covered the BMP.
            message_callback_(WideToUtf8(wide));
          }
        }
        return S_OK;
      });
  webview_->add_WebMessageReceived(message_handler_.Get(), &message_token_);

  // Inject host styling: no text selection and no context menu anywhere in
  // plugin pages. Corners are clipped by a GDI region in ApplyBounds, so the
  // page only needs to keep its own background flush with the card.
  webview_->AddScriptToExecuteOnDocumentCreated(
      L"(function(){var s=document.createElement('style');"
      L"s.textContent='*{user-select:none!important;"
      L"-webkit-user-select:none!important;-webkit-touch-callout:none!important;}"
      L"input,textarea{user-select:text!important;-webkit-user-select:text!important;}"
      L"html{margin:0!important;background:#464649!important;}"
      L"body{margin:0!important;overflow:hidden!important;}';"
      L"(document.head||document.documentElement).appendChild(s);"
      L"document.addEventListener('contextmenu',"
      L"function(e){e.preventDefault();return false;},true);"
      L"window.ipc={postMessage:function(m){"
      L"window.chrome.webview.postMessage(String(m));}};"
      // Mirror every localStorage write into the owning plugin folder. The
      // plugin folder name is derived from the page URL, so a single shared
      // file:// origin still keeps each plugin's data in its own directory.
      L"try{var p=window.Storage&&window.Storage.prototype;"
      L"if(p&&!window.__fgsteamRawSet){"
      L"window.__fgsteamRawSet=p.setItem;"
      L"window.__fgsteamRawRemove=p.removeItem;"
      L"window.__fgsteamRawClear=p.clear;"
      L"var emit=function(r){var s=location.pathname.split('/');"
      L"var id=s.length>=2?decodeURIComponent(s[s.length-2]):'';"
      L"if(id&&window.ipc)window.ipc.postMessage('fgsteam-data:'+id+':'+r);};"
      L"p.setItem=function(k,v){window.__fgsteamRawSet.call(this,k,String(v));"
      L"emit('set:'+encodeURIComponent(k)+':'+encodeURIComponent(String(v)));};"
      L"p.removeItem=function(k){window.__fgsteamRawRemove.call(this,k);"
      L"emit('remove:'+encodeURIComponent(k));};"
      L"p.clear=function(){emit('clear');window.__fgsteamRawClear.call(this);};"
      L"}}catch(e){}"
      L"})();",
      nullptr);

  // The WebView2 child HWND is the only surface we can fade without hiding
  // the page. Keep the container visible at all times while a page is open;
  // hiding it made WebView2 stop painting and later show a blank slab.
  webview_window_ = GetWindow(container_, GW_CHILD);
  if (webview_window_ != nullptr) {
    const LONG_PTR style =
        GetWindowLongPtrW(webview_window_, GWL_EXSTYLE) | WS_EX_LAYERED;
    SetWindowLongPtrW(webview_window_, GWL_EXSTYLE, style);
    SetLayeredWindowAttributes(webview_window_, 0, 0, LWA_ALPHA);
  }
  ready_ = true;
  ApplyBounds();
  NavigatePending();
}

void PluginWebView::ApplyBounds() {
  if (container_ == nullptr) {
    return;
  }
  SetWindowPos(container_, HWND_TOP, x_, y_, width_, height_,
               SWP_NOACTIVATE | SWP_NOOWNERZORDER);
  // Clip the HWND to the small-card radius (StoreCardRadius.value = 12px).
  // The layered child drops per-pixel alpha, so CSS-only corners disappear;
  // a GDI region is the reliable way to keep the rounded shape. Only apply it
  // once real bounds are known - a region on 0x0 hides the WebView permanently.
  if (width_ > 1 && height_ > 1) {
    const int diameter =
        static_cast<int>(std::lround(24.0 * scale_ * ui_scale_));
    HRGN region =
        CreateRoundRectRgn(0, 0, width_ + 1, height_ + 1, diameter, diameter);
    if (region != nullptr) {
      if (SetWindowRgn(container_, region, TRUE) == 0) {
        DeleteObject(region);
      }
    }
  }
  if (controller_ != nullptr && width_ > 0 && height_ > 0) {
    RECT bounds = {0, 0, width_, height_};
    controller_->put_Bounds(bounds);
  }
}

void PluginWebView::NavigatePending() {
  if (!ready_ || webview_ == nullptr || pending_path_.empty()) {
    return;
  }
  if (pending_path_ == current_path_) {
    return;
  }
  const std::wstring entry = pending_path_ + L"\\index.html";
  webview_->Navigate(ToFileUri(entry).c_str());
  current_path_ = pending_path_;
}

void PluginWebView::Show(const std::wstring& path, int x, int y, int width,
                         int height, double scale, double ui_scale) {
  if (container_ == nullptr) {
    return;
  }
  scale_ = scale;
  ui_scale_ = ui_scale > 0.0 ? ui_scale : 1.0;
  x_ = static_cast<int>(std::lround(x * scale));
  y_ = static_cast<int>(std::lround(y * scale));
  width_ = static_cast<int>(std::lround(width * scale));
  height_ = static_cast<int>(std::lround(height * scale));
  if (width_ < 1) {
    width_ = 1;
  }
  if (height_ < 1) {
    height_ = 1;
  }
  pending_path_ = path;
  ApplyBounds();
  // Keep the container visible so WebView2 keeps painting; the child window's
  // layered alpha (driven by SetAlpha) controls what is actually shown.
  ShowWindow(container_, SW_SHOW);
  NavigatePending();
}

void PluginWebView::EnsureLayeredChild() {
  if (webview_window_ != nullptr || container_ == nullptr) {
    return;
  }
  webview_window_ = GetWindow(container_, GW_CHILD);
  if (webview_window_ == nullptr) {
    return;
  }
  const LONG_PTR style =
      GetWindowLongPtrW(webview_window_, GWL_EXSTYLE) | WS_EX_LAYERED;
  SetWindowLongPtrW(webview_window_, GWL_EXSTYLE, style);
}

void PluginWebView::SetAlpha(double alpha) {
  if (alpha < 0.0) {
    alpha = 0.0;
  }
  if (alpha > 1.0) {
    alpha = 1.0;
  }
  last_alpha_ = alpha;
  ApplyAlpha();
}

void PluginWebView::ApplyAlpha() {
  EnsureLayeredChild();
  if (webview_window_ == nullptr) {
    return;
  }
  // Never hide the container here: a hidden WebView2 stops painting and comes
  // back blank. Full transparency is enough to reveal the Flutter overlay.
  const double alpha = offline_ ? 0.0 : last_alpha_;
  const BYTE value = static_cast<BYTE>(std::lround(alpha * 255.0));
  SetLayeredWindowAttributes(webview_window_, 0, value, LWA_ALPHA);
  // A fully transparent layered window still receives mouse hits; make it
  // transparent to input while offline so clicks reach the Flutter overlay.
  const LONG_PTR style = GetWindowLongPtrW(webview_window_, GWL_EXSTYLE);
  const LONG_PTR wanted =
      offline_ ? (style | WS_EX_TRANSPARENT)
               : (style & ~static_cast<LONG_PTR>(WS_EX_TRANSPARENT));
  if (wanted != style) {
    SetWindowLongPtrW(webview_window_, GWL_EXSTYLE, wanted);
  }
}

void PluginWebView::SetOffline(bool offline) {
  if (offline_ == offline) {
    return;
  }
  offline_ = offline;
  ApplyAlpha();
}

void PluginWebView::Hide() {
  SetAlpha(0.0);
  if (container_ != nullptr) {
    ShowWindow(container_, SW_HIDE);
  }
}

void PluginWebView::EvaluateScript(const std::string& script) {
  if (webview_ == nullptr || script.empty()) return;
  const int size = MultiByteToWideChar(CP_UTF8, 0, script.data(),
                                       static_cast<int>(script.size()),
                                       nullptr, 0);
  if (size <= 0) return;
  std::wstring wide(static_cast<size_t>(size), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, script.data(),
                      static_cast<int>(script.size()), wide.data(), size);
  webview_->ExecuteScript(wide.c_str(), nullptr);
}
