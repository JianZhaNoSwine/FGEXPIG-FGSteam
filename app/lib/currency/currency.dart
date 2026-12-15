import 'dart:io';

import '../theme/fg_ui.dart';

/// 站内货币：猪币（coin）、猪片（zhupian）与结算用的猪石（stone）。
/// 猪元（yuan）保留枚举兼容旧数据，但不再出现在顶栏与余额展示中。
///
/// `code` 是对外的稳定标识（数据库 511_others_balance.currency 字段），
/// 改名/换图标都不动它。
enum Currency {
  coin(
    code: 'coin',
    label: '猪币',
    glyph: '币',
    tint: Color(0xFFFFC24B),
    fileStems: ['zhubi', '猪币'],
  ),
  zhupian(
    code: 'zhupian',
    label: '猪片',
    glyph: '片',
    tint: Color(0xFFCE93D8),
    fileStems: ['zhupian', '猪片'],
  ),
  yuan(
    code: 'yuan',
    label: '猪元',
    glyph: '元',
    tint: Color(0xFFFF8FC7),
    fileStems: ['zhuyuan', '猪元'],
  ),
  stone(
    code: 'stone',
    label: '猪石',
    glyph: '石',
    tint: Color(0xFF55D66A),
    fileStems: ['zhushi', '猪石'],
  ),
  /// 补签卡：仅在任务/邮件附件里作图标展示（buqian.webp），
  /// 不是 511 余额列，故不加入 [all]、不进顶栏。
  makeupCard(
    code: 'makeup_card',
    label: '补签卡',
    glyph: '补',
    tint: Color(0xFF3BE86E),
    fileStems: ['buqian', '补签卡'],
  );

  const Currency({
    required this.code,
    required this.label,
    required this.glyph,
    required this.tint,
    required this.fileStems,
  });

  /// 数据库字段值。
  final String code;

  /// 中文名（界面不直接显示，供语义/占位用）。
  final String label;

  /// 占位图里的单字。
  final String glyph;

  /// 占位图配色。
  final Color tint;

  /// 图标文件名主干（不含扩展名）的候选，按优先级排列。
  final List<String> fileStems;

  /// 顶栏固定展示顺序：猪币、猪片、猪石。
  /// 补签卡（makeupCard）只在任务/邮件附件里作图标展示，不进顶栏、不进余额表。
  static const List<Currency> all = [
    Currency.coin,
    Currency.zhupian,
    Currency.stone,
  ];
}

/// UI 资产的落盘位置与查找规则。
///
/// 约定（用户设定）：UI 资产放在 `%APPDATA%\FGSteam\ui\` 下，
/// 分「缓存」与「官网」两个子目录；正常读取缓存，缓存由官网下载得到
/// （下载逻辑后续实现）。当前磁盘上也可能直接把图标平铺在 ui 根目录，
/// 因此三级回退：缓存 → 官网 → ui 根目录。
abstract final class CurrencyAssets {
  /// ui 资产根目录；拿不到 APPDATA 时返回 null（只有非 Windows 才会出现）。
  static String? get root {
    final appData = Platform.environment['APPDATA'];
    if (appData == null || appData.isEmpty) return null;
    return '$appData\\FGSteam\\ui';
  }

  /// 依次尝试的目录，优先级从高到低。
  static List<String> get searchDirs {
    final base = root;
    if (base == null) return const [];
    return <String>['$base\\缓存', '$base\\官网', base];
  }

  /// 支持的扩展名。
  static const List<String> extensions = ['webp', 'png'];

  /// 按文件名主干解析 ui 目录下的图片（缓存 → 官网 → 根目录）。
  /// 顶栏左侧快捷按钮的 m1/m2/m3 图标也走这条通用规则。
  static String? resolveStem(String stem) {
    for (final dir in searchDirs) {
      for (final ext in extensions) {
        final path = '$dir\\$stem.$ext';
        if (File(path).existsSync()) return path;
      }
    }
    return null;
  }

  /// 解析出某个货币图标的实际路径；全部缺失返回 null，调用方用绘制占位兜底。
  static String? resolve(Currency currency) {
    for (final dir in searchDirs) {
      for (final stem in currency.fileStems) {
        for (final ext in extensions) {
          final path = '$dir\\$stem.$ext';
          if (File(path).existsSync()) return path;
        }
      }
    }
    return null;
  }
}

/// 千分位格式化：1234567 → 1,234,567；负数保留符号。
String formatAmount(int value) {
  final negative = value < 0;
  final digits = (negative ? -value : value).toString();
  final buffer = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) buffer.write(',');
    buffer.write(digits[i]);
  }
  return negative ? '-$buffer' : buffer.toString();
}
