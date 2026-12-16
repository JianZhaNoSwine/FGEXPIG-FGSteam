import 'dart:async';

import '../account/auth_store.dart';
import '../activities/news_store.dart';
import '../i18n/i18n.dart';
import '../theme/fg_ui.dart';
import '../theme/grid.dart';
import '../theme/motion.dart';
import '../theme/palette.dart';
import '../theme/spacing.dart';
import '../theme/typography.dart';
import 'currency_bar.dart';
import 'top_bar.dart' show kTopBarCaptionHeight;

/// 顶栏灵动岛：顶栏那枚圆角胶囊**本体**在原地形变成新闻卡，再变回胶囊。
///
/// 导航胶囊由 [NewsIslandOverlay.navCapsule] 从 AppShell 传入，作为收起态内容
/// 放进形变容器里；展开时同一容器尺寸/圆角插值放大，导航内容淡出、新闻图片
/// 淡入。容器自身背景不淡入淡出，只有新闻图片淡入淡出。
abstract final class NewsIsland {
  static final ValueNotifier<bool> expanded = ValueNotifier<bool>(false);
  static final ValueNotifier<int> current = ValueNotifier<int>(0);

  /// 开屏主菜单完全擦除、主界面已露出后才允许自动展开新闻。
  /// 主界面在开屏期间即被预构建，若新闻数据一到就展开，320ms 形变动画会在
  /// 开屏覆盖层之下播完，用户进主页面只能看到静态结果。由 StartupRoot 在
  /// 开屏擦除完成后置位（与 FortuneStore.showToast 同时序），保证看到完整动画。
  static final ValueNotifier<bool> mainReady = ValueNotifier<bool>(false);

  /// 最近一次切换方向：+1 = 右箭头（下一张，图片向左擦除），
  /// -1 = 左箭头（上一张，图片向右擦除）。供新闻图片擦除动画判断羽化边界。
  static int lastStep = 1;

  static void open() => expanded.value = true;
  static void close() => expanded.value = false;
  static void toggle() => expanded.value = !expanded.value;

  static void step(int delta, int count) {
    if (count <= 0) return;
    var next = (current.value + delta) % count;
    if (next < 0) next += count;
    lastStep = delta;
    current.value = next;
  }

  static void select(int index, int count) {
    if (count <= 0) return;
    final target = index.clamp(0, count - 1);
    lastStep = target >= current.value ? 1 : -1;
    current.value = target;
  }

  /// 收起态胶囊：与顶栏导航胶囊本体严格同尺寸、同位置。
  static const double collapsedWidth = FgGrid.cell * 8; // 256
  static const double collapsedHeight = CurrencyBar.bandHeight; // 48
  static const double collapsedRadius = collapsedHeight / 2; // 24

  /// 展开态：宽 13 格、高 7 格（416 × 224），图片自适应铺满。
  static const double cardWidth = FgGrid.cell * 13; // 416
  static const double cardHeight = FgGrid.cell * 7; // 224
  static const double cardRadius = FgGrid.half; // 16

  /// Material chevron 图标在 32px 盒内左右各有约 1/3 的固有留白；
  /// 将箭头向外平移该距离，使可见笔画的左右边界与正文区域边界重合。
  static const double arrowGlyphInset = FgGrid.cell / 3; // ~10.7

  static const int morphMs = 320;

  /// 提示短线与分页指示器都放在紧贴胶囊/卡片下方的一条 1 间距（16px）条带里。
  static const double stripHeight = FgSpacing.gap;
  /// 与成就卡/日程卡/动态卡/好友卡提示条同款：宽 2 格、高 0.1 格，
  /// 默认 Palette.muted、hover Palette.accent。
  static const double hintWidth = FgGrid.cell * 2;
  static const double hintHeight = FgGrid.cell * 0.1;
  static double get hintTop => CurrencyBar.bandTop + CurrencyBar.bandHeight;
}

/// 灵动岛层：插到 AppShell content Stack 的最上层（仅低于应用内通知条）。
/// 形变容器就是导航胶囊本体：收起态装导航内容，展开态装新闻内容。
class NewsIslandOverlay extends StatefulWidget {
  const NewsIslandOverlay({super.key, this.navCapsule});

  /// 来自 AppShell 的顶栏导航胶囊本体；为 null 时本层完全不渲染（非导航页）。
  final Widget? navCapsule;

  @override
  State<NewsIslandOverlay> createState() => _NewsIslandOverlayState();
}

class _NewsIslandOverlayState extends State<NewsIslandOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _morph = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: NewsIsland.morphMs),
  );

  /// 分页指示器滑动动画：与商店轮播同款 500ms easeOutCubic 宽度过渡。
  late final AnimationController _pageSlide = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 500),
  );
  int _dotFrom = 0;
  int _dotTo = 0;

  /// 每次启动只自动展开一次；30 秒兜底收起，用户提前收起则取消。
  Timer? _autoClose;
  bool _autoHandled = false;

  /// 配图预热：数据一到就把全部新闻配图解进 imageCache，展开时直接命中，
  /// 不再出现「展开后空白约 2 秒等图片下载/解码」。开屏期间即开始预热。
  final Set<String> _precachedUrls = <String>{};
  Future<void>? _precacheRun;

  @override
  void initState() {
    super.initState();
    _morph.value = NewsIsland.expanded.value ? 1 : 0;
    _dotTo = NewsIsland.current.value;
    _dotFrom = _dotTo;
    // 首帧即终值，激活条一开始就有正常宽度，不等第一次切换才变宽。
    _pageSlide.value = 1;
    NewsIsland.expanded.addListener(_onExpanded);
    NewsIsland.current.addListener(_onCurrent);
    NewsStore.items.addListener(_onNewsChanged);
    AuthStore.state.addListener(_maybeAutoOpen);
    NewsIsland.mainReady.addListener(_maybeAutoOpen);
    _onNewsChanged();
  }

  @override
  void didUpdateWidget(covariant NewsIslandOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.navCapsule == null && widget.navCapsule != null) {
      _maybeAutoOpen();
    }
  }

  @override
  void dispose() {
    _autoClose?.cancel();
    NewsIsland.expanded.removeListener(_onExpanded);
    NewsIsland.current.removeListener(_onCurrent);
    NewsStore.items.removeListener(_onNewsChanged);
    AuthStore.state.removeListener(_maybeAutoOpen);
    NewsIsland.mainReady.removeListener(_maybeAutoOpen);
    _morph.dispose();
    _pageSlide.dispose();
    super.dispose();
  }

  /// 新闻数据到达即触发配图预热（不阻塞），随后照常尝试自动展开。
  void _onNewsChanged() {
    _precacheAll();
    _maybeAutoOpen();
  }

  /// 把全部新闻配图解进 imageCache。_NewsArt 与预热共用
  /// NewsStore.imageProvider，cacheKey 相同，展开时直接命中缓存，
  /// 不再出现「展开后空白约 2 秒等下载/解码」。逐张串行避免瞬时解码抖动，
  /// 失败静默跳过（原有 errorBuilder 兜底）。已完成的不重复预热。
  void _precacheAll() {
    if (!mounted || _precacheRun != null) return;
    final pending = NewsStore.news
        .where((item) => !_precachedUrls.contains(item.imageUrl ?? ''))
        .toList(growable: false);
    if (pending.isEmpty) return;
    _precacheRun = () async {
      for (final item in pending) {
        if (!mounted) break;
        final url = item.imageUrl ?? '';
        _precachedUrls.add(url);
        try {
          await precacheImage(NewsStore.imageProvider(url), context);
        } catch (_) {}
      }
      _precacheRun = null;
    }();
  }

  /// 展开前等待配图预热收敛（带 3 秒上限兜底），避免动画播完才现加载。
  Future<void> _awaitPrecache() async {
    final run = _precacheRun;
    if (run == null) return;
    try {
      await run.timeout(const Duration(seconds: 3));
    } catch (_) {}
  }

  /// 有任一未读新闻时启动后自动展开一次，定位到「最新的一则」（未读中网站
  /// 顺序最靠前）并标记该则已读；无论有几则未读，一次启动最多自动弹一次，
  /// 不会弹出多张新闻卡片。30 秒未手动收起则收起。
  void _maybeAutoOpen() {
    if (!mounted || _autoHandled || widget.navCapsule == null) return;
    // 开屏未完全擦除前绝不展开：否则形变动画在开屏覆盖层下播完，
    // 用户进入主页面时只看到已展开的静态卡片。开屏结束后会再次触发。
    if (!NewsIsland.mainReady.value) return;
    if (AuthStore.isGuest) return;
    final target = NewsStore.latestUnread(AuthStore.currentUserId);
    if (target == null) return;
    _autoHandled = true;
    unawaited(() async {
      // 等配图预热完成再展开，保证形变动画播完即是完整卡片内容。
      await _awaitPrecache();
      if (!mounted) return;
      final list = NewsStore.news;
      final count = list.length;
      final index = list.indexWhere((item) => item.id == target.id);
      if (index >= 0) NewsIsland.select(index, count);
      NewsIsland.open();
      unawaited(NewsStore.markRead(target.id));
      _autoClose?.cancel();
      _autoClose = Timer(const Duration(seconds: 30), () {
        if (!mounted) return;
        if (NewsIsland.expanded.value) NewsIsland.close();
      });
    }());
  }

  void _onExpanded() {
    if (!NewsIsland.expanded.value && _autoClose?.isActive == true) {
      _autoClose?.cancel();
    }
    if (FgMotion.instant) {
      _morph.value = NewsIsland.expanded.value ? 1 : 0;
    } else if (NewsIsland.expanded.value) {
      _morph.forward();
    } else {
      _morph.reverse();
    }
  }

  void _onCurrent() {
    final next = NewsIsland.current.value;
    if (next == _dotTo) return;
    _dotFrom = _dotTo;
    _dotTo = next;
    if (FgMotion.instant) {
      _pageSlide.value = 1;
    } else {
      _pageSlide.forward(from: 0);
    }
  }

  @override
  Widget build(BuildContext context) {
    final navCapsule = widget.navCapsule;
    if (navCapsule == null) return const SizedBox.shrink();

    return AnimatedBuilder(
      animation: _morph,
      builder: (context, _) {
        final t = Curves.easeOutCubic.transform(_morph.value);
        final expanded = NewsIsland.expanded.value;
        final navFade = (1 - t * 2.2).clamp(0.0, 1.0); // 导航在形变前段快速淡出

        return ValueListenableBuilder<List<NewsItem>>(
          valueListenable: NewsStore.items,
          builder: (context, news, _) => ValueListenableBuilder<int>(
            valueListenable: NewsIsland.current,
            builder: (context, current, _) {
              final count = news.length;
              final index = current.clamp(0, count == 0 ? 0 : count - 1);
              final item = count == 0 ? null : news[index];

              final width = NewsIsland.collapsedWidth +
                  (NewsIsland.cardWidth - NewsIsland.collapsedWidth) * t;
              final height = NewsIsland.collapsedHeight +
                  (NewsIsland.cardHeight - NewsIsland.collapsedHeight) * t;
              final radius = NewsIsland.collapsedRadius +
                  (NewsIsland.cardRadius - NewsIsland.collapsedRadius) * t;

              return Stack(
                clipBehavior: Clip.none,
                children: [
                  // 展开态：卡片之外空白点击关闭。
                  // top 从 caption 下边界开始，保留顶栏长按拖动与右上角三控件交互。
                  if (expanded)
                    Positioned(
                      left: 0,
                      right: 0,
                      top: kTopBarCaptionHeight,
                      bottom: 0,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: NewsIsland.close,
                      ),
                    ),

                  // 形变胶囊本体：收起=导航胶囊尺寸，展开=新闻卡尺寸。
                  Positioned(
                    top: CurrencyBar.bandTop,
                    left: 0,
                    right: 0,
                    child: Center(
                      child: SizedBox(
                        width: width,
                        height: height,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(radius),
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              // 胶囊本体内容（导航）：随形变淡出；收起态保留命中。
                              Opacity(
                                opacity: navFade,
                                child: IgnorePointer(
                                  ignoring: navFade < 0.5,
                                  child: SizedBox.expand(child: navCapsule),
                                ),
                              ),
                              // 新闻内容区铺满整卡。
                              // 收起态（t<0.5）必须让出命中，否则透明层盖住导航胶囊导致无法点击。
                              Positioned.fill(
                                child: IgnorePointer(
                                  ignoring: t < 0.5,
                                  child: Opacity(
                                    opacity: t,
                                    child: Stack(
                                      fit: StackFit.expand,
                                      children: [
                                        item == null
                                            ? const ColoredBox(color: Palette.cardSolid)
                                            : _NewsArt(item: item, count: count),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                              // 分页指示器：卡片内底部对齐，区域高 0.5 格、顶对齐，
                              // 无独立背景条，直接叠在图片上。
                              Positioned(
                                left: 0,
                                right: 0,
                                bottom: 0,
                                height: FgGrid.cell * 0.5,
                                child: IgnorePointer(
                                  ignoring: !expanded,
                                  child: Opacity(
                                    opacity: t,
                                    child: Align(
                                      alignment: Alignment.topCenter,
                                      child: _PageDots(
                                        count: count,
                                        from: _dotFrom % (count == 0 ? 1 : count),
                                        to: _dotTo % (count == 0 ? 1 : count),
                                        slide: _pageSlide,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),

                  // 收起态提示短线：紧贴胶囊下方 1 间距，唯一展开热区。
                  Positioned(
                    top: NewsIsland.hintTop,
                    left: 0,
                    right: 0,
                    height: NewsIsland.stripHeight,
                    child: IgnorePointer(
                      ignoring: expanded,
                      child: Opacity(
                        opacity: navFade,
                        child: const Center(child: _HintCapsule()),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        );
      },
    );
  }
}

/// 收起态提示短线：与成就卡/日程卡/动态卡/好友卡完全同款——
/// 宽 2 格、高 0.1 格、圆角胶囊，默认 muted、hover accent，150ms 缓动。
/// 整条 1 间距热区可点。
class _HintCapsule extends StatefulWidget {
  const _HintCapsule();

  @override
  State<_HintCapsule> createState() => _HintCapsuleState();
}

class _HintCapsuleState extends State<_HintCapsule> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) => MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: NewsIsland.open,
          child: SizedBox(
            width: NewsIsland.hintWidth,
            height: NewsIsland.stripHeight,
            child: Center(
              child: AnimatedContainer(
                duration: FgMotion.of(150),
                curve: Curves.easeOutCubic,
                width: NewsIsland.hintWidth,
                height: NewsIsland.hintHeight,
                decoration: BoxDecoration(
                  color: _hovered ? Palette.accent : Palette.muted,
                  borderRadius:
                      BorderRadius.circular(NewsIsland.hintHeight / 2),
                ),
              ),
            ),
          ),
        ),
      );
}

/// 标题行内切换箭头：只保留白色 chevron，无按钮背景。
/// 作为 Row 的子项，随 Row 的 crossAxisAlignment.center 相对标题垂直居中。
class _SideArrow extends StatefulWidget {
  const _SideArrow({
    required this.icon,
    required this.onTap,
    required this.shift,
  });

  final IconData icon;
  final VoidCallback onTap;
  /// 水平平移量：左箭头为负（向外），右箭头为正（向外）。
  final double shift;

  @override
  State<_SideArrow> createState() => _SideArrowState();
}

class _SideArrowState extends State<_SideArrow> {
  // 与图标同宽（32）；图标本身的视觉留白由 shift 向外补偿。
  static const double _size = FgGrid.cell;
  bool _hover = false;

  @override
  Widget build(BuildContext context) => Transform.translate(
        offset: Offset(widget.shift, 0),
        child: SizedBox(
          width: _size,
          height: _size,
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            onEnter: (_) => setState(() => _hover = true),
            onExit: (_) => setState(() => _hover = false),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: widget.onTap,
              child: Icon(
                widget.icon,
                color: _hover ? Colors.white : const Color(0xDCFFFFFF),
                size: FgGrid.cell,
                shadows: const [
                  Shadow(offset: Offset(0, 1), blurRadius: 3, color: Color(0xB3000000)),
                ],
              ),
            ),
          ),
        ),
      );
}

/// 分页指示器：与商店轮播同款——激活条 8→18 平滑加宽，
/// 旧激活条 18→8 收窄，其余固定 8；粉色=当前，灰色=其他。
class _PageDots extends StatelessWidget {
  const _PageDots({
    required this.count,
    required this.from,
    required this.to,
    required this.slide,
  });

  final int count;
  final int from;
  final int to;
  final Animation<double> slide;

  static const double _base = 8;
  static const double _active = 18;
  static const double _gap = 6;
  static const double _height = FgSpacing.gap * 0.5;

  @override
  Widget build(BuildContext context) {
    if (count <= 0) return const SizedBox.shrink();
    return AnimatedBuilder(
      animation: slide,
      builder: (context, _) {
        // eased 必须在 builder 内实时取：外层 build 时算好的固定值不会随每帧更新，
        // 指示条就永远停在终态宽度，看着像「没有动画」。与商店轮播完全同款。
        final eased = Curves.easeOutCubic.transform(slide.value);
        final active = to % count;
        final widths = <double>[
          for (var i = 0; i < count; i++)
            if (i == active)
              _base + (_active - _base) * eased
            else if (slide.isAnimating && i == from % count)
              _active - (_active - _base) * eased
            else
              _base,
        ];
        final total = widths.fold<double>(0, (sum, w) => sum + w) + _gap * (count - 1);
        var x = 0.0;
        final bars = <Widget>[];
        for (var i = 0; i < count; i++) {
          bars.add(
            Positioned(
              left: x,
              top: 0,
              width: widths[i],
              height: _height,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => NewsIsland.select(i, count),
                child: Center(
                  child: Container(
                    width: double.infinity,
                    height: 4,
                    decoration: BoxDecoration(
                      color: i == active ? Palette.accent : Palette.muted,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ),
              ),
            ),
          );
          x += widths[i] + _gap;
        }
        return SizedBox(width: total, height: _height, child: Stack(children: bars));
      },
    );
  }
}

/// 新闻图片 + 全图一层纯色半透明黑遮罩（与库存壁纸同款）。
/// 切换图片时用与主界面 Main Story 同款的羽化擦除：右箭头向左擦、左箭头向右擦。
/// 标题自然顶部定位，左右切换箭头与标题同一 Row 并相对标题垂直居中（箭头对齐标题）；
/// 箭头不再占用卡片中部，正文左下角左对齐、占满标题下到指示器上的可用高度。
/// 配图经 NewsStore.imageProvider 优先读本地 news 缓存，无缓存才走线上。
class _NewsArt extends StatefulWidget {
  const _NewsArt({required this.item, required this.count});

  final NewsItem item;
  final int count;

  @override
  State<_NewsArt> createState() => _NewsArtState();
}

class _NewsArtState extends State<_NewsArt>
    with SingleTickerProviderStateMixin {
  /// 与 Main Story 擦除同款：600ms、fastOutSlowIn、300% 遮罩滑动、
  /// stops 0.35~0.65 的羽化带（见 splash_app.dart 的 openingWipe）。
  late final AnimationController _wipe = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 600),
  );
  late final Animation<double> _eased = CurvedAnimation(
    parent: _wipe,
    curve: Curves.fastOutSlowIn,
  );

  late String? _shownUrl;
  String? _outgoingUrl;
  /// +1 = 向左擦除（右箭头），-1 = 向右擦除（左箭头）。
  int _wipeDir = 1;

  @override
  void initState() {
    super.initState();
    _shownUrl = widget.item.imageUrl;
    _wipe.value = 1;
    _wipe.addStatusListener((status) {
      if (status == AnimationStatus.completed &&
          mounted &&
          _outgoingUrl != null) {
        setState(() => _outgoingUrl = null);
      }
    });
  }

  @override
  void didUpdateWidget(covariant _NewsArt oldWidget) {
    super.didUpdateWidget(oldWidget);
    final incoming = widget.item.imageUrl;
    if (incoming == _shownUrl) return;
    _outgoingUrl = _shownUrl;
    _shownUrl = incoming;
    _wipeDir = NewsIsland.lastStep;
    if (FgMotion.instant) {
      _outgoingUrl = null;
      _wipe.value = 1;
    } else {
      _wipe.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _wipe.dispose();
    super.dispose();
  }

  Widget _imageLayer(String? url) => Image(
        image: NewsStore.imageProvider(url),
        fit: BoxFit.cover,
        gaplessPlayback: true,
        errorBuilder: (context, error, stack) =>
            const ColoredBox(color: Palette.cardSolid),
      );

  @override
  Widget build(BuildContext context) {
    // 语言切换时重建，确保简中/繁中与其余语言之间即时切换译文/原文。
    return ValueListenableBuilder<String>(
      valueListenable: I18n.locale,
      builder: (context, locale, _) => _buildContent(context),
    );
  }

  Widget _buildContent(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        _imageLayer(_shownUrl),
        // 新图完整在下层，旧图在上层被羽化遮罩逐步擦走；不会露出底色。
        if (_outgoingUrl != null)
          AnimatedBuilder(
            animation: _eased,
            builder: (context, child) => ShaderMask(
              blendMode: BlendMode.dstIn,
              shaderCallback: (bounds) {
                final w = bounds.width;
                final t = _eased.value;
                // 起始帧遮罩必须让旧图完整可见，终止帧才完全擦掉旧图，
                // 否则会先露出新图再“回到动画”。两个方向的渐变与位移必须配对。
                // 右箭头：左侧黑右侧透、遮罩左移 → 右侧先消失（向左擦除）。
                // 左箭头：左侧透右侧黑、遮罩右移 → 左侧先消失（向右擦除）。
                final toLeft = _wipeDir > 0;
                final colors = toLeft
                    ? const <Color>[
                        Colors.black,
                        Colors.black,
                        Colors.transparent,
                        Colors.transparent,
                      ]
                    : const <Color>[
                        Colors.transparent,
                        Colors.transparent,
                        Colors.black,
                        Colors.black,
                      ];
                final left = toLeft ? -2 * w * t : -2 * w * (1 - t);
                return LinearGradient(
                  colors: colors,
                  stops: const <double>[0, 0.35, 0.65, 1],
                ).createShader(
                  Rect.fromLTWH(left, 0, 3 * w, bounds.height),
                );
              },
              child: child,
            ),
            child: _imageLayer(_outgoingUrl!),
          ),
        // 与库存壁纸同款：整图一层 20% 纯色半透明黑，无渐变、不加模糊。
        const Positioned.fill(
          child: ColoredBox(color: Color(0x33000000)),
        ),
        // 标题行：标题保持自然顶部定位，左右箭头放进同一 Row，
        // 由 crossAxisAlignment.center 让箭头相对标题垂直居中（箭头对齐标题）。
        Positioned(
          top: FgGrid.half / 2,
          left: FgGrid.half,
          right: FgGrid.half,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              if (widget.count > 1)
                _SideArrow(
                  icon: Icons.chevron_left,
                  shift: -NewsIsland.arrowGlyphInset,
                  onTap: () => NewsIsland.step(-1, widget.count),
                ),
              Expanded(
                child: Text(
                  widget.item.displayTitle,
                  translate: false,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  marquee: false,
                  style: FgText.regular(fontSize: FgType.medium, color: Palette.text),
                ),
              ),
              if (widget.count > 1)
                _SideArrow(
                  icon: Icons.chevron_right,
                  shift: NewsIsland.arrowGlyphInset,
                  onTap: () => NewsIsland.step(1, widget.count),
                ),
            ],
          ),
        ),
        // 正文：左下角左对齐，占满「标题下方 → 指示器上方」的可用高度，
        // 行数上限按卡片高度推导（不再是原先为避开垂直箭头而设的 5 行）。
        Positioned(
          left: FgGrid.half,
          right: FgGrid.half,
          top: FgGrid.cell * 2,
          bottom: FgGrid.cell * 0.5 + FgGrid.half / 2,
          child: Align(
            alignment: Alignment.bottomLeft,
            child: Text(
              widget.item.displayBody.replaceAll(RegExp(r'\s+'), ' ').trim(),
              translate: false,
              textAlign: TextAlign.start,
              maxLines: 8,
              overflow: TextOverflow.ellipsis,
              marquee: false,
              style: FgText.regular(fontSize: FgType.small, color: Palette.text),
            ),
          ),
        ),
      ],
    );
  }
}
