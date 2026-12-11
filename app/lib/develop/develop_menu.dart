import 'package:flutter/widgets.dart' hide Text;

/// 网格提示线开关（全局）。打开时界面叠加 32px 网格，便于对齐。
/// 开关按钮位于顶栏隐身开关左侧，仅 fgexpig007（管理员）可见可用；
/// 原 FGSteam 下拉「开发者选项」二级面板已移除。
final ValueNotifier<bool> showGridLines = ValueNotifier<bool>(false);

/// 全屏 32px 网格叠加层（开发辅助），受 [showGridLines] 控制。
class GridOverlay extends StatelessWidget {
  const GridOverlay({super.key});

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: ValueListenableBuilder<bool>(
        valueListenable: showGridLines,
        builder: (context, on, _) {
          if (!on) {
            return const SizedBox.shrink();
          }
          return const CustomPaint(
            painter: _GridPainter(),
            child: SizedBox.expand(),
          );
        },
      ),
    );
  }
}

class _GridPainter extends CustomPainter {
  const _GridPainter();

  static const double _cell = 32;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = const Color(0x33FFFFFF)
      ..strokeWidth = 1.0;
    for (double x = _cell; x < size.width; x += _cell) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
    }
    for (double y = _cell; y < size.height; y += _cell) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
  }

  @override
  bool shouldRepaint(_GridPainter oldDelegate) => false;
}
