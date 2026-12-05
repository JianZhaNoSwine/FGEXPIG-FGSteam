import '../theme/fg_ui.dart';
import '../theme/palette.dart';

/// 地图列表展开箭头同款 chevron：16×16、Palette.text、2px 圆头描边。
/// 右键菜单的下级标记与地图列表必须完全一致，统一从这里取用。
class FgChevronIcon extends StatelessWidget {
  const FgChevronIcon({super.key, this.quarterTurns = 0});

  /// 顺时针 1/4 圈数：地图列表默认 0（尖角朝上，展开态由外层 AnimatedRotation
  /// 再转半圈朝下）；右键菜单下级标记传 1，顺时针转 90° 变成向右的「>」。
  final int quarterTurns;

  @override
  Widget build(BuildContext context) => RotatedBox(
    quarterTurns: quarterTurns,
    child: const CustomPaint(size: Size.square(16), painter: _ChevronPainter()),
  );
}

class _ChevronPainter extends CustomPainter {
  const _ChevronPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Palette.text
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;
    final path = Path()
      ..moveTo(size.width * 0.25, size.height * 0.65)
      ..lineTo(size.width * 0.5, size.height * 0.35)
      ..lineTo(size.width * 0.75, size.height * 0.65);
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _ChevronPainter oldDelegate) => false;
}

/// 搜索图标（按提供的 SVG 代码逐路径转写）。
class FgSearchIcon extends StatelessWidget {
  const FgSearchIcon({super.key, this.size = 20, this.gray = false});

  final double size;
  final bool gray;

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: Size.square(size),
    painter: _SearchPainter(gray: gray),
  );
}

class _SearchPainter extends CustomPainter {
  const _SearchPainter({required this.gray});

  final bool gray;

  static const Color _pink = Color(0xFFFFB3C1);
  static const Color _light = Color(0xFFFFE6F0);
  static const Color _red = Color(0xFFFF6F71);
  static const Color _grayMain = Color(0xFFCBCBCB);
  static const Color _grayLight = Color(0xFFEFEFEF);
  static const Color _grayDeep = Color(0xFF9A9A9A);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 1024, size.height / 1024);
    final paint = Paint()..isAntiAlias = true;

    paint.color = gray ? _grayMain : _pink;
    canvas.drawCircle(const Offset(509.06, 507.03), 332.63, paint);

    paint.color = gray ? _grayLight : _light;
    final handle = Path()
      ..moveTo(612.71, 612.13)
      ..quadraticBezierTo(662.35, 563.33, 711.15, 612.97)
      ..lineTo(844.11, 748.23)
      ..quadraticBezierTo(892.91, 797.87, 843.28, 846.67)
      ..quadraticBezierTo(793.64, 895.47, 744.84, 845.83)
      ..lineTo(611.87, 710.57)
      ..quadraticBezierTo(563.07, 660.93, 612.71, 612.13)
      ..close();
    canvas.drawPath(handle, paint);

    paint.color = gray ? _grayDeep : _red;
    final joint = Path()
      ..moveTo(710.9, 612.91)
      ..cubicTo(684.06, 585.61, 639.76, 585.23, 612.46, 612.07)
      ..cubicTo(585.16, 638.91, 584.78, 683.21, 611.62, 710.51)
      ..lineTo(687.42, 787.62)
      ..cubicTo(706.71, 775.32, 725.02, 760.85, 741.99, 744.17)
      ..arcToPoint(
        const Offset(786.63, 689.95),
        radius: const Radius.circular(333.631),
        clockwise: false,
      )
      ..lineTo(710.9, 612.91)
      ..close();
    canvas.drawPath(joint, paint);
  }

  @override
  bool shouldRepaint(covariant _SearchPainter oldDelegate) =>
      oldDelegate.gray != gray;
}

/// 返回图标（按提供的 SVG 代码逐路径转写）。
class FgBackIcon extends StatelessWidget {
  const FgBackIcon({super.key, this.size = 20, this.gray = false});

  final double size;
  final bool gray;

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: Size.square(size),
    painter: _BackPainter(gray: gray),
  );
}

class _BackPainter extends CustomPainter {
  const _BackPainter({required this.gray});

  final bool gray;

  static const Color _pink = Color(0xFFFFB3C1);
  static const Color _light = Color(0xFFFFE6F0);
  static const Color _red = Color(0xFFFF6F71);
  static const Color _grayMain = Color(0xFFCBCBCB);
  static const Color _grayLight = Color(0xFFEFEFEF);
  static const Color _grayDeep = Color(0xFF9A9A9A);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 1024, size.height / 1024);
    final paint = Paint()..isAntiAlias = true;

    paint.color = gray ? _grayMain : _pink;
    canvas.drawCircle(const Offset(398.85, 390.35), 229.85, paint);
    paint.color = gray ? _grayLight : _light;
    canvas.drawCircle(const Offset(642.15, 633.65), 229.85, paint);

    paint.color = gray ? _grayDeep : _red;
    final lens = Path()
      ..moveTo(412.74, 619.76)
      ..cubicTo(466.85, 616.5, 520.02, 594.22, 561.37, 552.87)
      ..cubicTo(602.71, 511.53, 625, 458.35, 628.26, 404.24)
      ..cubicTo(574.15, 407.5, 520.98, 429.78, 479.63, 471.13)
      ..cubicTo(438.29, 512.47, 416, 565.65, 412.74, 619.76)
      ..close();
    canvas.drawPath(lens, paint);
  }

  @override
  bool shouldRepaint(covariant _BackPainter oldDelegate) =>
      oldDelegate.gray != gray;
}
