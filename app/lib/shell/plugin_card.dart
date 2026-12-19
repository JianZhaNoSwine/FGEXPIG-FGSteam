import 'dart:async';
import 'dart:io';

import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../account/plugin_host.dart';
import '../account/plugin_store.dart';
import '../help/image_preloader.dart';
import '../i18n/i18n.dart';
import '../theme/image_decode.dart';
import '../theme/design_svg_icon.dart';
import '../theme/fade_edge.dart';
import '../theme/fade_switch.dart';
import '../theme/fg_ui.dart';
import '../theme/grid.dart';
import '../theme/motion.dart';
import '../theme/palette.dart';
import '../theme/scroll_behavior.dart';
import '../theme/spacing.dart';
import '../theme/typography.dart';
import 'level_bar.dart' show FriendCard;
import 'nav_history.dart';
import 'store_card.dart' show StoreCard, StoreCircleButton;
import 'store_carousel.dart' show StoreCardRadius;

/// 插件页左侧大玻璃卡片：与商店/社区卡同宽（小窗 23 格 / 大窗 32 格），
/// 顶栏两个下划线页签「插件首页 / 小游戏」。插件首页与商品卡同款布局：
/// 缩略图 + 名字 + 作者，价签位置换成「安装 / 打开」按钮；不显示版本与时间。
/// 打开时整卡切到插件页，缩略图与原生 WebView2 页面之间做一镜到底淡入淡出。
class PluginCard extends StatefulWidget {
  const PluginCard({
    super.key,
    required this.maximized,
    required this.collapsed,
  });

  static const double radius = 12;
  static const double unitWidth = FgGrid.cell * 8;
  static const double rowItemHeight = FgGrid.cell * 1.2;
  static const List<String> pageLabels = <String>['插件首页', '小游戏'];

  /// 点顶栏「插件」胶囊（已在插件页）时回到插件首页。
  static final ValueNotifier<int> homeRevision = ValueNotifier<int>(0);

  static void resetHome() => homeRevision.value++;

  /// 网页打开时，全局左上角的返回按钮优先收起网页、回到插件首页。
  /// 插件卡不自行绘制任何返回按钮。
  static final ValueNotifier<bool> detailOpen = ValueNotifier<bool>(false);
  static bool Function()? _backHandler;

  static bool consumeBack() {
    final handler = _backHandler;
    if (handler == null || !detailOpen.value) return false;
    return handler();
  }

  /// 当前插件导航状态快照：网页打开时记录 code，供 AppShell 压栈。
  static PluginNav _nav = const PluginNav();
  static PluginNav captureNav() => _nav;

  /// 恢复插件导航快照。回退到「网页打开」的历史点时重新打开对应插件；
  /// 回退到「网页关闭」则收起。原生窗口异步，按当前挂载实例处理。
  static void restoreNav(PluginNav nav) {
    _nav = nav;
    _navInstance?.applyNav(nav);
  }

  static _PluginCardState? _navInstance;

  final bool maximized;
  final bool collapsed;

  @override
  State<PluginCard> createState() => _PluginCardState();
}

/// 预览图统一读取：本地缓存优先；插件未安装、预览尚未下载时直接读官网
/// 云端地址，避免卡片上出现空白占位块。
ImageProvider? _previewProvider(PluginItem item) {
  final file = File(PluginStore.previewPath(item.code, item.version));
  try {
    if (file.existsSync() && file.lengthSync() > 0) {
      return FgImageDecode.file(file);
    }
  } catch (_) {}
  if (item.previewUrl.isNotEmpty) {
    return FgImageDecode.cap(NetworkImage(item.previewUrl));
  }
  return null;
}

class _PluginOrigin {
  const _PluginOrigin({
    required this.rect,
    required this.provider,
    required this.key,
  });

  final Rect rect;

  /// 预览图未缓存时用纯色块接住，保证任何情况下都有一镜到底过渡。
  final ImageProvider? provider;
  final GlobalKey key;
}

class _PluginCardState extends State<PluginCard>
    with SingleTickerProviderStateMixin {
  static const MethodChannel _channel = MethodChannel('fgsteam/plugin');
  static const double _headerHeight = FgGrid.cell * 1.5;

  final FgScrollController _scroll = FgScrollController();
  final Map<String, GlobalKey> _artKeys = <String, GlobalKey>{};
  final Set<String> _installing = <String>{};
  String _tab = PluginCard.pageLabels.first;
  String? _openedCode;
  PluginItem? _openedItem;
  _PluginOrigin? _origin;
  AnimationController? _transition;
  OverlayEntry? _transitionEntry;
  int _transitionGeneration = 0;
  double? _pendingAlpha;
  bool _alphaInFlight = false;
  Rect? _lastNativeRect;
  Ticker? _followTicker;
  late final bool Function() _backCallback = _handleBack;

  bool _handleBack() {
    _closePlugin();
    return true;
  }

  /// 由 AppShell 历史回退调用：按快照恢复插件网页状态。
  void applyNav(PluginNav nav) {
    if (!mounted) return;
    if (nav.tab != _tab) {
      // 必须 setState：_selectTab 开头以 _tab 判重，只改字段不重建会让
      // 标签 UI 停在旧态、手动点又被判重拦截，表现为假卡死。
      _scroll.resetToOffset(0);
      setState(() => _tab = nav.tab);
    }
    if (!nav.detailOpen) {
      if (_openedCode != null) _closePlugin();
      return;
    }
    // 目标网页与当前不同时，先收起再按 code 重新打开。
    if (nav.code == null || nav.code == _openedCode) return;
    if (_openedCode != null) _closePlugin();
    for (final item in PluginStore.items.value) {
      if (item.code == nav.code) {
        _openPlugin(item);
        break;
      }
    }
  }

  /// 网页打开期间逐帧跟随大卡片：最大化/最小化、窗口缩放、rail 平移
  /// 都会改变卡片矩形，只在矩形真正变化时才下发原生窗口位置。
  void _startFollow() {
    _followTicker ??= createTicker((_) => unawaited(_syncNativeRect()));
    if (!_followTicker!.isActive) _followTicker!.start();
  }

  void _stopFollow() {
    _followTicker?.stop();
    _lastNativeRect = null;
  }

  @override
  void initState() {
    super.initState();
    PluginCard.homeRevision.addListener(_resetHome);
    PluginCard._backHandler = _backCallback;
    PluginCard._navInstance = this;
    applyNav(PluginCard._nav);
    PluginHost.install();
    PluginStore.load();
    // 首图定向预热：批量预热的长序列可能因开屏 context 销毁漏掉插件预览，
    // 这里在 items 到位后用持久化配置补齐第一屏缩略图，消除首次加载。
    PluginStore.items.addListener(_precacheFirstPreviews);
    _precacheFirstPreviews();
  }

  void _precacheFirstPreviews() {
    final config = ImagePreloader.config;
    if (config == null) return;
    final items = PluginStore.items.value;
    if (items.isEmpty) return;
    final files = <File>[];
    for (final item in items.take(6)) {
      final file = File(PluginStore.previewPath(item.code, item.version));
      try {
        if (file.existsSync() && file.lengthSync() > 0) files.add(file);
      } catch (_) {}
    }
    if (files.isNotEmpty) {
      unawaited(ImagePreloader.precacheFiles(files, config));
    }
  }

  @override
  void dispose() {
    PluginCard.homeRevision.removeListener(_resetHome);
    PluginStore.items.removeListener(_precacheFirstPreviews);
    if (identical(PluginCard._backHandler, _backCallback)) {
      PluginCard._backHandler = null;
    }
    if (identical(PluginCard._navInstance, this)) {
      PluginCard._navInstance = null;
    }
    PluginCard.detailOpen.value = false;
    _stopFollow();
    _followTicker?.dispose();
    _removeTransition();
    unawaited(_hideNative());
    _scroll.dispose();
    super.dispose();
  }

  void _resetHome() {
    if (_openedCode == null && _tab == PluginCard.pageLabels.first) return;
    _stopFollow();
    _removeTransition();
    unawaited(_hideNative());
    setState(() {
      _openedCode = null;
      _openedItem = null;
      _origin = null;
      _tab = PluginCard.pageLabels.first;
    });
    PluginCard.detailOpen.value = false;
    _scroll.resetToOffset(0);
  }

  GlobalKey _keyFor(String code) =>
      _artKeys.putIfAbsent(code, () => GlobalKey());

  Rect? _cardRect() {
    final render = context.findRenderObject();
    if (render is! RenderBox || !render.hasSize) return null;
    return globalBoxRect(render);
  }

  /// WebView2 覆盖区：卡内四周 1 间距，顶栏下方再留 1 间距。
  ///
  /// [_cardRect] 是 Transform.scale 之后的全局矩形，而间距/标签栏高度是基准
  /// 画布里的尺寸。非默认窗口大小时必须把它们乘同一个画布缩放比，否则原生
  /// HWND 会向上、向两侧多占一块，看起来不像默认尺寸下的设计。
  double _canvasScale() {
    final card = _cardRect();
    if (card == null || card.isEmpty) return 1;
    final scale = card.width / (FgGrid.cell * 23);
    return scale > 0 ? scale : 1;
  }

  Rect? _nativeRect() {
    final card = _cardRect();
    if (card == null || card.isEmpty) return null;
    final canvasScale = _canvasScale();
    final gap = FgSpacing.gap * canvasScale;
    final header = _headerHeight * canvasScale;
    return Rect.fromLTWH(
      card.left + gap,
      card.top + gap + header + gap,
      card.width - gap * 2,
      card.height - gap * 2 - header - gap,
    );
  }

  void _removeTransition() {
    // 让正在运行的动画回调失效，避免 controller 释放后仍写原生透明度。
    _transitionGeneration++;
    _transitionEntry?.remove();
    _transitionEntry = null;
    _transition?.dispose();
    _transition = null;
  }

  /// 原生透明度串行化：只发送最新目标值，避免逐帧并发调用乱序导致
  /// 动画结束后停在半透明，也避免方法通道调用积压。
  Future<void> _setAlpha(double value) async {
    _pendingAlpha = value;
    if (_alphaInFlight) return;
    _alphaInFlight = true;
    try {
      while (_pendingAlpha != null) {
        final next = _pendingAlpha!;
        _pendingAlpha = null;
        try {
          await _channel.invokeMethod<void>('alpha', next);
        } catch (_) {
          // 原生通道不可用时只退化为直接切页，不影响列表操作。
        }
      }
    } finally {
      _alphaInFlight = false;
    }
  }

  Future<void> _hideNative() async {
    try {
      await _channel.invokeMethod<void>('hide');
    } catch (_) {
      // 同上。
    }
  }

  Future<void> _showNative(PluginItem item, Rect rect) async {
    try {
      // The tip layer is session-only: always start it off when its page opens.
      if (item.code == 'livetip') PluginHost.resetLiveTipOnOpen();
      // Regenerate the synchronous storage bootstrap from this plugin folder
      // before WebView2 starts parsing the page.
      PluginHost.preparePlugin(item.code);
      await _channel.invokeMethod<void>('ensure');
      await _channel.invokeMethod<void>('show', <String, Object?>{
        'path': PluginStore.pluginDir(item.code).path,
        'x': rect.left,
        'y': rect.top,
        'width': rect.width,
        'height': rect.height,
        'uiScale': _canvasScale(),
      });
      await _setAlpha(0);
    } catch (_) {
      // 同上。
    }
  }

  /// 网页嵌入大卡片：卡片最大化/最小化/窗口缩放/rail 平移时每帧重新贴合，
  /// 矩形没变就不重复下发，避免方法通道刷屏。
  Future<void> _syncNativeRect() async {
    final item = _openedItem;
    final rect = _nativeRect();
    if (item == null || rect == null) return;
    if (_lastNativeRect == rect) return;
    _lastNativeRect = rect;
    try {
      await _channel.invokeMethod<void>('show', <String, Object?>{
        'path': PluginStore.pluginDir(item.code).path,
        'x': rect.left,
        'y': rect.top,
        'width': rect.width,
        'height': rect.height,
        'uiScale': _canvasScale(),
      });
    } catch (_) {
      // 同上。
    }
  }

  _PluginOrigin? _originOf(PluginItem item) {
    final render = _keyFor(item.code).currentContext?.findRenderObject();
    final rect = (render is RenderBox && render.hasSize)
        ? globalBoxRect(render)
        : Rect.zero;
    if (rect.isEmpty) return null;
    return _PluginOrigin(
      rect: rect,
      provider: _previewProvider(item),
      key: _keyFor(item.code),
    );
  }

  /// 打开为三段式、关闭为单段式（不再互为倒放）：
  ///   打开 1. 几何段：缩略图从原位补间到网页矩形的 100%（420ms，同商店页）；
  ///   打开 2. 放大段：以网页中心为轴缓慢放大 1 秒，超出部分被网页矩形裁掉；
  ///   打开 3. 淡出段：停在放大态，缩略图淡出、WebView 淡入（700ms）。
  ///   关闭：几何回原位与淡入淡出同时进行，无放大缩小段（420ms）。
  static const int _geometryMs = 420;
  // 放大段 2000ms：比最初 1000ms 慢，但不超过 2 秒。
  static const int _zoomMs = 2000;
  static const int _fadeMs = 700;
  static const int _closeMs = 420;
  static int get _totalMs => _geometryMs + _zoomMs + _fadeMs;
  static double get _geometryEnd => _geometryMs / _totalMs;
  static double get _zoomEnd => (_geometryMs + _zoomMs) / _totalMs;

  static double _ease(double value) =>
      Curves.easeInOutCubic.transform(value.clamp(0.0, 1.0));

  /// 放大段的终点：以网页中心为轴缓慢放大，超出网页矩形的部分由覆盖层裁剪。
  static Rect _zoomedRect(Rect rect) {
    const factor = 1.08;
    return Rect.fromCenter(
      center: rect.center,
      width: rect.width * factor,
      height: rect.height * factor,
    );
  }

  static Rect _transitionRect(
    Rect originRect,
    Rect webRect,
    double value,
    bool opening,
  ) {
    if (!opening) {
      // 关闭：直接一镜到底回原位，不做放大缩小。
      return Rect.lerp(webRect, originRect, _ease(value))!;
    }
    if (value <= _geometryEnd) {
      return Rect.lerp(originRect, webRect, _ease(value / _geometryEnd))!;
    }
    final zoomed = _zoomedRect(webRect);
    if (value <= _zoomEnd) {
      return Rect.lerp(
        webRect,
        zoomed,
        _ease((value - _geometryEnd) / (_zoomEnd - _geometryEnd)),
      )!;
    }
    return zoomed;
  }

  static double _imageOpacity(double value, bool opening) {
    if (!opening) {
      // 关闭：缩略图随几何回位同步淡入。
      return _ease(value);
    }
    if (value <= _zoomEnd) return 1;
    return 1 - _ease((value - _zoomEnd) / (1 - _zoomEnd));
  }

  /// 原生 WebView 位于 Flutter 之上，必须靠容器透明度淡入淡出。
  static double _webAlpha(double value, bool opening) =>
      1 - _imageOpacity(value, opening);

  OverlayEntry _insertTransition({
    required _PluginOrigin origin,
    required Rect originRect,
    required Rect webRect,
    required bool opening,
    required Animation<double> animation,
  }) {
    return OverlayEntry(
      builder: (context) => Positioned.fill(
        child: Container(
          color: Colors.transparent,
          child: AbsorbPointer(
            child: AnimatedBuilder(
              animation: animation,
              builder: (context, _) {
                final t = animation.value;
                final rect = _transitionRect(originRect, webRect, t, opening);
                // 圆角随几何补间从缩略图的 4px 过渡到小卡片的统一圆角。
                // 关闭时直接用线性进度（几何与淡入淡出同步）。
                final geometry = opening
                    ? (t / _geometryEnd).clamp(0.0, 1.0)
                    : t;
                final radius =
                    4.0 + (StoreCardRadius.value - 4.0) * _ease(geometry);
                // 放大段与淡出段把裁剪框钉在网页矩形上，图片可以缓慢放大，
                // 但超出区域的部分会被裁掉，视觉上不会越界；几何段仍按当前
                // 矩形裁剪，保证缩略图从原位一路放大过来时完整可见。
                final clipRect = opening && t > _geometryEnd ? webRect : rect;
                // 内层 Stack 的坐标系原点在裁剪框左上角，而 rect 是全局坐标，
                // 必须减去偏移，否则缩略图会整体飞到 clipRect.topLeft 之外。
                final imageRect = rect.translate(-clipRect.left, -clipRect.top);
                return Stack(
                  fit: StackFit.expand,
                  children: [
                    Positioned.fromRect(
                      rect: clipRect,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(radius),
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            Positioned.fromRect(
                              rect: imageRect,
                              child: Opacity(
                                opacity: _imageOpacity(t, opening),
                                child: origin.provider == null
                                    ? const ColoredBox(color: Palette.cardSolid)
                                    : Image(
                                        image: origin.provider!,
                                        fit: BoxFit.cover,
                                        gaplessPlayback: true,
                                      ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  void _runTransition({
    required _PluginOrigin origin,
    required Rect originRect,
    required Rect webRect,
    required bool opening,
    required VoidCallback onEnd,
  }) {
    _removeTransition();
    final generation = _transitionGeneration;
    final controller = AnimationController(
      vsync: this,
      // 线性驱动，各段内部用 _ease 补间，保证 1 秒放大段真的是 1 秒。
      // 关闭为单段式，时长独立，无放大缩小。
      duration: FgMotion.of(opening ? _totalMs : _closeMs),
    );
    _transition = controller;
    controller.addListener(() {
      if (generation != _transitionGeneration) return;
      unawaited(_setAlpha(_webAlpha(controller.value, opening)));
    });
    _transitionEntry = _insertTransition(
      origin: origin,
      originRect: originRect,
      webRect: webRect,
      opening: opening,
      animation: controller,
    );
    Overlay.of(context).insert(_transitionEntry!);
    controller.forward().then((_) {
      if (!mounted || generation != _transitionGeneration) return;
      onEnd();
      // 等目标画面绘制完成再撤覆盖层，避免中间闪一帧旧画面。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && generation == _transitionGeneration) {
          _removeTransition();
        }
      });
    });
  }

  /// 一镜到底：缩略图从卡片原位放大到插件页矩形并淡出，
  /// 同时原生 WebView2 从透明淡入到不透明，两段交叉形成淡入淡出。
  void _openPlugin(PluginItem item) async {
    if (_openedCode != null) return;
    NavHistory.recordStep();
    final origin = _originOf(item);
    final target = _nativeRect();
    if (target == null) return;
    _origin = origin;
    _openedItem = item;
    // 原生层先就位并保持透明，再开始补间，否则 alpha(0) 会与动画首帧竞争。
    await _showNative(item, target);
    if (!mounted || _openedItem != item) return;
    if (origin == null || FgMotion.instant) {
      setState(() => _openedCode = item.code);
      unawaited(_setAlpha(1));
      PluginCard.detailOpen.value = true;
      _lastNativeRect = target;
      _startFollow();
      return;
    }
    _runTransition(
      origin: origin,
      originRect: origin.rect,
      webRect: target,
      opening: true,
      onEnd: () {
        unawaited(_setAlpha(1));
        setState(() => _openedCode = item.code);
        PluginCard.detailOpen.value = true;
        _lastNativeRect = target;
        _startFollow();
      },
    );
  }

  void _closePlugin() {
    PluginCard.detailOpen.value = false;
    _stopFollow();
    final item = _openedItem;
    final origin = _origin;
    final target = _nativeRect();
    if (item == null || target == null || origin == null || FgMotion.instant) {
      _removeTransition();
      unawaited(_hideNative());
      setState(() {
        _openedCode = null;
        _openedItem = null;
      });
      return;
    }
    // 先让网格重新挂载，等一帧后按共享 key 读回缩略图当前位置，
    // 避免详情期间好友卡三态变化导致飞回旧坐标。倒放从 t=1（放大态、
    // 完全透明）开始，由仍可见的原生 WebView 接住画面，不会闪出列表。
    _removeTransition();
    final staticEntry = _insertTransition(
      origin: origin,
      originRect: target,
      webRect: target,
      opening: false,
      animation: const AlwaysStoppedAnimation<double>(0),
    );
    _transitionEntry = staticEntry;
    Overlay.of(context).insert(staticEntry);
    setState(() {
      _openedCode = null;
      _openedItem = null;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final render = _keyFor(item.code).currentContext?.findRenderObject();
      final current = (render is RenderBox && render.hasSize)
          ? globalBoxRect(render)
          : origin.rect;
      _removeTransition();
      if (current.isEmpty) {
        unawaited(_hideNative());
        return;
      }
      _runTransition(
        origin: origin,
        originRect: current,
        webRect: target,
        opening: false,
        onEnd: () => unawaited(_hideNative()),
      );
    });
  }

  Future<void> _install(PluginItem item) async {
    if (_installing.contains(item.code)) return;
    setState(() => _installing.add(item.code));
    await PluginStore.install(item);
    if (!mounted) return;
    setState(() => _installing.remove(item.code));
  }

  Future<void> _uninstall(PluginItem item) async {
    if (_installing.contains(item.code) ||
        !PluginStore.isInstalled(item.code)) {
      return;
    }
    setState(() => _installing.add(item.code));
    await PluginStore.uninstall(item);
    if (!mounted) return;
    setState(() => _installing.remove(item.code));
  }

  void _selectTab(String tab) {
    if (tab == _tab) return;
    NavHistory.recordStep();
    if (_openedCode != null) {
      _stopFollow();
      _removeTransition();
      unawaited(_hideNative());
    }
    _scroll.resetToOffset(0);
    setState(() {
      _tab = tab;
      _openedCode = null;
      _openedItem = null;
    });
    PluginCard.detailOpen.value = false;
  }

  @override
  Widget build(BuildContext context) {
    // 每次构建都把返回处理器指向当前活跃实例，避免重建空窗导致返回失效。
    PluginCard._backHandler = _backCallback;
    // 同步插件网页状态到快照，供 AppShell 压栈捕获。
    PluginCard._nav = PluginNav(
      tab: _tab,
      detailOpen: _openedCode != null,
      code: _openedCode,
    );
    final hideBackground = widget.collapsed && !widget.maximized;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.maximized ? FriendCard.restoreFromMaximized : null,
      child: Stack(
        fit: StackFit.expand,
        children: [
          IgnorePointer(
            ignoring: widget.collapsed,
            child: AnimatedContainer(
              duration: FgMotion.of(280),
              curve: Curves.easeOutCubic,
              decoration: BoxDecoration(
                color: hideBackground
                    ? Colors.transparent
                    : const Color(0xFF464649),
                borderRadius: BorderRadius.circular(PluginCard.radius),
              ),
            ),
          ),
          IgnorePointer(
            ignoring: widget.maximized,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(PluginCard.radius),
              child: Padding(
                padding: const EdgeInsets.all(FgSpacing.gap),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      height: _headerHeight,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          SizedBox(
                            width: PluginCard.unitWidth,
                            height: PluginCard.rowItemHeight,
                            child: Center(
                              child: SizedBox(
                                width: PluginCard.unitWidth,
                                height: PluginCard.rowItemHeight,
                                child: _PluginTabs(
                                  labels: PluginCard.pageLabels,
                                  selected: _tab,
                                  onChanged: _selectTab,
                                ),
                              ),
                            ),
                          ),
                          const Spacer(),
                        ],
                      ),
                    ),
                    // 标签栏（上一行）固定不动；插件首页↔小游戏切换时，只有
                    // 标签栏以下的内容区做淡入淡出。网页打开态（原生 WebView
                    // 覆盖）不参与子页动画，保持占位，避免与一镜到底过渡冲突。
                    Expanded(
                      child: _openedCode != null
                          ? const SizedBox.expand()
                          : FgFadeSwitch(
                              switchKey: _tab,
                              child: _PluginGrid(
                                tab: _tab,
                                controller: _scroll,
                                artKey: _keyFor,
                                installing: _installing,
                                onOpen: _openPlugin,
                                onInstall: _install,
                                onUninstall: _uninstall,
                              ),
                            ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          // 网页打开时右上角圆钮组。放在 IgnorePointer 之外，最大化状态下
          // 仍可点击；位置与商店顶栏的愿望单/购物车圆钮完全同源：
          // 右边距 1 间距，顶边距 = 1 间距 + (顶栏高 - 本体高) / 2，
          // 两钮之间固定 1 间距。猪标的三角钮接管网页里的应用按钮：
          // 应用态粉色（同购物车选中态），停用态普通色。
          if (_openedCode != null)
            Positioned(
              right: FgSpacing.gap,
              top: FgSpacing.gap +
                  (_headerHeight - StoreCard.rowItemHeight) / 2,
              height: StoreCard.rowItemHeight,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_openedCode == 'zhubiao') ...[
                    ValueListenableBuilder<bool>(
                      valueListenable: PluginHost.cursorActive,
                      builder: (context, active, _) => StoreCircleButton(
                        icon: active ? Icons.pause : Icons.play_arrow,
                        label: active ? '恢复系统默认指针' : '应用猪标',
                        selected: active,
                        onTap: () => unawaited(PluginHost.toggleCursor()),
                        iconBuilder: (color, size) => _svgIcon(
                          active ? _pausePath : _trianglePath,
                          color,
                          size,
                        ),
                      ),
                    ),
                    const SizedBox(width: FgSpacing.gap),
                  ],
                  if (_openedCode == 'draw' || _openedCode == 'gacha') ...[
                    // 抽签/抽卡网页没有选中态，三角钮每次点击都触发一次抽取。
                    StoreCircleButton(
                      icon: Icons.play_arrow,
                      label: '抽取一次',
                      selected: false,
                      onTap: () => unawaited(
                        _openedCode == 'gacha'
                            ? PluginHost.triggerGacha()
                            : PluginHost.triggerDraw(),
                      ),
                      iconBuilder: (color, size) =>
                          _svgIcon(_trianglePath, color, size),
                    ),
                    const SizedBox(width: FgSpacing.gap),
                  ],
                  if (_openedCode == 'livetip') ...[
                    // 锁钮在三角钮左边：粉色=锁定中，普通色=可拖动。
                    ValueListenableBuilder<bool>(
                      valueListenable: PluginHost.liveTipLocked,
                      builder: (context, locked, _) => StoreCircleButton(
                        icon: Icons.lock,
                        label: locked ? '解锁提示位置' : '锁定提示位置',
                        selected: locked,
                        onTap: PluginHost.toggleLiveTipLock,
                        iconBuilder: (color, size) =>
                            _svgIcon(_lockPath, color, size),
                      ),
                    ),
                    const SizedBox(width: FgSpacing.gap),
                    // 三角钮接管网页的开关提示层：粉色=提示层开启中。
                    ValueListenableBuilder<bool>(
                      valueListenable: PluginHost.liveTipEnabled,
                      builder: (context, enabled, _) => StoreCircleButton(
                        icon: enabled ? Icons.pause : Icons.play_arrow,
                        label: enabled ? '关闭提示层' : '开启提示层',
                        selected: enabled,
                        onTap: PluginHost.toggleLiveTip,
                        iconBuilder: (color, size) => _svgIcon(
                          enabled ? _pausePath : _trianglePath,
                          color,
                          size,
                        ),
                      ),
                    ),
                    const SizedBox(width: FgSpacing.gap),
                  ],
                  StoreCircleButton(
                    icon: Icons.close,
                    label: '关闭插件网页',
                    selected: false,
                    onTap: () => NavHistory.goBack(),
                    iconBuilder: (color, size) =>
                        _svgIcon(_closePath, color, size),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// 下划线式页签：与社区页同款，选中粉色文字 + 粉色下划线。
/// 插件页按钮图标：设计稿 SVG 路径（viewBox 1024），由
/// theme/design_svg_icon.dart 统一解析，支持 C/c 与 A/a 曲线命令。
/// 播放与暂停合并为同一个触控图标，选中态仍以粉色区分。
const String _togglePath = r'''
M749.290667 780.8a32 32 0 0 1-64.021334 0V646.4c0-98.965333-80.266667-179.2-179.274666-179.2-99.008 0-179.264 80.234667-179.264 179.2v115.2a32 32 0 0 1-64.032 0V646.4c0-134.314667 108.928-243.2 243.306666-243.2 134.357333 0 243.285333 108.885333 243.285334 243.2v134.4z m149.930666-500.906667a32 32 0 0 1-4.042666 45.077334 32.021333 32.021333 0 0 1-45.088-4.032C765.418667 219.626667 640.608 160 505.994667 160 377.386667 160 257.6 214.4 173.12 308.032a32.021333 32.021333 0 0 1-45.226667 2.325333 32 32 0 0 1-2.314666-45.194666C222.08 158.229333 359.072 96 505.994667 96c153.792 0 296.512 68.202667 393.226666 183.893333zM883.733333 627.2a32 32 0 0 1-64.032 0c0-130.218667-80.128-245.461333-199.402666-292.138667a32 32 0 1 1 23.338666-59.594666C787.264 331.658667 883.733333 470.421333 883.733333 627.2zM505.994667 249.6a32 32 0 1 1 0 64c-173.258667 0-313.717333 140.405333-313.717334 313.6a32 32 0 0 1-64.021333 0c0-208.533333 169.12-377.6 377.738667-377.6z m0 371.2a25.6 25.6 0 0 0-25.6 25.066667l0.192 5.152a1953.109333 1953.109333 0 0 1 1.205333 61.845333c0.010667 19.882667-0.448 36.48-1.525333 49.066667-3.573333 41.877333-15.082667 78.410667-32.106667 109.493333a222.293333 222.293333 0 0 1-23.584 35.061333c-5.173333 6.229333-9.472 10.666667-12.437333 13.333334a32.021333 32.021333 0 0 1-45.205334-2.442667 32 32 0 0 1 2.432-45.184c-0.074667 0.064 0.256-0.245333 0.938667-0.96 1.429333-1.461333 3.093333-3.328 4.96-5.568a158.602667 158.602667 0 0 0 16.746667-24.970667c12.864-23.488 21.674667-51.477333 24.469333-84.202666 0.885333-10.378667 1.301333-25.386667 1.290667-43.594667a1643.466667 1643.466667 0 0 0-1.173334-59.573333l-0.213333-5.578667-0.021333-1.344c0-49.493333 40.128-89.6 89.632-89.6a89.621333 89.621333 0 0 1 89.632 89.6v171.050667a32 32 0 0 1-64.021334 0V646.4a25.6 25.6 0 0 0-25.6-25.6z
''';
const String _trianglePath = _togglePath;
const String _pausePath = _togglePath;

const String _lockPath = r'''
M288 384v-74.666667c0-123.722667 100.266667-224 224-224s224 100.224 224 224v74.666667h10.677333C811.445333 384 864 436.597333 864 501.333333v320c0 64.821333-52.469333 117.333333-117.322667 117.333334H277.333333C212.554667 938.666667 160 886.069333 160 821.333333V501.333333c0-64.821333 52.469333-117.333333 117.322667-117.333333H288z m64 0h320v-74.666667c0-88.426667-71.605333-160-160-160-88.384 0-160 71.626667-160 160v74.666667zM224 501.333333v320c0 29.397333 23.914667 53.333333 53.322667 53.333334H746.666667A53.269333 53.269333 0 0 0 800 821.333333V501.333333c0-29.397333-23.914667-53.333333-53.322667-53.333333H277.333333A53.269333 53.269333 0 0 0 224 501.333333z
''';

const String _closePath = r'''
M878.08 731.274667a32 32 0 0 1-54.88-32.938667A360.789333 360.789333 0 0 0 874.666667 512c0-200.298667-162.368-362.666667-362.666667-362.666667S149.333333 311.701333 149.333333 512s162.368 362.666667 362.666667 362.666667a360.789333 360.789333 0 0 0 186.314667-51.445334 32 32 0 0 1 32.928 54.88A424.778667 424.778667 0 0 1 512 938.666667C276.362667 938.666667 85.333333 747.637333 85.333333 512S276.362667 85.333333 512 85.333333s426.666667 191.029333 426.666667 426.666667c0 78.293333-21.152 153.568-60.586667 219.274667zM555.232 512l86.474667 86.474667a30.570667 30.570667 0 1 1-43.232 43.232L512 555.232l-86.474667 86.474667a30.570667 30.570667 0 1 1-43.232-43.232L468.768 512l-86.474667-86.474667a30.570667 30.570667 0 1 1 43.232-43.232L512 468.768l86.474667-86.474667a30.570667 30.570667 0 1 1 43.232 43.232L555.232 512z
''';

Widget _svgIcon(String path, Color color, double size) => DesignSvgIcon(
      path: path,
      color: color,
      size: size,
    );

class _PluginTabs extends StatefulWidget {
  const _PluginTabs({
    required this.labels,
    required this.selected,
    required this.onChanged,
  });

  final List<String> labels;
  final String selected;
  final ValueChanged<String> onChanged;

  @override
  State<_PluginTabs> createState() => _PluginTabsState();
}

class _PluginTabsState extends State<_PluginTabs> {
  int _lastIndex = 0;

  static const double _underlineHeight = 1.5;
  static const double _underlineTop =
      PluginCard.rowItemHeight / 2 + FgType.small * 0.6 + 2;

  static double _measure(String label) {
    final painter = TextPainter(
      text: TextSpan(
        text: FgText.spaced(I18n.tr(label)),
        style: FgText.regular(fontSize: FgType.small),
      ),
      maxLines: 1,
      textDirection: TextDirection.ltr,
    )..layout();
    return painter.width;
  }

  @override
  void didUpdateWidget(covariant _PluginTabs oldWidget) {
    super.didUpdateWidget(oldWidget);
    final next = widget.labels.indexOf(widget.selected);
    if (next >= 0) _lastIndex = next;
  }

  @override
  Widget build(BuildContext context) {
    final index = widget.labels.indexOf(widget.selected);
    final widths = [for (final label in widget.labels) _measure(label)];
    final underlineIndex = index >= 0 ? index : _lastIndex;
    var underlineLeft = 0.0;
    for (var i = 0; i < underlineIndex; i++) {
      underlineLeft += widths[i] + FgSpacing.gap;
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            for (var i = 0; i < widget.labels.length; i++) ...[
              if (i > 0) const SizedBox(width: FgSpacing.gap),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => widget.onChanged(widget.labels[i]),
                child: MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: SizedBox(
                    width: widths[i],
                    height: PluginCard.rowItemHeight,
                    child: AnimatedDefaultTextStyle(
                      duration: FgMotion.of(180),
                      curve: Curves.easeOutCubic,
                      style: FgText.regular(
                        fontSize: FgType.small,
                        color: i == index ? Palette.accent : Palette.text,
                      ),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          widget.labels[i],
                          maxLines: 1,
                          marquee: false,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
        AnimatedPositioned(
          duration: FgMotion.of(180),
          curve: Curves.easeOutCubic,
          left: underlineLeft,
          top: _underlineTop,
          width: widths[underlineIndex],
          height: _underlineHeight,
          child: AnimatedOpacity(
            opacity: index >= 0 ? 1 : 0,
            duration: FgMotion.of(180),
            curve: Curves.easeOutCubic,
            child: const DecoratedBox(
              decoration: BoxDecoration(color: Palette.accent),
            ),
          ),
        ),
      ],
    );
  }
}

/// 插件网格：与商店商品网格同款列数/行高/满行列宽规则。
class _PluginGrid extends StatelessWidget {
  const _PluginGrid({
    required this.tab,
    required this.controller,
    required this.artKey,
    required this.installing,
    required this.onOpen,
    required this.onInstall,
    required this.onUninstall,
  });

  final String tab;
  final FgScrollController controller;
  final GlobalKey Function(String code) artKey;
  final Set<String> installing;
  final ValueChanged<PluginItem> onOpen;
  final ValueChanged<PluginItem> onInstall;
  final ValueChanged<PluginItem> onUninstall;

  static const double _threeColumnThreshold = FgGrid.cell * 28;

  @override
  Widget build(BuildContext context) =>
      ValueListenableBuilder<List<PluginItem>>(
        valueListenable: PluginStore.items,
        builder: (context, items, _) =>
            ValueListenableBuilder<Map<String, String>>(
              valueListenable: PluginStore.installedVersions,
              builder: (context, installed, _) {
                final rows = items
                    .where(
                      (item) => tab == PluginCard.pageLabels.first
                          ? !item.isGame
                          : item.isGame,
                    )
                    .toList();
                if (rows.isEmpty) {
                  return Center(
                    child: Text(
                      tab == PluginCard.pageLabels.first ? '暂无插件' : '暂无小游戏',
                      maxLines: 1,
                      marquee: false,
                      style: FgText.regular(
                        fontSize: FgType.small,
                        color: Palette.muted,
                      ),
                    ),
                  );
                }
                return LayoutBuilder(
                  builder: (context, constraints) {
                    final columns =
                        constraints.maxWidth >= _threeColumnThreshold ? 3 : 2;
                    final gap = FgSpacing.gap;
                    final cardWidth =
                        (constraints.maxWidth - gap * (columns - 1)) / columns;
                    final children = <Widget>[
                      const SizedBox(height: FgSpacing.gap),
                    ];
                    for (var i = 0; i < rows.length; i += columns) {
                      if (i > 0) {
                        children.add(const SizedBox(height: FgSpacing.gap));
                      }
                      final end = (i + columns < rows.length)
                          ? i + columns
                          : rows.length;
                      final row = <Widget>[];
                      for (var j = i; j < end; j++) {
                        if (row.isNotEmpty) {
                          row.add(const SizedBox(width: FgSpacing.gap));
                        }
                        final item = rows[j];
                        row.add(
                          RepaintBoundary(
                            child: SizedBox(
                              width: cardWidth,
                              child: _PluginCardTile(
                                item: item,
                                artKey: artKey(item.code),
                                installed: installed.containsKey(item.code),
                                installing: installing.contains(item.code),
                                onOpen: () => onOpen(item),
                                onInstall: () => onInstall(item),
                                onUninstall: () => onUninstall(item),
                              ),
                            ),
                          ),
                        );
                      }
                      children.add(
                        SizedBox(
                          height: FgGrid.cell * 3,
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: row,
                          ),
                        ),
                      );
                    }
                    return FgScrollFade(
                      controller: controller,
                      builder: (scrollController) => ClipRect(
                        child: SingleChildScrollView(
                          controller: scrollController,
                          physics: const FgScrollPhysics(),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: children,
                          ),
                        ),
                      ),
                    );
                  },
                );
              },
            ),
      );
}

/// 单个插件卡：与商店商品卡同骨架，右侧价签位换成安装/卸载按钮。
/// 未安装时整卡点击无效、只能点粉色「安装」；已安装时整卡点击进入网页，
/// 右下按钮为普通色「卸载」。
class _PluginCardTile extends StatefulWidget {
  const _PluginCardTile({
    required this.item,
    required this.artKey,
    required this.installed,
    required this.installing,
    required this.onOpen,
    required this.onInstall,
    required this.onUninstall,
  });

  final PluginItem item;
  final GlobalKey artKey;
  final bool installed;
  final bool installing;
  final VoidCallback onOpen;
  final VoidCallback onInstall;
  final VoidCallback onUninstall;

  @override
  State<_PluginCardTile> createState() => _PluginCardTileState();
}

class _PluginCardTileState extends State<_PluginCardTile> {
  bool _hovered = false;

  ImageProvider? _preview() => _previewProvider(widget.item);

  @override
  Widget build(BuildContext context) {
    final preview = _preview();
    final thumbWidth = FgGrid.cell * 3.5;
    final thumbHeight = FgGrid.cell * 2;
    return MouseRegion(
      cursor: widget.installed
          ? SystemMouseCursors.click
          : SystemMouseCursors.basic,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.installed && !widget.installing ? widget.onOpen : null,
        child: AnimatedContainer(
          duration: FgMotion.of(160),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.all(FgSpacing.gap),
          decoration: BoxDecoration(
            color: _hovered ? const Color(0x66FFFFFF) : Palette.chatWhiteGlass,
            borderRadius: BorderRadius.circular(StoreCardRadius.value),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: SizedBox(
                  key: widget.artKey,
                  width: thumbWidth,
                  height: thumbHeight,
                  child: preview == null
                      ? ColoredBox(color: Palette.cardSolid)
                      : Image(
                          image: preview,
                          fit: BoxFit.cover,
                          gaplessPlayback: true,
                        ),
                ),
              ),
              const SizedBox(width: FgSpacing.gap),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text(
                              widget.item.name,
                              translate: false, // 插件名属内容数据，不翻译
                              maxLines: 1,
                              marquee: false,
                              style: FgText.regular(
                                fontSize: FgType.small,
                                color: Palette.text,
                              ),
                            ),
                          ),
                          const Spacer(),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text(
                              widget.item.author,
                              translate: false, // 作者名属内容数据，不翻译
                              maxLines: 1,
                              marquee: false,
                              style: FgText.regular(
                                fontSize: FgType.tiny,
                                color: Palette.muted,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: Align(
                        alignment: Alignment.bottomRight,
                        child: _PluginActionButton(
                          label: widget.installing
                              ? '安装中...'
                              : widget.installed
                              ? '卸载'
                              : '安装',
                          enabled: !widget.installing,
                          primary: !widget.installed,
                          onTap: widget.installed
                              ? widget.onUninstall
                              : widget.onInstall,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PluginActionButton extends StatelessWidget {
  const _PluginActionButton({
    required this.label,
    required this.enabled,
    required this.primary,
    required this.onTap,
  });

  final String label;
  final bool enabled;
  final bool primary;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => MouseRegion(
    cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
    child: GestureDetector(
      onTap: enabled ? onTap : null,
      child: Container(
        height: FgGrid.cell * 0.8,
        padding: const EdgeInsets.symmetric(horizontal: FgSpacing.gap),
        decoration: BoxDecoration(
          color: !enabled
              ? Palette.cardSolid
              : primary
              ? Palette.accent
              : const Color(0x66FFFFFF),
          borderRadius: BorderRadius.circular(FgRadius.small),
        ),
        child: Center(
          child: Text(
            label,
            maxLines: 1,
            marquee: false,
            style: FgText.regular(
              fontSize: FgType.small,
              color: primary && enabled ? Colors.white : Palette.text,
            ),
          ),
        ),
      ),
    ),
  );
}
