import 'package:flutter/widgets.dart';

/// FGSteam 标准浅色 UI 调色板（与 Rust 客户端一致）。
abstract final class Palette {
  static const bg = Color(0xFF0B0B0D);

  /// 应用整屏背景色（非壁纸区域）。比纯黑稍灰，避免与壁纸暗部割裂。
  /// 壁纸擦写黑幕、壁纸占位、整窗缩放幕布统一使用它，保证过渡无色差。
  static const appBg = Color(0xFF18181C);

  static const chrome = Color(0xFF0B0B0D);
  static const panel = Color(0xFF101013);
  static const card = Color(0xFF15151A);
  static const cardHover = Color(0xFF1B1B21);

  /// 统一不透明卡片色：二维码浮层等「独立页」卡片专用，
  /// 禁止在页面里再自造同类灰值。
  static const cardSolid = Color(0xFF747477);
  static const search = Color(0xFF15151A);
  static const border = Color(0xFF26262E);
  static const borderSoft = Color(0xFF1D1D24);
  static const popup = Color(0xFF101013);
  static const content = Color(0xFF0B0B0D);
  static const text = Color(0xFFF2F4F8);

  /// 次要色：半透明白（旧客户端游戏模式 --text-secondary: rgba(255,255,255,.45)）。
  static const muted = Color(0x73FFFFFF);
  static const accent = Color(0xFFFF72B6);
  static const accentSoft = Color(0x1CFF72B6);

  /// 聊天卡片玻璃色：发送方（粉色 60%）与接收方（淡白 25%）。
  /// 全 app 的粉色玻璃/淡白玻璃/hover 高亮统一复用这两个色值。
  static const chatPinkGlass = Color(0x99FF72B6);
  static const chatWhiteGlass = Color(0x40FFFFFF);
  static const blue = Color(0xFF2F7BC8);

  /// 天蓝色：热销榜「新」标记等轻量提示文字。
  static const skyBlue = Color(0xFF87CEEB);
  static const danger = Color(0xFFE81123);

  /// 红色警告文本：在原 danger 里混一点白，淡红不刺眼。
  /// 仅用于文字；状态圆点、图标等仍用 danger。
  static const dangerText = Color(0xFFFF8FA3);
  static const online = Color(0xFF3BE86E);

  /// 奖杯杯身主色（ui/ac1~ac3 采样），会员名与奖杯保持同色。
  static const trophyBronze = Color(0xFFCC725A);
  static const trophySilver = Color(0xFFD8D8D8);
  static const trophyGold = Color(0xFFF9D13E);

  /// 评价三色档位：与旧客户端游戏模式首页第 2 张评价卡完全一致。
  static const reviewPositive = Color(0xFF00CE7C);
  static const reviewMixed = Color(0xFFFFBD3E);
  static const reviewNegative = Color(0xFFFF6874);
  static const deep = Color(0xFF101014);
}
