import 'dart:async';

import '../activities/activity_cache.dart';
import '../activities/activity_catalog.dart';
import '../activities/map_hot_store.dart';
import '../activities/map_store.dart';
import '../activities/store_carousel_store.dart';
import '../i18n/i18n.dart';
import '../theme/fg_ui.dart';
import '../theme/grid.dart';
import '../theme/motion.dart';
import '../theme/palette.dart';
import '../theme/spacing.dart';
import '../theme/typography.dart';
import 'store_carousel.dart'
    show StoreArtKeys, StoreDetailOpened, StoreDetailOrigin, StoreCardRadius;
import 'store_product_grid.dart' show StorePriceTag, storeProductOwned;

/// 商店「热销榜」子页：按服务端每日快照排出的前 9 名活动卡片。
///
/// 列头与卡片行共用同一套列宽，保证「价格 / 变更 / 周数」与右侧数据列对齐。
/// 卡片内部信息区左对齐、价签右对齐且同行；最右侧两列分别是名次变更与连续在榜。
/// 不显示五维数据，卡片之间 1 间距、首张卡片上方无间距。
class StoreHotPage extends StatefulWidget {
  const StoreHotPage({super.key, required this.onOpenDetail, this.emptyHeight});

  final StoreDetailOpened onOpenDetail;

  /// 空态文字要在滚动内容区里完全居中：滚动区给子节点的是无界高度，
  /// 必须由父级把可见高度传进来，Center 才知道相对谁垂直居中。
  final double? emptyHeight;

  @override
  State<StoreHotPage> createState() => _StoreHotPageState();
}

class _StoreHotPageState extends State<StoreHotPage> {
  static const double _rankWidth = FgGrid.cell;

  /// 缩略图比例与商店商品卡图片一致：3.5 格 x 2 格。
  static const double _thumbWidth = FgGrid.cell * 3.5;
  static const double _thumbHeight = FgGrid.cell * 2;
  static const double _changeWidth = FgGrid.cell * 2;
  static const double _streakWidth = FgGrid.cell * 2;
  static const double _gap = FgSpacing.gap / 2;

  /// 图片与文本之间固定 1 间距。
  static const double _thumbTextGap = FgSpacing.gap;

  /// 卡片内左右各 1 间距。
  static const double _cardPadding = FgSpacing.gap;
  static const double _headerHeight = FgGrid.cell;
  static const double _rowHeight = FgGrid.cell * 3;

  @override
  void initState() {
    super.initState();
    MapHotStore.revision.addListener(_changed);
    StoreCarouselStore.products.addListener(_changed);
    // 进入热销页时从数据库读一次当日榜单，仅此一次，不做定时刷新。
    unawaited(MapHotStore.load());
  }

  @override
  void dispose() {
    MapHotStore.revision.removeListener(_changed);
    StoreCarouselStore.products.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final entries = MapHotStore.entries;
    if (entries.isEmpty) {
      return LayoutBuilder(
        builder: (context, constraints) {
          final height = widget.emptyHeight;
          final box = SizedBox(
            width: double.infinity,
            height: height != null && height.isFinite
                ? height
                : FgGrid.cell * 6,
            child: Center(
              child: SizedBox(
                width: constraints.maxWidth,
                child: Text(
                  '暂无榜单数据',
                  maxLines: 1,
                  marquee: false,
                  textAlign: TextAlign.center,
                  style: FgText.regular(
                    fontSize: FgType.small,
                    color: Palette.muted,
                  ),
                ),
              ),
            ),
          );
          return box;
        },
      );
    }
    final products = <String, StoreProduct>{};
    for (final product in StoreCarouselStore.products.value) {
      products.putIfAbsent(product.id, () => product);
    }
    // 只显示前 9 名，不再有第 10 名。
    final shown = entries.take(9).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildHeader(),
        for (var i = 0; i < shown.length; i++) ...[
          if (i > 0) const SizedBox(height: FgSpacing.gap),
          _HotRow(
            entry: shown[i],
            product: products[shown[i].activityId],
            onOpenDetail: widget.onOpenDetail,
          ),
        ],
        const SizedBox(height: FgSpacing.gap),
      ],
    );
  }

  /// 列头：与整行卡片共用列宽与内边距，价格 / 变更 / 周数三列右对齐。
  Widget _buildHeader() => SizedBox(
    height: _headerHeight,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: _cardPadding),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          // 排名列头不限制文本宽度，也不缩放：长译超出列宽时直接向右绘制，
          // 避免「Ranking / ランキング」在小列宽里被 FittedBox 缩小。
          SizedBox(
            width: _rankWidth,
            height: _headerHeight,
            // Text 在固定高度盒子里默认顶对齐，而后面三列用 FittedBox 居中；
            // 必须显式 Align.centerLeft，Ranking 才会和后三个列头同高。
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                '排名',
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.visible,
                marquee: false,
                textAlign: TextAlign.left,
                style: FgText.regular(
                  fontSize: FgType.tiny,
                  color: Palette.muted,
                ),
              ),
            ),
          ),
          const SizedBox(width: _thumbWidth),
          const SizedBox(width: _thumbTextGap),
          const Expanded(child: SizedBox()),
          const SizedBox(width: _gap),
          Expanded(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: Text(
                '价格',
                maxLines: 1,
                marquee: false,
                textAlign: TextAlign.right,
                style: FgText.regular(
                  fontSize: FgType.tiny,
                  color: Palette.muted,
                ),
              ),
            ),
          ),
          const SizedBox(width: _gap),
          SizedBox(
            width: _changeWidth,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: Text(
                '变更',
                maxLines: 1,
                marquee: false,
                textAlign: TextAlign.right,
                style: FgText.regular(
                  fontSize: FgType.tiny,
                  color: Palette.muted,
                ),
              ),
            ),
          ),
          const SizedBox(width: _gap),
          SizedBox(
            width: _streakWidth,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: Text(
                '周数',
                maxLines: 1,
                marquee: false,
                textAlign: TextAlign.right,
                style: FgText.regular(
                  fontSize: FgType.tiny,
                  color: Palette.muted,
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );

  static Widget _changeWidget(MapHotEntry entry) {
    final prev = entry.prevRank;
    late final Widget value;
    if (prev == null) {
      // 新上榜只显示一个天蓝色「新」字，不加底色/圆角矩形，右对齐。
      value = Text(
        '新',
        maxLines: 1,
        marquee: false,
        style: FgText.regular(fontSize: FgType.small, color: Palette.skyBlue),
      );
    } else {
      final delta = prev - entry.rank;
      value = delta > 0
          ? Text(
              '▲ $delta',
              maxLines: 1,
              marquee: false,
              style: FgText.regular(
                fontSize: FgType.small,
                color: Palette.online,
              ),
            )
          : delta < 0
          ? Text(
              '▼ ${-delta}',
              maxLines: 1,
              marquee: false,
              style: FgText.regular(
                fontSize: FgType.small,
                color: Palette.dangerText,
              ),
            )
          : Text(
              '—',
              maxLines: 1,
              marquee: false,
              style: FgText.regular(
                fontSize: FgType.small,
                color: Palette.muted,
              ),
            );
    }
    return Align(alignment: Alignment.centerRight, child: value);
  }
}

class _HotRow extends StatefulWidget {
  const _HotRow({
    required this.entry,
    required this.product,
    required this.onOpenDetail,
  });

  final MapHotEntry entry;
  final StoreProduct? product;
  final StoreDetailOpened onOpenDetail;

  @override
  State<_HotRow> createState() => _HotRowState();
}

class _HotRowState extends State<_HotRow> {
  bool _hovered = false;

  GlobalKey get _artKey => StoreArtKeys.grid(widget.product!.artIdentity);

  StoreDetailOrigin _origin() {
    final render = _artKey.currentContext?.findRenderObject();
    final rect = (render is RenderBox && render.hasSize)
        ? globalBoxRect(render)
        : Rect.zero;
    return StoreDetailOrigin(
      rect: rect,
      image: ActivityCache.providerCached(
        ActivityCatalog.wallpaper(widget.product!.id),
      ),
      artKey: _artKey,
    );
  }

  /// 统一用中文数据名作 i18n key，交给自定义 Text 翻译；
  /// 不能按语言切换成 englishName，否则日文界面会显示英文活动名。
  static String _localizedName(StoreProduct product) =>
      product.name.isNotEmpty ? product.name : product.englishName;

  @override
  Widget build(BuildContext context) {
    final e = widget.entry;
    final product = widget.product;
    final name = product == null ? e.label : _localizedName(product);
    // 与商店卡片一致：日期里的原始空格去掉，由 FgText 按中英边界补 U+2009。
    final released = product == null
        ? ''
        : product.releaseDate.replaceAll(RegExp(r'\s'), '');
    return SizedBox(
      height: _StoreHotPageState._rowHeight,
      child: MouseRegion(
        cursor: product == null
            ? SystemMouseCursors.basic
            : SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        // 整行（含排名）都是同一张卡片，hover 高亮铺满整行。
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: product == null
              ? null
              : () => widget.onOpenDetail(product.id, _origin()),
          child: AnimatedContainer(
            duration: FgMotion.of(160),
            curve: Curves.easeOutCubic,
            padding: const EdgeInsets.symmetric(
              horizontal: _StoreHotPageState._cardPadding,
            ),
            decoration: BoxDecoration(
              color: _hovered
                  ? const Color(0x66FFFFFF)
                  : Palette.chatWhiteGlass,
              borderRadius: BorderRadius.circular(StoreCardRadius.value),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                SizedBox(
                  width: _StoreHotPageState._rankWidth,
                  height: FgGrid.cell,
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      '${e.rank}',
                      maxLines: 1,
                      marquee: false,
                      textAlign: TextAlign.left,
                      style: FgText.regular(
                        fontSize: FgType.small,
                        color: Palette.text,
                      ),
                    ),
                  ),
                ),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: SizedBox(
                    key: product == null ? null : _artKey,
                    width: _StoreHotPageState._thumbWidth,
                    height: _StoreHotPageState._thumbHeight,
                    child: product == null
                        ? Container(color: Palette.borderSoft)
                        : Image(
                            image: ActivityCache.providerCached(
                              ActivityCatalog.wallpaper(product.id),
                            ),
                            fit: BoxFit.cover,
                            gaplessPlayback: true,
                          ),
                  ),
                ),
                const SizedBox(width: _StoreHotPageState._thumbTextGap),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: FgText.regular(
                          fontSize: FgType.small,
                          color: Palette.text,
                        ),
                      ),
                      const SizedBox(height: 4),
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
                const SizedBox(width: _StoreHotPageState._gap),
                Expanded(
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: product == null
                        ? Text(
                            '暂未上架',
                            maxLines: 1,
                            marquee: false,
                            style: FgText.regular(
                              fontSize: FgType.tiny,
                              color: Palette.muted,
                            ),
                          )
                        : ValueListenableBuilder<int>(
                            valueListenable: MapStore.revision,
                            builder: (context, _, _) => StorePriceTag(
                              price: product.price,
                              discountPercent: product.discountPercent,
                              owned: storeProductOwned(product),
                            ),
                          ),
                  ),
                ),
                const SizedBox(width: _StoreHotPageState._gap),
                SizedBox(
                  width: _StoreHotPageState._changeWidth,
                  child: _StoreHotPageState._changeWidget(e),
                ),
                const SizedBox(width: _StoreHotPageState._gap),
                SizedBox(
                  width: _StoreHotPageState._streakWidth,
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: Text(
                      '${e.streakDays}',
                      maxLines: 1,
                      marquee: false,
                      textAlign: TextAlign.right,
                      style: FgText.regular(
                        fontSize: FgType.small,
                        color: Palette.text,
                      ),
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
}
