import 'dart:async';

import 'package:flutter/material.dart';

import '../account/wishlist_store.dart';
import '../activities/activity_cache.dart';
import '../activities/activity_catalog.dart';
import '../activities/award_store.dart';
import '../activities/price_history_store.dart';
import '../shell/price_history_chart.dart';
import '../activities/store_carousel_store.dart';
import '../activities/store_detail_data.dart';
import '../i18n/i18n.dart';
import '../shell/dynamic_card.dart' show bodyEmojiSpans;
import '../shell/store_card.dart';
import '../theme/design_svg_icon.dart';
import '../shell/store_carousel.dart' show StoreCardRadius;
import '../shell/store_detail_page.dart';
import '../theme/grid.dart';
import '../theme/fg_ui.dart' hide Colors, Icons, Scaffold, Text;
import '../theme/typography.dart';
import '../theme/spacing.dart';
import '../theme/palette.dart';
import 'android_store_subpages.dart';
import 'android_store_tabs.dart';

/// Android 商品详情页：独立跳转页（Navigator 推送），不占用商店首页二级态。
///
/// 顶部沿用二级页已写好的「返回 + 标题」固定行，下方是与商店首页同款的
/// 标签行，分「详情 / 测评 / 购物 / 对比」4 页；所有字号固定 px/sp，内部不缩放。
class AndroidStoreDetailPage extends StatefulWidget {
  const AndroidStoreDetailPage({super.key, required this.activityId});

  final String activityId;

  @override
  State<AndroidStoreDetailPage> createState() =>
      _AndroidStoreDetailPageState();
}

class _AndroidStoreDetailPageState extends State<AndroidStoreDetailPage> {
  static const List<String> _tabs = <String>['详情', '测评', '购物', '对比'];

  String _tab = _tabs.first;
  double _wallAspect = 16 / 9;

  @override
  void initState() {
    super.initState();
    StoreDetailData.load(widget.activityId).then((_) {
      if (mounted) setState(() {});
    });
    AwardStore.load(widget.activityId).then((_) {
      if (mounted) setState(() {});
    });
    unawaited(PriceHistoryStore.load());
    unawaited(PriceHistoryStore.loadOwnedDates());
    _resolveWallAspect();
  }

  /// 异步读取壁纸原始宽高比，用于按原始比例满宽铺放并精确推导 logo 区尺寸。
  Future<void> _resolveWallAspect() async {
    final provider =
        ActivityCache.provider(ActivityCatalog.wallpaper(widget.activityId));
    final completer = Completer<double>();
    final stream = provider.resolve(ImageConfiguration.empty);
    late final ImageStreamListener listener;
    listener = ImageStreamListener(
      (info, _) {
        if (!completer.isCompleted) {
          final image = info.image;
          if (image.width > 0 && image.height > 0) {
            completer.complete(image.width / image.height);
          } else {
            completer.complete(16 / 9);
          }
        }
      },
      onError: (_, __) {
        if (!completer.isCompleted) completer.complete(16 / 9);
      },
    );
    stream.addListener(listener);
    final aspect = await completer.future;
    stream.removeListener(listener);
    if (mounted && (aspect - _wallAspect).abs() > 0.001) {
      setState(() => _wallAspect = aspect);
    }
  }

  @override
  void dispose() {
    PriceHistoryStore.clearHover();
    super.dispose();
  }

  String get _title {
    final name = StoreDetailData.name.value.trim();
    if (name.isNotEmpty) return name;
    for (final p in StoreCarouselStore.products.value) {
      if (p.id == widget.activityId) return p.name;
    }
    return I18n.tr('商店');
  }

  /// 右上角与 PC 一致：折扣曲线开关 + 愿望单按钮。
  List<Widget> _buildTitleActions() => [
        ValueListenableBuilder<bool>(
          valueListenable: PriceHistoryStore.expanded,
          builder: (context, expanded, _) => StoreCircleButton(
            icon: Icons.history,
            label: '历史价格',
            selected: expanded,
            iconBuilder: (color, size) => DesignSvgIcon(
              path: priceHistoryPath,
              color: color,
              size: size,
            ),
            onTap: () {
              PriceHistoryStore.toggle();
              // 折线图在购买卡内，展开时自动切到「购物」页确保可见。
              if (PriceHistoryStore.expanded.value) {
                setState(() => _tab = '购物');
              }
            },
          ),
        ),
        ValueListenableBuilder<List<WishlistEntry>>(
          valueListenable: WishlistStore.entries,
          builder: (context, _, __) {
            var name = StoreDetailData.name.value.trim();
            if (name.isEmpty) {
              for (final p in StoreCarouselStore.products.value) {
                if (p.id == widget.activityId) {
                  name = p.name;
                  break;
                }
              }
            }
            final added = name.isNotEmpty && WishlistStore.contains(name);
            return StoreCircleButton(
              icon: added ? Icons.favorite : Icons.favorite_border,
              label: added ? '移出愿望单' : '加入愿望单',
              selected: false,
              iconColor: added ? Palette.accent : Palette.text,
              iconBuilder: (color, size) => DesignSvgIcon(
                path:
                    added ? wishlistFilledPath : wishlistOutlinePath,
                color: color,
                size: size,
              ),
              onTap: name.isEmpty
                  ? () {}
                  : () => WishlistStore.toggle(widget.activityId, name),
            );
          },
        ),
      ];

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Palette.appBg,
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // 返回按钮 + 标题行：固定不动，与其余二级页完全一致。
            AndroidSubPageBar(
              title: _title,
              actions: _buildTitleActions(),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                  kAndroidGap, 6, kAndroidGap, 10),
              child: SizedBox(
                height: StoreCard.rowItemHeight,
                child: Center(
                  child: Builder(builder: (context) {
                    var rowWidth = FgSpacing.gap * (_tabs.length - 1);
                    for (final label in _tabs) {
                      rowWidth += StorePageTabs.measure(label);
                    }
                    return SizedBox(
                      width: rowWidth,
                      child: StorePageTabs(
                        labels: _tabs,
                        selected: _tab,
                        onChanged: (label) {
                    PriceHistoryStore.clearHover();
                    setState(() => _tab = label);
                  },
                      ),
                    );
                  }),
                ),
              ),
            ),
            Expanded(
              child: Stack(
                children: [
                  _buildTab(),
                  _buildHoverInfoOverlay(),
                ],
              ),
            ),
          ],
        ),
      );

  /// 折扣曲线展开时的四数据信息卡：悬浮于内容区最上方，不参与 Column 布局，
  /// 因此展开/收起不会挤压 ListView 视口高度、避免滚动中 68dp 跳动。
  Widget _buildHoverInfoOverlay() => ValueListenableBuilder<bool>(
        valueListenable: PriceHistoryStore.expanded,
        builder: (context, expanded, _) {
          // 非购物页直接移除浮层：回到购物页时以当前 opacity 初值重建，
          // 不会因切页而先淡出再淡入。
          if (_tab != '购物') return const SizedBox.shrink();
          return Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: AnimatedOpacity(
            opacity: expanded ? 1 : 0,
            duration: const Duration(milliseconds: 280),
            curve: Curves.easeOutCubic,
            child: IgnorePointer(
              ignoring: !expanded,
              child: ColoredBox(
                color: Palette.appBg,
                child: ValueListenableBuilder<List<String>>(
                  valueListenable: PriceHistoryStore.hoverFields,
                  builder: (context, fields, _) {
                    const labels = <String>['日期', '原价', '价格', '折扣'];
                    return Padding(
                      padding: const EdgeInsets.fromLTRB(
                          kAndroidGap, 0, kAndroidGap, kAndroidGap),
                    child: _AndroidDetailCard(
                      child: SizedBox(
                        height: 56,
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (var i = 0; i < labels.length; i++) ...[
                              if (i > 0)
                                Center(
                                  child: SizedBox(
                                    width: 1,
                                    height: 34,
                                    child: DecoratedBox(
                                      decoration: BoxDecoration(
                                        color: const Color(0x66FFFFFF),
                                      ),
                                    ),
                                  ),
                                ),
                              Expanded(
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Text(
                                      fields.length > i ? fields[i] : '—',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: FgText.regular(
                                        fontSize: FgType.small,
                                        color: Palette.text,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      labels[i],
                                      maxLines: 1,
                                      style: FgText.regular(
                                        fontSize: FgType.tiny,
                                        color: Palette.muted,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
          );
        },
      );

  Widget _buildTab() {
    switch (_tab) {
      case '测评':
        return _buildReviews();
      case '购物':
        return _buildPurchases();
      case '对比':
        return _buildCompare();
      default:
        return _buildInfo();
    }
  }

  /// 详情页：满宽原始比例壁纸（上正常下虚化）+ 下边界中心 1:2 logo 区
  /// + 1 安卓间距后的详情卡片 + 每张获奖图独立一张自适应卡片。
  Widget _buildInfo() => AndroidScrollFade(
        builder: (controller) => ListView(
          controller: controller,
          padding: EdgeInsets.only(bottom: androidBottomReserve(context)),
          children: [
            _buildWallHeader(MediaQuery.sizeOf(context).width),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                  kAndroidGap, kAndroidGap, kAndroidGap, 0),
              child: _AndroidDetailCard(
                child: storeDetailInfoBody(
                  widget.activityId,
                  showLogo: false,
                  gap: kAndroidGap,
                ),
              ),
            ),
            ValueListenableBuilder<List<ActivityAward>>(
              valueListenable: AwardStore.items,
              builder: (context, awards, _) => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final award in awards) ...[
                    const SizedBox(height: kAndroidGap),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: kAndroidGap),
                      child: LayoutBuilder(
                        builder: (context, constraints) => _AndroidDetailCard(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(
                                StoreCardRadius.value),
                            child: ConstrainedBox(
                              constraints: BoxConstraints(
                                  maxWidth: constraints.maxWidth),
                              child: Image(
                                image:
                                    ActivityCache.providerCached(award.url),
                                fit: BoxFit.contain,
                                gaplessPlayback: true,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      );

  /// 壁纸原始比例横屏满宽（无视左右间距），下边界中心放 logo 区：
  /// 高 = 壁纸高 1/3，宽 = 2 倍高（1:2），logo 最大化适配、无背景。
  Widget _buildWallHeader(double screenWidth) {
    final bgHeight = screenWidth / _wallAspect;
    final logoHeight = bgHeight / 3;
    final logoWidth = logoHeight * 2;
    return SizedBox(
      width: screenWidth,
      height: bgHeight + logoHeight / 2,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          ShaderMask(
            shaderCallback: (rect) => LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: const [
                Colors.white,
                Colors.white,
                Colors.transparent,
              ],
              stops: const [0.0, 0.55, 1.0],
            ).createShader(rect),
            blendMode: BlendMode.dstIn,
            child: Image(
              image: ActivityCache.provider(
                ActivityCatalog.wallpaper(widget.activityId),
              ),
              width: screenWidth,
              fit: BoxFit.fitWidth,
              gaplessPlayback: true,
              errorBuilder: (_, __, ___) => SizedBox(
                width: screenWidth,
                height: bgHeight,
              ),
            ),
          ),
          Positioned(
            left: (screenWidth - logoWidth) / 2,
            top: bgHeight - logoHeight / 2,
            width: logoWidth,
            height: logoHeight,
            child: Image(
              image: ActivityCache.providerCached(
                ActivityCatalog.logo(widget.activityId),
              ),
              fit: BoxFit.contain,
              gaplessPlayback: true,
            ),
          ),
        ],
      ),
    );
  }

  /// 测评页：按「本体 / DLC 名」分组，组名为主要色中字号左对齐标题，
  /// 插在内容区卡片之间；每条测评正文最多 5 行末尾省略，被省略卡片可点开全文。
  Widget _buildReviews() => AndroidScrollFade(
        builder: (controller) => ValueListenableBuilder<List<ReviewItem>>(
          valueListenable: StoreDetailData.reviews,
          builder: (context, reviews, _) {
            final groups = <String, List<ReviewItem>>{};
            for (final item in reviews) {
              groups
                  .putIfAbsent(storeReviewTabLabel(item), () => <ReviewItem>[])
                  .add(item);
            }
            // 本体组固定在前，其余 DLC 组按测评出现顺序排列。
            final order = <String>[
              if (groups.containsKey('本体')) '本体',
              ...groups.keys.where((k) => k != '本体'),
            ];
            // 只有确实存在多个分组时才显示分组标题，单组不显示。
            final showHeaders = order.length > 1;
            return ListView(
              controller: controller,
              padding: EdgeInsets.fromLTRB(kAndroidGap, 0, kAndroidGap,
                  androidBottomReserve(context)),
              children: [
                for (var g = 0; g < order.length; g++) ...[
                  if (showHeaders) ...[
                    if (g > 0) const SizedBox(height: kAndroidGap),
                    Text(
                      order[g],
                      maxLines: 1,
                      style: FgText.regular(
                        fontSize: FgType.medium,
                        color: Palette.text,
                      ),
                    ),
                    const SizedBox(height: kAndroidGap),
                  ] else if (g > 0)
                    const SizedBox(height: kAndroidGap),
                  for (var i = 0; i < groups[order[g]]!.length; i++) ...[
                    if (i > 0) const SizedBox(height: kAndroidGap),
                    Builder(builder: (context) {
                      final item = groups[order[g]]![i];
                      return LayoutBuilder(
                        builder: (context, constraints) {
                          final textWidth =
                              constraints.maxWidth - kAndroidGap * 2;
                          final truncated =
                              _reviewTruncated(item.text, textWidth);
                          Widget card = _AndroidDetailCard(
                            child: Padding(
                              padding: const EdgeInsets.all(kAndroidGap),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  storeReviewHeadRow(item),
                                  if (item.text.isNotEmpty) ...[
                                    const SizedBox(height: kAndroidGap * 0.5),
                                    RichText(
                                      strutStyle: storeReviewStrut(),
                                      maxLines: 5,
                                      overflow: TextOverflow.ellipsis,
                                      text: TextSpan(
                                        children: bodyEmojiSpans(
                                          item.text,
                                          storeReviewTextStyle(),
                                        ),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          );
                          if (truncated) {
                            card = GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () => Navigator.of(context).push(
                                androidCardRoute<void>(
                                  AndroidReviewFullPage(item: item),
                                ),
                              ),
                              child: card,
                            );
                          }
                          return card;
                        },
                      );
                    }),
                  ],
                ],
              ],
            );
          },
        ),
      );

  /// 测量测评正文在 5 行内是否会被省略。
  bool _reviewTruncated(String text, double maxWidth) {
    if (text.trim().isEmpty || maxWidth <= 0) return false;
    // 只用纯文本测量：bodyEmojiSpans 可能含 WidgetSpan，TextPainter 无法布局。
    final painter = TextPainter(
      text: TextSpan(text: text, style: storeReviewTextStyle()),
      strutStyle: storeReviewStrut(),
      textDirection: TextDirection.ltr,
      maxLines: 5,
      ellipsis: '…',
    )..layout(maxWidth: maxWidth);
    return painter.didExceedMaxLines;
  }

  /// 购物页：所有版本购买卡 + 已推出活动的 DLC 购买卡；
  /// 折扣曲线展开时购买卡长高并显示历史价折线图。
  Widget _buildPurchases() => ValueListenableBuilder<bool>(
        valueListenable: PriceHistoryStore.expanded,
        builder: (context, hoverExpanded, _) => AndroidScrollFade(
          // 顶部 56 + 1 间距被悬浮信息卡遮挡，虚化从卡片下沿按全局 0.14 淡入。
          topInset: hoverExpanded ? 56 + kAndroidGap : 0,
          builder: (controller) => ValueListenableBuilder<List<PurchaseItem>>(
          valueListenable: StoreDetailData.purchases,
          builder: (context, purchases, _) =>
              ValueListenableBuilder<List<PurchaseItem>>(
            valueListenable: StoreDetailData.dlcs,
            builder: (context, dlcs, _) => ValueListenableBuilder<bool>(
              valueListenable: StoreDetailData.isReleased,
              builder: (context, released, _) =>
                  ValueListenableBuilder<bool>(
                valueListenable: PriceHistoryStore.expanded,
                builder: (context, chartExpanded, _) {
                  final items = <PurchaseItem>[
                    ...purchases,
                    if (released) ...dlcs,
                  ];
                  // 卡片变形（3 格 ↔ 6 格）统一 280ms easeOutCubic 平滑过渡。
                  return ListView(
                    controller: controller,
                    padding: EdgeInsets.fromLTRB(kAndroidGap, 0,
                        kAndroidGap, androidBottomReserve(context)),
                    children: [
                      // 悬浮信息卡的占位在滚动内容内平滑伸缩，绝不改变 ListView 视口高度。
                      AnimatedSize(
                        duration: const Duration(milliseconds: 280),
                        curve: Curves.easeOutCubic,
                        alignment: Alignment.topCenter,
                        child: chartExpanded
                            ? const SizedBox(height: 56 + kAndroidGap)
                            : const SizedBox.shrink(),
                      ),
                      for (var i = 0; i < items.length; i++) ...[
                        if (i > 0) const SizedBox(height: kAndroidGap),
                        TweenAnimationBuilder<double>(
                          // 重进购物页时直接以当前展开态为初值，避免所有购买卡
                          // 先收起再展开；仅折扣曲线状态真正切换时才平滑变形。
                          tween: Tween<double>(
                            begin: chartExpanded ? 1 : 0,
                            end: chartExpanded ? 1 : 0,
                          ),
                          duration: const Duration(milliseconds: 280),
                          curve: Curves.easeOutCubic,
                          builder: (context, t, _) => _AndroidDetailCard(
                            height: FgGrid.cell * 3 + FgGrid.cell * 3.5 * t,
                            child: Stack(
                              children: [
                                SizedBox(
                                  height: FgGrid.cell * 3,
                                  child: storePurchaseCardBody(
                                    context,
                                    items[i],
                                    gap: kAndroidGap,
                                  ),
                                ),
                                if (!storeIsFreePrice(items[i].price))
                                  Positioned(
                                    left: 0,
                                    right: 0,
                                    bottom: 0,
                                    height: FgGrid.cell * 3.5,
                                    child: IgnorePointer(
                                      ignoring: t < 0.5,
                                      child: Opacity(
                                        opacity: t,
                                        child: PriceHistoryChart(
                                          item: items[i],
                                          axisFromWidth: true,
                                          gap: kAndroidGap,
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ],
                  );
                },
              ),
            ),
          ),
        ),
        ),
      );

  /// 对比页：版本对比矩阵卡片。
  Widget _buildCompare() => AndroidScrollFade(
        builder: (controller) => ValueListenableBuilder<List<PurchaseItem>>(
          valueListenable: StoreDetailData.purchases,
          builder: (context, purchases, _) => ListView(
            controller: controller,
            padding: EdgeInsets.fromLTRB(kAndroidGap, 0, kAndroidGap,
                androidBottomReserve(context)),
            children: [
              _AndroidDetailCard(
                child: StoreCompareCard(
                  purchases: purchases,
                  gap: kAndroidGap,
                ),
              ),
            ],
          ),
        ),
      );
}

/// 与商店其它 Android 页面一致的扁平卡片：无液态玻璃折射，仅半透明白底 + 同圆角。
class _AndroidDetailCard extends StatelessWidget {
  const _AndroidDetailCard({required this.child, this.height});

  final Widget child;
  final double? height;

  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        height: height,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: Palette.chatWhiteGlass,
          borderRadius: BorderRadius.circular(StoreCardRadius.value),
        ),
        child: child,
      );
}

/// 被省略测评的独立二级页：左上角返回按钮整行固定，下方完整测评卡片。
class AndroidReviewFullPage extends StatelessWidget {
  const AndroidReviewFullPage({super.key, required this.item});

  final ReviewItem item;

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Palette.appBg,
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const AndroidSubPageBar(title: ''),
            Expanded(
              child: AndroidScrollFade(
                builder: (controller) => ListView(
                  controller: controller,
                  padding: EdgeInsets.fromLTRB(kAndroidGap, 0, kAndroidGap,
                      androidBottomReserve(context)),
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        storeReviewHeadRow(item),
                        if (item.text.isNotEmpty) ...[
                          const SizedBox(height: kAndroidGap * 0.5),
                          RichText(
                            strutStyle: storeReviewStrut(),
                            text: TextSpan(
                              children: bodyEmojiSpans(
                                item.text,
                                storeReviewTextStyle(),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
}
