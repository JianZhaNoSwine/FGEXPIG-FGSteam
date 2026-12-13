import 'dart:math' as math;

import '../account/plugin_host.dart';
import '../activities/activity_asset_store.dart';
import '../help/app_time.dart';
import '../theme/fg_ui.dart';
import '../theme/typography.dart';

/// 时间条填充百分比（轨道只跨首末节点圆心，所以末节点为 87.5%）。
/// 同一业务日内按相邻节点日期线性插值，跨过末节点后停在末节点位置。
double activityProgress(List<ActivityStage> stages, String dayKey) {
  final count = stages.length;
  if (count == 0) return 0;
  final today = _dayNumber(dayKey);
  final days = <int>[for (final stage in stages) _dayNumber(stage.start)];
  var last = -1;
  for (var i = 0; i < count; i++) {
    if (days[i] <= today) last = i;
  }
  var progress = 100.0 / (2 * count);
  if (last >= 0) {
    progress = (last + 0.5) / count * 100;
    if (last < count - 1 && days[last + 1] > days[last]) {
      final fraction =
          (today - days[last]) / (days[last + 1] - days[last]);
      progress += math.max(0.0, math.min(1.0, fraction)) * (100.0 / count);
    }
  }
  return math.max(0.0, math.min(100.0, progress));
}

int _dayNumber(String key) {
  final day = AppTime.dayFromKey(key);
  return day.millisecondsSinceEpoch ~/ 86400000;
}

/// 活动中心的原生画布：背景图 + 遮罩 + 思维导图连接线 + 标准卡片 + 时间条。
///
/// 所有尺寸按卡片 27×15 格换算，窗口缩放时随卡片等比变化；颜色、文案、
/// 时间节点全部来自 [ActivityAsset.config]，这里不写死任何主题色。
class ActivityCanvas extends StatelessWidget {
  const ActivityCanvas({super.key, required this.asset});

  final ActivityAsset asset;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final layout = _ActivityLayout.build(asset.config, constraints.biggest);
        final theme = asset.config.theme;
        final stack = <Widget>[
          Positioned.fill(child: ColoredBox(color: theme.pageBg)),
          if (asset.background != null)
            Positioned.fill(
              child: RawImage(image: asset.background!, fit: BoxFit.cover),
            ),
          Positioned.fill(child: ColoredBox(color: theme.shade)),
          Positioned.fill(
            child: CustomPaint(
              painter: _ActivityPainter(theme: theme, layout: layout),
            ),
          ),
          for (final card in layout.cards) _buildCard(card, theme),
          for (final node in layout.nodes) _buildNode(node, theme),
        ];
        return Stack(children: stack);
      },
    );
  }

  Widget _buildCard(_ActivityCard card, ActivityTheme theme) {
    final label = SizedBox(
      height: 17,
      child: Center(
        child: Text(
          card.kind,
          translate: false,
          marquee: false,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: FgText.regular(fontSize: FgType.small, color: theme.textDark),
        ),
      ),
    );
    final value = SizedBox(
      height: 17,
      child: Center(
        child: Text(
          card.value,
          translate: false,
          marquee: false,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: FgText.regular(fontSize: FgType.small, color: theme.black),
        ),
      ),
    );

    // Positioned 必须是 Stack 的直接子节点，否则 Flutter 会丢弃该卡片。
    // 可点击卡片的鼠标手势放在 Positioned 内部，不影响定位。
    Widget content = Container(
      decoration: BoxDecoration(
        color: theme.cardBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: theme.cardBorder, width: 1),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: <Widget>[label, value],
      ),
    );
    final href = card.href;
    if (href != null && href.isNotEmpty) {
      content = MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => PluginHost.openExternal(href),
          child: content,
        ),
      );
    }
    return Positioned(
      left: card.x,
      top: card.y,
      width: card.width,
      height: card.height,
      child: content,
    );
  }

  Widget _buildNode(_TimelinePosition node, ActivityTheme theme) {
    final labelColor = node.reached ? theme.textLight : theme.secondary;
    final dateColor = node.reached ? theme.white : theme.secondary;
    return Positioned(
      left: node.left,
      top: node.top,
      width: node.width,
      height: 53,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: <Widget>[
          SizedBox(
            height: 17,
            child: Center(
              child: Text(
                node.label,
                translate: false,
                marquee: false,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: FgText.regular(fontSize: FgType.small, color: labelColor),
              ),
            ),
          ),
          const SizedBox(height: 3),
          const SizedBox(height: 13),
          const SizedBox(height: 3),
          SizedBox(
            height: 17,
            child: Center(
              child: Text(
                node.date,
                translate: false,
                marquee: false,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: FgText.regular(fontSize: FgType.small, color: dateColor),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ActivityCard {
  const _ActivityCard({
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    required this.kind,
    required this.value,
    this.href,
  });

  final double x;
  final double y;
  final double width;
  final double height;
  final String kind;
  final String value;
  final String? href;

  double get centerY => y + height / 2;
}

class _TimelinePosition {
  const _TimelinePosition({
    required this.left,
    required this.top,
    required this.width,
    required this.label,
    required this.date,
    required this.reached,
  });

  final double left;
  final double top;
  final double width;
  final String label;
  final String date;
  final bool reached;
}

class _ActivityLayout {
  _ActivityLayout._({
    required this.width,
    required this.timelineY,
    required this.cards,
    required this.connectors,
    required this.centers,
    required this.reached,
    required this.trackStart,
    required this.trackEnd,
    required this.fillEnd,
    required this.nodes,
  });

  final double width;
  final double timelineY;
  final List<_ActivityCard> cards;

  /// 仅双列（左卡片 + 右奖励）时画思维导图连接线；单列活动保持纯净。
  final bool connectors;
  final List<double> centers;
  final List<bool> reached;
  final double trackStart;
  final double trackEnd;
  final double fillEnd;
  final List<_TimelinePosition> nodes;

  static _ActivityLayout build(ActivityConfig cfg, Size size) {
    final width = size.width;
    final height = size.height;
    final unit = width / 27.0;
    final cardWidth = unit * 8;
    final cardHeight = unit * 1.5;
    final gap = unit * 0.5;
    final regionHeight = height * 0.75;
    final halfWidth = width / 2;
    final leftX = (halfWidth - cardWidth) / 2;
    final rightX = halfWidth + leftX;

    // 左半区：task 型为任务卡，link 型为带链接的投票卡，其余类型留空。
    final leftItems = <List<String>>[];
    final hrefs = <String>[];
    if (cfg.template == 'task') {
      leftItems.addAll(cfg.tasks);
    } else if (cfg.template == 'link') {
      for (final stage in cfg.timeline) {
        if (stage.link.isEmpty) continue;
        leftItems.add(<String>['任务${leftItems.length + 1}', stage.label]);
        hrefs.add(stage.link);
      }
    }

    final cards = <_ActivityCard>[
      ..._column(leftItems, leftX, regionHeight, cardWidth, cardHeight, gap, hrefs),
      ..._column(cfg.rewards, rightX, regionHeight, cardWidth, cardHeight, gap, null),
    ];

    // 时间条：最下方 1/4 区域中线（87.5% 高度），轨道只跨首末节点圆心。
    final timelineY = height * 0.875;
    final stages = cfg.timeline.where((s) => s.start.isNotEmpty).toList();
    final count = stages.length;
    final innerWidth = width * 0.86;
    final innerLeft = (width - innerWidth) / 2;
    final nodeWidth = count > 0 ? innerWidth / count : innerWidth;
    final centers = <double>[];
    for (var i = 0; i < count; i++) {
      centers.add(innerLeft + (i + 0.5) * nodeWidth);
    }

    final today = _dayNumber(AppTime.dayKey());
    final days = <int>[for (final stage in stages) _dayNumber(stage.start)];
    final progress = activityProgress(stages, AppTime.dayKey());
    final fillEnd = innerLeft + progress / 100 * innerWidth;

    final nodes = <_TimelinePosition>[];
    for (var i = 0; i < count; i++) {
      nodes.add(
        _TimelinePosition(
          left: centers[i] - nodeWidth / 2,
          top: timelineY - 26.5,
          width: nodeWidth,
          label: stages[i].label,
          date: _dateRange(stages[i]),
          reached: days[i] <= today,
        ),
      );
    }

    return _ActivityLayout._(
      width: width,
      timelineY: timelineY,
      cards: cards,
      connectors: leftItems.isNotEmpty && cfg.rewards.isNotEmpty,
      centers: centers,
      reached: nodes.map((n) => n.reached).toList(growable: false),
      trackStart: centers.isEmpty ? 0 : centers.first,
      trackEnd: centers.isEmpty ? 0 : centers.last,
      fillEnd: fillEnd,
      nodes: nodes,
    );
  }

  static List<_ActivityCard> _column(
    List<List<String>> items,
    double x,
    double regionHeight,
    double cardWidth,
    double cardHeight,
    double gap,
    List<String>? hrefs,
  ) {
    if (items.isEmpty) return const <_ActivityCard>[];
    final total = items.length * cardHeight + (items.length - 1) * gap;
    var y = (regionHeight - total) / 2;
    final result = <_ActivityCard>[];
    for (var i = 0; i < items.length; i++) {
      final pair = items[i];
      if (pair.length < 2 || pair[1].isEmpty) {
        y += cardHeight + gap;
        continue;
      }
      result.add(
        _ActivityCard(
          x: x,
          y: y,
          width: cardWidth,
          height: cardHeight,
          kind: pair[0],
          value: pair[1],
          href: hrefs != null && i < hrefs.length ? hrefs[i] : null,
        ),
      );
      y += cardHeight + gap;
    }
    return result;
  }

  static String _shortDate(String text) {
    final match = RegExp(r'^\d{4}-(\d{1,2})-(\d{1,2})').firstMatch(text);
    if (match == null) return text;
    return '${int.parse(match.group(1)!)}/${int.parse(match.group(2)!)}';
  }

  static String _dateRange(ActivityStage stage) {
    final start = _shortDate(stage.start);
    final end = _shortDate(stage.end);
    return start == end ? start : '$start~$end';
  }
}

class _ActivityPainter extends CustomPainter {
  const _ActivityPainter({required this.theme, required this.layout});

  final ActivityTheme theme;
  final _ActivityLayout layout;

  @override
  void paint(Canvas canvas, Size size) {
    _drawConnectors(canvas);
    _drawTimeline(canvas);
  }

  void _drawConnectors(Canvas canvas) {
    final cards = layout.cards;
    if (!layout.connectors || cards.isEmpty) return;
    var top = cards.first.centerY;
    var bottom = cards.first.centerY;
    for (final card in cards) {
      top = math.min(top, card.centerY);
      bottom = math.max(bottom, card.centerY);
    }
    final paint = Paint()
      ..color = theme.theme.withValues(alpha: 0.62)
      ..strokeWidth = 2;
    final middle = layout.width / 2;
    canvas.drawLine(Offset(middle, top), Offset(middle, bottom), paint);
    for (final card in cards) {
      final from = card.x < middle ? card.x + card.width : card.x;
      canvas.drawLine(
        Offset(from, card.centerY),
        Offset(middle, card.centerY),
        paint,
      );
    }
  }

  void _drawTimeline(Canvas canvas) {
    if (layout.centers.isEmpty) return;
    final y = layout.timelineY;
    final track = Paint()
      ..color = theme.white.withValues(alpha: 0.72)
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(
      Offset(layout.trackStart, y),
      Offset(layout.trackEnd, y),
      track,
    );
    if (layout.fillEnd > layout.trackStart) {
      canvas.drawLine(
        Offset(layout.trackStart, y),
        Offset(layout.fillEnd, y),
        Paint()
          ..color = theme.theme
          ..strokeWidth = 2
          ..strokeCap = StrokeCap.round,
      );
    }
    for (var i = 0; i < layout.centers.length; i++) {
      final color = layout.reached[i] ? theme.theme : theme.secondary;
      final center = Offset(layout.centers[i], y);
      canvas.drawCircle(
        center,
        6.5,
        Paint()..color = color..style = PaintingStyle.fill,
      );
      canvas.drawCircle(
        center,
        6.5,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _ActivityPainter oldDelegate) =>
      oldDelegate.theme != theme || oldDelegate.layout != layout;
}
