import 'dart:io' show Platform;

import 'package:flutter/scheduler.dart' show Ticker;
import 'package:flutter/widgets.dart';
import 'package:flutter/widgets.dart' as fl;
import 'package:visibility_detector/visibility_detector.dart';

import '../i18n/i18n.dart';
import 'typography.dart';

/// 全局文本组件（用户设定，2026-11-22）：所有文本统一走这里，
/// 自动应用「中文与英文数字之间插入半个空格」的间距规则。
///
/// 与原生 Text 构造签名一致，仅对 data 做 FgText.spaced 处理后转发，
/// 因此调用方只需把 import 从 material_ui/widgets 换成 fg_ui.dart，
/// 无需改动任何 Text(...) 调用点，新增文本也自动生效。
///
/// 全局规则（用户设定，2026-11-23）：
/// - 单行文本（maxLines == 1）放不下时用省略号（TextOverflow.ellipsis），
///   绝不缩小字号；
/// - Windows 端鼠标悬停、Android 端进入视野时，放不下的单行文本横向滚动，
///   算法直接照搬旧版 Windows 客户端 `ui.rs::marquee_line`
///   （首次停 1s、每轮停 3s、字间距 48px、约 42px/s、双份无缝循环）。
///
/// 本文件内 `Text` 指本组件；需要原生 Text 时用 `fl.Text`。
class Text extends StatelessWidget {
  const Text(
    this.data, {
    super.key,
    this.style,
    this.strutStyle,
    this.textAlign,
    this.textDirection,
    this.locale,
    this.softWrap,
    this.overflow,
    this.textScaler,
    this.maxLines,
    this.semanticsLabel,
    this.textWidthBasis,
    this.textHeightBehavior,
    this.selectionColor,
    this.marquee = true,
    this.translate = true,
  });

  final String data;
  final TextStyle? style;
  final StrutStyle? strutStyle;
  final TextAlign? textAlign;
  final TextDirection? textDirection;
  final Locale? locale;
  final bool? softWrap;
  final TextOverflow? overflow;
  final TextScaler? textScaler;
  final int? maxLines;
  final String? semanticsLabel;
  final TextWidthBasis? textWidthBasis;
  final TextHeightBehavior? textHeightBehavior;
  final Color? selectionColor;

  /// 单行文本是否启用「放不下滚动」；逐位滚动的数字等场景需关闭。
  final bool marquee;

  /// 是否参与 i18n 翻译（默认开启）。帖子正文/评论/评测正文/聊天消息等
  /// 长文本须传 false，保持原文不翻译。
  final bool translate;

  @override
  Widget build(BuildContext context) {
    final spaced = FgText.spaced(translate ? I18n.tr(data) : data);
    if (marquee && maxLines == 1) {
      return _FgMarqueeText(
        text: spaced,
        style: style,
        strutStyle: strutStyle,
        textAlign: textAlign,
        textDirection: textDirection,
        locale: locale,
        softWrap: softWrap,
        overflow: overflow ?? TextOverflow.ellipsis,
        textScaler: textScaler,
        semanticsLabel: semanticsLabel,
        textWidthBasis: textWidthBasis,
        textHeightBehavior: textHeightBehavior,
        selectionColor: selectionColor,
      );
    }
    return fl.Text(
      spaced,
      style: style,
      strutStyle: strutStyle,
      textAlign: textAlign,
      textDirection: textDirection,
      locale: locale,
      softWrap: softWrap,
      overflow: overflow,
      textScaler: textScaler,
      maxLines: maxLines,
      semanticsLabel: semanticsLabel,
      textWidthBasis: textWidthBasis,
      textHeightBehavior: textHeightBehavior,
      selectionColor: selectionColor,
    );
  }
}

/// 单行文本跑马灯：放得下直接显示，放不下默认省略号，
/// Windows 悬停 / Android 在视野内时按旧版 Win 算法横向滚动。
class _FgMarqueeText extends StatefulWidget {
  const _FgMarqueeText({
    required this.text,
    this.style,
    this.strutStyle,
    this.textAlign,
    this.textDirection,
    this.locale,
    this.softWrap,
    this.overflow,
    this.textScaler,
    this.semanticsLabel,
    this.textWidthBasis,
    this.textHeightBehavior,
    this.selectionColor,
  });

  final String text;
  final TextStyle? style;
  final StrutStyle? strutStyle;
  final TextAlign? textAlign;
  final TextDirection? textDirection;
  final Locale? locale;
  final bool? softWrap;
  final TextOverflow? overflow;
  final TextScaler? textScaler;
  final String? semanticsLabel;
  final TextWidthBasis? textWidthBasis;
  final TextHeightBehavior? textHeightBehavior;
  final Color? selectionColor;

  @override
  State<_FgMarqueeText> createState() => _FgMarqueeTextState();
}

class _FgMarqueeTextState extends State<_FgMarqueeText>
    with SingleTickerProviderStateMixin {
  /// 旧版 Win marquee_line 的常量（ui.rs:140-145）。
  static const double initialPause = 1.0;
  static const double loopPause = 3.0;
  static const double gap = 48.0;
  static const double pixelsPerSecond = 42.0;
  static const double minDuration = 6.0;
  static const double maxDuration = 28.0;

  final ValueNotifier<double> _offset = ValueNotifier<double>(0);
  final GlobalKey _visibilityKey = GlobalKey();
  Ticker? _ticker;
  bool _active = false;

  /// 由 build 内的 LayoutBuilder 测量后写入，供 ticker 计算位移。
  double _fullWidth = 0;
  double _moveWidth = 0;
  double _moveDuration = 0;
  bool _overflow = false;

  /// 文本度量缓存：单行跑马灯每次 build 都要 layout 一次 TextPainter，
  /// 顶栏/列表里大量单行文本会重复同一份度量。内容与样式不变时直接复用，
  /// 避免每帧两次文本排版（度量 + 绘制）造成掉帧。
  ({String text, TextStyle? style, StrutStyle? strutStyle, TextAlign align, TextDirection direction, Locale? locale, TextScaler scaler})? _measureKey;
  TextPainter? _measurePainter;

  @override
  void dispose() {
    _ticker?.dispose();
    _offset.dispose();
    super.dispose();
  }

  void _setActive(bool value) {
    if (value == _active) return;
    setState(() => _active = value);
    if (value && _overflow) {
      // 离开即复位：下次激活重新从 0 计时（与旧版 remove_temp 一致）。
      _offset.value = 0;
      _ticker ??= createTicker(_onTick);
      _ticker!.start();
    } else {
      _ticker?.stop();
      _offset.value = 0;
    }
  }

  /// elapsed 为 Ticker 自本次激活起的时间，直接对应旧版 `time - start`。
  void _onTick(Duration elapsed) {
    final seconds = elapsed.inMicroseconds / 1000000.0;
    final firstCycle = initialPause + _moveDuration;
    late final double offset;
    if (seconds <= initialPause) {
      offset = 0;
    } else if (seconds <= firstCycle) {
      offset = (seconds - initialPause) / _moveDuration * _moveWidth;
    } else {
      final t = (seconds - firstCycle) % (loopPause + _moveDuration);
      offset = t <= loopPause
          ? 0
          : (t - loopPause) / _moveDuration * _moveWidth;
    }
    _offset.value = offset;
  }

  TextPainter _measure(BuildContext context) {
    final scaler =
        widget.textScaler ??
        MediaQuery.maybeTextScalerOf(context) ??
        TextScaler.noScaling;
    final key = (
      text: widget.text,
      style: widget.style,
      strutStyle: widget.strutStyle,
      align: widget.textAlign ?? TextAlign.start,
      direction: widget.textDirection ?? TextDirection.ltr,
      locale: widget.locale,
      scaler: scaler,
    );
    final cached = _measurePainter;
    if (cached != null && _measureKey == key) return cached;

    final painter = TextPainter(
      text: TextSpan(text: widget.text, style: widget.style),
      strutStyle: widget.strutStyle,
      textAlign: key.align,
      textDirection: key.direction,
      locale: key.locale,
      textScaler: scaler,
    );
    // 不设 maxWidth 测出完整单行宽度（旧版 layout_no_wrap）。
    painter.layout();
    _measurePainter = painter;
    _measureKey = key;
    return painter;
  }

  @override
  Widget build(BuildContext context) {
    final content = LayoutBuilder(
      builder: (context, constraints) {
        final full = _measure(context);
        final maxWidth = constraints.maxWidth;
        _fullWidth = full.width;
        // 放得下（或无宽度约束）：完整显示，不省略、不滚动。
        final fits = !maxWidth.isFinite || _fullWidth <= maxWidth + 0.5;
        if (fits) {
          if (_overflow && _ticker?.isActive == true) _ticker!.stop();
          _overflow = false;
        } else {
          _overflow = true;
        }

        // 放不下时刷新旧版算法参数（字体/文本可能在重建时变化）。
        final drawWidth = fits ? maxWidth : maxWidth;
        if (!fits) {
          _moveWidth = _fullWidth + gap;
          _moveDuration = (_fullWidth / pixelsPerSecond).clamp(
            minDuration,
            maxDuration,
          );
        }

        // 三种状态（放得下 / 省略号 / 滚动）全部走同一套 CustomPaint 绘制，
        // 避免 Text 在紧高度容器里被祖先遮罩截断字形顶部、而 CustomPaint 不截断
        // 导致的「hover 后像素突然出现」差异。
        // 裁剪只限制左右；上下放宽一屏，字形顶/底笔画完整保留。
        final lineHeight = full.height;
        final scrolling = !fits && _active;
        final double effectiveWidth = maxWidth.isFinite ? maxWidth : _fullWidth;
        final clipWidth = fits ? effectiveWidth : drawWidth;
        return SizedBox(
          width: effectiveWidth,
          height: lineHeight,
          child: ClipRect(
            clipper: _HorizontalClip(clipWidth),
            child: CustomPaint(
              painter: _MarqueePainter(
                full,
                _offset,
                _moveWidth,
                scrolling: scrolling,
                ellipsis: !fits,
              ),
              size: Size(effectiveWidth, lineHeight),
            ),
          ),
        );
      },
    );

    // Windows：鼠标划上去才滚；Android：进入视野即滚。
    if (Platform.isWindows) {
      return MouseRegion(
        onEnter: (_) => _setActive(true),
        onExit: (_) => _setActive(false),
        child: content,
      );
    }
    return VisibilityDetector(
      key: _visibilityKey,
      onVisibilityChanged: (info) => _setActive(info.visibleFraction > 0),
      child: content,
    );
  }
}

/// 三种状态统一绘制：
/// - 放得下：只画完整文本一份；
/// - 放不下的省略态：画带省略号的文本一份（与旧版 overflow_character='…' 一致）；
/// - 滚动态：从 -offset 画第一份，+moveWidth 画第二份，无缝衔接。
class _MarqueePainter extends CustomPainter {
  _MarqueePainter(
    this.full,
    this.offset,
    this.moveWidth, {
    required this.scrolling,
    required this.ellipsis,
  }) : super(repaint: offset);

  final TextPainter full;
  final ValueNotifier<double> offset;
  final double moveWidth;
  final bool scrolling;
  final bool ellipsis;

  /// 缓存带省略号的裁剪 painter，按宽度与样式失效。
  TextPainter? _ellipsisPainter;
  double? _ellipsisWidth;

  void _drawEllipsis(Canvas canvas, Offset origin, double maxWidth) {
    final cached = _ellipsisPainter;
    if (cached == null || _ellipsisWidth != maxWidth) {
      final p = TextPainter(
        text: full.text,
        strutStyle: full.strutStyle,
        textAlign: full.textAlign,
        textDirection: full.textDirection,
        locale: full.locale,
        textScaler: full.textScaler,
        maxLines: 1,
        ellipsis: '…',
      );
      p.layout(maxWidth: maxWidth);
      _ellipsisPainter = p;
      _ellipsisWidth = maxWidth;
    }
    _ellipsisPainter!.paint(canvas, origin);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final dy = 0.0;
    if (scrolling) {
      final dx = offset.value;
      full.paint(canvas, Offset(-dx, dy));
      full.paint(canvas, Offset(-dx + moveWidth, dy));
    } else if (ellipsis) {
      _drawEllipsis(canvas, Offset(0, dy), size.width);
    } else {
      full.paint(canvas, Offset(0, dy));
    }
  }

  @override
  bool shouldRepaint(_MarqueePainter old) =>
      old.moveWidth != moveWidth ||
      old.scrolling != scrolling ||
      old.ellipsis != ellipsis ||
      old.full.text?.toPlainText() != full.text?.toPlainText();
}

/// 仅水平裁剪：左右边界为 [0, width]，上下各放宽一整屏，
/// 保证滚动字被左右隐藏，同时不截断字形顶/底笔画。
class _HorizontalClip extends CustomClipper<Rect> {
  const _HorizontalClip(this.width);

  final double width;

  @override
  Rect getClip(Size size) =>
      Rect.fromLTWH(0, -size.height, width, size.height * 3);

  @override
  bool shouldReclip(_HorizontalClip old) => old.width != width;
}
