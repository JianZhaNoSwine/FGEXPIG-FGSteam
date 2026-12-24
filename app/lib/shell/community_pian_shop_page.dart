import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart' show AssetImage;

import '../account/auth_store.dart';
import '../activities/activity_cache.dart';
import '../activities/activity_catalog.dart';
import '../activities/map_store.dart';
import '../activities/pian_shop_store.dart';
import '../currency/currency.dart';
import '../currency/currency_store.dart';
import '../theme/image_decode.dart';
import '../i18n/i18n.dart';
import '../theme/fade_edge.dart';
import '../theme/fg_ui.dart';
import '../theme/grid.dart';
import '../theme/motion.dart';
import '../theme/palette.dart';
import '../theme/scroll_behavior.dart';
import '../theme/spacing.dart';
import '../theme/typography.dart';
import 'app_toast.dart';
import 'store_carousel.dart' show StoreCardRadius;
import 'store_product_grid.dart' show StorePriceTag;
import 'currency_bar.dart' show CurrencyIcon;

/// 社区「猪片商店」页：与商店首页「所有活动」网格同款卡片阵列，
/// 小窗 2 列 / 大窗 3 列，每项高 3 格，固定几何、末行留空不拉伸。
/// 前 6 项为货币兑换（图标 + 数量角标），后 2 项为游戏兑换（游戏封面）。
/// 购买方式为长按价签 3 秒（从左到右粉色填充进度），不是点卡片。
class CommunityPianShopPage extends StatefulWidget {
  const CommunityPianShopPage({super.key});

  @override
  State<CommunityPianShopPage> createState() => _CommunityPianShopPageState();
}

class _CommunityPianShopPageState extends State<CommunityPianShopPage> {
  /// 平滑滚动控制器：滚轮与拖拽都走补间动画（FgScrollPhysics + FgScrollController）。
  final FgScrollController _scroll = FgScrollController();

  @override
  void initState() {
    super.initState();
    // 商品列表自身只读、轻量。库存由 AppShell 全局加载并通过 revision 通知，
    // 这里不再重复触发 MapStore.load()（其多表拉取是进入本页卡顿的根因）。
    PianShopStore.load();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _redeem(PianShopItem item) async {
    if (!AuthStore.signedIn) {
      AppToasts.show('请先登录', '登录后才能兑换');
      return;
    }
    final balance = CurrencyStore.amountOf(Currency.zhupian);
    if (balance < item.costPian) {
      AppToasts.showError('兑换失败', '猪片不足');
      return;
    }
    final result = await PianShopStore.redeem(item.id);
    if (!mounted) return;
    if (result == null || result['ok'] != true) {
      AppToasts.showError('兑换失败', '请稍后重试');
      return;
    }
    AppToasts.show('兑换成功', item.name);
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<List<PianShopItem>>(
    valueListenable: PianShopStore.items,
    builder: (context, items, _) {
      return LayoutBuilder(
        builder: (context, constraints) {
          final columns = constraints.maxWidth >= FgGrid.cell * 28 ? 3 : 2;
          final gap = FgSpacing.gap;
          final cardWidth =
              (constraints.maxWidth - gap * (columns - 1)) / columns;
          final rows = <Widget>[
            const SizedBox(height: FgSpacing.gap),
          ];
          for (var i = 0; i < items.length; i += columns) {
            final end = (i + columns < items.length) ? i + columns : items.length;
            final row = <Widget>[];
            for (var j = i; j < end; j++) {
              if (row.isNotEmpty) row.add(const SizedBox(width: FgSpacing.gap));
              row.add(
                RepaintBoundary(
                  child: SizedBox(
                    width: cardWidth,
                    child: _PianShopCard(item: items[j], onRedeem: _redeem),
                  ),
                ),
              );
            }
            rows.add(
              SizedBox(
                height: FgGrid.cell * 3,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: row,
                ),
              ),
            );
            if (end < items.length) rows.add(const SizedBox(height: FgSpacing.gap));
          }
          // 与商店主页网格一致：最后一行下方保留 1 间距。
          if (items.isNotEmpty) rows.add(const SizedBox(height: FgSpacing.gap));
          // 与商店/社区其它页一致：按实际滚动位置自动决定上下虚化，
          // 不再用 FgFadeEdges(fadeTop/fadeBottom 默认 true) 导致一直虚化。
          return FgScrollFade(
            controller: _scroll,
            builder: (controller) => ScrollConfiguration(
              behavior: FgScrollBehavior(),
              child: ListView(
                controller: controller,
                physics: const FgScrollPhysics(),
                children: rows,
              ),
            ),
          );
        },
      );
    },
  );
}

/// 单个猪片商品卡片：排版严格对齐商店首页 StoreProductCard。
/// 左缩略图（货币图标/游戏封面）+ 右「名称/截止日期」与右下价签。
class _PianShopCard extends StatefulWidget {
  const _PianShopCard({required this.item, required this.onRedeem});

  final PianShopItem item;
  final Future<void> Function(PianShopItem) onRedeem;

  @override
  State<_PianShopCard> createState() => _PianShopCardState();
}

class _PianShopCardState extends State<_PianShopCard> {
  bool _hovered = false;

  Currency get _currency => switch (widget.item.category) {
    'stone' => Currency.stone,
    'makeup_card' => Currency.makeupCard,
    _ => Currency.coin,
  };

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final thumbWidth = FgGrid.cell * 3.5;
    final thumbHeight = FgGrid.cell * 2;
    final textStyle = FgText.regular(fontSize: FgType.small, color: Palette.text);
    final deadline = item.validUntil.isEmpty
        ? I18n.tr('永久有效')
        : I18n.tr('截止：${item.validUntil}');
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: AnimatedContainer(
        duration: FgMotion.of(160),
        curve: Curves.easeOutCubic,
        padding: const EdgeInsets.all(FgSpacing.gap),
        decoration: BoxDecoration(
          color: _hovered ? const Color(0x66FFFFFF) : Palette.chatWhiteGlass,
          borderRadius: BorderRadius.circular(StoreCardRadius.value),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: SizedBox(
                width: thumbWidth,
                height: thumbHeight,
                child: item.isGame
                    ? Image(
                        image: ActivityCache.providerCached(
                          ActivityCatalog.wallpaper(item.activityId),
                        ),
                        fit: BoxFit.cover,
                        gaplessPlayback: true,
                      )
                    : _CurrencyArt(currency: _currency, amount: item.amount),
              ),
            ),
            const SizedBox(width: FgSpacing.gap),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // 上半区：名称左上、截止日期左下（与商店「发行于」同一位置）。
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textStyle,
                        ),
                        const Spacer(),
                        Text(
                          deadline,
                          translate: false,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: FgText.regular(
                            fontSize: FgType.tiny,
                            color: Palette.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  // 下半区：价签右下；长按 3 秒购买，粉色填充进度。
                  Expanded(
                    child: Align(
                      alignment: Alignment.bottomRight,
                      child: _PianPriceTag(
                        item: item,
                        onHoldComplete: () => widget.onRedeem(item),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 货币兑换图标区：中央货币图标 + 右下角数量（小字号主要色）。
class _CurrencyArt extends StatelessWidget {
  const _CurrencyArt({required this.currency, required this.amount});

  final Currency currency;
  final int amount;

  /// 前 6 个兑换卡背景图（包内 assets/ui/ps.webp），缺失时回退纯色。
  static String? _backgroundPath() => CurrencyAssets.resolveStem('ps');

  @override
  Widget build(BuildContext context) {
    final background = _backgroundPath();
    return Container(
      decoration: background == null
          ? const BoxDecoration(color: Color(0xFF2E2E30))
          : BoxDecoration(
            image: DecorationImage(
              image: FgImageDecode.cap(AssetImage(background)),
              fit: BoxFit.cover,
            ),
          ),
      child: Stack(
        children: [
          Center(
            child: CurrencyIcon(currency: currency, size: FgGrid.cell * 1.2),
          ),
          Positioned(
            right: FgSpacing.gap * 0.3,
            bottom: FgSpacing.gap * 0.3,
            child: Text(
              '$amount',
              translate: false,
              style: FgText.regular(
                fontSize: FgType.small,
                color: Palette.text,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 猪片价签：图标 + 所需猪片数。游戏项若库存已包含则显示「已拥有」。
/// 长按 3 秒触发兑换，进度以从左到右的粉色填充展示；松开/移出取消。
class _PianPriceTag extends StatefulWidget {
  const _PianPriceTag({required this.item, required this.onHoldComplete});

  final PianShopItem item;
  final Future<void> Function() onHoldComplete;

  @override
  State<_PianPriceTag> createState() => _PianPriceTagState();
}

class _PianPriceTagState extends State<_PianPriceTag>
    with SingleTickerProviderStateMixin {
  static const Duration _holdDuration = Duration(seconds: 3);

  late final AnimationController _hold = AnimationController(
    vsync: this,
    duration: _holdDuration,
  );

  bool _owned = false;
  bool _affordable = true;

  @override
  void initState() {
    super.initState();
    _hold.addStatusListener(_onStatus);
    _syncOwned();
    _syncAffordable();
    MapStore.revision.addListener(_syncOwned);
    CurrencyStore.balances.addListener(_syncAffordable);
  }

  @override
  void didUpdateWidget(covariant _PianPriceTag oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.id != widget.item.id) {
      _hold.reset();
      _syncOwned();
      _syncAffordable();
    }
  }

  @override
  void dispose() {
    MapStore.revision.removeListener(_syncOwned);
    CurrencyStore.balances.removeListener(_syncAffordable);
    _hold.removeStatusListener(_onStatus);
    _hold.dispose();
    super.dispose();
  }

  void _syncOwned() {
    final item = widget.item;
    final owned = item.isGame &&
        MapStore.ownershipAvailable &&
        MapStore.ownedActivityIds.contains(item.activityId);
    if (owned != _owned && mounted) setState(() => _owned = owned);
  }

  /// 猪片不足时禁用长按，文本改用次要色；余额变化即时反映。
  void _syncAffordable() {
    final affordable =
        CurrencyStore.amountOf(Currency.zhupian) >= widget.item.costPian;
    if (affordable != _affordable && mounted) {
      setState(() {
        _affordable = affordable;
        if (!affordable) _hold.reset();
      });
    }
  }

  void _onStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed) {
      _hold.reset();
      unawaited(widget.onHoldComplete());
    }
  }

  void _start() {
    if (_owned || !_affordable) return;
    _hold.forward(from: 0);
  }

  void _cancel() {
    if (_hold.isAnimating) _hold.reset();
  }

  /// 前缀/价格/后缀之间的固定间距：0.3 格。
  static const double _innerGap = FgGrid.cell * 0.3;

  @override
  Widget build(BuildContext context) {
    // 已拥有：完全沿用商店页 StorePriceTag 的原样，不做任何改动。
    if (_owned) {
      return StorePriceTag(
        price: '${widget.item.costPian}',
        owned: true,
      );
    }

    // 猪片不足时仅文本改次要色，其余样式不变（用户要求只改这两项）。
    final style = FgText.regular(
      fontSize: FgType.small,
      color: _affordable ? Palette.text : Palette.muted,
    );
    // 长按式价签：固定撑满右侧列（与插件页卡片按钮同宽），内容居中；
    // 松开/移出取消，长按满立即兑换。
    return Listener(
      onPointerDown: (_) => _start(),
      onPointerUp: (_) => _cancel(),
      onPointerCancel: (_) => _cancel(),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: AnimatedBuilder(
          animation: _hold,
          builder: (context, child) => SizedBox(
            width: double.infinity,
            child: Container(
              height: FgGrid.cell * 0.8,
              decoration: BoxDecoration(
                color: Palette.chatWhiteGlass,
                borderRadius: BorderRadius.circular(FgRadius.small),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(FgRadius.small),
                child: LayoutBuilder(
                  builder: (context, box) => Stack(
                    alignment: Alignment.center,
                    children: [
                      // 从左到右的粉色填充进度：宽度 = 容器宽 × 长按进度。
                      if (_hold.value > 0)
                        Positioned(
                          left: 0,
                          top: 0,
                          bottom: 0,
                          width: box.maxWidth * _hold.value,
                          child: Container(color: Palette.chatPinkGlass),
                        ),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text('长按', maxLines: 1, marquee: false, style: style),
                          SizedBox(width: _innerGap),
                          CurrencyIcon(
                            currency: Currency.zhupian,
                            size: FgGrid.cell * 0.6,
                          ),
                          SizedBox(width: FgSpacing.gap * 0.25),
                          Text(
                            '${widget.item.costPian}',
                            translate: false,
                            maxLines: 1,
                            marquee: false,
                            style: style,
                          ),
                          SizedBox(width: _innerGap),
                          Text('兑换', maxLines: 1, marquee: false, style: style),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
