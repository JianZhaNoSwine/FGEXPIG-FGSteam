import 'package:flutter/widgets.dart';

import '../help/app_updater.dart';
import '../theme/grid.dart';
import '../theme/palette.dart';

/// 顶栏圆角胶囊行上方的 App 更新下载进度条。
/// 与资源缓存进度条同尺寸，但使用在线绿色；进度严格按已接收字节 / 总字节计算，
/// 不做视觉补偿，确保显示的是真实下载比例。
class AppUpdateProgressBar extends StatelessWidget {
  const AppUpdateProgressBar({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<AppUpdateProgress>(
      valueListenable: AppUpdater.progress,
      builder: (context, state, _) {
        // 未探测到总大小前不显示，避免用占位值画出虚假进度。
        final visible = state.running && state.total > 0;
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
                            final width = (maxW * state.value).clamp(0.0, maxW);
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
