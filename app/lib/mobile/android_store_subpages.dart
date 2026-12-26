import 'dart:async';

import 'package:flutter/services.dart';

import 'android_store_tabs.dart';
import '../account/cart_store.dart';
import '../account/wishlist_store.dart';
import '../activities/store_carousel_store.dart';
import '../i18n/i18n.dart';
import '../shell/store_card.dart';
import '../shell/store_carousel.dart';
import '../shell/store_search.dart';
import '../theme/fg_ui.dart';
import '../theme/palette.dart';
import '../theme/grid.dart';
import '../theme/spacing.dart';
import '../theme/typography.dart';

/// Android 卡片式水平滑入滑出转场（不使用系统预测性返回转场，避免全屏黑块）。
Route<T> androidCardRoute<T>(Widget page) => PageRouteBuilder<T>(
      // 底层页面在转场期间保持绘制，避免滑出/滑入露出系统黑底。
      opaque: false,
      pageBuilder: (_, __, ___) => page,
      transitionDuration: const Duration(milliseconds: 280),
      reverseTransitionDuration: const Duration(milliseconds: 280),
      transitionsBuilder: (context, animation, secondary, child) {
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic,
        );
        return SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(1, 0),
            end: Offset.zero,
          ).animate(curved),
          child: child,
        );
      },
    );

/// 全 App 统一安卓支付按钮：圆角矩形、满宽、中字号、粉色。
class AndroidPayButton extends StatelessWidget {
  const AndroidPayButton({
    super.key,
    required this.label,
    required this.onTap,
    this.enabled = true,
  });

  final String label;
  final VoidCallback onTap;
  final bool enabled;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: kAndroidGap),
        child: SizedBox(
          width: double.infinity,
          height: 48,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: enabled ? Palette.accent : Palette.muted,
              borderRadius: BorderRadius.circular(StoreCardRadius.value),
            ),
            child: InkWell(
              onTap: enabled ? onTap : null,
              borderRadius: BorderRadius.circular(StoreCardRadius.value),
              child: Center(
                child: Text(
                  label,
                  maxLines: 1,
                  marquee: false,
                  style: FgText.regular(
                    fontSize: FgType.medium,
                    color: Palette.chrome,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
}

/// 二级/三级页标题栏：左上返回按钮（距左 1 间距）+ 1 间距 + 标题或搜索框。
/// 搜索框模式下右边距 1 间距，其余区域全给搜索框；普通模式右边全空。
class AndroidSubPageBar extends StatelessWidget {
  const AndroidSubPageBar({
    super.key,
    required this.title,
    this.searchBox,
    this.actions,
  });

  final String title;
  final Widget? searchBox;

  /// 右上角操作按钮（如详情页折扣曲线 / 愿望单），按钮之间 1 安卓间距。
  final List<Widget>? actions;

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.only(
          top: MediaQuery.paddingOf(context).top,
          left: kAndroidGap,
          right: kAndroidGap,
        ),
        child: SizedBox(
          height: 56,
          child: Row(
            children: [
              StoreCircleButton(
                icon: Icons.chevron_left,
                label: '返回',
                selected: false,
                onTap: () => Navigator.of(context).maybePop(),
              ),
              const SizedBox(width: kAndroidGap),
              Expanded(
                child: searchBox ??
                    Text(
                      title,
                      maxLines: 1,
                      marquee: false,
                      overflow: TextOverflow.ellipsis,
                      style: FgText.regular(
                        fontSize: FgType.large,
                        color: Palette.text,
                      ),
                    ),
              ),
              if (actions != null) ...[
                const SizedBox(width: kAndroidGap),
                for (var i = 0; i < actions!.length; i++) ...[
                  if (i > 0) const SizedBox(width: kAndroidGap),
                  actions![i],
                ],
              ],
            ],
          ),
        ),
      );
}

/// 按小字号测量一组标题中最长者的宽度，统一对齐所有筛选行。
double androidFilterLabelWidth(List<String> labels) {
  var maxWidth = 0.0;
  for (final label in labels) {
    final painter = TextPainter(
      text: TextSpan(
        text: label,
        style: FgText.regular(fontSize: FgType.small),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    if (painter.width > maxWidth) maxWidth = painter.width;
  }
  // 留 6dp 余量，避免紧宽度下字体度量误差裁掉末字。
  return maxWidth.ceilToDouble() + 6.0;
}

/// 筛选行：左侧短标题，右侧选项占满剩余宽度并可横向滚动。
class AndroidFilterRow extends StatelessWidget {
  const AndroidFilterRow({
    super.key,
    required this.label,
    required this.options,
    required this.selected,
    required this.onChanged,
    this.labelWidth = 56,
  });

  final String label;
  final double labelWidth;
  final List<String> options;
  final Set<String> selected;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            if (label.isNotEmpty) ...[
              ConstrainedBox(
                constraints: BoxConstraints(minWidth: labelWidth),
                child: Text(
                  label,
                  maxLines: 1,
                  marquee: false,
                  overflow: TextOverflow.visible,
                  style: FgText.regular(
                    fontSize: FgType.small,
                    color: Palette.muted,
                  ),
                ),
              ),
              const SizedBox(width: kAndroidGap),
            ],
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (var i = 0; i < options.length; i++) ...[
                      if (i > 0) const SizedBox(width: 8),
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => onChanged(options[i]),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 6),
                          decoration: BoxDecoration(
                            color: selected.contains(options[i])
                                ? Palette.accentSoft
                                : const Color(0x1AFFFFFF),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: selected.contains(options[i])
                                  ? Palette.accent
                                  : const Color(0x22FFFFFF),
                            ),
                          ),
                          child: Text(
                            options[i],
                            maxLines: 1,
                            marquee: false,
                            style: FgText.regular(
                              fontSize: FgType.tiny,
                              color: selected.contains(options[i])
                                  ? Palette.accent
                                  : Palette.text,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      );
}

/// 价格筛选行：滑动条 + 右侧文本（按最长文本宽度固定占位），正好占满剩余宽度。
class AndroidPriceSliderRow extends StatelessWidget {
  const AndroidPriceSliderRow({
    super.key,
    required this.value,
    required this.onChanged,
    this.labelWidth = 56,
  });

  final double value;
  final ValueChanged<double> onChanged;
  final double labelWidth;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            ConstrainedBox(
              constraints: BoxConstraints(minWidth: labelWidth),
              child: Text(
                '价格',
                maxLines: 1,
                marquee: false,
                overflow: TextOverflow.visible,
                style: FgText.regular(
                  fontSize: FgType.small,
                  color: Palette.muted,
                ),
              ),
            ),
            const SizedBox(width: kAndroidGap),
            // 完全沿用 PC 的 GlassSlider 18 档 + 任意价格档位与文字口径。
            Expanded(
              child: StorePriceSlider(
                maxPrice: value,
                onChanged: onChanged,
                horizontal: true,
              ),
            ),
          ],
        ),
      );
}

/// 二级页：搜索。顶部返回 + 搜索框，1 张筛选卡 7 行，下方单列商品卡。
class AndroidStoreSearchPage extends StatefulWidget {
  const AndroidStoreSearchPage({
    super.key,
    required this.onOpenDetail,
  });

  final StoreDetailOpened onOpenDetail;

  @override
  State<AndroidStoreSearchPage> createState() => _AndroidStoreSearchPageState();
}

class _AndroidStoreSearchPageState extends State<AndroidStoreSearchPage> {
  final TextEditingController _query = TextEditingController();
  final StoreSearchSession _session = StoreSearchSession();

  String _type = '全部';
  double _priceMax = 0;
  String _preference = '全部';
  final Set<String> _tags = <String>{'全部'};
  final Set<String> _years = <String>{'全部'};
  final Set<String> _developers = <String>{'全部'};
  final Set<String> _publishers = <String>{'全部'};

  static const List<String> _types = <String>['全部', '游戏', 'DLC'];
  static const List<String> _preferences = <String>[
    '全部',
    '隐藏已拥有',
    '仅库中',
  ];

  @override
  void dispose() {
    _query.dispose();
    _session.reset();
    super.dispose();
  }

  void _changed() => setState(() {});

  /// 「全部」与其他多选选项互斥；取消到最后一项时自动回到「全部」。
  void _toggle(Set<String> set, String value) {
    setState(() {
      if (value == '全部') {
        set
          ..clear()
          ..add('全部');
      } else {
        set.remove('全部');
        if (!set.remove(value)) set.add(value);
        if (set.isEmpty) set.add('全部');
      }
    });
  }

  StoreSearchFilter _buildFilter() {
    final f = _session.filter
      ..reset()
      ..games = _type == '游戏'
      ..dlcs = _type == 'DLC'
      ..hideOwned = _preference == '隐藏已拥有'
      ..libraryOnly = _preference == '仅库中';
    f.tags
      ..clear()
      ..addAll(_tags.where((e) => e != '全部'));
    f.years
      ..clear()
      ..addAll(_years.where((e) => e != '全部'));
    f.developers
      ..clear()
      ..addAll(_developers.where((e) => e != '全部'));
    f.publishers
      ..clear()
      ..addAll(_publishers.where((e) => e != '全部'));
    f.priceMax = _priceMax;
    return f;
  }

  @override
  Widget build(BuildContext context) {
    // 与 PC 完全一致：搜索池只取 searchProducts（含游戏与 DLC）。
    final all = StoreCarouselStore.searchProducts.value;
    final tags = <String>{};
    final years = <String>{};
    final developers = <String>{};
    final publishers = <String>{};
    for (final p in all) {
      tags.addAll(p.tags);
      final y = RegExp(r'\d{4}').firstMatch(p.releaseDate)?.group(0);
      if (y != null) years.add(y);
      if (p.developer.trim().isNotEmpty) developers.add(p.developer.trim());
      if (p.publisher.trim().isNotEmpty) publishers.add(p.publisher.trim());
    }
    final sortedTags = tags.toList()..sort();
    final sortedYears = years.toList()..sort();
    final sortedDev = developers.toList()..sort();
    final sortedPub = publishers.toList()..sort();
    final filter = _buildFilter();
    final keyword = _query.text.trim().toLowerCase();
    final results = all
        .where((p) => StoreSearch.matches(p, keyword, filter))
        .toList();

    return Scaffold(
      backgroundColor: Palette.appBg,
      body: Column(
        children: [
            AndroidSubPageBar(
              title: I18n.tr('搜索'),
              searchBox: SizedBox(
                height: 40,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Palette.chatWhiteGlass,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: SizedBox(
                        width: double.infinity,
                        child: TextField(
                          controller: _query,
                          onChanged: (_) => _changed(),
                          cursorColor: Palette.accent,
                          style: FgText.regular(
                              fontSize: FgType.small, color: Palette.text),
                          decoration: InputDecoration(
                            isCollapsed: true,
                            border: InputBorder.none,
                            hintText: I18n.tr('搜索商店内容...'),
                            hintStyle: FgText.regular(
                                fontSize: FgType.small,
                                color: Palette.muted),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          Expanded(
            child: AndroidScrollFade(
              builder: (controller) => ListView(
                controller: controller,
                padding: EdgeInsets.fromLTRB(kAndroidGap, kAndroidGap,
                    kAndroidGap, androidBottomReserve(context)),
                children: [
            Builder(builder: (context) {
              final labelWidth = androidFilterLabelWidth(const <String>[
                '类型', '价格', '偏好', '标签', '年份', '开发商', '发行商',
              ]);
              return Container(
              padding: const EdgeInsets.all(kAndroidGap),
              decoration: BoxDecoration(
                color: Palette.chatWhiteGlass,
                borderRadius: BorderRadius.circular(StoreCardRadius.value),
              ),
              child: Column(
                children: [
                  AndroidFilterRow(
                    label: '类型',
                    labelWidth: labelWidth,
                    options: _types,
                    selected: {_type},
                    onChanged: (v) => setState(() => _type = v),
                  ),
                  AndroidPriceSliderRow(
                    labelWidth: labelWidth,
                    value: _priceMax,
                    onChanged: (v) => setState(() => _priceMax = v),
                  ),
                  AndroidFilterRow(
                    label: '偏好',
                    labelWidth: labelWidth,
                    options: _preferences,
                    selected: {_preference},
                    onChanged: (v) => setState(() => _preference = v),
                  ),
                  AndroidFilterRow(
                    label: '标签',
                    labelWidth: labelWidth,
                    options: <String>['全部', ...sortedTags],
                    selected: _tags,
                    onChanged: (v) => _toggle(_tags, v),
                  ),
                  AndroidFilterRow(
                    label: '年份',
                    labelWidth: labelWidth,
                    options: <String>['全部', ...sortedYears],
                    selected: _years,
                    onChanged: (v) => _toggle(_years, v),
                  ),
                  AndroidFilterRow(
                    label: '开发商',
                    labelWidth: labelWidth,
                    options: <String>['全部', ...sortedDev],
                    selected: _developers,
                    onChanged: (v) => _toggle(_developers, v),
                  ),
                  AndroidFilterRow(
                    label: '发行商',
                    labelWidth: labelWidth,
                    options: <String>['全部', ...sortedPub],
                    selected: _publishers,
                    onChanged: (v) => _toggle(_publishers, v),
                  ),
                ],
              ),
              );
            }),
            const SizedBox(height: kAndroidGap),
            for (var i = 0; i < results.length; i++) ...[
              if (i > 0) const SizedBox(height: kAndroidGap),
              AndroidStoreProductCard(
                product: results[i],
                onOpenDetail: widget.onOpenDetail,
              ),
            ],
          ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 二级页：愿望单。顶部返回 + 标题，2 行单选排序卡片，下方单列愿望单商品。
class AndroidStoreWishlistPage extends StatefulWidget {
  const AndroidStoreWishlistPage({super.key, required this.onOpenDetail});

  final StoreDetailOpened onOpenDetail;

  @override
  State<AndroidStoreWishlistPage> createState() =>
      _AndroidStoreWishlistPageState();
}

class _AndroidStoreWishlistPageState extends State<AndroidStoreWishlistPage> {
  String _sortField = '时间';
  String _order = '降序';

  static const List<String> _fields = <String>['时间', '日期', '价格', '折扣'];
  static const List<String> _orders = <String>['降序', '升序'];

  double _priceValue(String price) =>
      double.tryParse(price.replaceAll(RegExp(r'[^0-9.]'), '')) ?? 0;

  int _dateValue(String raw) =>
      int.tryParse(RegExp(r'\d{4}').firstMatch(raw)?.group(0) ?? '') ?? 0;

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Palette.appBg,
        body: ValueListenableBuilder<List<WishlistEntry>>(
          valueListenable: WishlistStore.entries,
          builder: (context, entries, _) {
            // 与 PC StoreWishlistPage._items 一致：按 activityId 复用商店同款，
            // 不额外要求名称相等，避免名称不匹配时回退到单字/残缺短名。
            final byId = <String, StoreProduct>{
              for (final p in StoreCarouselStore.searchProducts.value)
                if (!p.isDlc) p.id: p,
              for (final p in StoreCarouselStore.products.value) p.id: p,
            };
            final rows = <({WishlistEntry entry, StoreProduct product})>[
              for (final e in entries)
                (entry: e, product: byId[e.activityId] ?? e.toProduct()),
            ];
            rows.sort((a, b) {
              final cmp = switch (_sortField) {
                '时间' => a.entry.addedAt.compareTo(b.entry.addedAt),
                '日期' => _dateValue(a.product.releaseDate)
                    .compareTo(_dateValue(b.product.releaseDate)),
                '价格' => _priceValue(a.product.price)
                    .compareTo(_priceValue(b.product.price)),
                '折扣' => (a.product.discountPercent ?? 0)
                    .compareTo(b.product.discountPercent ?? 0),
                _ => 0,
              };
              return _order == '升序' ? cmp : -cmp;
            });
            return Column(
              children: [
                AndroidSubPageBar(title: StoreCard.wishlistPage),
                Expanded(
                  child: AndroidScrollFade(
                    builder: (controller) => ListView(
                      controller: controller,
                      padding: EdgeInsets.fromLTRB(kAndroidGap, kAndroidGap,
                          kAndroidGap, androidBottomReserve(context)),
                      children: [
                  Builder(builder: (context) {
                    final labelWidth =
                        androidFilterLabelWidth(const <String>['规则', '排序']);
                    return Container(
                    padding: const EdgeInsets.all(kAndroidGap),
                    decoration: BoxDecoration(
                      color: Palette.chatWhiteGlass,
                      borderRadius:
                          BorderRadius.circular(StoreCardRadius.value),
                    ),
                    child: Column(
                      children: [
                        AndroidFilterRow(
                          label: '规则',
                          labelWidth: labelWidth,
                          options: _fields,
                          selected: {_sortField},
                          onChanged: (v) => setState(() => _sortField = v),
                        ),
                        AndroidFilterRow(
                          label: '排序',
                          labelWidth: labelWidth,
                          options: _orders,
                          selected: {_order},
                          onChanged: (v) => setState(() => _order = v),
                        ),
                      ],
                    ),
                    );
                  }),
                  const SizedBox(height: kAndroidGap),
                  for (var i = 0; i < rows.length; i++) ...[
                    if (i > 0) const SizedBox(height: kAndroidGap),
                    AndroidStoreProductCard(
                      product: rows[i].product,
                      onOpenDetail: widget.onOpenDetail,
                    ),
                  ],
                  if (rows.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(24),
                      child: Center(
                        child: Text(
                          '愿望单为空',
                          style: FgText.regular(
                              fontSize: FgType.small, color: Palette.muted),
                        ),
                      ),
                    ),
                      ],
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      );
}

/// 二级页：购物车。商品卡片列表 + 满宽粉色「前往支付」按钮进入三级结算页。
class AndroidStoreCartPage extends StatefulWidget {
  const AndroidStoreCartPage({super.key, required this.onOpenDetail});

  final StoreDetailOpened onOpenDetail;

  @override
  State<AndroidStoreCartPage> createState() => _AndroidStoreCartPageState();
}

class _AndroidStoreCartPageState extends State<AndroidStoreCartPage> {
  @override
  void initState() {
    super.initState();
    unawaited(CartStore.load());
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Palette.appBg,
        body: ValueListenableBuilder<List<CartEntry>>(
          valueListenable: CartStore.entries,
          builder: (context, entries, _) {
            final catalog = StoreCarouselStore.searchProducts.value.isNotEmpty
                ? StoreCarouselStore.searchProducts.value
                : StoreCarouselStore.products.value;
            return Column(
              children: [
                AndroidSubPageBar(title: StoreCard.cartPage),
                Expanded(
                  child: AndroidScrollFade(
                    builder: (controller) => ListView(
                      controller: controller,
                      padding: EdgeInsets.fromLTRB(kAndroidGap, kAndroidGap,
                          kAndroidGap, androidBottomReserve(context)),
                      children: [
                  for (var i = 0; i < entries.length; i++) ...[
                    if (i > 0) const SizedBox(height: kAndroidGap),
                    AndroidStoreProductCard(
                      product: _productOf(entries[i], catalog),
                      onOpenDetail: widget.onOpenDetail,
                    ),
                  ],
                  if (entries.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(24),
                      child: Center(
                        child: Text(
                          '购物车为空',
                          style: FgText.regular(
                              fontSize: FgType.small, color: Palette.muted),
                        ),
                      ),
                    ),
                  const SizedBox(height: kAndroidGap),
                  AndroidPayButton(
                    label: '前往支付',
                    enabled: entries.isNotEmpty,
                    onTap: () => Navigator.of(context).push(
                      androidCardRoute<void>(
                        const AndroidStoreCheckoutPage(),
                      ),
                    ),
                  ),
                      ],
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      );

  StoreProduct _productOf(CartEntry e, List<StoreProduct> catalog) {
    for (final p in catalog) {
      if (p.name == e.name &&
          (p.isDlc == e.isDlc || p.id == e.activityId)) {
        return p;
      }
    }
    return StoreProduct(
      id: e.activityId,
      name: e.name,
      englishName: '',
      price: e.price,
      tags: const <String>[],
      releaseDate: '',
      discountPercent: e.discountPercent > 0 ? e.discountPercent : null,
      developer: '',
      publisher: '',
      mapCodes: const <String>[],
      isDlc: e.isDlc,
    );
  }
}

/// 三级页：优惠码卡片 / 结算卡片 / 立即支付按钮（与前往支付同款样式）。
class AndroidStoreCheckoutPage extends StatefulWidget {
  const AndroidStoreCheckoutPage({super.key});

  @override
  State<AndroidStoreCheckoutPage> createState() =>
      _AndroidStoreCheckoutPageState();
}

class _AndroidStoreCheckoutPageState extends State<AndroidStoreCheckoutPage> {
  final TextEditingController _coupon = TextEditingController();
  int? _discountPercent;
  bool _busy = false;

  @override
  void dispose() {
    _coupon.dispose();
    super.dispose();
  }

  Future<void> _lookup() async {
    final code = _coupon.text.trim();
    if (code.isEmpty) return;
    setState(() => _busy = true);
    final result = await CartStore.lookupCoupon(code);
    if (mounted) {
      setState(() {
        _discountPercent = result;
        _busy = false;
      });
    }
  }

  Future<void> _pay() async {
    setState(() => _busy = true);
    final result = await CartStore.checkout(coupon: _coupon.text);
    if (!mounted) return;
    setState(() => _busy = false);
    if (result != null && result['ok'] == true) {
      Navigator.of(context).pop();
      Navigator.of(context).pop();
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${result?['error'] ?? '支付失败'}',
            style: FgText.regular(fontSize: FgType.small),
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Palette.appBg,
        body: ValueListenableBuilder<List<CartEntry>>(
          valueListenable: CartStore.entries,
          builder: (context, entries, _) {
            final subtotal = entries.fold<int>(
                0, (sum, e) => sum + e.priceInStone);
            final payable = _discountPercent == null
                ? subtotal
                : (subtotal * (100 - _discountPercent!) / 100).round();
            return Column(
              children: [
                AndroidSubPageBar(title: '结算'),
                Expanded(
                  child: AndroidScrollFade(
                    builder: (controller) => ListView(
                      controller: controller,
                      padding: EdgeInsets.fromLTRB(kAndroidGap, kAndroidGap,
                          kAndroidGap, androidBottomReserve(context)),
                      children: [
                  _card([
                    Text(
                      '优惠码',
                      style: FgText.regular(
                          fontSize: FgType.small, color: Palette.text),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: SizedBox(
                            height: 40,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: Palette.appBg,
                                borderRadius:
                                    BorderRadius.circular(FgRadius.small),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 10),
                                child: Align(
                                  alignment: Alignment.centerLeft,
                                  child: SizedBox(
                                    width: double.infinity,
                                    child: TextField(
                                      controller: _coupon,
                                      cursorColor: Palette.accent,
                                      style: FgText.regular(
                                          fontSize: FgType.small,
                                          color: Palette.text),
                                      decoration: InputDecoration(
                                        isCollapsed: true,
                                        border: InputBorder.none,
                                        hintText: '输入优惠码',
                                        hintStyle: FgText.regular(
                                            fontSize: FgType.small,
                                            color: Palette.muted),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: kAndroidGap),
                        GestureDetector(
                          onTap: _busy ? null : _lookup,
                          child: Container(
                            height: 40,
                            padding: const EdgeInsets.symmetric(horizontal: 14),
                            decoration: BoxDecoration(
                              color: Palette.accentSoft,
                              borderRadius:
                                  BorderRadius.circular(FgRadius.small),
                            ),
                            child: Center(
                              child: Text(
                                '查询',
                                style: FgText.regular(
                                    fontSize: FgType.small,
                                    color: Palette.accent),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (_discountPercent != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        '优惠 $_discountPercent%',
                        style: FgText.regular(
                            fontSize: FgType.tiny, color: Palette.accent),
                      ),
                    ],
                  ]),
                  const SizedBox(height: kAndroidGap),
                  _card([
                    _row('商品数量', '${entries.length}'),
                    const SizedBox(height: 8),
                    _row('商品合计', '$subtotal 猪石'),
                    if (_discountPercent != null) ...[
                      const SizedBox(height: 8),
                      _row('优惠折扣', '-${_discountPercent}%'),
                    ],
                    const SizedBox(height: 8),
                    _row('应付', '$payable 猪石', highlight: true),
                  ]),
                  const SizedBox(height: kAndroidGap),
                  AndroidPayButton(
                    label: '立即支付',
                    enabled: entries.isNotEmpty && !_busy,
                    onTap: _pay,
                  ),
                      ],
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      );

  Widget _card(List<Widget> children) => Container(
        width: double.infinity,
        padding: const EdgeInsets.all(kAndroidGap),
        decoration: BoxDecoration(
          color: Palette.chatWhiteGlass,
          borderRadius: BorderRadius.circular(StoreCardRadius.value),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      );

  Widget _row(String label, String value, {bool highlight = false}) => Row(
        children: [
          Text(
            label,
            style: FgText.regular(
                fontSize: FgType.small,
                color: highlight ? Palette.accent : Palette.muted),
          ),
          const Spacer(),
          Text(
            value,
            style: FgText.regular(
                fontSize: FgType.small,
                color: highlight ? Palette.accent : Palette.text),
          ),
        ],
      );
}
