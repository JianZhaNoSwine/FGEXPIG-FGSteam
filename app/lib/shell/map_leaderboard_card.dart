import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../activities/map_stats_store.dart';
import '../i18n/i18n.dart';
import '../theme/fade_edge.dart';
import '../theme/fg_ui.dart';
import '../theme/grid.dart';
import '../theme/motion.dart';
import '../theme/palette.dart';
import '../theme/scroll_behavior.dart';
import '../theme/spacing.dart';
import '../theme/typography.dart';

/// 社区页左列地图数据排行榜：与商店卡片同款圆角/底色，尺寸完全由父级给定
/// （社区页里宽 8.5 格、高度吃掉 VIP 卡与任务卡之外的剩余空间）。
class MapLeaderboardCard extends StatefulWidget {
  const MapLeaderboardCard({super.key});

  static const double radius = 12;

  static const LiquidGlassSettings _tooltipGlass = LiquidGlassSettings(
    glassColor: Color(0x40FFFFFF),
    thickness: 16,
    blur: 6,
    refractiveIndex: 1.18,
    lightIntensity: 0.5,
    saturation: 1.2,
    glowIntensity: 0.2,
    rimLight: 0.25,
    rimShade: 0.08,
  );

  @override
  State<MapLeaderboardCard> createState() => _MapLeaderboardCardState();
}

class _MapLeaderboardCardState extends State<MapLeaderboardCard> {
  final FgScrollController _scroll = FgScrollController();
  OverlayEntry? _tooltip;

  static const double _headerHeight = FgGrid.cell * 1.5;
  static const double _rowHeight = FgGrid.cell * 0.7;

  @override
  void dispose() {
    _removeTooltip();
    _scroll.dispose();
    super.dispose();
  }

  void _removeTooltip() {
    _tooltip?.remove();
    _tooltip = null;
  }

  void _showTooltip(MapLeaderRow row, Offset position) {
    _removeTooltip();
    final item = row.first;
    final size = MediaQuery.of(context).size;
    const tooltipWidth = 288.0;
    const tooltipHeight = 72.0;
    final left = (position.dx + 12).clamp(8.0, (size.width - tooltipWidth - 8).clamp(8.0, double.infinity));
    final top = (position.dy + 12).clamp(8.0, (size.height - tooltipHeight - 8).clamp(8.0, double.infinity));
    final ratio = item.likeRatio < 0
        ? '∞'
        : item.likeRatio > 999
            ? '999+'
            : item.likeRatio.toStringAsFixed(2);
    final text = I18n.tr(
      '游玩数：${_commas(item.plays)}，点赞数：${_commas(item.likes)}，'
      '点踩数：${_commas(item.dislikes)}，点赞率：${(item.likeRate * 100).toStringAsFixed(2)}%，'
      '赞踩比：$ratio',
    );
    final entry = OverlayEntry(
      builder: (context) => Positioned(
        left: left,
        top: top,
        child: IgnorePointer(
          child: GlassContainer(
            useOwnLayer: true,
            quality: GlassQuality.standard,
            settings: MapLeaderboardCard._tooltipGlass,
            shape: const LiquidRoundedSuperellipse(borderRadius: 12),
            child: SizedBox(
              width: tooltipWidth,
              height: tooltipHeight,
              child: Padding(
                padding: const EdgeInsets.all(FgSpacing.gap / 2),
                child: Text(
                  text,
                  translate: false,
                  style: FgText.regular(fontSize: FgType.tiny, color: Palette.text),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    _tooltip = entry;
    Overlay.of(context, rootOverlay: true).insert(entry);
  }

  static String _commas(num value) {
    final text = value.round().toString();
    final buffer = StringBuffer();
    for (var i = 0; i < text.length; i++) {
      if (i > 0 && (text.length - i) % 3 == 0) buffer.write(',');
      buffer.write(text[i]);
    }
    return buffer.toString();
  }

  static String scoreText(double value) {
    if (value >= 1000000) return '${(value / 1000000).toStringAsFixed(1)}M';
    if (value >= 10000) return '${(value / 1000).toStringAsFixed(1)}K';
    return _commas(value);
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: FgMotion.of(280),
      curve: Curves.easeOutCubic,
      decoration: BoxDecoration(
        color: Palette.chatWhiteGlass,
        borderRadius: BorderRadius.circular(MapLeaderboardCard.radius),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(MapLeaderboardCard.radius),
        child: Padding(
          padding: const EdgeInsets.all(FgSpacing.gap),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                height: _headerHeight,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    '排行榜',
                    style: FgText.regular(fontSize: FgType.small, color: Palette.text),
                  ),
                ),
              ),
              Container(height: 1, color: Palette.borderSoft),
              Expanded(
                child: ValueListenableBuilder<int>(
                  valueListenable: MapStatsStore.revision,
                  builder: (context, _, __) {
                    final rows = MapStatsStore.leaderboard();
                    if (rows.isEmpty) {
                      return Center(
                        child: Text(
                          '暂无地图数据',
                          style: FgText.regular(fontSize: FgType.small, color: Palette.muted),
                        ),
                      );
                    }
                    final max = rows.map((row) => row.value).fold<double>(0, (a, b) => a > b ? a : b);
                    return FgScrollFade(
                      controller: _scroll,
                      builder: (controller) => ListView.builder(
                        controller: controller,
                        physics: const FgScrollPhysics(),
                        itemCount: rows.length,
                        itemExtent: _rowHeight,
                        itemBuilder: (context, index) => _Row(
                          row: rows[index],
                          ratio: max > 0 ? rows[index].value / max : 0,
                          onHover: (position) => _showTooltip(rows[index], position),
                          onLeave: _removeTooltip,
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Row extends StatefulWidget {
  const _Row({
    required this.row,
    required this.ratio,
    required this.onHover,
    required this.onLeave,
  });

  final MapLeaderRow row;
  final double ratio;
  final void Function(Offset position) onHover;
  final VoidCallback onLeave;

  @override
  State<_Row> createState() => _RowState();
}

class _RowState extends State<_Row> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final textColor = widget.row.stale ? Palette.muted : Palette.text;
    return MouseRegion(
      onEnter: (event) {
        setState(() => _hovered = true);
        widget.onHover(event.position);
      },
      onExit: (_) {
        setState(() => _hovered = false);
        widget.onLeave();
      },
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned.fill(
            child: AnimatedContainer(
              duration: FgMotion.of(150),
              curve: Curves.easeOutCubic,
              color: _hovered ? const Color(0x66FFFFFF) : const Color(0x00000000),
            ),
          ),
          // 进度条宽度跟随父级实际宽度，卡片被放进不同宽度的列时也能对齐。
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: 2,
            child: LayoutBuilder(
              builder: (context, constraints) => Align(
                alignment: Alignment.centerLeft,
                child: SizedBox(
                  width: constraints.maxWidth *
                      (widget.row.unscored ? 0 : widget.ratio),
                  child: Container(
                    color: _hovered ? Palette.accent : Palette.muted,
                  ),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: FgSpacing.gap / 2),
            child: Row(
              children: [
                SizedBox(
                  width: 22,
                  child: Text(
                    '${widget.row.rank}',
                    style: FgText.regular(fontSize: FgType.tiny, color: Palette.muted),
                  ),
                ),
                Expanded(
                  child: Text(
                    widget.row.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: FgText.regular(fontSize: FgType.tiny, color: textColor),
                  ),
                ),
                const SizedBox(width: FgSpacing.gap / 2),
                Text(
                  widget.row.unscored ? '-' : _MapLeaderboardCardState.scoreText(widget.row.value),
                  style: FgText.regular(fontSize: FgType.tiny, color: textColor),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
