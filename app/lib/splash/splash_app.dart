import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../theme/fg_ui.dart';
import '../theme/image_decode.dart';

import 'package:video_player/video_player.dart';
import 'package:window_manager/legacy.dart';

import '../account/auth_store.dart';
import '../activities/activity_cache.dart';
import '../activities/activity_catalog.dart';
import '../activities/activity_music.dart';
import '../activities/activity_store.dart';
import '../activities/fortune_store.dart';
import '../app.dart';
import '../help/changelog_store.dart';
import '../help/image_preloader.dart';
import '../help/update_flow.dart';
import '../theme/palette.dart';
import '../theme/typography.dart';
import '../net/static_cache.dart';
import '../shell/app_update_progress_bar.dart';
import '../shell/news_island.dart';
import '../shell/server_disconnected_overlay.dart';

enum _OpeningPhase { open, video, menu, app }

/// 旧版游戏模式开屏：开屏图片 → 视频（后半段淡出）→ 幻灯片主菜单 → 主界面。
/// 幻灯片使用官网壁纸缓存（≥3 张即可继续），不打包进安装包。
class StartupRoot extends StatefulWidget {
  const StartupRoot({super.key, this.splashImage});

  /// 已在 runApp 前解码好的开屏图：首帧即可绘制，不再出现空黑窗。
  final ui.Image? splashImage;

  @override
  State<StartupRoot> createState() => _StartupRootState();
}

class _StartupRootState extends State<StartupRoot>
    with TickerProviderStateMixin {
  static const MethodChannel _channel = MethodChannel('fgsteam/audio');

  _OpeningPhase _phase = _OpeningPhase.open;
  late final AnimationController _fadeOut = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 520),
  );
  late final AnimationController _openingWipe = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 600),
  );
  final Completer<void> _mainPainted = Completer<void>();

  /// 开屏图片出现后开始预构建主界面，Main Story 点击时已就绪，直接淡入。
  bool _allowMain = false;
  bool _mainActive = false;
  bool _entering = false;
  bool _openingGone = false;

  // 开屏、视频、幻灯片并行准备；随后同时准备主窗口所需内容。
  late final Future<String> _videoPath = _copyAsset(
    'assets/opening/start.mp4',
    'fgsteam_opening.mp4',
  );
  late final Future<String> _menuAudioPath = _copyAsset(
    'assets/opening/menu.mp3',
    'fgsteam_menu.mp3',
  );
  // 登录态与活动目录并行预取：主界面据此按最终身份选默认活动，
  // 不能等进入主界面后才开始校验令牌，否则首帧会先按访客口径落定。
  late final Future<void> _authLoad = AuthStore.preload();
  // 更新日志在开屏阶段并行预取，进入日志页即可用，不阻塞开屏流程。
  late final Future<void> _changelogLoad = ChangelogStore.load();
  final Completer<void> _wallpapersReady = Completer<void>();
  final Set<String> _cachedWallpapers = {};

  Timer? _videoTimeout;
  bool _menuMusicStarted = false;
  VideoPlayerController? _videoController;

  @override
  void initState() {
    super.initState();
    // 线性更新流程从开屏就启动：App 更新 → 资源更新，全程与开屏图/视频/菜单
    // 并行下载，用户点进主界面前通常已完成。幂等，AppShell 侧不会重复触发。
    UpdateFlow.start();
    _channel.setMethodCallHandler(_onNativeCall);
    unawaited(LiquidGlassWidgets.initialize());
    // 固化表 revision 在后台比对，界面先用上一版本地缓存，不等网络。
    StaticCache.prewarm();
    unawaited(ActivityStore.load().catchError((_) {}));
    unawaited(_authLoad.catchError((_) {}));
    // 壁纸全在本地缓存，首帧后再扫描并预解码，避免开屏视频结束后
    // 幻灯片才现解码导致黑屏等待。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _prepareWallpapers();
        // 首帧后并行预热全部静态图片（壁纸/logo/ui/插件预览），
        // 进入任意页面直接命中 imageCache，不再出现加载等待。
        ImagePreloader.warmAll(context).catchError((Object _) {});
      }
    });
    _runOpening();
  }

  @override
  void dispose() {
    _videoTimeout?.cancel();
    _videoController?.dispose();
    _channel.setMethodCallHandler(null);
    _fadeOut.dispose();
    _openingWipe.dispose();
    super.dispose();
  }

  Future<String> _copyAsset(String asset, String name) async {
    final data = await rootBundle.load(asset);
    final file = File(
      '${Directory.systemTemp.path}${Platform.pathSeparator}$name',
    );
    await file.writeAsBytes(data.buffer.asUint8List(), flush: true);
    return file.path;
  }

  Future<void> _runOpening() async {
    if (Platform.isWindows) {
      try {
        await windowManager.ensureInitialized();
        await windowManager.center();
      } catch (_) {}
    }
    if (!mounted) return;
    // 开屏图片在 Flutter 首帧就可见，不再等淡入动画；原生窗口也会等到这一帧
    // 才显示，避免先露出透明窗口再慢慢出图。
    // 图片展示期间就并行准备视频。此前等图片完全淡出后才 initialize + play，
    // 中间会出现明显黑屏；现在淡出时视频已经在下层就绪并起播。
    final videoReady = _prepareVideo();
    await Future<void>.delayed(const Duration(milliseconds: 2500));
    try {
      await _wallpapersReady.future.timeout(const Duration(seconds: 20));
    } catch (_) {}
    if (!mounted) return;
    // 视频由原生层播放，期间 Flutter 空闲：在开屏背后预构建主界面，
    // Main Story 点击后无需等待首帧。
    setState(() => _allowMain = true);
    final controller = await videoReady.catchError((_) => null);
    if (!mounted) return;
    if (controller == null) {
      await _showMenu();
      return;
    }
    setState(() => _phase = _OpeningPhase.video);
    // 开屏图片留在最上层继续淡出；视频在下层同步播放，图片后直接接视频。
    unawaited(_fadeOut.forward(from: 0));
    await controller.play();
    if (mounted) setState(() {});
    _videoTimeout = Timer(
      controller.value.duration + const Duration(seconds: 4),
      _showMenu,
    );
  }

  Future<void> _prepareWallpapers() async {
    // 触发更新日志后台预取（不等待，失败不影响开屏）。
    _changelogLoad.catchError((_) {});
    // 幻灯片只读本地 wallpaper 目录，不依赖云端活动目录，也不联网。
    final root = ActivityCache.root;
    if (root != null) {
      final dir = Directory('$root\\wallpaper');
      try {
        const extensions = <String>[
          '.webp',
          '.png',
          '.jpg',
          '.jpeg',
          '.gif',
          '.bmp',
        ];
        final files = dir
            .listSync()
            .whereType<File>()
            .where(
              (file) =>
                  extensions.any((ext) => file.path.toLowerCase().endsWith(ext)),
            )
            .toList();
        for (final file in files) {
          _cachedWallpapers.add(file.path);
          // 先把本地壁纸解码进 imageCache，菜单第一帧就能直接绘制。
          try {
            await precacheImage(FgImageDecode.file(file), context);
          } catch (_) {}
        }
      } catch (_) {}
    }
    if (!_wallpapersReady.isCompleted) {
      _wallpapersReady.complete();
    }
    // 幻灯片就绪后，立即预热主窗口需要的图片（默认活动壁纸与 logo）。
    _warmMainImages();
  }

  Future<void> _warmMainImages() async {
    if (!mounted) return;
    final wallpaper = ActivityCatalog.wallpaper(ActivityCatalog.defaultId);
    final file = ActivityCache.existing(wallpaper);
    if (file != null) {
      try {
        await precacheImage(FgImageDecode.file(file), context);
      } catch (_) {}
    }
    if (!mounted) return;
    for (final id in ActivityCatalog.ids.take(8)) {
      final logo = ActivityCache.existing(ActivityCatalog.logo(id));
      if (logo == null) continue;
      try {
        await precacheImage(FgImageDecode.file(logo), context);
      } catch (_) {}
    }
  }

  Future<void> _onNativeCall(MethodCall call) async {
    // 开场视频已改为 Flutter 内播，原生不再回调 videoEnded；保留空处理器
    // 以兼容通道注册（菜单音乐等仍是 Flutter -> 原生单向调用）。
  }

  /// 提前准备视频：复制资源、初始化、设定循环与 1.5 倍速，但不播放。
  /// 返回 null 表示准备失败，开屏流程会直接进入菜单。
  Future<VideoPlayerController?> _prepareVideo() async {
    try {
      final path = await _videoPath;
      final controller = VideoPlayerController.file(File(path));
      _videoController = controller;
      await controller.initialize();
      if (!mounted) {
        await controller.dispose();
        if (identical(_videoController, controller)) _videoController = null;
        return null;
      }
      await controller.setLooping(false);
      // 开屏视频按 1.5 倍速播放。
      await controller.setPlaybackSpeed(1.5);
      controller.addListener(_onVideoTick);
      return controller;
    } catch (_) {
      return null;
    }
  }

  void _onVideoTick() {
    final controller = _videoController;
    if (controller == null) {
      return;
    }
    final value = controller.value;
    if (value.duration > Duration.zero &&
        value.position >= value.duration - const Duration(milliseconds: 120)) {
      _showMenu();
    }
  }

  Future<void> _showMenu() async {
    if (!mounted) return;
    if (_phase != _OpeningPhase.video && _phase != _OpeningPhase.open) {
      return;
    }
    _videoTimeout?.cancel();
    final controller = _videoController;
    _videoController = null;
    if (controller != null) {
      controller.removeListener(_onVideoTick);
      unawaited(controller.dispose());
    }
    if (!mounted) return;
    // 主界面可能在开屏期间已经预构建，数据到齐会尝试启动活动音乐。
    // 进入菜单时先彻底停掉它，确保菜单音乐独占。
    ActivityMusic.stop();
    setState(() => _phase = _OpeningPhase.menu);
    await _startMenuMusic();
  }

  Future<void> _startMenuMusic() async {
    if (_menuMusicStarted || _entering || _openingGone || !mounted) return;
    _menuMusicStarted = true;
    try {
      final path = await _menuAudioPath;
      // 资源复制期间用户可能已经点了 Main Story，别再让菜单音乐起播。
      if (_entering || _openingGone || !mounted) return;
      await _channel.invokeMethod<void>('playMenu', Uri.file(path).toString());
    } catch (_) {}
  }

  Future<void> _enterApp() async {
    if (_entering || _openingGone || !mounted) return;
    setState(() {
      _entering = true;
      _allowMain = true;
    });
    // 先停菜单音乐，再激活主界面；否则 AppShell 的活动音乐会和它重叠。
    try {
      await _channel.invokeMethod<void>('stopMenu');
    } catch (_) {}
    if (!mounted) return;
    setState(() => _mainActive = true);
    // 主界面已在开屏期间预构建并完成首帧；仅在极快点击时兜底等待。
    if (!_mainPainted.isCompleted) {
      try {
        await _mainPainted.future.timeout(const Duration(seconds: 3));
      } catch (_) {}
    }
    if (!mounted) return;
    await _openingWipe.forward(from: 0);
    if (mounted) {
      setState(() => _openingGone = true);
      // 开屏已完全擦除、主界面已露出：此时才允许新闻自动展开，
      // 让胶囊→新闻卡的形变动画在用户可见的主页面上完整播放。
      NewsIsland.mainReady.value = true;
      // 主菜单已完全擦除、主界面已露出：此时才弹今日运势通知并播音效。
      // 开屏抽签若尚未返回，showToast 会挂起，等抽签完成后补弹。
      FortuneStore.showToast();
      // 仅释放开屏持有的路径引用列表；不清 imageCache——壁纸已预载在缓存中，
      // 清空会迫使主界面重新解码，造成切换瞬间的重载闪烁。
      _cachedWallpapers.clear();
    }
  }

  /// 开屏幻灯片只使用本地已缓存并预解码的壁纸绝对路径。
  List<String> _cachedSlides() => List<String>.of(_cachedWallpapers);

  void _openUrl(String url) {
    _channel.invokeMethod<void>('openUrl', url);
  }

  void _quit() {
    _channel.invokeMethod<void>('quit');
  }

  @override
  Widget build(BuildContext context) {
    final opening = MaterialApp(
      debugShowCheckedModeBanner: false,
      // 开屏与主界面共用同一套固定字号策略（100%，忽略系统文本缩放）。
      builder: fgFixedTextScale,
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: Colors.black,
        fontFamily: 'Sarasa',
        fontFamilyFallback: const ['NotoEmoji', 'Segoe UI Emoji'],
        textTheme: const TextTheme().apply(
          fontFamily: 'Sarasa',
          fontFamilyFallback: const ['NotoEmoji', 'Segoe UI Emoji'],
          bodyColor: Colors.white,
        ),
      ),
      home: DefaultTextStyle(
        style: FgText.regular(color: Colors.white),
        child: _buildPhase(),
      ),
    );
    final openingGroup = Stack(
      fit: StackFit.expand,
      children: [
        opening,
        // 顶栏遮罩与窗口按钮常驻（开屏、视频与主界面共用同一位置），
        // 开屏期间只显示这一层；Main Story 时随开屏一起擦掉，露出主界面顶栏。
        const _OpeningChrome(),
      ],
    );
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (_allowMain)
            Positioned.fill(
              key: const ValueKey('main'),
              child: LiquidGlassWidgets.wrap(
                brightnessResolver: Theme.maybeBrightnessOf,
                // 全局玻璃模糊/霜化减半，保持通透感同时降低开销。
                theme: const GlassThemeData(
                  light: GlassThemeVariant(
                    settings: GlassThemeSettings(
                      blur: 0.3,
                      frost: 7,
                      glassColor: Color(0x33FFFFFF),
                    ),
                    glowColors: GlassGlowColors.fallback,
                  ),
                  dark: GlassThemeVariant(
                    settings: GlassThemeSettings(
                      blur: 0.3,
                      frost: 7,
                      glassColor: Color(0x33FFFFFF),
                    ),
                    glowColors: GlassGlowColors.fallback,
                  ),
                ),
                child: FgSteamApp(
                  active: _mainActive,
                  onFirstFrame: () {
                    if (!_mainPainted.isCompleted) {
                      _mainPainted.complete();
                    }
                  },
                ),
              ),
            ),
          if (!_openingGone)
            Positioned.fill(
              key: const ValueKey('opening'),
              child: IgnorePointer(
                ignoring: _entering,
                child: AnimatedBuilder(
                  animation: _openingWipe,
                  child: openingGroup,
                  // 旧版 Main Story：整页从左往右羽化擦除（300% 遮罩滑动，600ms）。
                  builder: (context, child) {
                    final t = Curves.fastOutSlowIn.transform(
                      _openingWipe.value,
                    );
                    return ShaderMask(
                      blendMode: BlendMode.dstIn,
                      shaderCallback: (bounds) {
                        final width = bounds.width;
                        return const LinearGradient(
                          colors: [
                            Colors.black,
                            Colors.black,
                            Colors.transparent,
                            Colors.transparent,
                          ],
                          stops: [0.0, 0.35, 0.65, 1.0],
                        ).createShader(
                          Rect.fromLTWH(
                            -2 * width * t,
                            0,
                            3 * width,
                            bounds.height,
                          ),
                        );
                      },
                      child: child,
                    );
                  },
                ),
              ),
            ),
          // 开屏阶段只保留绿色的 App 更新进度条：更新必须让用户全程可见。
          // 粉色的资源缓存同步条不在开屏层挂载——资源同步是后台行为，开屏
          // 期间零星下载曾导致它闪一下；进入主界面后由 AppShell 内那条接管，
          // 真实的大批量资源下载在主界面照常显示。
          if (!_openingGone)
            const Positioned(
              left: 0,
              right: 0,
              top: 0,
              height: 32,
              child: AppUpdateProgressBar(),
            ),
          // 断网遮罩置于最顶层：开屏、登录与主界面都被同一层覆盖，
          // 恢复连接后由心跳自动撤销。
          const Positioned.fill(child: ServerDisconnectedOverlay()),
        ],
      ),
    );
  }

  Widget _openingImage() {
    final image = widget.splashImage;
    if (image != null) {
      return RawImage(image: image, fit: BoxFit.contain);
    }
    return Image.asset('assets/opening/open.webp', fit: BoxFit.contain);
  }

  Widget _buildPhase() {
    switch (_phase) {
      case _OpeningPhase.open:
        return ColoredBox(
          color: Colors.black,
          child: Center(
            child: AnimatedBuilder(
              animation: _fadeOut,
              builder: (context, child) => Opacity(
                opacity: (1 - _fadeOut.value).clamp(0.0, 1.0),
                child: child,
              ),
              child: _openingImage(),
            ),
          ),
        );
      case _OpeningPhase.video:
      case _OpeningPhase.menu:
        // 主菜单常驻在最底层，视频叠在它上面；视频淡出时逐渐露出主菜单，
        // 放下视频后菜单再从左往右擦写进场。菜单 widget 位置固定，状态不丢。
        return Stack(
          fit: StackFit.expand,
          children: [
            OpeningMenu(
              menuVisible: _phase == _OpeningPhase.menu,
              slidesProvider: _cachedSlides,
              onEnter: _enterApp,
              onWebsite: () => _openUrl('https://fgexpig.cc/'),
              onGithub: () => _openUrl(
                'https://github.com/JianZhaNoSwine/FGEXPIG-Official-Website',
              ),
              onExit: _quit,
            ),
            if (_phase == _OpeningPhase.video)
              (_videoController != null &&
                      _videoController!.value.isInitialized)
                  ? _VideoBackdrop(
                      controller: _videoController!,
                      onFadeComplete: () => _showMenu(),
                    )
                  : const ColoredBox(color: Colors.black),
            // 开屏图片在视频之上继续淡出，遮住视频初始化与首帧，
            // 视觉上就是图片之后直接接视频，不再经过纯黑阶段。
            if (_phase == _OpeningPhase.video)
              Positioned.fill(
                child: IgnorePointer(
                  child: AnimatedBuilder(
                    animation: _fadeOut,
                    builder: (context, child) => _fadeOut.value >= 1
                        ? const SizedBox.shrink()
                        : Opacity(
                            opacity: (1 - _fadeOut.value).clamp(0.0, 1.0),
                            child: child,
                          ),
                    child: Center(child: _openingImage()),
                  ),
                ),
              ),
          ],
        );
      case _OpeningPhase.app:
        return const SizedBox.shrink();
    }
  }
}

/// 五阶 smootherstep：起点和终点的一阶、二阶导数都为 0，
/// 比 cubic smoothstep 首尾更缓、过渡更顺滑，用作视频淡出曲线。
class _SmootherStepCurve extends Curve {
  const _SmootherStepCurve();

  @override
  double transform(double t) {
    t = t.clamp(0.0, 1.0);
    return t * t * t * (t * (t * 6 - 15) + 10);
  }
}

/// 全屏铺满的开场视频：播放到后段淡出，露出下方主菜单；顶栏渐变自然叠在其上。
///
/// 淡出透明度改由独立的、vsync 驱动的动画连续计算，不再逐帧读取
/// video_player 的 position —— 后者是离散跳变的，重复读取只会得到阶梯状透明度。
/// position 现在只用来决定“何时开始淡出”以及动画时长，
/// 让透明度平滑收敛，并恰好在视频结束时到 0。
class _VideoBackdrop extends StatefulWidget {
  const _VideoBackdrop({
    required this.controller,
    required this.onFadeComplete,
  });

  final VideoPlayerController controller;

  /// 淡出动画收敛到全透明时通知上层切菜单，此刻视频已不可见，切换无跳变。
  final VoidCallback onFadeComplete;

  @override
  State<_VideoBackdrop> createState() => _VideoBackdropState();
}

class _VideoBackdropState extends State<_VideoBackdrop>
    with SingleTickerProviderStateMixin {
  /// 从这个播放进度开始淡出，提前以覆盖更多帧、过程更缓。
  static const double _fadeStart = 0.35;

  late final AnimationController _fade = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1600),
  );
  late final Animation<double> _fadeCurve = CurvedAnimation(
    parent: _fade,
    curve: const _SmootherStepCurve(),
  );

  bool _fadeStarted = false;
  bool _notified = false;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onVideoProgress);
    _fade.addStatusListener(_onFadeStatus);
  }

  void _onVideoProgress() {
    if (_fadeStarted || !mounted) return;
    final value = widget.controller.value;
    final total = value.duration.inMilliseconds;
    if (total <= 0) return;
    final pos = value.position.inMilliseconds;
    if (pos / total < _fadeStart) return;

    // 1.5 倍速下把“视频里剩余的时间”折算成真实时间作为淡出时长，
    // 让透明度恰好在视频播完时收敛到 0；夹到合理范围防止过快或拖沓。
    final remainingMs = ((total - pos) / 1.5).round().clamp(400, 4000);
    _fade.duration = Duration(milliseconds: remainingMs);
    _fadeStarted = true;
    _fade.forward(from: 0);
  }

  void _onFadeStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && !_notified) {
      _notified = true;
      widget.onFadeComplete();
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onVideoProgress);
    _fade
      ..removeStatusListener(_onFadeStatus)
      ..dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _fadeCurve,
      child: SizedBox.expand(
        child: FittedBox(
          fit: BoxFit.cover,
          child: SizedBox(
            width: widget.controller.value.size.width,
            height: widget.controller.value.size.height,
            child: VideoPlayer(widget.controller),
          ),
        ),
      ),
      builder: (context, child) => Opacity(
        opacity: (1 - _fadeCurve.value).clamp(0.0, 1.0),
        child: child,
      ),
    );
  }
}

class OpeningMenu extends StatefulWidget {
  const OpeningMenu({
    super.key,
    required this.menuVisible,
    required this.slidesProvider,
    required this.onEnter,
    required this.onWebsite,
    required this.onGithub,
    required this.onExit,
  });

  /// 视频结束、菜单层开始从左往右擦写进场。
  final bool menuVisible;
  final List<String> Function() slidesProvider;
  final VoidCallback onEnter;
  final VoidCallback onWebsite;
  final VoidCallback onGithub;
  final VoidCallback onExit;

  @override
  State<OpeningMenu> createState() => _OpeningMenuState();
}

class _SlideSpec {
  const _SlideSpec({
    required this.id,
    required this.url,
    required this.from,
    required this.to,
  });

  final int id;
  final String url;
  final Offset from;
  final Offset to;
}

class _OpeningMenuState extends State<OpeningMenu>
    with TickerProviderStateMixin {
  // 旧版 launcher.html 参数：130% 图、±8%（按图自身尺寸）、6s 换图、8s 匀速平移。
  static const double _travel = 0.08 * 1.3;
  static const Duration _slideInterval = Duration(seconds: 6);
  static const Duration _slideTravel = Duration(seconds: 8);
  static const Duration _slideFade = Duration(milliseconds: 450);

  final math.Random _random = math.Random();
  late final AnimationController _menuReveal = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1500),
  );
  late final AnimationController _menuFade = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 450),
  );

  final List<_SlideSpec?> _slides = [null, null];
  int _front = 0;
  int _generation = 0;
  String? _lastUrl;
  bool? _lastHorizontal;
  final List<String> _playlist = [];
  int _playIndex = 0;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    if (widget.menuVisible) _revealMenu();
    // 首帧前不能用 context 预载图片，第一张幻灯片放到首帧之后。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _nextSlide();
    });
    _timer = Timer.periodic(_slideInterval, (_) => _nextSlide());
  }

  @override
  void didUpdateWidget(covariant OpeningMenu oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.menuVisible && widget.menuVisible) _revealMenu();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _menuReveal.dispose();
    _menuFade.dispose();
    super.dispose();
  }

  void _revealMenu() {
    _menuReveal.forward(from: 0);
    _menuFade.forward(from: 0);
  }

  void _nextSlide() {
    if (!mounted) return;
    final pool = widget.slidesProvider();
    if (pool.isEmpty) return;
    final url = _takeSlide(pool);
    if (url == null) return;
    // 横/竖方向交替，每个方向随机正反。
    final horizontal = _lastHorizontal == null
        ? _random.nextBool()
        : !_lastHorizontal!;
    _lastHorizontal = horizontal;
    _lastUrl = url;
    final positive = _random.nextBool();
    final from = horizontal
        ? Offset(positive ? -_travel : _travel, 0)
        : Offset(0, positive ? -_travel : _travel);
    final to = horizontal
        ? Offset(positive ? _travel : -_travel, 0)
        : Offset(0, positive ? _travel : -_travel);
    setState(() {
      _front = 1 - _front;
      _slides[_front] = _SlideSpec(
        id: _generation++,
        url: url,
        from: from,
        to: to,
      );
    });
    _preloadNext(pool);
  }

  String? _takeSlide(List<String> pool) {
    if (_playlist.isEmpty || _playIndex >= _playlist.length) {
      final next = List<String>.of(pool)..shuffle(_random);
      if (next.length > 1 && next.first == _lastUrl) {
        final swapIndex = 1 + _random.nextInt(next.length - 1);
        final first = next[0];
        next[0] = next[swapIndex];
        next[swapIndex] = first;
      }
      _playlist
        ..clear()
        ..addAll(next);
      _playIndex = 0;
    }
    if (_playlist.length > 1 && _playlist[_playIndex] == _lastUrl) {
      final alt = (_playIndex + 1) % _playlist.length;
      final current = _playlist[_playIndex];
      _playlist[_playIndex] = _playlist[alt];
      _playlist[alt] = current;
    }
    final value = _playlist[_playIndex];
    _playIndex += 1;
    return value;
  }

  void _preloadNext(List<String> pool) {
    final url = _playIndex < _playlist.length
        ? _playlist[_playIndex]
        : (pool.isEmpty ? null : pool.first);
    if (url == null) return;
    final file = File(url);
    if (!file.existsSync()) return;
    precacheImage(FgImageDecode.file(file), context).catchError((Object _) {});
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        // 幻灯片底色：交叉淡入期间合成不透明，不会露出下面预构建的主界面。
        const ColoredBox(color: Colors.black),
        for (var i = 0; i < 2; i++)
          if (_slides[i] != null)
            _SlideLayer(
              key: ValueKey('slide-$i'),
              spec: _slides[i]!,
              visible: i == _front,
            ),
        const ColoredBox(color: Color(0x33000000)),
        LayoutBuilder(
          builder: (context, constraints) {
            final width = math.min(
              constraints.maxWidth,
              constraints.maxHeight * 16 / 9,
            );
            final height = width * 9 / 16;
            return AnimatedBuilder(
              animation: Listenable.merge([_menuReveal, _menuFade]),
              child: Center(
                child: SizedBox(
                  width: width,
                  height: height,
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: Image.asset(
                          'assets/opening/menu.webp',
                          fit: BoxFit.cover,
                        ),
                      ),
                      _button(
                        '主线剧情',
                        0.50,
                        width,
                        height,
                        widget.onEnter,
                      ),
                      _button('官网', 0.55, width, height, widget.onWebsite),
                      _button(
                        'GitHub 仓库',
                        0.60,
                        width,
                        height,
                        widget.onGithub,
                      ),
                      _button('退出', 0.65, width, height, widget.onExit),
                    ],
                  ),
                ),
              ),
              builder: (context, child) => IgnorePointer(
                ignoring: !widget.menuVisible,
                child: Opacity(
                  opacity: _menuFade.value,
                  child: ClipRect(
                    clipper: _LeftRevealClipper(_menuReveal.value),
                    child: child,
                  ),
                ),
              ),
            );
          },
        ),
      ],
    );
  }

  Widget _button(
    String label,
    double topRatio,
    double width,
    double height,
    VoidCallback onTap,
  ) {
    return Positioned(
      left: width * 0.1195,
      top: height * topRatio - 14,
      height: 28,
      child: _MenuButton(label: label, onTap: onTap),
    );
  }
}

/// 旧版主菜单进场：硬边竖线从左往右匀速扫过（1500ms）。
class _LeftRevealClipper extends CustomClipper<Rect> {
  const _LeftRevealClipper(this.progress);

  final double progress;

  @override
  Rect getClip(Size size) =>
      Rect.fromLTWH(0, 0, size.width * progress.clamp(0.0, 1.0), size.height);

  @override
  bool shouldReclip(covariant _LeftRevealClipper oldClipper) =>
      oldClipper.progress != progress;
}

class _SlideLayer extends StatelessWidget {
  const _SlideLayer({super.key, required this.spec, required this.visible});

  final _SlideSpec spec;
  final bool visible;

  @override
  Widget build(BuildContext context) {
    return AnimatedOpacity(
      opacity: visible ? 1 : 0,
      duration: _OpeningMenuState._slideFade,
      curve: Curves.ease,
      child: ClipRect(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final size = Size(constraints.maxWidth, constraints.maxHeight);
            return TweenAnimationBuilder<double>(
              key: ValueKey(spec.id),
              tween: Tween(begin: 0, end: 1),
              duration: _OpeningMenuState._slideTravel,
              curve: Curves.linear,
              builder: (context, t, child) {
                final offset = Offset.lerp(spec.from, spec.to, t)!;
                return Transform.translate(
                  offset: Offset(
                    offset.dx * size.width,
                    offset.dy * size.height,
                  ),
                  child: Transform.scale(scale: 1.3, child: child),
                );
              },
              child: Image(
                image: FgImageDecode.file(File(spec.url)),
                fit: BoxFit.cover,
                width: size.width,
                height: size.height,
              ),
            );
          },
        ),
      ),
    );
  }
}

class _MenuButton extends StatefulWidget {
  const _MenuButton({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  State<_MenuButton> createState() => _MenuButtonState();
}

class _MenuButtonState extends State<_MenuButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          height: 28,
          alignment: Alignment.centerLeft,
          transform: Matrix4.translationValues(_hover ? 6 : 0, 0, 0),
          child: Text(
            widget.label,
            style: TextStyle(
              fontFamily: 'Sarasa',
              fontSize: FgType.medium,
              letterSpacing: 0.8,
              decoration: TextDecoration.none,
              color: _hover ? Palette.accent : Colors.white,
              shadows: const [
                Shadow(
                  blurRadius: 6,
                  color: Color(0xB3000000),
                  offset: Offset(0, 1),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 开屏期间的顶栏：黑到透明遮罩 + 右上角窗口按钮，位置与主界面顶栏一致。
/// 开屏时不显示其他顶栏元素，窗口可通过顶部空白区域拖动/双击最大化。
class _OpeningChrome extends StatefulWidget {
  const _OpeningChrome();

  @override
  State<_OpeningChrome> createState() => _OpeningChromeState();
}

class _OpeningChromeState extends State<_OpeningChrome> {
  static const double _height = 56;

  // 开屏阶段只提供关闭按钮：最小化与窗口化在进入主界面后才出现。
  @override
  Widget build(BuildContext context) {
    final isWindows = Platform.isWindows;
    return Align(
      alignment: Alignment.topCenter,
      child: SizedBox(
        width: double.infinity,
        height: _height,
        child: Stack(
          children: [
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Palette.bg, Palette.bg.withValues(alpha: 0.0)],
                  ),
                ),
              ),
            ),
            if (isWindows)
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onPanStart: (_) => windowManager.startDragging(),
                ),
              ),
            if (isWindows)
              Positioned(
                top: 0,
                right: 0,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    WindowCaptionButton.close(
                      brightness: Brightness.dark,
                      onPressed: () => windowManager.close(),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
