import 'dart:io';
import 'dart:ui' as ui;

import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../activities/activity_cache.dart';
import '../activities/activity_catalog.dart';
import '../activities/dynamic_store.dart';
import '../account/auth_store.dart';
import '../i18n/i18n.dart';
import '../theme/fade_edge.dart';
import '../theme/emoji_name.dart';
import '../theme/fg_ui.dart';
import '../theme/grid.dart';
import '../theme/palette.dart';
import '../theme/rolling_number.dart';
import '../theme/scroll_behavior.dart';
import '../theme/spacing.dart';
import '../theme/typography.dart';
import '../theme/motion.dart';
import 'dock_detail_state.dart';
import 'glass_button.dart' show kSurfaceGlassSettings, kWhiteGlassSettings;
import 'level_bar.dart';
import 'schedule_card.dart';
import 'start_game_bar.dart';
import 'trophy_card.dart';

/// 动态卡第一列列表专用控制器。收起态与展开态各建一个实例，切换时新实例的
/// position 从 0 开始，由控制器在内容布局就绪时从 provider 恢复目标进度。
///
/// 规则：收起态恒从 0 开始（收起=回顶部）；展开态继承收起态点击项所在进度，
/// 这样被点击项展开后仍在视口内。只有收起态滚动会写回共享进度供下次展开用，
/// 展开态内部滚动不写回。
class _DynamicListController extends FgScrollController {
  // 每次新建 position 时求值：收起态恒 0，展开态读当前记录的收起进度。
  // 控制器实例可能在列表卸载期间一直存活，故不能用构造时捕获的数值。
  _DynamicListController({required this.collapsed})
    : super(
        restoreOffsetProvider: () =>
            collapsed ? 0.0 : DynamicCard.listScrollOffset,
      ) {
    addListener(_onPositionChanged);
  }

  /// true = 收起态第一列列表；false = 展开态第一列列表。
  final bool collapsed;

  void _onPositionChanged() {
    if (!hasClients) return;
    // 布局恢复完成前不写回，避免新 position 挂载瞬间的 0 覆盖进度。
    if (!didRestoreOnLayout) return;
    // 只记收起态的进度供展开继承；展开态滚动不写，收起一律回顶部。
    if (collapsed) DynamicCard.listScrollOffset = position.pixels;
  }

  @override
  void dispose() {
    removeListener(_onPositionChanged);
    super.dispose();
  }
}

/// 库存页左侧动态卡：位于日程卡与开始游戏之间，宽 8.5 格，
/// 高度由外层按窗口高度计算传入（填充两者之间的剩余空间）。
///
/// 收起态：数据为当前活动全部动态，按发布时间从新到旧；每条 1.5 格，
/// 左侧 1.2 格圆角徽标显示帖子原始编号，右侧两行文本，与好友卡格式一致。
/// 鼠标划过整行高亮本行（同选地图样式）；点某行=展开并选中该动态。
/// 底部间距内叠一条提示胶囊，点击=展开并默认选中最新动态。
///
/// 展开态：宽度扩到距好友卡 1 间距、高度撑满内容区，上下卡片被挤出。
/// 列数随好友卡收起状态切换：好友卡展开=2列、收起=3列。
/// 第一列固定单位列 8.5 格（上搜索框胶囊 + 下动态列表），
/// 第二列自适应：2列时按 page 分页（0=正文内容页、1~x=对应页评论），
/// 3列时只显示正文、评论在独立第 3 列（按 page 定位）。
/// 列间 1 间距带分割线，最右固定 2 格宽分页指示器（2列含 0、3列仅 1~x）。
class DynamicCard extends StatefulWidget {
  const DynamicCard({
    super.key,
    required this.height,
    required this.expandedHeight,
    required this.contentWidth,
    required this.activityId,
  });

  static const double width = FgGrid.cell * 8.5;
  static const double radius = 12;

  /// 每条动态占 1.5 格高，项间无间距。
  static const double itemHeight = FgGrid.cell * 1.5;

  /// 左侧序号徽标 1.2 x 1.2 格圆角矩形，与好友卡头像同尺寸。
  static const double badgeSize = FgGrid.cell * 1.2;
  static const double badgeRadius = 8;

  /// 徽标与右侧文本之间的间距。
  static const double itemGap = FgSpacing.gap;

  /// 卡片四周内边距：1 个间距。
  static const double padding = FgSpacing.gap;

  /// 底部提示区高度：1 个间距（0.5 格）。
  static const double hintAreaHeight = FgSpacing.gap;
  static const double hintWidth = FgGrid.cell * 2;
  static const double hintHeight = FgGrid.cell * 0.1;

  /// 展开态第一列单位列宽：8.5 格。
  static const double unitColumnWidth = FgGrid.cell * 8.5;

  /// 展开态最右分页指示器列宽：2 格。
  static const double pagerWidth = FgGrid.cell * 2;

  /// 每页评论条数。
  static const int commentsPerPage = 20;

  /// 展开状态：外层 AppShell 与本卡片共同监听。
  static final ValueNotifier<bool> expanded = ValueNotifier<bool>(false);

  /// 当前选中的动态索引（列表按新到旧，最新为 0）。切活动时复位。
  static final ValueNotifier<int> selectedIndex = ValueNotifier<int>(0);

  /// 当前分页：2列时 0=正文内容页、1~x=第 x 页评论；3列时 1~x=评论页
  ///（3列正文常驻显示、无内容页按钮）。
  static final ValueNotifier<int> page = ValueNotifier<int>(0);

  /// 收起态第一列列表的滚动进度。收起态滚动时写回，展开时由展开态 controller
  /// 读取并恢复，使点击项展开后仍在视口内。收起时清零，回到顶部。
  static double listScrollOffset = 0;

  /// 收起动态卡：进度清零，收起态列表从顶部开始。
  static void collapse() {
    if (!expanded.value) return;
    listScrollOffset = 0;
    expanded.value = false;
  }

  static void toggleExpanded() {
    if (expanded.value) {
      collapse();
      return;
    }
    // 底部提示条展开：默认看最新，从顶部开始。
    listScrollOffset = 0;
    _openWith(0);
  }

  /// 展开并选中指定索引（点击帖子行时调用），滚动进度沿用共享值。
  static void expandAndSelect(int index) => _openWith(index);

  static void _openWith(int index) {
    // 展开动态卡前先收起其余三者，保证同一时刻只有一个方向在挤压。
    if (TrophyCard.expanded.value) TrophyCard.expanded.value = false;
    if (ScheduleCard.expanded.value) ScheduleCard.expanded.value = false;
    if (StartGameBar.expanded.value) StartGameBar.expanded.value = false;
    // 好友卡最大化与动态卡展开互斥；退出时按本地偏好还原展开/收起。
    FriendCard.restoreFromMaximized();
    DockDetailState.close();
    selectedIndex.value = index;
    page.value = 0;
    expanded.value = true;
  }

  /// 由窗口高度自适应得到的收起态高度（负数按 0 处理）。
  final double height;

  /// 展开态高度（撑满内容区）。
  final double expandedHeight;

  /// 内容区总宽（用于计算展开态宽度 = 内容宽 - 好友卡宽 - 3 间距）。
  final double contentWidth;
  final String activityId;

  @override
  State<DynamicCard> createState() => _DynamicCardState();
}

class _DynamicCardState extends State<DynamicCard> {
  final _DynamicListController _controller = _DynamicListController(
    collapsed: true,
  );
  final TextEditingController _search = TextEditingController();
  String _query = '';

  @override
  void initState() {
    super.initState();
    DynamicStore.items.addListener(_onItemsChanged);
    DynamicStore.load(widget.activityId);
  }

  /// 仅在确认当前活动没有动态时收起；加载中与有数据都保留原布局。
  void _onItemsChanged() {
    if (!mounted) return;
    if (DynamicStore.loadedActivityId == widget.activityId &&
        DynamicStore.items.value.isEmpty &&
        DynamicCard.expanded.value) {
      DynamicCard.collapse();
    }
  }

  @override
  void didUpdateWidget(covariant DynamicCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.activityId != widget.activityId) {
      DynamicStore.load(widget.activityId);
      // 展开态保持不变（布局是用户的选择），但换活动后列表要从顶部重新看：
      // 重置共享进度，并让当前已挂载的收起态列表立刻回到 0。
      DynamicCard.selectedIndex.value = 0;
      DynamicCard.page.value = 0;
      DynamicCard.listScrollOffset = 0;
      _controller.resetToOffset(0);
      _search.clear();
      _query = '';
    }
  }

  @override
  void dispose() {
    DynamicStore.items.removeListener(_onItemsChanged);
    _controller.dispose();
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: DynamicCard.expanded,
      builder: (context, expanded, _) {
        return ValueListenableBuilder<bool>(
          valueListenable: FriendCard.collapsed,
          builder: (context, friendCollapsed, _) {
            // 展开宽度 = 内容宽 - 好友卡宽 - 左右各 1 间距再留 1 间距。
            // 好友卡收起(2格)/展开(8.5格)时宽度平滑过渡，动态卡随之伸缩。
            final friendWidth = friendCollapsed
                ? FriendCard.collapsedWidth
                : FriendCard.width;
            final expandedWidth =
                widget.contentWidth - friendWidth - 3 * FgSpacing.gap;
            return AnimatedContainer(
              duration: FgMotion.of(280),
              curve: Curves.easeOutCubic,
              width: expanded ? expandedWidth : DynamicCard.width,
              height: expanded
                  ? widget.expandedHeight
                  : (widget.height < 0 ? 0.0 : widget.height),
              child: AdaptiveGlass(
                shape: LiquidRoundedRectangle(borderRadius: DynamicCard.radius),
                settings: kSurfaceGlassSettings,
                quality: GlassQuality.minimal,
                child: expanded
                    ? _ExpandedBody(
                        activityId: widget.activityId,
                        search: _search,
                        query: _query,
                        onQuery: (value) => setState(() => _query = value),
                      )
                    : Padding(
                        // 只留上下内边距：左右内边距移到每一行内部，
                        // 使 hover/选中高亮铺满整行宽度（与选地图一致、不被左右间距约束）。
                        padding: const EdgeInsets.symmetric(
                          vertical: DynamicCard.padding,
                        ),
                        child: ValueListenableBuilder<List<DynamicItem>>(
                          valueListenable: DynamicStore.items,
                          builder: (context, all, _) {
                            final items =
                                DynamicStore.loadedActivityId ==
                                    widget.activityId
                                ? all
                                : const <DynamicItem>[];
                            if (items.isEmpty) {
                              return Center(
                                child: Text(
                                  '暂无动态',
                                  style: FgText.regular(
                                    fontSize: FgType.small,
                                    color: Palette.muted,
                                  ),
                                ),
                              );
                            }
                            final boundaries = <double>[0];
                            for (var i = 0; i < items.length; i++) {
                              boundaries.add((i + 1) * DynamicCard.itemHeight);
                            }
                            return FgItemFadeScroll(
                              controller: _controller,
                              boundaries: boundaries,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  for (var i = 0; i < items.length; i++)
                                    _DynamicItemRow(
                                      item: items[i],
                                      onTap: () =>
                                          DynamicCard.expandAndSelect(i),
                                    ),
                                ],
                              ),
                            );
                          },
                        ),
                      ),
              ),
            );
          },
        );
      },
    );
  }
}

/// 动态卡底部指示条：整条底部间距为热区，点击展开并选中最新动态。
class DynamicHintCapsule extends StatefulWidget {
  const DynamicHintCapsule({super.key});

  @override
  State<DynamicHintCapsule> createState() => _DynamicHintCapsuleState();
}

class _DynamicHintCapsuleState extends State<DynamicHintCapsule> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: DynamicCard.toggleExpanded,
        child: Center(
          child: AnimatedContainer(
            duration: FgMotion.of(150),
            curve: Curves.easeOutCubic,
            width: DynamicCard.hintWidth,
            height: DynamicCard.hintHeight,
            decoration: BoxDecoration(
              color: _hovered ? Palette.accent : Palette.muted,
              borderRadius: BorderRadius.circular(DynamicCard.hintHeight / 2),
            ),
          ),
        ),
      ),
    );
  }
}

/// 单条动态：1.5 格高，鼠标划过/选中整行高亮本行（同选地图样式）。
class _DynamicItemRow extends StatefulWidget {
  const _DynamicItemRow({
    required this.item,
    required this.onTap,
    this.selected,
  });

  final DynamicItem item;
  final VoidCallback onTap;

  /// 展开态第一列传入：是否为当前选中项（有持久高亮背景）。
  final bool? selected;

  @override
  State<_DynamicItemRow> createState() => _DynamicItemRowState();
}

class _DynamicItemRowState extends State<_DynamicItemRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final selected = widget.selected ?? false;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: FgMotion.of(160),
          curve: Curves.easeOutCubic,
          // 与选地图一致：高亮色铺满整行宽度，不被左右间距约束；
          // 内容用内部左右内边距缩进（而非常规的外层 Padding）。
          color: selected || _hovered
              ? Palette.chatWhiteGlass
              : Colors.transparent,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: DynamicCard.padding,
            ),
            child: SizedBox(
              height: DynamicCard.itemHeight,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  SizedBox(
                    width: DynamicCard.badgeSize,
                    height: DynamicCard.badgeSize,
                    child: AdaptiveGlass(
                      isInteractive: true,
                      useOwnLayer: true,
                      clipBehavior: Clip.none,
                      quality: GlassQuality.minimal,
                      settings: kSurfaceGlassSettings,
                      shape: const LiquidRoundedSuperellipse(
                        borderRadius: DynamicCard.badgeRadius,
                      ),
                      child: Center(
                        child: FgRollingNumber(
                          text: '${widget.item.index}',
                          style: FgText.regular(
                            fontSize: FgType.medium,
                            height: 1.0,
                            color: Palette.text,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: DynamicCard.itemGap),
                  Expanded(
                    child: SizedBox(
                      height: FgGrid.cell * 0.9,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            widget.item.title,
                            maxLines: 1,
                            style: FgText.regular(
                              fontSize: FgType.small,
                              height: 1.0,
                              color: Palette.text,
                            ),
                          ),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              Expanded(
                                child: Text(
                                  widget.item.time,
                                  maxLines: 1,
                                  style: FgText.regular(
                                    fontSize: FgType.tiny,
                                    height: 1.0,
                                    color: Palette.muted,
                                  ),
                                ),
                              ),
                              const SizedBox(width: FgSpacing.gap),
                              FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerRight,
                                child: FgRollingNumber(
                                  text: I18n.tr(
                                    '${widget.item.commentCount}评论',
                                  ),
                                  style: FgText.regular(
                                    fontSize: FgType.tiny,
                                    height: 1.0,
                                    color: Palette.muted,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 展开态主体：横向列布局。好友卡展开=2列、收起=3列。
class _ExpandedBody extends StatelessWidget {
  const _ExpandedBody({
    required this.activityId,
    required this.search,
    required this.query,
    required this.onQuery,
  });

  final String activityId;
  final TextEditingController search;
  final String query;
  final ValueChanged<String> onQuery;

  @override
  Widget build(BuildContext context) {
    // 展开卡片只保留上下 1 间距；左右间距由各列自带（每列左右各 1 间距），
    // 相邻两列的间距合成 1 格，分割线（零宽 VerticalDivider）画在该 1 格中点，
    // 因此左右不再额外叠加整圈 padding。
    // 列宽：第1列固定 8.5 格（列表内容 7.5 格）、第2列自适应 x 格、分页列 2 格
    //（内容 1 格）。好友卡收起时第2、3列间多一个 8.5 格评论单位列。
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: DynamicCard.padding),
      child: ValueListenableBuilder<bool>(
        valueListenable: FriendCard.collapsed,
        builder: (context, friendCollapsed, _) {
          // 访客隐私裁剪：固定两列（列表 + 正文），不加载评论、不显示分页列。
          final guest = AuthStore.isGuest;
          final threeColumns = !guest && friendCollapsed;
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // ① 第一列：8.5 格单位列。行内左右各 1 间距缩进内容至 7.5 格，
              //    但 hover/选中高亮铺满整列（从卡片最左到分割线）。
              SizedBox(
                width: DynamicCard.unitColumnWidth,
                child: _ListColumn(
                  activityId: activityId,
                  search: search,
                  query: query,
                  onQuery: onQuery,
                ),
              ),
              const _ColumnDivider(),
              // ② 第二列：左右各 1 间距。
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: FgSpacing.gap,
                  ),
                  // 2列：按 page 分页——0=正文、1~x=对应页评论（每页20条）；
                  // 3列：本列只显示正文（评论在独立第3列、按 page 定位）。
                  child: threeColumns || guest
                      ? const _ContentPane()
                      : _PagedContentPane(activityId: activityId),
                ),
              ),
              // ③ 3列时：独立 8.5 格单位列显示所有评论。
              if (threeColumns) ...[
                const _ColumnDivider(),
                SizedBox(
                  width: DynamicCard.unitColumnWidth,
                  child: const Padding(
                    padding: EdgeInsets.symmetric(horizontal: FgSpacing.gap),
                    child: _CommentPane(),
                  ),
                ),
              ],
              // ④ 最右 2 格分页列：访客无评论可读，整列连同分割线一并移除。
              if (!guest) ...[
                const _ColumnDivider(),
                SizedBox(
                  width: DynamicCard.pagerWidth,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: FgSpacing.gap,
                    ),
                    child: _Pager(showContentPage: !threeColumns),
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}

/// 列间竖直分割线：零宽，线画在中央。
/// 相邻两列各有左右 1 间距 padding，合成 1 格间距，本线正落在该 1 格中点
///（即两列边界处），不额外占据宽度、避免间距重复叠加。
class _ColumnDivider extends StatelessWidget {
  const _ColumnDivider();

  @override
  Widget build(BuildContext context) {
    return const VerticalDivider(
      width: 0,
      thickness: 1,
      color: Color(0x38FFFFFF),
    );
  }
}

/// 行间水平分割线：本身占 1 个间距高，线画在中央，左右各留间距。
class _RowDivider extends StatelessWidget {
  const _RowDivider();

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: FgSpacing.gap,
      child: Divider(
        height: FgSpacing.gap,
        thickness: 1,
        indent: FgSpacing.gap,
        endIndent: FgSpacing.gap,
        color: const Color(0x38FFFFFF),
      ),
    );
  }
}

/// 第一列：上搜索框胶囊 + 下动态列表（选中项高亮）。
class _ListColumn extends StatefulWidget {
  const _ListColumn({
    required this.activityId,
    required this.search,
    required this.query,
    required this.onQuery,
  });

  final String activityId;
  final TextEditingController search;
  final String query;
  final ValueChanged<String> onQuery;

  @override
  State<_ListColumn> createState() => _ListColumnState();
}

class _ListColumnState extends State<_ListColumn> {
  final _DynamicListController _controller = _DynamicListController(
    collapsed: false,
  );

  @override
  void didUpdateWidget(covariant _ListColumn oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 换活动：展开态列表也要从顶部重新看，进度共享值由收起态父级已清零，
    // 这里把当前挂载的列表同步跳回 0。
    if (oldWidget.activityId != widget.activityId) {
      DynamicCard.listScrollOffset = 0;
      _controller.resetToOffset(0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 搜索框区域高 1.5 格；实际胶囊与好友卡头像同高（badgeSize=1.2 格），
        // 区域内垂直居中。左右各缩进 1 间距，与下方列表内容同宽（7.5 格）。
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: FgSpacing.gap),
          child: SizedBox(
            height: FgGrid.cell * 1.5,
            child: Center(
              child: SizedBox(
                height: DynamicCard.badgeSize,
                child: AdaptiveGlass(
                  isInteractive: true,
                  useOwnLayer: true,
                  quality: GlassQuality.minimal,
                  settings: kWhiteGlassSettings,
                  shape: const LiquidRoundedSuperellipse(
                    borderRadius: DynamicCard.badgeSize / 2,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Center(
                      child: TextField(
                        controller: widget.search,
                        onChanged: widget.onQuery,
                        cursorColor: Palette.accent,
                        style: FgText.regular(
                          fontSize: FgType.small,
                          color: Palette.text,
                        ),
                        decoration: InputDecoration(
                          isCollapsed: true,
                          border: InputBorder.none,
                          hintText: I18n.tr('搜索动态...'),
                          hintStyle: FgText.regular(
                            fontSize: FgType.small,
                            color: const Color(0x73FFFFFF),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        // 搜索框下的间距带一条分割线（此前只有空距、缺分割线）。
        const _RowDivider(),
        Expanded(
          child: ValueListenableBuilder<List<DynamicItem>>(
            valueListenable: DynamicStore.items,
            builder: (context, all, _) {
              final source = DynamicStore.loadedActivityId == widget.activityId
                  ? all
                  : const <DynamicItem>[];
              final q = widget.query.trim().toLowerCase();
              final items = q.isEmpty
                  ? source
                  : source
                        .where((e) => e.title.toLowerCase().contains(q))
                        .toList();
              if (items.isEmpty) {
                return Center(
                  child: Text(
                    '暂无动态',
                    style: FgText.regular(
                      fontSize: FgType.small,
                      color: Palette.muted,
                    ),
                  ),
                );
              }
              final boundaries = <double>[0];
              for (var i = 0; i < items.length; i++) {
                boundaries.add((i + 1) * DynamicCard.itemHeight);
              }
              return ValueListenableBuilder<int>(
                valueListenable: DynamicCard.selectedIndex,
                builder: (context, selected, _) {
                  return FgItemFadeScroll(
                    controller: _controller,
                    boundaries: boundaries,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (var i = 0; i < items.length; i++)
                          _DynamicItemRow(
                            item: items[i],
                            selected: i == selected,
                            onTap: () => DynamicCard.expandAndSelect(i),
                          ),
                      ],
                    ),
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }
}

/// 内容区统一的滚动定位动画时长/曲线（切页、返回顶部、切帖共用）。
const Duration _kScrollDuration = Duration(milliseconds: 380);
const Curve _kScrollCurve = Curves.easeOutCubic;

/// 正文块：第一行为中字号标题（垂直居中左对齐），
/// 之后是 0.66 格一行的正文（每 2 格放 3 行字），使用主要色。
class _ArticleBlock extends StatelessWidget {
  const _ArticleBlock({required this.item});

  final DynamicItem item;

  /// 标题行高，文本在其中垂直居中。
  static const double titleHeight = FgGrid.cell;

  /// 正文行高：0.6 格 = 1 行；换算为 small 字号的 height 倍数。
  static const double bodyHeight = (FgGrid.cell * 0.6) / FgType.small;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          height: titleHeight,
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(
              item.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: FgText.regular(
                fontSize: FgType.medium,
                color: Palette.text,
                height: 1.0,
              ),
            ),
          ),
        ),
        const SizedBox(height: FgSpacing.gap),
        // 正文同样过 _bodySpans：行内 emoji 用 0.6×0.6 格占位区，
        // 与评论文本口径完全一致。
        RichText(
          strutStyle: StrutStyle(
            fontFamily: 'Sarasa',
            fontFamilyFallback: FgText.fallback,
            fontSize: FgType.small,
            height: bodyHeight,
            forceStrutHeight: true,
          ),
          text: TextSpan(
            children: _bodySpans(
              item.content.isEmpty ? '（暂无正文）' : item.content,
              FgText.regular(
                fontSize: FgType.small,
                color: Palette.text,
                height: bodyHeight,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// 评论页顶部标题：1 行中字号「评论」，左对齐，下方 1 间距。
class _CommentsTitle extends StatelessWidget {
  const _CommentsTitle();

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          height: FgGrid.cell,
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(
              '评论',
              style: FgText.regular(
                fontSize: FgType.medium,
                color: Palette.text,
                height: 1.0,
              ),
            ),
          ),
        ),
        const SizedBox(height: FgSpacing.gap),
      ],
    );
  }
}

/// 2列布局分页内容区：page=0 只显示正文（内容页），page=1~x 显示对应页
/// 评论（每页 20 条）。每次切页/切帖内容整体替换后，统一动画平滑回顶。
class _PagedContentPane extends StatefulWidget {
  const _PagedContentPane({required this.activityId});

  final String activityId;

  @override
  State<_PagedContentPane> createState() => _PagedContentPaneState();
}

class _PagedContentPaneState extends State<_PagedContentPane> {
  final FgScrollController _controller = FgScrollController();

  @override
  void initState() {
    super.initState();
    _maybeLoad();
    DynamicCard.page.addListener(_onPage);
    DynamicCard.selectedIndex.addListener(_onSelected);
    DynamicStore.comments.addListener(_onData);
  }

  @override
  void didUpdateWidget(covariant _PagedContentPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    _maybeLoad();
  }

  @override
  void dispose() {
    DynamicCard.page.removeListener(_onPage);
    DynamicCard.selectedIndex.removeListener(_onSelected);
    DynamicStore.comments.removeListener(_onData);
    _controller.dispose();
    super.dispose();
  }

  void _maybeLoad() {
    final items = DynamicStore.items.value;
    final index = DynamicCard.selectedIndex.value;
    if (index < items.length) DynamicStore.loadComments(items[index].postId);
  }

  void _onSelected() {
    _maybeLoad();
    _scrollToTop();
  }

  /// 切页（含评论异步加载回来）都平滑回顶。
  void _onPage() => _scrollToTop();
  void _onData() => _scrollToTop();

  void _scrollToTop() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_controller.hasClients) return;
      _controller.animateTo(
        0.0,
        duration: _kScrollDuration,
        curve: _kScrollCurve,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<List<DynamicItem>>(
      valueListenable: DynamicStore.items,
      builder: (context, items, _) {
        return ValueListenableBuilder<int>(
          valueListenable: DynamicCard.selectedIndex,
          builder: (context, selected, _) {
            return ValueListenableBuilder<int>(
              valueListenable: DynamicCard.page,
              builder: (context, page, _) {
                return ValueListenableBuilder<List<CommentItem>>(
                  valueListenable: DynamicStore.comments,
                  builder: (context, comments, _) {
                    if (items.isEmpty || selected >= items.length) {
                      return const SizedBox.shrink();
                    }
                    final item = items[selected];
                    final Widget body;
                    if (page <= 0) {
                      // 内容页：正文 + 底部 1 间距。
                      body = Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _ArticleBlock(item: item),
                          const SizedBox(height: FgSpacing.gap),
                        ],
                      );
                    } else {
                      // 评论页：顶部「评论」标题 + 第 page 页 20 条评论。
                      // 底部留白由最后一条 _CommentRow 自带的 1 间距提供，
                      // 这里不再追加 SizedBox，否则会叠成 1 格。
                      final start = (page - 1) * DynamicCard.commentsPerPage;
                      final end = (start + DynamicCard.commentsPerPage).clamp(
                        0,
                        comments.length,
                      );
                      final pageComments = start >= comments.length
                          ? const <CommentItem>[]
                          : comments.sublist(start, end);
                      if (pageComments.isEmpty) {
                        // 空态：不进入滚动容器，直接占满整列高度，
                        //「暂无评论」在标题以下的剩余区域内水平 + 垂直居中。
                        return Column(
                          key: ValueKey<int>(page),
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            const _CommentsTitle(),
                            Expanded(
                              child: Center(
                                child: Text(
                                  '暂无评论',
                                  style: FgText.regular(
                                    fontSize: FgType.small,
                                    color: Palette.muted,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        );
                      }
                      body = Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const _CommentsTitle(),
                          for (final c in pageComments) _CommentRow(comment: c),
                        ],
                      );
                    }
                    // 按页码重建滚动区：切页时虚化状态一并复位，
                    // 不把上一页的「顶部虚化」带进新页开头。
                    return FgScrollFade(
                      key: ValueKey<int>(page),
                      controller: _controller,
                      builder: (controller) => SingleChildScrollView(
                        controller: controller,
                        physics: const FgScrollPhysics(),
                        child: body,
                      ),
                    );
                  },
                );
              },
            );
          },
        );
      },
    );
  }
}

/// 3列布局正文列：仅显示当前选中动态的标题 + 正文，独立滚动。
/// 切帖 / 回到内容页（page=0）时用统一动画平滑回顶。
class _ContentPane extends StatefulWidget {
  const _ContentPane();

  @override
  State<_ContentPane> createState() => _ContentPaneState();
}

class _ContentPaneState extends State<_ContentPane> {
  final FgScrollController _controller = FgScrollController();

  @override
  void initState() {
    super.initState();
    DynamicCard.page.addListener(_onPage);
    DynamicCard.selectedIndex.addListener(_onSelected);
  }

  @override
  void dispose() {
    DynamicCard.page.removeListener(_onPage);
    DynamicCard.selectedIndex.removeListener(_onSelected);
    _controller.dispose();
    super.dispose();
  }

  /// 上箭头（page=0）回顶；切到评论页时本列不动。
  void _onPage() {
    if (DynamicCard.page.value <= 0) _scrollToTop();
  }

  /// 切换动态后正文更换，回顶。
  void _onSelected() => _scrollToTop();

  void _scrollToTop() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_controller.hasClients) return;
      _controller.animateTo(
        0.0,
        duration: _kScrollDuration,
        curve: _kScrollCurve,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<List<DynamicItem>>(
      valueListenable: DynamicStore.items,
      builder: (context, items, _) {
        return ValueListenableBuilder<int>(
          valueListenable: DynamicCard.selectedIndex,
          builder: (context, selected, _) {
            if (items.isEmpty || selected >= items.length) {
              return const SizedBox.shrink();
            }
            // 切帖即重建滚动区，虚化状态随内容一起复位。
            return FgScrollFade(
              key: ValueKey<int>(selected),
              controller: _controller,
              builder: (controller) => SingleChildScrollView(
                controller: controller,
                physics: const FgScrollPhysics(),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _ArticleBlock(item: items[selected]),
                    const SizedBox(height: FgSpacing.gap),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }
}

/// 评论列（3列布局）：按 page 显示当前页评论（每页 20 条），
/// 顶部「评论」标题 + 底部 1 间距。行高不固定（正文多行/表情包），
/// 故按页切片整体替换、切页平滑回顶，不用固定行高的滚动定位。
class _CommentPane extends StatefulWidget {
  const _CommentPane();

  @override
  State<_CommentPane> createState() => _CommentPaneState();
}

class _CommentPaneState extends State<_CommentPane> {
  final FgScrollController _controller = FgScrollController();

  @override
  void initState() {
    super.initState();
    _maybeLoad();
    DynamicCard.page.addListener(_onPage);
    DynamicCard.selectedIndex.addListener(_onSelected);
    DynamicStore.comments.addListener(_onData);
  }

  @override
  void didUpdateWidget(covariant _CommentPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    _maybeLoad();
  }

  @override
  void dispose() {
    DynamicCard.page.removeListener(_onPage);
    DynamicCard.selectedIndex.removeListener(_onSelected);
    DynamicStore.comments.removeListener(_onData);
    _controller.dispose();
    super.dispose();
  }

  void _maybeLoad() {
    final items = DynamicStore.items.value;
    final index = DynamicCard.selectedIndex.value;
    if (index < items.length) DynamicStore.loadComments(items[index].postId);
  }

  void _onSelected() {
    _maybeLoad();
    _scrollToTop();
  }

  void _onPage() => _scrollToTop();

  /// 评论异步加载回来后重新对齐回顶。
  void _onData() => _scrollToTop();

  void _scrollToTop() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_controller.hasClients) return;
      _controller.animateTo(
        0.0,
        duration: _kScrollDuration,
        curve: _kScrollCurve,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: DynamicCard.page,
      builder: (context, page, _) {
        return ValueListenableBuilder<List<CommentItem>>(
          valueListenable: DynamicStore.comments,
          builder: (context, comments, _) {
            final effPage = page < 1 ? 1 : page;
            final start = (effPage - 1) * DynamicCard.commentsPerPage;
            final end = (start + DynamicCard.commentsPerPage).clamp(
              0,
              comments.length,
            );
            final pageComments = start >= comments.length
                ? const <CommentItem>[]
                : comments.sublist(start, end);
            if (pageComments.isEmpty) {
              // 空态：占满第 3 列整列高度，「暂无评论」在标题以下的剩余
              // 区域内水平 + 垂直完全居中（不进入滚动容器）。
              return Column(
                key: ValueKey<int>(effPage),
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const _CommentsTitle(),
                  Expanded(
                    child: Center(
                      child: Text(
                        '暂无评论',
                        style: FgText.regular(
                          fontSize: FgType.small,
                          color: Palette.muted,
                        ),
                      ),
                    ),
                  ),
                ],
              );
            }
            // 按页码重建滚动区，避免把上一页的虚化状态带到新页开头。
            return FgScrollFade(
              key: ValueKey<int>(effPage),
              controller: _controller,
              builder: (controller) => SingleChildScrollView(
                controller: controller,
                physics: const FgScrollPhysics(),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const _CommentsTitle(),
                    for (final c in pageComments) _CommentRow(comment: c),
                    // 底部留白由最后一条 _CommentRow 自带的 1 间距提供，
                    // 不再追加 SizedBox（否则会叠成 1 格）。
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }
}

/// 文本统一行高：0.6 格 = 1 行（动态正文 / 评论正文 / 评论人名字都用）。
const double _bodyLineHeight = FgGrid.cell * 0.6;

/// 行内 emoji：以固定 0.6×0.6 格占位区域插入文本流，区域内部 0.5×0.5 格
/// emoji 居中——占位区高度与行高严格一致，不依赖任何字体基线度量，
/// 因此必然与文字逐行对齐。占位区给了明确宽高，SkParagraph 不会像
/// 无宽度的 child 那样把它当成可断行的独立 inline box（那会导致一行一个）。
final RegExp _inlineEmoji = RegExp(
  r'[\u{1F000}-\u{1FAFF}\u{2600}-\u{27BF}\u{2B00}-\u{2BFF}\u{FE0F}]',
  unicode: true,
);

/// 正文/评论正文的可见文本（含 emoji 占位区域）。
List<InlineSpan> _bodySpans(String text, TextStyle style) {
  final spans = <InlineSpan>[];
  var cursor = 0;
  for (final match in _inlineEmoji.allMatches(text)) {
    if (match.start > cursor) {
      spans.add(
        TextSpan(
          text: FgText.spaced(text.substring(cursor, match.start)),
          style: style,
        ),
      );
    }
    spans.add(
      WidgetSpan(
        alignment: PlaceholderAlignment.middle,
        child: SizedBox(
          // emoji 格子固定 0.5×0.5 格，无缝插入文本（无额外间距）；
          // 格子给了明确宽高，SkParagraph 不会把它当成可断行的 inline box。
          // _EmojiGlyph 内部把字形等比放到格子内最大化并完全居中，
          // middle 对齐让格子与整行文本垂直居中。
          width: FgGrid.cell * 0.5,
          height: FgGrid.cell * 0.5,
          child: _EmojiGlyph(emoji: text.substring(match.start, match.end)),
        ),
      ),
    );
    cursor = match.end;
  }
  if (cursor < text.length) {
    spans.add(
      TextSpan(text: FgText.spaced(text.substring(cursor)), style: style),
    );
  }
  return spans;
}

/// 供其它页面复用：与动态卡正文/评论完全相同的 emoji 行内适配。
/// 直接走 [_bodySpans]，保持 0.5×0.5 格字形占位与行高对齐口径一致。
List<InlineSpan> bodyEmojiSpans(String text, TextStyle style) =>
    _bodySpans(text, style);

/// 聊天消息气泡 emoji 处理：
/// - 优先把输入框写入的 [中文名] 标记还原成 emoji（码点兜底同样支持）；
/// - 再走动态评论同款处理：emoji 预渲染裁字形后按 0.5×0.5 格 placehold、middle 插入；
/// - 裸 emoji（历史消息）也照常识别，保证兼容。
List<InlineSpan> chatEmojiSpans(String text, TextStyle style) {
  // [名称] → emoji 字符；未识别的标记原样保留为普通文本。
  final restored = text.replaceAllMapped(
    kEmojiToken,
    (m) => tokenToEmoji(m.group(1)!) ?? m.group(0)!,
  );
  return _bodySpans(restored, style);
}

/// 行内 emoji 字形：把 emoji 预渲染成图片并按 alpha 裁掉行盒/透明空白，
/// 只保留字形本身，再用 BoxFit.contain 在 0.6×0.6 格占位区内最大化。
///
/// 为什么不直接排 Text：直接排版时字形和行盒（含 ascent/descent 空白）
/// 一起缩放，字形在盒内本身偏上，导致"看着偏上/偏大"且无法靠居中修正。
/// 裁到字形包围盒后，contain 即真正的"区域内最大化 + 居中"，且完全不
/// 依赖字体基线度量，与文字逐行对齐是几何保证。
class _EmojiGlyph extends StatefulWidget {
  const _EmojiGlyph({required this.emoji});

  final String emoji;

  @override
  State<_EmojiGlyph> createState() => _EmojiGlyphState();
}

class _EmojiGlyphState extends State<_EmojiGlyph> {
  /// 按 emoji 字符缓存裁剪后的字形图（每个字符只渲染一次）。
  static final Map<String, ui.Image?> _cache = {};

  ui.Image? _image;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant _EmojiGlyph oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.emoji != widget.emoji) {
      _image = null;
      _load();
    }
  }

  void _load() {
    final generation = ++_generation;
    final emoji = widget.emoji;
    if (_cache.containsKey(emoji)) {
      _image = _cache[emoji];
      return;
    }
    _render(emoji)
        .then((image) {
          if (!mounted || generation != _generation) {
            image?.dispose();
            return;
          }
          _cache[emoji] = image;
          setState(() => _image = image);
        })
        .catchError((_) {});
  }

  /// 以 64px 渲染，再裁到非透明包围盒，得到只有字形本身的紧凑图片。
  static Future<ui.Image?> _render(String emoji) async {
    const fontSize = 64.0;
    final painter = TextPainter(
      text: TextSpan(
        text: emoji,
        style: const TextStyle(
          fontFamilyFallback: FgText.fallback,
          fontSize: fontSize,
          height: 1.0,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final textW = painter.width.ceil();
    final textH = painter.height.ceil();
    if (textW <= 0 || textH <= 0) {
      painter.dispose();
      return null;
    }
    // 关键：emoji 字形会超出 TextPainter 的行盒（上下/左右都可能溢出），
    // 直接按 textW×textH 出图会把字形切掉（表现为"只剩一半"）。
    // 四周各留一个字号大小的边距再绘制，之后靠 alpha 包围盒裁回来。
    final pad = fontSize.ceil();
    final width = textW + pad * 2;
    final height = textH + pad * 2;
    final recorder = ui.PictureRecorder();
    painter.paint(ui.Canvas(recorder), Offset(pad.toDouble(), pad.toDouble()));
    painter.dispose();
    final picture = recorder.endRecording();
    final raw = await picture.toImage(width, height);
    picture.dispose();
    final data = await raw.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (data == null) {
      raw.dispose();
      return null;
    }
    final bytes = data.buffer.asUint8List(
      data.offsetInBytes,
      data.lengthInBytes,
    );
    var minX = width, minY = height, maxX = -1, maxY = -1;
    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        if (bytes[(y * width + x) * 4 + 3] > 8) {
          if (x < minX) minX = x;
          if (x > maxX) maxX = x;
          if (y < minY) minY = y;
          if (y > maxY) maxY = y;
        }
      }
    }
    if (maxX < 0) {
      raw.dispose();
      return null;
    }
    final cropW = maxX - minX + 1;
    final cropH = maxY - minY + 1;
    final cropRecorder = ui.PictureRecorder();
    ui.Canvas(cropRecorder).drawImageRect(
      raw,
      ui.Rect.fromLTWH(
        minX.toDouble(),
        minY.toDouble(),
        cropW.toDouble(),
        cropH.toDouble(),
      ),
      ui.Rect.fromLTWH(0, 0, cropW.toDouble(), cropH.toDouble()),
      ui.Paint(),
    );
    final cropPicture = cropRecorder.endRecording();
    final cropped = await cropPicture.toImage(cropW, cropH);
    cropPicture.dispose();
    raw.dispose();
    return cropped;
  }

  @override
  Widget build(BuildContext context) {
    final image = _image;
    if (image == null) {
      // 渲染中：占位区尺寸由父 SizedBox 固定，不影响布局。
      return const SizedBox.expand();
    }
    // contain：字形等比放大到 0.6×0.6 格内最大化，不超出、不拉伸。
    return RawImage(image: image, fit: BoxFit.contain);
  }
}

/// 单条评论（横向三列，不显示日期）：
/// 第 1 列 1.5x1.5 格内居中 1.2x1.2 圆形头像；第 2 列 1 间距；
/// 第 3 列内容区：首行左对齐、垂直居中的次要色小文本名字，
/// 下方多行 0.66 格行高的正文（含「回复xx：」次要色前缀）。
/// \ 开头的评论在名字行下方左对齐渲染表情包，自适应高度。
class _CommentRow extends StatelessWidget {
  const _CommentRow({required this.comment});

  final CommentItem comment;

  bool get _isSticker =>
      comment.content.startsWith('\\') && comment.content.length > 1;

  String get _stickerName => comment.content.substring(1).trim();

  @override
  Widget build(BuildContext context) {
    final author = comment.author;
    return Padding(
      // 评论之间隔 1 间距（不是 0.6 格）。
      padding: const EdgeInsets.only(bottom: FgSpacing.gap),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ① 1.5x1.5 格，内部 1.2x1.2 圆形头像居中。
          SizedBox(
            width: FgGrid.cell * 1.5,
            height: FgGrid.cell * 1.5,
            child: Center(
              child: SizedBox(
                width: FgGrid.cell * 1.2,
                height: FgGrid.cell * 1.2,
                child: _CommentAvatar(name: author),
              ),
            ),
          ),
          // ② 第 2 列：1 间距。
          const SizedBox(width: FgSpacing.gap),
          // ③ 评论内容区：表情包与文本都先显示名字行。
          Expanded(
            child: ConstrainedBox(
              // 文本评论至少与头像同高，多行正文可继续向下撑开。
              constraints: BoxConstraints(
                minHeight: _isSticker ? 0 : FgGrid.cell * 1.5,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisAlignment: _isSticker
                    ? MainAxisAlignment.start
                    : MainAxisAlignment.center,
                children: [
                  // 名字：0.6 格高 1 行，水平左、垂直居中、小字号、次要色。
                  SizedBox(
                    height: _bodyLineHeight,
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        author,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: FgText.regular(
                          fontSize: FgType.small,
                          color: Palette.muted,
                          height: 1.0,
                        ),
                      ),
                    ),
                  ),
                  if (_isSticker)
                    _Sticker(name: _stickerName, replyTo: comment.replyTo)
                  else
                    // 正文：多行文本，每行 0.66 格高，自动换行不省略。
                    RichText(
                      // 正文（Sarasa）与 emoji 回退字体度量不同，固定 strut
                      // 让两种字体共用同一基线与行盒，emoji 不再上下错位。
                      strutStyle: StrutStyle(
                        fontFamily: 'Sarasa',
                        fontFamilyFallback: FgText.fallback,
                        fontSize: FgType.small,
                        height: _bodyLineHeight / FgType.small,
                        forceStrutHeight: true,
                      ),
                      text: TextSpan(
                        children: [
                          if (comment.replyTo != null &&
                              comment.replyTo!.isNotEmpty)
                            ..._bodySpans(
                              I18n.tr('回复${comment.replyTo}：'),
                              FgText.regular(
                                fontSize: FgType.small,
                                color: Palette.muted,
                                // 0.66 格行高换算为 small 字号的 height 倍数。
                                height: _bodyLineHeight / FgType.small,
                              ),
                            ),
                          ..._bodySpans(
                            comment.content,
                            FgText.regular(
                              fontSize: FgType.small,
                              color: Palette.text,
                              height: _bodyLineHeight / FgType.small,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 评论头像：按昵称从官网 profile 读取 webp（走本地缓存），失败时回退首字。
class _CommentAvatar extends StatelessWidget {
  const _CommentAvatar({required this.name});

  final String name;

  @override
  Widget build(BuildContext context) {
    final fallback = Container(
      color: Palette.accent,
      alignment: Alignment.center,
      child: Text(
        name.trim().isEmpty ? '?' : name.trim().substring(0, 1),
        style: FgText.regular(
          fontSize: FgType.medium,
          color: Palette.text,
          height: 1.0,
        ),
      ),
    );
    final file = ActivityCache.existing(ActivityCatalog.avatar(name));
    // 外层已限定 1.2x1.2 格正方形，椭圆裁剪即为正圆。
    return ClipOval(
      child: file == null
          ? fallback
          : Image.file(
              file,
              fit: BoxFit.cover,
              gaplessPlayback: true,
              errorBuilder: (context, error, stack) => fallback,
            ),
    );
  }
}

/// 表情包：按旧客户端游戏模式处理——扫描所有帧的非透明像素包围盒
///（alpha>8，取跨帧并集），透明边不占空间。按裁剪后的内容宽高比显示：
/// 横图（宽>=高）宽 3 格、高按比例自适应、顶对齐；
/// 竖图（高>宽）高 3 格、宽按比例自适应、左对齐。
/// 动图各帧共用同一裁剪框与尺寸，播放时只换纹理，不抖动、不裁帧。
/// 回复表情包时「回复xx：」单独一行，表情包在下一行。
class _Sticker extends StatefulWidget {
  const _Sticker({required this.name, required this.replyTo});

  final String name;
  final String? replyTo;

  @override
  State<_Sticker> createState() => _StickerState();
}

class _StickerState extends State<_Sticker> {
  /// 表情包本地缓存文件：`%APPDATA%\FGSteam\emoji\{名称}.webp`
  ///（官网同步的完整缓存，与 ActivityCatalog.sticker 的 emoji/ 路径对应）。
  /// 之前只查 %TEMP%\fgsteam_media，导致 678 个本地表情全被绕过走网络，
  /// 跨帧测量始终拿不到文件、退回首帧，帧内容被裁。
  static File? _localFile(String name) {
    final root = Platform.environment['APPDATA'];
    if (root == null || root.isEmpty) return null;
    final file = File('$root\\FGSteam\\emoji\\$name.webp');
    try {
      if (file.existsSync() && file.lengthSync() > 0) return file;
    } catch (_) {}
    return null;
  }

  /// 本地图片按名字缓存跨帧裁剪框 + 画布尺寸，同名表情同步复用。
  static final Map<String, ({Rect bounds, Size canvas})> _decoded = {};

  ui.Image? _image;
  Rect? _bounds;
  Size? _canvas;
  ImageStream? _stream;
  ImageStreamListener? _listener;
  bool _failed = false;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant _Sticker oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.name != widget.name) {
      _detach();
      _image = null;
      _bounds = null;
      _canvas = null;
      _failed = false;
      _load();
    }
  }

  /// 单帧非透明像素包围盒（对齐旧客户端 alpha_bbox：alpha>8）。
  static Future<Rect?> _frameBounds(ui.Image image) async {
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (data == null) return null;
    final bytes = data.buffer.asUint8List(
      data.offsetInBytes,
      data.lengthInBytes,
    );
    var minX = image.width, minY = image.height, maxX = -1, maxY = -1;
    for (var y = 0; y < image.height; y++) {
      for (var x = 0; x < image.width; x++) {
        if (bytes[(y * image.width + x) * 4 + 3] > 8) {
          if (x < minX) minX = x;
          if (x > maxX) maxX = x;
          if (y < minY) minY = y;
          if (y > maxY) maxY = y;
        }
      }
    }
    if (maxX < 0) return null;
    return Rect.fromLTRB(
      minX.toDouble(),
      minY.toDouble(),
      (maxX + 1).toDouble(),
      (maxY + 1).toDouble(),
    );
  }

  /// 同一表情只测量一次（多条评论引用同一表情时共享，避免重复解码）。
  static final Map<String, Future<({Rect bounds, Size canvas})?>> _pending = {};

  /// 本地文件就绪后跨所有帧扫描：只测首帧会裁掉动图后续帧。
  static Future<({Rect bounds, Size canvas})?> _measure(String name) {
    final pending = _pending[name];
    if (pending != null) return pending;
    final future = _scan(name);
    _pending[name] = future;
    future.then((result) {
      // 本地文件缺失时移除，下次重建还能重试。
      if (result == null) _pending.remove(name);
    });
    return future;
  }

  static Future<({Rect bounds, Size canvas})?> _scan(String name) async {
    // 只读本地缓存：%APPDATA%\FGSteam\emoji，与官网 emoji/ 路径对应。
    final file =
        _localFile(name) ??
        ActivityCache.existing(ActivityCatalog.sticker(name));
    if (file == null) return null;
    try {
      final codec = await ui.instantiateImageCodec(await file.readAsBytes());
      Rect? union;
      Size? canvas;
      for (var i = 0; i < codec.frameCount; i++) {
        final frame = await codec.getNextFrame();
        // 布局尺寸按所有帧里最大的一张定，任一帧都不会被裁剪、不被压缩。
        final w = frame.image.width.toDouble();
        final h = frame.image.height.toDouble();
        final prev = canvas;
        canvas = prev == null
            ? Size(w, h)
            : Size(
                w > prev.width ? w : prev.width,
                h > prev.height ? h : prev.height,
              );
        final b = await _frameBounds(frame.image);
        frame.image.dispose();
        if (b == null) continue;
        union = union == null
            ? b
            : Rect.fromLTRB(
                union.left < b.left ? union.left : b.left,
                union.top < b.top ? union.top : b.top,
                union.right > b.right ? union.right : b.right,
                union.bottom > b.bottom ? union.bottom : b.bottom,
              );
      }
      codec.dispose();
      if (union != null && canvas != null) {
        return (bounds: union, canvas: canvas);
      }
    } catch (_) {}
    return null;
  }

  void _load() {
    final generation = ++_generation;
    final cached = _decoded[widget.name];
    if (cached != null) {
      _bounds = cached.bounds;
      _canvas = cached.canvas;
    } else {
      _measure(widget.name)
          .then((measured) {
            if (!mounted || generation != _generation) return;
            // 量取失败（本地缓存未命中）时不要用方形默认值兜底
            // ——那会把任何比例的图压成 1:1 拉伸。交给图片流回调按整画布兜底。
            if (measured == null) return;
            _decoded[widget.name] = measured;
            setState(() {
              _bounds = measured.bounds;
              _canvas = measured.canvas;
            });
          })
          .catchError((_) {});
    }
    // 图片源只读本地缓存；缺失时透明占位，不回退网络。
    final local =
        _localFile(widget.name) ??
        ActivityCache.existing(ActivityCatalog.sticker(widget.name));
    if (local == null) {
      setState(() => _failed = true);
      return;
    }
    final provider = FileImage(local);
    final stream = provider.resolve(ImageConfiguration.empty);
    final listener = ImageStreamListener(
      (info, _) {
        if (!mounted || generation != _generation) return;
        final image = info.image;
        setState(() => _image = image);
        // 兜底：_measure 还在下载/解码期间，先用整张画布（不裁剪）显示，
        // 保证任何帧内容都不会被裁掉；等全帧测量完成后再收窄到精确包围盒。
        // 这里绝不写 _decoded 缓存，以免把不精确的整画布结果固化。
        if (_bounds == null) {
          final canvas = Size(image.width.toDouble(), image.height.toDouble());
          setState(() {
            _bounds = Rect.fromLTWH(0, 0, canvas.width, canvas.height);
            _canvas = canvas;
          });
        }
      },
      onError: (_, __) {
        if (!mounted || generation != _generation) return;
        setState(() => _failed = true);
      },
    );
    _stream = stream;
    _listener = listener;
    stream.addListener(listener);
  }

  void _detach() {
    final stream = _stream;
    final listener = _listener;
    if (stream != null && listener != null) stream.removeListener(listener);
    _stream = null;
    _listener = null;
  }

  @override
  void dispose() {
    _detach();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const side = FgGrid.cell * 3;
    final image = _image;
    final bounds = _bounds;
    final canvas = _canvas;
    final Widget sticker;
    if (_failed) {
      sticker = Text(
        '\\${widget.name}',
        style: FgText.regular(fontSize: FgType.small, color: Palette.text),
      );
    } else if (image == null || bounds == null || canvas == null) {
      // 本地缓存图片解码在首帧内完成，不渲染方块占位（会闪一下）。
      sticker = const SizedBox.shrink();
    } else {
      // 只按裁剪后的非透明内容宽高比：长边固定 3 格，短边按比例。
      final contentW = bounds.width;
      final contentH = bounds.height;
      final double displayW, displayH;
      if (contentW >= contentH) {
        displayW = side;
        displayH = side * contentH / contentW;
      } else {
        displayH = side;
        displayW = side * contentW / contentH;
      }
      final scale = displayW / contentW;
      // 关键：每帧按「自身尺寸 × scale」绘制，绝不用最大画布尺寸去画小帧
      //（BoxFit.fill 会把它拉伸变形）。用 Stack + Positioned 定位整张图、
      // 外层 ClipRect 裁掉透明边：裁剪框左上角贴显示盒左上角，不占空间。
      final frameW = image.width.toDouble() * scale;
      final frameH = image.height.toDouble() * scale;
      sticker = SizedBox(
        width: displayW,
        height: displayH,
        child: ClipRect(
          child: Stack(
            clipBehavior: Clip.hardEdge,
            children: [
              Positioned(
                left: -bounds.left * scale,
                top: -bounds.top * scale,
                width: frameW,
                height: frameH,
                child: RawImage(image: image, fit: BoxFit.fill),
              ),
            ],
          ),
        ),
      );
    }
    final replyTo = widget.replyTo;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (replyTo != null && replyTo.isNotEmpty) ...[
          Text(
            I18n.tr('回复$replyTo：'),
            translate: false,
            style: FgText.regular(
              fontSize: FgType.small,
              color: Palette.muted,
              height: 1.0,
            ),
          ),
          const SizedBox(height: 2),
        ],
        sticker,
      ],
    );
  }
}

/// 最右分页指示器：选中态为一个独立的粉色圆，用 AnimatedPositioned 在按钮间
/// 平滑移动（不是各按钮各自切背景、销毁重建）。
/// - 2列（[showContentPage]=true）：0=内容页，1~x=评论页；
/// - 3列（[showContentPage]=false）：只有 1~x。
class _Pager extends StatelessWidget {
  const _Pager({required this.showContentPage});

  final bool showContentPage;

  /// 每个按钮槽位高：圆形 FgGrid.cell + 上下各 2 的间距。
  static const double _slotHeight = FgGrid.cell + 4;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<List<CommentItem>>(
      valueListenable: DynamicStore.comments,
      builder: (context, comments, _) {
        final pageCount = (comments.length / DynamicCard.commentsPerPage)
            .ceil();
        return ValueListenableBuilder<int>(
          valueListenable: DynamicCard.page,
          builder: (context, current, _) {
            // 页码列表：2列含 0（内容页），3列从 1 开始。
            final pages = <int>[
              if (showContentPage) 0,
              for (var p = 1; p <= pageCount; p++) p,
            ];
            if (pages.isEmpty) return const SizedBox.shrink();
            // 选中项在列表中的位置；page 不在其中时（如 3列初始 page=0）退到首个。
            final selectedPos = pages.indexOf(current);
            final safePos = selectedPos < 0 ? 0 : selectedPos;
            final totalHeight = pages.length * _slotHeight;

            return Center(
              child: SizedBox(
                width: FgGrid.cell,
                height: totalHeight,
                child: Stack(
                  alignment: Alignment.topCenter,
                  children: [
                    // 唯一粉色圆：位置随选中项平滑移动。
                    AnimatedPositioned(
                      duration: FgMotion.of(280),
                      curve: Curves.easeOutCubic,
                      top: safePos * _slotHeight + 2,
                      left: 0,
                      width: FgGrid.cell,
                      height: FgGrid.cell,
                      child: const DecoratedBox(
                        decoration: BoxDecoration(
                          color: Palette.chatPinkGlass,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                    // 页码按钮层（透明背景，仅数字与 hover 圆）。
                    for (var i = 0; i < pages.length; i++)
                      Positioned(
                        top: i * _slotHeight,
                        left: 0,
                        width: FgGrid.cell,
                        height: _slotHeight,
                        child: _PageButton(
                          page: pages[i],
                          active: i == safePos,
                        ),
                      ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }
}

class _PageButton extends StatefulWidget {
  const _PageButton({required this.page, required this.active});

  final int page;
  final bool active;

  @override
  State<_PageButton> createState() => _PageButtonState();
}

class _PageButtonState extends State<_PageButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => DynamicCard.page.value = widget.page,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          // 粉色选中圆在 Stack 底层；按钮自身仅 hover 时显示半透明白圆。
          child: AnimatedContainer(
            duration: FgMotion.of(150),
            curve: Curves.easeOutCubic,
            width: FgGrid.cell,
            height: FgGrid.cell,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: _hovered && !widget.active
                  ? Palette.chatWhiteGlass
                  : Colors.transparent,
              shape: BoxShape.circle,
            ),
            child: Text(
              '${widget.page}',
              style: FgText.regular(
                fontSize: FgType.small,
                color: Palette.text,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
