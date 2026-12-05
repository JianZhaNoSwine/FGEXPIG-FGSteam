import 'package:flutter/services.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../theme/fg_ui.dart';

import '../activities/activity_store.dart';
import '../activities/map_store.dart';
import '../theme/grid.dart';
import '../theme/palette.dart';
import '../theme/scroll_behavior.dart';
import '../theme/spacing.dart';
import '../theme/typography.dart';
import '../theme/motion.dart';
import 'app_toast.dart';
import 'dock_detail_state.dart';
import 'dynamic_card.dart';
import 'fg_icons.dart';
import 'glass_button.dart';
import 'schedule_card.dart';
import 'trophy_card.dart';

/// 库存页左下角「开始游戏」组件：上方地图卡片（上圆角下直角） + 下方粉色胶囊按钮。
///
/// 未展开时地图卡片只有 1 格高，左对齐显示选中地图名、右对齐切换图标；点标题行
/// 向上展开为地图列表：选中行上方 1 间距、分割线所在 1 间距（居中一条分割线）、
/// 最后 1 项后 1 间距（共 3 间距 = 1.5 格）；列表项每项 1 格、无间距、不显示代码，
/// 选中项文字与右侧 √ 变粉。展开高度按地图数自适应，
/// 上限 10.5 格，超出部分内部滚动且滚轮走补间动画。点卡片外任意空白处收起。
/// 点「开始游戏」复制选中地图的分享码到剪贴板，并弹应用内渐变通知条。
///
/// 定位：与右侧名牌卡同一规则——左距内容带左边界 1 间距；下距底栏选中卡
/// 上边界 2 间距（由外层 AppShell 定位）。按钮宽 8.5 格，高 1.5 格。
class StartGameBar extends StatefulWidget {
  const StartGameBar({super.key, required this.activityId});

  /// 当前底栏选中的活动 id；地图列表按它过滤。
  final String activityId;

  static const double width = FgGrid.cell * 8.5;
  static const double stripWidth = FgGrid.cell * 7;
  static const double buttonHeight = FgGrid.cell * 1.5;
  static const double stripHeight = FgGrid.cell;
  static const double expandedMaxHeight = FgGrid.cell * 10.5;

  /// 收起态总高（地图条 1 格 + 按钮 1.5 格），供外层计算整列布局。
  static const double collapsedHeight = stripHeight + buttonHeight;
  static const double radius = 12;
  static const double buttonRadius = 24;

  /// 地图列表展开状态：与成就卡展开互斥，供 AppShell 同步把上方卡片挤出顶部。
  static final ValueNotifier<bool> expanded = ValueNotifier<bool>(false);
  static void toggleExpanded() {
    if (expanded.value) {
      expanded.value = false;
      return;
    }
    // 展开地图列表前先收起其余三者，保证同一时刻只有一个方向在挤压。
    if (TrophyCard.expanded.value) TrophyCard.expanded.value = false;
    if (ScheduleCard.expanded.value) ScheduleCard.expanded.value = false;
    DynamicCard.collapse();
    DockDetailState.close();
    expanded.value = true;
  }

  /// 展开高度：固定开销 = 选中上方 1 间距 + 标题行 1 格 + 分割线 1 间距 +
  /// 末项后 1 间距 = 3 间距(1.5 格) + 1 格标题 = 2.5 格，加上每项 1 格，
  /// 上限 10.5 格；超出部分由列表内部滚动承载。外层 AppShell 也用它计算
  /// 地图展开时上方卡片被挤出的距离。
  static double expandedHeightFor(int count) {
    final wanted = FgSpacing.gap * 3 + stripHeight + count * stripHeight;
    return wanted > expandedMaxHeight ? expandedMaxHeight : wanted;
  }

  @override
  State<StartGameBar> createState() => _StartGameBarState();
}

class _StartGameBarState extends State<StartGameBar> {
  final FgScrollController _scrollController = FgScrollController();

  /// 展开态提升到静态 notifier，AppShell 同步把上方卡片挤出顶部。
  bool get _expanded => StartGameBar.expanded.value;

  @override
  void initState() {
    super.initState();
    MapStore.revision.addListener(_onMapsChanged);
  }

  @override
  void didUpdateWidget(covariant StartGameBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.activityId == widget.activityId) return;
    _collapseIfLoadedWithoutPlayable();
  }

  @override
  void dispose() {
    MapStore.revision.removeListener(_onMapsChanged);
    _scrollController.dispose();
    super.dispose();
  }

  /// revision>0 才代表地图数据已落地：加载中保持原布局，
  /// 已加载且整张列表无可玩代码（无数据）才收起，有数据也不动。
  void _collapseIfLoadedWithoutPlayable() {
    if (!mounted || MapStore.revision.value <= 0) return;
    final hasPlayable = MapStore.mapsOf(widget.activityId)
        .any((map) => map.hasCode);
    if (!hasPlayable && StartGameBar.expanded.value) {
      StartGameBar.expanded.value = false;
    }
  }

  void _onMapsChanged() {
    if (!mounted) return;
    _collapseIfLoadedWithoutPlayable();
    setState(() {});
  }

  double _expandedHeight(int count) => StartGameBar.expandedHeightFor(count);

  Future<void> _startGame(GameMap? map) async {
    if (map == null) return;
    await Clipboard.setData(ClipboardData(text: map.code));
    AppToasts.show('地图代码已复制', map.code);
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: StartGameBar.expanded,
      builder: (context, _, __) => _buildBar(),
    );
  }

  Widget _buildBar() {
    final maps = MapStore.mapsOf(widget.activityId);
    final selected = MapStore.selectedOf(widget.activityId);
    final selectedIndex = MapStore.selectedIndexOf(widget.activityId);
    // 预告活动按钮始终写「开始游戏」；已推出但无内容写「尚未获取」。
    // 可点性只看当前选中的地图有没有分享码：因需重制被划入未推出的活动，
    // 若仍有可用地图码，同样可以开始游戏。
    final announced = ActivityStore.isAnnounced(widget.activityId);
    final buttonText = announced ? '开始游戏' : (maps.isEmpty ? '尚未获取' : '开始游戏');
    final canStart = selected != null;
    // 整张列表没有任何可游玩代码时，选择器（展开箭头）隐藏、按钮不可点；
    // 但仍有可玩地图的活动，列表里的无码地图照常显示（只是不可选）。
    final hasPlayable = maps.any((map) => map.hasCode);
    // 无码地图不可选中；标题行显示第一项（次要色），比「暂无地图」更贴近实际数据。
    final mapName =
        selected?.label ?? (maps.isNotEmpty ? maps.first.label : '暂无地图');

    return SizedBox(
      width: StartGameBar.width,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 上方：地图卡片，宽 7 格相对下方按钮居中；点卡片外任意空白处收起。
          // 整个列表没有可玩代码时不画圆角矩形，但仍用等高的透明占位把
          // 开始游戏按钮钉在左下角，避免它向上跳。
          hasPlayable
              ? TapRegion(
                  onTapOutside: (_) {
                    if (_expanded) StartGameBar.expanded.value = false;
                  },
                  child: Align(
                    alignment: Alignment.center,
                    child: AnimatedContainer(
                      duration: FgMotion.of(280),
                      curve: Curves.easeOutCubic,
                      width: StartGameBar.stripWidth,
                      height: _expanded
                          ? _expandedHeight(maps.length)
                          : StartGameBar.stripHeight,
                      child: AdaptiveGlass(
                        quality: GlassQuality.minimal,
                        settings: kSurfaceGlassSettings,
                        shape: const LiquidVerticalRoundedRectangle(
                          topRadius: StartGameBar.radius,
                          bottomRadius: 0,
                        ),
                        child: ClipRRect(
                          borderRadius: const BorderRadius.only(
                            topLeft: Radius.circular(StartGameBar.radius),
                            topRight: Radius.circular(StartGameBar.radius),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              // 选中（标题）行上方 1 间距，仅展开时出现。
                              if (_expanded)
                                const SizedBox(height: FgSpacing.gap),
                              // 标题行：左对齐选中地图名，右对齐切换图标。点它展开/收起。
                              SizedBox(
                                height: StartGameBar.stripHeight,
                                child: GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  // 整张列表没有可游玩代码时不显示选择器，不能展开。
                                  onTap: hasPlayable
                                      ? StartGameBar.toggleExpanded
                                      : null,
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: FgSpacing.gap,
                                    ),
                                    // 无可玩代码：居中显示现有条目/空态文案，不画展开箭头。
                                    child: !hasPlayable
                                        ? Center(
                                            child: Text(
                                              maps.isNotEmpty
                                                  ? mapName
                                                  : '暂无地图',
                                              style: FgText.regular(
                                                fontSize: FgType.small,
                                                color: Palette.muted,
                                              ),
                                            ),
                                          )
                                        : Row(
                                            children: [
                                              Expanded(
                                                child: Text(
                                                  mapName,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: FgText.regular(
                                                    fontSize: FgType.small,
                                                    color: selected == null
                                                        ? Palette.muted
                                                        : Palette.text,
                                                  ),
                                                ),
                                              ),
                                              const SizedBox(
                                                width: FgSpacing.gap / 2,
                                              ),
                                              _SwitchIcon(expanded: _expanded),
                                            ],
                                          ),
                                  ),
                                ),
                              ),
                              if (_expanded && hasPlayable) ...[
                                // 分割线所在的 1 间距，居中一条水平分割线。
                                SizedBox(
                                  height: FgSpacing.gap,
                                  child: Center(
                                    child: Container(
                                      height: 1,
                                      margin: const EdgeInsets.symmetric(
                                        horizontal: FgSpacing.gap,
                                      ),
                                      color: Palette.text.withValues(
                                        alpha: 0.22,
                                      ),
                                    ),
                                  ),
                                ),
                                // 地图列表：每项 1 格、无间距；最后 1 项后再留 1 间距。
                                Expanded(
                                  child: maps.isEmpty
                                      ? Center(
                                          child: Text(
                                            '暂无地图',
                                            style: FgText.regular(
                                              fontSize: FgType.small,
                                              color: Palette.muted,
                                            ),
                                          ),
                                        )
                                      : ListView.builder(
                                          controller: _scrollController,
                                          physics: const FgScrollPhysics(),
                                          padding: const EdgeInsets.only(
                                            bottom: FgSpacing.gap,
                                          ),
                                          itemCount: maps.length,
                                          itemExtent: StartGameBar.stripHeight,
                                          itemBuilder: (context, index) {
                                            final map = maps[index];
                                            final active =
                                                index == selectedIndex;
                                            return _MapItem(
                                              label: map.label,
                                              active: active,
                                              selectable: map.hasCode,
                                              onTap: map.hasCode
                                                  ? () {
                                                      MapStore.select(
                                                        widget.activityId,
                                                        index,
                                                      );
                                                      StartGameBar
                                                              .expanded
                                                              .value =
                                                          false;
                                                    }
                                                  : null,
                                            );
                                          },
                                        ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                )
              : const SizedBox(height: StartGameBar.stripHeight),
          // 下方：粉色圆角胶囊「开始游戏」按钮。
          SizedBox(
            height: StartGameBar.buttonHeight,
            child: FgPinkCapsuleFeedback(
              enabled: canStart,
              onPressed: () => _startGame(selected),
              builder: (hovered, _) => AdaptiveGlass(
                shape: const LiquidRoundedSuperellipse(
                  borderRadius: StartGameBar.buttonRadius,
                ),
                settings: kSurfaceGlassSettings,
                quality: GlassQuality.minimal,
                child: Container(
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(
                      StartGameBar.buttonRadius,
                    ),
                    color: !canStart
                        ? const Color(0x59595959)
                        : (hovered ? kPinkCapsuleHover : Palette.accent),
                  ),
                  child: Text(
                    buttonText,
                    style: FgText.regular(
                      fontSize: FgType.medium,
                      color: !canStart ? const Color(0xCCFFFFFF) : Colors.white,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SwitchIcon extends StatelessWidget {
  const _SwitchIcon({required this.expanded});

  final bool expanded;

  @override
  Widget build(BuildContext context) {
    return AnimatedRotation(
      turns: expanded ? 0.5 : 0,
      duration: FgMotion.of(280),
      curve: Curves.easeOutCubic,
      child: const FgChevronIcon(),
    );
  }
}

/// 单个地图选项：整行 1 格高、无间距、不显示代码；选中项文字与右侧 √ 变粉。
/// 无分享码的地图 [selectable]=false：文字用次要色、无 hover、不可点选。
class _MapItem extends StatefulWidget {
  const _MapItem({
    required this.label,
    required this.active,
    required this.selectable,
    required this.onTap,
  });

  final String label;
  final bool active;
  final bool selectable;
  final VoidCallback? onTap;

  @override
  State<_MapItem> createState() => _MapItemState();
}

class _MapItemState extends State<_MapItem> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final selectable = widget.selectable;
    return MouseRegion(
      cursor: selectable ? SystemMouseCursors.click : SystemMouseCursors.basic,
      onEnter: selectable ? (_) => setState(() => _hover = true) : null,
      onExit: selectable ? (_) => setState(() => _hover = false) : null,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: FgMotion.of(160),
          curve: Curves.easeOutCubic,
          color: selectable && _hover
              ? Palette.chatWhiteGlass
              : Colors.transparent,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: FgSpacing.gap),
            child: Row(
              children: [
                Expanded(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      widget.label,
                      maxLines: 1,
                      marquee: false,
                      style: FgText.regular(
                        fontSize: FgType.small,
                        color: !selectable
                            ? Palette.muted
                            : (widget.active ? Palette.accent : Palette.text),
                      ),
                    ),
                  ),
                ),
                if (widget.active)
                  SizedBox.square(
                    dimension: 16,
                    child: CustomPaint(
                      painter: _CheckPainter(color: Palette.accent),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CheckPainter extends CustomPainter {
  const _CheckPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 2.2
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;
    final path = Path()
      ..moveTo(size.width * 0.2, size.height * 0.52)
      ..lineTo(size.width * 0.44, size.height * 0.76)
      ..lineTo(size.width * 0.82, size.height * 0.24);
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _CheckPainter oldDelegate) =>
      oldDelegate.color != color;
}
