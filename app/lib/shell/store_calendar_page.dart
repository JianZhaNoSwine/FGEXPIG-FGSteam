import '../activities/store_carousel_store.dart';
import '../help/app_time.dart';
import '../theme/fg_ui.dart';
import '../theme/grid.dart';
import '../theme/palette.dart';
import '../theme/scroll_behavior.dart';
import '../theme/spacing.dart';
import '../theme/typography.dart';
import 'store_carousel.dart' show StoreCardRadius, StoreDetailOpened;
import 'store_product_grid.dart' show StoreProductCard;

/// 商店「个人日历」子页：左半边日历卡片（固定不滚动）、右半边未发行活动卡片（独立滚动）。
///
/// 口径（用户 2026-11-27 定）：
/// - 只统计 display=1 的活动（数据源 StoreCarouselStore.products 已过滤）；
/// - 有具体发行日期且已过今天的活动从日历移除，只留「发行日期 >= 今天」的未发行项；
/// - 未推出（发行日期无法解析，如「已公告」）保留在右侧列表，按数据库 sort_order 升序；
/// - 右侧列表：有日期的按发行日期由近到远（升序），未推出按 sort_order 升序排前面；
/// - 日历共 3 页、1 页 1 个月（当月 + 后 2 个月），顶部左右箭头只在 3 页内切换；
/// - 发行日期在日历里用选中胶囊色（chatPinkGlass）整格填充、白色数字醒目标注；今日日期数字用粉色（accent）显示，与整格胶囊区分；全文本统一小字号；
/// - 右侧卡片直接复用商店首页网格的 StoreProductCard，排版不特殊化。
class StoreCalendarPage extends StatelessWidget {
  const StoreCalendarPage({
    super.key,
    required this.onOpenDetail,
    required this.viewportHeight,
    this.restoreOffset,
    this.onOffsetChanged,
  });

  final StoreDetailOpened onOpenDetail;

  /// 分割线以下可见区高度，用于让左卡铺满、右列独立滚动。
  final double viewportHeight;

  /// 右列未发行列表进商品详情时会被卸载，位置由外层持有并在重建时读回。
  final double? Function()? restoreOffset;
  final void Function(double)? onOffsetChanged;

  /// 日历页数：共 3 页、1 页 1 个月（当月 + 后 2 个月）。
  static const int monthCount = 3;

  /// 解析发行日期：中文「2026 年 5 月 29 日」或 ISO「2026-05-29」，无法解析返回 null。
  static DateTime? parseRelease(String raw) {
    final text = raw.trim();
    if (text.isEmpty) return null;
    final chinese = RegExp(r'^(\d{4})\s*年\s*(\d{1,2})\s*月\s*(\d{1,2})\s*日?$')
        .firstMatch(text);
    final match =
        chinese ??
        RegExp(r'^(\d{4})[-/](\d{1,2})[-/](\d{1,2})$').firstMatch(text);
    if (match == null) return null;
    final year = int.tryParse(match.group(1) ?? '');
    final month = int.tryParse(match.group(2) ?? '');
    final day = int.tryParse(match.group(3) ?? '');
    if (year == null || month == null || day == null) return null;
    return DateTime.utc(year, month, day);
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<List<StoreProduct>>(
        valueListenable: StoreCarouselStore.products,
        builder: (context, products, _) {
          final today = AppTime.businessDay();

          // 未发行活动：有日期且 >= 今天；未推出（无日期）也保留。
          // 发行日期已过的活动直接排除（日历与列表都不显示）。
          final upcoming = products.where((p) {
            final date = parseRelease(p.releaseDate);
            if (date == null) return true;
            return !date.isBefore(today);
          }).toList();

          // 排序：有日期按发行日期由近到远；未推出按 sort_order 升序。
          upcoming.sort((a, b) {
            final ad = parseRelease(a.releaseDate);
            final bd = parseRelease(b.releaseDate);
            if (ad != null && bd != null) return ad.compareTo(bd);
            if (ad != null) return 1;
            if (bd != null) return -1;
            return a.sortOrder.compareTo(b.sortOrder);
          });

          // 日历上要标注的日期 -> 当天发行的活动（仅未发行、有具体日期）。
          final byDay = <DateTime, List<StoreProduct>>{};
          for (final p in upcoming) {
            final date = parseRelease(p.releaseDate);
            if (date == null) continue;
            final key = DateTime(date.year, date.month, date.day);
            byDay.putIfAbsent(key, () => <StoreProduct>[]).add(p);
          }

          return LayoutBuilder(
            builder: (context, constraints) {
              // 两列之间的分割线所在间距固定 1 格（与其他两列页一致），
              // 左列宽按扣掉这一格之后平分。
              final columnGap = FgGrid.cell;
              final half = (constraints.maxWidth - columnGap) / 2;
              // 外层已把 viewportHeight 扣过一次前置间距，这里直接吃满，
              // 不再二次扣 gap，否则底部留一条死带。
              final height = viewportHeight.clamp(0.0, double.infinity);
              return SizedBox(
                height: height,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      width: half,
                      child: StoreCalendarCard(today: today, byDay: byDay),
                    ),
                    const VerticalDivider(
                      width: FgGrid.cell,
                      thickness: 1,
                      color: Color(0x38FFFFFF),
                    ),
                    Expanded(
                      child: _UpcomingList(
                        products: upcoming,
                        onOpenDetail: onOpenDetail,
                        height: height,
                        restoreOffset: restoreOffset,
                        onOffsetChanged: onOffsetChanged,
                      ),
                    ),
                  ],
                ),
              );
            },
          );
        },
      );
}

/// 首行左右格：显示上/下个月的月份数字；可切换用主要色，边界不可切换用次要色。
class _SwitchArrow extends StatelessWidget {
  const _SwitchArrow({
    required this.label,
    required this.onTap,
    required this.enabled,
  });

  final String label;
  final VoidCallback onTap;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final text = Center(
      child: Text(
        label,
        maxLines: 1,
        marquee: false,
        style: FgText.regular(
          fontSize: FgType.small,
          color: enabled ? Palette.text : Palette.muted,
        ),
      ),
    );
    if (!enabled) return text;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: text,
      ),
    );
  }
}

/// 左半边日历卡片：8 行 7 列表格。
/// 第1行：第1格上月份数字、第7格下月份数字（边界次要色）、第2~6格合并居中显示年月；
/// 第2行：星期；第3~8行：6×7 共 42 格完整日期，非本月次要色，今日日期粉色文字，胶囊色整格只在本月发行日。
/// 行高、列宽由卡片可用区域均分（不写死），小/大窗口自然得到两套尺寸；
/// 只画内框线，不画外框线。整卡不滚动。
class StoreCalendarCard extends StatefulWidget {
  const StoreCalendarCard({required this.today, required this.byDay});

  final DateTime today;
  final Map<DateTime, List<StoreProduct>> byDay;

  static const List<String> weekdays = ['一', '二', '三', '四', '五', '六', '日'];
  static const int rows = 8;
  static const int columns = 7;

  @override
  State<StoreCalendarCard> createState() => StoreCalendarCardState();
}

class StoreCalendarCardState extends State<StoreCalendarCard> {
  /// 当前页码 0..2：当月、次月、第三个月；切换严格约束在这 3 页内。
  int _page = 0;

  void _shift(int delta) {
    final next = (_page + delta).clamp(0, StoreCalendarPage.monthCount - 1);
    if (next == _page) return;
    setState(() => _page = next);
  }

  @override
  Widget build(BuildContext context) {
    final first = DateTime(widget.today.year, widget.today.month + _page, 1);
    return Container(
      padding: const EdgeInsets.all(FgSpacing.gap),
      decoration: BoxDecoration(
        color: Palette.chatWhiteGlass,
        borderRadius: BorderRadius.circular(StoreCardRadius.value),
      ),
      child: ClipRect(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final cellWidth = constraints.maxWidth / StoreCalendarCard.columns;
            final cellHeight = constraints.maxHeight / StoreCalendarCard.rows;
            return Stack(
              children: [
                Positioned.fill(
                  child: CustomPaint(
                    painter: _CalendarGridPainter(
                      cellWidth: cellWidth,
                      cellHeight: cellHeight,
                    ),
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _buildTitleRow(cellWidth, cellHeight, first),
                    _buildWeekdayRow(cellWidth, cellHeight),
                    ..._buildDayRows(cellWidth, cellHeight, first),
                  ],
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  /// 第1行：1格上月数字、2~6格合并的年月、7格下月数字；边界月用次要色不可点。
  Widget _buildTitleRow(double cellWidth, double cellHeight, DateTime first) {
    final prevMonth = DateTime(first.year, first.month - 1, 1);
    final nextMonth = DateTime(first.year, first.month + 1, 1);
    return SizedBox(
      height: cellHeight,
      child: Row(
        children: [
          SizedBox(
            width: cellWidth,
            child: _SwitchArrow(
              label: '${prevMonth.month}',
              onTap: () => _shift(-1),
              enabled: _page > 0,
            ),
          ),
          SizedBox(
            width: cellWidth * 5,
            child: Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  '${first.year}\u2009年\u2009${first.month}\u2009月',
                  maxLines: 1,
                  marquee: false,
                  style: FgText.regular(
                    fontSize: FgType.small,
                    color: Palette.text,
                  ),
                ),
              ),
            ),
          ),
          SizedBox(
            width: cellWidth,
            child: _SwitchArrow(
              label: '${nextMonth.month}',
              onTap: () => _shift(1),
              enabled: _page < StoreCalendarPage.monthCount - 1,
            ),
          ),
        ],
      ),
    );
  }

  /// 第2行：星期 7 格。
  Widget _buildWeekdayRow(double cellWidth, double cellHeight) {
    return SizedBox(
      height: cellHeight,
      child: Row(
        children: [
          for (final label in StoreCalendarCard.weekdays)
            SizedBox(
              width: cellWidth,
              child: Center(
                child: Text(
                  label,
                  maxLines: 1,
                  marquee: false,
                  style: FgText.regular(
                    fontSize: FgType.small,
                    color: Palette.muted,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// 第3~8行：6 行 × 7 列共 42 格，从所在周周一起完整写出日期。
  /// 非本月日期用次要色；今日日期数字用粉色（accent）；发行日的整格用选中胶囊色
  /// （chatPinkGlass）填充、白色数字，胶囊优先于今日粉色文字。
  List<Widget> _buildDayRows(double cellWidth, double cellHeight, DateTime first) {
    final leading = first.weekday - 1;
    // 用负 day 让 DateTime 自动回退到上月，作为首行周一的日期。
    final start = DateTime(first.year, first.month, 1 - leading);
    // businessDay() 是 UTC 零点，格子日期是本地零点；DateTime.== 比较绝对时刻，
    // 时区不同会恒定不等。转成与格子相同的本地日历日期后再判「今天」。
    final todayLocal =
        DateTime(widget.today.year, widget.today.month, widget.today.day);

    final rows = <Widget>[];
    for (var r = 0; r < 6; r++) {
      final row = <Widget>[];
      for (var c = 0; c < 7; c++) {
        final index = r * 7 + c;
        final date = DateTime(start.year, start.month, start.day + index);
        final inMonth = date.year == first.year && date.month == first.month;
        final marked = inMonth && widget.byDay.containsKey(date);
        final isToday = date == todayLocal;
        final day = date.day;
        final label = Text(
          '$day',
          maxLines: 1,
          marquee: false,
          style: FgText.regular(
            fontSize: FgType.small,
            color: marked
                ? Colors.white
                : (isToday
                    ? Palette.accent
                    : (inMonth ? Palette.text : Palette.muted)),
          ),
        );
        row.add(
          marked
              ? Container(
                  width: cellWidth,
                  height: cellHeight,
                  color: Palette.chatPinkGlass,
                  child: Center(child: label),
                )
              : SizedBox(
                  width: cellWidth,
                  child: Center(child: label),
                ),
        );
      }
      rows.add(
        SizedBox(
          height: cellHeight,
          child: Row(children: row),
        ),
      );
    }
    return rows;
  }
}

/// 日历内框线：横线 7 条（行间）、竖线按行区分。
/// 第1行第2~6格合并，只保留列 1 与列 6 两条竖线；
/// 第2~8行画 6 条内部竖线；不画最外圈边框。
class _CalendarGridPainter extends CustomPainter {
  const _CalendarGridPainter({
    required this.cellWidth,
    required this.cellHeight,
  });

  final double cellWidth;
  final double cellHeight;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Palette.muted.withValues(alpha: 0.22)
      ..strokeWidth = 1;

    // 内部横线：行 1~7 之间共 7 条。
    for (var row = 1; row < StoreCalendarCard.rows; row++) {
      final y = cellHeight * row;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
    // 第1行：合并单元格只画列 1、列 6 两条分隔线。
    for (final col in [1, 6]) {
      final x = cellWidth * col;
      canvas.drawLine(Offset(x, 0), Offset(x, cellHeight), paint);
    }
    // 第2~8行：6 条内部竖线。
    for (var col = 1; col < StoreCalendarCard.columns; col++) {
      final x = cellWidth * col;
      canvas.drawLine(Offset(x, cellHeight), Offset(x, size.height), paint);
    }
  }

  @override
  bool shouldRepaint(covariant _CalendarGridPainter oldDelegate) =>
      oldDelegate.cellWidth != cellWidth ||
      oldDelegate.cellHeight != cellHeight;
}

/// 右半边未发行活动列表：独立平滑滚动，卡片与商店首页网格完全一致。
class _UpcomingList extends StatefulWidget {
  const _UpcomingList({
    required this.products,
    required this.onOpenDetail,
    required this.height,
    this.restoreOffset,
    this.onOffsetChanged,
  });

  final List<StoreProduct> products;
  final StoreDetailOpened onOpenDetail;
  final double? Function()? restoreOffset;
  final void Function(double)? onOffsetChanged;

  /// 右列可视高度：空态提示必须相对整个可视区完全居中，不能用固定格数。
  final double height;

  @override
  State<_UpcomingList> createState() => _UpcomingListState();
}

class _UpcomingListState extends State<_UpcomingList> {
  late final FgScrollController _scroll = FgScrollController(
    restoreOffsetProvider: widget.restoreOffset,
  );

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_rememberOffset);
  }

  void _rememberOffset() {
    if (_scroll.hasClients) {
      widget.onOffsetChanged?.call(_scroll.position.pixels);
    }
  }

  @override
  void dispose() {
    _scroll.removeListener(_rememberOffset);
    widget.onOffsetChanged?.call(
      _scroll.hasClients ? _scroll.position.pixels : 0,
    );
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final products = widget.products;
    return SingleChildScrollView(
      controller: _scroll,
      physics: const FgScrollPhysics(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (products.isEmpty)
            SizedBox(
              height: widget.height,
              child: Center(
                child: Text(
                  '暂无未发行活动',
                  maxLines: 1,
                  marquee: false,
                  textAlign: TextAlign.center,
                  style: FgText.regular(
                    fontSize: FgType.small,
                    color: Palette.muted,
                  ),
                ),
              ),
            )
          else
            for (var i = 0; i < products.length; i++) ...[
              if (i > 0) const SizedBox(height: FgSpacing.gap),
              // 与首页网格一致：固定 3 格高的卡片行，避免内容高度不定造成对齐偏差。
              SizedBox(
                height: FgGrid.cell * 3,
                child: StoreProductCard(
                  product: products[i],
                  onOpenDetail: widget.onOpenDetail,
                  showOwned: true,
                ),
              ),
            ],
          const SizedBox(height: FgSpacing.gap),
        ],
      ),
    );
  }
}
