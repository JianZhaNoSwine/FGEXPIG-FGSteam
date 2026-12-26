import 'dart:math' as math;

import '../activities/activity_cache.dart';
import '../activities/activity_catalog.dart';
import '../activities/map_store.dart';
import '../activities/store_carousel_store.dart';
import '../i18n/i18n.dart';
import '../theme/fg_ui.dart';
import '../theme/grid.dart';
import '../theme/palette.dart';
import '../theme/spacing.dart';
import '../theme/typography.dart';
import '../theme/motion.dart';
import 'store_carousel.dart'
    show StoreArtKeys, StoreCardRadius, StoreDetailOpened, StoreDetailOrigin;

/// 商店首页轮播下方的「所有活动」网格：全部 display=1 活动由新至旧排列。
/// 小窗 2 列 / 大窗 3 列，每项高 3 格；沿用旧客户端卡片样式
///（左壁纸缩略图 + 右名称/标签/发行日期 + 右侧价格），无筛选列与排序器。
class StoreProductGrid extends StatelessWidget {
  const StoreProductGrid({super.key, required this.onOpenDetail});

  /// 点卡片进入对应活动的商品详情页，并带上缩略图位置。
  final StoreDetailOpened onOpenDetail;

  /// 小窗 23 格、大窗 32 格；取中间 28 格作为列数切换阈值。
  static const double _threeColumnThreshold = FgGrid.cell * 28;

  @override
  Widget build(
    BuildContext context,
  ) => ValueListenableBuilder<List<StoreProduct>>(
    valueListenable: StoreCarouselStore.products,
    builder: (context, products, _) {
      if (products.isEmpty) return const SizedBox.shrink();
      return LayoutBuilder(
        builder: (context, constraints) {
          final columns = constraints.maxWidth >= _threeColumnThreshold ? 3 : 2;
          final gap = FgSpacing.gap;
          final rowHeight = FgGrid.cell * 3;
          // 列宽按满行固定计算，最后一行缺项时保留空位，不把余下卡片拉宽。
          final cardWidth =
              (constraints.maxWidth - gap * (columns - 1)) / columns;
          final rows = <Widget>[];
          for (var i = 0; i < products.length; i += columns) {
            final end = (i + columns < products.length)
                ? i + columns
                : products.length;
            final row = <Widget>[];
            for (var j = i; j < end; j++) {
              if (row.isNotEmpty) row.add(const SizedBox(width: FgSpacing.gap));
              row.add(
                RepaintBoundary(
                  child: SizedBox(
                    width: cardWidth,
                    child: StoreProductCard(
                      product: products[j],
                      onOpenDetail: onOpenDetail,
                      showOwned: true,
                    ),
                  ),
                ),
              );
            }
            rows.add(
              SizedBox(
                height: rowHeight,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: row,
                ),
              ),
            );
            if (end < products.length) {
              rows.add(const SizedBox(height: FgSpacing.gap));
            }
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: rows,
          );
        },
      );
    },
  );
}

/// 统一的「已拥有」判定，供网格卡、轮播、热销榜、折扣页共用。
/// 口径与搜索页「仅显示库中」一致：游戏按活动 id（任意版本），
/// DLC 按账号实际拥有的版本或内容覆盖判定；未登录/库存不可用一律不显示已拥有。
bool storeProductOwned(StoreProduct product) {
  if (!MapStore.ownershipAvailable) return false;
  return product.isDlc
      ? MapStore.ownsDlc(product.id, product.name, product.dlcContents)
      : MapStore.ownedActivityIds.contains(product.id);
}

/// 轮播条只有活动 id（无 DLC 信息），按活动 id 判定「已拥有任意版本」。
bool storeActivityOwned(String activityId) =>
    MapStore.ownershipAvailable &&
    MapStore.ownedActivityIds.contains(activityId);

/// 单个活动卡片：整卡 hover 淡白玻璃底，左侧壁纸缩略图，
/// 右侧名称（当前语言）/ 标签（次要色）/ 发行日期（次要色），最右价格。
class StoreProductCard extends StatefulWidget {
  const StoreProductCard({
    super.key,
    required this.product,
    required this.onOpenDetail,
    this.showOwned = false,
  });

  final StoreProduct product;
  final StoreDetailOpened onOpenDetail;

  /// 商店首页/个人日历/搜索/愿望单/折扣页等商品卡片：账号已拥有任意版本
  /// 时价签显示 OWNED；购物车/详情页等保持原价签。
  final bool showOwned;

  /// 与搜索页「仅显示库中」完全相同的拥有口径：游戏按活动 id（任意
  /// 版本），DLC 按账号实际拥有的版本或内容覆盖判定。
  bool _isOwned(StoreProduct product) => storeProductOwned(product);

  @override
  State<StoreProductCard> createState() => StoreProductCardState();
}

class StoreProductCardState extends State<StoreProductCard> {
  bool _hovered = false;

  /// 一镜到底从左侧缩略图本身放大，而不是整张卡片。
  /// 按活动 id 共享 key，返回时列表重建后仍能找到这张图的新位置。
  GlobalKey get _artKey => StoreArtKeys.grid(widget.product.artIdentity);

  StoreDetailOrigin _origin() {
    final render = _artKey.currentContext?.findRenderObject();
    final rect = (render is RenderBox && render.hasSize)
        ? globalBoxRect(render)
        : Rect.zero;
    return StoreDetailOrigin(
      rect: rect,
      image: ActivityCache.providerCached(
        ActivityCatalog.wallpaper(widget.product.id),
      ),
      artKey: _artKey,
    );
  }

  /// 统一用中文数据名作 i18n key，交给自定义 Text 翻译；
  /// 非中文语言不再切换成 englishName，否则日文卡片会显示英文活动名。
  static String _localizedName(StoreProduct product) =>
      product.name.isNotEmpty ? product.name : product.englishName;

  @override
  Widget build(BuildContext context) {
    final p = widget.product;
    final thumbWidth = FgGrid.cell * 3.5;
    final thumbHeight = FgGrid.cell * 2;
    // 日期里的原始空格去掉，由 FgText 全局规则按中英边界自动补 U+2009。
    final released = p.releaseDate.replaceAll(RegExp(r'\s'), '');
    final textStyle = FgText.regular(
      fontSize: FgType.small,
      color: Palette.text,
    );
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => widget.onOpenDetail(widget.product.id, _origin()),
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
              Stack(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: SizedBox(
                      key: _artKey,
                      width: thumbWidth,
                      height: thumbHeight,
                      child: Image(
                        image: ActivityCache.providerCached(
                          ActivityCatalog.wallpaper(p.id),
                        ),
                        fit: BoxFit.cover,
                        gaplessPlayback: true,
                      ),
                    ),
                  ),
                  // DLC 角标：右下角 45° 紫色彩带，裁在图片圆角内。
                  // 沿用最初版的右/下负偏移定位，再向右下角挪一点。
                  if (p.isDlc)
                    Positioned(
                      left: 0,
                      top: 0,
                      width: thumbWidth,
                      height: thumbHeight,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: Stack(
                          children: [
                            Positioned(
                              right: -thumbWidth * 0.34,
                              bottom: -thumbHeight * 0.24,
                              child: Transform.rotate(
                                angle: -math.pi / 4,
                                child: Container(
                                  width: thumbWidth * 1.25,
                                  height: FgType.small * 1.6,
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF6A4C93),
                                    border: Border.all(
                                      color: Colors.white,
                                      width: 1,
                                    ),
                                  ),
                                  child: Center(
                                    // 彩带中心在图片底边附近，文字留在几何中心会被裁掉；
                                    // 沿带子局部 x 向右移，让 DLC 落在图片内可视段正中。
                                    child: Transform.translate(
                                      offset: Offset(thumbWidth * 0.22, 0),
                                      child: Text(
                                        'DLC',
                                        maxLines: 1,
                                        marquee: false,
                                        style: FgText.regular(
                                          fontSize: FgType.small,
                                          color: Palette.text,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(width: FgSpacing.gap),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // 上半区：活动名左上、发行日期左下。
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _localizedName(p),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textStyle,
                          ),
                          const Spacer(),
                          if (released.isNotEmpty)
                            Text(
                              '${I18n.tr('发行于')}：$released',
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
                    // 下半区：价签右下。
                    Expanded(
                      child: Align(
                        alignment: Alignment.bottomRight,
                        child: ValueListenableBuilder<int>(
                          valueListenable: MapStore.revision,
                          builder: (context, _, _) {
                            final owned = widget.showOwned && widget._isOwned(p);
                            return StorePriceTag(
                              price: p.price,
                              discountPercent: p.discountPercent,
                              owned: owned,
                            );
                          },
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Steam 风格价签（网格与中央轮播共用）：网格用 0.8 格单行价签，
/// 中央轮播用 1.2 格高价签（原价在现价上方）。有折扣时左侧均为绿底折扣数字。
class StorePriceTag extends StatelessWidget {
  const StorePriceTag({
    super.key,
    required this.price,
    this.discountPercent,
    this.tall = false,
    this.cardOverlay = false,
    this.owned = false,
    this.historyLowLabel,
  });

  static const double compactHeight = FgGrid.cell * 0.8;
  static const double tallHeight = FgGrid.cell * 1.2;

  /// 高价签与普通价签共用的外框圆角，确保两者视觉一致。
  static const BorderRadius tagRadius =
      BorderRadius.all(Radius.circular(FgRadius.small));

  /// 折扣绿块共用的圆角：仅左侧圆角。
  static const BorderRadius discountRadius =
      BorderRadius.horizontal(left: Radius.circular(FgRadius.small));

  final String price;
  final int? discountPercent;

  /// 已拥有：只显示「已拥有 / 已擁有 / OWNED」，不显示价格与折扣。
  final bool owned;

  /// 高价签用于中央轮播：原价换到现价上方，高度 1.2 格。
  final bool tall;

  /// 折扣卡图片上悬浮的高价签专属：与普通价签同色（Palette.chatWhiteGlass），
  /// 圆角与中央轮播的正常高价签一致（不做直角）；其他调用方保持玻璃圆角样式。
  final bool cardOverlay;

  /// 仅游戏详情页价签传入：在折扣绿块 -XX% 前追加史低标记（新史低/平史低/非史低）。
  final String? historyLowLabel;

  @override
  Widget build(BuildContext context) {
    final discount = discountPercent;
    final tagHeight = tall ? tallHeight : compactHeight;
    if (owned) {
      final label = switch (I18n.locale.value) {
        'zh-hans' => '已拥有',
        'zh-hant' => '已擁有',
        _ => 'OWNED',
      };
      // 免费价签的「免费」两字过短，会挤小「已拥有」；仅对此种情况用与其他
      // 标准 DLC 价签完全同宽的透明占位文本撑出相同尺寸，可见字符与样式不变。
      // 其余价签完全沿用原价文本撑宽 + FittedBox 原实现。
      final spacer = price == '免费' ? '¥ 0.68' : price;
      return Container(
        // 已拥有是固定大小（0.8 格），不随 tall 变成高价签的 1.2 格，
        // 即替换的是固定价签而非直接替换高价签。
        height: compactHeight,
        decoration: BoxDecoration(
          // 折扣页大图悬浮价签沿用不透明灰底，避免半透明玻璃透出图片；
          // 圆角与轮播高价签一致，不做直角；其余调用方保持玻璃圆角样式。
          color: cardOverlay
              ? Palette.chatWhiteGlass
              : Palette.chatWhiteGlass,
          borderRadius: tagRadius,
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: FgSpacing.gap * 0.5,
          ),
          child: Stack(
            alignment: Alignment.center,
            children: [
              // 用原价文本撑出与 ￥X.XX 完全相同的价签宽度；透明但仍占位。
              Opacity(
                opacity: 0,
                child: Text(
                  spacer,
                  maxLines: 1,
                  marquee: false,
                  style: FgText.regular(
                    fontSize: FgType.small,
                    color: Palette.text,
                  ),
                ),
              ),
              // Positioned 不参与 Stack 尺寸计算，OWNED 在原宽度内居中；
              // 极端长文本用 scaleDown 收紧，不会把价签撑宽。
              Positioned.fill(
                child: Center(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      label,
                      maxLines: 1,
                      marquee: false,
                      style: FgText.regular(
                        fontSize: FgType.small,
                        color: Palette.muted,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }
    if (discount != null && discount > 0 && discount < 100) {
      final amount =
          double.tryParse(price.replaceAll(RegExp(r'[^0-9.]'), '')) ?? 0;
      final effective =
          '¥ ${(amount * (1 - discount / 100)).toStringAsFixed(2)}';
      final low = historyLowLabel;
      final discountText = (low != null && low.isNotEmpty)
          ? '$low -$discount\u2009%'
          : '-$discount\u2009%';
      if (tall) {
        return Container(
          height: tagHeight,
          decoration: BoxDecoration(
            // 折扣卡悬浮价签用不透明灰色底，圆角与中央轮播的正常高价签一致。
          color: cardOverlay
              ? Palette.chatWhiteGlass
              : Palette.chatWhiteGlass,
          borderRadius: tagRadius,
        ),
        child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                height: tagHeight,
                padding: const EdgeInsets.symmetric(
                  horizontal: FgSpacing.gap * 0.5,
                ),
                decoration: const BoxDecoration(
                  color: Color(0xFF5F800F),
                  borderRadius: discountRadius,
                ),
                child: Center(
                  child: Text(
                    discountText,
                    maxLines: 1,
                    marquee: false,
                    style: FgText.regular(
                      fontSize: FgType.small,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: FgSpacing.gap * 0.5,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CustomPaint(
                      painter: const _SlashPainter(),
                      child: Text(
                        price,
                        maxLines: 1,
                        marquee: false,
                        style: FgText.regular(
                          fontSize: FgType.tiny,
                          color: Palette.muted,
                        ),
                      ),
                    ),
                    Text(
                      effective,
                      maxLines: 1,
                      marquee: false,
                      style: FgText.regular(
                        fontSize: FgType.small,
                        color: Palette.text,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      }
      return Container(
        height: tagHeight,
        decoration: BoxDecoration(
          color: Palette.chatWhiteGlass,
          borderRadius: tagRadius,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              height: tagHeight,
              padding: const EdgeInsets.symmetric(
                horizontal: FgSpacing.gap * 0.5,
              ),
              decoration: const BoxDecoration(
                color: Color(0xFF5F800F),
                borderRadius: discountRadius,
              ),
              child: Center(
                child: Text(
                  discountText,
                  maxLines: 1,
                  marquee: false,
                  style: FgText.regular(
                    fontSize: FgType.small,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(left: FgSpacing.gap * 0.5),
              child: CustomPaint(
                painter: const _SlashPainter(),
                child: Text(
                  price,
                  maxLines: 1,
                  marquee: false,
                  style: FgText.regular(
                    fontSize: FgType.tiny,
                    color: Palette.muted,
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: FgSpacing.gap * 0.5,
              ),
              child: Text(
                effective,
                maxLines: 1,
                marquee: false,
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
    return Container(
      height: tagHeight,
      decoration: BoxDecoration(
        color: Palette.chatWhiteGlass,
        borderRadius: tagRadius,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: FgSpacing.gap * 0.5,
            ),
            child: Text(
              price,
              maxLines: 1,
              marquee: false,
              overflow: TextOverflow.clip,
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

/// 原价斜划线：从左下到右上，只画线不走文本 decoration。
class _SlashPainter extends CustomPainter {
  const _SlashPainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawLine(
      Offset(0, size.height),
      Offset(size.width, 0),
      Paint()
        ..color = Palette.muted
        ..strokeWidth = 1,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
