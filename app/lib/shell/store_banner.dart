import 'dart:io';

import 'package:flutter/material.dart' as fl;

import '../activities/activity_cache.dart';
import '../activities/activity_catalog.dart';
import '../i18n/i18n.dart';
import '../activities/store_banner_store.dart';
import '../theme/fg_ui.dart';
import '../theme/grid.dart';
import '../theme/image_decode.dart';
import '../theme/palette.dart';
import '../theme/spacing.dart';
import '../theme/typography.dart';

/// 商店首页横幅：满宽，高度固定为小窗 6 格 / 大窗 9 格。
/// 无投放广告且近 4 天（-1/0/+1/+2）无日程时数据层给出 null，整卡隐藏。
/// 布局沿用旧客户端：活动横幅 = 壁纸 + logo + 日程文本黑框 + 大号状态字；
/// 广告横幅 = 单张自适应铺满的广告图。
class StoreBannerCard extends StatelessWidget {
  const StoreBannerCard({super.key, this.radius = 12, this.height});

  final double radius;

  /// 显式指定高度（Android 按 Win 比例换算时传入）；为空时沿用 Win 网格高度。
  final double? height;

  @override
  Widget build(BuildContext context) {
    final explicitHeight = height;
    return ValueListenableBuilder<String>(
    valueListenable: I18n.locale,
    builder: (context, _, _) => ValueListenableBuilder<StoreBanner?>(
      valueListenable: StoreBannerStore.current,
      builder: (context, banner, _) {
        if (banner == null) return const SizedBox.shrink();
        return LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            final height = explicitHeight ?? (width >= FgGrid.cell * 28
                ? FgGrid.cell * 9
                : FgGrid.cell * 6);
            return ClipRRect(
              borderRadius: BorderRadius.circular(radius),
              child: DecoratedBox(
                decoration: const BoxDecoration(color: Palette.chatWhiteGlass),
                child: SizedBox(
                  width: width,
                  height: height,
                  child: banner.ad != null
                      ? _AdBanner(ad: banner.ad!)
                      : StoreActivityBanner(
                          activityId: banner.activityId ?? '',
                          text: banner.text,
                          kind: banner.kind,
                        ),
                ),
              ),
            );
          },
        );
      },
    ),
  );
  }
}

/// 活动横幅：壁纸铺满、压暗；上方 2/3 区由「logo 上方 1 间距 + 自适应 logo
/// （占满剩余高度）+ 日程名胶囊（固有高度）」铺满；下方 1/3 放状态字并垂直居中。
/// 状态字用壁纸莫奈取主色，不透明并带白色描边。
class StoreActivityBanner extends StatefulWidget {
  const StoreActivityBanner({
    required this.activityId,
    required this.text,
    required this.kind,
  });

  final String activityId;
  final String text;
  final StoreBannerKind kind;

  @override
  State<StoreActivityBanner> createState() => StoreActivityBannerState();
}

class StoreActivityBannerState extends State<StoreActivityBanner> {
  String? _colorId;
  Future<Color?>? _color;

  @override
  void initState() {
    super.initState();
    _prepareColor(widget.activityId);
  }

  @override
  void didUpdateWidget(covariant StoreActivityBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.activityId != widget.activityId) {
      _prepareColor(widget.activityId);
    }
  }

  /// Material You（莫奈）从本地壁纸取主色；壁纸缺失时用不透明粉兜底。
  void _prepareColor(String activityId) {
    if (_colorId == activityId) return;
    _colorId = activityId;
    final file = ActivityCache.existing(ActivityCatalog.wallpaper(activityId));
    if (file == null) {
      _color = Future<Color?>.value(null);
      return;
    }
    _color = fl.ColorScheme.fromImageProvider(
      provider: FgImageDecode.file(file),
      brightness: fl.Brightness.dark,
    ).then<Color?>((scheme) => scheme.primary).catchError((Object _) => null);
  }

  @override
  Widget build(BuildContext context) {
    // 横幅可能是 const 实例，父级重建会跳过它；这里直接监听语言，
    // 保证日程名与推出状态在切换显示语言时立即刷新。
    return ValueListenableBuilder<String>(
      valueListenable: I18n.locale,
      builder: (context, _, _) {
        return LayoutBuilder(
          builder: (context, constraints) {
            final height = constraints.maxHeight;
            return Stack(
              fit: StackFit.expand,
              children: [
                _FallbackImage(
                  urls: [ActivityCatalog.wallpaper(widget.activityId)],
                  fit: BoxFit.cover,
                ),
                const DecoratedBox(
                  decoration: BoxDecoration(color: Color(0x30303030)),
                ),
                Column(
                  children: [
                    SizedBox(
                      height: height * 2 / 3,
                      child: Column(
                        children: [
                          const SizedBox(height: FgSpacing.gap),
                          Expanded(
                            child: Center(
                              child: _FallbackImage(
                                urls: [ActivityCatalog.logo(widget.activityId)],
                                fit: BoxFit.contain,
                              ),
                            ),
                          ),
                          if (widget.text.isNotEmpty) ...[
                            const SizedBox(height: FgSpacing.gap),
                            _ScheduleLabel(text: I18n.tr(widget.text)),
                          ],
                        ],
                      ),
                    ),
                    SizedBox(
                      height: height / 3,
                      child: Center(
                        child: FutureBuilder<Color?>(
                          future: _color,
                          builder: (context, snapshot) => _OutlinedStatus(
                            text: I18n.tr(widget.kind.label),
                            color: snapshot.data ?? const Color(0xFFFF72B6),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            );
          },
        );
      },
    );
  }
}

/// 日程文字：黑色半透明底、圆角 4，宽度随文字自适应，不缩放字号。
class _ScheduleLabel extends StatelessWidget {
  const _ScheduleLabel({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      decoration: BoxDecoration(
        color: const Color(0xCD000000),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        text,
        translate: false,
        maxLines: 1,
        softWrap: false,
        marquee: false,
        style: FgText.regular(fontSize: FgType.small, color: Palette.text),
      ),
    );
  }
}

/// 状态字：壁纸取色填充 + 白色描边，全程不透明。
class _OutlinedStatus extends StatelessWidget {
  const _OutlinedStatus({required this.text, required this.color});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final style = FgText.regular(fontSize: FgType.large, color: color);
    return Stack(
      alignment: Alignment.center,
      children: [
        Text(
          text,
          translate: false,
          maxLines: 1,
          marquee: false,
          style: style.copyWith(
            color: null,
            foreground: Paint()
              ..style = PaintingStyle.stroke
              ..color = Colors.white
              ..strokeWidth = 2
              ..strokeJoin = StrokeJoin.round,
          ),
        ),
        Text(text, translate: false, maxLines: 1, marquee: false, style: style),
      ],
    );
  }
}

/// 广告横幅：图片自适应铺满卡片，不放文本、不做模糊底。
class _AdBanner extends StatelessWidget {
  const _AdBanner({required this.ad});

  final StoreAd ad;

  @override
  Widget build(BuildContext context) => _FallbackImage(
    urls: [
      StoreAdCatalog.picture(ad.code),
      StoreAdCatalog.pictureLegacy(ad.code),
    ],
    fit: BoxFit.cover,
  );
}

/// 本地图片：按候选路径依次找本地缓存，全部缺失时留空底色。
/// 线上地址只作为后续下载来源，当前不直接联网读取。
class _FallbackImage extends StatelessWidget {
  const _FallbackImage({required this.urls, required this.fit});

  final List<String> urls;
  final BoxFit fit;

  @override
  Widget build(BuildContext context) {
    File? file;
    for (final url in urls) {
      file = ActivityCache.existing(url);
      if (file != null) break;
    }
    if (file == null) {
      return const DecoratedBox(
        decoration: BoxDecoration(color: Palette.chatWhiteGlass),
      );
    }
    return Image(
      image: FgImageDecode.file(file),
      fit: fit,
      filterQuality: FilterQuality.medium,
    );
  }
}
