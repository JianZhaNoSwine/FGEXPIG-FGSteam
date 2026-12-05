#ifndef RUNNER_BG_MUSIC_PLAYER_H_
#define RUNNER_BG_MUSIC_PLAYER_H_

#include <windows.h>

#include <mfapi.h>
#include <mfplay.h>
#include <wrl/client.h>

#include <atomic>
#include <mutex>
#include <string>

// Media Foundation (MFPlay) audio-only player with playlist-style looping.
class BgMusicPlayer;

class BgMusicCallback : public IMFPMediaPlayerCallback {
 public:
  BgMusicCallback(HWND notify_window, UINT replay_message,
                  std::recursive_mutex* mutex,
                  const std::wstring* current_uri)
      : notify_window_(notify_window),
        replay_message_(replay_message),
        mutex_(mutex),
        current_uri_(current_uri) {}

  STDMETHODIMP QueryInterface(REFIID riid, void** ppv) override;
  STDMETHODIMP_(ULONG) AddRef() override;
  STDMETHODIMP_(ULONG) Release() override;
  void OnMediaPlayerEvent(MFP_EVENT_HEADER* event_header) override;

  void Attach(IMFPMediaPlayer* player);

 private:
  ~BgMusicCallback() = default;

  std::atomic<ULONG> refs_{1};
  std::atomic<IMFPMediaPlayer*> player_{nullptr};
  HWND notify_window_ = nullptr;
  UINT replay_message_ = 0;
  std::recursive_mutex* mutex_ = nullptr;
  // Drops stale async creation results when tracks switch quickly.
  const std::wstring* current_uri_ = nullptr;
};

class BgMusicPlayer {
 public:
  BgMusicPlayer() = default;
  ~BgMusicPlayer();

  BgMusicPlayer(const BgMusicPlayer&) = delete;
  BgMusicPlayer& operator=(const BgMusicPlayer&) = delete;

  void Initialize(HWND window, UINT replay_message);
  void Shutdown();

  HRESULT Play(const std::wstring& url);
  void Replay();
  void Stop();
  void Pause();
  void SetVolume(float volume);
  float volume() const { return volume_; }

 private:
  bool initialized_ = false;
  HWND window_ = nullptr;
  UINT replay_message_ = 0;
  std::wstring current_uri_;
  float volume_ = 0.85f;
  BgMusicCallback* callback_ = nullptr;
  Microsoft::WRL::ComPtr<IMFPMediaPlayer> player_;
  std::recursive_mutex mutex_;
};

#endif  // RUNNER_BG_MUSIC_PLAYER_H_
