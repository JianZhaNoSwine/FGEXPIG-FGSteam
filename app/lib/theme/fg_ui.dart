/// 全局 UI facade：导出 material_ui 的全部内容，但把 Text 换成
/// 自动应用中英间距的 FgTextLabel（用户设定 2026-11-22 全局规则）。
///
/// 项目内所有文件统一 import 本文件而不再直接 import material_ui，
/// 即可让全部 Text 调用点自动获得间距规则，无需逐个改动。
export 'package:material_ui/material_ui.dart' hide Text;

export 'fg_text_widget.dart' show Text;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart'
    show BuildContext, MediaQuery, SizedBox, TextScaler, Widget;

/// MaterialApp.builder 共用：忽略系统辅助功能文本缩放，固定 100%。
///
/// 用户设定 2026-12-15：放弃无障碍字号适配。Windows 把文本调到 200% 时，
/// 应用内仍按设计稿 100% 渲染，固定网格容器不会被文字撑破。
Widget fgFixedTextScale(BuildContext context, Widget? child) {
  return MediaQuery(
    data: MediaQuery.of(context).copyWith(textScaler: TextScaler.noScaling),
    child: child ?? const SizedBox.shrink(),
  );
}

/// 返回 RenderBox 在屏幕（Overlay）坐标系中的真实矩形。
///
/// 不能用 `localToGlobal(Offset.zero) & box.size`：一旦祖先里有
/// Transform.scale，localToGlobal 只把**左上角**变换到屏幕坐标，box.size
/// 仍是未缩放的基准尺寸，于是得到「位置对、尺寸错」的矩形。一镜到底动画
/// 在非默认窗口大小下错位就是这个问题。两个角点都做变换才正确。
Rect globalBoxRect(RenderBox box) {
  final topLeft = box.localToGlobal(Offset.zero);
  final bottomRight = box.localToGlobal(
    Offset(box.size.width, box.size.height),
  );
  return Rect.fromPoints(topLeft, bottomRight);
}
