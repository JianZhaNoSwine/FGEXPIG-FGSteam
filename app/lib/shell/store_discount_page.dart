import '../activities/activity_cache.dart';
import '../activities/activity_catalog.dart';
import '../activities/store_carousel_store.dart';
import '../theme/fg_ui.dart';
import '../theme/grid.dart';
import '../theme/motion.dart';
import '../theme/palette.dart';
import '../theme/spacing.dart';
import '../theme/typography.dart';
import 'store_carousel.dart'
    show StoreArtKeys, StoreCardRadius, StoreDetailOpened, StoreDetailOrigin;
import 'store_product_grid.dart' show StorePriceTag, StoreProductCard;

/// 商店「折扣与活动」页：收录所有打折商品（游戏 + DLC）。
///
/// 排序：折扣力度从大到小，同力度按原价从小到大。
/// 前 5 个打折游戏用竖版折扣卡（第一行 2 张、第二行 3 张），
/// 其余游戏与 DLC 按同一规则混排，从第三行起沿用普通横向活动卡片。
/// 同一行卡片均分宽度，卡片之间统一 1 间距。
class StoreDiscountPage extends StatelessWidget {
  const StoreDiscountPage({super.key, required this.onOpenDetail});

  final StoreDetailOpened onOpenDetail;

  /// 小窗 23 格、大窗 32 格；普通卡片行沿用首页的 28 格列数阈值。
  static const double _threeColumnThreshold = FgGrid.cell * 28;

  /// 折扣卡统一 5 格高：上方图片 4 格、下方信息行 1 格。
  static const double _imageHeight = FgGrid.cell * 4;
  static const double _infoHeight = FgGrid.cell;
  static const double _discountRowHeight = _imageHeight + _infoHeight;

  /// 原价数值，用于同折扣力度时的升序排序。
  static double _priceValue(String price) =>
      double.tryParse(price.replaceAll(RegExp(r'[^0-9.]'), '')) ??
      double.maxFinite;

  /// 统一排序：折扣力度降序，同力度按原价升序，末级用唯一标识稳定次序。
  static int _compareDiscount(StoreProduct a, StoreProduct b) {
    final byDiscount = b.discountPercent!.compareTo(a.discountPercent!);
    if (byDiscount != 0) return byDiscount;
    final byPrice = _priceValue(a.price).compareTo(_priceValue(b.price));
    if (byPrice != 0) return byPrice;
    return a.artIdentity.compareTo(b.artIdentity);
  }

  @override
  Widget build(BuildContext context) =>
      ValueListenableBuilder<List<StoreProduct>>(
        // 搜索商品列表同时包含游戏与 DLC，折扣页从中筛选打折条目。
        valueListenable: StoreCarouselStore.searchProducts,
        builder: (context, products, _) {
          final discounted =
              products
                  .where(
                    (p) =>
                        p.discountPercent != null &&
                        p.discountPercent! > 0 &&
                        p.discountPercent! < 100,
                  )
                  .toList()
                ..sort(_compareDiscount);
          // 前 5 张竖版折扣卡只取游戏；DLC 不进折扣卡行。
          final games = discounted.where((p) => !p.isDlc).toList();
          if (discounted.isEmpty) return const SizedBox.shrink();
          return LayoutBuilder(
            builder: (context, constraints) {
              final columns = constraints.maxWidth >= _threeColumnThreshold
                  ? 3
                  : 2;
              final children = <Widget>[];

              void addRow(
                List<StoreProduct> row, {
                required bool discountRow,
                required int fullColumns,
              }) {
                if (row.isEmpty) return;
                // 列宽按满行固定算，最后一行缺项也不把余下卡片拉宽（全局规则）。
                final cardWidth =
                    (constraints.maxWidth - FgSpacing.gap * (fullColumns - 1)) /
                    fullColumns;
                children.add(
                  SizedBox(
                    height: discountRow ? _discountRowHeight : FgGrid.cell * 3,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (var i = 0; i < row.length; i++) ...[
                          if (i > 0) const SizedBox(width: FgSpacing.gap),
                          SizedBox(
                            width: cardWidth,
                            child: RepaintBoundary(
                              child: discountRow
                                  ? _DiscountCard(
                                      product: row[i],
                                      onOpenDetail: onOpenDetail,
                                    )
                                  : StoreProductCard(
                                      product: row[i],
                                      onOpenDetail: onOpenDetail,
                                    ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                );
                // 每张卡片行下方都留 1 间距，最后一行也不省。
                children.add(const SizedBox(height: FgSpacing.gap));
              }

              // 第一行 2 张、第二行 3 张折扣卡（只游戏），列宽按各自满行数量固定。
              addRow(games.take(2).toList(), discountRow: true, fullColumns: 2);
              addRow(
                games.skip(2).take(3).toList(),
                discountRow: true,
                fullColumns: 3,
              );
              // 第三行起：剩余游戏与 DLC 按同一排序规则混排，按窗口宽度 2/3 列均分。
              final rest = <StoreProduct>[
                ...games.skip(5),
                ...discounted.where((p) => p.isDlc),
              ]..sort(_compareDiscount);
              for (var i = 0; i < rest.length; i += columns) {
                addRow(
                  rest.skip(i).take(columns).toList(),
                  discountRow: false,
                  fullColumns: columns,
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: children,
              );
            },
          );
        },
      );
}

/// 竖版折扣卡：图片占满上半部且右下角悬浮高价签，下方 1 行左侧名称。
class _DiscountCard extends StatefulWidget {
  const _DiscountCard({required this.product, required this.onOpenDetail});

  final StoreProduct product;
  final StoreDetailOpened onOpenDetail;

  @override
  State<_DiscountCard> createState() => _DiscountCardState();
}

class _DiscountCardState extends State<_DiscountCard> {
  bool _hovered = false;

  /// 一镜到底从卡片图片本身放大，返回时按同一 key 找回收缩位置。
  GlobalKey get _artKey => StoreArtKeys.grid(widget.product.artIdentity);

  StoreDetailOrigin _origin() {
    final render = _artKey.currentContext?.findRenderObject();
    final rect = (render is RenderBox && render.hasSize)
        ? render.localToGlobal(Offset.zero) & render.size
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
  static String _name(StoreProduct product) =>
      product.name.isNotEmpty ? product.name : product.englishName;

  @override
  Widget build(BuildContext context) {
    final product = widget.product;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => widget.onOpenDetail(product.id, _origin()),
        child: AnimatedContainer(
          duration: FgMotion.of(160),
          curve: Curves.easeOutCubic,
          decoration: BoxDecoration(
            color: _hovered ? const Color(0x66FFFFFF) : Palette.chatWhiteGlass,
            borderRadius: BorderRadius.circular(StoreCardRadius.value),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.vertical(
                  top: Radius.circular(StoreCardRadius.value),
                ),
                child: SizedBox(
                  key: _artKey,
                  height: StoreDiscountPage._imageHeight,
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: Image(
                          image: ActivityCache.providerCached(
                            ActivityCatalog.wallpaper(product.id),
                          ),
                          fit: BoxFit.cover,
                          gaplessPlayback: true,
                        ),
                      ),
                      // 高价签悬浮在图片区右下角：右侧贴卡片边（无间距），下方 1 间距。
                      Positioned(
                        right: 0,
                        bottom: FgSpacing.gap,
                        child: StorePriceTag(
                          price: product.price,
                          discountPercent: product.discountPercent,
                          tall: true,
                          cardOverlay: true,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              SizedBox(
                height: StoreDiscountPage._infoHeight,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: FgSpacing.gap,
                  ),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      _name(product),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: FgText.regular(
                        fontSize: FgType.small,
                        color: Palette.text,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
