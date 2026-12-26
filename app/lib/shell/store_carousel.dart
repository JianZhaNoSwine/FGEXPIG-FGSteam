import 'dart:async';

import '../activities/activity_cache.dart';
import '../activities/activity_catalog.dart';
import '../activities/map_store.dart';
import '../help/image_preloader.dart';
import '../activities/store_carousel_store.dart';
import '../theme/fg_ui.dart';
import '../theme/grid.dart';
import '../theme/palette.dart';
import '../theme/spacing.dart';
import '../theme/typography.dart';
import 'store_product_grid.dart' show StorePriceTag, storeActivityOwned;

/// 轮播与网格缩略图共用的可查找 key。详情页期间列表被卸载，返回时好友卡
/// 尺寸可能已经改变，必须等列表重建后按 key 读回图片的当前位置，
/// 不能用进入详情时缓存的旧矩形。
abstract final class StoreArtKeys {
  static final Map<String, GlobalKey> _keys = <String, GlobalKey>{};

  static GlobalKey carousel(String id) =>
      _keys.putIfAbsent('carousel:$id', () => GlobalKey());

  static GlobalKey grid(String id) =>
      _keys.putIfAbsent('grid:$id', () => GlobalKey());

  static Rect? rectOf(GlobalKey key) {
    final render = key.currentContext?.findRenderObject();
    if (render is! RenderBox || !render.hasSize) return null;
    return globalBoxRect(render);
  }
}

/// 从轮播或网格进入商品详情页时源图片的画面信息，供一镜到底动画使用。
class StoreDetailOrigin {
  const StoreDetailOrigin({
    required this.rect,
    required this.image,
    required this.artKey,
    this.sourceMask = 0,
  });

  /// 进入详情时源图片在屏幕上的矩形（全局坐标），仅作兜底。
  final Rect rect;

  /// 源图片正在使用的 provider，保证动画起点画面完全连续。
  final ImageProvider image;

  /// 列表重建后按此 key 取回图片当前位置（好友卡尺寸变化会移动卡片）。
  final GlobalKey artKey;

  /// 源图片自身已有的黑色遮罩比例：轮播图上叠了 0x30 黑，
  /// 一镜到底起点要带着它，否则动画第一帧会突然变亮。
  final double sourceMask;
}

/// 首页轮播 / 活动网格点开商品详情的回调。
typedef StoreDetailOpened = void Function(String id, StoreDetailOrigin origin);

/// 旧客户端商店轮播：一组连续滑过的卡片，中间是完整大卡（左 16:9 图 + 右信息区），
/// 两侧是只露图片的预览卡；5 秒自动前进，箭头、侧卡与底部刻度都可跳转。
/// 图片只走本地缓存，名称/价格由 [StoreCarouselStore] 从云端实时读取。
class StoreCarousel extends StatefulWidget {
  const StoreCarousel({super.key, required this.onOpenDetail});

  /// 点中央卡进入对应活动的商品详情页，并带上源图片位置。
  final StoreDetailOpened onOpenDetail;

  @override
  State<StoreCarousel> createState() => _StoreCarouselState();
}

class _StoreCarouselState extends State<StoreCarousel>
    with TickerProviderStateMixin {
  static const double _slideSeconds = 0.5;

  late final AnimationController _slide = AnimationController(
    vsync: this,
    duration: Duration(milliseconds: (_slideSeconds * 1000).round()),
  );

  Timer? _timer;

  /// 动画每帧都会重建卡片：图片 provider 按 id 缓存，避免重复同步探测磁盘。
  final Map<String, ImageProvider> _wallpapers = <String, ImageProvider>{};
  final Map<String, ImageProvider> _logos = <String, ImageProvider>{};

  ImageProvider _wallpaper(String id) => _wallpapers.putIfAbsent(
    id,
    () => ActivityCache.provider(ActivityCatalog.wallpaper(id)),
  );

  ImageProvider _logo(String id) => _logos.putIfAbsent(
    id,
    () => ActivityCache.provider(ActivityCatalog.logo(id)),
  );

  /// 当前正在显示的连续位置（动画中的插值）。
  int _index = 0;
  int _from = 0;
  double _pos = 0;
  double _fromPos = 0;

  /// 上一次的目标位置。连续快速点击时必须从这里累加，
  /// 不能从当前插值位置累加，否则每次点击都会丢掉剩余行程，卡片逐渐错位。
  double _toPos = 0;

  @override
  void initState() {
    super.initState();
    // 从共享状态恢复上次停在哪里：商店页是条件渲染，切走再回来 State 会重建，
    // 若从 0 开始就会无动画地跳回第一张。
    _index = StoreCarouselStore.carouselIndex;
    _from = _index;
    // 无条件吸附到目标整数卡位：共享位置由动画每帧写回，切页 / 进详情 /
    // 进搜索打断动画时会停在插值中间态；拿它当重建起点会让中央卡偏出正中、
    // 侧卡露出面板。重挂载后动画本就不续播，落到目标卡位才正确。
    // 这样不再依赖散落的标志位，杜绝遗漏路径导致的错位。
    _pos = _index.toDouble();
    _fromPos = _pos;
    _toPos = _pos;
    StoreCarouselStore.carouselPosition = _pos;
    // 指示器激活条宽度由 _eased 决定；控制器初始停在 0 会让首帧窄条与其他
    // 等宽（看起来「不对」），要等第一次滑动后才变宽。直接置终值，首帧即正常。
    _slide.value = 1;
    _restartTimer();
    // 数据可能晚于本组件挂载：监听 items 到位后立即预热当前卡，避免首次加载。
    StoreCarouselStore.items.addListener(_precacheVisible);
    _precacheVisible();
  }

  /// 首帧前定向解码当前卡（含两侧预取）的壁纸与 logo：
  /// 批量预热的长序列可能因开屏 context 销毁而漏掉这些图，这里用持久化配置补齐，
  /// 保证轮播中间大图首次即命中 imageCache，不再出现「先空后加载」。
  void _precacheVisible() {
    final config = ImagePreloader.config;
    if (config == null) return;
    final items = StoreCarouselStore.items.value;
    if (items.isEmpty) return;
    final count = items.length;
    final urls = <String>[];
    for (final delta in <int>[0, -1, 1]) {
      final i = (_index + delta + count) % count;
      urls
        ..add(ActivityCatalog.wallpaper(items[i].id))
        ..add(ActivityCatalog.logo(items[i].id));
    }
    unawaited(ImagePreloader.precacheUrls(urls, config));
  }

  @override
  void dispose() {
    StoreCarouselStore.items.removeListener(_precacheVisible);
    _timer?.cancel();
    // 任何路径卸载轮播（切页签 / 进搜索 / 进详情 / 愿望单 / 购物车 / 回首页）
    // 都可能打断滑动动画，使共享位置停在插值中间态；这里无条件吸附到目标整数卡位，
    // 保证下次挂载时中央卡严格居中、侧卡不露信息面板，且不依赖调用方逐一设置 snap 标志。
    StoreCarouselStore.carouselPosition = _index.toDouble();
    _slide.dispose();
    super.dispose();
  }

  double get _eased => Curves.easeOutCubic.transform(_slide.value);

  double get _currentPos => _fromPos + (_toPos - _fromPos) * _eased;

  void _restartTimer() {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 5), (_) => _advance(1));
  }

  /// 走环上最短路径，避免从最后一张回第一张时整条卡带倒着滑回去。
  void _advance(int steps) {
    final count = StoreCarouselStore.items.value.length;
    if (count < 2 || steps == 0) return;
    _pos = _currentPos;
    var delta = steps;
    if (delta > count ~/ 2) delta -= count;
    if (delta < -(count ~/ 2)) delta += count;
    final next = (_index + steps) % count;
    _from = _index;
    _fromPos = _pos;
    // 关键：目标基于上一次目标累加，动画只负责从当前可见位置平滑追上目标。
    _toPos = _toPos + delta;
    _index = next;
    _slide.forward(from: 0);
    _restartTimer();
  }

  void _jumpTo(int index) {
    final count = StoreCarouselStore.items.value.length;
    if (count < 2 || index == _index) return;
    _advance((index - _index + count) % count);
  }

  @override
  Widget build(BuildContext context) =>
      ValueListenableBuilder<List<StoreCarouselItem>>(
        valueListenable: StoreCarouselStore.items,
        builder: (context, items, _) {
          if (items.isEmpty) return const SizedBox.shrink();
          final count = items.length;
          return LayoutBuilder(
            builder: (context, constraints) {
              final full = constraints.maxWidth;
              final multi = count > 1;
              final gap = FgSpacing.gap;
              final centerWidth = multi ? full * 0.62 : full;
              final sideWidth = multi
                  ? ((full - centerWidth) / 2 - gap).clamp(48.0, full)
                  : 0.0;
              // 与横幅同档高度：小窗 6 格 / 大窗 9 格，不再按宽度比例。
              final cardHeight = constraints.maxWidth >= FgGrid.cell * 28
                  ? FgGrid.cell * 9
                  : FgGrid.cell * 6;
              // 左右预览卡：小窗 4 格 / 大窗 6 格。
              final sideHeight = constraints.maxWidth >= FgGrid.cell * 28
                  ? FgGrid.cell * 6
                  : FgGrid.cell * 4;
              final step = centerWidth / 2 + gap + sideWidth / 2;
              const arrowWidth = 40.0;
              final double arrowInset = (sideWidth - gap * 0.5 - arrowWidth)
                  .clamp(0.0, full)
                  .toDouble();

              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    height: cardHeight,
                    child: AnimatedBuilder(
                      animation: _slide,
                      builder: (context, _) {
                        final pos = _currentPos;
                        // 每帧写回：离开商店页时即使动画未完成，也能从当前
                        // 插值位置恢复，而不是跳到某个整数卡位。
                        StoreCarouselStore.carouselPosition = pos;
                        StoreCarouselStore.carouselIndex = _index;
                        final first = (pos - 1.45).floor();
                        final last = (pos + 1.45).ceil();
                        final slots = <({double d, int index})>{};
                        for (var slot = first; slot <= last; slot++) {
                          final d = slot - pos;
                          if (d.abs() > 1.45) continue;
                          slots.add((
                            d: d,
                            index: ((slot % count) + count) % count,
                          ));
                        }
                        final ordered = slots.toList()
                          ..sort((a, b) => b.d.abs().compareTo(a.d.abs()));
                        return Stack(
                          clipBehavior: Clip.hardEdge,
                          children: [
                            for (final slot in ordered)
                              _CarouselCard(
                                item: items[slot.index],
                                wallpaper: _wallpaper(items[slot.index].id),
                                logo: _logo(items[slot.index].id),
                                d: slot.d,
                                fullWidth: full,
                                centerWidth: centerWidth,
                                sideWidth: sideWidth,
                                cardHeight: cardHeight,
                                sideHeight: sideHeight,
                                step: step,
                                onTap: (origin) {
                                  if (slot.d < -0.5) {
                                    _advance(-1);
                                  } else if (slot.d > 0.5) {
                                    _advance(1);
                                  } else {
                                    widget.onOpenDetail(
                                      items[slot.index].id,
                                      origin,
                                    );
                                  }
                                },
                              ),
                            if (multi) ...[
                              _Arrow(
                                left: arrowInset,
                                top: cardHeight / 2 - 32,
                                icon: Icons.chevron_left,
                                onTap: () => _advance(-1),
                              ),
                              _Arrow(
                                right: arrowInset,
                                top: cardHeight / 2 - 32,
                                icon: Icons.chevron_right,
                                onTap: () => _advance(1),
                              ),
                            ],
                          ],
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: FgSpacing.gap * 0.5),
                  SizedBox(
                    height: FgSpacing.gap * 0.5,
                    child: AnimatedBuilder(
                      animation: _slide,
                      builder: (context, _) {
                        // active 必须在动画 builder 内取：_index 在非 ValueListenable
                        // 重建时变化，固定在外层会让指示条永远停在第一格。
                        final active = _index % count;
                        final eased = _eased;
                        final widths = [
                          for (var i = 0; i < count; i++)
                            if (i == active)
                              8.0 + 10.0 * eased
                            else if (_slide.isAnimating && i == _from % count)
                              18.0 - 10.0 * eased
                            else
                              8.0,
                        ];
                        final total =
                            widths.fold<double>(0, (sum, w) => sum + w) +
                            6.0 * (count - 1);
                        var x = (full - total) / 2;
                        final bars = <Widget>[];
                        for (var i = 0; i < count; i++) {
                          bars.add(
                            Positioned(
                              left: x,
                              top: 0,
                              width: widths[i],
                              height: FgSpacing.gap * 0.5,
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: () => _jumpTo(i),
                                child: Container(
                                  width: double.infinity,
                                  height: 4,
                                  decoration: BoxDecoration(
                                    color: i == active
                                        ? Palette.accent
                                        : Palette.muted,
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                ),
                              ),
                            ),
                          );
                          x += widths[i] + 6;
                        }
                        return Stack(children: bars);
                      },
                    ),
                  ),
                ],
              );
            },
          );
        },
      );
}

/// 按到中心的距离连续形变：宽度、高度、位置、图片区与信息面板同步过渡。
class _CarouselCard extends StatefulWidget {
  const _CarouselCard({
    required this.item,
    required this.wallpaper,
    required this.logo,
    required this.d,
    required this.fullWidth,
    required this.centerWidth,
    required this.sideWidth,
    required this.cardHeight,
    required this.sideHeight,
    required this.step,
    required this.onTap,
  });

  final StoreCarouselItem item;
  final ImageProvider wallpaper;
  final ImageProvider logo;
  final double d;
  final double fullWidth;
  final double centerWidth;
  final double sideWidth;
  final double cardHeight;
  final double sideHeight;
  final double step;
  final ValueChanged<StoreDetailOrigin> onTap;

  @override
  State<_CarouselCard> createState() => _CarouselCardState();
}

class _CarouselCardState extends State<_CarouselCard> {
  bool _hover = false;

  /// 图片区独立取矩形：中央卡只有左侧 3:2 区域是壁纸，右侧是信息面板；
  /// 一镜到底必须从图片本身放大，而不是整张卡片。
  /// 用按 id 共享的 key，返回时列表重建也能找到同一张图的新位置。
  GlobalKey get _artKey => StoreArtKeys.carousel(widget.item.id);

  StoreDetailOrigin _origin() {
    final render = _artKey.currentContext?.findRenderObject();
    final rect = (render is RenderBox && render.hasSize)
        ? globalBoxRect(render)
        : Rect.zero;
    return StoreDetailOrigin(
      rect: rect,
      image: widget.wallpaper,
      artKey: _artKey,
      sourceMask: 0x30 / 0xFF,
    );
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final d = widget.d;
    final u = d.abs().clamp(0.0, 1.0);
    final width =
        widget.centerWidth + (widget.sideWidth - widget.centerWidth) * u;
    final height =
        widget.cardHeight + (widget.sideHeight - widget.cardHeight) * u;
    final centerX = widget.fullWidth / 2 + d * widget.step;
    final panelFactor = 1 - u;

    // 中央卡左侧图片区严格 3:2；两侧预览没有信息区，整卡都是图片。
    final artRatioWidth = height * 3 / 2;
    final panelWidth = (width - artRatioWidth).clamp(0.0, width) * panelFactor;
    final artWidth = width - panelWidth;

    // 靠中心一侧始终圆角；朝页面外侧的两角随远离中心收敛为直角。
    // 中央卡 u=0 时两侧同为圆角，整体仍是原样。
    final outerRadius = Radius.circular(StoreCardRadius.value * panelFactor);
    final innerRadius = Radius.circular(StoreCardRadius.value);
    final corners = d <= 0
        ? BorderRadius.only(
            topLeft: outerRadius,
            bottomLeft: outerRadius,
            topRight: innerRadius,
            bottomRight: innerRadius,
          )
        : BorderRadius.only(
            topLeft: innerRadius,
            bottomLeft: innerRadius,
            topRight: outerRadius,
            bottomRight: outerRadius,
          );
    // 外侧 65% 宽度渐隐到透明，替代硬裁剪边。
    final card = ClipRRect(
      borderRadius: corners,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned(
            key: _artKey,
            left: 0,
            top: 0,
            width: artWidth,
            height: height,
            child: Image(
              image: widget.wallpaper,
              fit: BoxFit.cover,
              gaplessPlayback: true,
            ),
          ),
          Positioned(
            left: 0,
            top: 0,
            width: artWidth,
            height: height,
            child: const DecoratedBox(
              decoration: BoxDecoration(color: Color(0x30000000)),
            ),
          ),
          if (panelWidth > 1)
            Positioned(
              left: artWidth,
              top: 0,
              bottom: 0,
              width: panelWidth,
              child: Opacity(
                opacity: panelFactor,
                child: StoreCarouselPanel(item: item, logo: widget.logo),
              ),
            ),
          // 中央卡与网格卡片同样 hover 提亮；侧卡只负责切换，不加提亮。
          if (_hover && u <= 0.5)
            const Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(color: Color(0x14FFFFFF)),
              ),
            ),
        ],
      ),
    );
    final Widget visible = u <= 0
        ? card
        : ShaderMask(
            blendMode: BlendMode.dstIn,
            shaderCallback: (bounds) => LinearGradient(
              begin: d < 0 ? Alignment.centerLeft : Alignment.centerRight,
              end: d < 0 ? Alignment.centerRight : Alignment.centerLeft,
              colors: const [Colors.transparent, Colors.white, Colors.white],
              stops: [0.0, 0.65 * u, 1.0],
            ).createShader(bounds),
            child: card,
          );
    return Positioned(
      left: centerX - width / 2,
      top: (widget.cardHeight - height) / 2,
      width: width,
      height: height,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => widget.onTap(_origin()),
          child: visible,
        ),
      ),
    );
  }
}

/// 中心卡右侧信息区：上半 logo 完全居中，下半活动名左上、价格右下。
/// 面板只用淡白玻璃色，与搜索框同色，且区域下面不铺壁纸。
class StoreCarouselPanel extends StatelessWidget {
  const StoreCarouselPanel({required this.item, required this.logo});

  final StoreCarouselItem item;
  final ImageProvider logo;

  /// 统一以中文数据名作 i18n key，交给自定义 Text 翻成当前语言；
  /// 非中文语言不再改取 englishName，否则日文页会显示英文活动名。
  static String _localizedName(StoreCarouselItem item) =>
      item.name.isNotEmpty ? item.name : item.englishName;

  /// 名称不手动插入换行；由 Text 按固定宽度自然折行，最多 2 行后省略。
  static String _displayName(StoreCarouselItem item) => _localizedName(item);

  @override
  Widget build(BuildContext context) {
    final pad = FgSpacing.gap * 0.75;
    return DecoratedBox(
      decoration: const BoxDecoration(color: Palette.chatWhiteGlass),
      child: Padding(
        padding: EdgeInsets.all(pad),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            final height = constraints.maxHeight;
            final upperHeight = height * 0.5;
            final textStyle = FgText.regular(
              fontSize: FgType.small,
              color: Palette.text,
            );
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: width,
                  height: upperHeight,
                  child: Padding(
                    padding: const EdgeInsets.all(FgSpacing.gap),
                    child: SizedBox.expand(
                      child: Image(
                        image: logo,
                        fit: BoxFit.contain,
                        gaplessPlayback: true,
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _displayName(item),
                        maxLines: 2,
                        softWrap: true,
                        marquee: false,
                        overflow: TextOverflow.ellipsis,
                        style: textStyle,
                      ),
                      const Spacer(),
                      // 只有打折项用高价签（原价划线在上、现价在下）；
                      // 未打折用普通价签，保持右下对齐。已拥有按库存显示 OWNED。
                      Align(
                        alignment: Alignment.centerRight,
                        child: ValueListenableBuilder<int>(
                          valueListenable: MapStore.revision,
                          builder: (context, _, _) => StorePriceTag(
                            price: item.price,
                            discountPercent: item.discountPercent,
                            owned: storeActivityOwned(item.id),
                            tall:
                                item.discountPercent != null &&
                                item.discountPercent! > 0 &&
                                item.discountPercent! < 100,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// 轮播圆角与商店卡一致；独立常量避免循环 import。
abstract final class StoreCardRadius {
  static const double value = 12;
}

/// 左右切换箭头：黑玻璃底 + 白色 chevron，hover 提亮。
class _Arrow extends StatefulWidget {
  const _Arrow({
    this.left,
    this.right,
    required this.top,
    required this.icon,
    required this.onTap,
  });

  final double? left;
  final double? right;
  final double top;
  final IconData icon;
  final VoidCallback onTap;

  @override
  State<_Arrow> createState() => _ArrowState();
}

class _ArrowState extends State<_Arrow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) => Positioned(
    left: widget.left,
    right: widget.right,
    top: widget.top,
    width: 40,
    height: 64,
    child: MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: _hover ? const Color(0xA5000000) : const Color(0x73000000),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Icon(
            widget.icon,
            color: _hover ? Colors.white : const Color(0xDCFFFFFF),
            size: 28,
          ),
        ),
      ),
    ),
  );
}
