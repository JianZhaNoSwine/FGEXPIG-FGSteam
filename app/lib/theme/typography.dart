import 'package:flutter/painting.dart';

/// 字号以逻辑像素整数为基准，物理像素由系统按 DPI 换算。
/// 新规范（2026-11-19）：极小10 / 小14 / 中20 / 大27。
/// 顶栏左上角按钮（返回/FGSteam/Update）的 14px 归入小字号。
abstract final class FgType {
  /// 顶栏圆角胶囊内的极小字号。
  static const double tiny = 10;

  /// 小字号：左上角标题栏按钮等。
  static const double small = 14;

  /// 中字号：开屏菜单项、更新日志标题等。
  static const double medium = 20;

  /// 大字号。
  static const double large = 27;
}

/// 全项目唯一的文本样式工厂（用户设定，2026-11-21，全局规则）：
/// 所有文本默认细体字重、禁描边、禁阴影，样式与顶栏/登录卡完全一致。
///
/// 统一字段：Sarasa 字体 + emoji 回退 + w400 常规字重 + 无下划线/描边/阴影。
/// 只有 `fontSize`、`color`、`height`、`letterSpacing` 等语义参数允许按场景传入。
/// 唯一例外：开屏主菜单 4 个选项明确要投影，直接手写 TextStyle 不走这里。
abstract final class FgText {
  /// emoji 回退字体，与全局主题一致。
  static const List<String> fallback = ['NotoEmoji', 'Segoe UI Emoji'];

  /// 全局文本间距规则：中文（全角）与半角字符（字母、数字、标点如 - /. 等）
  /// 相邻时，在交界处插入半个空格（U+2009 窄空格，约半个 ASCII 空格宽）。
  ///
  /// 特殊标点 '-'：左右一律各插入一个半个空格，不依赖相邻字符是全角还是半角
  /// （如「冬奥会-800m」→「冬奥会 - 800m」）。同一交界处最多插入一个，
  /// 已有空白（普通空格 / U+2009 / 全角空格）时不再叠加，避免重复半个空格。
  ///
  /// 纯中文、纯半角、已存在空白/标点的地方不插入；不影响 emoji。
  static String spaced(String text) {
    if (text.isEmpty) return text;
    final buffer = StringBuffer();
    for (var i = 0; i < text.length; i++) {
      final code = text.codeUnitAt(i);
      buffer.write(text[i]);
      if (i + 1 >= text.length) break;
      final next = text.codeUnitAt(i + 1);
      final crossBoundary =
          (_isFullWidth(code) && _isHalfWidth(next)) ||
          (_isHalfWidth(code) && _isFullWidth(next));
      final hyphenSide = code == _hyphen || next == _hyphen;
      if (!_isSpace(code) && !_isSpace(next) && (crossBoundary || hyphenSide)) {
        buffer.write('\u2009');
      }
    }
    return buffer.toString();
  }

  /// ASCII 连字符 '-'。
  static const int _hyphen = 0x2D;

  /// 已有空白：普通空格、窄空格、全角空格、常见换行控制符。
  static bool _isSpace(int c) =>
      c == 0x20 ||
      c == 0x2009 ||
      c == 0x3000 ||
      c == 0x09 ||
      c == 0x0A ||
      c == 0x0D;

  /// 全角字符：中日韩文字本身（不含全角标点，避免括号/顿号内侧出现空隙）。
  static bool _isFullWidth(int c) =>
      (c >= 0x3400 && c <= 0x4DBF) || // CJK 扩展 A
      (c >= 0x4E00 && c <= 0x9FFF) || // CJK 表意文字
      (c >= 0x3040 && c <= 0x30FF) || // 平假名/片假名
      (c >= 0xAC00 && c <= 0xD7A3) || // 韩文音节
      (c >= 0xF900 && c <= 0xFAFF); // CJK 兼容表意文字

  /// 半角字符：全部 ASCII 可打印字符（0x21-0x7E），
  /// 含字母、数字与标点（- / . : 等）。0x20 空格本身不算。
  static bool _isHalfWidth(int c) => c >= 0x21 && c <= 0x7E;

  static TextStyle regular({
    double fontSize = FgType.small,
    Color color = const Color(0xFFFFFFFF),
    double? height,
    double? letterSpacing,
    List<FontFeature>? fontFeatures,
  }) {
    return TextStyle(
      fontFamily: 'Sarasa',
      fontFamilyFallback: fallback,
      fontSize: fontSize,
      fontWeight: FontWeight.w400,
      color: color,
      height: height,
      letterSpacing: letterSpacing,
      decoration: TextDecoration.none,
      shadows: const [],
      fontFeatures: fontFeatures,
    );
  }
}
