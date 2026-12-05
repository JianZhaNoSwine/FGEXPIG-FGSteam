#ifndef RUNNER_OPENING_VIDEO_PLAYER_H_
#define RUNNER_OPENING_VIDEO_PLAYER_H_

#include <windows.h>

#include <mfapi.h>
#include <mfplay.h>
#include <wrl/client.h>

#include <atomic>
#include <string>


class OpeningVideoPlayer;

class OpeningVideoCallback : public IMFPMediaPlayerCallback {
 public:
  explicit OpeningVideoCallback(HWND notify_window)
      : notify_window_(notify_window) {}

  STDMETHODIMP QueryInterface(REFIID riid, void** ppv) override;
  STDMETHODIMP_(ULONG) AddRef() override;
  STDMETHODIMP_(ULONG) Release() override;
  void OnMediaPlayerEvent(MFP_EVENT_HEADER* event_header) override;

  void Attach(IMFPMediaPlayer* player);

 private:
  ~OpeningVideoCallback() = default;

  std::atomic<ULONG> refs_{1};
  std::atomic<IMFPMediaPlayer*> player_{nullptr};
  HWND notify_window_ = nullptr;
};

// Renders the bundled opening video into a child window above the Flutter view.
class OpeningVideoPlayer {
 public:
  OpeningVideoPlayer() = default;
  ~OpeningVideoPlayer();

  OpeningVideoPlayer(const OpeningVideoPlayer&) = delete;
  OpeningVideoPlayer& operator=(const OpeningVideoPlayer&) = delete;

  void Initialize(HWND parent);
  void Play(const std::wstring& uri);
  void Stop();
  void Hide();
  bool TickFade();
  void Resize(const RECT& client);

 private:
  void CreateHost();
  void DestroyHost();

  HWND parent_ = nullptr;
  HWND host_ = nullptr;
  bool initialized_ = false;
  OpeningVideoCallback* callback_ = nullptr;
  Microsoft::WRL::ComPtr<IMFPMediaPlayer> player_;
  bool visible_ = false;
};

#endif  // RUNNER_OPENING_VIDEO_PLAYER_H_
