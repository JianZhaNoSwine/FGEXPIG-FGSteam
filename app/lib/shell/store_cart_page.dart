import 'dart:async';

import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../account/cart_store.dart';
import '../activities/activity_cache.dart';
import '../activities/activity_catalog.dart';
import '../activities/store_carousel_store.dart';
import '../currency/currency.dart';
import '../currency/currency_store.dart';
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
import 'glass_button.dart'
    show FgPinkCapsuleFeedback, kPinkCapsuleHover, kSurfaceGlassSettings;
import 'store_carousel.dart'
    show StoreArtKeys, StoreCardRadius, StoreDetailOpened, StoreDetailOrigin;
import 'store_product_grid.dart' show StorePriceTag;

/// 按活动 id 取真正的中文活动名，供卡片拼《活动名》名称。
/// 注意：searchProducts 混入了 DLC 条目，其 name 是 DLC 名而非活动名，必须排除；
/// 本体商品列表 products 全部是活动，优先取用。
String _activityName(
  String id,
  List<StoreProduct> products,
  List<StoreProduct> searchProducts,
) {
  for (final product in products) {
    if (product.id == id && product.name.isNotEmpty) return product.name;
  }
  for (final product in searchProducts) {
    if (product.id == id && !product.isDlc && product.name.isNotEmpty) {
      return product.name;
    }
  }
  return '';
}

/// 按活动 id 从商店商品列表里取发行日期，和商店卡片保持同一口径。
String _activityReleaseDate(
  String id,
  List<StoreProduct> products,
  List<StoreProduct> searchProducts,
) {
  for (final product in searchProducts) {
    if (product.id == id && product.releaseDate.isNotEmpty) {
      return product.releaseDate.replaceAll(RegExp(r'\s'), '');
    }
  }
  for (final product in products) {
    if (product.id == id && product.releaseDate.isNotEmpty) {
      return product.releaseDate.replaceAll(RegExp(r'\s'), '');
    }
  }
  return '';
}

/// 购物车页：与愿望单页同款两列布局——左侧商品网格自适应、1 格分割线、
/// 右列固定 7.5 格；只有左列滚动。右列自上而下是优惠码卡、结算卡，
/// 最底部是固定 1.5 格高的「立即支付」按钮。
class StoreCartPage extends StatefulWidget {
  const StoreCartPage({
    super.key,
    required this.viewportHeight,
    required this.onOpenDetail,
    this.restoreOffset,
    this.onOffsetChanged,
  });

  final double viewportHeight;
  final StoreDetailOpened onOpenDetail;

  /// 进商品详情会卸载本页并销毁 controller；由外层持有位置，重建时读回。
  final double? Function()? restoreOffset;
  final void Function(double)? onOffsetChanged;

  @override
  State<StoreCartPage> createState() => _StoreCartPageState();
}

class _StoreCartPageState extends State<StoreCartPage> {
  late final FgScrollController _resultScroll = FgScrollController(
    restoreOffsetProvider: widget.restoreOffset,
  );
  final TextEditingController _couponInput = TextEditingController();
  final FocusNode _couponFocus = FocusNode();

  /// 输入态 15 秒无操作自动退出输入并校验（无进度条可视化）。
  static const Duration _idleDelay = Duration(seconds: 15);
  Timer? _couponIdleTimer;

  int? _couponPercent;
  bool _paying = false;

  /// 支付按钮被按下时优惠码是否还在输入态：是则本次只退出输入态、不支付。
  bool _cancelPayForInput = false;

  void _rememberOffset() {
    if (_resultScroll.hasClients) {
      widget.onOffsetChanged?.call(_resultScroll.position.pixels);
    }
  }

  @override
  void initState() {
    super.initState();
    _couponFocus.addListener(_onCouponFocusChanged);
    _resultScroll.addListener(_rememberOffset);
  }

  @override
  void dispose() {
    _couponFocus.removeListener(_onCouponFocusChanged);
    _resultScroll.removeListener(_rememberOffset);
    widget.onOffsetChanged?.call(
      _resultScroll.hasClients ? _resultScroll.position.pixels : 0,
    );
    _couponIdleTimer?.cancel();
    _resultScroll.dispose();
    _couponInput.dispose();
    _couponFocus.dispose();
    super.dispose();
  }

  /// 进入输入态即启动倒计时；任何失焦路径（点空白、支付、超时）立刻停表清零。
  void _onCouponFocusChanged() {
    if (_couponFocus.hasFocus) {
      _startCountdown();
    } else {
      _stopCountdown();
    }
  }

  void _startCountdown() {
    _couponIdleTimer?.cancel();
    _couponIdleTimer = Timer(_idleDelay, () {
      if (mounted) _applyCoupon();
    });
  }

  void _stopCountdown() {
    _couponIdleTimer?.cancel();
    _couponIdleTimer = null;
  }

  /// 校验前先失焦：光标立即消失，倒计时也由 focus 监听立即停表。
  /// 空码同样退出输入态，只是无需请求服务端。
  Future<void> _applyCoupon() async {
    _couponFocus.unfocus();
    final code = _couponInput.text.trim();
    if (code.isEmpty) {
      if (_couponPercent != null) setState(() => _couponPercent = null);
      return;
    }
    final percent = await CartStore.lookupCoupon(code);
    if (!mounted) return;
    if (percent == null) {
      // 过期/无效/次数用完：清空输入框，避免下次结算把失效码带到服务端。
      setState(() {
        _couponPercent = null;
        _couponInput.clear();
      });
      AppToasts.showError('优惠码无效', '可能已过期或次数已用完');
      return;
    }
    setState(() => _couponPercent = percent);
    AppToasts.show('优惠码已应用', '结算时额外减免 $percent%');
  }

  /// 移除已应用的优惠码：清空输入与折扣，回到最初空框、可再次输入。
  void _clearCoupon() {
    _couponFocus.unfocus();
    setState(() {
      _couponPercent = null;
      _couponInput.clear();
    });
  }

  /// 支付按钮按下瞬间记录输入态；在输入态点击只收起键盘，不触发购买。
  void _onPayPointerDown() {
    _cancelPayForInput = _couponFocus.hasFocus;
    if (_cancelPayForInput) _couponFocus.unfocus();
  }

  void _onPayTap(int balance, int total) {
    if (_cancelPayForInput) {
      _couponFocus.unfocus();
      return;
    }
    _pay(balance, total);
  }

  Future<void> _pay(int balance, int total) async {
    if (_paying || total <= 0 || balance < total) return;
    final itemCount = CartStore.entries.value.length;
    setState(() => _paying = true);
    final result = await CartStore.checkout(
      coupon: _couponPercent == null ? '' : _couponInput.text.trim(),
    );
    if (!mounted) return;
    setState(() {
      _paying = false;
      if (result != null && result['ok'] == true) {
        _couponPercent = null;
        _couponInput.clear();
      }
    });
    if (result == null || result['ok'] != true) {
      AppToasts.showError('支付失败', '请检查你的网络连接');
      return;
    }
    AppToasts.show('支付成功', '你购买了$itemCount项商品');
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<List<CartEntry>>(
    valueListenable: CartStore.entries,
    builder: (context, entries, _) =>
        ValueListenableBuilder<Map<Currency, int>>(
          valueListenable: CurrencyStore.balances,
          builder: (context, balances, _) =>
              ValueListenableBuilder<List<StoreProduct>>(
                valueListenable: StoreCarouselStore.products,
                builder: (context, products, _) =>
                    ValueListenableBuilder<List<StoreProduct>>(
                      valueListenable: StoreCarouselStore.searchProducts,
                      builder: (context, searchProducts, _) {
                        final subtotal = entries.fold<int>(
                          0,
                          (sum, entry) => sum + entry.priceInStone,
                        );
                        // 折扣行右边展示商品总折扣：原价合计与折后小计的差额百分比。
                        final original = entries.fold<int>(
                          0,
                          (sum, entry) =>
                              sum + CartStore.priceInStone(entry.price),
                        );
                        final itemDiscountPercent = original > 0
                            ? ((original - subtotal) * 100 / original)
                                  .round()
                                  .clamp(0, 99)
                            : 0;
                        final coupon = _couponPercent ?? 0;
                        final total = (subtotal * (100 - coupon) / 100).round();
                        final balance = balances[Currency.stone] ?? 0;
                        return SizedBox(
                          height: widget.viewportHeight,
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Expanded(
                                child: entries.isEmpty
                                    ? _EmptyHint(height: widget.viewportHeight)
                                    : _ResultList(
                                        controller: _resultScroll,
                                        entries: entries,
                                        products: products,
                                        searchProducts: searchProducts,
                                        onOpenDetail: widget.onOpenDetail,
                                        height: widget.viewportHeight,
                                      ),
                              ),
                              const VerticalDivider(
                                width: FgGrid.cell,
                                thickness: 1,
                                color: Color(0x38FFFFFF),
                              ),
                              SizedBox(
                                width: FgGrid.cell * 7.5,
                                child: _CheckoutPanel(
                                  balance: balance,
                                  original: original,
                                  subtotal: subtotal,
                                  itemDiscountPercent: itemDiscountPercent,
                                  couponPercent: _couponPercent,
                                  total: total,
                                  couponController: _couponInput,
                                  couponFocus: _couponFocus,
                                  onCouponChanged: () {
                                    if (_couponPercent != null) {
                                      setState(() => _couponPercent = null);
                                    }
                                    // 每次输入都从 0 重新计时：停手 10 秒才退出。
                                    if (_couponFocus.hasFocus)
                                      _startCountdown();
                                  },
                                  onApplyCoupon: _applyCoupon,
                                  onClearCoupon: _clearCoupon,
                                  onPayPointerDown: _onPayPointerDown,
                                  paying: _paying,
                                  onPay: () => _onPayTap(balance, total),
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
              ),
        ),
  );
}

/// 购物车空态：水平 + 垂直完全居中。
class _EmptyHint extends StatelessWidget {
  const _EmptyHint({required this.height});

  final double height;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: height,
    child: Center(
      child: Text(
        '暂无购物车商品',
        maxLines: 1,
        marquee: false,
        textAlign: TextAlign.center,
        style: FgText.regular(fontSize: FgType.small, color: Palette.muted),
      ),
    ),
  );
}

/// 左列商品网格：与搜索页/愿望单页同为小窗 1 列、大窗 2 列，末行不补满。
class _ResultList extends StatelessWidget {
  const _ResultList({
    required this.controller,
    required this.entries,
    required this.products,
    required this.searchProducts,
    required this.onOpenDetail,
    required this.height,
  });

  final FgScrollController controller;
  final List<CartEntry> entries;
  final List<StoreProduct> products;
  final List<StoreProduct> searchProducts;
  final StoreDetailOpened onOpenDetail;
  final double height;

  static const double _twoColumnThreshold = FgGrid.cell * 18;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final columns = constraints.maxWidth >= _twoColumnThreshold ? 2 : 1;
      final gap = FgSpacing.gap;
      final cardWidth = (constraints.maxWidth - gap * (columns - 1)) / columns;
      return SizedBox(
        height: height,
        child: FgScrollFade(
          controller: controller,
          builder: (scrollController) => ClipRect(
            child: GridView.builder(
              controller: scrollController,
              physics: const FgScrollPhysics(),
              padding: const EdgeInsets.only(bottom: FgSpacing.gap),
              itemCount: entries.length,
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: columns,
                crossAxisSpacing: gap,
                mainAxisSpacing: gap,
                mainAxisExtent: FgGrid.cell * 3,
              ),
              itemBuilder: (context, index) => RepaintBoundary(
                child: SizedBox(
                  width: cardWidth,
                  height: FgGrid.cell * 3,
                  child: _CartCard(
                    entry: entries[index],
                    activityName: _activityName(
                      entries[index].activityId,
                      products,
                      searchProducts,
                    ),
                    releaseDate: _activityReleaseDate(
                      entries[index].activityId,
                      products,
                      searchProducts,
                    ),
                    onOpenDetail: onOpenDetail,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}

/// 购物车商品卡：标题统一为《活动名》名称（《》里只放真正的活动名），
/// 本体版本与 DLC 都带活动名前缀；价签用该 shop_item 自己的原价与折扣。
class _CartCard extends StatefulWidget {
  const _CartCard({
    required this.entry,
    required this.activityName,
    required this.releaseDate,
    required this.onOpenDetail,
  });

  final CartEntry entry;
  final String activityName;
  final String releaseDate;
  final StoreDetailOpened onOpenDetail;

  @override
  State<_CartCard> createState() => _CartCardState();
}

class _CartCardState extends State<_CartCard> {
  bool _hovered = false;
  bool _removeHovered = false;

  GlobalKey get _artKey => StoreArtKeys.grid('cart-${widget.entry.shopItemId}');

  StoreDetailOrigin _origin() {
    final render = _artKey.currentContext?.findRenderObject();
    final rect = (render is RenderBox && render.hasSize)
        ? globalBoxRect(render)
        : Rect.zero;
    return StoreDetailOrigin(
      rect: rect,
      image: ActivityCache.providerCached(
        ActivityCatalog.wallpaper(widget.entry.activityId),
      ),
      artKey: _artKey,
    );
  }

  @override
  Widget build(BuildContext context) {
    final entry = widget.entry;
    // FgText.spaced 绕过自定义 Text 的自动翻译，活动名必须手工 I18n.tr，
    // 否则购物车卡片的《》里会显示中文原文/内部代号，而不是当前语言译文。
    final activity = I18n.tr(widget.activityName);
    final title = FgText.spaced(
      widget.activityName.isEmpty ? entry.name : '《$activity》${entry.name}',
    );
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => widget.onOpenDetail(entry.activityId, _origin()),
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
                  key: _artKey,
                  width: FgGrid.cell * 3.5,
                  height: FgGrid.cell * 2,
                  child: Image(
                    image: ActivityCache.providerCached(
                      ActivityCatalog.wallpaper(entry.activityId),
                    ),
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                  ),
                ),
              ),
              const SizedBox(width: FgSpacing.gap),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // 第一行：标题左对齐，右上角是带下划线的次要色小字「移除」。
                    SizedBox(
                      height: FgGrid.cell * 0.55,
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: FgText.regular(
                                fontSize: FgType.small,
                                color: Palette.text,
                              ),
                            ),
                          ),
                          const SizedBox(width: FgSpacing.gap * 0.5),
                          MouseRegion(
                            cursor: SystemMouseCursors.click,
                            onEnter: (_) =>
                                setState(() => _removeHovered = true),
                            onExit: (_) =>
                                setState(() => _removeHovered = false),
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () => CartStore.toggle(entry.shopItemId),
                              child: Text(
                                '移除',
                                maxLines: 1,
                                marquee: false,
                                style:
                                    FgText.regular(
                                      fontSize: FgType.small,
                                      color: _removeHovered
                                          ? Palette.accent
                                          : Palette.muted,
                                    ).copyWith(
                                      decoration: TextDecoration.underline,
                                      decorationColor: _removeHovered
                                          ? Palette.accent
                                          : Palette.muted,
                                      decorationStyle:
                                          TextDecorationStyle.solid,
                                      decorationThickness: 1.5,
                                    ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    // 发行日期与商店卡片保持同一口径：'发行于：$date'，极小次要色。
                    if (widget.releaseDate.isNotEmpty)
                      SizedBox(
                        height: FgGrid.cell * 0.55,
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            '${I18n.tr('发行于')}：${widget.releaseDate}',
                            translate: false,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: FgText.regular(
                              fontSize: FgType.tiny,
                              color: Palette.muted,
                            ),
                          ),
                        ),
                      ),
                    const Spacer(),
                    Align(
                      alignment: Alignment.bottomRight,
                      child: StorePriceTag(
                        price: entry.price.isEmpty
                            ? '暂未上架'
                            : '¥ ${entry.price}',
                        discountPercent: entry.discountPercent,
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

/// 右列结算区：上方两张玻璃卡，底部固定 1.5 格高支付按钮。
class _CheckoutPanel extends StatelessWidget {
  const _CheckoutPanel({
    required this.balance,
    required this.original,
    required this.subtotal,
    required this.itemDiscountPercent,
    required this.couponPercent,
    required this.total,
    required this.couponController,
    required this.couponFocus,
    required this.onCouponChanged,
    required this.onApplyCoupon,
    required this.onClearCoupon,
    required this.onPayPointerDown,
    required this.paying,
    required this.onPay,
  });

  final int balance;
  final int original;
  final int subtotal;
  final int itemDiscountPercent;
  final int? couponPercent;
  final int total;
  final TextEditingController couponController;
  final FocusNode couponFocus;
  final VoidCallback onCouponChanged;
  final Future<void> Function() onApplyCoupon;
  final VoidCallback onClearCoupon;
  final VoidCallback onPayPointerDown;
  final bool paying;
  final VoidCallback onPay;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      // 优惠码卡固定 3 格高，钉在右列顶部。
      SizedBox(
        height: FgGrid.cell * 3,
        child: _CouponCard(
          controller: couponController,
          focusNode: couponFocus,
          applied: couponPercent != null,
          onChanged: onCouponChanged,
          onApply: onApplyCoupon,
          onClear: onClearCoupon,
        ),
      ),
      const Spacer(),
      // 结算卡底对齐，与支付按钮之间留 1 间距。
      _SettlementCard(
        balance: balance,
        original: original,
        subtotal: subtotal,
        itemDiscountPercent: itemDiscountPercent,
        couponPercent: couponPercent,
        total: total,
      ),
      const SizedBox(height: FgSpacing.gap),
      SizedBox(
        height: FgGrid.cell * 1.5,
        child: _PayButton(
          enabled: total > 0 && balance >= total && !paying,
          label: paying ? '支付中...' : '立即支付',
          onPointerDown: onPayPointerDown,
          onTap: onPay,
        ),
      ),
    ],
  );
}

/// 优惠码卡固定 3 格高：上下各 1 间距内边距，剩下 2 格正好两行——
/// 第一行标题、第二行圆角矩形输入框。回车或点输入框外空白处应用优惠；
/// 点击支付按钮属于输入框的同一 TapRegion，不会触发应用，由支付按钮单独处理输入态。
class _CouponCard extends StatelessWidget {
  const _CouponCard({
    required this.controller,
    required this.focusNode,
    required this.applied,
    required this.onChanged,
    required this.onApply,
    required this.onClear,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final bool applied;
  final VoidCallback onChanged;
  final Future<void> Function() onApply;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) => _glass(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: FgGrid.cell,
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(
              '优惠码',
              maxLines: 1,
              marquee: false,
              style: FgText.regular(
                fontSize: FgType.small,
                color: Palette.text,
              ),
            ),
          ),
        ),
        SizedBox(
          height: FgGrid.cell,
          child: Container(
            decoration: BoxDecoration(
              color: Palette.chatWhiteGlass,
              borderRadius: BorderRadius.circular(FgGrid.cell / 2),
            ),
            child: Stack(
              children: [
                Positioned.fill(
                  child: Padding(
                    padding: EdgeInsets.only(
                      left: FgSpacing.gap,
                      right: applied ? FgGrid.cell : FgSpacing.gap,
                    ),
                    child: TextField(
                      controller: controller,
                      focusNode: focusNode,
                      enabled: !applied,
                      onChanged: (_) => onChanged(),
                      onSubmitted: (_) => onApply(),
                      // 已应用态锁死：点 X 或别处都不再触发重复校验。
                      onTapOutside: applied ? null : (_) => onApply(),
                      maxLines: 1,
                      textAlignVertical: TextAlignVertical.center,
                      style: FgText.regular(
                        fontSize: FgType.small,
                        color: Palette.text,
                      ),
                      decoration: InputDecoration(
                        hintText: I18n.tr('输入优惠码'),
                        hintStyle: FgText.regular(
                          fontSize: FgType.small,
                          color: Palette.muted,
                        ),
                        border: InputBorder.none,
                        isDense: true,
                        contentPadding: EdgeInsets.zero,
                      ),
                    ),
                  ),
                ),
                // 校验成功：输入框保持原色，右侧白色 X 可移除回到空框。
                if (applied)
                  Positioned(
                    right: 0,
                    top: 0,
                    bottom: 0,
                    width: FgGrid.cell,
                    child: MouseRegion(
                      cursor: SystemMouseCursors.click,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: onClear,
                        child: const Center(
                          child: Icon(
                            Icons.close,
                            size: FgType.small,
                            color: Colors.white,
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
  );
}

/// 结算卡：每行文字 1 格高，带分割线的间距占 1 间距，数值一律不带单位。
class _SettlementCard extends StatelessWidget {
  const _SettlementCard({
    required this.balance,
    required this.original,
    required this.subtotal,
    required this.itemDiscountPercent,
    required this.couponPercent,
    required this.total,
  });

  final int balance;
  final int original;
  final int subtotal;
  final int itemDiscountPercent;
  final int? couponPercent;
  final int total;

  static Widget get _separator => SizedBox(
    height: FgSpacing.gap,
    child: Center(child: Container(height: 1, color: const Color(0x38FFFFFF))),
  );

  @override
  Widget build(BuildContext context) {
    final discount = FgText.spaced(
      '-$itemDiscountPercent%'
      '${couponPercent == null ? '' : ' -$couponPercent%'}',
    );
    return _glass(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _row('猪石持有', formatAmount(balance)),
          _separator,
          _row('原价', formatAmount(original)),
          _row('折扣', discount),
          _row('现价', formatAmount(total)),
          _separator,
          _row('结算后预计', formatAmount(balance - total)),
        ],
      ),
    );
  }

  Widget _row(String label, String value) => SizedBox(
    height: FgGrid.cell,
    child: Row(
      children: [
        Text(
          label,
          maxLines: 1,
          marquee: false,
          style: FgText.regular(fontSize: FgType.small, color: Palette.muted),
        ),
        const Spacer(),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerRight,
          child: Text(
            I18n.tr(value),
            translate: false,
            maxLines: 1,
            marquee: false,
            style: FgText.regular(fontSize: FgType.small, color: Palette.text),
          ),
        ),
      ],
    ),
  );
}

/// 立即支付：与库存页「开始游戏」同款粉色圆角胶囊，中字号文字。
/// 与输入框同组 TapRegion：输入态点它不会触发输入框的"点空白应用"，
/// 由按下时记录的输入态决定本次是退出输入还是支付。
class _PayButton extends StatelessWidget {
  const _PayButton({
    required this.enabled,
    required this.label,
    required this.onPointerDown,
    required this.onTap,
  });

  final bool enabled;
  final String label;
  final VoidCallback onPointerDown;
  final VoidCallback onTap;

  static const double _radius = 24;

  @override
  Widget build(BuildContext context) => TapRegion(
    groupId: EditableText,
    child: Listener(
      onPointerDown: (_) => onPointerDown(),
      child: FgPinkCapsuleFeedback(
        enabled: enabled,
        onPressed: onTap,
        builder: (hovered, _) => AdaptiveGlass(
          shape: const LiquidRoundedSuperellipse(borderRadius: _radius),
          settings: kSurfaceGlassSettings,
          quality: GlassQuality.minimal,
          child: Container(
            alignment: Alignment.center,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(_radius),
              color: !enabled
                  ? const Color(0x59595959)
                  : (hovered ? kPinkCapsuleHover : Palette.accent),
            ),
            child: Text(
              label,
              maxLines: 1,
              marquee: false,
              style: FgText.regular(
                fontSize: FgType.medium,
                color: !enabled ? const Color(0xCCFFFFFF) : Colors.white,
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// 优惠码卡与结算卡：与左列游戏卡片完全一致的底色/圆角。
Widget _glass({required Widget child}) => Container(
  decoration: BoxDecoration(
    color: Palette.chatWhiteGlass,
    borderRadius: BorderRadius.circular(StoreCardRadius.value),
  ),
  child: Padding(padding: const EdgeInsets.all(FgSpacing.gap), child: child),
);
