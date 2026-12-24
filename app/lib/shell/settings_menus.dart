import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../help/menu_animation.dart';
import '../i18n/i18n.dart';
import '../local_settings.dart';
import '../theme/fg_ui.dart';
import '../theme/palette.dart';
import '../theme/spacing.dart';
import '../theme/typography.dart';

/// FGSteam 下拉「个性设置」二级面板。
/// 由原「每日运势」「影音媒体」合并而来，共 5 项独立勾选；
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
/// 文本与勾选框之间的最小间距：宽度公式与行内布局共用，最长译文也不贴框。
const double _checkGap = FgSpacing.gap * 0.5;

List<String> _personalizationLabels() => <String>[
      I18n.tr('减少运势通知频率'),
      I18n.tr('禁用运势通知音效'),
      I18n.tr('启用动态视频壁纸'),
      I18n.tr('启用全局音乐播放'),
      I18n.tr('启用顶栏歌词显示'),
    ];

double get personalizationSubmenuWidth => FgMenuSpec.widthFor(
      _personalizationLabels(),
      trailingWidth: _checkWidth + _checkGap,
    );
double get settingsSubmenuHeight => FgMenuSpec.heightFor(5);

/// 「个性设置」二级面板：5 项独立勾选。
/// 前两项控制运势通知，后两项控制动态视频壁纸与全局音乐播放，
/// 末项控制顶栏歌词显示。
class PersonalizationSubmenu extends StatelessWidget {
  const PersonalizationSubmenu({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String>(
      valueListenable: I18n.locale,
      builder: (context, _, __) => ValueListenableBuilder<bool>(
        valueListenable: LocalSettings.fortuneOncePerDay,
        builder: (context, oncePerDay, _) => ValueListenableBuilder<bool>(
          valueListenable: LocalSettings.fortuneSilent,
          builder: (context, silent, _) => ValueListenableBuilder<bool>(
            valueListenable: LocalSettings.wallpaperVideo,
            builder: (context, video, _) => ValueListenableBuilder<bool>(
              valueListenable: LocalSettings.musicGlobal,
              builder: (context, global, _) => ValueListenableBuilder<bool>(
                valueListenable: LocalSettings.topBarLyrics,
                builder: (context, lyrics, _) => _panel(
                  width: personalizationSubmenuWidth,
                  children: <Widget>[
                    _CheckItem(
                      label: I18n.tr('减少运势通知频率'),
                      selected: oncePerDay,
                      onTap: () =>
                          LocalSettings.setFortuneOncePerDay(!oncePerDay),
                    ),
                    _CheckItem(
                      label: I18n.tr('禁用运势通知音效'),
                      selected: silent,
                      onTap: () => LocalSettings.setFortuneSilent(!silent),
                    ),
                    _CheckItem(
                      label: I18n.tr('启用动态视频壁纸'),
                      selected: video,
                      onTap: () => LocalSettings.setWallpaperVideo(!video),
                    ),
                    _CheckItem(
                      label: I18n.tr('启用全局音乐播放'),
                      selected: global,
                      onTap: () => LocalSettings.setMusicGlobal(!global),
                    ),
                    _CheckItem(
                      label: I18n.tr('启用顶栏歌词显示'),
                      selected: lyrics,
                      onTap: () => LocalSettings.setTopBarLyrics(!lyrics),
                    ),
                  ],
                ),
              ),
            ),
          ),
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
              const SizedBox(width: _checkGap),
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
