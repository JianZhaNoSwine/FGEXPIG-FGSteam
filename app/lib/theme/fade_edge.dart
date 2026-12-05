import 'fg_ui.dart';
import 'scroll_behavior.dart';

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
  });

  final Widget child;

  /// 上边界是否有隐藏内容需要渐隐。false 时该侧完全不虚化。
  final bool fadeTop;

  /// 下边界是否有隐藏内容需要渐隐。false 时该侧完全不虚化。
  final bool fadeBottom;

  /// 渐隐区占比（0~0.5）。
  final double extent;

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
        return ShaderMask(
          shaderCallback: (bounds) => LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              _topAnim.value > 0 ? Colors.transparent : Colors.white,
              Colors.white,
              Colors.white,
              _bottomAnim.value > 0 ? Colors.transparent : Colors.white,
            ],
            stops: [0.0, topStop, 1.0 - bottomStop, 1.0],
          ).createShader(bounds),
          blendMode: BlendMode.dstIn,
          child: child,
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
  });

  /// 接收 ScrollController 构建滚动视图。
  final Widget Function(ScrollController controller) builder;
  final double extent;

  /// 可选外部控制器：需要外部主动 animateTo（如切页定位）时传入，
  /// 由调用方负责 dispose；不传则内部创建并在 dispose 时释放。
  final ScrollController? controller;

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
    final f = _computeFade();
    // build 内同步缓存，仅为让 _update 的比较基准与当前显示一致，不触发重建。
    _fadeTop = f.top;
    _fadeBottom = f.bottom;
    return FgFadeEdges(
      fadeTop: f.top,
      fadeBottom: f.bottom,
      extent: widget.extent,
      child: widget.builder(_controller),
    );
  }
}
