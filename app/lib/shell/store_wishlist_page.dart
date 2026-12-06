import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../account/wishlist_store.dart';
import '../activities/store_carousel_store.dart';
import '../help/app_time.dart';
import '../theme/fade_edge.dart';
import '../theme/fg_ui.dart';
import '../theme/grid.dart';
import '../theme/motion.dart';
import '../theme/palette.dart';
import '../theme/scroll_behavior.dart';
import '../theme/spacing.dart';
import '../theme/typography.dart';
import 'glass_button.dart' show kPinkGlassSettings, kWhiteGlassSettings;
import 'store_carousel.dart' show StoreCardRadius, StoreDetailOpened;
import 'store_product_grid.dart' show StoreProductCard;

/// 8 个排序选项，顺序与右列单选按钮自上而下一致。
const List<String> wishlistSortLabels = <String>[
  '添加时间由近及远',
  '添加时间由远及近',
  '发行日期由近及远',
  '发行日期由远及近',
  '游戏价格由高至低',
  '游戏价格由低至高',
  '折扣力度由高至低',
  '折扣力度由低至高',
];

/// 愿望单页：布局与搜索页同一口径——左列商品网格自适应、1 格分割线、
/// 右列固定 7.5 格排序卡；只有左列可滚动，分割线与右列固定不动。
class StoreWishlistPage extends StatefulWidget {
  const StoreWishlistPage({
    super.key,
    required this.viewportHeight,
    required this.onOpenDetail,
    this.restoreOffset,
    this.onOffsetChanged,
  });

  /// 可用高度由商店卡传入，保证左列空态提示与网格都有明确边界。
  final double viewportHeight;
  final StoreDetailOpened onOpenDetail;

  /// 进商品详情会卸载本页并销毁 controller；由外层持有位置，重建时读回。
  final double? Function()? restoreOffset;
  final void Function(double)? onOffsetChanged;

  @override
  State<StoreWishlistPage> createState() => _StoreWishlistPageState();
}

class _WishlistItem {
  const _WishlistItem(this.entry, this.product);

  final WishlistEntry entry;
  final StoreProduct product;
}

class _StoreWishlistPageState extends State<StoreWishlistPage> {
  late final FgScrollController _resultScroll = FgScrollController(
    restoreOffsetProvider: widget.restoreOffset,
  );

  /// 默认「添加时间由近及远」。
  int _sortIndex = 0;

  @override
  void initState() {
    super.initState();
    _resultScroll.addListener(_rememberOffset);
  }

  void _rememberOffset() {
    if (_resultScroll.hasClients) {
      widget.onOffsetChanged?.call(_resultScroll.position.pixels);
    }
  }

  @override
  void dispose() {
    _resultScroll.removeListener(_rememberOffset);
    widget.onOffsetChanged?.call(
      _resultScroll.hasClients ? _resultScroll.position.pixels : 0,
    );
    _resultScroll.dispose();
    super.dispose();
  }

  /// 商店商品列表与愿望单都是异步加载的：任一方完成后都要重算卡片映射。
  /// 优先复用商店同款 StoreProduct，价格与折扣口径与搜索页完全一致。
  List<_WishlistItem> _items(
    List<WishlistEntry> entries,
    List<StoreProduct> searchProducts,
    List<StoreProduct> products,
  ) {
    final byId = <String, StoreProduct>{
      for (final product in searchProducts)
        if (!product.isDlc) product.id: product,
      for (final product in products) product.id: product,
    };
    final items = <_WishlistItem>[];
    for (final entry in entries) {
      items.add(
        _WishlistItem(entry, byId[entry.activityId] ?? entry.toProduct()),
      );
    }
    return items;
  }

  List<_WishlistItem> _sorted(List<_WishlistItem> items) {
    final sorted = <_WishlistItem>[...items];
    // 添加时间以服务端 wishlist.created_at 为准，编号只在同时间戳时兜底。
    int byAdded(_WishlistItem a, _WishlistItem b) {
      final byTime = b.entry.addedAt.compareTo(a.entry.addedAt);
      return byTime != 0 ? byTime : b.entry.id.compareTo(a.entry.id);
    }

    int byAddedOldest(_WishlistItem a, _WishlistItem b) {
      final byTime = a.entry.addedAt.compareTo(b.entry.addedAt);
      return byTime != 0 ? byTime : a.entry.id.compareTo(b.entry.id);
    }

    switch (_sortIndex) {
      case 0: // 添加时间由近及远
        sorted.sort(byAdded);
        break;
      case 1: // 添加时间由远及近
        sorted.sort(byAddedOldest);
        break;
      case 2: // 发行日期由近及远：预告（无日期）视为最新，排在最前
        sorted.sort((a, b) {
          final left = _dateOf(a.product.releaseDate);
          final right = _dateOf(b.product.releaseDate);
          if (left == null && right == null) return byAdded(a, b);
          if (left == null) return -1;
          if (right == null) return 1;
          final byDate = right.compareTo(left);
          return byDate != 0 ? byDate : byAdded(a, b);
        });
        break;
      case 3: // 发行日期由远及近：预告放最后
        sorted.sort((a, b) {
          final left = _dateOf(a.product.releaseDate);
          final right = _dateOf(b.product.releaseDate);
          if (left == null && right == null) return byAdded(a, b);
          if (left == null) return 1;
          if (right == null) return -1;
          final byDate = left.compareTo(right);
          return byDate != 0 ? byDate : byAdded(a, b);
        });
        break;
      case 4: // 游戏价格由高至低
        sorted.sort((a, b) {
          final byPrice = _priceOf(b.product).compareTo(_priceOf(a.product));
          return byPrice != 0 ? byPrice : byAdded(a, b);
        });
        break;
      case 5: // 游戏价格由低至高
        sorted.sort((a, b) {
          final byPrice = _priceOf(a.product).compareTo(_priceOf(b.product));
          return byPrice != 0 ? byPrice : byAdded(a, b);
        });
        break;
      case 6: // 折扣力度由高至低
        sorted.sort((a, b) {
          final byDiscount = (b.product.discountPercent ?? 0).compareTo(
            a.product.discountPercent ?? 0,
          );
          return byDiscount != 0 ? byDiscount : byAdded(a, b);
        });
        break;
      case 7: // 折扣力度由低至高
        sorted.sort((a, b) {
          final byDiscount = (a.product.discountPercent ?? 0).compareTo(
            b.product.discountPercent ?? 0,
          );
          return byDiscount != 0 ? byDiscount : byAdded(a, b);
        });
        break;
    }
    return sorted;
  }

  static DateTime? _dateOf(String text) => AppTime.parseBusinessDate(text);

  static double _priceOf(StoreProduct product) =>
      double.tryParse(product.price.replaceAll(RegExp(r'[^0-9.]'), '')) ?? 0;

  @override
  Widget build(BuildContext context) =>
      ValueListenableBuilder<List<WishlistEntry>>(
        valueListenable: WishlistStore.entries,
        builder: (context, entries, _) =>
            ValueListenableBuilder<List<StoreProduct>>(
              valueListenable: StoreCarouselStore.searchProducts,
              builder: (context, searchProducts, _) =>
                  ValueListenableBuilder<List<StoreProduct>>(
                    valueListenable: StoreCarouselStore.products,
                    builder: (context, products, _) {
                      final items = _sorted(
                        _items(entries, searchProducts, products),
                      );
                      // 顶部间距由 StoreCard 统一给出，这里不再重复垫 1 格。
                      return SizedBox(
                        height: widget.viewportHeight,
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(
                              child: items.isEmpty
                                  ? _EmptyHint(height: widget.viewportHeight)
                                  : _ResultList(
                                      controller: _resultScroll,
                                      items: items,
                                      onOpenDetail: widget.onOpenDetail,
                                      height: widget.viewportHeight,
                                    ),
                            ),
                            const VerticalDivider(
                              width: FgGrid.cell,
                              thickness: 1,
                              color: Color(0x38FFFFFF),
                            ),
                            // 右列固定不滚：玻璃单选卡直接铺在卡片内，不套
                            // FgScrollFade 的 ShaderMask（否则 BackdropFilter 会失效）。
                            SizedBox(
                              width: FgGrid.cell * 7.5,
                              child: _SortPanel(
                                selected: _sortIndex,
                                onChanged: (index) {
                                  if (index == _sortIndex) return;
                                  setState(() => _sortIndex = index);
                                },
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
            ),
      );
}

/// 空态提示：与全局规则一致，水平 + 垂直完全居中。
class _EmptyHint extends StatelessWidget {
  const _EmptyHint({required this.height});

  final double height;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: height,
    child: Center(
      child: Text(
        '暂无愿望单商品',
        maxLines: 1,
        marquee: false,
        textAlign: TextAlign.center,
        style: FgText.regular(fontSize: FgType.small, color: Palette.muted),
      ),
    ),
  );
}

/// 左列商品网格：与搜索页同为小窗 1 列 / 大窗 2 列，末行不补满。
class _ResultList extends StatelessWidget {
  const _ResultList({
    required this.controller,
    required this.items,
    required this.onOpenDetail,
    required this.height,
  });

  final FgScrollController controller;
  final List<_WishlistItem> items;
  final StoreDetailOpened onOpenDetail;
  final double height;

  static const double _twoColumnThreshold = FgGrid.cell * 18;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final columns = constraints.maxWidth >= _twoColumnThreshold ? 2 : 1;
      final gap = FgSpacing.gap;
      final cardWidth = (constraints.maxWidth - gap * (columns - 1)) / columns;
      const cardHeight = FgGrid.cell * 3;
      final rows = (items.length + columns - 1) ~/ columns;
      // 末行不补满：宽度按满行算，总高只按真实行数，底部仍留 1 间距。
      final contentHeight = rows * (cardHeight + gap);
      return SizedBox(
        height: height,
        child: FgScrollFade(
          controller: controller,
          builder: (scrollController) => ClipRect(
            child: SingleChildScrollView(
              controller: scrollController,
              physics: const FgScrollPhysics(),
              child: SizedBox(
                width: constraints.maxWidth,
                height: contentHeight,
                // 每张卡按 id 固定 key，切换排序时只动位置，触发平滑重新插入。
                child: Stack(
                  children: [
                    for (var i = 0; i < items.length; i++)
                      AnimatedPositioned(
                        key: ValueKey('wish-${items[i].entry.activityId}'),
                        duration: FgMotion.of(280),
                        curve: Curves.easeOutCubic,
                        left: (i % columns) * (cardWidth + gap),
                        top: (i ~/ columns) * (cardHeight + gap),
                        width: cardWidth,
                        height: cardHeight,
                        child: RepaintBoundary(
                          child: SizedBox(
                            width: cardWidth,
                            height: cardHeight,
                            child: StoreProductCard(
                              product: items[i].product,
                              onOpenDetail: onOpenDetail,
                              showOwned: true,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}

/// 右列排序卡：标题「排序方式」，下面 8 个单选项，hover 整行淡白底。
class _SortPanel extends StatelessWidget {
  const _SortPanel({required this.selected, required this.onChanged});

  final int selected;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Container(
        decoration: BoxDecoration(
          color: Palette.chatWhiteGlass,
          borderRadius: BorderRadius.circular(StoreCardRadius.value),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: FgSpacing.gap),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: FgSpacing.gap),
                child: SizedBox(
                  height: FgGrid.cell,
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      '排序方式',
                      maxLines: 1,
                      style: FgText.regular(
                        fontSize: FgType.small,
                        color: Palette.text,
                      ),
                    ),
                  ),
                ),
              ),
              for (var i = 0; i < wishlistSortLabels.length; i++)
                _RadioRow(
                  label: wishlistSortLabels[i],
                  checked: selected == i,
                  onTap: () => onChanged(i),
                ),
            ],
          ),
        ),
      ),
      const SizedBox(height: FgSpacing.gap),
    ],
  );
}

class _RadioRow extends StatefulWidget {
  const _RadioRow({
    required this.label,
    required this.checked,
    required this.onTap,
  });

  final String label;
  final bool checked;
  final VoidCallback onTap;

  @override
  State<_RadioRow> createState() => _RadioRowState();
}

class _RadioRowState extends State<_RadioRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) => MouseRegion(
    cursor: SystemMouseCursors.click,
    onEnter: (_) => setState(() => _hover = true),
    onExit: (_) => setState(() => _hover = false),
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap,
      child: AnimatedContainer(
        duration: FgMotion.of(160),
        color: _hover ? const Color(0x14FFFFFF) : Colors.transparent,
        height: FgGrid.cell,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: FgSpacing.gap),
          child: Row(
            children: [
              SizedBox(
                width: FgType.small,
                height: FgType.small,
                child: AdaptiveGlass(
                  quality: GlassQuality.minimal,
                  useOwnLayer: true,
                  settings: widget.checked
                      ? kPinkGlassSettings
                      : kWhiteGlassSettings,
                  shape: const LiquidRoundedSuperellipse(borderRadius: 99),
                  child: const SizedBox.expand(),
                ),
              ),
              const SizedBox(width: FgSpacing.gap * 0.5),
              Expanded(
                child: Text(
                  widget.label,
                  maxLines: 1,
                  style: FgText.regular(
                    fontSize: FgType.small,
                    color: widget.checked ? Palette.text : Palette.muted,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
