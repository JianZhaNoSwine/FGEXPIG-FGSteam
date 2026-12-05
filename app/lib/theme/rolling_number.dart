import 'fg_ui.dart';
import 'typography.dart';

/// 秒表式数字跳动：逐位滚动的数字文本（全局规则）。
///
/// 数字位变化时从下方滑入、旧值向上滑出；非数字字符（千分位逗号、负号、
/// 空格等）保持静止。用 AnimatedSwitcher + 固定高度裁剪，不会引起布局抖动。
///
/// 用法：把原来的 `Text('$value', style: ...)` 换成
/// `FgRollingNumber(text: '$value', style: ...)`。
class FgRollingNumber extends StatelessWidget {
  const FgRollingNumber({
    super.key,
    required this.text,
    required this.style,
    this.duration = const Duration(milliseconds: 260),
    this.textAlign,
    this.maxLines = 1,
    this.overflow,
  });

  final String text;
  final TextStyle style;
  final Duration duration;
  final TextAlign? textAlign;
  final int maxLines;
  final TextOverflow? overflow;

  @override
  Widget build(BuildContext context) {
    final fontSize = style.fontSize ?? 14;
    final height = fontSize * (style.height ?? 1.0);
    // 先按全局规则插入中文/半角间距，再逐位拆分；否则单个字符看不到边界，
    // 像「14评论」会挤在一起没有细空格。
    final spaced = FgText.spaced(text);
    return Row(
      mainAxisSize: MainAxisSize.min,
      textDirection: TextDirection.ltr,
      children: [
        for (var i = 0; i < spaced.length; i++)
          _Digit(
            char: spaced[i],
            style: style,
            height: height,
            duration: duration,
          ),
      ],
    );
  }
}

class _Digit extends StatelessWidget {
  const _Digit({
    required this.char,
    required this.style,
    required this.height,
    required this.duration,
  });

  final String char;
  final TextStyle style;
  final double height;
  final Duration duration;

  @override
  Widget build(BuildContext context) {
    final isDigit = char.codeUnitAt(0) >= 48 && char.codeUnitAt(0) <= 57;
    final digit = Text(char, style: style, maxLines: 1, marquee: false);
    if (!isDigit) return digit;
    return ClipRect(
      child: SizedBox(
        height: height,
        child: AnimatedSwitcher(
          duration: duration,
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          transitionBuilder: (child, animation) => SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(0, 1),
              end: Offset.zero,
            ).animate(animation),
            child: child,
          ),
          child: SizedBox(
            key: ValueKey<String>(char),
            height: height,
            child: digit,
          ),
        ),
      ),
    );
  }
}
