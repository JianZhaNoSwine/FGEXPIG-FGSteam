import 'package:flutter/widgets.dart';

import '../help/app_updater.dart';
import '../theme/grid.dart';
import '../theme/palette.dart';

/// 顶栏圆角胶囊行上方的 App 更新下载进度条。
/// 与资源缓存进度条同尺寸，但使用在线绿色；已知总大小时进度严格按已接收
/// 字节 / 总字节计算，不做视觉补偿。只要进入下载阶段就显示：HEAD 探测拿不到
/// 总大小时改画来回扫描的不确定进度，避免旧版因 total=0 而完全不显示。
class AppUpdateProgressBar extends StatefulWidget {
  const AppUpdateProgressBar({super.key});

  @override
  State<AppUpdateProgressBar> createState() => _AppUpdateProgressBarState();
}

class _AppUpdateProgressBarState extends State<AppUpdateProgressBar>
    with SingleTickerProviderStateMixin {
  late final AnimationController _scan = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  );

  @override
  void initState() {
    super.initState();
    AppUpdater.progress.addListener(_syncScan);
    _syncScan();
  }

  /// 只在「正在下载且总大小未知」时跑扫描动画。
  /// 原先构造即 repeat()，空闲状态也以 60fps 重绘透明进度条。
  void _syncScan() {
    final state = AppUpdater.progress.value;
    final need = state.running && state.total <= 0;
    if (need && !_scan.isAnimating) {
      _scan.repeat();
    } else if (!need && _scan.isAnimating) {
      _scan.stop();
    }
  }

  @override
  void dispose() {
    AppUpdater.progress.removeListener(_syncScan);
    _scan.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<AppUpdateProgress>(
      valueListenable: AppUpdater.progress,
      builder: (context, state, _) {
        // 进入下载阶段即显示；total<=0 时用扫描条表达"正在下载"。
        final visible = state.running;
        return IgnorePointer(
          child: AnimatedOpacity(
            opacity: visible ? 1 : 0,
            duration: const Duration(milliseconds: 160),
            child: Center(
              child: SizedBox(
                width: FgGrid.cell * 4.875,
                height: FgGrid.cell,
                child: Center(
                  child: ClipRRect(
                    borderRadius: const BorderRadius.all(Radius.circular(2)),
                    child: SizedBox(
                      width: double.infinity,
                      height: FgGrid.cell / 8,
                      child: ColoredBox(
                        color: const Color(0x38FFFFFF),
                        child: LayoutBuilder(
                          builder: (context, constraints) {
                            final maxW = constraints.maxWidth;
                            if (state.total > 0) {
                              final width =
                                  (maxW * state.value).clamp(0.0, maxW);
                              return Align(
                                alignment: Alignment.centerLeft,
                                child: AnimatedContainer(
                                  duration: const Duration(milliseconds: 180),
                                  curve: Curves.easeOut,
                                  width: width,
                                  height: FgGrid.cell / 8,
                                  color: Palette.online,
                                ),
                              );
                            }
                            // 总大小未知：亮段在轨道内左右往复。
                            final segW = maxW * 0.32;
                            return AnimatedBuilder(
                              animation: _scan,
                              builder: (context, _) {
                                final t = _scan.value;
                                final phase = t < 0.5 ? t * 2 : (1 - t) * 2;
                                return Align(
                                  alignment: Alignment.centerLeft,
                                  child: Transform.translate(
                                    offset: Offset(phase * (maxW - segW), 0),
                                    child: SizedBox(
                                      width: segW,
                                      height: FgGrid.cell / 8,
                                      child: const ColoredBox(
                                        color: Palette.online,
                                      ),
                                    ),
                                  ),
                                );
                              },
                            );
                          },
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
