import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../activities/map_store.dart';
import '../activities/store_carousel_store.dart';
import '../i18n/i18n.dart';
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

/// 商店搜索页：左宽右窄两列（与好友最大化的左右宽度正好相反）。
/// 左列按输入与右侧筛选条件展示活动卡片（一行一个，与首页网格同款），
/// 右列是旧客户端那套筛选卡片；空输入且未筛选时左列居中显示提示。
class StoreSearch extends StatefulWidget {
  /// PC 与 Android 共用的搜索匹配口径：先筛选，再按中文名/译名/id/标签/地图代码检索。
  static bool matches(
    StoreProduct product,
    String query,
    StoreSearchFilter filter,
  ) {
    if (!filter.matches(product)) return false;
    if (query.isEmpty) return true;
    if (product.name.toLowerCase().contains(query)) return true;
    if (product.englishName.toLowerCase().contains(query)) return true;
    if (product.id.toLowerCase().contains(query)) return true;
    if (product.tags.any((tag) => tag.toLowerCase().contains(query))) {
      return true;
    }
    if (product.mapCodes.any((code) => code.toLowerCase().contains(query))) {
      return true;
    }
    return false;
  }

  const StoreSearch({
    super.key,
    required this.query,
    required this.session,
    required this.onOpenDetail,
  });

  /// 与顶栏搜索框共用同一个控制器，输入即时生效。
  final TextEditingController query;

  /// 搜索/筛选状态由商店卡片持有，进出详情页不被销毁。
  final StoreSearchSession session;
  final StoreDetailOpened onOpenDetail;

  @override
  State<StoreSearch> createState() => _StoreSearchState();
}

class _StoreSearchState extends State<StoreSearch> {
  // 两列滚动进度由父级会话保存：进入详情时本 Widget 会被卸载，返回后
  // 新 position 用 restoreOffsetProvider 静默恢复到原位置，不回到最顶上。
  late final FgScrollController _resultScroll = FgScrollController(
    restoreOffsetProvider: () => widget.session.resultOffset,
  );
  late final FgScrollController _filterScroll = FgScrollController(
    restoreOffsetProvider: () => widget.session.filterOffset,
  );

  @override
  void initState() {
    super.initState();
    _resultScroll.addListener(_rememberResultOffset);
    _filterScroll.addListener(_rememberFilterOffset);
    // 账号库中数据是异步拉取的：加载完成后要按真实拥有状态重算筛选结果。
    MapStore.revision.addListener(_onOwnershipChanged);
  }

  void _onOwnershipChanged() {
    if (mounted) setState(() {});
  }

  void _rememberResultOffset() {
    if (_resultScroll.hasClients) {
      widget.session.resultOffset = _resultScroll.position.pixels;
    }
  }

  void _rememberFilterOffset() {
    if (_filterScroll.hasClients) {
      widget.session.filterOffset = _filterScroll.position.pixels;
    }
  }

  @override
  void dispose() {
    _resultScroll.removeListener(_rememberResultOffset);
    _filterScroll.removeListener(_rememberFilterOffset);
    MapStore.revision.removeListener(_onOwnershipChanged);
    _resultScroll.dispose();
    _filterScroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      ValueListenableBuilder<TextEditingValue>(
        valueListenable: widget.query,
        builder: (context, value, _) {
          final query = value.text.trim().toLowerCase();
          return ValueListenableBuilder<List<StoreProduct>>(
            valueListenable: StoreCarouselStore.searchProducts,
            builder: (context, products, _) {
              return Padding(
                // 只留顶部间距，使筛选列视觉上距卡片顶部为 1 间距。
                padding: const EdgeInsets.only(top: FgSpacing.gap),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // ① 结果列：自适应剩余宽度。左右 1 间距由外层 StoreCard
                    // 的 Padding(all: gap) 提供，这里不再重复加水平间距。
                    Expanded(
                      child: ValueListenableBuilder<int>(
                        valueListenable: widget.session.revision,
                        builder: (context, _, _) {
                          final shown = products
                              .where((p) => StoreSearch.matches(p, query, widget.session.filter))
                              .toList();
                          final hint =
                              query.isEmpty && !widget.session.filter.hasAny;
                          return hint
                              ? _HintText()
                              : _ResultList(
                                  controller: _resultScroll,
                                  products: shown,
                                  onOpenDetail: widget.onOpenDetail,
                                );
                        },
                      ),
                    ),
                    // ② 1 格宽的间距带，分割线居中（VerticalDivider 自身宽即带宽）。
                    const VerticalDivider(
                      width: FgGrid.cell,
                      thickness: 1,
                      color: Color(0x38FFFFFF),
                    ),
                    // ③ 筛选列：7.5 格宽，同样不重复加水平间距。
                    SizedBox(
                      width: FgGrid.cell * 7.5,
                      child: FgScrollFade(
                        controller: _filterScroll,
                        builder: (controller) => ClipRect(
                          child: SingleChildScrollView(
                            controller: controller,
                            physics: const FgScrollPhysics(),
                            child: _FilterPanel(
                              products: products,
                              filter: widget.session.filter,
                              onChanged: () => setState(() {}),
                              onFilterChanged: widget.session.notifyChanged,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          );
        },
      );
}

/// 空输入提示：左列正中间，最多两行，居中对齐。
class _HintText extends StatelessWidget {
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => Center(
      child: SizedBox(
        width: constraints.maxWidth * 0.8,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                '通过中文名、译名、地图代码进行检索...',
                maxLines: 1,
                marquee: false,
                textAlign: TextAlign.center,
                style: FgText.regular(
                  fontSize: FgType.small,
                  color: Palette.muted,
                ),
              ),
            ),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                '或者从右侧筛选...',
                maxLines: 1,
                marquee: false,
                textAlign: TextAlign.center,
                style: FgText.regular(
                  fontSize: FgType.small,
                  color: Palette.muted,
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// 搜索结果：一格一卡，卡片样式与首页网格完全相同。
/// 小窗 1 列、大窗 2 列（结果列宽约 13.5 / 22.5 格），中间 1 间距。
class _ResultList extends StatelessWidget {
  const _ResultList({
    required this.controller,
    required this.products,
    required this.onOpenDetail,
  });

  /// 结果列宽小窗约 13.5 格、大窗约 22.5 格，取 18 格作切换阈值。
  static const double _twoColumnThreshold = FgGrid.cell * 18;

  final FgScrollController controller;
  final List<StoreProduct> products;
  final StoreDetailOpened onOpenDetail;

  @override
  Widget build(BuildContext context) {
    if (products.isEmpty) {
      // 居中单行 Text 默认走 marquee（x=0 忽略 textAlign），
      // 必须关闭 marquee 并给定宽度 + textAlign.center 才真正水平居中。
      return LayoutBuilder(
        builder: (context, constraints) => Center(
          child: SizedBox(
            width: constraints.maxWidth,
            child: Text(
              '没有找到相关内容',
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
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.maxWidth >= _twoColumnThreshold ? 2 : 1;
        final gap = FgSpacing.gap;
        // 列宽按满行固定算，最后一行缺项也不把余下卡片拉宽。
        final cardWidth =
            (constraints.maxWidth - gap * (columns - 1)) / columns;
        return FgScrollFade(
          controller: controller,
          builder: (scrollController) => ClipRect(
            // 惰性构建：筛选变化时只重建可见卡片，避免大量玻璃卡片造成卡顿。
            child: GridView.builder(
              controller: scrollController,
              physics: const FgScrollPhysics(),
              // 左列最后一张结果卡片下方也保留 1 间距，与右列筛选卡一致。
              padding: const EdgeInsets.only(bottom: FgSpacing.gap),
              itemCount: products.length,
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: columns,
                crossAxisSpacing: gap,
                mainAxisSpacing: gap,
                mainAxisExtent: FgGrid.cell * 3,
              ),
              itemBuilder: (context, index) => RepaintBoundary(
                child: SizedBox(
                  width: cardWidth,
                  child: StoreProductCard(
                    product: products[index],
                    onOpenDetail: onOpenDetail,
                    showOwned: true,
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// 旧客户端的筛选条件集合。游戏与 DLC 分开勾选；两者都不勾选等于不限类型。
class StoreSearchFilter {
  /// 全部默认不勾选 = 不施加任何筛选；价格 0 表示「任意价格」。
  double priceMax = 0;
  bool games = false;
  bool dlcs = false;
  bool hideOwned = false;
  bool libraryOnly = false;
  final Set<String> tags = <String>{};
  final Set<String> years = <String>{};
  final Set<String> developers = <String>{};
  final Set<String> publishers = <String>{};

  /// 退出搜索页时恢复默认（全不选 = 不施加任何筛选）。
  void reset() {
    priceMax = 0;
    games = false;
    dlcs = false;
    hideOwned = false;
    libraryOnly = false;
    tags.clear();
    years.clear();
    developers.clear();
    publishers.clear();
  }

  bool get hasAny =>
      priceMax > 0 ||
      games ||
      dlcs ||
      hideOwned ||
      libraryOnly ||
      tags.isNotEmpty ||
      years.isNotEmpty ||
      developers.isNotEmpty ||
      publishers.isNotEmpty;

  bool matches(StoreProduct product) {
    // 两项都不勾 = 不限类型；只勾游戏则排除 DLC，只勾 DLC 则排除游戏。
    if (games || dlcs) {
      if (!games && !product.isDlc) return false;
      if (!dlcs && product.isDlc) return false;
    }
    if (priceMax > 0) {
      if (product.price.contains('暂未上架')) return false;
      final value =
          double.tryParse(product.price.replaceAll(RegExp(r'[^0-9.]'), '')) ??
          0;
      if (value > priceMax) return false;
    }
    if (tags.isNotEmpty && !product.tags.any(tags.contains)) return false;
    if (years.isNotEmpty &&
        !years.contains(_releaseYear(product.releaseDate))) {
      return false;
    }
    if (developers.isNotEmpty && !developers.contains(product.developer)) {
      return false;
    }
    if (publishers.isNotEmpty && !publishers.contains(product.publisher)) {
      return false;
    }
    // 没有账号拥有数据（未登录/拉取失败）时两个偏好项都不改变结果；
    // 游戏按活动 id 判定，DLC 必须按账号实际拥有的版本/内容判定。
    if (MapStore.ownershipAvailable) {
      final owned = product.isDlc
          ? MapStore.ownsDlc(product.id, product.name, product.dlcContents)
          : MapStore.ownedActivityIds.contains(product.id);
      if (hideOwned && owned) return false;
      if (libraryOnly && !owned) return false;
    }
    return true;
  }
}

/// 搜索页会话状态。由 [StoreCard] 持有而非 [StoreSearch] 的 State：
/// 从搜索页进入商品详情时搜索页会被卸载，会话仍在，筛选条件与两列滚动位置
/// 都能原样保留；只有真正退出搜索页时才 [reset]。
class StoreSearchSession {
  final StoreSearchFilter filter = StoreSearchFilter();

  /// 结果列与筛选列各自的滚动进度，重建时由 restoreOffsetProvider 静默恢复。
  double resultOffset = 0;
  double filterOffset = 0;

  /// 勾选/滑块变化通知。
  final ValueNotifier<int> revision = ValueNotifier<int>(0);

  void notifyChanged() => revision.value++;

  void reset() {
    filter.reset();
    resultOffset = 0;
    filterOffset = 0;
    revision.value++;
  }
}

/// 取日期里连续四位数字（兼容「2026 年 5 月 29 日」与「2026-05-29」）。
String _releaseYear(String text) {
  var start = -1;
  var count = 0;
  for (var i = 0; i < text.length; i++) {
    final code = text.codeUnitAt(i);
    if (code >= 0x30 && code <= 0x39) {
      if (start < 0) start = i;
      count++;
      if (count == 4) return text.substring(start, i + 1);
    } else {
      start = -1;
      count = 0;
    }
  }
  return '';
}

List<MapEntry<String, int>> _counts(
  Iterable<String> values, {
  bool keyDescending = false,
}) {
  final counts = <String, int>{};
  for (final value in values) {
    if (value.trim().isEmpty) continue;
    counts[value] = (counts[value] ?? 0) + 1;
  }
  final entries = counts.entries.toList()
    ..sort((a, b) {
      final byCount = b.value.compareTo(a.value);
      if (byCount != 0) return byCount;
      return keyDescending ? b.key.compareTo(a.key) : a.key.compareTo(b.key);
    });
  return entries;
}

/// 筛选项「名称 + 数量」：字母语言用半角括号，中文沿用全角括号。
String _filterLabel(String key, int count) {
  final name = I18n.tr(key);
  return I18n.locale.value == 'zh-hans' ? '$name（$count）' : '$name ($count)';
}

/// 右列筛选卡片集合：标题 + 内容（各占 1 格，无分割线），沿用旧客户端的 7 组。
class _FilterPanel extends StatelessWidget {
  const _FilterPanel({
    required this.products,
    required this.filter,
    required this.onChanged,
    required this.onFilterChanged,
  });

  final List<StoreProduct> products;
  final StoreSearchFilter filter;
  final VoidCallback onChanged;

  /// 滑块拖动专用：只刷新结果列，不重建整列玻璃复选框。
  final VoidCallback onFilterChanged;

  @override
  Widget build(BuildContext context) {
    final tagCounts = _counts(products.expand((p) => p.tags));
    final yearCounts = _counts(
      products.map((p) => _releaseYear(p.releaseDate)),
      keyDescending: true,
    );
    final developerCounts = _counts(products.map((p) => p.developer));
    final publisherCounts = _counts(products.map((p) => p.publisher));
    // 卡片之间统一 1 间距；最后一张卡片不再追加额外间距。
    final cards = <Widget>[
      _card('显示已选择类型', [
        _CheckRow(
          label: I18n.tr('游戏'),
          checked: filter.games,
          onChanged: (value) {
            filter.games = value;
            onChanged();
          },
        ),
        _CheckRow(
          label: I18n.tr('DLC'),
          checked: filter.dlcs,
          onChanged: (value) {
            filter.dlcs = value;
            onChanged();
          },
        ),
      ]),
      _card('依价格缩小范围', [
        _inset(
          StorePriceSlider(
            maxPrice: filter.priceMax,
            onChanged: (value) {
              filter.priceMax = value;
              onFilterChanged();
            },
          ),
        ),
      ]),
      _card('依偏好缩小范围', [
        _CheckRow(
          label: I18n.tr('隐藏库中'),
          checked: filter.hideOwned,
          onChanged: (value) {
            filter.hideOwned = value;
            if (value) filter.libraryOnly = false;
            onChanged();
          },
        ),
        _CheckRow(
          label: I18n.tr('仅显示库中'),
          checked: filter.libraryOnly,
          onChanged: (value) {
            filter.libraryOnly = value;
            if (value) filter.hideOwned = false;
            onChanged();
          },
        ),
      ]),
      _card('依标签缩小范围', [
        for (final entry in tagCounts)
          _CheckRow(
            label: _filterLabel(entry.key, entry.value),
            checked: filter.tags.contains(entry.key),
            onChanged: (value) {
              if (value) {
                filter.tags.add(entry.key);
              } else {
                filter.tags.remove(entry.key);
              }
              onChanged();
            },
          ),
      ]),
      _card('依发行年份缩小范围', [
        for (final entry in yearCounts)
          _CheckRow(
            label: _filterLabel(entry.key, entry.value),
            checked: filter.years.contains(entry.key),
            onChanged: (value) {
              if (value) {
                filter.years.add(entry.key);
              } else {
                filter.years.remove(entry.key);
              }
              onChanged();
            },
          ),
      ]),
      _card('依开发商缩小范围', [
        for (final entry in developerCounts)
          _CheckRow(
            label: _filterLabel(entry.key, entry.value),
            checked: filter.developers.contains(entry.key),
            onChanged: (value) {
              if (value) {
                filter.developers.add(entry.key);
              } else {
                filter.developers.remove(entry.key);
              }
              onChanged();
            },
          ),
      ]),
      _card('依发行商缩小范围', [
        for (final entry in publisherCounts)
          _CheckRow(
            label: _filterLabel(entry.key, entry.value),
            checked: filter.publishers.contains(entry.key),
            onChanged: (value) {
              if (value) {
                filter.publishers.add(entry.key);
              } else {
                filter.publishers.remove(entry.key);
              }
              onChanged();
            },
          ),
      ]),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 每张卡片后都保留 1 间距，最后一张后面也不能少。
        for (final card in cards) ...[
          card,
          const SizedBox(height: FgSpacing.gap),
        ],
      ],
    );
  }

  /// 规格化卡片：标题占 1 格，内容每行也占 1 格，无分割线。
  Widget _card(String title, List<Widget> children) => Container(
    decoration: BoxDecoration(
      color: Palette.chatWhiteGlass,
      // 移植卡片统一用本 app 的商店卡圆角，不再沿用旧客户端的 6px。
      borderRadius: BorderRadius.circular(StoreCardRadius.value),
    ),
    child: Padding(
      // 每张卡片上下各留 1 格内间距，内容与卡片边缘不再贴边。
      padding: const EdgeInsets.symmetric(vertical: FgSpacing.gap),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _inset(
            SizedBox(
              height: FgGrid.cell,
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  title,
                  maxLines: 1,
                  style: FgText.regular(
                    fontSize: FgType.small,
                    color: Palette.text,
                  ),
                ),
              ),
            ),
          ),
          ...children,
        ],
      ),
    ),
  );

  /// 标题与滑块等非整行内容的内边距；勾选行不加，hover 才能铺满整行。
  Widget _inset(Widget child) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: FgSpacing.gap),
    child: child,
  );
}

/// 一行可勾选筛选项：hover 高亮铺满整行，文字保持主要/次要色。
class _CheckRow extends StatefulWidget {
  const _CheckRow({
    required this.label,
    required this.checked,
    required this.onChanged,
  });

  final String label;
  final bool checked;
  final ValueChanged<bool> onChanged;

  @override
  State<_CheckRow> createState() => _CheckRowState();
}

class _CheckRowState extends State<_CheckRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) => MouseRegion(
    cursor: SystemMouseCursors.click,
    onEnter: (_) => setState(() => _hover = true),
    onExit: (_) => setState(() => _hover = false),
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => widget.onChanged(!widget.checked),
      child: AnimatedContainer(
        duration: FgMotion.of(160),
        color: _hover ? const Color(0x14FFFFFF) : Colors.transparent,
        height: FgGrid.cell,
        // hover 底色铺满整张卡片的宽度，内容才留左右内边距。
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: FgSpacing.gap),
          child: Row(
            children: [
              // 复选框方框：液态玻璃，选中粉色、未选中淡白，勾保持白色。
              SizedBox(
                width: FgType.small,
                height: FgType.small,
                child: AdaptiveGlass(
                  quality: GlassQuality.minimal,
                  useOwnLayer: true,
                  settings: widget.checked
                      ? kPinkGlassSettings
                      : kWhiteGlassSettings,
                  shape: const LiquidRoundedSuperellipse(borderRadius: 3),
                  child: widget.checked
                      ? const Center(
                          child: Icon(
                            Icons.check,
                            size: 11,
                            color: Colors.white,
                          ),
                        )
                      : const SizedBox.expand(),
                ),
              ),
              const SizedBox(width: FgSpacing.gap * 0.5),
              Expanded(
                child: Text(
                  widget.label,
                  translate: false,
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

/// 旧客户端价格滑块：最左 ¥0.5 起、每档 0.5 到 ¥9.0 共 18 档；只有最右是「任意价格」。
/// 直接用液态玻璃组件库的 [GlassSlider]，不自绘轨道与把手。滑块用 minimal
/// 质量并关闭发光，避开按压时加载 3D 棱镜着色器；同时不启用库内 divisions，
/// 绕开每档 haptic 在 Windows 上的长按卡死。拖动期间完全不 setState、不重建
/// 滑块，只更新一行价格文字；松手才提交筛选结果。
class StorePriceSlider extends StatefulWidget {
  const StorePriceSlider({
    required this.maxPrice,
    required this.onChanged,
    this.horizontal = false,
  });

  final double maxPrice;
  final ValueChanged<double> onChanged;

  /// Android 搜索筛选行：滑动条与价格文本水平并排占满剩余宽度。
  final bool horizontal;

  @override
  State<StorePriceSlider> createState() => _PriceSliderState();
}

class _PriceSliderState extends State<StorePriceSlider> {
  /// 价格档 ¥0.5 ~ ¥9.0，每 0.5 一档共 18 档；第 19 个位置是「任意价格」。
  static const int priceCount = 18;
  static const int anyIndex = priceCount;
  static const double stepValue = 0.5;

  /// 已提交的价格；拖动期间一律不 setState。
  late double _value;
  double? _pending;

  /// 档位文字单独通知，拖动时只重建一行 Text，绝不重建液态玻璃把手。
  late final ValueNotifier<double> _label;

  @override
  void initState() {
    super.initState();
    _value = widget.maxPrice;
    _label = ValueNotifier<double>(widget.maxPrice);
  }

  @override
  void dispose() {
    _label.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant StorePriceSlider oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.maxPrice != oldWidget.maxPrice) {
      _value = widget.maxPrice;
      _label.value = widget.maxPrice;
    }
  }

  int _indexFor(double price) {
    if (price <= 0) return anyIndex;
    return ((price / stepValue).round() - 1).clamp(0, anyIndex);
  }

  int get _index => _indexFor(_value);

  void _commit(double price) {
    if (price == _value) return;
    setState(() {
      _value = price;
      _label.value = price;
    });
    // 松手才通知结果列，拖动期间不重建任何商品卡片。
    widget.onChanged(price);
  }

  Widget _slider() => SizedBox(
        height: FgGrid.cell,
        child: GlassSlider(
          value: _index.toDouble(),
          min: 0,
          max: anyIndex.toDouble(),
          // 不用库内 divisions：其每档 HapticFeedback.selectionClick() 在
          // Windows 上长按会卡死。这里连续取值、自己按 0.5 档取整即可。
          quality: GlassQuality.minimal,
          interactionBehavior: GlassInteractionBehavior.none,
          activeColor: Palette.accent,
          inactiveColor: const Color(0x38FFFFFF),
          thumbColor: Colors.white,
          trackHeight: 4,
          // GlassSlider 自身高度 = thumbRadius * 2 + 16，取 8 正好 1 格。
          thumbRadius: (FgGrid.cell - 16) / 2,
          onChangeStart: (_) => _pending = _value,
          onChangeEnd: (_) {
            final price = _pending;
            _pending = null;
            if (price != null) _commit(price);
          },
          onChanged: (value) {
            final index = value.round();
            final price = index >= anyIndex ? 0.0 : (index + 1) * stepValue;
            _pending = price;
            if (_label.value != price) _label.value = price;
          },
        ),
      );

  Widget _labelText({Alignment alignment = Alignment.center}) =>
      ValueListenableBuilder<double>(
        valueListenable: _label,
        builder: (context, price, _) {
          final index = _indexFor(price);
          return FittedBox(
            alignment: alignment,
            fit: BoxFit.scaleDown,
            child: Text(
              index >= anyIndex
                  ? '任意价格'
                  : '¥ ${((index + 1) * stepValue).toStringAsFixed(1)} 以下',
              maxLines: 1,
              marquee: false,
              style: FgText.regular(
                fontSize: FgType.small,
                color: Palette.muted,
              ),
            ),
          );
        },
      );

  @override
  Widget build(BuildContext context) {
    if (widget.horizontal) {
      const longest = '¥ 9.0 以下';
      final painter = TextPainter(
        text: TextSpan(
          text: longest,
          style: FgText.regular(fontSize: FgType.small),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      return Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(child: _slider()),
          const SizedBox(width: FgSpacing.gap * 0.75),
          SizedBox(
            width: painter.width.ceilToDouble() + 4,
            height: FgGrid.cell,
            child: Align(
              alignment: Alignment.centerRight,
              child: _labelText(alignment: Alignment.centerRight),
            ),
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _slider(),
        SizedBox(
          height: FgGrid.cell,
          child: Center(child: _labelText()),
        ),
      ],
    );
  }
}
