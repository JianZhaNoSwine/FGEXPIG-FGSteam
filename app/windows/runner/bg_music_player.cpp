#include "bg_music_player.h"

STDMETHODIMP BgMusicCallback::QueryInterface(REFIID riid, void** ppv) {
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

STDMETHODIMP_(ULONG) BgMusicCallback::AddRef() {
  return ++refs_;
}

STDMETHODIMP_(ULONG) BgMusicCallback::Release() {
  const ULONG count = --refs_;
  if (count == 0) {
    delete this;
  }
  return count;
}

void BgMusicCallback::OnMediaPlayerEvent(MFP_EVENT_HEADER* event_header) {
  if (event_header == nullptr || mutex_ == nullptr) {
    return;
  }
  std::lock_guard<std::recursive_mutex> lock(*mutex_);
  IMFPMediaPlayer* player = player_.load();
  if (player == nullptr) {
    return;
  }
  switch (event_header->eEventType) {
    case MFP_EVENT_TYPE_MEDIAITEM_CREATED: {
      // CreateMediaItemFromURL is asynchronous: the item arrives here.
      auto* created =
          reinterpret_cast<MFP_MEDIAITEM_CREATED_EVENT*>(event_header);
      if (created->pMediaItem != nullptr) {
        // Drop stale items: only the most recently requested track may play.
        bool current = false;
        LPWSTR url = nullptr;
        if (SUCCEEDED(created->pMediaItem->GetURL(&url)) && url != nullptr) {
          current = current_uri_ != nullptr && !current_uri_->empty() &&
                    *current_uri_ == url;
          CoTaskMemFree(url);
        }
        if (current) {
          player->SetMediaItem(created->pMediaItem);
        }
      }
      break;
    }
    case MFP_EVENT_TYPE_MEDIAITEM_SET:
      player->Play();
      break;
    case MFP_EVENT_TYPE_PLAYBACK_ENDED:
      // Restart from the UI thread to avoid racing the event callback.
      if (notify_window_ != nullptr && replay_message_ != 0) {
        PostMessage(notify_window_, replay_message_, 0, 0);
      }
      break;
    default:
      break;
  }
}

void BgMusicCallback::Attach(IMFPMediaPlayer* player) {
  if (mutex_ != nullptr) {
    std::lock_guard<std::recursive_mutex> lock(*mutex_);
    player_.store(player);
    return;
  }
  player_.store(player);
}

BgMusicPlayer::~BgMusicPlayer() {
  Shutdown();
}

void BgMusicPlayer::Initialize(HWND window, UINT replay_message) {
  if (initialized_) {
    return;
  }
  if (FAILED(MFStartup(MF_VERSION))) {
    return;
  }
  window_ = window;
  replay_message_ = replay_message;
  callback_ = new BgMusicCallback(window, replay_message, &mutex_,
                                  &current_uri_);
  const HRESULT create_result = MFPCreateMediaPlayer(
      nullptr, FALSE, MFP_OPTION_NONE, callback_, window_, &player_);
  if (FAILED(create_result) || !player_) {
    callback_->Release();
    callback_ = nullptr;
    MFShutdown();
    return;
  }
  callback_->Attach(player_.Get());
  player_->SetVolume(volume_);
  initialized_ = true;
}

void BgMusicPlayer::Replay() {
  std::lock_guard<std::recursive_mutex> lock(mutex_);
  if (!current_uri_.empty()) {
    const std::wstring uri = current_uri_;
    current_uri_.clear();
    Play(uri);
  }
}

void BgMusicPlayer::Shutdown() {
  if (callback_ != nullptr) {
    callback_->Attach(nullptr);
  }
  if (player_) {
    player_->Stop();
    player_->ClearMediaItem();
    player_.Reset();
  }
  if (callback_ != nullptr) {
    callback_->Release();
    callback_ = nullptr;
  }
  if (initialized_) {
    MFShutdown();
    initialized_ = false;
  }
}

HRESULT BgMusicPlayer::Play(const std::wstring& url) {
  std::lock_guard<std::recursive_mutex> lock(mutex_);
  if (!initialized_ || !player_) {
    return E_FAIL;
  }
  current_uri_ = url;
  player_->Stop();
  player_->ClearMediaItem();
  Microsoft::WRL::ComPtr<IMFPMediaItem> item;
  player_->SetVolume(volume_);
  // Asynchronous creation: the item is delivered via MEDIAITEM_CREATED,
  // then MEDIAITEM_SET starts playback.
  const HRESULT create_item =
      player_->CreateMediaItemFromURL(url.c_str(), FALSE, 0, &item);
  return create_item;
}

void BgMusicPlayer::Stop() {
  std::lock_guard<std::recursive_mutex> lock(mutex_);
  current_uri_.clear();
  if (!player_) {
    return;
  }
  player_->Stop();
  player_->ClearMediaItem();
}

void BgMusicPlayer::Pause() {
  std::lock_guard<std::recursive_mutex> lock(mutex_);
  if (player_) {
    player_->Pause();
  }
}

void BgMusicPlayer::SetVolume(float volume) {
  std::lock_guard<std::recursive_mutex> lock(mutex_);
  volume_ = volume;
  if (player_) {
    player_->SetVolume(volume);
  }
}
