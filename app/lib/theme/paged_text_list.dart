import 'fg_ui.dart';

import 'fade_edge.dart';
import 'typography.dart';

/// 更新日志文本组件（用户简化后，2026-11-19）：
/// 日志为一段简洁纯文本，不再翻页、不再页码、不再圆点编号。
/// 保留统一行距（height=1.6）与下边界虚化（内容超出可视区时）。
class FgLogText extends StatelessWidget {
  const FgLogText({super.key, required this.text, required this.textStyle});

  final String text;
  final TextStyle textStyle;

  @override
  Widget build(BuildContext context) {
    const lineHeight = 1.6;
    final style = textStyle.copyWith(height: lineHeight);
    return LayoutBuilder(
      builder: (context, constraints) {
        final viewportW = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : 460.0;
        final painter = TextPainter(
          text: TextSpan(text: FgText.spaced(text), style: style),
          textDirection: TextDirection.ltr,
          maxLines: null,
        );
        painter.layout(maxWidth: viewportW);
        final lines = painter.computeLineMetrics().length;
        final baseSize = textStyle.fontSize ?? 14;
        final neededH = lines * baseSize * lineHeight;

        return FgFadeEdges(
          fadeTop: false,
          fadeBottom:
              neededH >
              (constraints.maxHeight.isFinite
                  ? constraints.maxHeight
                  : neededH),
          child: SingleChildScrollView(
            physics: const ClampingScrollPhysics(),
            child: Text(text, style: style, maxLines: null),
          ),
        );
      },
    );
  }
}
