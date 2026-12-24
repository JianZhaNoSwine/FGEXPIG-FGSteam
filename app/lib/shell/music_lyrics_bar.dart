import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:window_manager/legacy.dart';

import '../activities/activity_music.dart';
import '../activities/music_lyrics.dart';
import '../help/app_updater.dart';
import '../help/cache_downloader.dart';
import '../local_settings.dart';
import '../theme/grid.dart';
import '../theme/motion.dart';
import '../theme/palette.dart';
import '../theme/typography.dart';

/// 顶栏最顶一行中间 14 格的 MP3 内嵌歌词：粉色极小字号、超长末尾省略。
/// 双语歌词两行显示（第一行原文、第二行译文），否则单行；无歌词不显示。
/// 切句时原文向上滚动，译文先直接消失再逐字打字出现（AI 文本效果）。
/// 鼠标悬停在歌词区中间 5 格内即显示白色进度条；滚轮可调节音乐进度：每格 ±20 秒，
/// 滚出当前区间即视为滚过并进入下一轮，停下 0.5 秒（与底栏刻度滚轮一致）后统一提交。
/// 绿色（App 更新）/粉色（资源缓存）进度条出现时立即隐藏、完全淡出后才显示，
/// 避免与进度条重叠。
class MusicLyricsBar extends StatefulWidget {
  const MusicLyricsBar({super.key});

  @override
  State<MusicLyricsBar> createState() => _MusicLyricsBarState();
}

class _MusicLyricsBarState extends State<MusicLyricsBar>
    with SingleTickerProviderStateMixin {
  // 极小字号行高 12px：两行紧贴，避免在 1 格高的顶栏里留出大空隙。
  static const double _lineHeight = FgType.tiny * 1.2;
  static const Duration _typeInterval = Duration(milliseconds: 35);
  static const Duration _seekScrollDelay = Duration(milliseconds: 500);

  Timer? _delay;
  Timer? _typeTimer;
  Timer? _seekTimer;
  late bool _visible = LocalSettings.topBarLyrics.value && !_progressVisible;
  bool _progressWasVisible = false;

  MusicLyricLine? _line;
  MusicLyricLine? _previousLine;
  String _typedText = '';

  double? _seekPercent;
  int _wheelSteps = 0;
  int _previewToken = 0;
  bool _rollOver = false;
  bool _hovering = false;

  late final AnimationController _scrollCtrl = AnimationController(
    vsync: this,
    duration: FgMotion.of(260),
  )..addListener(() {
      if (mounted) setState(() {});
    });

  bool get _progressVisible {
    final cache = CacheDownloader.progress.value;
    return AppUpdater.progress.value.running ||
        (cache.running && cache.total > 0);
  }

  @override
  void initState() {
    super.initState();
    AppUpdater.progress.addListener(_sync);
    CacheDownloader.progress.addListener(_sync);
    LocalSettings.topBarLyrics.addListener(_sync);
    ActivityMusic.currentLyric.addListener(_onLyricChanged);
    ActivityMusic.progress.addListener(_onProgressChanged);
    _line = ActivityMusic.currentLyric.value;
    if (_line != null) _startTyping(_line!.translation);
    _scrollCtrl.value = 1;
    _progressWasVisible = _progressVisible;
  }

  void _sync() {
    final progressVisible = _progressVisible;
    final justCleared = _progressWasVisible && !progressVisible;
    _progressWasVisible = progressVisible;
    // 开关默认关闭：未开启或下载进度条可见时均不显示歌词。
    if (!LocalSettings.topBarLyrics.value || progressVisible) {
      _delay?.cancel();
      _delay = null;
      _cancelSeek();
      if (_visible) setState(() => _visible = false);
    } else if (!_visible && _delay == null) {
      if (justCleared) {
        // 进度条有 160ms 淡出动画，等其完全消失后再显示歌词。
        _delay = Timer(const Duration(milliseconds: 180), () {
          _delay = null;
          if (!mounted) return;
          _sync();
        });
      } else {
        setState(() => _visible = true);
      }
    }
  }

  void _cancelSeek() {
    _seekTimer?.cancel();
    _seekTimer = null;
    _previewToken++;
    _seekPercent = null;
    _rollOver = false;
    _wheelSteps = 0;
  }

  void _onPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || !_visible || _progressVisible) return;
    final delta = event.scrollDelta.dy.abs() > event.scrollDelta.dx.abs()
        ? event.scrollDelta.dy
        : event.scrollDelta.dx;
    if (delta.abs() < 0.5) return;
    // 每格 20 秒；累计 0.5 秒后统一提交，滚出区间则进入下一轮。
    _wheelSteps += delta > 0 ? 1 : -1;
    final steps = _wheelSteps;
    final token = ++_previewToken;
    setState(() {
      _rollOver = false;
      _seekPercent = ActivityMusic.progress.value;
    });
    unawaited(() async {
      final percent = await ActivityMusic.previewSeekDelta(steps * 20.0);
      if (!mounted || token != _previewToken) return;
      setState(() {
        _rollOver = percent < 0;
        _seekPercent = _rollOver ? 1.0 : percent;
      });
    }());
    _seekTimer?.cancel();
    _seekTimer = Timer(_seekScrollDelay, () {
      _seekTimer = null;
      _previewToken++;
      if (!mounted) return;
      // 提交瞬间先锁定乐观进度，避免进度条从预览值回跳到旧进度再涨回。
      ActivityMusic.progress.value =
          _rollOver ? 0.0 : (_seekPercent ?? ActivityMusic.progress.value);
      _seekPercent = null;
      _rollOver = false;
      _wheelSteps = 0;
      setState(() {});
      unawaited(ActivityMusic.seekDelta(steps * 20.0));
    });
  }

  void _onProgressChanged() {
    if (_hovering && _seekPercent == null && mounted) setState(() {});
  }

  void _onLyricChanged() {
    final next = ActivityMusic.currentLyric.value;
    if (next == _line) return;
    setState(() {
      _previousLine = _line;
      _line = next;
    });
    if (next != null) {
      if (_previousLine != null) {
        _scrollCtrl.value = 0;
        _scrollCtrl.animateTo(1, curve: Curves.easeOutCubic);
      } else {
        _scrollCtrl.value = 1;
      }
    }
    // 译文直接消失，再逐字出现；无译文则保持清空。
    _startTyping(next?.translation);
  }

  void _startTyping(String? translation) {
    _typeTimer?.cancel();
    _typeTimer = null;
    if (translation == null || translation.isEmpty) {
      if (_typedText.isNotEmpty) setState(() => _typedText = '');
      return;
    }
    final chars = translation.characters.toList();
    var index = 0;
    setState(() => _typedText = '');
    _typeTimer = Timer.periodic(_typeInterval, (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      index++;
      setState(() => _typedText = chars.take(index).join());
      if (index >= chars.length) timer.cancel();
    });
  }

  @override
  void dispose() {
    _delay?.cancel();
    _typeTimer?.cancel();
    _seekTimer?.cancel();
    AppUpdater.progress.removeListener(_sync);
    CacheDownloader.progress.removeListener(_sync);
    LocalSettings.topBarLyrics.removeListener(_sync);
    ActivityMusic.currentLyric.removeListener(_onLyricChanged);
    ActivityMusic.progress.removeListener(_onProgressChanged);
    _scrollCtrl.dispose();
    super.dispose();
  }

  TextStyle get _style => FgText.regular(
        fontSize: FgType.tiny,
        height: 1.0,
        color: Palette.accent,
      );

  Widget _centeredLine(String text) => SizedBox(
        width: FgGrid.cell * 14,
        height: _lineHeight,
        child: Center(
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: _style,
          ),
        ),
      );

  Widget _originalRow() {
    final t = _scrollCtrl.value;
    final previous = t < 1 ? _previousLine : null;
    return ClipRect(
      child: SizedBox(
        width: FgGrid.cell * 14,
        height: _lineHeight,
        child: Stack(
          children: [
            if (previous != null && previous.original.isNotEmpty)
              Transform.translate(
                offset: Offset(0, -_lineHeight * t),
                child: _centeredLine(previous.original),
              ),
            if (_line != null)
              Transform.translate(
                offset: Offset(0, _lineHeight * (1 - t)),
                child: _centeredLine(_line!.original),
              ),
          ],
        ),
      ),
    );
  }

  /// 与下载进度条同尺寸，仅进度段改为白色。
  Widget _seekBar(double percent) {
    const width = FgGrid.cell * 4.875;
    return Center(
      child: SizedBox(
        width: width,
        height: FgGrid.cell,
        child: Center(
          child: ClipRRect(
            borderRadius: const BorderRadius.all(Radius.circular(2)),
            child: SizedBox(
              width: double.infinity,
              height: FgGrid.cell / 8,
              child: ColoredBox(
                color: const Color(0x38FFFFFF),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    curve: Curves.easeOut,
                    width: width * percent.clamp(0.0, 1.0),
                    height: FgGrid.cell / 8,
                    color: const Color(0xFFFFFFFF),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) =>
      ValueListenableBuilder<MusicLyricLine?>(
        valueListenable: ActivityMusic.currentLyric,
        builder: (context, lyric, _) {
          if (!_visible || lyric == null) return const SizedBox.shrink();
          final hasTranslation =
              lyric.translation != null && lyric.translation!.isNotEmpty;
          final showBar = _hovering || _seekPercent != null;
          final barPercent = _seekPercent ?? ActivityMusic.progress.value;
          return Center(
            // 整个 14 格仍可拖动窗口；仅中间 5 格为进度条悬停/滚轮命中区。
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onPanStart: (_) {
                windowManager.startDragging();
              },
              child: SizedBox(
                width: FgGrid.cell * 14,
                height: FgGrid.cell,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    AnimatedOpacity(
                      opacity: showBar ? 0 : 1,
                      duration: const Duration(milliseconds: 160),
                      child: IgnorePointer(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            _originalRow(),
                            if (hasTranslation)
                              SizedBox(
                                width: FgGrid.cell * 14,
                                height: _lineHeight,
                                child: Center(
                                  child: Text(
                                    _typedText,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    textAlign: TextAlign.center,
                                    style: _style,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                    AnimatedOpacity(
                      opacity: showBar ? 1 : 0,
                      duration: const Duration(milliseconds: 160),
                      child: IgnorePointer(child: _seekBar(barPercent)),
                    ),
                    Align(
                      alignment: Alignment.center,
                      child: MouseRegion(
                        onEnter: (_) => setState(() => _hovering = true),
                        onExit: (_) {
                          setState(() => _hovering = false);
                          _cancelSeek();
                        },
                        child: Listener(
                          behavior: HitTestBehavior.translucent,
                          onPointerSignal: _onPointerSignal,
                          child: SizedBox(
                            width: FgGrid.cell * 5,
                            height: FgGrid.cell,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      );
}
