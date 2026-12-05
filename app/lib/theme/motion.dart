/// 布局过渡时长开关。
///
/// 小窗口 ⇄ 大窗口切换时整壳会被隐藏、只渲染一张静态壁纸，窗口动画结束后
/// 才重新显示。重新显示的那一帧布局参数相对隐藏前已经变了，AnimatedPositioned
/// / AnimatedContainer 会各自补一段归位动画——用户看到的就是“UI 出现之后卡片
/// 还在自己动”。切尺寸期间的每一帧都读 [instant]，为真时所有布局过渡时长归零，
/// 控件直接落在最终位置，不会再有二次动画。
class FgMotion {
  FgMotion._();

  static int _generation = 0;
  static bool _instant = false;

  static bool get instant => _instant;

  /// 当前轮次。每次开始新的尺寸切换都会自增，用来作废上一轮延迟关闭
  /// [instant] 的回调（连续快速切换时旧回调不能把新一轮的开关关掉）。
  static int get generation => _generation;

  static void beginInstant() {
    _generation++;
    _instant = true;
  }

  static void endInstant(int generation) {
    if (generation == _generation) _instant = false;
  }

  /// 布局过渡时长：切尺寸期间为 0，其余时间保持原值。
  static Duration of(int milliseconds) =>
      _instant ? Duration.zero : Duration(milliseconds: milliseconds);
}
