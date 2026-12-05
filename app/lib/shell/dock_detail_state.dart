import 'package:flutter/foundation.dart';

/// 库存详情区的展开态。独立成文件，避免五张卡互相 import 形成循环依赖。
/// 互斥逻辑统一放在 AppShell 的打开回调里；各卡片只需在自身展开时置 false。
abstract final class DockDetailState {
  static final ValueNotifier<bool> expanded = ValueNotifier<bool>(false);

  static void close() {
    if (expanded.value) expanded.value = false;
  }
}
