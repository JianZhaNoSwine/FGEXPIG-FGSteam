import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../theme/fg_ui.dart';

import '../activities/schedule_store.dart';
import '../help/app_time.dart';
import '../i18n/i18n.dart';
import '../theme/fade_edge.dart';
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
import 'start_game_bar.dart';
import 'trophy_card.dart';

/// 用户口径：「白日梦」作为活动名走自然语言译文；作为日程名时，
/// 中文界面显示「白日梦 / 白日夢」，其它语言仍显示代号 DD。
/// 这里只处理日程数据，不影响商店活动名与购买卡《》里的译文。
String _scheduleText(String text) {
  if (text != '白日梦') return text;
  final locale = I18n.locale.value;
  if (locale == 'zh-hans' || locale == 'zh-hant') return I18n.tr(text);
  return 'DD';
}

/// 库存页中间列顶部的日程卡：宽 8.5 格、收起高 2 格 = 1.5 格摘要 + 0.5 格底部提示区。
///
/// 收起态摘要：有未过去日程时显示「下一项：xxxx」+ 天数；
/// 有日程但全部已过去时显示「下一项：已完成所有日程」+ 右侧日程总数；
/// 完全没有日程时居中显示「暂无日程」。底部间距内叠一条提示胶囊，
/// 点击整条间距可撑满内容区高度（与成就卡同款，但本卡居中，上下都会被挤出去）。
///
/// 展开态：顶部固定 1.5 格摘要（收起时的内容，垂直居中）+ 1 间距分割线 +
/// 可滚动的全部日程（新→旧，每项 1.5 格）。列表项左侧为日历图标（圆角矩形，
/// 顶部粉色窄条放月份英文三字大写简写、下方白色居中放中号日期数字），
/// 右侧第一行日程名、第二行左日期右倒数日。
class ScheduleCard extends StatefulWidget {
  const ScheduleCard({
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

  /// 列表每项高度：1.5 格，与好友卡一致；也是展开态顶部摘要区高度。
  static const double itemHeight = FgGrid.cell * 1.5;

  /// 收起态状态区高度：1 格。收起态 = 1 间距 + 1 格状态 + 1 间距，
  /// 与成就卡结构完全一致；提示条只占底部那 1 间距，不改变原有内容位置。
  static const double summaryHeight = FgGrid.cell;

  /// 卡片底部提示区高度：1 个间距（0.5 格）。
  static const double hintAreaHeight = FgSpacing.gap;

  /// 底部展开提示胶囊：宽 2 格、高 0.1 格、圆角胶囊（与成就卡一致）。
  static const double hintWidth = FgGrid.cell * 2;
  static const double hintHeight = FgGrid.cell * 0.1;

  /// 日历图标：1.2 格正方圆角矩形（与好友卡头像同尺寸）。
  static const double calendarSize = FgGrid.cell * 1.2;
  static const double calendarRadius = 8;

  /// 日历顶部粉色月份条高度：由极小字号高度 + 极小上下留白决定。
  static const double calendarMonthHeight = FgType.tiny + 4;

  /// 卡片左右内边距；项内图标与文本的间距；分割线所在行高。
  static const double padding = FgSpacing.gap;
  static const double itemGap = FgSpacing.gap;
  static const double dividerRowHeight = FgSpacing.gap;

  /// 展开状态：外层 AppShell 与本卡片共同监听。
  static final ValueNotifier<bool> expanded = ValueNotifier<bool>(false);

  static void toggleExpanded() {
    if (expanded.value) {
      expanded.value = false;
      return;
    }
    // 展开日程卡前先收起其余三者，保证同一时刻只有一个方向在挤压。
    if (TrophyCard.expanded.value) TrophyCard.expanded.value = false;
    if (StartGameBar.expanded.value) StartGameBar.expanded.value = false;
    DynamicCard.collapse();
    DockDetailState.close();
    expanded.value = true;
  }

  @override
  State<ScheduleCard> createState() => _ScheduleCardState();
}

class _ScheduleCardState extends State<ScheduleCard> {
  final FgScrollController _controller = FgScrollController();

  @override
  void initState() {
    super.initState();
    ScheduleStore.items.addListener(_onItemsChanged);
    I18n.locale.addListener(_onLocaleChanged);
    ScheduleStore.load(widget.activityId);
  }

  /// 日程名在中文/其它语言间切换（白日梦 ↔ DD），需随显示语言重建。
  void _onLocaleChanged() {
    if (mounted) setState(() {});
  }

  /// 仅在确认当前活动没有日程时收起；加载中与有数据都保留原布局。
  void _onItemsChanged() {
    if (!mounted) return;
    if (ScheduleStore.loadedActivityId == widget.activityId &&
        ScheduleStore.items.value.isEmpty &&
        ScheduleCard.expanded.value) {
      ScheduleCard.expanded.value = false;
    }
  }

  @override
  void didUpdateWidget(covariant ScheduleCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.activityId != widget.activityId) {
      ScheduleStore.load(widget.activityId);
      // 只换数据，不碰任何展开/挤压状态：布局是用户的选择，不随活动复位。
    }
  }

  @override
  void dispose() {
    ScheduleStore.items.removeListener(_onItemsChanged);
    I18n.locale.removeListener(_onLocaleChanged);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: ScheduleCard.expanded,
      builder: (context, expanded, _) {
        return AnimatedContainer(
          duration: FgMotion.of(280),
          curve: Curves.easeOutCubic,
          height: expanded ? widget.expandedHeight : ScheduleCard.height,
          child: AdaptiveGlass(
            shape: LiquidRoundedRectangle(borderRadius: ScheduleCard.radius),
            settings: kSurfaceGlassSettings,
            quality: GlassQuality.minimal,
            child: ValueListenableBuilder<List<ScheduleItem>>(
              valueListenable: ScheduleStore.items,
              builder: (context, all, _) {
                final items =
                    ScheduleStore.loadedActivityId == widget.activityId
                    ? all
                    : const <ScheduleItem>[];
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // 顶部 1 间距：与成就卡一致，收起/展开都保留。
                    const SizedBox(height: FgSpacing.gap),
                    // 状态区：收起 1 格、展开 1.5 格，内容垂直居中。
                    // 高度差走 280ms 补间，视觉上是一段很短的平移。
                    AnimatedContainer(
                      duration: FgMotion.of(280),
                      curve: Curves.easeOutCubic,
                      height: expanded
                          ? ScheduleCard.itemHeight
                          : ScheduleCard.summaryHeight,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: ScheduleCard.padding,
                        ),
                        child: _ScheduleSummary(
                          items: items,
                          collapsed: !expanded,
                        ),
                      ),
                    ),
                    if (expanded) ...[
                      // 摘要与列表之间的分割线，画在 1 间距内、左右各留间距。
                      SizedBox(
                        height: ScheduleCard.dividerRowHeight,
                        child: Divider(
                          height: ScheduleCard.dividerRowHeight,
                          thickness: 1,
                          indent: FgSpacing.gap,
                          endIndent: FgSpacing.gap,
                          color: const Color(0x38FFFFFF),
                        ),
                      ),
                      // 可滚动列表：底部留 1 间距给提示条，内容不进入提示线。
                      Expanded(
                        child: Padding(
                          padding: EdgeInsets.only(
                            left: ScheduleCard.padding,
                            right: ScheduleCard.padding,
                            bottom: ScheduleCard.hintAreaHeight,
                          ),
                          child: _ScheduleList(
                            controller: _controller,
                            items: items,
                          ),
                        ),
                      ),
                    ] else
                      // 收起态：底部 0.5 格提示区，提示胶囊由 AppShell 叠在上面。
                      const SizedBox(height: ScheduleCard.hintAreaHeight),
                  ],
                );
              },
            ),
          ),
        );
      },
    );
  }
}

/// 日程卡底部指示条：整个底部间距横条都是热区（hover 变粉、点击切换展开/收起），
/// 视觉胶囊在横条中居中。位置由外层 AnimatedPositioned 跟随卡片底边移动。
class ScheduleHintCapsule extends StatefulWidget {
  const ScheduleHintCapsule({super.key});

  @override
  State<ScheduleHintCapsule> createState() => _ScheduleHintCapsuleState();
}

class _ScheduleHintCapsuleState extends State<ScheduleHintCapsule> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: ScheduleCard.toggleExpanded,
        child: Center(
          child: AnimatedContainer(
            duration: FgMotion.of(150),
            curve: Curves.easeOutCubic,
            width: ScheduleCard.hintWidth,
            height: ScheduleCard.hintHeight,
            decoration: BoxDecoration(
              color: _hovered ? Palette.accent : Palette.muted,
              borderRadius: BorderRadius.circular(ScheduleCard.hintHeight / 2),
            ),
          ),
        ),
      ),
    );
  }
}

/// 收起态摘要（= 展开态顶部固定项）：有未过去日程时显示下一项名称 + 距今天数；
/// 有日程但全部已过去时显示「下一项：已完成所有日程」+ 右侧日程总数；
/// 完全没有日程时才显示「暂无日程」。
///
/// 收起态（[collapsed] = true）：去掉第二行，只剩单行文字居中。
/// 展开态顶项：保留两行、垂直居中、行间 4px —— 第二行正常为「余N个日程」，
/// 全部完成时改为「共N天跨度」（最早日程到最晚日程的天数差）。
class _ScheduleSummary extends StatelessWidget {
  const _ScheduleSummary({required this.items, required this.collapsed});

  final List<ScheduleItem> items;

  /// 是否为收起态（决定是否隐藏「余N个日程」）。
  final bool collapsed;

  @override
  Widget build(BuildContext context) {
    final today = AppTime.businessDay();
    final upcoming = <ScheduleItem>[];
    for (final item in items) {
      if (!item.date.isBefore(today)) upcoming.add(item);
    }

    // 「暂无日程」只用于完全没有日程；有日程但全部已过去属于「已完成」态。
    if (items.isEmpty) {
      return Center(
        child: Text(
          '暂无日程',
          style: FgText.regular(fontSize: FgType.small, color: Palette.muted),
        ),
      );
    }

    final allDone = upcoming.isEmpty;
    final nextText = allDone ? '' : _scheduleText(upcoming.first.text);
    // 右侧数字：正常态为距今天数；全部完成时改为日程总数。
    final days = allDone
        ? items.length
        : upcoming.first.date.difference(today).inDays;
    final dayColor = allDone || days > 7 ? Palette.text : Palette.accent;

    final line1 = Text(
      allDone
          ? I18n.tr('下一项：已完成所有日程')
          : I18n.trData('下一项：$nextText', [nextText]),
      maxLines: 1,
      style: FgText.regular(fontSize: FgType.small),
    );

    // 展开态第二行：正常为「余N个日程」；全部完成为「共N天跨度」，
    // N = 最早日程到最晚日程的天数差（按日期取首尾，与存储顺序无关）。
    final String line2Text;
    if (allDone) {
      final dates = <DateTime>[for (final item in items) item.date]..sort();
      line2Text = '共${dates.last.difference(dates.first).inDays}天跨度';
    } else {
      line2Text = '余${upcoming.length - 1}个日程';
    }
    final line2 = Text(
      line2Text,
      style: FgText.regular(fontSize: FgType.small),
    );

    // 收起态：只剩一行文字居中；展开态顶项：保留原来的两行。
    final Widget textBlock = collapsed
        ? Center(child: line1)
        : Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [line1, const SizedBox(height: 4), line2],
          );

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(child: textBlock),
        const SizedBox(width: FgSpacing.gap),
        FgRollingNumber(
          text: '$days',
          style: FgText.regular(
            fontSize: FgType.medium,
            height: 1.0,
            color: dayColor,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}

/// 展开态可滚动列表：全部日程按日期新→旧排列，每项 1.5 格。
/// 滚动虚化走全局 FgItemFadeScroll（边界表与等高项一一对应）。
class _ScheduleList extends StatelessWidget {
  const _ScheduleList({required this.controller, required this.items});

  final FgScrollController controller;
  final List<ScheduleItem> items;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) {
      return Center(
        child: Text(
          '暂无日程',
          style: FgText.regular(fontSize: FgType.small, color: Palette.muted),
        ),
      );
    }

    final sorted = [...items]..sort((a, b) => b.date.compareTo(a.date));
    return FgItemFadeScroll(
      controller: controller,
      boundaries: [
        for (var i = 0; i <= sorted.length; i++) i * ScheduleCard.itemHeight,
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [for (final item in sorted) _ScheduleRow(item: item)],
      ),
    );
  }
}

/// 单条日程：1.5 格高、垂直居中 = 左 1.2 格日历图标 + 1 间距 +
/// 右侧 0.9 格高的两行文本（日程名 / 左日期右倒数日）。
class _ScheduleRow extends StatelessWidget {
  const _ScheduleRow({required this.item});

  final ScheduleItem item;

  @override
  Widget build(BuildContext context) {
    final today = AppTime.businessDay();
    final diff = item.date.difference(today).inDays;
    final countdown = diff > 0
        ? '$diff天后'
        : diff < 0
        ? '${-diff}天前'
        : '今天';
    final dateText =
        '${item.date.year}/'
        '${item.date.month.toString().padLeft(2, '0')}/'
        '${item.date.day.toString().padLeft(2, '0')}';

    return SizedBox(
      height: ScheduleCard.itemHeight,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          _CalendarIcon(date: item.date),
          const SizedBox(width: ScheduleCard.itemGap),
          Expanded(
            child: SizedBox(
              height: FgGrid.cell * 0.9,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    _scheduleText(item.text),
                    maxLines: 1,
                    style: FgText.regular(
                      fontSize: FgType.small,
                      height: 1.0,
                      color: Palette.text,
                    ),
                  ),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          dateText,
                          maxLines: 1,
                          style: FgText.regular(
                            fontSize: FgType.tiny,
                            height: 1.0,
                            color: Palette.muted,
                          ),
                        ),
                      ),
                      const SizedBox(width: FgSpacing.gap / 2),
                      Text(
                        countdown,
                        style: FgText.regular(
                          fontSize: FgType.tiny,
                          height: 1.0,
                          color: Palette.muted,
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
    );
  }
}

/// 日历图标：1.2 格圆角矩形，顶部粉色窄条放月份英文三字大写简写
/// （高度由极小字号决定），下方白色区域完全居中放中号日期数字。
class _CalendarIcon extends StatelessWidget {
  const _CalendarIcon({required this.date});

  final DateTime date;

  /// 月份短标签：以简体中文为 key，按显示语言取本地化缩写。
  static const List<String> _months = <String>[
    '一月',
    '二月',
    '三月',
    '四月',
    '五月',
    '六月',
    '七月',
    '八月',
    '九月',
    '十月',
    '十一月',
    '十二月',
  ];

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(ScheduleCard.calendarRadius),
      child: SizedBox(
        width: ScheduleCard.calendarSize,
        height: ScheduleCard.calendarSize,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: ScheduleCard.calendarMonthHeight,
              child: Container(
                color: Palette.accent,
                alignment: Alignment.center,
                child: Text(
                  _months[date.month - 1],
                  style: FgText.regular(
                    fontSize: FgType.tiny,
                    height: 1.0,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
            Expanded(
              child: Container(
                color: const Color(0xFFFFFFFF),
                alignment: Alignment.center,
                child: Text(
                  '${date.day}',
                  style: FgText.regular(
                    fontSize: FgType.medium,
                    height: 1.0,
                    color: Palette.deep,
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
