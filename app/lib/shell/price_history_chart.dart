import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../activities/price_history_store.dart';
import '../activities/store_detail_data.dart';
import '../help/app_time.dart';
import '../theme/grid.dart';
import '../theme/motion.dart';
import '../theme/palette.dart';
import '../theme/spacing.dart';
import '../theme/typography.dart';

/// 左列购买卡底部 3 格的历史价格城墙图（SteamDB 风格阶梯折线）。
class PriceHistoryChart extends StatefulWidget {
  const PriceHistoryChart({
    super.key,
    required this.item,
    this.axisFromWidth = false,
    this.gap = FgSpacing.gap,
  });

  final PurchaseItem item;

  /// Android 窄卡：按 PC 小窗购买卡（13.5 格宽：左右各 1.5 格 + 绘制区 10.5 格）
  /// 的比例缩放绘制区，避免折线几乎顶满整张卡。
  final bool axisFromWidth;

  /// 刻度左对齐 / 范围选择器右对齐 / 顶部与底部留白统一间距。
  final double gap;

  @override
  State<PriceHistoryChart> createState() => _PriceHistoryChartState();
}

class _PriceHistoryChartState extends State<PriceHistoryChart>
    with SingleTickerProviderStateMixin {
  /// 当前商品卡片独有的时间范围，与其余卡片互不影响。
  late final ValueNotifier<String> _range = PriceHistoryStore.rangeFor(
    activityId: widget.item.activityId,
    kind: widget.item.isDlc ? 'dlc' : 'version',
    name: widget.item.versionName,
  );

  late final String _ownerKey = PriceHistoryStore.itemKey(
    activityId: widget.item.activityId,
    kind: widget.item.isDlc ? 'dlc' : 'version',
    name: widget.item.versionName,
  );

  /// 仅当前拥有竖线的卡片返回非空横坐标，保证全页最多一条竖线。
  double? get _hoverX => PriceHistoryStore.hoverOwner.value == _ownerKey
      ? PriceHistoryStore.hoverX.value
      : null;

  void _setHover(double? x) {
    if (x == null) {
      if (PriceHistoryStore.hoverOwner.value == _ownerKey) {
        PriceHistoryStore.hoverOwner.value = null;
        PriceHistoryStore.hoverX.value = null;
        PriceHistoryStore.hoverDetail.value = '';
        PriceHistoryStore.hoverFields.value = const <String>[];
      }
      return;
    }
    PriceHistoryStore.hoverOwner.value = _ownerKey;
    PriceHistoryStore.hoverX.value = x;
  }
  Size _lastSize = Size.zero;
  _ChartData? _currentData;
  double _animProgress = 1;

  late final AnimationController _rangeAnim = AnimationController(
    vsync: this,
    duration: FgMotion.of(320),
  )..addListener(() {
      if (mounted) setState(() => _animProgress = _rangeAnim.value);
    });

  @override
  void initState() {
    super.initState();
    _range.addListener(_onRangeChanged);
    PriceHistoryStore.expanded.addListener(_onExpandedChanged);
  }

  void _onRangeChanged() {
    _currentData = _data(_lastSize);
    _rangeAnim.value = 0;
    _rangeAnim.forward();
  }

  void _onExpandedChanged() {
    if (!PriceHistoryStore.expanded.value) _setHover(null);
  }

  @override
  void dispose() {
    _range.removeListener(_onRangeChanged);
    PriceHistoryStore.expanded.removeListener(_onExpandedChanged);
    _rangeAnim.dispose();
    PriceHistoryStore.hoverDetail.value = '';
      PriceHistoryStore.hoverFields.value = const <String>[];
    super.dispose();
  }

  _ChartData? _data(Size size) {
    if (size.width <= 0 || size.height <= 0) return null;
    _lastSize = size;
    return _currentData = _ChartData(
      size: size,
      entries: PriceHistoryStore.forItem(
        activityId: widget.item.activityId,
        kind: widget.item.isDlc ? 'dlc' : 'version',
        name: widget.item.versionName,
      ),
      originalPrice: num.tryParse(widget.item.price.trim())?.toDouble() ?? 0,
      releaseDate: StoreDetailData.releaseDate.value,
      ownedDate: PriceHistoryStore.ownedDate(
        widget.item.activityId,
        widget.item.versionName,
      ),
      range: _range.value,
      axisFromWidth: widget.axisFromWidth,
      gap: widget.gap,
    );
  }

  /// 移动端点击 / 拖动折线图：出现并实时移动竖线及信息区四数据。
  void _handlePointer(_ChartData data, Offset pos) {
    if (!PriceHistoryStore.expanded.value) return;
    if (pos.dx < data.originX ||
        pos.dx > data.originX + data.axisWidth ||
        pos.dy < data.topY ||
        pos.dy > data.originY) {
      return;
    }
    final x = pos.dx;
    if (_hoverX == x) return;
    _setHover(x);
    _updateHoverDetail(data, x);
  }

  void _updateHoverDetail(_ChartData data, double x) {
    if (data.originalPrice <= 0) {
      PriceHistoryStore.hoverDetail.value = '';
      PriceHistoryStore.hoverFields.value = const <String>[];
      return;
    }
    final lineX = data.resolveHoverX(x);
    final day = data.dayOf(lineX);
    final price = data.priceAt(day);
    final discount = ((1 - price / data.originalPrice) * 100).round();
    final original = '￥${data.originalPrice.toStringAsFixed(2)}';
    final current = '￥${price.toStringAsFixed(2)}';
    final discountText = '${discount > 0 ? '-$discount%' : '0%'}';
    PriceHistoryStore.hoverDetail.value =
        '日期：${AppTime.keyOf(day)}，原价：$original，'
        '价格：$current，'
        '折扣：$discountText';
    PriceHistoryStore.hoverFields.value =
        <String>[AppTime.keyOf(day), original, current, discountText];
  }

  Widget _rangeSwitcher(_ChartData data) {
    const items = ['ALL', '2Y', '1Y', '6M'];
    final rowHeight = FgType.tiny * 1.4;
    return Stack(
      children: List<Widget>.generate(items.length, (i) {
        final key = items[i];
        final y = data.originY - data.axisHeight * (4 - i) / 4;
        return Positioned(
          right: data.gap,
          top: y - rowHeight / 2,
          width: FgGrid.cell * 2,
          height: rowHeight,
          child: Align(
            alignment: Alignment.centerRight,
            child: MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => _range.value = key,
                child: Text(
                  key,
                  maxLines: 1,
                  overflow: TextOverflow.visible,
                  textAlign: TextAlign.right,
                  style: FgText.regular(
                    fontSize: FgType.tiny,
                    color: _range.value == key ? Palette.accent : Palette.text,
                  ),
                ),
              ),
            ),
          ),
        );
      }),
    );
  }

  @override
  Widget build(BuildContext context) =>
      ValueListenableBuilder<String?>(
        valueListenable: PriceHistoryStore.hoverOwner,
        builder: (context, _, __) => ValueListenableBuilder<double?>(
          valueListenable: PriceHistoryStore.hoverX,
          builder: (context, __, ___) => _buildChart(),
        ),
      );

  Widget _buildChart() =>
      ValueListenableBuilder<List<PriceHistoryEntry>>(
        valueListenable: PriceHistoryStore.entries,
        builder: (context, _, __) => ValueListenableBuilder<Map<String, DateTime>>(
          valueListenable: PriceHistoryStore.ownedAt,
          builder: (context, _, __) => ValueListenableBuilder<String>(
            valueListenable: _range,
            builder: (context, _, __) => LayoutBuilder(
              builder: (context, constraints) {
                final data = _data(constraints.biggest);
                if (data == null) return const SizedBox.shrink();
                return Stack(
                  fit: StackFit.expand,
                  children: [
                    // 纵向手势在本组件内被消费，避免手指抖动带动外层 ListView 滚动。
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onVerticalDragStart: (_) {},
                      onVerticalDragUpdate: (_) {},
                      onVerticalDragEnd: (_) {},
                      onVerticalDragCancel: () {},
                      child: Listener(
                      onPointerDown: (event) =>
                          _handlePointer(data, event.localPosition),
                      onPointerMove: (event) {
                        // 触摸拖动（buttons != 0）实时移线；鼠标悬停由 MouseRegion 处理。
                        if (event.buttons != 0) {
                          _handlePointer(data, event.localPosition);
                        }
                      },
                      child: MouseRegion(
                      onHover: (event) {
                        // 折扣折线未开启时绝不写入左下角悬停明细。
                        if (!PriceHistoryStore.expanded.value) {
                          _setHover(null);
                          return;
                        }
                        final pos = event.localPosition;
                        // 触发区严格限制在坐标轴矩形内
                        if (pos.dx < data.originX ||
                            pos.dx > data.originX + data.axisWidth ||
                            pos.dy < data.topY ||
                            pos.dy > data.originY) {
                          _setHover(null);
                          return;
                        }
                        final x = pos.dx;
                        if (_hoverX == x) return;
                        _setHover(x);
                        _updateHoverDetail(data, x);
                      },
                      onExit: (_) => _setHover(null),
                      child: CustomPaint(
                        painter: _PriceHistoryPainter(
                          data: data,
                          hoverX: _hoverX,
                          progress: _animProgress,
                        ),
                        child: const SizedBox.expand(),
                      ),
                      ),
                      ),
                    ),
                    _rangeSwitcher(data),
                  ],
                );
              },
            ),
          ),
        ),
      );
}

/// 折线图几何与价格计算的唯一来源（State / Painter 共用）。
class _ChartData {
  _ChartData({
    required this.size,
    required this.entries,
    required this.originalPrice,
    required this.releaseDate,
    required this.ownedDate,
    required this.range,
    required this.axisFromWidth,
    required this.gap,
  });

  static final DateTime _earliest = DateTime.utc(2026, 12, 7);

  final Size size;
  final List<PriceHistoryEntry> entries;
  final double originalPrice;
  final DateTime? releaseDate;
  final DateTime? ownedDate;
  final String range;
  final bool axisFromWidth;
  final double gap;

  static double _tinyLabelHeight() {
    final painter = TextPainter(
      text: TextSpan(
        text: '￥1.98',
        style: FgText.regular(fontSize: FgType.tiny),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    return painter.height;
  }

  /// PC 小窗购买卡基准：13.5 格 = 左 1.5 格 + 绘制区 10.5 格 + 右 1.5 格，
  /// 绘制区占 10.5 / 13.5 = 77.8%，左右各留 11.1%。
  late final originX = axisFromWidth
      ? size.width * (1.5 / 13.5)
      : FgGrid.cell * 1.5;
  // y 轴固定 2 格，与 PC 完全一致，禁止为留白压矮折线图。
  late final axisHeight = FgGrid.cell * 2;
  /// Android：最高刻度上边界距购买按钮 [gap]；PC 维持原几何。
  late final double topY = axisFromWidth
      ? gap + _tinyLabelHeight() - FgType.tiny * 0.6
      : originY - axisHeight;
  late final double originY = axisFromWidth
      ? topY + axisHeight
      : size.height - FgGrid.cell;
  late final axisWidth = axisFromWidth
      ? size.width * (10.5 / 13.5)
      : FgGrid.cell * 10.5;
  late final end = AppTime.businessDay();
  late final start = _computeStart();

  DateTime _computeStart() {
    var s = releaseDate != null && releaseDate!.isAfter(_earliest)
        ? releaseDate!
        : _earliest;
    DateTime? cutoff;
    switch (range) {
      case '2Y':
        cutoff = DateTime.utc(end.year - 2, end.month, end.day);
      case '1Y':
        cutoff = DateTime.utc(end.year - 1, end.month, end.day);
      case '6M':
        cutoff = DateTime.utc(end.year, end.month - 6, end.day);
    }
    if (cutoff != null && cutoff.isAfter(s)) s = cutoff;
    return s;
  }
  late final totalDays =
      end.isAfter(start) ? end.difference(start).inDays : 1;
  late final effectiveEnd =
      end.isAfter(start) ? end : start.add(const Duration(days: 1));

  double priceAt(DateTime day) {
    if (originalPrice <= 0) return 0;
    var discount = 0;
    for (final e in entries) {
      if (!day.isBefore(e.startDate) && !day.isAfter(e.endDate)) {
        discount = e.discount;
      }
    }
    return originalPrice * (1 - discount / 100.0);
  }

  double xOf(DateTime day) =>
      originX + axisWidth * day.difference(start).inDays / totalDays;

  double yOf(double price) =>
      originY -
      axisHeight * (originalPrice > 0 ? (price / originalPrice).clamp(0.0, 1.0) : 0.0);

  DateTime dayOf(double x) {
    final days = ((x - originX) / axisWidth * totalDays)
        .round()
        .clamp(0, totalDays)
        .toInt();
    return start.add(Duration(days: days));
  }

  /// 严格城墙顶点：价格跳变先水平再垂直，渐变与折线共用。
  late final List<Offset> vertices = _buildVertices();

  List<Offset> _buildVertices() {
    if (originalPrice <= 0) return const <Offset>[];
    final candidates = <DateTime>{start, effectiveEnd};
    for (final e in entries) {
      if (e.endDate.isBefore(start) || e.startDate.isAfter(effectiveEnd)) continue;
      final s = e.startDate.isBefore(start) ? start : e.startDate;
      final next = e.endDate.add(const Duration(days: 1));
      final stop = next.isAfter(effectiveEnd) ? effectiveEnd : next;
      candidates.add(s);
      candidates.add(stop);
    }
    final days = candidates.toList()..sort();
    final points = <Offset>[];
    for (final day in days) {
      final point = Offset(xOf(day), yOf(priceAt(day)));
      if (points.isNotEmpty && (points.last.dy - point.dy).abs() < 0.01) {
        continue;
      }
      points.add(point);
    }
    final endPoint = Offset(xOf(effectiveEnd), yOf(priceAt(effectiveEnd)));
    if (points.isEmpty) {
      points.add(Offset(originX, yOf(originalPrice)));
    }
    if (points.last.dx < endPoint.dx - 0.01) {
      points.add(Offset(endPoint.dx, points.last.dy));
      points.add(endPoint);
    }
    final out = <Offset>[points.first];
    for (var i = 1; i < points.length; i++) {
      final prev = points[i - 1];
      final curr = points[i];
      if ((prev.dy - curr.dy).abs() > 0.01) {
        out.add(Offset(curr.dx, prev.dy));
      }
      out.add(curr);
    }
    return List<Offset>.unmodifiable(out);
  }

  /// 入库标记日：预购买（发行日前入库）归到发行日/图起点。
  DateTime? get ownedMarkerDay {
    final owned = ownedDate;
    if (owned == null) return null;
    if (owned.isBefore(start)) return start;
    if (owned.isAfter(effectiveEnd)) return effectiveEnd;
    return owned;
  }

  /// 白线吸附目标：起点/终点 + 价格变更阶梯处 + 入库粉色圆点处。
  late final List<double> snapTargets = _buildSnapTargets();

  List<double> _buildSnapTargets() {
    final targets = <double>[originX, originX + axisWidth];
    for (var i = 1; i < vertices.length; i++) {
      if ((vertices[i].dy - vertices[i - 1].dy).abs() > 0.01) {
        targets.add(vertices[i].dx);
      }
    }
    final owned = ownedMarkerDay;
    if (owned != null) targets.add(xOf(owned));
    return List<double>.unmodifiable(targets);
  }

  /// 0.5 格宽（±0.25 格）吸附区；命中则返回阶梯/圆点 x，否则返回鼠标 x。
  double resolveHoverX(double rawX) {
    const zoneHalf = FgGrid.cell * 0.25;
    var best = rawX;
    var bestDist = zoneHalf + 0.01;
    for (final target in snapTargets) {
      final dist = (rawX - target).abs();
      if (dist <= zoneHalf && dist < bestDist) {
        bestDist = dist;
        best = target;
      }
    }
    return best.clamp(originX, originX + axisWidth);
  }
}

class _PriceHistoryPainter extends CustomPainter {
  const _PriceHistoryPainter({
    required this.data,
    required this.hoverX,
    this.progress = 1,
  });

  final _ChartData? data;
  final double? hoverX;

  /// 范围切换动画进度：0→1；旧图淡出、新图从左至右擦写出现。
  final double progress;

  static Color _faded(Color color, double fade) =>
      color.withValues(alpha: color.a * fade);

  static String _formatPrice(double value) {
    final rounded = value.roundToDouble();
    final text = rounded == value
        ? value.toInt().toString()
        : value.toStringAsFixed(2).replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
    return '¥$text';
  }

  void _drawLabel(
    Canvas canvas, {
    required Size size,
    required String text,
    required Offset offset,
    required TextAlign align,
    required double bottom,
    double fade = 1,
  }) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: FgText.regular(
          fontSize: FgType.tiny,
          color: _faded(Palette.muted, fade),
        ),
      ),
      textAlign: align,
      textDirection: TextDirection.ltr,
    )..layout();
    final dx = align == TextAlign.left
        ? offset.dx
        : (offset.dx - painter.width / 2).clamp(
            FgSpacing.gap,
            size.width - FgSpacing.gap - painter.width,
          );
    final dy = (bottom - painter.height).clamp(0.0, size.height - painter.height);
    painter.paint(canvas, Offset(dx, dy));
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (data != null) {
      _paintChart(canvas, size, data!, wipe: progress, hoverX: hoverX);
    }
  }

  void _paintChart(
    Canvas canvas,
    Size size,
    _ChartData d, {
    required double wipe,
    required double? hoverX,
  }) {
    const fade = 1.0;
    canvas.save();
    if (wipe < 1) {
      canvas.clipRect(
        Rect.fromLTWH(0, 0, d.originX + d.axisWidth * wipe, size.height),
      );
    }
    final originX = d.originX;
    final originY = d.originY;
    final axisHeight = d.axisHeight;
    final axisWidth = d.axisWidth;
    final topY = d.topY;

    final axisPaint = Paint()
      ..color = _faded(Palette.text, fade)
      ..strokeWidth = 1.5
      ..strokeCap = StrokeCap.round;
    final gridPaint = Paint()
      ..color = _faded(Palette.muted, fade)
      ..strokeWidth = 1
      ..strokeCap = StrokeCap.butt;
    final linePaint = Paint()
      ..color = _faded(Palette.accent, fade)
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;

    // 垂直方向 4 等分虚线（次要色）
    const dash = 4.0;
    const gap = 4.0;
    for (var k = 1; k <= 4; k++) {
      final y = originY - axisHeight * k / 4;
      for (var x = originX; x < originX + axisWidth; x += dash + gap) {
        canvas.drawLine(
          Offset(x, y),
          Offset(math.min(x + dash, originX + axisWidth), y),
          gridPaint,
        );
      }
    }

    // 线下渐变（更透明的粉色起点），严格按城墙顶点分界，先画渐变不覆盖折线
    if (d.vertices.length >= 2) {
      final fillPaint = Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Palette.accent.withValues(alpha: 0x44 * fade),
            Palette.accent.withValues(alpha: 0),
          ],
        ).createShader(Rect.fromLTRB(originX, topY, originX + axisWidth, originY));
      final area = Path()
        ..moveTo(d.vertices.first.dx, originY)
        ..lineTo(d.vertices.first.dx, d.vertices.first.dy);
      for (var i = 1; i < d.vertices.length; i++) {
        area.lineTo(d.vertices[i].dx, d.vertices[i].dy);
      }
      area
        ..lineTo(d.vertices.last.dx, originY)
        ..close();
      canvas.drawPath(area, fillPaint);
    }

    // 粉色城墙折线
    if (d.vertices.length >= 2) {
      final line = Path()..moveTo(d.vertices.first.dx, d.vertices.first.dy);
      for (var i = 1; i < d.vertices.length; i++) {
        line.lineTo(d.vertices[i].dx, d.vertices[i].dy);
      }
      canvas.drawPath(line, linePaint);
    }

    // 擦写裁剪仅作用于折线与渐变；坐标轴、原点、标记与标签固定不参与动画。
    canvas.restore();

    // y 轴先画，购买日期粉线/圆点随后画，从而盖过 y 轴。
    canvas.drawLine(Offset(originX, originY), Offset(originX, topY), axisPaint);

    // 251 入库日期：折线上粉色圆点 + 向下粉色直线到 x 轴（预购买归到发行日）
    final owned = d.ownedMarkerDay;
    if (owned != null && d.originalPrice > 0) {
      final x = d.xOf(owned);
      final y = d.yOf(d.priceAt(owned));
      canvas.drawLine(Offset(x, y), Offset(x, originY), linePaint);
      canvas.drawCircle(
        Offset(x, y),
        4,
        Paint()..color = _faded(Palette.accent, fade)..style = PaintingStyle.fill,
      );
    }

    // x 轴与原点最高优先级，盖过购买日期粉线
    canvas.drawLine(
      Offset(originX, originY),
      Offset(originX + axisWidth, originY),
      axisPaint,
    );

    // 鼠标悬停白色竖线（吸附到起点/终点/阶梯/粉色圆点）
    final hx = hoverX;
    if (hx != null) {
      final x = d.resolveHoverX(hx);
      canvas.drawLine(
        Offset(x, topY),
        Offset(x, originY),
        Paint()
          ..color = _faded(const Color(0xCCFFFFFF), fade)
          ..strokeWidth = 1,
      );
    }

    // 原点圆点：最高优先级，不被任何线覆盖
    canvas.drawCircle(
      Offset(originX, originY),
      3.5,
      Paint()..color = _faded(Palette.text, fade)..style = PaintingStyle.fill,
    );

    // 极小字号次要色标签
    if (d.originalPrice > 0) {
      for (var k = 1; k <= 4; k++) {
        final y = originY - axisHeight * k / 4;
        _drawLabel(
          canvas,
          size: size,
          text: _formatPrice(d.originalPrice * k / 4),
          offset: Offset(d.gap, y),
          align: TextAlign.left,
          bottom: y + FgType.tiny * 0.6,
          fade: fade,
        );
      }
    }
    for (var k = 0; k < 4; k++) {
      final day = d.start.add(
        Duration(days: (d.effectiveEnd.difference(d.start).inDays * k / 3).round()),
      );
      _drawLabel(
        canvas,
        size: size,
        text: AppTime.keyOf(day).substring(5),
        offset: Offset(d.xOf(day), 0),
        align: TextAlign.center,
        bottom: size.height - d.gap,
        fade: fade,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _PriceHistoryPainter old) =>
      old.data != data ||
      old.hoverX != hoverX ||
      old.progress != progress;
}
