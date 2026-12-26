import 'fg_ui.dart';
import 'scroll_behavior.dart';

/// 全应用滚动边缘虚化的唯一渐变定义（用户设定：所有页面必须完全一致）。
///
/// 两端只在对应侧确实存在隐藏内容时才渐隐到完全透明；不虚化的一侧保持
/// 白色（dstIn 下表示完全保留）。纵向用于全局滚动区，横向用于社区缩略图条。
/// 任何新的滚动虚化都必须走这里，禁止再在页面里另写一套颜色/色标。
LinearGradient fgEdgeFadeGradient({
  required double leadingStop,
  required double trailingStop,
  required bool leadingFade,
  required bool trailingFade,
  Axis direction = Axis.vertical,
  double leadingInset = 0,
}) {
  // 顶部被固定浮层覆盖时：浮层区间保持不透明，从浮层下沿开始按同一
  // leadingStop 淡入，使露出部分的虚化与其他页面完全一致。
  if (leadingFade && leadingInset > 0) {
    final start = leadingInset.clamp(0.0, 0.98);
    final end = (start + leadingStop).clamp(
      start + 0.001,
      1 - trailingStop - 0.001,
    );
    return LinearGradient(
      begin: direction == Axis.vertical
          ? Alignment.topCenter
          : Alignment.centerLeft,
      end: direction == Axis.vertical
          ? Alignment.bottomCenter
          : Alignment.centerRight,
      colors: [
        Colors.white,
        Colors.transparent,
        Colors.white,
        Colors.white,
        trailingFade ? Colors.transparent : Colors.white,
      ],
      stops: [0.0, start, end, 1 - trailingStop, 1.0],
    );
  }
  return LinearGradient(
    begin: direction == Axis.vertical
        ? Alignment.topCenter
        : Alignment.centerLeft,
    end: direction == Axis.vertical
        ? Alignment.bottomCenter
        : Alignment.centerRight,
    colors: [
      leadingFade ? Colors.transparent : Colors.white,
      Colors.white,
      Colors.white,
      trailingFade ? Colors.transparent : Colors.white,
    ],
    stops: [0.0, leadingStop, 1.0 - trailingStop, 1.0],
  );
}

/// 顶栏 6 胶囊的端部虚化起点：从全圆角端数 2.5 格 / 总宽 3.5 格，余下 1 格淡出。
const double fgCapsuleFadeStart = 2.5 / 3.5;

/// 顶栏胶囊底板渐变（用户设定：从全圆角往小圆角数 2.5 格后开始虚化胶囊）。
///
/// [fadeAtEnd]=true：右端虚化（左侧 3 枚按钮，左全圆角 / 右 5px 小圆角）；
/// false：左端虚化（右侧 3 枚货币胶囊，右全圆角 / 左 5px 小圆角）。
/// 直接给玻璃底板的 BoxDecoration 上色，不套 ShaderMask，避免 BackdropFilter
/// 被遮罩层截断导致采样退化；图标与文本仍完整清晰，只虚化胶囊本身。
LinearGradient fgCapsuleFadeGradient({
  required Color color,
  required bool fadeAtEnd,
}) {
  return LinearGradient(
    begin: fadeAtEnd ? Alignment.centerLeft : Alignment.centerRight,
    end: fadeAtEnd ? Alignment.centerRight : Alignment.centerLeft,
    colors: [color, color, color.withValues(alpha: 0)],
    stops: [0.0, fgCapsuleFadeStart, 1.0],
  );
}

/// 统一的滚动边缘遮罩：把渐变两端各外扩 [_overscan] 像素再裁回原边界。
///
/// 外扩只为把透明端点移出可见区、避开 150% DPR 下的半像素缝；视觉优先，
/// 不做大范围外扩：1px 时可见最外一行的 alpha 约 1%，与昨天完全虚化的
/// 强度几乎一致。纵向/横向都走这里，保证所有滚动区的强度与边缘行为一致。
class FgEdgeFadeMask extends StatelessWidget {
  const FgEdgeFadeMask({
    super.key,
    required this.child,
    required this.leadingStop,
    required this.trailingStop,
    required this.leadingFade,
    required this.trailingFade,
    this.direction = Axis.vertical,
    this.leadingInset = 0,
  });

  static const double _overscan = 1;

  final Widget child;
  final double leadingStop;
  final double trailingStop;
  final bool leadingFade;
  final bool trailingFade;
  final Axis direction;

  /// 顶部固定浮层覆盖高度（逻辑像素）：虚化从浮层下沿才开始。
  final double leadingInset;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final vertical = direction == Axis.vertical;
        final visible = vertical ? constraints.maxHeight : constraints.maxWidth;
        final cross = vertical ? constraints.maxWidth : constraints.maxHeight;
        if (!visible.isFinite || !cross.isFinite) {
          return ShaderMask(
            shaderCallback: (bounds) => fgEdgeFadeGradient(
              direction: direction,
              leadingStop: leadingStop,
              trailingStop: trailingStop,
              leadingFade: leadingFade,
              trailingFade: trailingFade,
              leadingInset: 0,
            ).createShader(bounds),
            blendMode: BlendMode.dstIn,
            child: child,
          );
        }

        // 遮罩比可见区两端各大 1px；色标按可见区/遮罩比例收缩，
        // 保证虚化区在可见部分仍占 extent，不会被稀释。
        final total = visible + 2 * _overscan;
        final k = visible / total;
        return ClipRect(
          child: OverflowBox(
            alignment: Alignment.topLeft,
            maxWidth: double.infinity,
            maxHeight: double.infinity,
            child: Transform.translate(
              offset: vertical
                  ? Offset(0, -_overscan)
                  : Offset(-_overscan, 0),
              child: ShaderMask(
                shaderCallback: (bounds) => fgEdgeFadeGradient(
                  direction: direction,
                  leadingStop: leadingStop * k,
                  trailingStop: trailingStop * k,
                  leadingFade: leadingFade,
                  trailingFade: trailingFade,
                  leadingInset: (leadingInset + _overscan) / total,
                ).createShader(bounds),
                blendMode: BlendMode.dstIn,
                child: Padding(
                  padding: vertical
                      ? const EdgeInsets.symmetric(vertical: _overscan)
                      : const EdgeInsets.symmetric(horizontal: _overscan),
                  child: SizedBox(
                    width: vertical ? cross : visible,
                    height: vertical ? visible : cross,
                    child: child,
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// 全局滚动虚化组件（用户设定 2026-11-23：成就卡同款，动态卡/好友卡统一）。
///
/// 规则：
/// - 中间滚动时，上下两侧一律虚化（内容确实被裁切）；
/// - 滚到某侧边缘时，若边缘项完整显示（滚动位置对齐项边界）则不虚化，
///   否则虚化；该侧没有隐藏内容时不虚化。
/// - 各行高度边界由 [boundaries] 提供（累积位置，首项 0、末项=内容总高）。
/// - 虚化在 build 内按当前滚动位置 + 视口实时计算，首帧即正确；
///   参数变化由 FgFadeEdges 内部走 280ms 补间。
///
/// 统一使用 [FgScrollController]（平滑滚轮）+ [FgScrollPhysics]，滚动条隐藏。
class FgItemFadeScroll extends StatefulWidget {
  const FgItemFadeScroll({
    super.key,
    required this.controller,
    required this.boundaries,
    required this.child,
    this.extent = 0.14,
  });

  /// 外部持有的滚动控制器（各卡自行创建/释放，便于数据变化时主动定位）。
  final FgScrollController controller;

  /// 各行累积高度边界：首项必须是 0，末项为内容总高。
  final List<double> boundaries;

  /// 滚动内容（通常是 Column，子项高度与 boundaries 一一对应）。
  final Widget child;

  /// 渐隐区占比。
  final double extent;

  @override
  State<FgItemFadeScroll> createState() => _FgItemFadeScrollState();
}

class _FgItemFadeScrollState extends State<FgItemFadeScroll> {
  bool _fadeTop = false;
  bool _fadeBottom = false;

  bool _isOnBoundary(double pos) {
    const epsilon = 1.5;
    for (final b in widget.boundaries) {
      if ((pos - b).abs() <= epsilon) return true;
    }
    return false;
  }

  ({bool top, bool bottom}) _computeFade(double pixels, double viewport) {
    const edgeEpsilon = 1.0;
    final total = widget.boundaries.isEmpty ? 0.0 : widget.boundaries.last;
    final atTop = pixels <= edgeEpsilon;
    final atBottom = pixels + viewport >= total - edgeEpsilon;
    final atEdge = atTop || atBottom;
    final hasAbove = pixels > edgeEpsilon;
    final hasBelow = pixels + viewport < total - edgeEpsilon;
    return (
      top: !hasAbove
          ? false
          : atEdge
          ? !_isOnBoundary(pixels)
          : true,
      bottom: !hasBelow
          ? false
          : atEdge
          ? !_isOnBoundary(pixels + viewport)
          : true,
    );
  }

  void _onScroll() {
    if (!widget.controller.hasClients) return;
    final position = widget.controller.position;
    final f = _computeFade(position.pixels, position.viewportDimension);
    if (f.top != _fadeTop || f.bottom != _fadeBottom) {
      setState(() {
        _fadeTop = f.top;
        _fadeBottom = f.bottom;
      });
    }
  }

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onScroll);
  }

  @override
  void didUpdateWidget(covariant FgItemFadeScroll oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onScroll);
      widget.controller.addListener(_onScroll);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onScroll);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        // 必须在 builder 内实时读取：build 执行时 ScrollPosition 往往还没
        // attach，此时 position.pixels 为 0；currentOffset 在未 attach 时会回退
        // 到注入的初始进度，保证展开/收起重建后首帧虚化即为正确值，不必等
        // 用户滚动才刷新。
        final pixels = widget.controller.currentOffset;
        final viewport = constraints.maxHeight.isFinite
            ? constraints.maxHeight
            : (widget.controller.hasClients
                  ? widget.controller.position.viewportDimension
                  : 0.0);
        final f = _computeFade(pixels, viewport);
        _fadeTop = f.top;
        _fadeBottom = f.bottom;
        return FgFadeEdges(
          fadeTop: f.top,
          fadeBottom: f.bottom,
          extent: widget.extent,
          child: SingleChildScrollView(
            controller: widget.controller,
            physics: const FgScrollPhysics(),
            child: widget.child,
          ),
        );
      },
    );
  }
}

/// 全局滚动渐隐规则（用户设定，2026-11-19）：
/// 滚动区的上、下边界，仅在内容确实被截断（该侧还有隐藏内容）时才虚化到透明；
/// 内容未截断的一侧不虚化，保持清晰。以后所有滚动区统一套用，无需重复说明。
///
/// 虚化的出现/消失走补间动画（约 280ms easeOutCubic），不瞬间跳变。
class FgFadeEdges extends StatefulWidget {
  const FgFadeEdges({
    super.key,
    required this.child,
    this.fadeTop = true,
    this.fadeBottom = true,
    this.extent = 0.14,
    this.direction = Axis.vertical,
    this.topInset = 0,
  });

  final Widget child;

  /// 滚动方向：vertical 时 fadeTop/fadeBottom 对应上/下，
  /// horizontal 时对应左/右（沿用同一套渐变定义与补间）。
  final Axis direction;

  /// 上边界是否有隐藏内容需要渐隐。false 时该侧完全不虚化。
  final bool fadeTop;

  /// 下边界是否有隐藏内容需要渐隐。false 时该侧完全不虚化。
  final bool fadeBottom;

  /// 渐隐区占比（0~0.5）。
  final double extent;

  /// 顶部固定浮层覆盖高度（逻辑像素）：虚化从浮层下沿起按 extent 淡入。
  final double topInset;

  @override
  State<FgFadeEdges> createState() => _FgFadeEdgesState();
}

class _FgFadeEdgesState extends State<FgFadeEdges>
    with TickerProviderStateMixin {
  static const Duration _animDuration = Duration(milliseconds: 280);
  static const Curve _animCurve = Curves.easeOutCubic;

  late final AnimationController _topCtrl = AnimationController(
    vsync: this,
    duration: _animDuration,
  );
  late final AnimationController _bottomCtrl = AnimationController(
    vsync: this,
    duration: _animDuration,
  );

  late final Animation<double> _topAnim = CurvedAnimation(
    parent: _topCtrl,
    curve: _animCurve,
  );
  late final Animation<double> _bottomAnim = CurvedAnimation(
    parent: _bottomCtrl,
    curve: _animCurve,
  );

  @override
  void initState() {
    super.initState();
    if (widget.fadeTop) _topCtrl.value = 1.0;
    if (widget.fadeBottom) _bottomCtrl.value = 1.0;
  }

  @override
  void didUpdateWidget(covariant FgFadeEdges oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.fadeTop != oldWidget.fadeTop) {
      widget.fadeTop ? _topCtrl.forward() : _topCtrl.reverse();
    }
    if (widget.fadeBottom != oldWidget.fadeBottom) {
      widget.fadeBottom ? _bottomCtrl.forward() : _bottomCtrl.reverse();
    }
  }

  @override
  void dispose() {
    _topCtrl.dispose();
    _bottomCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final e = widget.extent.clamp(0.0, 0.5);
    return AnimatedBuilder(
      animation: Listenable.merge([_topCtrl, _bottomCtrl]),
      builder: (context, child) {
        final topStop = e * _topAnim.value;
        final bottomStop = e * _bottomAnim.value;
        // 始终保留 ShaderMask 层：若在两侧都不虚化时直接返回 child，
        // child(Scrollable) 在 Element 树中的父节点会随 fade 状态切换而变化，
        // 导致 ScrollPosition 被重建、滚动位置归零。用 gradient 控制即可。
        // 透明端点放在遮罩外扩区里（仅 1px），可见边界 alpha 约 1%，
        // 保持昨天完全虚化到透明的视觉，不牺牲强度去掩盖半像素缝。
        return FgEdgeFadeMask(
          direction: widget.direction,
          leadingStop: topStop,
          trailingStop: bottomStop,
          leadingFade: _topAnim.value > 0,
          trailingFade: _bottomAnim.value > 0,
          leadingInset: _topAnim.value > 0 ? widget.topInset : 0,
          child: child!,
        );
      },
      child: widget.child,
    );
  }
}

/// 按滚动位置自动判断上下边界是否需要渐隐的便捷包装。
///
/// 无需手动管理 ScrollController：内部创建并传入 [builder]，
/// 依据 extentBefore / extentAfter 决定是否渐隐该侧。
class FgScrollFade extends StatefulWidget {
  const FgScrollFade({
    super.key,
    required this.builder,
    this.extent = 0.14,
    this.controller,
    this.enabled = true,
    this.direction = Axis.vertical,
  });

  /// 接收 ScrollController 构建滚动视图。
  final Widget Function(ScrollController controller) builder;
  final double extent;

  /// 可选外部控制器：需要外部主动 animateTo（如切页定位）时传入，
  /// 由调用方负责 dispose；不传则内部创建并在 dispose 时释放。
  final ScrollController? controller;

  /// 是否启用上下渐隐。固定不滚、内容恰好占满视口的页面传 false，
  /// 避免浮点误差让 extentAfter>1 误触发底部虚化（如个人日历页）。
  final bool enabled;

  /// 滚动方向：传给 FgFadeEdges 决定渐隐落在上/下还是左/右。
  final Axis direction;

  @override
  State<FgScrollFade> createState() => _FgScrollFadeState();
}

class _FgScrollFadeState extends State<FgScrollFade> {
  final ScrollController _internal = ScrollController();
  bool _fadeTop = false;
  bool _fadeBottom = false;

  /// 始终优先用外部控制器；外部控制器由调用方持有/dispose。
  ScrollController get _controller => widget.controller ?? _internal;

  /// 虚化一律按「当前实际滚动位置 + 当前内容高度」计算，不缓存跨内容的旧值。
  /// 此前把结果存在 _fadeTop/_fadeBottom 里，切页后新内容更短、位置被 clamp
  /// 到 0 时不会触发任何滚动通知，旧页残留的「顶部需虚化」就一直留在新页开头。
  ({bool top, bool bottom}) _computeFade() {
    final position = _controller.hasClients ? _controller.position : null;
    // 首帧布局未完成（viewport=0）时先不虚化，下一帧再按真实尺寸重算。
    if (position == null || position.viewportDimension <= 0) {
      return (top: false, bottom: false);
    }
    return (top: position.extentBefore > 1, bottom: position.extentAfter > 1);
  }

  void _update() {
    final f = _computeFade();
    if (f.top != _fadeTop || f.bottom != _fadeBottom) {
      setState(() {
        _fadeTop = f.top;
        _fadeBottom = f.bottom;
      });
    }
  }

  /// 内容替换/控制器切换后，滚动位置可能在布局阶段被静默 clamp，
  /// 全程没有滚动通知；必须在新帧主动重算一次。
  void _recomputeNextFrame() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _update();
    });
  }

  @override
  void initState() {
    super.initState();
    // 必须监听实际使用的控制器（外部传入时是 widget.controller，而非 _internal），
    // 否则外部控制器的滚动不会触发虚化更新，虚化停在首帧状态。
    _controller.addListener(_update);
    _recomputeNextFrame();
  }

  @override
  void didUpdateWidget(covariant FgScrollFade oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldController = oldWidget.controller ?? _internal;
    final newController = widget.controller ?? _internal;
    if (oldController != newController) {
      oldController.removeListener(_update);
      newController.addListener(_update);
    }
    _recomputeNextFrame();
  }

  @override
  void dispose() {
    _controller.removeListener(_update);
    _internal.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.builder(_controller);
    final f = _computeFade();
    // build 内同步缓存，仅为让 _update 的比较基准与当前显示一致，不触发重建。
    _fadeTop = f.top;
    _fadeBottom = f.bottom;
    return FgFadeEdges(
      fadeTop: f.top,
      fadeBottom: f.bottom,
      extent: widget.extent,
      direction: widget.direction,
      child: widget.builder(_controller),
    );
  }
}
