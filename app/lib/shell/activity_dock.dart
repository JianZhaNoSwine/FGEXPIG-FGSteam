import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../theme/fg_ui.dart';

import '../account/auth_store.dart';
import '../account/dock_collection_store.dart';
import '../i18n/i18n.dart';
import '../theme/grid.dart';
import '../activities/activity_cache.dart';
import '../activities/activity_catalog.dart';
import '../activities/map_store.dart';
import '../theme/motion.dart';
import '../theme/palette.dart';
import '../theme/spacing.dart';
import '../theme/typography.dart';

/// 彩色合集刻度间距：原 12px 的双倍。
const double _rulerStep = 24;

/// 白色底刻度保持原来的 12px 间距与固定范围，不随合集数伸缩。
const double _rulerBaseStep = 12;

/// 刻度条基础宽度：7 个合集以内固定；之后每多 1 个合集左右各多画 1 格。
const double _rulerBaseWidth = 260;

/// [count] 可为动画中的小数：宽度随之连续伸缩，不直接跳变。
double _rulerWidthForCount(double count) =>
    _rulerBaseWidth + (count > 7 ? (count - 7) * 2 * FgGrid.cell : 0.0);

/// 单根刻度线的可点击宽度（小于间距，避免点到背景也命中）。
const double _tickHitWidth = 14;

class ActivityDock extends StatefulWidget {
  const ActivityDock({
    super.key,
    required this.selected,
    required this.onSelected,
    this.dataRevision = 0,
    this.collectionIndex = 0,
    this.onOpenDetail,
    this.onSelectCollection,
  });

  final int selected;
  final ValueChanged<int> onSelected;

  /// 云数据库目录版本：列表整体替换时即使下标不变也要重置视觉中心。
  final int dataRevision;

  /// 当前合集下标：切换合集时底栏卡片列表会整体替换，需要重置视觉中心。
  final int collectionIndex;

  /// 点击刻度条主体：进入库存详情编辑区。
  final VoidCallback? onOpenDetail;

  /// 刻度线切换合集（0=默认粉色，1..n=自定义合集）。
  final ValueChanged<int>? onSelectCollection;

  /// 选中卡片的放大倍数：普通卡片 4x2 格，选中卡片 5x2.5 格（1.25 倍）。
  static const double activeScale = 1.25;
  static const double rulerHeight = 16;

  /// 网格尺寸：普通卡片 4x2 格（1 格 = 32）。
  static const double cardHeight = 64;
  static const double cardWidth = 128;

  /// 卡片行与刻度线之间的间距：使卡片底正好落在倒数第 2 行网格底部。
  static const double rulerGap = 8;

  /// 坞的整体高度（卡片行 + 间距 + 刻度）。
  static double heightFor(Size size) =>
      cardHeight * activeScale + rulerGap + rulerHeight;

  @override
  State<ActivityDock> createState() => _ActivityDockState();
}

class _ActivityDockState extends State<ActivityDock>
    with TickerProviderStateMixin {
  /// 可视范围：中间 + 左右各 4 张。
  static const int _radius = 4;

  AnimationController? _settle;
  Timer? _reportTimer;
  late double _offset = widget.selected.toDouble();
  double _slot = 1;

  /// 活动不足一屏时是单条有限队列（有头有尾），达到可见卡片数才循环。
  bool _circular = true;

  /// 鼠标是否停留在最底部 1 格高的间距行（刻度所在行）。
  bool _bottomHover = false;

  /// 刻度线上长按拖动切换合集时的累计位移（像素）。
  double _rulerDragX = 0;
  double? _lastRulerX;
  static const double _rulerSwitchStep = 20;

  /// 刻度滚轮：先累计方向，停下 0.5 秒后才真正切合集与活动，
  /// 避免连续滚动时壁纸/音乐被反复换掉，同时让切换足够跟手。
  static const Duration _rulerScrollDelay = Duration(milliseconds: 500);
  Timer? _rulerScrollTimer;
  int _rulerScrollSteps = 0;

  void _switchCollection(int delta) {
    // 拖动/点击切换时丢弃尚未落地的滚轮累计，避免随后又跳一次。
    _rulerScrollTimer?.cancel();
    _rulerScrollTimer = null;
    if (_rulerScrollSteps != 0) setState(() => _rulerScrollSteps = 0);
    final colors = DockCollectionStore.rulerColors;
    if (colors.isEmpty) return;
    final current = DockCollectionStore.activeIndex.value;
    final next = (current + delta).clamp(0, colors.length - 1);
    if (next == current) return;
    widget.onSelectCollection?.call(next);
  }

  void _onRulerScroll(PointerScrollEvent event) {
    final delta = event.scrollDelta.dy.abs() > event.scrollDelta.dx.abs()
        ? event.scrollDelta.dy
        : event.scrollDelta.dx;
    if (delta.abs() < 0.5) return;
    _rulerScrollSteps += delta > 0 ? 1 : -1;
    // 高亮立刻跟滚轮走；真正切合集仍等停下 0.5 秒后统一提交。
    setState(() {});
    _rulerScrollTimer?.cancel();
    _rulerScrollTimer = Timer(_rulerScrollDelay, () {
      if (!mounted) return;
      final steps = _rulerScrollSteps;
      _switchCollection(steps);
    });
  }

  /// 当前合集占用的活动（默认项=现有底栏 9 格；自定义项=合集内 9 格）。
  /// 空槽不参与显示；只有默认合集全空时才退回活动全集。
  /// 自定义合集只显示账号已拥有的活动，没有的不显示；默认合集照常全部显示。
  List<String> _slotActivities() {
    // 访客没有库存合集：底栏直接铺开全部 display=1 的活动。
    if (AuthStore.isGuest) return ActivityCatalog.orderedIds;
    final slots = DockCollectionStore.currentSlots
        .where((id) => id.isNotEmpty)
        .toList();
    final custom = DockCollectionStore.activeIndex.value > 0;
    if (custom) {
      final owned = MapStore.ownedActivityIds;
      if (owned.isNotEmpty) return slots.where(owned.contains).toList();
      return slots;
    }
    if (slots.isEmpty) return ActivityCatalog.ids;
    return slots;
  }

  int get _count => _slotActivities().length;

  /// 可见卡片数：小窗口 7、大窗口 9；达到此数才构成循环。
  int _visibleCount(double dockW) => (dockW / _slot).floor().clamp(7, 9);

  int _indexOf(int virtualIndex) {
    if (_count == 0) return 0;
    if (!_circular) return virtualIndex.clamp(0, _count - 1);
    return ((virtualIndex % _count) + _count) % _count;
  }

  /// 虚拟下标对应的活动；有限队列两端之外返回 null（空占位卡片）。
  String? _activityAt(int virtualIndex, List<String> activities) {
    if (_count == 0) return null;
    if (!_circular && (virtualIndex < 0 || virtualIndex >= _count)) {
      return null;
    }
    return activities[_indexOf(virtualIndex)];
  }

  /// 合集名字（默认合集显示「默认」）。
  String get _collectionName => DockCollectionStore.currentName;

  @override
  void didUpdateWidget(covariant ActivityDock oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 切换合集或外部改选中：卡片列表/视觉中心必须直接落到当前选中项。
    // 不能因为还有动画/上报定时器就跳过，否则启动期云端数据晚到时底栏
    // 会继续停在兜底下标对应的第 1 格（JFES115）。
    if (widget.collectionIndex != oldWidget.collectionIndex ||
        widget.dataRevision != oldWidget.dataRevision ||
        widget.selected != oldWidget.selected) {
      _settle?.stop();
      _reportTimer?.cancel();
      if (_offset != widget.selected.toDouble()) {
        setState(() => _offset = widget.selected.toDouble());
      }
    }
  }

  @override
  void dispose() {
    _reportTimer?.cancel();
    _rulerScrollTimer?.cancel();
    _settle?.dispose();
    super.dispose();
  }

  /// 停止滚动后再上报选中，避免连续切换时频繁更换壁纸。
  void _scheduleReport() {
    _reportTimer?.cancel();
    _reportTimer = Timer(const Duration(milliseconds: 250), () {
      if (!mounted) return;
      final selected = _indexOf(_offset.round());
      if (selected != widget.selected) widget.onSelected(selected);
    });
  }

  void _animateTo(double target) {
    _settle?.dispose();
    _reportTimer?.cancel();
    final distance = (target - _offset).abs();
    final duration = Duration(
      milliseconds: (240 + distance * 55).clamp(240, 720).round(),
    );
    final controller = AnimationController(vsync: this, duration: duration);
    _settle = controller;
    final from = _offset;
    final animation = CurvedAnimation(
      parent: controller,
      curve: Curves.easeOutCubic,
    );
    controller.addListener(() {
      if (!mounted) return;
      setState(() => _offset = from + (target - from) * animation.value);
    });
    controller.addStatusListener((status) {
      if (status != AnimationStatus.completed || !mounted) return;
      _offset = target;
      _scheduleReport();
    });
    controller.forward();
  }

  void _commit(int virtualIndex) {
    if (_count == 0) return;
    // 有限队列不能越过头尾；循环队列仍按虚拟下标取模。
    final target =
        (_circular
                ? virtualIndex.toDouble()
                : virtualIndex.clamp(0, _count - 1).toDouble())
            .toDouble();
    if (target == _offset) {
      _scheduleReport();
      return;
    }
    _animateTo(target);
  }

  void _onDragStart(DragStartDetails details) {
    _reportTimer?.cancel();
    _settle?.stop();
  }

  void _onDragUpdate(DragUpdateDetails details) {
    if (_slot <= 0 || _count == 0) return;
    setState(() {
      var next = _offset - details.delta.dx / _slot;
      if (!_circular) {
        next = next.clamp(0.0, (_count - 1).toDouble());
      }
      _offset = next;
    });
  }

  void _onDragEnd(DragEndDetails details) {
    _commit(_offset.round());
  }

  void _onPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    final dy = event.scrollDelta.dy;
    if (dy.abs() < 0.5) return;
    _commit(_offset.round() + (dy > 0 ? 1 : -1));
  }

  @override
  Widget build(BuildContext context) {
    // 用实际分配到的宽度而不是 MediaQuery：固定尺寸动画期间整壳被钉在预设
    // 尺寸的左上角，子窗口却是整块工作区，用 MediaQuery 会把卡片行的中心
    // 算偏，在大窗口下能直接看出底栏卡片没有居中。
    return LayoutBuilder(
      builder: (context, constraints) {
        final media = MediaQuery.sizeOf(context);
        final dockW = constraints.hasBoundedWidth
            ? constraints.maxWidth
            : media.width;
        final size = Size(dockW, media.height);
        final cardH = ActivityDock.cardHeight;
        final cardW = ActivityDock.cardWidth;
        _slot = cardW + FgSpacing.gap;
        final rowH = cardH * ActivityDock.activeScale;
        final top = (rowH - cardH) / 2;
        final center = dockW / 2;
        final active = _offset.round();
        final pushAmount = cardW * (ActivityDock.activeScale - 1) / 2;
        // 每次布局按当前宽度决定有限/循环：小窗口 7、大窗口 9。
        _circular = _count >= _visibleCount(dockW);

        final cards = <Widget>[];
        final slotActivities = _slotActivities();
        for (var i = active - _radius; i <= active + _radius; i++) {
          final delta = (i - _offset) * _slot;
          // 让位只加在选中卡两侧的邻卡上；选中卡自身保持纯平移，不产生额外位移。
          final push = i > active
              ? pushAmount
              : (i < active ? -pushAmount : 0.0);
          final left = center + delta + push - cardW / 2;
          final activity = _activityAt(i, slotActivities);
          cards.add(
            Positioned(
              key: ValueKey('dock-card-$i'),
              left: left,
              top: top,
              width: cardW,
              height: cardH,
              child: _DockCard(
                activity: activity,
                collectionKey: widget.collectionIndex,
                active: activity != null && i == active,
                onTap: activity == null ? null : () => _commit(i),
              ),
            ),
          );
        }
        return SizedBox(
          width: dockW,
          height: ActivityDock.heightFor(size),
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned(
                left: 0,
                top: 0,
                width: dockW,
                height: rowH,
                child: MouseRegion(
                  cursor: SystemMouseCursors.grab,
                  child: Listener(
                    onPointerSignal: _onPointerSignal,
                    child: GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      onHorizontalDragStart: _onDragStart,
                      onHorizontalDragUpdate: _onDragUpdate,
                      onHorizontalDragEnd: _onDragEnd,
                      child: Stack(
                        clipBehavior: Clip.none,
                        children: [for (final card in cards) card],
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height: ActivityDock.rulerHeight,
                child: ValueListenableBuilder<int>(
                  valueListenable: DockCollectionStore.revision,
                  builder: (context, _, __) {
                    // 访客不存在合集，彩色刻度与合集信息条一并隐藏。
                    final colors = AuthStore.isGuest
                        ? const <int>[]
                        : DockCollectionStore.rulerColors;
                    final active = DockCollectionStore.activeIndex.value;
                    final count = colors.length;
                    // 滚轮期间刻度高亮实时跟到目标位置；0.5 秒后才真正切合集，
                    // 那时 active 已经等于这个位置，高亮不会回跳。
                    final upper = count == 0 ? 0 : count - 1;
                    final previewActive = (active + _rulerScrollSteps)
                        .clamp(0, upper)
                        .toDouble();
                    // 刻度条宽度/刻度位置随合集数平滑变化：新增或删除合集时
                    // 从旧值补间到新值，而不是整条刻度直接跳到新尺寸。
                    return Listener(
                      onPointerSignal: (event) {
                        if (event is PointerScrollEvent) _onRulerScroll(event);
                      },
                      child: TweenAnimationBuilder<double>(
                        tween: Tween<double>(
                          begin: count.toDouble(),
                          end: count.toDouble(),
                        ),
                        duration: FgMotion.of(280),
                        curve: Curves.easeOutCubic,
                        builder: (context, shownCount, _) {
                          final width = _rulerWidthForCount(shownCount);
                          final centerX = dockW / 2;
                          // 访客没有彩色合集：painter 按 1 条粉线绘制
                          // （见 _RulerPainter 的 count 兜底），中点须为 0，
                          // 否则 mid=(0-1)/2 会把粉线推到中心右侧半格。
                          final mid = colors.isEmpty
                              ? 0.0
                              : (shownCount - 1) / 2;
                          // 切换合集时选中刻度从旧位置平滑滑到新位置，
                          // 原刻度收缩、目标刻度放大，而不是瞬间换高亮。
                          return TweenAnimationBuilder<double>(
                            tween: Tween<double>(
                              begin: active.toDouble(),
                              end: previewActive,
                            ),
                            duration: FgMotion.of(280),
                            curve: Curves.easeOutCubic,
                            builder: (context, shownActive, _) {
                              return Stack(
                                children: [
                                  Positioned.fill(
                                    child: CustomPaint(
                                      painter: _RulerPainter(
                                        colors,
                                        shownActive,
                                        width,
                                        mid,
                                        shownCount,
                                      ),
                                    ),
                                  ),
                                  // 背景只保留滚轮/拖动切换；点击空白不再进详情。
                                  Positioned(
                                    left: 24,
                                    right: 24,
                                    top: 0,
                                    bottom: 0,
                                    child: GestureDetector(
                                      behavior: HitTestBehavior.opaque,
                                      onLongPressStart: (details) {
                                        _rulerDragX = 0;
                                        _lastRulerX = details.globalPosition.dx;
                                      },
                                      onLongPressMoveUpdate: (details) {
                                        final x = details.globalPosition.dx;
                                        _rulerDragX += x - (_lastRulerX ?? x);
                                        _lastRulerX = x;
                                        if (_rulerDragX.abs() <
                                            _rulerSwitchStep) {
                                          return;
                                        }
                                        _switchCollection(
                                          _rulerDragX > 0 ? 1 : -1,
                                        );
                                        _rulerDragX = 0;
                                      },
                                      onHorizontalDragStart: (_) =>
                                          _rulerDragX = 0,
                                      onHorizontalDragUpdate: (details) {
                                        _rulerDragX += details.delta.dx;
                                        if (_rulerDragX.abs() <
                                            _rulerSwitchStep) {
                                          return;
                                        }
                                        _switchCollection(
                                          _rulerDragX > 0 ? 1 : -1,
                                        );
                                        _rulerDragX = 0;
                                      },
                                    ),
                                  ),
                                  // 每根彩色刻度独立命中：非选中跳到对应合集，
                                  // 选中则进入库存详情；刻度之间的背景无点击行为。
                                  for (var i = 0; i < count; i++)
                                    Positioned(
                                      left:
                                          centerX +
                                          (i - mid) * _rulerStep -
                                          _tickHitWidth / 2,
                                      width: _tickHitWidth,
                                      top: 0,
                                      bottom: 0,
                                      child: MouseRegion(
                                        cursor: SystemMouseCursors.click,
                                        child: GestureDetector(
                                          behavior: HitTestBehavior.opaque,
                                          onTap: () {
                                            if (i == active) {
                                              widget.onOpenDetail?.call();
                                            } else {
                                              widget.onSelectCollection?.call(
                                                i,
                                              );
                                            }
                                          },
                                        ),
                                      ),
                                    ),
                                ],
                              );
                            },
                          );
                        },
                      ),
                    );
                  },
                ),
              ),
              // 最底部 1 格高的间距行：鼠标进入时左右两端显示合集信息。
              // 文本被限制在白色刻度区域之外，单行省略且不越界。
              // 访客没有合集，整行信息条不显示。
              if (!AuthStore.isGuest)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: -8,
                  height: FgGrid.cell,
                  child: MouseRegion(
                    hitTestBehavior: HitTestBehavior.translucent,
                    onEnter: (_) => setState(() => _bottomHover = true),
                    onExit: (_) => setState(() => _bottomHover = false),
                    child: AnimatedOpacity(
                      opacity: _bottomHover ? 1 : 0,
                      duration: FgMotion.of(120),
                      child: IgnorePointer(
                        child: Stack(
                          children: [
                            Positioned(
                              left: FgSpacing.gap,
                              // 用整格高度而非半格：FgType.small(14) 的中文
                              // 实际行高约 18px，半格 16px 会让 FittedBox 按
                              // 高度把字缩小，与更新日志的信息条视觉不一致。
                              top: 0,
                              width: _labelWidth(dockW),
                              height: FgGrid.cell,
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerLeft,
                                child: Text(
                                  _collectionName,
                                  // 默认合集名走翻译；自定义合集名保留用户输入原文。
                                  translate:
                                      DockCollectionStore.activeIndex.value ==
                                      0,
                                  marquee: false,
                                  maxLines: 1,
                                  style: FgText.regular(
                                    fontSize: FgType.small,
                                    color: Palette.text,
                                  ),
                                ),
                              ),
                            ),
                            Positioned(
                              right: FgSpacing.gap,
                              top: 0,
                              width: _labelWidth(dockW),
                              height: FgGrid.cell,
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerRight,
                                child: Text(
                                  I18n.tr(
                                    '第${DockCollectionStore.activeIndex.value}个合集，含$_count个游戏',
                                  ),
                                  translate: false,
                                  marquee: false,
                                  maxLines: 1,
                                  style: FgText.regular(
                                    fontSize: FgType.small,
                                    color: Palette.text,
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
            ],
          ),
        );
      },
    );
  }

  /// 左右信息文本可用宽度：止于白色刻度区之前，避免文字压到刻度线上。
  double _labelWidth(double dockW) {
    final baseHalf = (_rulerBaseWidth / 2 / _rulerBaseStep).floor();
    final extra = (DockCollectionStore.count - 7).clamp(0, 30);
    final tickExtent = (baseHalf + extra) * _rulerBaseStep;
    return (dockW / 2 - tickExtent - FgSpacing.gap).clamp(0.0, dockW / 2);
  }
}

class _DockCard extends StatelessWidget {
  const _DockCard({
    required this.activity,
    required this.collectionKey,
    required this.active,
    required this.onTap,
  });

  /// null = 空占位卡片：照样占 1 个卡位，但不显示 logo、不可选中。
  final String? activity;

  /// 合集下标：切换合集时即使同一个活动仍占同一卡位，logo 也要淡入淡出。
  final int collectionKey;
  final bool active;
  final VoidCallback? onTap;

  static const LiquidGlassSettings _cardSettings = LiquidGlassSettings(
    glassColor: Color(0x33FFFFFF),
    thickness: 10,
    blur: 2.5,
    refractiveIndex: 1.12,
    lightIntensity: 0.4,
    saturation: 1.2,
    glowIntensity: 0.2,
    rimLight: 0.25,
    rimShade: 0.08,
  );

  @override
  Widget build(BuildContext context) {
    final id = activity;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: AnimatedScale(
        scale: active ? ActivityDock.activeScale : 1,
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOutCubic,
        child: Stack(
          fit: StackFit.expand,
          children: [
            GlassContainer(
              useOwnLayer: true,
              quality: GlassQuality.minimal,
              settings: _cardSettings,
              shape: const LiquidRoundedSuperellipse(borderRadius: 12),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 8,
                ),
                // 切合集时只让 logo 交叉淡入淡出，卡片玻璃和位置保持不动。
                child: AnimatedSwitcher(
                  duration: FgMotion.of(180),
                  switchInCurve: Curves.easeOutCubic,
                  switchOutCurve: Curves.easeInCubic,
                  transitionBuilder: (child, animation) =>
                      FadeTransition(opacity: animation, child: child),
                  child: id == null
                      ? SizedBox.shrink(
                          key: ValueKey('dock-empty-$collectionKey'),
                        )
                      : Image(
                          key: ValueKey('dock-logo-$collectionKey-$id'),
                          image: ActivityCache.provider(
                            ActivityCatalog.logo(id),
                          ),
                          fit: BoxFit.contain,
                          errorBuilder: (context, error, stackTrace) =>
                              const SizedBox.shrink(),
                        ),
                ),
              ),
            ),
            // 组件自身的极细淡描边（作用于卡片边界）。
            Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.10),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RulerPainter extends CustomPainter {
  const _RulerPainter(
    this.colors,
    this.active,
    this.width,
    this.mid,
    this.shownCount,
  );

  final List<int> colors;

  /// 动画中的选中下标（小数）：切换合集时高亮从旧刻度滑到新刻度。
  final double active;

  /// 动画中的刻度条宽度与中心下标（小数），让伸缩与刻度位移都平滑。
  final double width;
  final double mid;

  /// 动画中的合集数：白刻度每多 1 个合集只在左右各补 1 根。
  final double shownCount;

  @override
  void paint(Canvas canvas, Size size) {
    final centerX = size.width / 2;
    final centerY = size.height / 2;
    // 白刻度统一按自身 12px 间距连续排布：从第 7 个自定义合集起，每多 1 个
    // 合集左右各补 1 根，仍沿用同一 12px 间距，而不是跳到 1 格（32px）。
    final baseHalf = (_rulerBaseWidth / 2 / _rulerBaseStep).floor();
    final extra = (shownCount - 7).clamp(0.0, 30.0);
    final half = baseHalf + extra.ceil();
    // 动画中的最外侧刻度下标：虚化跟着当前边缘走，合集变多后原先的边缘
    // 自动恢复清晰，不再固定虚化最初的两端。
    final edge = baseHalf + extra;
    final tick = Paint()..color = Colors.white;
    for (var k = -half; k <= half; k++) {
      final absK = k.abs();
      // 新增刻度随 extra 从 0 到 1 平滑淡入，避免整排突然出现。
      final appear = absK <= baseHalf
          ? 1.0
          : (extra - (absK - baseHalf - 1)).clamp(0.0, 1.0);
      if (appear <= 0) continue;
      // 只虚化当前最外侧 4 根：由内至外保留 80%/60%/40%/20%，其余满亮度；
      // edge 是动画中的连续值，虚化随刻度条伸缩平滑过渡。
      final stepsOut = edge - absK;
      final fade = (0.2 + 0.2 * stepsOut).clamp(0.0, 1.0);
      final alpha = 0.5 * fade * appear;
      tick.color = Colors.white.withValues(alpha: alpha);
      canvas.drawRect(
        Rect.fromLTWH(
          centerX + k * _rulerBaseStep - 0.75,
          centerY - 5,
          1.5,
          10,
        ),
        tick,
      );
    }
    final count = colors.isEmpty ? 1 : colors.length;
    for (var i = 0; i < count; i++) {
      final x = centerX + (i - mid) * _rulerStep;
      // 选中下标为小数时，相邻两根刻度按距离分担高亮：源刻度收缩、
      // 目标刻度放大，视觉上像高亮沿着刻度线滑过去。
      final emphasis = (1.0 - (i - active).abs()).clamp(0.0, 1.0);
      final color = colors.isEmpty ? Palette.accent : Color(colors[i]);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(
            center: Offset(x, centerY),
            width: 2.0 + emphasis,
            height: 10.0 + 6.0 * emphasis,
          ),
          const Radius.circular(1.5),
        ),
        Paint()..color = color.withValues(alpha: 0.75 + 0.25 * emphasis),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _RulerPainter oldDelegate) {
    if (active != oldDelegate.active) return true;
    if (width != oldDelegate.width ||
        mid != oldDelegate.mid ||
        shownCount != oldDelegate.shownCount) {
      return true;
    }
    if (colors.length != oldDelegate.colors.length) return true;
    for (var i = 0; i < colors.length; i++) {
      if (colors[i] != oldDelegate.colors[i]) return true;
    }
    return false;
  }
}
