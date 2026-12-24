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
                  const std::wstring* current_uri,
                  const double* pending_start)
      : notify_window_(notify_window),
        replay_message_(replay_message),
        mutex_(mutex),
        current_uri_(current_uri),
        pending_start_(pending_start) {}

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
  const double* pending_start_ = nullptr;
};

class BgMusicPlayer {
 public:
  BgMusicPlayer() = default;
  ~BgMusicPlayer();

  BgMusicPlayer(const BgMusicPlayer&) = delete;
  BgMusicPlayer& operator=(const BgMusicPlayer&) = delete;

  void Initialize(HWND window, UINT replay_message);
  void Shutdown();

  HRESULT Play(const std::wstring& url, double start = 0.0);
  void Replay();
  void Stop();
  void Pause();
  void SetVolume(float volume);
  float volume() const { return volume_; }
  // Current playback position in seconds; -1 when unavailable.
  double positionSeconds();
  double durationSeconds();
  // Progress mapped to the active range: full track on round 1, loop range from round 2.
  double activeProgressPercent();
  bool inLoop() const { return in_loop_; }
  void SeekPercent(double percent);
  // Delta-based wheel seek in seconds; out-of-range rolls into the next round.
  double previewSeekDelta(double deltaSeconds);
  void SeekDelta(double deltaSeconds);
  // User-initiated seek: clears any pending loop-start seek.
  void SeekUser(double seconds);
  double lastSeekSeconds() const { return last_seek_seconds_; }
  // Manual seamless loop range: -1 means no boundary.
  void SetLoopRange(double start, double end);
  double loopStartSeconds() const { return loop_start_; }
  // Returns true when the current position crossed loop_end_ and was seeked back.
  bool CheckLoopEnd();
  // Seek with verification; returns true only when GetPosition confirms it.
  bool SeekTo(double seconds);

 private:
  bool initialized_ = false;
  HWND window_ = nullptr;
  UINT replay_message_ = 0;
  std::wstring current_uri_;
  float volume_ = 0.85f;
  double loop_start_ = -1.0;
  double loop_end_ = -1.0;
  double pending_start_ = 0.0;
  bool pending_seek_ = false;
  double pending_seek_sec_ = 0.0;
  double last_seek_seconds_ = -1.0;
  int seek_checks_ = 0;
  bool in_loop_ = false;
  BgMusicCallback* callback_ = nullptr;
  Microsoft::WRL::ComPtr<IMFPMediaPlayer> player_;
  std::recursive_mutex mutex_;
};

#endif  // RUNNER_BG_MUSIC_PLAYER_H_
