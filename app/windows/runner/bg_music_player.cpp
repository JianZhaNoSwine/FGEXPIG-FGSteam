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

// MFPlay MFP_POSITIONTYPE_100NS requires a signed LARGE_INTEGER (VT_I8 / hVal)
// for both GetPosition and SetPosition.
static void SetPositionHns(IMFPMediaPlayer* player, double seconds) {
  PROPVARIANT position;
  PropVariantInit(&position);
  position.vt = VT_I8;
  position.hVal.QuadPart =
      static_cast<LONGLONG>(seconds * 10000000.0);
  player->SetPosition(MFP_POSITIONTYPE_100NS, &position);
  PropVariantClear(&position);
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
    case MFP_EVENT_TYPE_PLAY:
      // Seek as soon as the player confirms it entered the playing state.
      if (pending_start_ != nullptr && *pending_start_ > 0.0) {
        SetPositionHns(player, *pending_start_);
      }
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
                                  &current_uri_, &pending_start_);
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
  if (current_uri_.empty()) {
    return;
  }
  last_seek_seconds_ = -1.0;
  const std::wstring uri = current_uri_;
  current_uri_.clear();
  if (loop_start_ >= 0.0 || loop_end_ >= 0.0) {
    // First round already finished: loop from mop (or 0) to med (or end).
    in_loop_ = true;
    Play(uri, loop_start_ >= 0.0 ? loop_start_ : 0.0);
  } else {
    in_loop_ = false;
    Play(uri, 0.0);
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

HRESULT BgMusicPlayer::Play(const std::wstring& url, double start) {
  std::lock_guard<std::recursive_mutex> lock(mutex_);
  if (!initialized_ || !player_) {
    return E_FAIL;
  }
  current_uri_ = url;
  pending_start_ = start > 0.0 ? start : 0.0;
  pending_seek_ = start > 0.0;
  pending_seek_sec_ = pending_start_;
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
  pending_start_ = 0.0;
  pending_seek_ = false;
  pending_seek_sec_ = 0.0;
  in_loop_ = false;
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

double BgMusicPlayer::positionSeconds() {
  std::lock_guard<std::recursive_mutex> lock(mutex_);
  if (!initialized_ || !player_) {
    return -1.0;
  }
  PROPVARIANT value;
  PropVariantInit(&value);
  double seconds = -1.0;
  if (SUCCEEDED(player_->GetPosition(MFP_POSITIONTYPE_100NS, &value)) &&
      value.vt == VT_I8) {
    seconds = static_cast<double>(value.hVal.QuadPart) / 10000000.0;
  }
  PropVariantClear(&value);
  return seconds;
}

double BgMusicPlayer::durationSeconds() {
  std::lock_guard<std::recursive_mutex> lock(mutex_);
  if (!initialized_ || !player_) {
    return -1.0;
  }
  PROPVARIANT value;
  PropVariantInit(&value);
  double seconds = -1.0;
  // GetDuration returns VT_UI8 / uhVal (unlike GetPosition's VT_I8 / hVal).
  if (SUCCEEDED(player_->GetDuration(MFP_POSITIONTYPE_100NS, &value)) &&
      value.vt == VT_UI8) {
    seconds = static_cast<double>(value.uhVal.QuadPart) / 10000000.0;
  }
  PropVariantClear(&value);
  return seconds;
}

double BgMusicPlayer::activeProgressPercent() {
  const double position = positionSeconds();
  const double duration = durationSeconds();
  if (position < 0.0 || duration <= 0.0) {
    return -1.0;
  }
  double start = 0.0;
  double end = duration;
  if (in_loop_) {
    start = loop_start_ >= 0.0 ? loop_start_ : 0.0;
    end = loop_end_ >= 0.0 ? loop_end_ : duration;
    if (end <= start) end = duration;
  }
  const double percent = (position - start) / (end - start);
  if (percent < 0.0) return 0.0;
  if (percent > 1.0) return 1.0;
  return percent;
}

void BgMusicPlayer::SeekPercent(double percent) {
  const double duration = durationSeconds();
  if (duration <= 0.0) {
    return;
  }
  double start = 0.0;
  double end = duration;
  if (in_loop_) {
    start = loop_start_ >= 0.0 ? loop_start_ : 0.0;
    end = loop_end_ >= 0.0 ? loop_end_ : duration;
    if (end <= start) end = duration;
  }
  const double clamped = percent < 0.0 ? 0.0 : (percent > 1.0 ? 1.0 : percent);
  SeekUser(start + (end - start) * clamped);
}

double BgMusicPlayer::previewSeekDelta(double deltaSeconds) {
  const double position = positionSeconds();
  const double duration = durationSeconds();
  if (position < 0.0 || duration <= 0.0) {
    return -1.0;
  }
  double start = 0.0;
  double end = duration;
  if (in_loop_) {
    start = loop_start_ >= 0.0 ? loop_start_ : 0.0;
    end = loop_end_ >= 0.0 ? loop_end_ : duration;
    if (end <= start) end = duration;
  }
  const double target = position + deltaSeconds;
  if (target < start || target > end) {
    return -1.0;
  }
  return (target - start) / (end - start);
}

void BgMusicPlayer::SeekDelta(double deltaSeconds) {
  const double position = positionSeconds();
  const double duration = durationSeconds();
  if (position < 0.0 || duration <= 0.0) {
    return;
  }
  double start = 0.0;
  double end = duration;
  if (in_loop_) {
    start = loop_start_ >= 0.0 ? loop_start_ : 0.0;
    end = loop_end_ >= 0.0 ? loop_end_ : duration;
    if (end <= start) end = duration;
  }
  const double target = position + deltaSeconds;
  if (target < start || target > end) {
    Replay();
    return;
  }
  SeekUser(target);
}

void BgMusicPlayer::SeekUser(double seconds) {
  std::lock_guard<std::recursive_mutex> lock(mutex_);
  if (!initialized_ || !player_) {
    return;
  }
  // Issue one seek, then poll GetPosition until MFPlay confirms it.
  // Repeating SetPosition too quickly supersedes the pending seek.
  SetPositionHns(player_.Get(), seconds);
  pending_seek_ = true;
  pending_seek_sec_ = seconds;
  seek_checks_ = 0;
}

void BgMusicPlayer::SetLoopRange(double start, double end) {
  std::lock_guard<std::recursive_mutex> lock(mutex_);
  loop_start_ = start;
  loop_end_ = end;
  in_loop_ = false;
  pending_seek_ = false;
  seek_checks_ = 0;
}

bool BgMusicPlayer::SeekTo(double seconds) {
  if (!player_) {
    return false;
  }
  SetPositionHns(player_.Get(), seconds);
  // SetPosition completes asynchronously; confirm via GetPosition.
  if (positionSeconds() >= seconds - 0.6) {
    last_seek_seconds_ = seconds;
    return true;
  }
  return false;
}

bool BgMusicPlayer::CheckLoopEnd() {
  std::lock_guard<std::recursive_mutex> lock(mutex_);
  if (!initialized_ || !player_) {
    return false;
  }
  if (pending_seek_) {
    if (positionSeconds() >= pending_seek_sec_ - 0.6) {
      pending_seek_ = false;
      seek_checks_ = 0;
      last_seek_seconds_ = pending_seek_sec_;
      return true;
    }
    // Retry once after 3 seconds if the first seek was rejected.
    seek_checks_++;
    if (seek_checks_ >= 30) {
      seek_checks_ = 0;
      SetPositionHns(player_.Get(), pending_seek_sec_);
    }
    return false;
  }
  if (!in_loop_ || loop_end_ < 0.0) {
    return false;
  }
  const double seconds = positionSeconds();
  if (seconds < 0.0 || seconds < loop_end_) {
    return false;
  }
  const double start = loop_start_ >= 0.0 ? loop_start_ : 0.0;
  return SeekTo(start);
}
