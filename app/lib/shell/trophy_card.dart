import 'dart:io';

import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../activities/achievement_store.dart';
import '../activities/trophy_store.dart';
import '../theme/fade_edge.dart';
import '../theme/fg_ui.dart';
import '../theme/grid.dart';
import '../theme/palette.dart';
import '../theme/rolling_number.dart';
import '../theme/scroll_behavior.dart';
import '../theme/spacing.dart';
import '../theme/typography.dart';
import '../theme/motion.dart';
import 'dock_detail_state.dart';
import 'dynamic_card.dart';
import 'glass_button.dart' show kSurfaceGlassSettings;
import 'schedule_card.dart';
import 'start_game_bar.dart';

/// 库存页左上角奖杯统计卡：宽 8.5 格、收起高 2 格。
///
/// 收起态顶部为 4 份奖杯计数（彩/金/银/铜），底部留 1 间距放展开提示胶囊。
/// 点击计数区或提示胶囊后卡片平滑撑满内容区，显示成就明细（分组可折叠），
/// 下方控件由外层 AppShell 同步推出可视区。
/// 数据来自只读表 `211_library_achievements` / RPC `activity_trophy_counts`。
class TrophyCard extends StatefulWidget {
  const TrophyCard({
    super.key,
    required this.activityId,
    required this.expandedHeight,
  });

  /// 当前选中的活动 id。
  final String activityId;

  /// 展开时可占用的最大高度（由 AppShell 按内容区计算传入）。
  final double expandedHeight;

  static const double width = FgGrid.cell * 8.5;
  static const double height = FgGrid.cell * 2;
  static const double radius = 12;

  /// 计数区高度：收起 1 格、展开 1.5 格（上方始终留 1 间距，共占 2 格卡高）。
  /// 高度差走补间，内部内容随高度重新居中，形成一段很短的平移。
  static const double countHeight = FgGrid.cell;
  static const double countHeightExpanded = FgGrid.cell * 1.5;

  /// 卡片底部提示区高度：1 个间距。收起态计数占满整卡居中，
  /// 提示胶囊独立叠在此间距中（见 AppShell 的 TrophyHintCapsule），不占计数高度。
  static const double hintAreaHeight = FgSpacing.gap;

  /// 底部展开提示胶囊：宽 2 格、高 0.1 格、圆角胶囊。
  static const double hintWidth = FgGrid.cell * 2;
  static const double hintHeight = FgGrid.cell * 0.1;

  /// 每份计数宽 1.5 格；中间间隔 0.5 格（= 1 间距，带竖分割线）。
  static const double slotWidth = FgGrid.cell * 1.5;
  static const double dividerWidth = FgSpacing.gap;

  /// 图标高 1 格，按 3:4 比例得宽 0.75 格（图片本身 300×400）。
  static const double iconHeight = FgGrid.cell;
  static const double iconWidth = iconHeight * 0.75;

  /// 金/银/铜杯图标相对彩杯等比缩小到 0.9 倍（宽、高各乘 0.9），
  /// 彩杯保持原尺寸。对齐仍是水平贴左、垂直居中（见 _TrophySlot）。
  static double iconScale(String cup) => cup == '彩杯' ? 1.0 : 0.9;

  /// 成就明细每项高度：1.5 格，与动态卡一致。
  static const double itemHeight = FgGrid.cell * 1.5;

  /// 左侧成就图标：1.2 格圆角矩形，与好友卡头像同尺寸。
  static const double achievementIconSize = FgGrid.cell * 1.2;
  static const double achievementIconRadius = 8;

  /// 组标题行高 1 格。
  static const double groupRowHeight = FgGrid.cell;

  /// 卡片内水平内边距。
  static const double padding = FgSpacing.gap;

  /// 展开状态：外层 AppShell 与本卡片共同监听。
  static final ValueNotifier<bool> expanded = ValueNotifier<bool>(false);
  static void toggleExpanded() {
    if (expanded.value) {
      expanded.value = false;
      return;
    }
    // 展开成就卡前先收起其余三者，保证同一时刻只有一个方向在挤压。
    if (ScheduleCard.expanded.value) ScheduleCard.expanded.value = false;
    if (StartGameBar.expanded.value) StartGameBar.expanded.value = false;
    DynamicCard.collapse();
    DockDetailState.close();
    expanded.value = true;
  }

  @override
  State<TrophyCard> createState() => _TrophyCardState();
}

class _TrophyCardState extends State<TrophyCard> {
  @override
  void initState() {
    super.initState();
    TrophyStore.counts.addListener(_onCountsChanged);
    TrophyStore.load(widget.activityId);
    AchievementStore.load(widget.activityId);
  }

  @override
  void dispose() {
    TrophyStore.counts.removeListener(_onCountsChanged);
    super.dispose();
  }

  /// 只有「当前活动已加载完成且确实没有奖杯」才收起；
  /// 加载中保持原布局，有数据也不动用户的展开选择。
  void _onCountsChanged() {
    if (!mounted) return;
    if (TrophyStore.loadedActivityId == widget.activityId &&
        !TrophyStore.counts.value.hasAny &&
        TrophyCard.expanded.value) {
      TrophyCard.expanded.value = false;
    }
    setState(() {});
  }

  @override
  void didUpdateWidget(covariant TrophyCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.activityId != widget.activityId) {
      TrophyStore.load(widget.activityId);
      AchievementStore.load(widget.activityId);
    }
  }

  @override
  Widget build(BuildContext context) {
    const cups = <String>['彩杯', '金杯', '银杯', '铜杯'];
    return ValueListenableBuilder<bool>(
      valueListenable: TrophyCard.expanded,
      builder: (context, expanded, _) {
        return ValueListenableBuilder<TrophyCounts>(
          valueListenable: TrophyStore.counts,
          builder: (context, data, _) {
            final counts = TrophyStore.loadedActivityId == widget.activityId
                ? data
                : TrophyCounts.empty;
            final hasTrophies = counts.hasAny;
            // 高度只看展开态：加载中/有数据都不缩回；确认无数据后由监听器收起。
            return AnimatedContainer(
              duration: FgMotion.of(280),
              curve: Curves.easeOutCubic,
              height: expanded ? widget.expandedHeight : TrophyCard.height,
              child: AdaptiveGlass(
                shape: LiquidRoundedRectangle(borderRadius: TrophyCard.radius),
                settings: kSurfaceGlassSettings,
                quality: GlassQuality.minimal,
                child: !hasTrophies
                    ? Center(
                        child: Text(
                          '暂无奖杯',
                          style: FgText.regular(
                            fontSize: FgType.small,
                            color: Palette.muted,
                          ),
                        ),
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // 上方间距：收起/展开都保留。收起态为「上间距 + 1 格计数 + 下间距」
                          // 恰好填满 2 格卡片；展开后上方间距不变，计数区涨到 1.5 格。
                          const SizedBox(height: FgSpacing.gap),
                          // 计数区：收起 1 格、展开 1.5 格，内容垂直居中。
                          AnimatedContainer(
                            duration: FgMotion.of(280),
                            curve: Curves.easeOutCubic,
                            height: expanded
                                ? TrophyCard.countHeightExpanded
                                : TrophyCard.countHeight,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: TrophyCard.padding,
                              ),
                              child: Row(
                                children: [
                                  for (var i = 0; i < cups.length; i++) ...[
                                    if (i > 0)
                                      const SizedBox(
                                        width: TrophyCard.dividerWidth,
                                      ),
                                    SizedBox(
                                      width: TrophyCard.slotWidth,
                                      child: _TrophySlot(
                                        cup: cups[i],
                                        count: counts.of(cups[i]),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ),
                          // 收起态：下方间距 1 个，与上间距一起把 1 格计数区夹在 2 格卡中央。
                          if (!expanded) const SizedBox(height: FgSpacing.gap),
                          // 展开态：计数区与成就列表之间恰好 1 个间距，分割线画在该间距内。
                          if (expanded)
                            SizedBox(
                              height: FgSpacing.gap,
                              child: Divider(
                                height: FgSpacing.gap,
                                thickness: 1,
                                indent: FgSpacing.gap,
                                endIndent: FgSpacing.gap,
                                color: const Color(0x38FFFFFF),
                              ),
                            ),
                          // 展开态：成就明细列表。底部保留 1 个间距给提示条所在区域。
                          if (expanded)
                            Expanded(
                              child: Padding(
                                padding: EdgeInsets.only(
                                  left: TrophyCard.padding,
                                  right: TrophyCard.padding,
                                  bottom: TrophyCard.hintAreaHeight,
                                ),
                                child: _AchievementList(
                                  activityId: widget.activityId,
                                ),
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

/// 成就卡底部指示条：整个底部间距横条都是热区（hover 变粉、点击切换展开/收起），
/// 视觉胶囊在横条中居中。本组件 build 不依赖展开状态，位置由外层 AnimatedPositioned
/// 跟随卡片底边移动；hover 状态在展开/收起重建中保留。
class TrophyHintCapsule extends StatefulWidget {
  const TrophyHintCapsule({super.key});

  @override
  State<TrophyHintCapsule> createState() => _HintCapsuleState();
}

class _HintCapsuleState extends State<TrophyHintCapsule> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: TrophyCard.toggleExpanded,
        // 铺满整条底部间距，整条都是 hover / 点击热区。
        child: Center(
          child: AnimatedContainer(
            duration: FgMotion.of(150),
            curve: Curves.easeOutCubic,
            width: TrophyCard.hintWidth,
            height: TrophyCard.hintHeight,
            decoration: BoxDecoration(
              color: _hovered ? Palette.accent : Palette.muted,
              borderRadius: BorderRadius.circular(TrophyCard.hintHeight / 2),
            ),
          ),
        ),
      ),
    );
  }
}

/// 成就明细列表：按 group_name 分组（无组名则平铺），组标题可折叠，
/// 默认只展开第一组。每项左侧成就图标 + 2 行文本 + 右侧奖杯图标。
class _AchievementList extends StatefulWidget {
  const _AchievementList({required this.activityId});

  final String activityId;

  @override
  State<_AchievementList> createState() => _AchievementListState();
}

class _AchievementListState extends State<_AchievementList> {
  final FgScrollController _controller = FgScrollController();

  /// 已折叠的组索引（默认只展开第一组，其余收起）。
  final Set<int> _collapsedGroups = <int>{};
  String? _initActivity;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _toggleGroup(int index) => setState(
    () => _collapsedGroups.contains(index)
        ? _collapsedGroups.remove(index)
        : _collapsedGroups.add(index),
  );

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<List<AchievementItem>>(
      valueListenable: AchievementStore.items,
      builder: (context, all, _) {
        final items = AchievementStore.loadedActivityId == widget.activityId
            ? all
            : const <AchievementItem>[];
        if (items.isEmpty) {
          return Center(
            child: Text(
              '暂无成就',
              style: FgText.regular(
                fontSize: FgType.small,
                color: Palette.muted,
              ),
            ),
          );
        }

        // 按 group_name 分组，保持 sort_order 顺序（LinkedHashMap 保序）。
        final groups = <String, List<AchievementItem>>{};
        for (final item in items) {
          (groups[item.groupName] ??= <AchievementItem>[]).add(item);
        }
        final hasGroups = groups.keys.any((key) => key.isNotEmpty);

        // 首次为当前活动初始化折叠状态：只展开第一组。直接改 State 字段
        // （不 setState），本帧构建即用新值，避免首帧先全展开再折叠的跳变动画。
        if (hasGroups && _initActivity != widget.activityId) {
          _initActivity = widget.activityId;
          _collapsedGroups.clear();
          for (var i = 1; i < groups.length; i++) {
            _collapsedGroups.add(i);
          }
        }

        final rows = <Widget>[];
        // 边界表与 rows 同步构建：每加一行，就把它的底边累积位置记入边界。
        // 首项为 0（列表顶端），用于判断顶部项是否完整显示。
        final boundaries = <double>[0];
        var cursor = 0.0;
        if (!hasGroups) {
          // 无分组：直接平铺全部成就。
          for (final item in items) {
            rows.add(
              _AchievementRow(activityId: widget.activityId, item: item),
            );
            cursor += TrophyCard.itemHeight;
            boundaries.add(cursor);
          }
        } else {
          var groupIndex = 0;
          for (final entry in groups.entries) {
            // 必须每次迭代用 final 固定索引：若闭包直接捕获循环外的 groupIndex，
            // 所有 onTap 会共享同一个变量、拿到循环结束后的越界值，导致点击无效。
            final index = groupIndex;
            final collapsed = _collapsedGroups.contains(index);
            rows.add(
              _GroupHeader(
                title: entry.key.isEmpty ? '其他' : entry.key,
                collapsed: collapsed,
                onTap: () => _toggleGroup(index),
              ),
            );
            cursor += TrophyCard.groupRowHeight;
            boundaries.add(cursor);
            // 每组成就项用 AnimatedSize 包裹：折叠时收起为 0 高，展开时长到
            // 内容高度，280ms easeOutCubic 平滑过渡（替代原 itemCount 突变）。
            rows.add(
              AnimatedSize(
                duration: FgMotion.of(280),
                curve: Curves.easeOutCubic,
                alignment: Alignment.topCenter,
                clipBehavior: Clip.antiAlias,
                child: collapsed
                    ? const SizedBox(width: double.infinity)
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final item in entry.value)
                            _AchievementRow(
                              activityId: widget.activityId,
                              item: item,
                            ),
                        ],
                      ),
              ),
            );
            // 折叠态 AnimatedSize 内容高 0，不新增边界；展开态每项一条边界。
            if (!collapsed) {
              for (final _ in entry.value) {
                cursor += TrophyCard.itemHeight;
                boundaries.add(cursor);
              }
            }
            groupIndex++;
          }
        }
        // 全局滚动虚化组件：边界表 + 行内容交给它统一处理（中间强制虚化、
        // 边缘按项边界判定、build 内实时计算）。
        return FgItemFadeScroll(
          controller: _controller,
          boundaries: boundaries,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: rows,
          ),
        );
      },
    );
  }
}

/// 组标题行：高 1 格，左对齐组名（小字号），右对齐展开/收起图标。
class _GroupHeader extends StatefulWidget {
  const _GroupHeader({
    required this.title,
    required this.collapsed,
    required this.onTap,
  });

  final String title;
  final bool collapsed;
  final VoidCallback onTap;

  @override
  State<_GroupHeader> createState() => _GroupHeaderState();
}

class _GroupHeaderState extends State<_GroupHeader> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: TrophyCard.groupRowHeight,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Text(
                  widget.title,
                  maxLines: 1,
                  style: FgText.regular(
                    fontSize: FgType.small,
                    height: 1.0,
                    color: Palette.text,
                  ),
                ),
              ),
              const SizedBox(width: FgSpacing.gap),
              Icon(
                widget.collapsed ? Icons.expand_more : Icons.expand_less,
                size: FgType.medium,
                color: _hovered ? Palette.accent : Palette.muted,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 单条成就：左 1.2 格圆角图标 + 间距 + 2 行文本（成就名 / 说明）
/// + 右侧奖杯图标（大小与计数区一致）。
class _AchievementRow extends StatelessWidget {
  const _AchievementRow({required this.activityId, required this.item});

  final String activityId;
  final AchievementItem item;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: TrophyCard.itemHeight,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          _AchievementIcon(activityId: activityId, name: item.name),
          const SizedBox(width: FgSpacing.gap),
          Expanded(
            child: SizedBox(
              height: FgGrid.cell * 0.9,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    item.name,
                    maxLines: 1,
                    style: FgText.regular(
                      fontSize: FgType.small,
                      height: 1.0,
                      color: Palette.text,
                    ),
                  ),
                  Text(
                    item.description,
                    maxLines: 1,
                    style: FgText.regular(
                      fontSize: FgType.tiny,
                      height: 1.0,
                      color: Palette.muted,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: FgSpacing.gap),
          _TrophyIcon(cup: item.rarity),
        ],
      ),
    );
  }
}

/// 成就图标：`%APPDATA%\FGSteam\resources\{活动id}\icons\{成就名}.webp/png`，
/// 缺失时绘制占位，保证布局不受影响。
class _AchievementIcon extends StatelessWidget {
  const _AchievementIcon({required this.activityId, required this.name});

  final String activityId;
  final String name;

  @override
  Widget build(BuildContext context) {
    final size = TrophyCard.achievementIconSize;
    final path = _resolve(activityId, name);
    final image = path == null
        ? Container(color: Palette.accentSoft)
        : Image.file(
            File(path),
            fit: BoxFit.contain,
            filterQuality: FilterQuality.high,
            gaplessPlayback: true,
            errorBuilder: (context, error, stack) =>
                Container(color: Palette.accentSoft),
          );
    return ClipRRect(
      borderRadius: BorderRadius.circular(TrophyCard.achievementIconRadius),
      child: SizedBox(width: size, height: size, child: image),
    );
  }

  static String? _resolve(String activityId, String name) {
    final appData = Platform.environment['APPDATA'];
    if (appData == null || appData.isEmpty) return null;
    final dir = '$appData\\FGSteam\\resources\\$activityId\\icons';
    for (final ext in const <String>['webp', 'png']) {
      final path = '$dir\\$name.$ext';
      if (File(path).existsSync()) return path;
    }
    return null;
  }
}

/// 单份：高 1 格的 3:4 图标贴左、中字号数字（最多 2 位）贴右。
class _TrophySlot extends StatelessWidget {
  const _TrophySlot({required this.cup, required this.count});

  final String cup;
  final int count;

  @override
  Widget build(BuildContext context) {
    return Stack(
      alignment: Alignment.center,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: _TrophyIcon(cup: cup),
        ),
        Align(
          alignment: Alignment.centerRight,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: FgRollingNumber(
              text: '$count',
              style: FgText.regular(
                fontSize: FgType.medium,
                height: 1.0,
                color: Palette.text,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// 奖杯图标：`%APPDATA%\FGSteam\ui\` 下的 ac1~ac4（青铜→彩杯依次对应），
/// 查找顺序与货币图标一致：缓存 → 官网 → ui 根目录，缺失时绘制占位。
class _TrophyIcon extends StatefulWidget {
  const _TrophyIcon({required this.cup});

  final String cup;

  @override
  State<_TrophyIcon> createState() => _TrophyIconState();
}

class _TrophyIconState extends State<_TrophyIcon> {
  late final String? _path = _resolve();

  String? _resolve() {
    final appData = Platform.environment['APPDATA'];
    if (appData == null || appData.isEmpty) return null;
    // 青铜 ac1 → 白银 ac2 → 黄金 ac3 → 幻彩 ac4（对应客户端铜/银/金/彩杯）。
    final stem = switch (widget.cup) {
      '铜杯' => 'ac1',
      '银杯' => 'ac2',
      '金杯' => 'ac3',
      '彩杯' => 'ac4',
      _ => null,
    };
    if (stem == null) return null;
    final base = '$appData\\FGSteam\\ui';
    for (final dir in <String>['$base\\缓存', '$base\\官网', base]) {
      for (final ext in const <String>['webp', 'png']) {
        final path = '$dir\\$stem.$ext';
        if (File(path).existsSync()) return path;
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final path = _path;
    final scale = TrophyCard.iconScale(widget.cup);
    if (path == null) return _TrophyPlaceholder(scale: scale);
    return Image.file(
      File(path),
      width: TrophyCard.iconWidth * scale,
      height: TrophyCard.iconHeight * scale,
      fit: BoxFit.contain,
      filterQuality: FilterQuality.high,
      gaplessPlayback: true,
      errorBuilder: (context, error, stack) => _TrophyPlaceholder(scale: scale),
    );
  }
}

class _TrophyPlaceholder extends StatelessWidget {
  const _TrophyPlaceholder({required this.scale});

  final double scale;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: TrophyCard.iconWidth * scale,
      height: TrophyCard.iconHeight * scale,
      decoration: BoxDecoration(
        color: Palette.accentSoft,
        borderRadius: BorderRadius.circular(4),
      ),
    );
  }
}
