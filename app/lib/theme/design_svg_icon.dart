import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// 设计稿 SVG 图标：直接吃 viewBox 1024 的 path d 字符串，不引入 SVG 依赖。
/// 解析器支持 M/mL/H/h/V/v/C/c/A/a/Z/z；路径按自身实际边界等比缩放并居中，
/// 保证不同图标在同样大小的圆钮里视觉墨迹尺寸一致。
class DesignSvgIcon extends StatelessWidget {
  const DesignSvgIcon({
    super.key,
    required this.path,
    required this.color,
    required this.size,
  });

  final String path;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) => CustomPaint(
        size: Size.square(size),
        painter: DesignSvgIconPainter(path: path, color: color),
      );
}

class DesignSvgIconPainter extends CustomPainter {
  const DesignSvgIconPainter({required this.path, required this.color});

  final String path;
  final Color color;

  static final RegExp _tokens = RegExp(
    r'[MmLlHhVvCcSsAaZz]|[-+]?(?:\d+\.?\d*|\.\d+)(?:[eE][-+]?\d+)?',
  );
  static final Map<String, Path> _cache = {};

  @override
  void paint(Canvas canvas, Size size) {
    final parsed = _cache.putIfAbsent(path, () => parseDesignSvgPath(path));
    final bounds = parsed.getBounds();
    final side = math.max(bounds.width, bounds.height);
    if (side <= 0) return;
    final scale = size.shortestSide * 0.8 / side;
    canvas.save();
    canvas.translate(
      size.width / 2 - (bounds.left + bounds.width / 2) * scale,
      size.height / 2 - (bounds.top + bounds.height / 2) * scale,
    );
    canvas.scale(scale);
    canvas.drawPath(parsed, Paint()..color = color);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant DesignSvgIconPainter old) =>
      old.path != path || old.color != color;
}

/// SVG A/a 是端点参数椭圆弧；Flutter Path 只支持中心参数圆弧，
/// 所以先按 SVG 规范换算成圆心与起止角，再按 10 度一段采样成折线。
void _appendSvgArc(
  Path path,
  double x1,
  double y1,
  double rx,
  double ry,
  double rotation,
  bool largeArc,
  bool sweep,
  double x2,
  double y2,
) {
  if (rx == 0 || ry == 0 || (x1 == x2 && y1 == y2)) {
    path.lineTo(x2, y2);
    return;
  }
  rx = rx.abs();
  ry = ry.abs();
  final phi = rotation * math.pi / 180.0;
  final cosPhi = math.cos(phi);
  final sinPhi = math.sin(phi);
  final dx = (x1 - x2) / 2.0;
  final dy = (y1 - y2) / 2.0;
  var x1p = cosPhi * dx + sinPhi * dy;
  var y1p = -sinPhi * dx + cosPhi * dy;

  final lambda = (x1p * x1p) / (rx * rx) + (y1p * y1p) / (ry * ry);
  if (lambda > 1) {
    final scale = math.sqrt(lambda);
    rx *= scale;
    ry *= scale;
  }

  final numerator = rx * rx * ry * ry -
      rx * rx * y1p * y1p -
      ry * ry * x1p * x1p;
  final denominator = rx * rx * y1p * y1p + ry * ry * x1p * x1p;
  final sign = largeArc != sweep ? 1.0 : -1.0;
  final coef = denominator == 0
      ? 0.0
      : sign * math.sqrt(math.max(0.0, numerator / denominator));
  final cxp = coef * rx * y1p / ry;
  final cyp = -coef * ry * x1p / rx;
  final cx = cosPhi * cxp - sinPhi * cyp + (x1 + x2) / 2.0;
  final cy = sinPhi * cxp + cosPhi * cyp + (y1 + y2) / 2.0;

  final ux = (x1p - cxp) / rx;
  final uy = (y1p - cyp) / ry;
  final vx = (-x1p - cxp) / rx;
  final vy = (-y1p - cyp) / ry;
  final theta1 = math.atan2(uy, ux);
  var delta = math.atan2(
    ux * vy - uy * vx,
    ux * vx + uy * vy,
  );
  if (!sweep && delta > 0) {
    delta -= 2 * math.pi;
  } else if (sweep && delta < 0) {
    delta += 2 * math.pi;
  }
  final steps = math.max(2, (delta.abs() / (math.pi / 18.0)).ceil());
  for (var i = 1; i <= steps; i++) {
    final theta = theta1 + delta * i / steps;
    final ct = math.cos(theta);
    final st = math.sin(theta);
    final px = cx + rx * ct * cosPhi - ry * st * sinPhi;
    final py = cy + rx * ct * sinPhi + ry * st * cosPhi;
    path.lineTo(px, py);
  }
}

Path parseDesignSvgPath(String d) {
  final tokens = DesignSvgIconPainter._tokens
      .allMatches(d)
      .map((m) => m.group(0)!)
      .toList();
  final path = Path();
  var index = 0;
  var command = '';
  var x = 0.0;
  var y = 0.0;
  var startX = 0.0;
  var startY = 0.0;
  // S/s（平滑三次贝塞尔）的第一个控制点是上一段 C/c/S/s 第二控制点关于
  // 当前点的镜像；若前一条命令不是三次曲线，则第一个控制点就是当前点。
  var lastCubicC2x = 0.0;
  var lastCubicC2y = 0.0;
  var lastWasCubic = false;

  bool isCommand(String token) =>
      token.length == 1 && 'MmLlHhVvCcSsAaZz'.contains(token);

  double? nextNumber() {
    if (index >= tokens.length || isCommand(tokens[index])) return null;
    return double.parse(tokens[index++]);
  }

  while (index < tokens.length) {
    final token = tokens[index];
    if (isCommand(token)) {
      command = token;
      index++;
    }
    final previousWasCubic = lastWasCubic;
    lastWasCubic = false;
    switch (command) {
      case 'M':
      case 'm':
        final dx = nextNumber();
        final dy = nextNumber();
        if (dx == null || dy == null) break;
        if (command == 'm') {
          x += dx;
          y += dy;
        } else {
          x = dx;
          y = dy;
        }
        path.moveTo(x, y);
        startX = x;
        startY = y;
        command = command == 'M' ? 'L' : 'l';
        break;
      case 'L':
      case 'l':
        final lineDx = nextNumber();
        final lineDy = nextNumber();
        if (lineDx == null || lineDy == null) break;
        if (command == 'l') {
          x += lineDx;
          y += lineDy;
        } else {
          x = lineDx;
          y = lineDy;
        }
        path.lineTo(x, y);
        break;
      case 'H':
        final h = nextNumber();
        if (h == null) break;
        x = h;
        path.lineTo(x, y);
        break;
      case 'h':
        final deltaH = nextNumber();
        if (deltaH == null) break;
        x += deltaH;
        path.lineTo(x, y);
        break;
      case 'V':
        final v = nextNumber();
        if (v == null) break;
        y = v;
        path.lineTo(x, y);
        break;
      case 'v':
        final deltaV = nextNumber();
        if (deltaV == null) break;
        y += deltaV;
        path.lineTo(x, y);
        break;
      case 'C':
      case 'c':
        final c1x = nextNumber();
        final c1y = nextNumber();
        final c2x = nextNumber();
        final c2y = nextNumber();
        final endX = nextNumber();
        final endY = nextNumber();
        if (c1x == null ||
            c1y == null ||
            c2x == null ||
            c2y == null ||
            endX == null ||
            endY == null) {
          break;
        }
        final relative = command == 'c';
        final ax = relative ? x + c1x : c1x;
        final ay = relative ? y + c1y : c1y;
        final bx = relative ? x + c2x : c2x;
        final by = relative ? y + c2y : c2y;
        final ex = relative ? x + endX : endX;
        final ey = relative ? y + endY : endY;
        path.cubicTo(ax, ay, bx, by, ex, ey);
        x = ex;
        y = ey;
        lastCubicC2x = bx;
        lastCubicC2y = by;
        lastWasCubic = true;
        break;
      case 'S':
      case 's':
        final sc2x = nextNumber();
        final sc2y = nextNumber();
        final sendX = nextNumber();
        final sendY = nextNumber();
        if (sc2x == null || sc2y == null || sendX == null || sendY == null) {
          break;
        }
        final sRelative = command == 's';
        final sax = previousWasCubic ? 2 * x - lastCubicC2x : x;
        final say = previousWasCubic ? 2 * y - lastCubicC2y : y;
        final sbx = sRelative ? x + sc2x : sc2x;
        final sby = sRelative ? y + sc2y : sc2y;
        final sex = sRelative ? x + sendX : sendX;
        final sey = sRelative ? y + sendY : sendY;
        path.cubicTo(sax, say, sbx, sby, sex, sey);
        x = sex;
        y = sey;
        lastCubicC2x = sbx;
        lastCubicC2y = sby;
        lastWasCubic = true;
        break;
      case 'A':
      case 'a':
        final arcRx = nextNumber();
        final arcRy = nextNumber();
        final rotation = nextNumber();
        final large = nextNumber();
        final sweep = nextNumber();
        final arcX = nextNumber();
        final arcY = nextNumber();
        if (arcRx == null ||
            arcRy == null ||
            rotation == null ||
            large == null ||
            sweep == null ||
            arcX == null ||
            arcY == null) {
          break;
        }
        final endX = command == 'a' ? x + arcX : arcX;
        final endY = command == 'a' ? y + arcY : arcY;
        _appendSvgArc(path, x, y, arcRx, arcRy, rotation, large != 0,
            sweep != 0, endX, endY);
        x = endX;
        y = endY;
        break;
      case 'Z':
      case 'z':
        path.close();
        x = startX;
        y = startY;
        break;
      default:
        throw FormatException('Unsupported SVG path command: $command');
    }
  }
  return path;
}
