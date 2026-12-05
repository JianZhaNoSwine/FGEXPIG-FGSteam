import 'package:flutter/widgets.dart';

import '../help/cache_downloader.dart';
import '../theme/grid.dart';
import '../theme/palette.dart';

/// 顶栏标题行中央的极简下载进度条：无文字、无外框，只有一条轨道和进度。
/// 宽度为价格筛选滑块的 3/4（156、整体高 32、轨道高 4）。
class CacheProgressBar extends StatelessWidget {
  const CacheProgressBar({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<CacheProgress>(
      valueListenable: CacheDownloader.progress,
      builder: (context, state, _) {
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
                          builder: (context, boxConstraints) {
                            final maxW = boxConstraints.maxWidth;
                            // 起步就有可见的一小段（约 1/10），随后按进度增长，
                            // 避免大文件下载期间粉色不足 1px 看起来完全没动。
                            final visual = state.value +
                                (state.value > 0 && state.value < 1
                                    ? (1 - state.value) * 0.1
                                    : 0);
                            final width = (maxW * visual).clamp(0.0, maxW);
                            return Align(
                              alignment: Alignment.centerLeft,
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 180),
                                curve: Curves.easeOut,
                                width: width,
                                height: FgGrid.cell / 8,
                                color: Palette.accent,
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
