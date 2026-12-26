import 'dart:async';

import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../account/cart_store.dart';
import '../activities/activity_cache.dart';
import '../activities/map_store.dart';
import '../activities/price_history_store.dart';
import '../activities/activity_catalog.dart';
import '../activities/award_store.dart';
import '../activities/store_carousel_store.dart';
import '../activities/store_detail_data.dart';
import '../i18n/i18n.dart';
import '../theme/fade_edge.dart';
import '../theme/fg_ui.dart';
import '../theme/grid.dart';
import '../theme/motion.dart';
import '../theme/palette.dart';
import '../theme/scroll_behavior.dart';
import '../theme/spacing.dart';
import '../theme/typography.dart';
import 'dynamic_card.dart' show bodyEmojiSpans;
import 'glass_button.dart' show kSurfaceGlassSettings;
import 'level_bar.dart' show friendPresenceDotSize;
import 'price_history_chart.dart' show PriceHistoryChart;
import 'store_carousel.dart' show StoreCardRadius;
import 'store_product_grid.dart' show StorePriceTag;

/// 旧客户端口径：名字含 demo（大小写不敏感）或「体验」的版本不参与对比，
/// 购买按钮强制禁用显示「已下架」。
bool _isDemoVersion(String name) {
  final lower = name.toLowerCase();
  return lower.contains('demo') || name.contains('体验');
}

/// 免费商品不展开历史价格折线图，始终 3 格高。
double _cardHeightFor(PurchaseItem item, double cardHeight) =>
    storeIsFreePrice(item.price) ? FgGrid.cell * 3 : cardHeight;

/// 信息卡标签：逐个走数据名译文，避免整串「恶作剧，解谜」查不到词条。
String _localizedTags(List<String> tags) {
  final separator = I18n.locale.value == 'zh-hans' ? '，' : ', ';
  return tags.map(I18n.tr).join(separator);
}

/// 对比表版本表头：中文语言直接显示汉字（标准/豪华/黄金…），
/// 非中文语言才按译文取拉丁字母前两位简写（Standard→St / Gold→Go / Supporter→Su）。
String _compareHeader(String versionName) {
  final base = versionName.replaceAll(RegExp(r'版$'), '');
  final locale = I18n.locale.value;
  final translated = I18n.tr(base);
  if (locale == 'zh-hans' || locale == 'zh-hant') return translated;
  final letters = translated.replaceAll(RegExp(r'[^A-Za-z]'), '');
  if (letters.length >= 2) return letters.substring(0, 2);
  const cjk = <String, String>{
    '标准': 'St',
    '传承': 'Le',
    '终极': 'Ul',
    '豪华': 'De',
    '黄金': 'Go',
    '支持者': 'Su',
    '体验': 'Tr',
    '尊享': 'Pr',
  };
  return cjk[base] ?? translated;
}

/// 价格为 0（含 "0.00"）视为免费：价签显示「免费」，按钮走入库/出库。
bool storeIsFreePrice(String price) {
  final text = price.trim();
  return text.isNotEmpty && num.tryParse(text) == 0;
}

/// 旧客户端游戏模式首页第 2 张评价卡口径：分数只认 0~100。
double? _reviewScore(String text) {
  final value = double.tryParse(text.trim());
  if (value == null || value < 0 || value > 100) return null;
  return value;
}

/// 四字评价短语（旧客户端 reviewScoreLabel）：95/90/80/70 四个分界。
String _reviewLabel(double? score) {
  if (score == null) return '暂无评分';
  if (score >= 95) return '普遍赞誉';
  if (score >= 90) return '总体好评';
  if (score >= 80) return '褒贬不一';
  if (score >= 70) return '总体差评';
  return '极度厌恶';
}

/// 三色档位（旧客户端 reviewScoreBand）：≥90 绿、≥80 黄、其余红。
Color _reviewBandColor(double? score) {
  if (score == null) return Palette.muted;
  if (score >= 90) return Palette.reviewPositive;
  if (score >= 80) return Palette.reviewMixed;
  return Palette.reviewNegative;
}

/// 信息卡「评价」行：所有本体评测分数的平均分（四舍五入）取短语。
double? _mainReviewAverage(List<ReviewItem> reviews) {
  var sum = 0.0;
  var count = 0;
  for (final item in reviews) {
    if (item.source.isNotEmpty && item.source != '本体') continue;
    final value = _reviewScore(item.score);
    if (value == null) continue;
    sum += value;
    count++;
  }
  if (count == 0) return null;
  return (sum / count).roundToDouble();
}

/// 同一评论人只保留一张卡：本体优先，否则取排序靠前的那条 DLC 评测。
/// 原列表已按「有文本优先 → 分数降序 → id 升序」排好，过滤后顺序不变。
List<ReviewItem> _oneReviewPerPerson(List<ReviewItem> reviews) {
  final chosen = <String, ReviewItem>{};
  for (final item in reviews) {
    final key = item.reviewer.trim().isEmpty ? '#${item.id}' : item.reviewer;
    final current = chosen[key];
    if (current == null) {
      chosen[key] = item;
      continue;
    }
    final isMain = item.source.isEmpty || item.source == '本体';
    final currentIsMain = current.source.isEmpty || current.source == '本体';
    if (isMain && !currentIsMain) chosen[key] = item;
  }
  final ids = chosen.values.map((item) => item.id).toSet();
  return reviews.where((item) => ids.contains(item.id)).toList();
}

/// 商品详情页内容：两列（左购买卡、右信息+宣传+测评），与搜索页两列口径一致。
///
/// 每列分两层：
/// - 玻璃层：只有卡片玻璃底，不套 ShaderMask，BackdropFilter 直接采样壁纸，
///   因此保留完整液态玻璃模糊；该层不接受指针。
/// - 内容层：只有文字/图片/按钮，套 FgScrollFade 的 ShaderMask 做滚动边缘虚化。
/// 两层各用一个滚动控制器，内容层滚动时镜像到玻璃层，保证上下同步。
class StoreDetailContent extends StatefulWidget {
  const StoreDetailContent({super.key, required this.activityId});

  final String activityId;

  @override
  State<StoreDetailContent> createState() => _StoreDetailContentState();
}

class _StoreDetailContentState extends State<StoreDetailContent>
    with TickerProviderStateMixin {
  late final FgScrollController _leftScroll = FgScrollController();
  late final FgScrollController _leftGlassScroll = FgScrollController();
  late final FgScrollController _rightScroll = FgScrollController();
  late final FgScrollController _rightGlassScroll = FgScrollController();

  /// 展开窗口内部全文滚动：与右列外层互不影响，收起后外层进度原样保留。
  late final FgScrollController _reviewScroll = FgScrollController();

  /// 右列视口键：展开前把收起态卡片的位置换算成视口内矩形，作为
  /// 「以卡片自身为中心上下展开」的动画起点 / 收起终点。
  final GlobalKey _rightViewportKey = GlobalKey();

  /// 当前展开的测评索引；null 表示右列保持常规多卡列表。
  final ValueNotifier<int?> _expandedReview = ValueNotifier<int?>(null);

  /// 左列商品卡高度（逻辑像素）：3 格 → 6 格（3 格购买内容 + 3 格折线图），
  /// 由 [_cardHeightCtrl] 驱动，内容层与玻璃层共用同一高度。
  final ValueNotifier<double> _cardHeight =
      ValueNotifier<double>(FgGrid.cell * 3);

  late final AnimationController _cardHeightCtrl = AnimationController(
    vsync: this,
    duration: FgMotion.of(280),
    lowerBound: 3,
    upperBound: 6,
    value: 3,
  )..addListener(() {
      _cardHeight.value = _cardHeightCtrl.value * FgGrid.cell;
      // 同一帧同步按解析高度写回滚动，避免 post-frame 测量回路造成抖动。
      final idx = _anchorIndex;
      if (idx != null && _leftScroll.hasClients) {
        final target = _anchorTopInContent(idx, _cardHeight.value) -
            _anchorViewportTop;
        final pos = _leftScroll.position;
        final clamped = target.clamp(0.0, pos.maxScrollExtent);
        if ((clamped - pos.pixels).abs() > 0.5) _leftScroll.jumpTo(clamped);
      }
    });

  /// 展开/收起期间锚定的「第一个完整可见卡片」索引及其视口上边界偏移。
  int? _anchorIndex;
  double _anchorViewportTop = 0;

  /// 展开卡顶部切换器当前选中的评测索引（默认就是被展开的那一条）。
  final ValueNotifier<int> _reviewTab = ValueNotifier<int>(0);

  /// 收起态卡片顶部距右列内容顶部的距离。展开时把右列滚动平滑推到
  /// 「卡片顶部对齐视口顶部」，卡片再原地长到整列高度；这样上方卡片被
  /// 滚出顶部、下方卡片被长高推出底部，收起时全部反向滑回。
  double _expandCardTopInContent = 0.0;

  /// 展开前的右列滚动进度，收起时平滑滚回这里。
  double _rightOffsetBeforeExpand = 0.0;

  /// 与卡片长高共用 280ms easeOutCubic 的右列滚动动画。每帧按当前
  /// maxScrollExtent 重新 clamp，内容长高过程中也能准确到达目标。
  AnimationController? _scrollAnim;
  double _scrollFrom = 0.0;
  double _scrollTo = 0.0;

  /// 每张测评卡的键：展开前用它量出卡片在视口中的矩形。
  final Map<int, GlobalKey> _reviewKeys = <int, GlobalKey>{};

  GlobalKey _reviewKey(int index) =>
      _reviewKeys.putIfAbsent(index, () => GlobalKey());

  @override
  void initState() {
    super.initState();
    final initCells = PriceHistoryStore.expanded.value ? 6.0 : 3.0;
    _cardHeightCtrl.value = initCells;
    _cardHeight.value = initCells * FgGrid.cell;
    _cardHeightCtrl.addStatusListener((status) {
      if (status == AnimationStatus.completed ||
          status == AnimationStatus.dismissed) {
        _anchorIndex = null;
      }
    });
    PriceHistoryStore.expanded.addListener(_onPriceHistoryToggle);
    _leftScroll.addListener(_onLeftScroll);
    _rightScroll.addListener(_onRightScroll);
    StoreDetailData.load(widget.activityId).then((_) {
      if (mounted) setState(() {});
    });
    AwardStore.load(widget.activityId).then((_) {
      if (mounted) setState(() {});
    });
    unawaited(PriceHistoryStore.load());
    unawaited(PriceHistoryStore.loadOwnedDates());
  }

  @override
  void didUpdateWidget(covariant StoreDetailContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.activityId != widget.activityId) {
      _expandedReview.value = null;
    }
  }

  double _cardHeightAt(int index, double cardHeight) {
    final purchases = StoreDetailData.purchases.value;
    if (index < purchases.length) {
      return _cardHeightFor(purchases[index], cardHeight);
    }
    final dlcs = StoreDetailData.isReleased.value
        ? StoreDetailData.dlcs.value
        : const <PurchaseItem>[];
    final d = index - purchases.length;
    if (d >= 0 && d < dlcs.length) return _cardHeightFor(dlcs[d], cardHeight);
    return FgGrid.cell * 3;
  }

  /// 第 index 张购买卡顶部距左列内容顶部的距离（解析几何，不依赖布局帧）。
  double _anchorTopInContent(int index, double cardHeight) {
    final purchases = StoreDetailData.purchases.value;
    final dlcs = StoreDetailData.isReleased.value
        ? StoreDetailData.dlcs.value
        : const <PurchaseItem>[];
    final pCount = purchases.length;
    var top = 0.0;
    if (index < pCount) {
      for (var i = 0; i < index; i++) {
        top += _cardHeightFor(purchases[i], cardHeight) + FgSpacing.gap;
      }
      return top;
    }
    for (var i = 0; i < pCount; i++) {
      top += _cardHeightFor(purchases[i], cardHeight);
      if (i < pCount - 1) top += FgSpacing.gap;
    }
    if (dlcs.isNotEmpty) {
      top += FgGrid.cell; // 版本/DLC 之间的 1 格分割线
      for (var j = 0; j < index - pCount; j++) {
        top += _cardHeightFor(dlcs[j], cardHeight) + FgSpacing.gap;
      }
    }
    return top;
  }

  /// 在高度动画开始前，找出左列第一个完整可见卡片并记录其视口上边界。
  void _captureAnchor() {
    _anchorIndex = null;
    if (!_leftScroll.hasClients) return;
    final pixels = _leftScroll.position.pixels;
    final viewportHeight = _leftScroll.position.viewportDimension;
    const eps = 0.5;
    final h = _cardHeight.value;
    final count = StoreDetailData.purchases.value.length +
        (StoreDetailData.isReleased.value ? StoreDetailData.dlcs.value.length : 0);
    for (var i = 0; i < count; i++) {
      final top = _anchorTopInContent(i, h) - pixels;
      if (top >= -eps && top + _cardHeightAt(i, h) <= viewportHeight + eps) {
        _anchorIndex = i;
        _anchorViewportTop = top;
        return;
      }
    }
    for (var i = 0; i < count; i++) {
      final top = _anchorTopInContent(i, h) - pixels;
      if (top + _cardHeightAt(i, h) > 0) {
        _anchorIndex = i;
        _anchorViewportTop = top;
        return;
      }
    }
  }

  @override
  void _onPriceHistoryToggle() {
    _captureAnchor();
    _cardHeightCtrl.duration = FgMotion.of(280);
    _cardHeightCtrl.animateTo(
      PriceHistoryStore.expanded.value ? 6 : 3,
      curve: Curves.easeOutCubic,
    );
  }

  @override
  void dispose() {
    PriceHistoryStore.expanded.removeListener(_onPriceHistoryToggle);
    _cardHeightCtrl.dispose();
    _cardHeight.dispose();
    _leftScroll.removeListener(_onLeftScroll);
    _rightScroll.removeListener(_onRightScroll);
    _leftScroll.dispose();
    _leftGlassScroll.dispose();
    _rightScroll.dispose();
    _rightGlassScroll.dispose();
    _reviewScroll.dispose();
    _scrollAnim?.dispose();
    _expandedReview.dispose();
    _reviewTab.dispose();
    super.dispose();
  }

  void _onLeftScroll() => _mirror(_leftScroll, _leftGlassScroll);
  void _onRightScroll() => _mirror(_rightScroll, _rightGlassScroll);

  /// 只有点击卡片底部提示条才触发。
  /// - 展开：卡片在列表里原地用 AnimatedSize 长到整列高度，同时把右列滚动
  ///   平滑推到「卡片顶部对齐视口顶部」。上方卡片随滚动滑出顶部，下方卡片
  ///   被长高推出底部，全程都在画面里移动，不是硬切换。
  /// - 收起：卡片缩回原高、滚动同时滑回原进度，其它卡片跟着回来。
  void _toggleReview(int index) {
    final willCollapse = _expandedReview.value == index;
    if (!willCollapse) {
      if (_rightScroll.hasClients) {
        _rightOffsetBeforeExpand = _rightScroll.position.pixels;
      }
      _measureCardTop(index);
      // 切换器使用完整评测列表的索引（不是一人一卡过滤后的索引），
      // 这样本体 + DLC 同人评测都能出现在展开卡的切换器里。
      final visible = _oneReviewPerPerson(StoreDetailData.reviews.value);
      if (index >= 0 && index < visible.length) {
        final chosen = visible[index];
        final global = StoreDetailData.reviews.value.indexWhere(
          (review) => review.id == chosen.id,
        );
        _reviewTab.value = global < 0 ? 0 : global;
      }
      _expandedReview.value = index;
      // 卡片长高和滚动必须同步开始，都是 280ms easeOutCubic。
      _animateRightScrollTo(_expandCardTopInContent);
      return;
    }
    _expandedReview.value = null;
    _animateRightScrollTo(_rightOffsetBeforeExpand);
  }

  /// 量出收起态卡片顶部在右列内容坐标系中的 Y，作为展开时的滚动目标。
  void _measureCardTop(int index) {
    _expandCardTopInContent = 0.0;
    final cardContext = _reviewKey(index).currentContext;
    final viewportContext = _rightViewportKey.currentContext;
    if (cardContext == null || viewportContext == null) return;
    final cardBox = cardContext.findRenderObject() as RenderBox?;
    final viewportBox = viewportContext.findRenderObject() as RenderBox?;
    if (cardBox == null ||
        viewportBox == null ||
        !cardBox.hasSize ||
        !viewportBox.hasSize) {
      return;
    }
    final inViewport = cardBox.localToGlobal(
      Offset.zero,
      ancestor: viewportBox,
    );
    final scrolled = _rightScroll.hasClients
        ? _rightScroll.position.pixels
        : 0.0;
    _expandCardTopInContent = inViewport.dy + scrolled;
  }

  /// 用当前 position 的实时 maxScrollExtent 每帧 clamp，内容长高过程中
  /// 也能准确到达目标；玻璃层由 _onRightScroll 镜像跟随。
  void _animateRightScrollTo(double target) {
    _scrollAnim?.dispose();
    if (!_rightScroll.hasClients) return;
    _scrollFrom = _rightScroll.position.pixels;
    _scrollTo = target;
    _scrollAnim = AnimationController(vsync: this, duration: FgMotion.of(280))
      ..addListener(() {
        if (!mounted || !_rightScroll.hasClients) return;
        final position = _rightScroll.position;
        final t = Curves.easeOutCubic.transform(_scrollAnim!.value);
        final value = _scrollFrom + (_scrollTo - _scrollFrom) * t;
        final clamped = value
            .clamp(position.minScrollExtent, position.maxScrollExtent)
            .toDouble();
        if ((position.pixels - clamped).abs() > 0.5) {
          position.jumpTo(clamped);
        }
      });
    _scrollAnim!.forward();
  }

  /// 内容层是交互主体，玻璃层只跟随；jumpTo 会自行 clamp 到最大滚动范围。
  void _mirror(FgScrollController source, FgScrollController target) {
    if (!source.hasClients || !target.hasClients) return;
    final pixels = source.position.pixels;
    if ((target.position.pixels - pixels).abs() > 0.5) {
      target.jumpTo(pixels);
    }
  }

  @override
  Widget build(BuildContext context) {
    // 两列宽度与搜索页一致：左列占剩余宽度、中间 1 格分割线、右列固定 7.5 格。
    // LayoutBuilder 给左列空态提供有界高度，提示文本才能水平 + 垂直完全居中。
    return LayoutBuilder(
      builder: (context, constraints) {
        final emptyHeight = (constraints.maxHeight - FgSpacing.gap).clamp(
          0.0,
          double.infinity,
        );
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: ValueListenableBuilder<double>(
                valueListenable: _cardHeight,
                builder: (context, cardHeight, _) => _layeredColumn(
                  contentController: _leftScroll,
                  glassController: _leftGlassScroll,
                  glassContent: _leftGlassContent(cardHeight: cardHeight),
                  contentContent: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _PurchaseList(
                        emptyHeight: emptyHeight,
                        cardHeight: cardHeight,
                      ),
                      const SizedBox(height: FgSpacing.gap),
                    ],
                  ),
                ),
              ),
            ),
            const VerticalDivider(
              width: FgGrid.cell,
              thickness: 1,
              color: Color(0x38FFFFFF),
            ),
            SizedBox(
              key: _rightViewportKey,
              width: FgGrid.cell * 7.5,
              child: LayoutBuilder(
                builder: (context, size) => ValueListenableBuilder<int?>(
                  valueListenable: _expandedReview,
                  builder: (context, expandedIndex, _) {
                    final expanded = expandedIndex != null;
                    return _layeredColumn(
                      contentController: _rightScroll,
                      glassController: _rightGlassScroll,
                      // 展开时锁外层滚动（只滚卡内文字），并把渐隐 extent 置 0
                      // 让卡片底部提示条保持清晰；结构始终是同一个 FgScrollFade，
                      // 不会重建 ScrollPosition、滚动位置不丢。
                      outerScrollEnabled: !expanded,
                      fadeContent: !expanded,
                      glassContent: _rightColumnContent(
                        glassOnly: true,
                        viewportHeight: size.maxHeight,
                      ),
                      contentContent: _rightColumnContent(
                        glassOnly: false,
                        viewportHeight: size.maxHeight,
                      ),
                    );
                  },
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  /// 玻璃层在下（不遮罩、不可点），内容层在上（滚动渐隐、接收交互）。
  /// [outerScrollEnabled]=false 时外层整体锁滚，只让卡内文字滚动；
  /// [fadeContent]=false 时把 FgScrollFade 的 extent 置 0（保留 ShaderMask，
  /// 不虚化提示条）。不能按条件拆掉 FgScrollFade 包裹：Scrollable 的父节点
  /// 一变，ScrollPosition 会被重建、滚动位置归零，展开卡片就跳回信息区。
  Widget _layeredColumn({
    required FgScrollController contentController,
    required FgScrollController glassController,
    required Widget glassContent,
    required Widget contentContent,
    bool outerScrollEnabled = true,
    bool fadeContent = true,
  }) => Stack(
    children: [
      Positioned.fill(
        child: IgnorePointer(
          child: ClipRect(
            child: SingleChildScrollView(
              controller: glassController,
              physics: const NeverScrollableScrollPhysics(),
              child: glassContent,
            ),
          ),
        ),
      ),
      Positioned.fill(
        child: FgScrollFade(
          controller: contentController,
          extent: fadeContent ? 0.14 : 0.0,
          builder: (controller) => ClipRect(
            child: SingleChildScrollView(
              controller: controller,
              physics: outerScrollEnabled
                  ? const FgScrollPhysics()
                  : const NeverScrollableScrollPhysics(),
              child: contentContent,
            ),
          ),
        ),
      ),
    ],
  );

  /// 右列内容：玻璃层与内容层结构逐项一致，只把玻璃层内容透明化。
  Widget _rightColumnContent({
    required bool glassOnly,
    required double viewportHeight,
  }) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _InfoCard(activityId: widget.activityId, glassOnly: glassOnly),
      _AwardSection(activityId: widget.activityId, glassOnly: glassOnly),
      _ReviewSection(
        glassOnly: glassOnly,
        expanded: _expandedReview,
        activeTab: _reviewTab,
        onToggle: _toggleReview,
        viewportHeight: viewportHeight,
        keyFor: _reviewKey,
        bodyController: _reviewScroll,
      ),
      const SizedBox(height: FgSpacing.gap),
    ],
  );

  /// 左列玻璃层：卡片本体与内容层逐项相同，只把内容透明化以撑出相同高度。
  Widget _leftGlassContent({required double cardHeight}) =>
      ValueListenableBuilder<List<PurchaseItem>>(
    valueListenable: StoreDetailData.purchases,
    builder: (context, purchases, _) =>
        ValueListenableBuilder<List<PurchaseItem>>(
          valueListenable: StoreDetailData.dlcs,
          builder: (context, dlcs, _) => ValueListenableBuilder<bool>(
            valueListenable: StoreDetailData.isReleased,
            builder: (context, released, _) {
              final visibleDlcs = released ? dlcs : const <PurchaseItem>[];
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < purchases.length; i++) ...[
                    if (i > 0) const SizedBox(height: FgSpacing.gap),
                    _GlassPurchaseCard(
                      item: purchases[i],
                      cardHeight: _cardHeightFor(purchases[i], cardHeight),
                    ),
                  ],
                  if (visibleDlcs.isNotEmpty) ...[
                    const _PurchaseDivider(glassOnly: true),
                    for (var i = 0; i < visibleDlcs.length; i++) ...[
                      if (i > 0) const SizedBox(height: FgSpacing.gap),
                      _GlassPurchaseCard(
                        item: visibleDlcs[i],
                        cardHeight: _cardHeightFor(visibleDlcs[i], cardHeight),
                      ),
                    ],
                  ],
                  if (purchases.isNotEmpty) ...[
                    const _PurchaseDivider(glassOnly: true),
                    StoreCompareCard(purchases: purchases, glassOnly: true),
                  ],
                  const SizedBox(height: FgSpacing.gap),
                ],
              );
            },
          ),
        ),
  );
}

/// 详情页所有卡片严格复制库存页底栏合集卡片的玻璃结构：
/// GlassContainer（useOwnLayer + minimal + kSurfaceGlassSettings）+ 12 格
/// LiquidRoundedSuperellipse + 白色 10% 极细描边，与 ActivityDock 完全一致。
class StoreDetailCard extends StatelessWidget {
  const StoreDetailCard({required this.child, this.height});

  final Widget child;
  final double? height;

  @override
  Widget build(BuildContext context) {
    final glass = Stack(
      // 固定高度的卡片（购买卡）必须让玻璃层撑满 SizedBox，否则内层只有
      // Positioned 子项时 Stack 会缩成 0 高；按内容高度的卡片保持松散即可。
      fit: height == null ? StackFit.loose : StackFit.expand,
      children: [
        GlassContainer(
          useOwnLayer: true,
          quality: GlassQuality.minimal,
          settings: kSurfaceGlassSettings,
          shape: LiquidRoundedSuperellipse(borderRadius: StoreCardRadius.value),
          child: child,
        ),
        Positioned.fill(
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(StoreCardRadius.value),
                border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
              ),
            ),
          ),
        ),
      ],
    );
    return height == null ? glass : SizedBox(height: height, child: glass);
  }
}

/// 左列购买卡内容层：一条版本一张卡、每张强制 3 格高。
/// 卡内保留 1 间距：购买文本左上对齐，价签与购买按钮右下对齐（之间 1 间距）；
/// 按钮与价签同高、固定 3 格宽。版本之间 1 间距。
/// 无版本时不放占位卡片，提示文字在左列可见区内水平 + 垂直完全居中。
class _PurchaseList extends StatelessWidget {
  const _PurchaseList({
    required this.emptyHeight,
    required this.cardHeight,
  });

  /// 左列可见高度（已扣除列表末尾的 1 间距），用于空态文字完全居中。
  final double emptyHeight;

  /// 购买卡当前高度（3 格 → 6 格动画中值）。
  final double cardHeight;

  @override
  Widget build(BuildContext context) =>
      ValueListenableBuilder<List<PurchaseItem>>(
        valueListenable: StoreDetailData.purchases,
        builder: (context, purchases, _) =>
            ValueListenableBuilder<List<PurchaseItem>>(
              valueListenable: StoreDetailData.dlcs,
              builder: (context, dlcs, _) => ValueListenableBuilder<bool>(
                valueListenable: StoreDetailData.isReleased,
                builder: (context, released, _) {
                  // 未推出的活动不显示 DLC 购买。
                  final visibleDlcs = released ? dlcs : const <PurchaseItem>[];
                  if (purchases.isEmpty && visibleDlcs.isEmpty) {
                    return SizedBox(
                      height: emptyHeight,
                      child: LayoutBuilder(
                        builder: (context, constraints) => Center(
                          child: SizedBox(
                            width: constraints.maxWidth,
                            child: Text(
                              '该活动暂未上架',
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
                      ),
                    );
                  }
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (var i = 0; i < purchases.length; i++) ...[
                        if (i > 0) const SizedBox(height: FgSpacing.gap),
                        _PurchaseCard(
                          item: purchases[i],
                          cardHeight: _cardHeightFor(purchases[i], cardHeight),
                        ),
                      ],
                      if (visibleDlcs.isNotEmpty) ...[
                        const _PurchaseDivider(),
                        for (var i = 0; i < visibleDlcs.length; i++) ...[
                          if (i > 0) const SizedBox(height: FgSpacing.gap),
                          _PurchaseCard(
                            item: visibleDlcs[i],
                            cardHeight: _cardHeightFor(visibleDlcs[i], cardHeight),
                          ),
                        ],
                      ],
                      // 购买卡之后再补 1 格分割线 + 版本对比卡片。
                      if (purchases.isNotEmpty) ...[
                        const _PurchaseDivider(),
                        StoreCompareCard(purchases: purchases),
                      ],
                    ],
                  );
                },
              ),
            ),
      );
}

/// 版本与 DLC 之间的 1 格高间距 + 居中细分割线。玻璃层只撑高度，不重复画线。
class _PurchaseDivider extends StatelessWidget {
  const _PurchaseDivider({this.glassOnly = false});

  final bool glassOnly;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: FgGrid.cell,
    child: glassOnly
        ? const SizedBox.shrink()
        : Center(child: Container(height: 1, color: Palette.muted)),
  );
}

/// 版本对比卡片：移植旧客户端「购物表」右半的版本对比矩阵。
/// 列 = 各版本（过滤体验版/Demo），行 = 所有版本包含内容去重（按首次出现顺序），
/// 单元格 = 包含画对勾、否则留空。UI 与日历卡片同款：只画内框线、全文本小字号、
/// 固定行高按内容行数撑开；外层沿用详情页统一的 玻璃底。
class StoreCompareCard extends StatelessWidget {
  const StoreCompareCard({
    required this.purchases,
    this.glassOnly = false,
    this.gap = FgSpacing.gap,
  });

  final List<PurchaseItem> purchases;
  final bool glassOnly;
  final double gap;

  @override
  Widget build(BuildContext context) {
    final versions = purchases
        .where((p) => !_isDemoVersion(p.versionName))
        .toList();
    // 行：按版本顺序把内容去重追加，保留首次出现次序。
    final rows = <String>[];
    for (final version in versions) {
      for (final content in version.contents) {
        if (_isDemoVersion(content) || rows.contains(content)) continue;
        rows.add(content);
      }
    }
    // 没有可对比的版本或内容时不占位（玻璃/内容层同判断，高度一致）。
    if (versions.isEmpty || rows.isEmpty) return const SizedBox.shrink();

    const rowHeight = FgGrid.cell * 1.1;
    // 卡片高度 = 上下各 1 内间距 + 表头行 + 内容行。
    final height = gap * 2 + rowHeight * (rows.length + 1);

    final body = LayoutBuilder(
      builder: (context, constraints) {
        final innerWidth = constraints.maxWidth - gap * 2;
        // 第一列（内容名）占一半，其余各版本列均分剩下的一半。
        final nameWidth = innerWidth * 0.5;
        final versionWidth = (innerWidth - nameWidth) / versions.length;
        final grid = _CompareGrid(
          versions: versions,
          rows: rows,
          rowHeight: rowHeight,
          nameWidth: nameWidth,
          versionWidth: versionWidth,
        );
        // 玻璃层只保留同尺寸透明占位，不画文字/对勾/框线。
        return Padding(
          padding: EdgeInsets.all(gap),
          child: glassOnly ? const SizedBox.expand() : grid,
        );
      },
    );
    // 与购买卡一致：玻璃只画在独立的玻璃层。内容层若也包，
    // FgScrollFade 的 ShaderMask 会让 BackdropFilter 采样失效，背景退化成
    // 普通半透明底色，与前面卡片不一样。
    return glassOnly
        ? StoreDetailCard(height: height, child: body)
        : SizedBox(height: height, child: body);
  }
}

/// 对比矩阵本体：背景内框线 + 表头行 + 每行内容/对勾。对齐与字号同日历卡片。
class _CompareGrid extends StatelessWidget {
  const _CompareGrid({
    required this.versions,
    required this.rows,
    required this.rowHeight,
    required this.nameWidth,
    required this.versionWidth,
  });

  final List<PurchaseItem> versions;
  final List<String> rows;
  final double rowHeight;
  final double nameWidth;
  final double versionWidth;

  Widget _cell(
    String text, {
    required double width,
    Color color = Palette.text,
    Alignment alignment = Alignment.center,
  }) => SizedBox(
    width: width,
    child: Align(
      alignment: alignment,
      child: Text(
        text,
        maxLines: 1,
        marquee: false,
        overflow: TextOverflow.ellipsis,
        style: FgText.regular(fontSize: FgType.small, color: color),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      Positioned.fill(
        child: CustomPaint(
          painter: _CompareGridPainter(
            rowHeight: rowHeight,
            nameWidth: nameWidth,
            versionWidth: versionWidth,
            rowCount: rows.length + 1,
            columnCount: versions.length + 1,
          ),
        ),
      ),
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 表头：第一列「地图」，之后为各版本名。
          SizedBox(
            height: rowHeight,
            child: Row(
              children: [
                _cell('地图', width: nameWidth, color: Palette.text),
                for (final version in versions)
                  _cell(
                    _compareHeader(version.versionName),
                    width: versionWidth,
                  ),
              ],
            ),
          ),
          // 内容行：内容名 + 每个版本是否包含（对勾 / 留空）。
          for (final row in rows)
            SizedBox(
              height: rowHeight,
              child: Row(
                children: [
                  _cell(row, width: nameWidth, alignment: Alignment.centerLeft),
                  for (final version in versions)
                    SizedBox(
                      width: versionWidth,
                      child: Center(
                        child: version.contents.contains(row)
                            ? Container(
                                width: friendPresenceDotSize,
                                height: friendPresenceDotSize,
                                decoration: const BoxDecoration(
                                  color: Palette.accent,
                                  shape: BoxShape.circle,
                                ),
                              )
                            : const SizedBox.shrink(),
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    ],
  );
}

/// 对比矩阵内框线：横线 rowCount-1 条、竖线 columnCount-1 条，不画外框。
class _CompareGridPainter extends CustomPainter {
  const _CompareGridPainter({
    required this.rowHeight,
    required this.nameWidth,
    required this.versionWidth,
    required this.rowCount,
    required this.columnCount,
  });

  final double rowHeight;
  final double nameWidth;
  final double versionWidth;
  final int rowCount;
  final int columnCount;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Palette.muted.withValues(alpha: 0.22)
      ..strokeWidth = 1;
    for (var row = 1; row < rowCount; row++) {
      final y = rowHeight * row;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
    canvas.drawLine(
      Offset(nameWidth, 0),
      Offset(nameWidth, size.height),
      paint,
    );
    // 最右边一条竖线是外框线，不画（columnCount-1 为右外边界）。
    for (var col = 1; col < columnCount - 1; col++) {
      final x = nameWidth + versionWidth * col;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
    }
  }

  @override
  bool shouldRepaint(covariant _CompareGridPainter old) =>
      old.rowHeight != rowHeight ||
      old.nameWidth != nameWidth ||
      old.versionWidth != versionWidth ||
      old.rowCount != rowCount ||
      old.columnCount != columnCount;
}

/// 购买卡公共内容（不含玻璃），玻璃层与内容层共用，确保两层高度完全一致。
Widget storePurchaseCardBody(
  BuildContext context,
  PurchaseItem item, {
  double gap = FgSpacing.gap,
}) {
  final activityName = StoreDetailData.name.value;
  // 未推出的活动：版本卡文本与按钮的「购买」都改为「预购」。
  final verb = I18n.tr(StoreDetailData.isReleased.value ? '购买' : '预购');
  // DLC 卡不重复活动名：只写「购买 DLC名」（一个空格）。数据名走旧存档译文。
  final version = I18n.tr(item.versionName);
  // 《》内使用旧存档的自然语言译文，既不是中文原文也不是代号；整串已 translate:false。
  final activity = I18n.tr(activityName);
  final label = item.isDlc
      ? '$verb $version'
      : (activity.isEmpty ? '$verb$version' : '$verb《$activity》$version');
  return Padding(
    padding: EdgeInsets.all(gap),
    child: Stack(
      children: [
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          child: Text(
            label,
            translate: false,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: FgText.regular(fontSize: FgType.small, color: Palette.text),
          ),
        ),
        Positioned(
          right: 0,
          bottom: 0,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              ValueListenableBuilder<List<PriceHistoryEntry>>(
                valueListenable: PriceHistoryStore.entries,
                builder: (context, _, __) => StorePriceTag(
                  price: storeIsFreePrice(item.price)
                      ? '免费'
                      : (item.price.isEmpty ? '暂未上架' : '¥ ${item.price}'),
                  // 免费项不参与折扣计算，否则价签会把「免费」解析成 ¥0.00。
                  discountPercent: storeIsFreePrice(item.price)
                      ? null
                      : item.discountPercent,
                  // 仅详情页价签显示史低标记。
                  historyLowLabel: PriceHistoryStore.historicalLowLabel(
                    activityId: item.activityId,
                    kind: item.isDlc ? 'dlc' : 'version',
                    name: item.versionName,
                    currentDiscount: storeIsFreePrice(item.price)
                        ? null
                        : item.discountPercent,
                  ),
                ),
              ),
              SizedBox(width: gap),
              StorePurchaseButton(item: item),
            ],
          ),
        ),
      ],
    ),
  );
}

/// 内容层购买卡：只画内容，玻璃在独立的底层。
class _PurchaseCard extends StatefulWidget {
  const _PurchaseCard({
    super.key,
    required this.item,
    required this.cardHeight,
  });

  final PurchaseItem item;
  final double cardHeight;

  @override
  State<_PurchaseCard> createState() => _PurchaseCardState();
}

class _PurchaseCardState extends State<_PurchaseCard> {
  @override
  void initState() {
    super.initState();
    CartStore.itemIds.addListener(_changed);
    MapStore.revision.addListener(_changed);
  }

  @override
  void dispose() {
    CartStore.itemIds.removeListener(_changed);
    MapStore.revision.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    height: widget.cardHeight,
    child: ClipRect(
      child: Stack(
        children: [
          SizedBox(
            height: FgGrid.cell * 3,
            child: storePurchaseCardBody(context, widget.item),
          ),
          // 图表区向上借用购买按钮下方的 1 间距作为顶部标签留白，
          // 卡片总高、y 轴 2 格、图表 3 格均不变；原点与 x 轴位置不变。
          if (!storeIsFreePrice(widget.item.price))
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: FgGrid.cell * 3 + FgSpacing.gap,
              child: Opacity(
                opacity: ((widget.cardHeight - FgGrid.cell * 3) /
                        (FgGrid.cell * 3))
                    .clamp(0.0, 1.0),
                child: PriceHistoryChart(item: widget.item),
              ),
            ),
        ],
      ),
    ),
  );
}

/// 玻璃层购买卡：内容透明化后撑出与内容层相同的高度（由同一个控制器同步驱动）。
class _GlassPurchaseCard extends StatefulWidget {
  const _GlassPurchaseCard({required this.item, required this.cardHeight});

  final PurchaseItem item;
  final double cardHeight;

  @override
  State<_GlassPurchaseCard> createState() => _GlassPurchaseCardState();
}

class _GlassPurchaseCardState extends State<_GlassPurchaseCard> {
  @override
  void initState() {
    super.initState();
    CartStore.itemIds.addListener(_changed);
    MapStore.revision.addListener(_changed);
  }

  @override
  void dispose() {
    CartStore.itemIds.removeListener(_changed);
    MapStore.revision.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) => StoreDetailCard(
    height: widget.cardHeight,
    child: Opacity(opacity: 0, child: storePurchaseCardBody(context, widget.item)),
  );
}

/// 购买按钮：与价签同高，宽度固定 3 格。优先级：
/// 体验版「已下架」灰禁用 > 免费「入库/出库」直接改库 > 已拥有绿禁用 >
/// 已包含灰禁用 > 已加购天蓝 > 购买/预购粉。全部不透明底色、白字。
class StorePurchaseButton extends StatelessWidget {
  const StorePurchaseButton({required this.item});

  final PurchaseItem item;

  @override
  Widget build(BuildContext context) {
    final demo = _isDemoVersion(item.versionName);
    final free = !demo && storeIsFreePrice(item.price);
    final owned = MapStore.ownsVersion(item.activityId, item.versionName);
    // 库中已有版本覆盖了本版本的全部内容时，本版本不可重复购买。
    final included =
        !owned &&
        !free &&
        MapStore.versionCoveredByOwned(item.activityId, item.contents);
    final inCart = CartStore.contains(item.id);
    final disabled = demo || (!free && (owned || included));

    final String label;
    final Color color;
    if (demo) {
      label = '已下架';
      color = const Color(0xFF979799);
    } else if (free) {
      // 免费商品不进购物单：入库/出库直接改 251_library_entries。
      label = owned ? '出库' : '入库';
      color = owned ? Palette.skyBlue : Palette.accent;
    } else if (owned) {
      label = '已拥有';
      color = Palette.online;
    } else if (included) {
      label = '已包含';
      color = const Color(0xFF979799);
    } else if (inCart) {
      label = '已加购';
      color = Palette.skyBlue;
    } else {
      label = StoreDetailData.isReleased.value ? '购买' : '预购';
      color = Palette.accent;
    }
    // 全局规则：不透明底色上文字保持白色。
    final textColor = Palette.text;
    return SizedBox(
      width: FgGrid.cell * 3,
      height: StorePriceTag.compactHeight,
      child: MouseRegion(
        cursor: disabled ? SystemMouseCursors.basic : SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: disabled
              ? null
              : () async {
                  final activityName = StoreDetailData.name.value;
                  final label = activityName.isEmpty
                      ? item.versionName
                      : '《$activityName》${item.versionName}';
                  if (free) {
                    await MapStore.toggleFreeOwnership(
                      item.activityId,
                      item.versionName,
                      label,
                    );
                    return;
                  }
                  await CartStore.toggle(item.id, label: label);
                },
          child: Container(
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(5),
            ),
            child: Text(
              label,
              maxLines: 1,
              marquee: false,
              textAlign: TextAlign.center,
              style: FgText.regular(fontSize: FgType.small, color: textColor),
            ),
          ),
        ),
      ),
    );
  }
}

/// 右列信息卡内容：logo + 中文名/英文名/开发商/发行商/发行日/标签/评价。
Widget storeDetailInfoBody(
  String activityId, {
  bool showLogo = true,
  double gap = FgSpacing.gap,
}) {
  StoreProduct? product;
  for (final p in StoreCarouselStore.products.value) {
    if (p.id == activityId) {
      product = p;
      break;
    }
  }
  final average = _mainReviewAverage(StoreDetailData.reviews.value);
  // 元组第三列是第一行文字颜色；评价短语按旧客户端三色档位着色。
  final rows = <(String, String, Color)>[
    ('中文名', StoreDetailData.name.value, Palette.text),
    ('英文名', StoreDetailData.englishName.value, Palette.text),
    ('开发商', product?.developer ?? '', Palette.text),
    ('发行商', product?.publisher ?? '', Palette.text),
    (
      '发行日',
      (product?.releaseDate ?? '').replaceAll(RegExp(r'\s'), ''),
      Palette.text,
    ),
    ('标签', _localizedTags(product?.tags ?? const <String>[]), Palette.text),
    ('评价', _reviewLabel(average), _reviewBandColor(average)),
  ];
  return Padding(
    padding: EdgeInsets.all(gap),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showLogo) ...[
          Center(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: SizedBox(
                width: FgGrid.cell * 4,
                height: FgGrid.cell * 3.5,
                child: Image(
                  image: ActivityCache.providerCached(
                    ActivityCatalog.logo(activityId),
                  ),
                  fit: BoxFit.contain,
                  gaplessPlayback: true,
                ),
              ),
            ),
          ),
          SizedBox(height: gap),
        ],
        // 下方每条信息与好友卡同款：整行 1.5 格，内部两行文本 0.9 格，
        // 第一行是信息本身（小号主要色），第二行是信息类别（极小号次要色），
        // 两行均左对齐、上下分布，整组在行内垂直居中。
        for (final (label, value, valueColor) in rows)
          SizedBox(
            height: FgGrid.cell * 1.5,
            child: Align(
              alignment: Alignment.centerLeft,
              child: SizedBox(
                height: FgGrid.cell * 0.9,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      value,
                      // 中文名/英文名必须保留原始名称；标签已逐项翻译，避免整串二次翻译。
                      translate:
                          label != '中文名' && label != '英文名' && label != '标签',
                      maxLines: 1,
                      style: FgText.regular(
                        fontSize: FgType.small,
                        height: 1.0,
                        color: valueColor,
                      ),
                    ),
                    Text(
                      label,
                      maxLines: 1,
                      style: FgText.regular(
                        fontSize: FgType.tiny,
                        height: 1.0,
                        color: Palette.muted,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    ),
  );
}

class _InfoCard extends StatelessWidget {
  const _InfoCard({required this.activityId, this.glassOnly = false});

  final String activityId;
  final bool glassOnly;

  @override
  Widget build(BuildContext context) {
    final body = storeDetailInfoBody(activityId);
    return glassOnly
        ? StoreDetailCard(child: Opacity(opacity: 0, child: body))
        : body;
  }
}

/// 宣传区：所有宣传图放进 1 张卡片，按 sort_order 从上到下排列。
/// 卡片与上方详情卡之间留 1 间距，且该间距必须在玻璃卡之外，
/// 否则玻璃底会填进间距里，两张卡看起来贴在一起。
/// 卡片四周 1 间距、图片之间 1 间距；图片无圆角、按内容宽度等比自适应，
/// 卡片高度随图片实际高度累加，不再固定每张 7.5×4 格。
/// 没有宣传图时整段收起，不留占位卡片也不留前置间距。
class _AwardSection extends StatelessWidget {
  const _AwardSection({required this.activityId, this.glassOnly = false});

  final String activityId;
  final bool glassOnly;

  /// 卡片总宽沿用右列 7.5 格。
  static const double cardWidth = FgGrid.cell * 7.5;

  @override
  Widget build(BuildContext context) =>
      ValueListenableBuilder<List<ActivityAward>>(
        valueListenable: AwardStore.items,
        builder: (context, awards, _) {
          if (awards.isEmpty) return const SizedBox.shrink();
          final card = Padding(
            padding: const EdgeInsets.all(FgSpacing.gap),
            child: SizedBox(
              width: cardWidth - FgSpacing.gap * 2,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < awards.length; i++) ...[
                    if (i > 0) const SizedBox(height: FgSpacing.gap),
                    Image(
                      image: ActivityCache.providerCached(awards[i].url),
                      fit: BoxFit.contain,
                      gaplessPlayback: true,
                    ),
                  ],
                ],
              ),
            ),
          );
          // 间距放在玻璃卡之外：玻璃层只画卡片本体，不占间距，
          // 内容层只画图片；两层结构一致，高度相同。
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: FgSpacing.gap),
              glassOnly
                  ? StoreDetailCard(child: Opacity(opacity: 0, child: card))
                  : card,
            ],
          );
        },
      );
}

/// 测评正文行高与动态卡一致：一行 0.6 格。
const double _reviewLineHeightFactor = (FgGrid.cell * 0.6) / FgType.small;
const int _reviewMaxLines = 5;

StrutStyle storeReviewStrut() => StrutStyle(
  fontFamily: 'Sarasa',
  fontFamilyFallback: FgText.fallback,
  fontSize: FgType.small,
  height: _reviewLineHeightFactor,
  forceStrutHeight: true,
);

TextStyle storeReviewTextStyle() => FgText.regular(
  fontSize: FgType.small,
  color: Palette.text,
  height: _reviewLineHeightFactor,
);

/// 展开态多段测评：每个非空段落首行缩进两个汉字宽（两个全角空格）。
/// 只有确实存在两段及以上正文时才缩进；空行保留，续行不受影响。
/// 收起态不调用此函数，保持原文零缩进。
const int _reviewIndentWidth = 2;
const int _reviewFullWidthSpace = 0x3000;
final RegExp _reviewParagraphBreaks = RegExp(r'\r\n|\r|\n');

String _reviewExpandedText(String source) {
  final parts = source.split(_reviewParagraphBreaks);
  var paragraphs = 0;
  for (final part in parts) {
    if (part.trim().isNotEmpty) paragraphs++;
    if (paragraphs > 1) break;
  }
  if (paragraphs <= 1) return source;
  return parts
      .map((part) {
        final content = part.trimLeft();
        if (content.isEmpty) return part;
        final leading = part.substring(0, part.length - content.length);
        var existing = 0;
        for (var i = 0; i < leading.length; i++) {
          if (leading.codeUnitAt(i) == _reviewFullWidthSpace) existing++;
        }
        if (existing >= _reviewIndentWidth) return part;
        final indent = '\u3000' * (_reviewIndentWidth - existing);
        return '$leading$indent$content';
      })
      .join('\n');
}

/// 评测卡第 1 行只有两个信息：左上角评论人、右上角裸分数（无「分」单位）。
/// 分数按旧客户端三色档位着色；来源不再占用这一行。
Widget storeReviewHeadRow(ReviewItem item) {
  final score = _reviewScore(item.score);
  return Row(
    crossAxisAlignment: CrossAxisAlignment.center,
    children: [
      Expanded(
        child: Text(
          item.reviewer,
          maxLines: 1,
          style: FgText.regular(fontSize: FgType.small, color: Palette.muted),
        ),
      ),
      if (score != null)
        Text(
          item.score,
          maxLines: 1,
          style: FgText.regular(
            fontSize: FgType.small,
            color: _reviewBandColor(score),
          ),
        ),
    ],
  );
}

/// 测评区：同一评论人最多一张卡片（本体优先），正文最多 5 行；每张卡片都把提示条放进卡片
/// 自身最下面的 1 间距内（不改标题/正文的任何对齐）。只有点提示条才展开。
/// 展开时同一张卡片自身用 AnimatedSize 变长到整列高度（与日程卡同款
/// 280ms easeOutCubic），内部全文用独立控制器滚动；再点提示条变回原高。
class _ReviewSection extends StatefulWidget {
  const _ReviewSection({
    this.glassOnly = false,
    required this.expanded,
    required this.activeTab,
    required this.onToggle,
    required this.viewportHeight,
    required this.keyFor,
    required this.bodyController,
  });

  final bool glassOnly;
  final ValueNotifier<int?> expanded;
  final ValueNotifier<int> activeTab;
  final void Function(int index) onToggle;
  final double viewportHeight;
  final GlobalKey Function(int index) keyFor;
  final FgScrollController bodyController;

  @override
  State<_ReviewSection> createState() => _ReviewSectionState();
}

class _ReviewSectionState extends State<_ReviewSection> {
  @override
  Widget build(BuildContext context) =>
      ValueListenableBuilder<List<ReviewItem>>(
        valueListenable: StoreDetailData.reviews,
        builder: (context, reviews, _) {
          // 一人一卡：有本体+DLC 只留本体，只有 DLC 时才显示 DLC 评测。
          final visible = _oneReviewPerPerson(reviews);
          if (visible.isEmpty) return const SizedBox.shrink();
          return ValueListenableBuilder<int?>(
            valueListenable: widget.expanded,
            builder: (context, expandedIndex, _) {
              final expanded =
                  expandedIndex != null && expandedIndex < visible.length
                  ? expandedIndex
                  : null;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SizedBox(height: FgSpacing.gap),
                  for (var i = 0; i < visible.length; i++) ...[
                    if (i > 0) const SizedBox(height: FgSpacing.gap),
                    _reviewEntry(reviews, visible, i, expanded == i),
                  ],
                ],
              );
            },
          );
        },
      );

  Widget _reviewEntry(
    List<ReviewItem> allReviews,
    List<ReviewItem> visible,
    int index,
    bool isExpanded,
  ) {
    // 收起态仍按「一人一卡」显示（本体优先）；展开态用完整列表，
    // 才能在同一人的本体 / DLC 评测之间切换。
    final item = visible[index];
    // 所有测评卡都可展开。玻璃层不放提示条：它只负责撑出与内容层同高的玻璃底。
    final hint = widget.glassOnly
        ? null
        : _ReviewHint(onTap: () => widget.onToggle(index));
    final cardKey = widget.keyFor(index);

    // 同一张卡片自身变长/变短：AnimatedSize 测高补间，日程卡同款参数。
    Widget card = AnimatedSize(
      duration: FgMotion.of(280),
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: isExpanded
          ? ValueListenableBuilder<int>(
              valueListenable: widget.activeTab,
              builder: (context, tabIndex, _) {
                // 切换器索引指向完整评测列表；若数据刷新后索引失效或落到
                // 别的评论人身上，回退到当前卡片对应的那条本体评测。
                var selected = tabIndex;
                if (selected < 0 ||
                    selected >= allReviews.length ||
                    allReviews[selected].reviewer != item.reviewer) {
                  final fallback = allReviews.indexWhere(
                    (review) => review.id == item.id,
                  );
                  selected = fallback < 0 ? 0 : fallback;
                }
                return _reviewExpandedCard(
                  allReviews,
                  selected,
                  hint,
                  widget.glassOnly,
                  widget.viewportHeight,
                  widget.bodyController,
                  (next) {
                    widget.activeTab.value = next;
                    if (widget.bodyController.hasClients) {
                      widget.bodyController.jumpTo(0);
                    }
                  },
                );
              },
            )
          : _reviewCollapsedCard(item, hint, widget.glassOnly),
    );
    if (!widget.glassOnly) card = KeyedSubtree(key: cardKey, child: card);
    return card;
  }
}

/// 收起态测评卡：正文最多 5 行；提示条叠在卡片底部已有的 1 间距内，
/// 因此卡片高度与上方内容对齐完全不变。
Widget _reviewCollapsedCard(ReviewItem item, Widget? hint, bool glassOnly) {
  final body = _reviewCardBody(item);
  if (glassOnly) {
    return StoreDetailCard(child: Opacity(opacity: 0, child: body));
  }
  if (hint == null) return body;
  return Stack(
    children: [
      body,
      Positioned(
        left: 0,
        right: 0,
        bottom: 0,
        height: FgSpacing.gap,
        child: hint,
      ),
    ],
  );
}

/// 切换器页签文字：只标来源（本体 / 具体 DLC 名），同一个评论人的评测才
/// 会出现在同一组切换器里，不需要重复用户名。DLC 名字优先取商品详情页
/// 左列的购买卡名称，保证与左列完全一致。
String storeReviewTabLabel(ReviewItem item) {
  final source = item.source.trim();
  if (source.isEmpty || source == '本体') return '本体';
  for (final dlc in StoreDetailData.dlcs.value) {
    if (dlc.versionName == source) return dlc.versionName;
  }
  return source;
}

/// 展开态测评卡：与收起态同一位置的卡片，只把高度补间到整列视口，
/// 用户名下面一行是评测切换器（与商店左上角页签同款），全文在卡内独立滚动。
Widget _reviewExpandedCard(
  List<ReviewItem> reviews,
  int index,
  Widget? hint,
  bool glassOnly,
  double viewportHeight,
  FgScrollController bodyController,
  ValueChanged<int> onSwitch,
) {
  final item = reviews[index];
  final head = storeReviewHeadRow(item);
  // 切换器只在「同一个评论人」的本体 / DLC 评测之间切换，不跨评论人。
  // 顺序固定：本体永远第一；多个 DLC 按商品详情页左列的 DLC 顺序排列，
  // 不随分数或文本排序变化。左列没出现的来源排在最后并保留评测列表顺序。
  final samePersonMain = <ReviewItem>[
    for (final review in reviews)
      if (review.reviewer == item.reviewer &&
          (review.source.isEmpty || review.source == '本体'))
        review,
  ];
  final samePersonDlc = <ReviewItem>[
    for (final review in reviews)
      if (review.reviewer == item.reviewer &&
          review.source.isNotEmpty &&
          review.source != '本体')
        review,
  ];
  final dlcOrder = <String, int>{
    for (var i = 0; i < StoreDetailData.dlcs.value.length; i++)
      StoreDetailData.dlcs.value[i].versionName: i,
  };
  final reviewOrder = <int, int>{
    for (var i = 0; i < reviews.length; i++) reviews[i].id: i,
  };
  samePersonDlc.sort((a, b) {
    final aDlc = dlcOrder[a.source] ?? (1 << 30);
    final bDlc = dlcOrder[b.source] ?? (1 << 30);
    if (aDlc != bDlc) return aDlc.compareTo(bDlc);
    return (reviewOrder[a.id] ?? (1 << 30)).compareTo(
      reviewOrder[b.id] ?? (1 << 30),
    );
  });
  final samePerson = <ReviewItem>[...samePersonMain, ...samePersonDlc];
  final localIndex = samePerson.indexWhere((review) => review.id == item.id);
  // 玻璃层与内容层各自创建一个滚动视图；若共用 bodyController，Flutter 会
  // 拒绝同一个 ScrollController 同时 attach 到多个 ScrollPosition，展开态
  // 卡内文字因此无法滚动。玻璃层只做透明占位、不接受指针，用内部控制器即可。
  final scroll = FgScrollFade(
    controller: glassOnly ? null : bodyController,
    builder: (controller) => ClipRect(
      child: SingleChildScrollView(
        controller: controller,
        physics: glassOnly
            ? const NeverScrollableScrollPhysics()
            : const FgScrollPhysics(),
        child: item.text.isEmpty
            ? const SizedBox.shrink()
            : RichText(
                strutStyle: storeReviewStrut(),
                text: TextSpan(
                  children: bodyEmojiSpans(
                    _reviewExpandedText(item.text),
                    storeReviewTextStyle(),
                  ),
                ),
              ),
      ),
    ),
  );
  final body = SizedBox(
    height: viewportHeight,
    child: Padding(
      padding: const EdgeInsets.all(FgSpacing.gap),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          head,
          if (samePerson.length > 1) ...[
            const SizedBox(height: FgSpacing.gap * 0.5),
            _ReviewTabs(
              labels: [
                for (final review in samePerson) storeReviewTabLabel(review),
              ],
              selected: localIndex < 0 ? 0 : localIndex,
              onChanged: (next) {
                final picked = samePerson[next.clamp(0, samePerson.length - 1)];
                final globalIndex = reviews.indexWhere(
                  (review) => review.id == picked.id,
                );
                if (globalIndex >= 0) onSwitch(globalIndex);
              },
            ),
          ],
          if (item.text.isNotEmpty) const SizedBox(height: FgSpacing.gap * 0.5),
          Expanded(child: scroll),
          const SizedBox(height: FgSpacing.gap),
        ],
      ),
    ),
  );
  if (glassOnly) {
    return StoreDetailCard(child: Opacity(opacity: 0, child: body));
  }
  if (hint == null) return body;
  return Stack(
    children: [
      body,
      Positioned(
        left: 0,
        right: 0,
        bottom: 0,
        height: FgSpacing.gap,
        child: hint,
      ),
    ],
  );
}

/// 单条测评卡片内容：顶部一行「左上角用户名 + 右上角裸分数」，下方正文最多 5 行省略。
Widget _reviewCardBody(ReviewItem item) {
  final head = storeReviewHeadRow(item);
  return Padding(
    padding: const EdgeInsets.all(FgSpacing.gap),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        head,
        if (item.text.isNotEmpty) ...[
          const SizedBox(height: FgSpacing.gap * 0.5),
          RichText(
            strutStyle: storeReviewStrut(),
            maxLines: _reviewMaxLines,
            overflow: TextOverflow.ellipsis,
            text: TextSpan(
              children: bodyEmojiSpans(item.text, storeReviewTextStyle()),
            ),
          ),
        ],
      ],
    ),
  );
}

/// 展开卡内的评测切换器：格式照抄商店卡片左上角的页签——文字细体小字号，
/// 选中粉色，1.5px 粉色下划线按真实文字宽度 180ms 平滑移动。DLC 多时横向
/// 拖动；只有一条评测时不显示。
class _ReviewTabs extends StatefulWidget {
  const _ReviewTabs({
    required this.labels,
    required this.selected,
    required this.onChanged,
  });

  final List<String> labels;
  final int selected;
  final ValueChanged<int> onChanged;

  @override
  State<_ReviewTabs> createState() => _ReviewTabsState();
}

class _ReviewTabsState extends State<_ReviewTabs> {
  final FgScrollController _scroll = FgScrollController();
  int _lastIndex = 0;

  static const double _underlineHeight = 1.5;
  static const double _rowHeight = FgGrid.cell * 1.2;
  static const double _underlineTop = _rowHeight / 2 + FgType.small * 0.6 + 2;

  static double _measure(String label) {
    final painter = TextPainter(
      text: TextSpan(
        text: label,
        style: FgText.regular(fontSize: FgType.small),
      ),
      maxLines: 1,
      textDirection: TextDirection.ltr,
    )..layout();
    return painter.width;
  }

  @override
  void initState() {
    super.initState();
    _lastIndex = widget.selected.clamp(0, widget.labels.length - 1);
  }

  @override
  void didUpdateWidget(covariant _ReviewTabs oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.selected != oldWidget.selected &&
        widget.selected >= 0 &&
        widget.selected < widget.labels.length) {
      _lastIndex = widget.selected;
      _ensureVisible(widget.selected);
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _ensureVisible(int index) {
    final widths = [for (final label in widget.labels) _measure(label)];
    var left = 0.0;
    for (var i = 0; i < index; i++) {
      left += widths[i] + FgSpacing.gap;
    }
    final right = left + widths[index];
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final position = _scroll.position;
      final offset = position.pixels;
      final viewport = position.viewportDimension;
      final max = position.maxScrollExtent;
      if (left < offset) {
        _scroll.animateTo(
          left.clamp(0.0, max),
          duration: FgMotion.of(180),
          curve: Curves.easeOutCubic,
        );
      } else if (right > offset + viewport) {
        _scroll.animateTo(
          (right - viewport).clamp(0.0, max),
          duration: FgMotion.of(180),
          curve: Curves.easeOutCubic,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    if (widget.labels.length <= 1) return const SizedBox.shrink();
    final widths = [for (final label in widget.labels) _measure(label)];
    final index = widget.selected >= 0 && widget.selected < widths.length
        ? widget.selected
        : -1;
    final underlineIndex = index >= 0 ? index : _lastIndex;
    var underlineLeft = 0.0;
    for (var i = 0; i < underlineIndex; i++) {
      underlineLeft += widths[i] + FgSpacing.gap;
    }
    final totalWidth =
        widths.fold<double>(0.0, (sum, width) => sum + width) +
        FgSpacing.gap * (widths.length - 1);
    return SizedBox(
      height: _rowHeight,
      child: SingleChildScrollView(
        controller: _scroll,
        scrollDirection: Axis.horizontal,
        physics: const FgScrollPhysics(),
        child: SizedBox(
          width: totalWidth,
          height: _rowHeight,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  for (var i = 0; i < widget.labels.length; i++) ...[
                    if (i > 0) const SizedBox(width: FgSpacing.gap),
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => widget.onChanged(i),
                      child: MouseRegion(
                        cursor: SystemMouseCursors.click,
                        child: SizedBox(
                          width: widths[i],
                          height: _rowHeight,
                          child: AnimatedDefaultTextStyle(
                            duration: FgMotion.of(180),
                            curve: Curves.easeOutCubic,
                            style: FgText.regular(
                              fontSize: FgType.small,
                              color: i == index ? Palette.accent : Palette.text,
                            ),
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: Text(
                                widget.labels[i],
                                maxLines: 1,
                                marquee: false,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              AnimatedPositioned(
                duration: FgMotion.of(180),
                curve: Curves.easeOutCubic,
                left: underlineLeft,
                top: _underlineTop,
                width: widths[underlineIndex],
                height: _underlineHeight,
                child: const DecoratedBox(
                  decoration: BoxDecoration(color: Palette.accent),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 测评展开指示条：与库存页成就卡提示胶囊同款，整条底部间距为热区。
class _ReviewHint extends StatefulWidget {
  const _ReviewHint({required this.onTap});

  final VoidCallback onTap;

  @override
  State<_ReviewHint> createState() => _ReviewHintState();
}

class _ReviewHintState extends State<_ReviewHint> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    const height = FgGrid.cell * 0.1;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: Center(
          child: AnimatedContainer(
            duration: FgMotion.of(150),
            curve: Curves.easeOutCubic,
            width: FgGrid.cell * 2,
            height: height,
            decoration: BoxDecoration(
              color: _hovered ? Palette.accent : Palette.muted,
              borderRadius: BorderRadius.circular(height / 2),
            ),
          ),
        ),
      ),
    );
  }
}
