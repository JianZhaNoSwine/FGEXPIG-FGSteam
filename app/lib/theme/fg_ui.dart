/// 全局 UI facade：导出 material_ui 的全部内容，但把 Text 换成
/// 自动应用中英间距的 FgTextLabel（用户设定 2026-11-22 全局规则）。
///
/// 项目内所有文件统一 import 本文件而不再直接 import material_ui，
/// 即可让全部 Text 调用点自动获得间距规则，无需逐个改动。
export 'package:material_ui/material_ui.dart' hide Text;

export 'fg_text_widget.dart' show Text;
