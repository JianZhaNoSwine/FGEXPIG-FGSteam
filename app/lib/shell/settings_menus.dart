import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../help/menu_animation.dart';
import '../i18n/i18n.dart';
import '../local_settings.dart';
import '../theme/fg_ui.dart';
import '../theme/palette.dart';
import '../theme/typography.dart';

/// FGSteam 下拉「每日运势」「视频媒体」与「音乐媒体」二级面板。
/// 与「显示语言」「开发者选项」共用同一套玻璃、尺寸与勾选样式。
const LiquidGlassSettings _menuGlass = LiquidGlassSettings(
  glassColor: Color(0x33FFFFFF),
  thickness: 16,
  blur: 6,
  refractiveIndex: 1.18,
  lightIntensity: 0.5,
  saturation: 1.3,
  glowIntensity: 0.4,
  rimLight: 0.3,
  rimShade: 0.1,
);

const double _checkWidth = 16;

List<String> _fortuneLabels() => <String>[
      I18n.tr('减少通知出现频率'),
      I18n.tr('禁用通知音效'),
    ];

List<String> _videoLabels() => <String>[
      I18n.tr('默认'),
      I18n.tr('动态'),
    ];

List<String> _musicLabels() => <String>[
      I18n.tr('默认'),
      I18n.tr('全局'),
    ];

double get fortuneSubmenuWidth =>
    FgMenuSpec.widthFor(_fortuneLabels(), trailingWidth: _checkWidth);
double get videoSubmenuWidth =>
    FgMenuSpec.widthFor(_videoLabels(), trailingWidth: _checkWidth);
double get musicSubmenuWidth =>
    FgMenuSpec.widthFor(_musicLabels(), trailingWidth: _checkWidth);
double get settingsSubmenuHeight => FgMenuSpec.heightFor(2);

/// 「每日运势」二级面板：两项独立勾选。
class FortuneSubmenu extends StatelessWidget {
  const FortuneSubmenu({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String>(
      valueListenable: I18n.locale,
      builder: (context, _, __) => ValueListenableBuilder<bool>(
        valueListenable: LocalSettings.fortuneOncePerDay,
        builder: (context, oncePerDay, _) => ValueListenableBuilder<bool>(
          valueListenable: LocalSettings.fortuneSilent,
          builder: (context, silent, _) => _panel(
            width: fortuneSubmenuWidth,
            children: <Widget>[
              _CheckItem(
                label: I18n.tr('减少通知出现频率'),
                selected: oncePerDay,
                onTap: () =>
                    LocalSettings.setFortuneOncePerDay(!oncePerDay),
              ),
              _CheckItem(
                label: I18n.tr('禁用通知音效'),
                selected: silent,
                onTap: () => LocalSettings.setFortuneSilent(!silent),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 「视频媒体」二级面板：默认 / 动态互斥，默认使用静态图片壁纸。
class VideoSubmenu extends StatelessWidget {
  const VideoSubmenu({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String>(
      valueListenable: I18n.locale,
      builder: (context, _, __) => ValueListenableBuilder<bool>(
        valueListenable: LocalSettings.wallpaperVideo,
        builder: (context, video, _) => _panel(
          width: videoSubmenuWidth,
          children: <Widget>[
            _CheckItem(
              label: I18n.tr('默认'),
              selected: !video,
              onTap: () => LocalSettings.setWallpaperVideo(false),
            ),
            _CheckItem(
              label: I18n.tr('动态'),
              selected: video,
              onTap: () => LocalSettings.setWallpaperVideo(true),
            ),
          ],
        ),
      ),
    );
  }
}

/// 「音乐媒体」二级面板：默认 / 全局互斥，始终有且仅有一项勾选。
class MusicSubmenu extends StatelessWidget {
  const MusicSubmenu({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String>(
      valueListenable: I18n.locale,
      builder: (context, _, __) => ValueListenableBuilder<bool>(
        valueListenable: LocalSettings.musicGlobal,
        builder: (context, global, _) => _panel(
          width: musicSubmenuWidth,
          children: <Widget>[
            _CheckItem(
              label: I18n.tr('默认'),
              selected: !global,
              onTap: () => LocalSettings.setMusicGlobal(false),
            ),
            _CheckItem(
              label: I18n.tr('全局'),
              selected: global,
              onTap: () => LocalSettings.setMusicGlobal(true),
            ),
          ],
        ),
      ),
    );
  }
}

Widget _panel({required double width, required List<Widget> children}) {
  return GlassContainer(
    useOwnLayer: true,
    quality: GlassQuality.standard,
    settings: _menuGlass,
    shape: const LiquidRoundedSuperellipse(borderRadius: 12),
    child: SizedBox(
      width: width,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: FgMenuSpec.verticalGap),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      ),
    ),
  );
}

/// 勾选项：文字已是译文，不重复翻译、不省略、不跑马灯。
class _CheckItem extends StatefulWidget {
  const _CheckItem({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_CheckItem> createState() => _CheckItemState();
}

class _CheckItemState extends State<_CheckItem> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: Container(
          height: FgMenuSpec.itemHeight,
          padding: const EdgeInsets.symmetric(
            horizontal: FgMenuSpec.horizontalPad,
          ),
          alignment: Alignment.centerLeft,
          color: _hover ? Palette.chatWhiteGlass : null,
          child: Row(
            children: <Widget>[
              Text(
                widget.label,
                translate: false,
                marquee: false,
                style: FgText.regular(
                  fontSize: FgType.small,
                  color: widget.selected ? Palette.accent : Palette.text,
                  height: 1.0,
                ),
              ),
              const Spacer(),
              Container(
                width: _checkWidth,
                height: _checkWidth,
                decoration: BoxDecoration(
                  color: widget.selected ? Palette.accent : null,
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(
                    color: widget.selected ? Palette.accent : Palette.muted,
                    width: 1.2,
                  ),
                ),
                child: widget.selected
                    ? Center(
                        child: Text(
                          '✓',
                          translate: false,
                          marquee: false,
                          style: FgText.regular(
                            fontSize: 11,
                            height: 1.0,
                            color: const Color(0xFF0B0B0D),
                          ),
                        ),
                      )
                    : null,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
