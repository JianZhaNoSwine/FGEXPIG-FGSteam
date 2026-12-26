import 'dart:async';
import 'dart:math' as math;

import '../activities/activity_cache.dart';
import '../activities/activity_catalog.dart';
import '../activities/map_hot_store.dart';
import '../activities/map_store.dart';
import '../activities/price_history_store.dart';
import '../activities/store_carousel_store.dart';
import '../help/app_time.dart';
import '../i18n/i18n.dart';
import '../shell/store_calendar_page.dart';
import '../shell/store_carousel.dart';
import '../shell/store_discount_page.dart';
import '../shell/store_product_grid.dart';
import '../theme/fade_edge.dart';
import '../theme/fg_ui.dart';
import '../theme/grid.dart';
import '../theme/palette.dart';
import '../theme/spacing.dart';
import '../theme/typography.dart';

/// Android 默认 1 间距：商店左右边距、卡片间距、右上角 3 按钮间距统一使用。
const double kAndroidGap = 12.0;

/// 与 Win 一致的滚动虚化机制：上下都按 extentBefore / extentAfter 判断。
/// 底部虚化状态跨页面共享：切页瞬间新页面尚未 attach 时保持上一页状态，
/// 等新页面到达（viewport 就绪）后再决定是否去掉，避免突然消失又加回来。
class AndroidScrollFade extends StatefulWidget {
  const AndroidScrollFade({
    super.key,
    required this.builder,
    this.topInset = 0,
  });

  /// 跨页面共享的底部虚化状态，保证切页过渡不闪。
  static final ValueNotifier<bool> bottomFade = ValueNotifier<bool>(true);

  final Widget Function(ScrollController controller) builder;

  /// 顶部固定浮层覆盖高度：虚化从浮层下沿起按全局 0.14 淡入。
  final double topInset;

  @override
  State<AndroidScrollFade> createState() => _AndroidScrollFadeState();
}

class _AndroidScrollFadeState extends State<AndroidScrollFade> {
  final ScrollController _controller = ScrollController();
  final ValueNotifier<bool> _fadeTop = ValueNotifier<bool>(false);

  /// 内容变形动画期间逐帧重算虚化的截止时刻。
  DateTime? _fadePollUntil;
  bool _fadePolling = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_update);
    PriceHistoryStore.expanded.addListener(_onContentChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _update());
  }

  @override
  void didUpdateWidget(covariant AndroidScrollFade oldWidget) {
    super.didUpdateWidget(oldWidget);
    WidgetsBinding.instance.addPostFrameCallback((_) => _update());
  }

  @override
  void dispose() {
    PriceHistoryStore.expanded.removeListener(_onContentChanged);
    _controller.removeListener(_update);
    _controller.dispose();
    _fadeTop.dispose();
    super.dispose();
  }

  /// 折扣曲线展开/收起（280ms 动画）期间不产生滚动事件，逐帧重算
  /// extentBefore / extentAfter，使虚化在展开过程中即到位，而非动画结束后突变。
  void _onContentChanged() {
    _fadePollUntil = DateTime.now().add(const Duration(milliseconds: 300));
    if (_fadePolling) return;
    _fadePolling = true;
    WidgetsBinding.instance.addPostFrameCallback(_pollFade);
  }

  void _pollFade(Duration timestamp) {
    if (!mounted) {
      _fadePolling = false;
      return;
    }
    _update();
    final until = _fadePollUntil;
    if (until != null && DateTime.now().isBefore(until)) {
      WidgetsBinding.instance.addPostFrameCallback(_pollFade);
    } else {
      _fadePolling = false;
    }
  }

  void _update() {
    // 新页面尚未到达（未 attach / viewport 未就绪）时保持上一页状态。
    if (!_controller.hasClients ||
        _controller.position.viewportDimension <= 0) {
      return;
    }
    final pos = _controller.position;
    final top = pos.extentBefore > 1;
    final bottom = pos.extentAfter > 1;
    // 只更新 notifier，不触发 State.setState：避免虚化变化时重建 ListView
    // 而在滚动过程中引起 ScrollPosition 跳动。
    if (top != _fadeTop.value) _fadeTop.value = top;
    if (bottom != AndroidScrollFade.bottomFade.value) {
      AndroidScrollFade.bottomFade.value = bottom;
    }
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
        valueListenable: _fadeTop,
        builder: (context, top, child) => ValueListenableBuilder<bool>(
          valueListenable: AndroidScrollFade.bottomFade,
          builder: (context, bottom, child) => FgFadeEdges(
            fadeTop: top,
            fadeBottom: bottom,
            extent: 0.14,
            topInset: widget.topInset,
            child: child!,
          ),
          child: child,
        ),
        // 滚动视图只在父级真正重建时创建，虚化状态切换不会重建它。
        child: widget.builder(_controller),
      );
}

/// Android 全局内容区底部保留高度：悬浮玻璃胶囊底栏（48）+ 上下各 1 安卓间距
/// + 系统导航栏手势区。所有页面滚动内容统一按此留白，最后一项不被胶囊遮挡。
double androidBottomReserve(BuildContext context) =>
    48 + kAndroidGap * 4 + MediaQuery.paddingOf(context).bottom;

/// 满宽单列商品卡：上下左右统一 1 安卓间距，内容区按 Win 商品卡内容比例，
/// 内部字号固定不缩放；「发行于」紧接名称下方，不拉开距离。
class AndroidStoreProductCard extends StatefulWidget {
  const AndroidStoreProductCard({
    super.key,
    required this.product,
    required this.onOpenDetail,
  });

  final StoreProduct product;
  final StoreDetailOpened onOpenDetail;

  /// Win 内容区：卡宽 360 - 左右 16×2 = 328，缩略图 112×64 = 内容高 64。
  /// Android 上下左右均为 12，内容高按同比例换算后再加 24 内边距。
  static double heightFor(double width) =>
      (width - kAndroidGap * 2) * (FgGrid.cell * 2) /
          (((FgGrid.cell * 23 - FgSpacing.gap) / 2) - FgSpacing.gap * 2) +
      kAndroidGap * 2;

  @override
  State<AndroidStoreProductCard> createState() =>
      _AndroidStoreProductCardState();
}

class _AndroidStoreProductCardState extends State<AndroidStoreProductCard> {
  final GlobalKey _artKey = GlobalKey();

  String _localizedName(StoreProduct product) =>
      product.name.isNotEmpty ? product.name : product.englishName;

  @override
  Widget build(BuildContext context) {
    final p = widget.product;
    final released = p.releaseDate.replaceAll(RegExp(r'\s'), '');
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final height = AndroidStoreProductCard.heightFor(width);
        final thumbHeight = height - kAndroidGap * 2;
        final thumbWidth = thumbHeight * 1.75;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            final box = _artKey.currentContext?.findRenderObject()
                as RenderBox?;
            final provider = ActivityCache.providerCached(
              ActivityCatalog.wallpaper(p.id),
            );
            final origin = box != null
                ? StoreDetailOrigin(
                    rect: box.localToGlobal(Offset.zero) & box.size,
                    image: provider,
                    artKey: _artKey,
                  )
                : StoreDetailOrigin(
                    rect: Rect.zero,
                    image: provider,
                    artKey: _artKey,
                  );
            widget.onOpenDetail(p.id, origin);
          },
          child: Container(
            width: width,
            height: height,
            padding: const EdgeInsets.all(kAndroidGap),
            decoration: BoxDecoration(
              color: Palette.chatWhiteGlass,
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
                                      // 沿用 Win 的带内偏移，把文字从斜带中心推回
                                      // 缩略图可见段；关闭跑马灯避免占满带子宽后左对齐绘制。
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
                const SizedBox(width: kAndroidGap),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        _localizedName(p),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: FgText.regular(
                          fontSize: FgType.small,
                          color: Palette.text,
                        ),
                      ),
                      const SizedBox(height: 2),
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
                      const Spacer(),
                      Align(
                        alignment: Alignment.bottomRight,
                        child: ValueListenableBuilder<int>(
                          valueListenable: MapStore.revision,
                          builder: (context, _, __) => StorePriceTag(
                            price: p.price,
                            discountPercent: p.discountPercent,
                            owned: storeProductOwned(p),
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
      },
    );
  }
}

/// Android 热销榜：商品卡与首页一致，下方一条分割线 + 三等分参数区
/// （排名 / 变更 / 周数，上参数下标题，各自区域居中）。
class AndroidStoreHotPage extends StatefulWidget {
  const AndroidStoreHotPage({super.key, required this.onOpenDetail});

  final StoreDetailOpened onOpenDetail;

  @override
  State<AndroidStoreHotPage> createState() => _AndroidStoreHotPageState();
}

class _AndroidStoreHotPageState extends State<AndroidStoreHotPage> {
  @override
  void initState() {
    super.initState();
    MapHotStore.revision.addListener(_changed);
    StoreCarouselStore.products.addListener(_changed);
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

  String _changeText(MapHotEntry entry) {
    final prev = entry.prevRank;
    if (prev == null) return '新';
    final delta = prev - entry.rank;
    if (delta > 0) return '▲ $delta';
    if (delta < 0) return '▼ ${-delta}';
    return '—';
  }

  Color _changeColor(MapHotEntry entry) {
    final prev = entry.prevRank;
    if (prev == null) return Palette.skyBlue;
    final delta = prev - entry.rank;
    if (delta > 0) return Palette.online;
    if (delta < 0) return Palette.dangerText;
    return Palette.muted;
  }

  @override
  Widget build(BuildContext context) {
    final entries = MapHotStore.entries.take(9).toList();
    if (entries.isEmpty) {
      return Center(
        child: Text(
          '暂无榜单数据',
          style: FgText.regular(fontSize: FgType.small, color: Palette.muted),
        ),
      );
    }
    final products = <String, StoreProduct>{};
    for (final product in StoreCarouselStore.products.value) {
      products.putIfAbsent(product.id, () => product);
    }
    return AndroidScrollFade(
      builder: (controller) => ListView(
        controller: controller,
        padding: EdgeInsets.fromLTRB(
            kAndroidGap, 0, kAndroidGap, androidBottomReserve(context)),
        children: [
          for (var i = 0; i < entries.length; i++) ...[
            if (i > 0) const SizedBox(height: kAndroidGap),
            _HotRow(
              entry: entries[i],
              product: products[entries[i].activityId],
              changeText: _changeText(entries[i]),
              changeColor: _changeColor(entries[i]),
              onOpenDetail: widget.onOpenDetail,
            ),
          ],
        ],
      ),
    );
  }
}

class _HotRow extends StatelessWidget {
  const _HotRow({
    required this.entry,
    required this.product,
    required this.changeText,
    required this.changeColor,
    required this.onOpenDetail,
  });

  final MapHotEntry entry;
  final StoreProduct? product;
  final String changeText;
  final Color changeColor;
  final StoreDetailOpened onOpenDetail;

  Widget _param(String value, String label, {Color? color}) => Expanded(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            // 短参数关闭单行跑马灯：否则 FgTextLabel 占满可用宽度并从左上绘制，
            // 导致 Column 的居中失效。
            Text(
              value,
              maxLines: 1,
              marquee: false,
              style: FgText.regular(
                fontSize: FgType.small,
                color: color ?? Palette.text,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              label,
              maxLines: 1,
              marquee: false,
              style: FgText.regular(
                fontSize: FgType.tiny,
                color: Palette.muted,
              ),
            ),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final productHeight = AndroidStoreProductCard.heightFor(width);
        final released = product == null
            ? ''
            : product!.releaseDate.replaceAll(RegExp(r'\s'), '');
        final name = product == null ? entry.label : product!.name;
        final thumbHeight = productHeight - kAndroidGap * 2;
        final thumbWidth = thumbHeight * 1.75;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: product == null
              ? null
              : () => onOpenDetail(
                    product!.id,
                    StoreDetailOrigin(
                      rect: Rect.zero,
                      image: ActivityCache.providerCached(
                        ActivityCatalog.wallpaper(product!.id),
                      ),
                      artKey: GlobalKey(),
                    ),
                  ),
          child: Container(
            width: width,
            decoration: BoxDecoration(
              color: Palette.chatWhiteGlass,
              borderRadius: BorderRadius.circular(StoreCardRadius.value),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // 商品主体与首页卡逐像素一致：上下左右 1 间距，
                // 主体下方留白由参数区距上的 1 间距提供，不重复加。
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                      kAndroidGap, kAndroidGap, kAndroidGap, 0),
                  child: SizedBox(
                    height: productHeight - kAndroidGap * 2,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: SizedBox(
                            width: thumbWidth,
                            height: thumbHeight,
                            child: product == null
                                ? Container(color: Palette.borderSoft)
                                : Image(
                                    image: ActivityCache.providerCached(
                                      ActivityCatalog.wallpaper(product!.id),
                                    ),
                                    fit: BoxFit.cover,
                                    gaplessPlayback: true,
                                  ),
                          ),
                        ),
                        const SizedBox(width: kAndroidGap),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Text(
                                name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: FgText.regular(
                                    fontSize: FgType.small,
                                    color: Palette.text),
                              ),
                              const SizedBox(height: 2),
                              if (released.isNotEmpty)
                                Text(
                                  '${I18n.tr('发行于')}：$released',
                                  translate: false,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: FgText.regular(
                                      fontSize: FgType.tiny,
                                      color: Palette.muted),
                                ),
                              const Spacer(),
                              Align(
                                alignment: Alignment.bottomRight,
                                child: product == null
                                    ? Text('暂未上架',
                                        style: FgText.regular(
                                            fontSize: FgType.tiny,
                                            color: Palette.muted))
                                    : ValueListenableBuilder<int>(
                                        valueListenable: MapStore.revision,
                                        builder: (context, _, __) =>
                                            StorePriceTag(
                                          price: product!.price,
                                          discountPercent:
                                              product!.discountPercent,
                                          owned: storeProductOwned(product!),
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
                // 参数区仅以 2 条竖线三等分，距上距下都是 1 安卓间距；
                // 距下的 1 间距即卡片底部留白，不重复加。
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: kAndroidGap),
                  child: Row(
                    children: [
                      _param('${entry.rank}', '排名'),
                      SizedBox(
                        width: 1,
                        height: 34,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: const Color(0x66FFFFFF),
                          ),
                        ),
                      ),
                      _param(changeText, '变更', color: changeColor),
                      SizedBox(
                        width: 1,
                        height: 34,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: const Color(0x66FFFFFF),
                          ),
                        ),
                      ),
                      _param('${entry.streakDays}', '周数'),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Android 个人日历：日历卡在上、未发行活动卡片在下，单列满宽，字号固定不缩放。
class AndroidStoreCalendarPage extends StatelessWidget {
  const AndroidStoreCalendarPage({super.key, required this.onOpenDetail});

  final StoreDetailOpened onOpenDetail;

  @override
  Widget build(BuildContext context) =>
      ValueListenableBuilder<List<StoreProduct>>(
        valueListenable: StoreCarouselStore.products,
        builder: (context, products, _) {
          final today = AppTime.businessDay();
          final upcoming = products.where((p) {
            final date = StoreCalendarPage.parseRelease(p.releaseDate);
            if (date == null) return true;
            return !date.isBefore(today);
          }).toList()
            ..sort((a, b) {
              final ad = StoreCalendarPage.parseRelease(a.releaseDate);
              final bd = StoreCalendarPage.parseRelease(b.releaseDate);
              if (ad != null && bd != null) return ad.compareTo(bd);
              if (ad != null) return 1;
              if (bd != null) return -1;
              return a.sortOrder.compareTo(b.sortOrder);
            });
          final byDay = <DateTime, List<StoreProduct>>{};
          for (final p in upcoming) {
            final date = StoreCalendarPage.parseRelease(p.releaseDate);
            if (date == null) continue;
            byDay
                .putIfAbsent(DateTime(date.year, date.month, date.day), () => [])
                .add(p);
          }
          return AndroidScrollFade(
            builder: (controller) {
              final width = MediaQuery.sizeOf(context).width - kAndroidGap * 2;
                final calendarHeight = width * 0.92;
                return ListView(
                  controller: controller,
                  padding: EdgeInsets.fromLTRB(
                      kAndroidGap, 0, kAndroidGap, androidBottomReserve(context)),
                  children: [
                    SizedBox(
                      height: calendarHeight,
                      child: StoreCalendarCard(today: today, byDay: byDay),
                    ),
                    for (final p in upcoming) ...[
                      const SizedBox(height: kAndroidGap),
                      AndroidStoreProductCard(
                        product: p,
                        onOpenDetail: onOpenDetail,
                      ),
                    ],
                  ],
                );
            },
          );
        },
      );
}

/// Android 折扣与活动：首行 2 张竖版大卡与 Win 一致，其余商品用首页同款单列卡。
/// 数据由父级监听并传入，页面本身与首页同构，避免嵌套 ValueListenableBuilder。
class AndroidStoreDiscountPage extends StatelessWidget {
  const AndroidStoreDiscountPage({
    super.key,
    required this.products,
    required this.onOpenDetail,
  });

  final List<StoreProduct> products;
  final StoreDetailOpened onOpenDetail;

  @override
  Widget build(BuildContext context) {
    final discounted = products
        .where((p) =>
            p.discountPercent != null &&
            p.discountPercent! > 0 &&
            p.discountPercent! < 100)
        .toList()
      ..sort(StoreDiscountPage.compareDiscount);
    // 版本（游戏本体）全部用竖版大卡，DLC 一律用普通卡。
    final big = discounted.where((p) => !p.isDlc).toList();
    final rest = discounted.where((p) => p.isDlc).toList();
    final width = MediaQuery.sizeOf(context).width - kAndroidGap * 2;
    // Win 大卡宽 (704 - 16)/2 = 344、高 5 格 = 160；Android 满宽单列按同比例。
    final bigHeight = width * (FgGrid.cell * 5) /
        (((FgGrid.cell * 23 - FgSpacing.gap * 2) - FgSpacing.gap) / 2);
    return AndroidScrollFade(
      builder: (controller) => ListView(
        controller: controller,
        padding: EdgeInsets.fromLTRB(
            kAndroidGap, 0, kAndroidGap, androidBottomReserve(context)),
        children: [
          // 版本大卡各占 1 行满宽，DLC 普通卡单列。
          for (var i = 0; i < big.length; i++) ...[
            SizedBox(
              height: bigHeight,
              child: _DiscountBigCard(
                product: big[i],
                onOpenDetail: onOpenDetail,
              ),
            ),
            const SizedBox(height: kAndroidGap),
          ],
          for (var i = 0; i < rest.length; i++) ...[
            if (i > 0) const SizedBox(height: kAndroidGap),
            AndroidStoreProductCard(
              product: rest[i],
              onOpenDetail: onOpenDetail,
            ),
          ],
        ],
      ),
    );
  }
}

/// 竖版折扣大卡：图片占上方约 4/5，右下悬浮高价签，下方 1 行左侧名称。
class _DiscountBigCard extends StatelessWidget {
  const _DiscountBigCard({
    required this.product,
    required this.onOpenDetail,
  });

  final StoreProduct product;
  final StoreDetailOpened onOpenDetail;

  @override
  Widget build(BuildContext context) {
    final name = product.name.isNotEmpty ? product.name : product.englishName;
    return LayoutBuilder(
      builder: (context, constraints) {
        final height = constraints.maxHeight;
        final infoHeight = FgGrid.cell;
        final imageHeight = height - infoHeight;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => onOpenDetail(
            product.id,
            StoreDetailOrigin(
              rect: Rect.zero,
              image: ActivityCache.providerCached(
                ActivityCatalog.wallpaper(product.id),
              ),
              artKey: GlobalKey(),
            ),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(StoreCardRadius.value),
            child: Container(
              color: Palette.chatWhiteGlass,
              child: Stack(
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.vertical(
                          top: Radius.circular(StoreCardRadius.value),
                        ),
                        child: SizedBox(
                          height: imageHeight,
                          child: Image(
                            image: ActivityCache.providerCached(
                              ActivityCatalog.wallpaper(product.id),
                            ),
                            fit: BoxFit.cover,
                            gaplessPlayback: true,
                          ),
                        ),
                      ),
                      SizedBox(
                        height: infoHeight,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: kAndroidGap),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: Text(
                              name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: FgText.regular(
                                  fontSize: FgType.small,
                                  color: Palette.text),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  Positioned(
                    right: 0,
                    bottom: 0,
                    child: Container(
                      padding: const EdgeInsets.all(kAndroidGap),
                      decoration: BoxDecoration(
                        color: const Color(0xFF525255),
                        borderRadius: const BorderRadius.only(
                          topLeft: Radius.circular(StoreCardRadius.value),
                          bottomRight: Radius.circular(StoreCardRadius.value),
                        ),
                      ),
                      child: ValueListenableBuilder<int>(
                        valueListenable: MapStore.revision,
                        builder: (context, _, __) => StorePriceTag(
                          price: product.price,
                          discountPercent: product.discountPercent,
                          owned: storeProductOwned(product),
                          tall: true,
                          cardOverlay: true,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
