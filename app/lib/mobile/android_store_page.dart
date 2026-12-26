import 'dart:async';

import 'android_store_detail_page.dart';
import 'android_store_subpages.dart';
import 'android_store_tabs.dart';
import '../activities/activity_cache.dart';
import '../activities/store_banner_store.dart';
import '../activities/store_carousel_store.dart';
import '../activities/news_store.dart';
import '../i18n/i18n.dart';
import '../shell/store_banner.dart';
import '../shell/store_card.dart';
import '../shell/store_carousel.dart';
import '../theme/design_svg_icon.dart';
import '../theme/image_decode.dart';
import '../theme/fg_ui.dart';
import '../theme/grid.dart';
import '../theme/palette.dart';
import '../theme/typography.dart';

/// Android 商店首页：无 Win 大卡片包裹，标题/标签/轮播/商品卡全部独立满宽排列。
///
/// 字号固定为逻辑像素（sp），只受 Android 系统字体大小与 DPI 影响；
/// 高度按 Win 基准宽度 736（23 格）与对应卡片高度等比例换算，内部不做任何缩放。
class AndroidStorePage extends StatefulWidget {
  const AndroidStorePage({super.key, this.onExit});

  /// 首页按系统返回键且无更内层状态时的兜底回调。
  final VoidCallback? onExit;

  @override
  State<AndroidStorePage> createState() => AndroidStorePageState();
}

class AndroidStorePageState extends State<AndroidStorePage> {
  String _section = StoreCard.pageLabels.first;
  double? _upcomingOffset;

  /// 4 个页签、搜索 / 愿望单 / 购物车、商品详情均为同级可切换状态或独立跳转页。
  /// 商品详情由 Navigator 推送 AndroidStoreDetailPage，不再占用首页二级态。
  void _selectSection(String label) {
    if (label == _section) return;
    setState(() => _section = label);
  }

  /// 商品详情等均为独立路由；首页自身不再有需要系统返回键消费的子状态。
  bool goBack() => false;

  void _pushSub(Widget page) {
    Navigator.of(context).push(androidCardRoute<void>(page));
  }

  void _openDetail(String id, StoreDetailOrigin origin) {
    _pushSub(AndroidStoreDetailPage(activityId: id));
  }

  @override
  void initState() {
    super.initState();
    StoreCarouselStore.products.addListener(_onStoreData);
    StoreCarouselStore.searchProducts.addListener(_onStoreData);
  }

  void _onStoreData() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    StoreCarouselStore.products.removeListener(_onStoreData);
    StoreCarouselStore.searchProducts.removeListener(_onStoreData);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final topInset = MediaQuery.paddingOf(context).top;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.only(top: topInset),
          child: _buildTitleBar(),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(kAndroidGap, 6, kAndroidGap, 10),
          child: SizedBox(
            height: StoreCard.rowItemHeight,
            child: StorePageTabs(
              labels: StoreCard.pageLabels,
              selected: _section,
              onChanged: _selectSection,
            ),
          ),
        ),
        Expanded(child: _buildBody()),
      ],
    );
  }

  /// 大字号标题 + 右侧 3 个独立二级页入口按钮右对齐。
  Widget _buildTitleBar() => Padding(
        padding: const EdgeInsets.only(left: kAndroidGap),
        child: SizedBox(
          height: 56,
          child: Row(
            children: [
              Expanded(
                child: Text(
                  I18n.tr('商店'),
                  maxLines: 1,
                  marquee: false,
                  overflow: TextOverflow.ellipsis,
                  style: FgText.regular(
                    fontSize: FgType.large,
                    color: Palette.text,
                  ),
                ),
              ),
              const SizedBox(width: kAndroidGap),
              StoreCircleButton(
                icon: Icons.search,
                label: I18n.tr('搜索'),
                selected: false,
                iconBuilder: (color, size) => DesignSvgIcon(
                  path: storeSearchPath,
                  color: color,
                  size: size,
                ),
                onTap: () => _pushSub(
                  AndroidStoreSearchPage(onOpenDetail: _openDetail),
                ),
              ),
              const SizedBox(width: kAndroidGap),
              StoreCircleButton(
                icon: Icons.favorite_border,
                label: StoreCard.wishlistPage,
                selected: false,
                iconBuilder: (color, size) => DesignSvgIcon(
                  path: wishlistOutlinePath,
                  color: color,
                  size: size,
                ),
                onTap: () => _pushSub(
                  AndroidStoreWishlistPage(onOpenDetail: _openDetail),
                ),
              ),
              const SizedBox(width: kAndroidGap),
              StoreCircleButton(
                icon: Icons.shopping_cart_outlined,
                label: StoreCard.cartPage,
                selected: false,
                iconBuilder: (color, size) =>
                    DesignSvgIcon(path: cartPath, color: color, size: size),
                onTap: () => _pushSub(
                  AndroidStoreCartPage(onOpenDetail: _openDetail),
                ),
              ),
              const SizedBox(width: kAndroidGap),
            ],
          ),
        ),
      );

  Widget _buildBody() {
    if (_section == StoreCard.pageLabels[1]) {
      return AndroidStoreHotPage(onOpenDetail: _openDetail);
    }
    if (_section == StoreCard.pageLabels[2]) {
      final search = StoreCarouselStore.searchProducts.value;
      return AndroidStoreDiscountPage(
        products: search.isNotEmpty
            ? search
            : StoreCarouselStore.products.value,
        onOpenDetail: _openDetail,
      );
    }
    if (_section == StoreCard.pageLabels[3]) {
      return AndroidStoreCalendarPage(onOpenDetail: _openDetail);
    }
    return _buildHome();
  }

  /// 商店首页：合并轮播 + 单列商品卡，全部独立满宽圆角，无大卡片背景。
  Widget _buildHome() => AndroidScrollFade(
        builder: (controller) => ListView(
        controller: controller,
        padding: EdgeInsets.fromLTRB(
          kAndroidGap,
          0,
          kAndroidGap,
          androidBottomReserve(context),
        ),
        children: [
          const AndroidStoreCarousel(),
          const SizedBox(height: kAndroidGap),
          ValueListenableBuilder<List<StoreProduct>>(
            valueListenable: StoreCarouselStore.products,
            builder: (context, products, _) {
              final rows = <Widget>[];
              for (var i = 0; i < products.length; i++) {
                if (i > 0) rows.add(const SizedBox(height: kAndroidGap));
                rows.add(
                  AndroidStoreProductCard(
                    product: products[i],
                    onOpenDetail: _openDetail,
                  ),
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: rows,
              );
            },
          ),
        ],
      ),
      );
}

/// 固定卡片 + 内部内容水平滚动轮播：xx推出广告 + 所有新闻。
/// 卡片外框固定不动，内部水平自动 5 秒一滚动；用户手动拖动时屏蔽自动滚动 10 秒；
/// 进度条位于卡片外部，距上下卡片各 1 安卓间距。
class AndroidStoreCarousel extends StatefulWidget {
  const AndroidStoreCarousel({super.key});

  /// Win 中央轮播卡比例：中央卡占整条 62%，高 6 格，按屏宽等比换算。
  static double heightFor(double width) =>
      width * (FgGrid.cell * 6) / (FgGrid.cell * 23 * 0.62);

  @override
  State<AndroidStoreCarousel> createState() => _AndroidStoreCarouselState();
}

class _StoreSlide {
  const _StoreSlide.banner(this.banner) : news = null;
  const _StoreSlide.news(this.news) : banner = null;

  final StoreBanner? banner;
  final NewsItem? news;
}

class _AndroidStoreCarouselState extends State<AndroidStoreCarousel> {
  /// 虚拟大页数 + 中间起始页，保证前后都有足够页面实现真正无缝循环。
  static const int _virtualCount = 100000;
  static const int _startPage = 50000;

  final PageController _controller =
      PageController(initialPage: _startPage);
  Timer? _timer;
  Timer? _resumeTimer;
  bool _autoEnabled = true;
  int _page = _startPage;
  int _slideCount = 0;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onPageChanged);
    _restartTimer();
  }

  void _onPageChanged() {
    final page = _controller.page?.round() ?? _page;
    if (page != _page) setState(() => _page = page);
  }

  void _restartTimer() {
    _timer?.cancel();
    if (!_autoEnabled) return;
    _timer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (!mounted || !_autoEnabled || _slideCount < 2) return;
      _controller.animateToPage(
        _page + 1,
        duration: const Duration(milliseconds: 500),
        curve: Curves.easeInOutCubic,
      );
    });
  }

  /// 用户手动拖动后屏蔽自动滚动 10 秒，再恢复 5 秒一滚动。
  void _suppressAuto10s() {
    _timer?.cancel();
    _resumeTimer?.cancel();
    if (_autoEnabled && mounted) setState(() => _autoEnabled = false);
    _resumeTimer = Timer(const Duration(seconds: 10), () {
      if (!mounted) return;
      setState(() => _autoEnabled = true);
      _restartTimer();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _resumeTimer?.cancel();
    _controller.removeListener(_onPageChanged);
    _controller.dispose();
    super.dispose();
  }

  void _jumpTo(int index) {
    if (_slideCount < 2) return;
    final current = ((_page % _slideCount) + _slideCount) % _slideCount;
    var delta = index - current;
    if (delta > _slideCount ~/ 2) delta -= _slideCount;
    if (delta < -(_slideCount ~/ 2)) delta += _slideCount;
    if (delta == 0) return;
    _controller.animateToPage(
      _page + delta,
      duration: const Duration(milliseconds: 500),
      curve: Curves.easeInOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<StoreBanner?>(
        valueListenable: StoreBannerStore.current,
        builder: (context, banner, _) =>
            ValueListenableBuilder<List<NewsItem>>(
          valueListenable: NewsStore.items,
          builder: (context, news, _) {
            final slides = <_StoreSlide>[
              if (banner != null) _StoreSlide.banner(banner),
              for (final item in news) _StoreSlide.news(item),
            ];
            _slideCount = slides.length;
            if (slides.isEmpty) return const SizedBox.shrink();
            final active =
                ((_page % slides.length) + slides.length) % slides.length;
            return LayoutBuilder(
              builder: (context, constraints) {
                final height = AndroidStoreCarousel.heightFor(constraints.maxWidth);
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // 卡片外框固定，内部内容水平自动 5 秒一滚动；
                    // 用户手动拖动时屏蔽自动滚动 10 秒。
                    SizedBox(
                      height: height,
                      child: ClipRRect(
                        borderRadius:
                            BorderRadius.circular(StoreCardRadius.value),
                        child: NotificationListener<ScrollStartNotification>(
                          onNotification: (notification) {
                            if (notification.dragDetails != null) {
                              _suppressAuto10s();
                            }
                            return false;
                          },
                          child: PageView.builder(
                            controller: _controller,
                            scrollDirection: Axis.horizontal,
                            itemCount: _virtualCount,
                            onPageChanged: (page) =>
                                setState(() => _page = page),
                            itemBuilder: (context, i) => _buildSlide(
                              slides[i % slides.length],
                              height,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: kAndroidGap),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        for (var i = 0; i < slides.length; i++) ...[
                          if (i > 0) const SizedBox(width: 6),
                          GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () => _jumpTo(i),
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 260),
                              width: i == active ? 18 : 8,
                              height: 4,
                              decoration: BoxDecoration(
                                color: i == active
                                    ? Palette.accent
                                    : Palette.muted,
                                borderRadius: BorderRadius.circular(4),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                );
              },
            );
          },
        ),
      );

  Widget _buildSlide(_StoreSlide slide, double height) {
    final banner = slide.banner;
    if (banner != null) {
      if (banner.ad != null) return _AdPicture(ad: banner.ad!);
      return StoreActivityBanner(
        activityId: banner.activityId ?? '',
        text: banner.text,
        kind: banner.kind,
      );
    }
    final item = slide.news!;
    return Stack(
      fit: StackFit.expand,
      children: [
        Image(
          image: NewsStore.imageProvider(item.imageUrl),
          fit: BoxFit.cover,
          gaplessPlayback: true,
          errorBuilder: (_, __, ___) =>
              const ColoredBox(color: Palette.cardSolid),
        ),
        // 下半卡固定 50% 半透明黑，顶部 30% 区间向上渐隐虚化，不再全屏压黑。
        Align(
          alignment: Alignment.bottomCenter,
          child: SizedBox(
            width: double.infinity,
            height: height * 0.5,
            child: const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.transparent,
                    Color(0x80000000),
                    Color(0x80000000),
                  ],
                  stops: [0.0, 0.3, 1.0],
                ),
              ),
            ),
          ),
        ),
        // 标题 1 行、正文最多 3 行，超出省略。
        Padding(
          padding: const EdgeInsets.all(kAndroidGap),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              Text(
                item.displayTitle,
                maxLines: 1,
                marquee: false,
                overflow: TextOverflow.ellipsis,
                translate: false,
                style: FgText.regular(
                  fontSize: FgType.small,
                  color: Palette.text,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                item.displayBody,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                translate: false,
                style: FgText.regular(
                  fontSize: FgType.tiny,
                  color: const Color(0xE6FFFFFF),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// 轮播广告图：按本地缓存优先顺序读取，与 Win 横幅同一口径。
class _AdPicture extends StatelessWidget {
  const _AdPicture({required this.ad});

  final StoreAd ad;

  @override
  Widget build(BuildContext context) {
    for (final url in <String>[
      StoreAdCatalog.picture(ad.code),
      StoreAdCatalog.pictureLegacy(ad.code),
    ]) {
      final file = ActivityCache.existing(url);
      if (file != null) {
        return ClipRRect(
          borderRadius: BorderRadius.circular(StoreCardRadius.value),
          child: Image(
            image: FgImageDecode.file(file),
            fit: BoxFit.cover,
            gaplessPlayback: true,
          ),
        );
      }
    }
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Palette.chatWhiteGlass,
        borderRadius: BorderRadius.circular(StoreCardRadius.value),
      ),
    );
  }
}
