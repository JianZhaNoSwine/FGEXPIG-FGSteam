#include "opening_video_player.h"

#include <algorithm>
#include <cwchar>

namespace {

constexpr const wchar_t kVideoHostClass[] = L"FGSteamOpeningVideoHost";
constexpr UINT kVideoEndedMessage = WM_APP + 5;
ATOM EnsureHostClass() {
  static ATOM atom = 0;
  if (atom == 0) {
    WNDCLASS window_class{};
    window_class.hCursor = LoadCursor(nullptr, IDC_ARROW);
    window_class.lpszClassName = kVideoHostClass;
    window_class.style = CS_HREDRAW | CS_VREDRAW;
    window_class.hInstance = GetModuleHandle(nullptr);
    window_class.hbrBackground =
        reinterpret_cast<HBRUSH>(GetStockObject(BLACK_BRUSH));
    window_class.lpfnWndProc = DefWindowProc;
    atom = RegisterClass(&window_class);
  }
  return atom;
}

// Height (physical px) reserved for the shared Flutter top bar at the top of the
// window. The video is placed below it so the whole video stays visible instead
// of being cut by a hole.
int TopBarHeight(HWND hwnd) {
  const double dpr = GetDpiForWindow(hwnd) / 96.0;
  const int bar = static_cast<int>(56 * dpr + 0.5);
  return bar > 0 ? bar : 0;
}

}  // namespace

STDMETHODIMP OpeningVideoCallback::QueryInterface(REFIID riid, void** ppv) {
  if (ppv == nullptr) {
    return E_POINTER;
  }
  if (riid == __uuidof(IUnknown) ||
      riid == __uuidof(IMFPMediaPlayerCallback)) {
    *ppv = static_cast<IMFPMediaPlayerCallback*>(this);
    AddRef();
    return S_OK;
  }
  *ppv = nullptr;
  return E_NOINTERFACE;
}

STDMETHODIMP_(ULONG) OpeningVideoCallback::AddRef() {
  return ++refs_;
}

STDMETHODIMP_(ULONG) OpeningVideoCallback::Release() {
  const ULONG count = --refs_;
  if (count == 0) {
    delete this;
  }
  return count;
}

void OpeningVideoCallback::Attach(IMFPMediaPlayer* player) {
  player_.store(player);
}

void OpeningVideoCallback::OnMediaPlayerEvent(MFP_EVENT_HEADER* event_header) {
  if (event_header == nullptr) {
    return;
  }
  IMFPMediaPlayer* player = player_.load();
  if (player == nullptr) {
    return;
  }
  switch (event_header->eEventType) {
    case MFP_EVENT_TYPE_MEDIAITEM_CREATED: {
      auto* created =
          reinterpret_cast<MFP_MEDIAITEM_CREATED_EVENT*>(event_header);
      if (created->pMediaItem != nullptr) {
        player->SetMediaItem(created->pMediaItem);
      }
      break;
    }
    case MFP_EVENT_TYPE_MEDIAITEM_SET:
      player->Play();
      break;
    case MFP_EVENT_TYPE_PLAYBACK_ENDED:
    case MFP_EVENT_TYPE_ERROR:
      if (notify_window_ != nullptr) {
        PostMessage(notify_window_, kVideoEndedMessage, 0, 0);
      }
      break;
    default:
      break;
  }
}

OpeningVideoPlayer::~OpeningVideoPlayer() {
  Stop();
  if (callback_ != nullptr) {
    callback_->Release();
    callback_ = nullptr;
  }
  if (initialized_) {
    MFShutdown();
    initialized_ = false;
  }
}

void OpeningVideoPlayer::Initialize(HWND parent) {
  if (initialized_ || parent == nullptr) {
    return;
  }
  if (FAILED(MFStartup(MF_VERSION))) {
    return;
  }
  parent_ = parent;
  callback_ = new OpeningVideoCallback(parent);
  initialized_ = true;
}

void OpeningVideoPlayer::CreateHost() {
  if (host_ != nullptr || parent_ == nullptr) {
    return;
  }
  if (EnsureHostClass() == 0) {
    return;
  }
  RECT client{};
  GetClientRect(parent_, &client);
  const int width = client.right - client.left;
  const int height = client.bottom - client.top;
  const int bar = TopBarHeight(parent_);
  const int video_h = height > bar ? height - bar : height;
  host_ = CreateWindowExW(
      WS_EX_LAYERED | WS_EX_NOACTIVATE, kVideoHostClass, L"",
      WS_CHILD | WS_VISIBLE | WS_CLIPSIBLINGS, 0, bar, width, video_h, parent_,
      nullptr, GetModuleHandle(nullptr), nullptr);
  if (host_ != nullptr) {
    SetLayeredWindowAttributes(host_, 0, 255, LWA_ALPHA);
    SetWindowPos(host_, HWND_TOP, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_SHOWWINDOW);
    visible_ = true;
  }
}

void OpeningVideoPlayer::DestroyHost() {
  if (host_ != nullptr) {
    DestroyWindow(host_);
    host_ = nullptr;
  }
}

void OpeningVideoPlayer::Play(const std::wstring& uri) {
  if (!initialized_ || parent_ == nullptr) {
    return;
  }
  Stop();
  CreateHost();
  if (host_ == nullptr) {
    return;
  }
  if (callback_ == nullptr) {
    callback_ = new OpeningVideoCallback(parent_);
  }
  const HRESULT create_result = MFPCreateMediaPlayer(
      nullptr, FALSE, MFP_OPTION_NONE, callback_, host_, &player_);
  if (FAILED(create_result) || !player_) {
    DestroyHost();
    return;
  }
  callback_->Attach(player_.Get());
  player_->SetVolume(1.0f);
  Microsoft::WRL::ComPtr<IMFPMediaItem> item;
  const HRESULT item_result =
      player_->CreateMediaItemFromURL(uri.c_str(), FALSE, 0, &item);
  if (FAILED(item_result)) {
    Stop();
  }
}

void OpeningVideoPlayer::Stop() {
  if (callback_ != nullptr) {
    callback_->Attach(nullptr);
  }
  if (player_) {
    player_->Stop();
    player_->ClearMediaItem();
    player_.Reset();
  }
  DestroyHost();
}

void OpeningVideoPlayer::Hide() {
  if (host_ != nullptr) {
    ShowWindow(host_, SW_HIDE);
    visible_ = false;
  }
}

bool OpeningVideoPlayer::TickFade() {
  if (!visible_ || !player_ || host_ == nullptr) {
    return false;
  }
  PROPVARIANT position;
  PROPVARIANT duration;
  PropVariantInit(&position);
  PropVariantInit(&duration);
  const HRESULT position_result =
      player_->GetPosition(MFP_POSITIONTYPE_100NS, &position);
  const HRESULT duration_result =
      player_->GetDuration(MFP_POSITIONTYPE_100NS, &duration);
  if (FAILED(position_result) || FAILED(duration_result)) {
    PropVariantClear(&position);
    PropVariantClear(&duration);
    return true;
  }
  const double total = static_cast<double>(duration.hVal.QuadPart);
  const double current = static_cast<double>(position.hVal.QuadPart);
  PropVariantClear(&position);
  PropVariantClear(&duration);
  if (total <= 0.0) {
    return true;
  }
  const double progress = std::clamp(current / total, 0.0, 1.0);
  if (progress <= 0.5) {
    SetLayeredWindowAttributes(host_, 0, 255, LWA_ALPHA);
    return true;
  }
  // Fade out smoothly over the second half, updated every frame.
  const double t = std::clamp((progress - 0.5) / 0.5, 0.0, 1.0);
  const double smooth = t * t * (3 - 2 * t);
  const int alpha = static_cast<int>((1.0 - smooth) * 255.0);
  SetLayeredWindowAttributes(host_, 0, static_cast<BYTE>(alpha), LWA_ALPHA);
  return progress < 0.999;
}

void OpeningVideoPlayer::Resize(const RECT& client) {
  if (host_ == nullptr) {
    return;
  }
  const int width = client.right - client.left;
  const int height = client.bottom - client.top;
  const int bar = TopBarHeight(parent_);
  const int video_h = height > bar ? height - bar : height;
  MoveWindow(host_, 0, bar, width, video_h, TRUE);
}
