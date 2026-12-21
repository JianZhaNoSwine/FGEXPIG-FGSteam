import 'dart:math' as math;

import '../activities/community_leaderboard_store.dart';
import '../activities/map_stats_store.dart';
import '../i18n/i18n.dart';
import '../theme/fade_edge.dart';
import '../theme/fg_ui.dart';
import '../theme/grid.dart';
import '../theme/palette.dart';
import '../theme/scroll_behavior.dart';
import '../theme/spacing.dart';
import '../theme/typography.dart';

/// 社区「排行榜」页：三张等宽卡片——地图流行榜 / 水军发言榜 / 富豪资产榜。
/// 卡片之间 1 间距，高度固定占满整页，各自内容独立滚动。
class CommunityLeaderboardPage extends StatefulWidget {
  const CommunityLeaderboardPage({super.key});

  static const double radius = 12;
  static const double _headerHeight = FgGrid.cell;
  static const double _rowHeight = FgGrid.cell;

  @override
  State<CommunityLeaderboardPage> createState() =>
      _CommunityLeaderboardPageState();
}

/// 左下角明细条的数据来源：地图流行 / 水军发言 / 富豪资产。
enum _DetailKind { map, comment, wealth }

/// 一根条形里的一种指标：key 对应 [LeaderboardRow.stats]，颜色为半透明彩色。
class _SegmentSpec {
  const _SegmentSpec(this.key, this.color);

  final String key;
  final Color color;
}

/// 一根条形里的色块：宽度 = 该指标积分 / 本榜最大总积分 × 满宽。
/// 全榜共用同一个分母，因此整条长度严格随总积分单调递减；色块紧贴拼接。
class _BarSegment {
  const _BarSegment(this.color, this.share);

  final Color color;

  /// 0..1；该指标积分占本榜最大总积分的比例，为 0 表示没有积分贡献。
  final double share;
}

const _pink = Color(0x99FF72B6);
const _green = Color(0x993BE86E);
const _yellow = Color(0x99FFD54F);
const _blue = Color(0x9987CEEB);

/// 颜色按粉→黄→绿→蓝排列：沿色相环从暖到冷单向递进，相邻段过渡最平滑。
/// 地图流行榜四项分数：游玩数/10、净点赞/10、点赞率×1000、赞踩比×100（封顶 1000）。
const _mapSegments = <_SegmentSpec>[
  _SegmentSpec('playsScore', _pink),
  _SegmentSpec('netLikesScore', _yellow),
  _SegmentSpec('likeRateScore', _green),
  _SegmentSpec('likeRatioScore', _blue),
];
const _commentSegments = <_SegmentSpec>[
  _SegmentSpec('zhScore', _pink),
  _SegmentSpec('enScore', _yellow),
  _SegmentSpec('punctScore', _green),
  _SegmentSpec('stickerScore', _blue),
];
const _wealthSegments = <_SegmentSpec>[
  // 库存与身价积分合并为一项（库存×100 + 身价×100），粉色。
  _SegmentSpec('assetScore', _pink),
  _SegmentSpec('coinScore', _yellow),
  _SegmentSpec('zhupianScore', _green),
  _SegmentSpec('stoneScore', _blue),
];

class _CommunityLeaderboardPageState extends State<CommunityLeaderboardPage> {
  final FgScrollController _mapScroll = FgScrollController();

  @override
  void initState() {
    super.initState();
    CommunityLeaderboardStore.load();
  }

  @override
  void dispose() {
    // 离开排行榜页时清空窗口左下角的悬停明细，避免残留。
    CommunityLeaderboardStore.hoverDetail.value = '';
    _mapScroll.dispose();
    super.dispose();
  }

  static String _commas(num value) {
    final text = value.round().toString();
    final buffer = StringBuffer();
    for (var i = 0; i < text.length; i++) {
      if (i > 0 && (text.length - i) % 3 == 0) buffer.write(',');
      buffer.write(text[i]);
    }
    return buffer.toString();
  }

  /// 整榜最大总积分：条形满宽对应这个总积分。
  /// 所有指标共用同一分母，条长才会随排名单调递减，不会中间忽长忽短。
  static double _maxTotal(
    List<LeaderboardRow> rows,
    List<_SegmentSpec> spec,
  ) {
    var max = 0.0;
    for (final row in rows) {
      final total = spec.fold<double>(
        0,
        (sum, segment) => sum + (row.stats[segment.key] ?? 0).toDouble(),
      );
      if (total > max) max = total;
    }
    return max;
  }

  static List<_BarSegment> _segments(
    LeaderboardRow row,
    List<_SegmentSpec> spec,
    double maxTotal,
  ) {
    final result = <_BarSegment>[];
    for (final segment in spec) {
      final value = (row.stats[segment.key] ?? 0).toDouble();
      final share = value <= 0 || maxTotal <= 0
          ? 0.0
          : (value / maxTotal).clamp(0.0, 1.0).toDouble();
      result.add(_BarSegment(segment.color, share));
    }
    return result;
  }

  /// 悬停明细在显示层组装，保证切换语言时跟随当前译文。
  static String _detailText(LeaderboardRow row, _DetailKind kind) {
    final s = row.stats;
    if (kind == _DetailKind.map && s.isNotEmpty) {
      final ratio = s['likeRatio'] ?? 0;
      final ratioText = ratio < 0
          ? '∞'
          : ratio > 0
              ? ratio.toStringAsFixed(2)
              : '—';
      return I18n.tr(
        '游玩数：${_commas(s['plays'] ?? 0)}，'
        '点赞数：${_commas(s['likes'] ?? 0)}，'
        '点踩数：${_commas(s['dislikes'] ?? 0)}，'
        '点赞率：${((s['likeRate'] ?? 0) * 100).toStringAsFixed(2)}%，'
        '赞踩比：$ratioText',
      );
    }
    if (kind == _DetailKind.comment && s.isNotEmpty) {
      return I18n.tr(
        '中文数：${_commas(s['zh'] ?? 0)}，'
        '英文数：${_commas(s['en'] ?? 0)}，'
        '标点数：${_commas(s['punct'] ?? 0)}，'
        '表情数：${_commas(s['sticker'] ?? 0)}',
      );
    }
    if (kind == _DetailKind.wealth && s.isNotEmpty) {
      return I18n.tr(
        '库存数：${(s['stock'] ?? 0).toStringAsFixed(2)}，'
        '身价数：${(s['worth'] ?? 0).round()}，'
        '猪币数：${_commas(s['coin'] ?? 0)}，'
        '猪片数：${_commas(s['zhupian'] ?? 0)}，'
        '猪石数：${_commas(s['stone'] ?? 0)}',
      );
    }
    return '';
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final cardWidth =
            (constraints.maxWidth - FgSpacing.gap * 2) / 3;
        // 三张卡片占满整页（仅上方留 1 间距）；悬停明细由 AppShell 统一挂到
        // 窗口左下角的 WindowInfoBar，不在卡片内部预留/绘制信息条。
        return Padding(
          padding: const EdgeInsets.only(top: FgSpacing.gap),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _Card(
                title: '地图流行榜',
                width: cardWidth,
                child: _mapBoard(),
              ),
              const SizedBox(width: FgSpacing.gap),
              _Card(
                title: '水军发言榜',
                width: cardWidth,
                child: _RowBoard(
                  notifier: CommunityLeaderboardStore.commentRows,
                  empty: '暂无发言数据',
                  kind: _DetailKind.comment,
                  spec: _commentSegments,
                ),
              ),
              const SizedBox(width: FgSpacing.gap),
              _Card(
                title: '富豪资产榜',
                width: cardWidth,
                child: _RowBoard(
                  notifier: CommunityLeaderboardStore.wealthRows,
                  empty: '暂无资产数据',
                  kind: _DetailKind.wealth,
                  spec: _wealthSegments,
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _mapBoard() {
    return ValueListenableBuilder<int>(
      valueListenable: MapStatsStore.revision,
      builder: (context, _, _) {
        final source = MapStatsStore.leaderboard();
        final                 rows = source
                    .map((row) => LeaderboardRow(
                          rank: row.rank,
                          name: row.name,
                          value: row.value,
                          stats: row.items.isEmpty
                              ? const <String, num>{}
                              : <String, num>{
                                  // 悬停明细保留原始值；色块用四项新跑分。
                                  'plays': row.items.first.plays,
                                  'likes': row.items.first.likes,
                                  'dislikes': row.items.first.dislikes,
                                  // 云端 like_rate 存的是小数比例，展示时乘 100。
                                  'likeRate': row.items.first.likeRate,
                                  'likeRatio': row.items.first.likeRatio,
                                  // 游玩数不足 100 属无分行，不参与积分，
                                  // 因此不产生任何分块，只按原始值排序。
                                  'playsScore': row.unscored
                                      ? 0
                                      : row.items.first.playsScore,
                                  'netLikesScore': row.unscored
                                      ? 0
                                      : row.items.first.netLikesScore,
                                  'likeRateScore': row.unscored
                                      ? 0
                                      : row.items.first.likeRateScore,
                                  'likeRatioScore': row.unscored
                                      ? 0
                                      : row.items.first.likeRatioScore,
                                },
                        ))
                    .toList();
        if (rows.isEmpty) {
          return Center(
            child: Text(
              '暂无地图数据',
              style: FgText.regular(fontSize: FgType.small, color: Palette.muted),
            ),
          );
        }
        final maxTotal = _CommunityLeaderboardPageState._maxTotal(
          rows,
          _mapSegments,
        );
        return FgScrollFade(
          controller: _mapScroll,
          builder: (controller) => ListView.builder(
            controller: controller,
            physics: const FgScrollPhysics(),
            itemCount: rows.length,
            itemExtent: CommunityLeaderboardPage._rowHeight,
            itemBuilder: (context, index) => _LeaderRow(
              row: rows[index],
              segments: _CommunityLeaderboardPageState._segments(
                rows[index],
                _mapSegments,
                maxTotal,
              ),
              kind: _DetailKind.map,
            ),
          ),
        );
      },
    );
  }
}

class _RowBoard extends StatefulWidget {
  const _RowBoard({
    required this.notifier,
    required this.empty,
    required this.kind,
    required this.spec,
  });

  final ValueNotifier<List<LeaderboardRow>> notifier;
  final String empty;
  final _DetailKind kind;
  final List<_SegmentSpec> spec;

  @override
  State<_RowBoard> createState() => _RowBoardState();
}

class _RowBoardState extends State<_RowBoard> {
  final FgScrollController _scroll = FgScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<List<LeaderboardRow>>(
        valueListenable: widget.notifier,
        builder: (context, rows, _) {
          if (rows.isEmpty) {
            return Center(
              child: Text(
                widget.empty,
                style: FgText.regular(fontSize: FgType.small, color: Palette.muted),
              ),
            );
          }
          final maxTotal =
              _CommunityLeaderboardPageState._maxTotal(rows, widget.spec);
          return FgScrollFade(
            controller: _scroll,
            builder: (controller) => ListView.builder(
              controller: controller,
              physics: const FgScrollPhysics(),
              itemCount: rows.length,
              itemExtent: CommunityLeaderboardPage._rowHeight,
              itemBuilder: (context, index) => _LeaderRow(
                row: rows[index],
                segments: _CommunityLeaderboardPageState._segments(
                  rows[index],
                  widget.spec,
                  maxTotal,
                ),
                kind: widget.kind,
              ),
            ),
          );
        },
      );
}

class _Card extends StatelessWidget {
  const _Card({required this.title, required this.width, required this.child});

  final String title;
  final double width;
  final Widget child;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: width,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(CommunityLeaderboardPage.radius),
          child: Container(
            color: Palette.chatWhiteGlass,
            padding: const EdgeInsets.all(FgSpacing.gap),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // 标题占 1 格高，文本垂直居中；与柱形图之间留 1 间距。
                SizedBox(
                  height: CommunityLeaderboardPage._headerHeight,
                  child: Center(
                    child: Text(
                      title,
                      style: FgText.regular(
                        fontSize: FgType.medium,
                        color: Palette.text,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: FgSpacing.gap),
                Expanded(child: child),
              ],
            ),
          ),
        ),
      );
}

class _LeaderRow extends StatelessWidget {
  const _LeaderRow({
    required this.row,
    required this.segments,
    required this.kind,
  });

  final LeaderboardRow row;
  final List<_BarSegment> segments;
  final _DetailKind kind;

  @override
  Widget build(BuildContext context) {
    final detail = _CommunityLeaderboardPageState._detailText(row, kind);
    return MouseRegion(
      // 不画 hover 高亮，只把该行明细送到 app 窗口左下角信息条。
      onEnter: detail.isEmpty
          ? null
          : (_) => CommunityLeaderboardStore.hoverDetail.value = detail,
      onExit: detail.isEmpty
          ? null
          : (_) {
              if (CommunityLeaderboardStore.hoverDetail.value == detail) {
                CommunityLeaderboardStore.hoverDetail.value = '';
              }
            },
      child: _body(),
    );
  }

  Widget _body() => Stack(
        fit: StackFit.expand,
        children: [
          // 分块宽度 = 该指标积分 / 本榜最大总积分 × 满宽；整条按实际使用
          // 宽度左对齐并裁圆角。单块不单独隐藏，只有整条不足 10px 才隐藏。
          if (segments.isNotEmpty)
            Positioned(
              left: 4,
              right: 4,
              top: 3,
              bottom: 3,
              child: LayoutBuilder(
                builder: (context, box) {
                  final total = box.maxWidth;
                  final widths = <double>[
                    for (final item in segments) total * item.share,
                  ];
                  var used = widths.fold<double>(
                    0,
                    (previous, width) => previous + width,
                  );
                  if (used > total && used > 0) {
                    final scale = total / used;
                    for (var i = 0; i < widths.length; i++) {
                      widths[i] *= scale;
                    }
                    used = total;
                  }
                  if (used < 10) return const SizedBox.shrink();

                  // 段宽规整，保证每段都可见：
                  //  1) 极短段（<minVisible 像素）直接忽略，不参与拼接；
                  //  2) 太短段补足到 targetMin，缺口从最宽的段依次挤占，
                  //     总宽 used 不变，条长仍随总积分单调递减。
                  const minVisible = 3.0; // 极短阈值（像素）
                  const minWorkable = 14.0; // 每段至少这么宽才看得出颜色

                  for (var i = 0; i < widths.length; i++) {
                    if (widths[i] < minVisible) widths[i] = 0;
                  }
                  used = widths.fold<double>(
                    0,
                    (previous, width) => previous + width,
                  );
                  if (used < 10) return const SizedBox.shrink();
                  final active = <int>[
                    for (var i = 0; i < widths.length; i++)
                      if (widths[i] > 0) i,
                  ];
                  if (active.isEmpty) return const SizedBox.shrink();

                  // 空间足够时补足到 minWorkable；不足则整体下调到 used/n，
                  // 保证所有段都放得下（n*targetMin <= used）。
                  final targetMin = math.min(minWorkable, used / active.length);
                  for (final i in active) {
                    if (widths[i] < targetMin) widths[i] = targetMin;
                  }
                  // 补足后若超出 used，从最宽的段依次扣回（不低于 targetMin）。
                  var excess =
                      active.fold<double>(0, (sum, i) => sum + widths[i]) -
                      used;
                  while (excess > 1e-6) {
                    var donor = -1;
                    for (final i in active) {
                      if (widths[i] <= targetMin + 1e-6) continue;
                      if (donor < 0 || widths[i] > widths[donor]) donor = i;
                    }
                    if (donor < 0) break;
                    final take = math.min(excess, widths[donor] - targetMin);
                    widths[donor] -= take;
                    excess -= take;
                  }

                  // 消除浮点累计误差：最后一个有效段正好贴住整体右边界。
                  final lastActive = active.last;
                  widths[lastActive] = used -
                      active
                          .take(active.length - 1)
                          .fold<double>(0, (sum, i) => sum + widths[i]);

                  // 整条是任务条本来的灰色（Palette.chatWhiteGlass，与任务卡
                  // 横条底色一致），各段同色硬拼接，段间无白线。
                  // 只在底部 1/3 叠加一层渐变（不独占区域，仍叠在灰底上）：
                  // 从下往上，各自颜色不透明 → 透明，透明端露出灰底，
                  // 拼接处平滑、无白线。渐变区高度固定 1/3，与内容无关。
                  // Positioned 给的是紧约束：SizedBox 直接放进来会被撑满，
                  // 圆角裁在透明区、右端仍是直角；Align 才会传松约束给子级。
                  // 圆角沿用原来的小圆角 4，不做胶囊。
                  return Align(
                    alignment: Alignment.centerLeft,
                    child: SizedBox(
                      width: used,
                      height: box.maxHeight,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        clipBehavior: Clip.antiAlias,
                        child: Stack(
                          children: [
                            // 整条灰色铺底只铺一层（任务条色）。段内不再各铺
                            // 灰底——否则段宽浮点拼接时相邻段抗锯齿重叠处灰底
                            // 叠加两次（半透明叠两次更亮），形成白线。
                            Positioned.fill(
                              child: ColoredBox(color: Palette.chatWhiteGlass),
                            ),
                            // 各段只画底部 1/3 渐变层：从下往上，各自颜色
                            // 不透明 → 透明。段边界无论重叠或留缝，露出的都是
                            // 同一层灰底，颜色一致、无白线。
                            Row(
                              children: [
                                for (final i in active)
                                  SizedBox(
                                    width: widths[i],
                                    height: box.maxHeight,
                                    child: Stack(
                                      children: [
                                        Positioned(
                                          left: 0,
                                          right: 0,
                                          bottom: 0,
                                          height: box.maxHeight / 3,
                                          child: DecoratedBox(
                                            decoration: BoxDecoration(
                                              gradient: LinearGradient(
                                                begin: Alignment.bottomCenter,
                                                end: Alignment.topCenter,
                                                colors: [
                                                  Color(
                                                    (segments[i].color.value &
                                                            0x00FFFFFF) |
                                                        0xFF000000,
                                                  ),
                                                  segments[i].color.withAlpha(0),
                                                ],
                                              ),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: FgSpacing.gap / 2),
            child: Row(
              children: [
                SizedBox(
                  width: 22,
                  child: Text(
                    '${row.rank}',
                    style: FgText.regular(
                      fontSize: FgType.small,
                      color: Palette.muted,
                    ),
                  ),
                ),
                Expanded(
                  // 同数据合并行会列出全部地图名：统一按单行省略号显示，
                  // 全局 Text 默认启用 marquee，Windows 悬停时横向滚动完整内容。
                  child: Text(
                    row.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: FgText.regular(
                      fontSize: FgType.small,
                      color: Palette.text,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      );
}
