import 'dart:async';

import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../account/wishlist_store.dart';
import '../activities/price_history_store.dart';
import '../activities/activity_cache.dart';
import '../activities/activity_catalog.dart';
import '../activities/store_carousel_store.dart';
import '../activities/store_detail_data.dart';
import '../activities/store_banner_store.dart';
import '../help/app_time.dart';
import '../i18n/i18n.dart';
import '../theme/design_svg_icon.dart';
import '../theme/fade_edge.dart';
import '../theme/fg_ui.dart';
import '../theme/grid.dart';
import '../theme/motion.dart';
import '../theme/fade_switch.dart';
import '../theme/palette.dart';
import '../theme/scroll_behavior.dart';
import '../theme/spacing.dart';
import '../theme/typography.dart';
import 'glass_button.dart' show kPinkGlassSettings, kWhiteGlassSettings;
import 'nav_history.dart';
import 'level_bar.dart';
import 'store_banner.dart';
import 'store_calendar_page.dart';
import 'store_carousel.dart';
import 'store_cart_page.dart';
import 'store_detail_page.dart';
import 'store_discount_page.dart';
import 'store_hot_page.dart';
import 'store_product_grid.dart';
import 'store_search.dart';
import 'store_wishlist_page.dart';

/// 热销榜/折扣与活动页顶栏中间的刷新倒计时。
/// [settleDays] 为每月结算日：热销榜 1/8/16/24，折扣与活动 1/16。
/// 自带每秒定时器，只重建自身，不影响整张商店卡片。
class _RefreshCountdown extends StatefulWidget {
  const _RefreshCountdown({required this.settleDays});

  /// 每月固定结算日（已升序）。
  final List<int> settleDays;

  @override
  State<_RefreshCountdown> createState() => _RefreshCountdownState();
}

class _RefreshCountdownState extends State<_RefreshCountdown> {
  Timer? _timer;
  DateTime _now = DateTime.now();

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() => _now = DateTime.now());
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  /// 下一个结算时刻：业务日（UTC+0 20:00 切换）中的结算日，
  /// 再换算为 Windows 本地时区的实际刷新时刻。
  static DateTime _nextRefresh(DateTime now, List<int> settleDays) {
    final day = AppTime.businessDay(now);
    for (final settleDay in settleDays) {
      if (day.day < settleDay) {
        return AppTime.localStart(DateTime.utc(day.year, day.month, settleDay));
      }
    }
    return AppTime.localStart(
      DateTime.utc(day.year, day.month + 1, settleDays.first),
    );
  }

  @override
  Widget build(BuildContext context) {
    final left = _nextRefresh(_now, widget.settleDays).difference(_now);
    // 单位自适应：值为 0 的天/时不显示，分作为最小单位始终保留。
    final parts = <String>[];
    final days = left.inDays;
    final hours = left.inHours % 24;
    final minutes = left.inMinutes % 60;
    // 只翻译「刷新」两个字，单位用固定缩写：天大写 D，时/分小写 h/m。
    if (days > 0) parts.add('${days}D');
    if (hours > 0) parts.add('${hours}h');
    if (minutes > 0 || parts.isEmpty) parts.add('${minutes}m');
    final label = '${I18n.tr('刷新')}: ${parts.join(' ')}';
    return Center(
      child: Text(
        label,
        translate: false,
        maxLines: 1,
        marquee: false,
        textAlign: TextAlign.center,
        style: FgText.regular(fontSize: FgType.small, color: Palette.muted),
      ),
    );
  }
}

/// 商店页左侧大玻璃卡片。
///
/// 宽度固定：小窗口 23 格、大窗口 32 格，由外层 AppShell 按窗口预设传入，
/// 只需维护两套布局。三种形态：
/// - 好友卡展开（默认）：左侧常规大玻璃卡；
/// - 好友卡最大化：卡片被挤出左边，右边缘距好友卡左边缘 1 间距，露出的部分
///   点任意处按本地偏好还原好友卡并把卡片带回来，卡片内容此时不可交互；
/// - 好友卡收起：最外层玻璃背景淡出隐藏，卡片水平居中于整个 app。
/// 卡片顶部一行：左侧下划线式页签，右侧搜索框 + 两个圆形操作钮，行下分割线；
/// 分割线下方所有页面都是统一的平滑滚动区（规则虚化），首页放 32:9 横幅与轮播。
class StoreCard extends StatefulWidget {
  const StoreCard({
    super.key,
    required this.maximized,
    required this.collapsed,
  });

  /// 好友卡是否最大化：该态下卡片被挤出左边，点击卡片即还原好友卡。
  final bool maximized;

  /// 好友卡是否收起：该态下隐藏大卡片背景并水平居中。
  final bool collapsed;

  static const double radius = 12;

  /// 页签区宽度：至少 9 格；译文更长时按当前语言实测宽度自动加宽，
  /// 保证四个页签完整显示、不省略、不换行。用 getter 随整树重建重新测量。
  static double get unitWidth {
    final measured = tabsContentWidth;
    const minWidth = FgGrid.cell * 9;
    return measured > minWidth ? measured : minWidth;
  }

  /// 页签文字实际占用宽度（不含最小 9 格保底）。倒计时用它作为左边界，
  /// 才能在「页签末端 ↔ 右侧圆钮」的真实空白区居中，而不是被保底宽度推右。
  static double get tabsContentWidth {
    var total = 0.0;
    for (final label in pageLabels) {
      total += _StorePageTabs.measure(label);
    }
    total += FgSpacing.gap * (pageLabels.length - 1);
    return total;
  }

  /// 搜索框宽度：8 格。
  static const double searchWidth = FgGrid.cell * 8;

  /// 行内元素高度：1.2 格，在 1.5 格行内垂直居中。
  static const double rowItemHeight = FgGrid.cell * 1.2;

  /// 页签沿用旧客户端商店页：小字号、左对齐、选中粉色 + 粉色下划线。
  static const List<String> pageLabels = <String>[
    '商店首页',
    '热销榜',
    '折扣与活动',
    '个人日历',
  ];

  /// 两个圆钮各自对应的页面，选中时用半透明粉玻璃与选中胶囊同款。
  static const String wishlistPage = '愿望单';
  static const String cartPage = '购物车';

  /// 点顶栏「商店」胶囊（已在商店页）时回到商店首页。
  static final ValueNotifier<int> homeRevision = ValueNotifier<int>(0);

  static void resetHome() {
    // 点「商店」胶囊回首页也按一次重新进入处理，广告重新随机。
    StoreBannerStore.reselect();
    homeRevision.value++;
  }

  /// 左上角全局返回按钮：商店内部逐层回退——商品详情 → 搜索 →
  /// 愿望单/购物车/其它页签 → 商店首页。已到首页时返回 false，
  /// 交给 AppShell 弹出主页面历史栈。商店卡不自行绘制返回按钮。
  static bool Function()? _backHandler;

  static bool consumeBack() {
    final handler = _backHandler;
    return handler != null && handler();
  }

  /// 商店卡是否已挂载（用于顶栏判断返回按钮是否可点）。
  static bool get hasHandler => _backHandler != null;

  /// 当前商店导航状态快照；AppShell 压栈时读取。未挂载时保留最后一次状态。
  static StoreNav _nav = const StoreNav();
  static StoreNav captureNav() => _nav;

  /// 恢复导航快照：交给当前挂载实例的 _applyNav，未挂载时只更新静态值，
  /// 下次挂载的 initState 会主动读取。
  static void restoreNav(StoreNav nav) {
    _nav = nav;
    _navInstance?.applyNav(nav);
  }

  static _StoreCardState? _navInstance;

  @override
  State<StoreCard> createState() => _StoreCardState();
}

/// 商店列表的滚动位置跨卡片卸载保存。离开商店去其它主页面时 StoreCard 会被
/// 销毁，实例字段一起丢失；这里让详情页返回/历史回退仍能回到原浏览位置。
class _StoreScrollMemory {
  static double? detailReturnOffset;
  static double? listOffset;
  static double searchReturnOffset = 0;
  static String searchText = '';
  static double? wishlistOffset;
  static double? cartOffset;
  static double? upcomingOffset;

  static void clear() {
    detailReturnOffset = null;
    listOffset = null;
    searchReturnOffset = 0;
    searchText = '';
    wishlistOffset = null;
    cartOffset = null;
    upcomingOffset = null;
  }
}

class _StoreCardState extends State<StoreCard>
    with SingleTickerProviderStateMixin {
  final TextEditingController _search = TextEditingController();
  final FocusNode _searchFocus = FocusNode();

  /// 返回商品详情前的列表位置。详情页会把列表卸载，position 重建时通过
  /// restoreOffsetProvider 静默恢复到这里，而不是一律回到最顶上。
  double? _detailReturnOffset;
  double? _restoreListOffset;
  late final FgScrollController _scroll = FgScrollController(
    restoreOffsetProvider: () => _restoreListOffset,
  );

  /// 一镜到底：进入详情时记下源图片，返回时按它缩回原位。
  StoreDetailOrigin? _detailOrigin;
  AnimationController? _transitionController;
  OverlayEntry? _transitionEntry;

  /// 6 个入口互斥：4 个页签 + 愿望单/购物车两个页面。
  String _selectedPage = StoreCard.pageLabels.first;

  /// 当前打开的商品详情页活动 id；null 表示首页列表。
  String? _detailId;

  /// 搜索页是否打开：顶栏搜索图标会平滑延长并居中成搜索框。
  bool _searchOpen = false;
  double _searchReturnOffset = 0;

  /// 搜索/筛选会话：进商品详情时搜索页被卸载，但会话留在这里不被销毁，
  /// 返回后原样恢复搜索词、筛选条件与两列滚动位置；退出搜索页才清除。
  /// 搜索会话同样跨卸载保存：从搜索结果进详情、再切到其它主页面后返回，
  /// 筛选项与结果列进度仍在，不会突然变成空搜索。
  static final StoreSearchSession _sharedSearchSession = StoreSearchSession();
  final StoreSearchSession _searchSession = _sharedSearchSession;

  /// 愿望单 / 购物车 / 日历右列的内部列表各有独立 controller，进详情时
  /// 随页面卸载而销毁。位置保存在这里，重建时由 restoreOffsetProvider 读回，
  /// 避免从商品详情返回后回到列表最上面。
  double? _wishlistOffset;
  double? _cartOffset;
  double? _upcomingOffset;

  late final bool Function() _backCallback = _handleBack;

  /// 由 AppShell 历史回退调用：把本卡恢复到指定导航快照。
  void applyNav(StoreNav nav) {
    if (!mounted) return;
    // 从商品详情返回时走本地返回同款路径：_closeDetail 会倒放一镜到底动画，
    // 并把列表恢复到进入详情前的滚动位置。直接改 _detailId 会同时丢掉两者。
    final leavingDetail = _detailId != null && nav.detailId == null;
    if (leavingDetail) {
      _closeDetail();
      if (_selectedPage != nav.section || _searchOpen != nav.searchOpen) {
        setState(() {
          _selectedPage = nav.section;
          _searchOpen = nav.searchOpen;
        });
      }
      return;
    }
    _removeTransition();
    _detailOrigin = null;
    // 历史回退把当前页重新变回详情时，实例字段可能已因卸载而丢失。
    if (_detailId == null && nav.detailId != null) {
      _detailReturnOffset = _StoreScrollMemory.detailReturnOffset;
    }
    setState(() {
      _selectedPage = nav.section;
      _searchOpen = nav.searchOpen;
      _detailId = nav.detailId;
    });
  }

  @override
  void initState() {
    super.initState();
    StoreCard.homeRevision.addListener(_resetHome);
    StoreCard._backHandler = _backCallback;
    StoreCard._navInstance = this;
    // 先恢复跨卸载保存的浏览位置，再让 FgScrollController 在首帧按 provider
    // 读回；顺序反了会把位置写成 null，详情页返回后只能从头开始。
    _detailReturnOffset = _StoreScrollMemory.detailReturnOffset;
    _restoreListOffset = _StoreScrollMemory.listOffset;
    _searchReturnOffset = _StoreScrollMemory.searchReturnOffset;
    _wishlistOffset = _StoreScrollMemory.wishlistOffset;
    _cartOffset = _StoreScrollMemory.cartOffset;
    _upcomingOffset = _StoreScrollMemory.upcomingOffset;
    _search.text = _StoreScrollMemory.searchText;
    _search.addListener(_rememberSearchText);
    // 挂载时应用可能由历史回退预设的快照（此时本实例尚未 build）。
    applyNav(StoreCard._nav);
    // 列表滚动时同步保存位置：从详情返回后用户又滚到别处，再次进出详情
    // 仍以最后的实际位置为准，而不是停留在进入详情那一刻的旧值。
    _scroll.addListener(_rememberListOffset);
    StoreCarouselStore.load();
    // 每次重新进入商店页都重新随机选一条投放中的广告。
    StoreBannerStore.reselect();
  }

  void _rememberListOffset() {
    if (_detailId != null || _searchOpen || !_scroll.hasClients) return;
    _restoreListOffset = _scroll.position.pixels;
    _StoreScrollMemory.listOffset = _restoreListOffset;
  }

  void _rememberSearchText() {
    _StoreScrollMemory.searchText = _search.text;
  }

  /// 顶栏搜索图标 → 搜索框：同帧切页，位置与宽度由 AnimatedPositioned
  /// 补间到整行正中；返回时完全倒放，并恢复进入前的列表进度。
  void _openSearch() {
    if (_searchOpen) return;
    NavHistory.recordStep();
    if (_scroll.hasClients) {
      _searchReturnOffset = _scroll.position.pixels;
      _StoreScrollMemory.searchReturnOffset = _searchReturnOffset;
    }
    setState(() => _searchOpen = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _searchOpen) _searchFocus.requestFocus();
    });
  }

  void _closeSearch() {
    if (!_searchOpen) return;
    _searchFocus.unfocus();
    // 真正退出搜索页时才清除搜索词、筛选条件与两列滚动进度；
    // 进出商品详情不调用这里，全部原样保留。
    _search.clear();
    _searchSession.reset();
    _restoreListOffset = _searchReturnOffset;
    _StoreScrollMemory.listOffset = _restoreListOffset;
    setState(() => _searchOpen = false);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _scroll.hasClients) {
        _scroll.resetToOffset(_searchReturnOffset);
      }
    });
  }

  void _resetHome() {
    final wasSearch = _searchOpen;
    _search.clear();
    _searchSession.reset();
    _searchFocus.unfocus();
    _searchOpen = false;
    _removeTransition();
    _detailOrigin = null;
    _scroll.resetToOffset(0);
    _detailReturnOffset = null;
    _restoreListOffset = null;
    _StoreScrollMemory.clear();
    _detailId = null;
    if (!wasSearch && _selectedPage == StoreCard.pageLabels.first) return;
    setState(() => _selectedPage = StoreCard.pageLabels.first);
  }

  void _showDetail(String id) {
    if (!mounted) return;
    setState(() => _detailId = id);
  }

  /// 卡片在屏幕上的矩形，即详情页壁纸铺满的目标区域。
  Rect? _cardRect() {
    final render = context.findRenderObject();
    if (render is! RenderBox || !render.hasSize) return null;
    return globalBoxRect(render);
  }

  void _removeTransition() {
    _transitionEntry?.remove();
    _transitionEntry = null;
    _transitionController?.dispose();
    _transitionController = null;
  }

  /// 构建并插入一镜到底覆盖层。动画值 0→1：打开时图片由源矩形放大到整卡，
  /// 返回时 [opening] 为 false，同一段补间完全倒放。
  /// [animation] 也可以是固定值（返回时先用末态接住详情页画面）。
  OverlayEntry _insertImageTransition({
    required StoreDetailOrigin origin,
    required Rect from,
    required Rect to,
    required bool opening,
    required Animation<double> animation,
  }) {
    final entry = OverlayEntry(
      builder: (context) => Positioned.fill(
        child: Container(
          color: Colors.transparent,
          child: AbsorbPointer(
            child: AnimatedBuilder(
              animation: animation,
              builder: (context, _) {
                final t = animation.value;
                final rect = Rect.lerp(from, to, t)!;
                final geometry = opening ? t : 1 - t;
                final radius = 4.0 + (StoreCard.radius - 4.0) * geometry;
                final mask =
                    origin.sourceMask + (1 - origin.sourceMask) * geometry;
                return Stack(
                  fit: StackFit.expand,
                  children: [
                    Positioned.fromRect(
                      rect: rect,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(radius),
                        child: Image(
                          image: origin.image,
                          fit: BoxFit.cover,
                          gaplessPlayback: true,
                        ),
                      ),
                    ),
                    // 与 _StoreDetailBody 完全相同的两层遮罩，末帧无跳变。
                    Positioned.fromRect(
                      rect: rect,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(radius),
                        child: Opacity(
                          opacity: mask,
                          child: const Stack(
                            fit: StackFit.expand,
                            children: [
                              ColoredBox(color: Color(0x33000000)),
                              DecoratedBox(
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    begin: Alignment.topCenter,
                                    end: Alignment.bottomCenter,
                                    colors: [
                                      Color(0x2B000000),
                                      Color(0x6B000000),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
    Overlay.of(context).insert(entry);
    return entry;
  }

  /// 一镜到底：同一张图片从源矩形平滑放大到整卡，遮罩从源图的暗度
  /// 渐变为详情页同款黑幕；返回时完全倒放。
  void _runImageTransition({
    required StoreDetailOrigin origin,
    required Rect from,
    required Rect to,
    required bool opening,
    required VoidCallback onEnd,
  }) {
    _removeTransition();
    final controller = AnimationController(
      vsync: this,
      duration: FgMotion.of(420),
    );
    _transitionController = controller;
    _transitionEntry = _insertImageTransition(
      origin: origin,
      from: from,
      to: to,
      opening: opening,
      animation: CurvedAnimation(
        parent: controller,
        curve: Curves.easeInOutCubic,
      ),
    );
    controller.forward().then((_) {
      onEnd();
      // 等详情/列表先绘制完成再撤掉动画层，避免中间闪一帧旧画面。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _removeTransition();
      });
    });
  }

  void _openDetail(String id, StoreDetailOrigin origin) {
    // 进详情前压栈当前（列表/搜索/愿望单/购物车）状态。
    NavHistory.recordStep();
    _searchFocus.unfocus();
    // 列表此刻仍挂载，先记下用户真正所在的位置；详情卸载列表时不需要
    // 保留恢复目标，返回时再写回，避免愿望单/购物车误用首页的位置。
    if (_scroll.hasClients) _detailReturnOffset = _scroll.position.pixels;
    _StoreScrollMemory.detailReturnOffset = _detailReturnOffset;
    _restoreListOffset = null;
    _StoreScrollMemory.listOffset = null;
    _detailOrigin = origin;
    final target = _cardRect();
    if (target == null || origin.rect.isEmpty || FgMotion.instant) {
      _showDetail(id);
      return;
    }
    _runImageTransition(
      origin: origin,
      from: origin.rect,
      to: target,
      opening: true,
      onEnd: () => _showDetail(id),
    );
  }

  /// 商品详情页左上角的返回：回到进入详情前的商店子页（如热销榜），不是
  /// 固定回商店首页。外壳会同时丢弃详情之后产生的全部历史记录，使下一次
  /// 顶栏全局返回回到该商店子页的上一步。
  void _backFromDetail() {
    if (!mounted || _detailId == null) return;
    // 外壳负责恢复来源快照并同步历史栈；外壳不可用时至少本地关闭详情，
    // 保留当前子页和浏览位置，不再强行跳回商店首页。
    if (!NavHistory.leaveStoreDetail()) _closeDetail();
  }

  void _closeDetail() {
    final returnOffset = _detailReturnOffset ??
        _StoreScrollMemory.detailReturnOffset ??
        _StoreScrollMemory.listOffset ??
        _restoreListOffset;
    _restoreListOffset = returnOffset;
    _StoreScrollMemory.detailReturnOffset = null;
    _StoreScrollMemory.listOffset = returnOffset;
    _detailReturnOffset = null;
    final origin = _detailOrigin;
    _detailOrigin = null;
    if (!mounted) return;
    final target = _cardRect();
    if (origin == null || target == null) {
      setState(() => _detailId = null);
      return;
    }
    // 先用与详情页末帧一致的静态画面接住，再切回列表：否则会先闪一帧
    // 列表、下一帧又突然冒出整卡大图。静态层固定在动画 t=0（整卡+满遮罩）。
    _removeTransition();
    _transitionEntry = _insertImageTransition(
      origin: origin,
      from: target,
      to: origin.rect,
      opening: false,
      animation: const AlwaysStoppedAnimation<double>(0),
    );
    setState(() => _detailId = null);
    // 详情页期间好友卡三态可能已改变，商店卡和缩略图都挪了位置：
    // 等列表重建完成后按共享 key 读回当前矩形，不再用进入前的旧位置。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final current = StoreArtKeys.rectOf(origin.artKey) ?? origin.rect;
      _removeTransition();
      if (current.isEmpty) return;
      _runImageTransition(
        origin: origin,
        from: target,
        to: current,
        opening: false,
        onEnd: () {},
      );
    });
  }

  @override
  void didUpdateWidget(covariant StoreCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.maximized && !oldWidget.maximized) {
      _searchFocus.unfocus();
    }
  }

  @override
  void dispose() {
    StoreCard.homeRevision.removeListener(_resetHome);
    if (identical(StoreCard._backHandler, _backCallback)) {
      StoreCard._backHandler = null;
    }
    if (identical(StoreCard._navInstance, this)) {
      StoreCard._navInstance = null;
    }
    _removeTransition();
    _scroll.removeListener(_rememberListOffset);
    _search.removeListener(_rememberSearchText);
    _searchFocus.dispose();
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 每次构建都把返回处理器指向当前活跃实例。卡片可能因布局重建而重新
    // 挂载，只在 initState 注册会留下指向旧实例的空窗，导致全局返回失效。
    StoreCard._backHandler = _backCallback;
    // 每次构建都把当前子页状态写入静态快照，供 AppShell 压栈捕获。
    StoreCard._nav = StoreNav(
      section: _selectedPage,
      searchOpen: _searchOpen,
      detailId: _detailId,
    );
    // 只有收起态才隐藏外卡背景；最大化不改写 collapsed 偏好，所以从收起直接
    // 进最大化时 collapsed 仍为 true，此时必须照常显示卡片背景。
    final hideBackground = widget.collapsed && !widget.maximized;
    final detail = _detailId != null;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      // 被挤出左边时，卡片整体只是「带我回去」的入口，内部控件全部不接收点击。
      onTap: widget.maximized ? FriendCard.restoreFromMaximized : null,
      child: Stack(
        fit: StackFit.expand,
        children: [
          IgnorePointer(
            ignoring: widget.collapsed,
            // 背景是纯色，玻璃的模糊/折射看不出差别，但 BackdropFilter 会在
            // 好友卡三态移动时每帧重新采样。改成预混好的固定色，视觉一致且
            // 不再触发昂贵的背景采样。
            child: AnimatedContainer(
              duration: FgMotion.of(280),
              curve: Curves.easeOutCubic,
              decoration: BoxDecoration(
                color: hideBackground
                    ? Colors.transparent
                    : const Color(0xFF464649),
                borderRadius: BorderRadius.circular(StoreCard.radius),
              ),
            ),
          ),
          IgnorePointer(
            ignoring: widget.maximized,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(StoreCard.radius),
              child: detail
                  // 详情页壁纸铺满整卡，按钮层四周内 1 间距。
                  ? Stack(
                      fit: StackFit.expand,
                      children: [
                        _StoreDetailBody(activityId: _detailId!),
                        Padding(
                          padding: const EdgeInsets.all(FgSpacing.gap),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              _buildDetailTopRow(),
                              // 返回钮占位 1.5 格、本体 1.2 格居中，下方留 1 间距。
                              const SizedBox(height: FgSpacing.gap),
                              Expanded(
                                child: StoreDetailContent(
                                  key: ValueKey(_detailId!),
                                  activityId: _detailId!,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    )
                  : Padding(
                      padding: const EdgeInsets.all(FgSpacing.gap),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _buildHeaderRow(),
                          // 标签栏（上一行）固定不动；只有标签栏以下的内容区随
                          // 子页/搜索态切换做淡入淡出。详情页走独立分支，不在此列。
                          Expanded(
                            child: FgFadeSwitch(
                              switchKey: _searchOpen ? 'search' : _selectedPage,
                              child: _searchOpen
                                  ? StoreSearch(
                                      query: _search,
                                      session: _searchSession,
                                      onOpenDetail: _openDetail,
                                    )
                                  : LayoutBuilder(
                                      builder: (context, constraints) =>
                                          FgScrollFade(
                                        controller: _scroll,
                                        // 个人日历外层固定不滚、恰好占满视口，
                                        // 浮点误差会让 extentAfter>1 误触发底部虚化。
                                        enabled:
                                            _selectedPage != StoreCard.pageLabels[3],
                                        builder: (controller) => ClipRect(
                                          child: SingleChildScrollView(
                                            controller: controller,
                                            // 愿望单/购物车只有左列网格滚动；外层连带分割线/右列整体锁死。
                                            physics:
                                                _selectedPage ==
                                                        StoreCard.wishlistPage ||
                                                    _selectedPage ==
                                                        StoreCard.cartPage
                                                ? const NeverScrollableScrollPhysics()
                                                : const FgScrollPhysics(),
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.stretch,
                                              children: _buildScrollContent(
                                                constraints.maxHeight,
                                              ),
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
          ),
        ],
      ),
    );
  }

  /// 分割线以下的线性滚动内容。横幅与轮播为空时连同前置间距一起收起，
  /// 不会留下空卡片；热销榜为地图 2 周数据前 9 名，
  /// 折扣页为打折游戏（2+3 张折扣卡 + 普通卡），日历页为 3 个月日历 + 未发行活动，
  /// 愿望单/购物车为空骨架。
  List<Widget> _buildScrollContent(double viewportHeight) {
    final children = <Widget>[];
    // 与 build() 同一口径：只有收起态且非最大化才隐藏外卡背景。
    // 折扣大卡据此切换价签补色。
    final hideBackground = widget.collapsed && !widget.maximized;
    if (_selectedPage == StoreCard.pageLabels.first) {
      children.add(
        ValueListenableBuilder<StoreBanner?>(
          valueListenable: StoreBannerStore.current,
          builder: (context, banner, _) {
            if (banner == null) return const SizedBox.shrink();
            return const Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(height: FgSpacing.gap),
                StoreBannerCard(radius: StoreCard.radius),
              ],
            );
          },
        ),
      );
      children.add(
        ValueListenableBuilder<List<StoreCarouselItem>>(
          valueListenable: StoreCarouselStore.items,
          builder: (context, items, _) {
            if (items.isEmpty) return const SizedBox.shrink();
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SizedBox(height: FgSpacing.gap),
                RepaintBoundary(
                  child: StoreCarousel(onOpenDetail: _openDetail),
                ),
              ],
            );
          },
        ),
      );
    }
    children.add(const SizedBox(height: FgSpacing.gap));
    if (_selectedPage == StoreCard.pageLabels.first) {
      // 轮播下方：全部活动由新至旧排列，小窗 2 列 / 大窗 3 列。
      children.add(StoreProductGrid(onOpenDetail: _openDetail));
      children.add(const SizedBox(height: FgSpacing.gap));
    }
    if (_selectedPage == StoreCard.pageLabels[1]) {
      // 热销榜：按 2 周内游玩数排出的前 9 名活动卡片。
      // 空态文字需要相对整个可见滚动区居中，扣掉上方那一条前置间距。
      children.add(
        StoreHotPage(
          onOpenDetail: _openDetail,
          emptyHeight: viewportHeight - FgSpacing.gap,
        ),
      );
    }
    if (_selectedPage == StoreCard.pageLabels[2]) {
      // 折扣与活动：所有打折游戏，前 5 名竖版折扣卡（2+3），其余普通卡。
      // 折扣页自身已在最后一行下方保留 1 间距，外层不再重复追加。
      children.add(StoreDiscountPage(
        onOpenDetail: _openDetail,
        hideBackground: hideBackground,
      ));
    }
    if (_selectedPage == StoreCard.pageLabels[3]) {
      // 个人日历：左半边 3 个月日历（固定不滚）、右半边未发行活动（独立滚动）。
      // 扣掉顶部那条前置间距，让日历页刚好占满可视区，外层不再滚动。
      children.add(
        StoreCalendarPage(
          onOpenDetail: _openDetail,
          viewportHeight: viewportHeight - FgSpacing.gap,
          restoreOffset: () => _upcomingOffset,
          onOffsetChanged: (offset) {
            _upcomingOffset = offset;
            _StoreScrollMemory.upcomingOffset = offset;
          },
        ),
      );
    }
    if (_selectedPage == StoreCard.wishlistPage) {
      // 愿望单：与搜索页同款左右两列，左商品卡、右排序卡；
      // 扣掉顶部间距后正好占满可视区，外层不再滚动。
      children.add(
        StoreWishlistPage(
          onOpenDetail: _openDetail,
          viewportHeight: viewportHeight - FgSpacing.gap,
          restoreOffset: () => _wishlistOffset,
          onOffsetChanged: (offset) {
            _wishlistOffset = offset;
            _StoreScrollMemory.wishlistOffset = offset;
          },
        ),
      );
    }
    if (_selectedPage == StoreCard.cartPage) {
      // 购物车：与愿望单同款两列，左版本/DLC 卡、右优惠码+结算+支付按钮。
      children.add(
        StoreCartPage(
          onOpenDetail: _openDetail,
          viewportHeight: viewportHeight - FgSpacing.gap,
          restoreOffset: () => _cartOffset,
          onOffsetChanged: (offset) {
            _cartOffset = offset;
            _StoreScrollMemory.cartOffset = offset;
          },
        ),
      );
    }
    return children;
  }

  /// 详情页顶部：左上返回钮与右上角心形愿望单钮都是占位宽 1.2 / 高 1.5 格、
  /// 本体 1.2 x 1.2 格居中。未加入时空心 ♥，已加入时粉色实心 ♥。
  Widget _buildDetailTopRow() => SizedBox(
    height: FgGrid.cell * 1.5,
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        StoreCircleButton(
          icon: Icons.chevron_left,
          label: '返回',
          selected: false,
          slotWidth: StoreCard.rowItemHeight,
          slotHeight: FgGrid.cell * 1.5,
          // 回到进入详情前的商店子页，并清理详情之后的历史记录。
          onTap: _backFromDetail,
        ),
        const Spacer(),
        // 历史价格折线图开关：位于愿望单按钮左侧，点击展开/收起左列全部购买卡。
        ValueListenableBuilder<bool>(
          valueListenable: PriceHistoryStore.expanded,
          builder: (context, expanded, _) => StoreCircleButton(
            icon: Icons.history,
            label: '历史价格',
            selected: expanded,
            iconBuilder: (color, size) =>
                DesignSvgIcon(path: _priceHistoryPath, color: color, size: size),
            slotWidth: StoreCard.rowItemHeight,
            slotHeight: FgGrid.cell * 1.5,
            onTap: PriceHistoryStore.toggle,
          ),
        ),
        const SizedBox(width: FgSpacing.gap),
        // 活动名是异步加载的：详情页数据到了先用它，未到时从商店商品列表按 id 取。
        ValueListenableBuilder<List<WishlistEntry>>(
          valueListenable: WishlistStore.entries,
          builder: (context, _, _) => ValueListenableBuilder<String>(
            valueListenable: StoreDetailData.name,
            builder: (context, detailName, _) =>
                ValueListenableBuilder<List<StoreProduct>>(
                  valueListenable: StoreCarouselStore.products,
                  builder: (context, products, _) {
                    final id = _detailId ?? '';
                    var name = detailName.trim();
                    if (name.isEmpty) {
                      for (final product in products) {
                        if (product.id == id) {
                          name = product.name;
                          break;
                        }
                      }
                    }
                    final added =
                        name.isNotEmpty && WishlistStore.contains(name);
                    return StoreCircleButton(
                      icon: added ? Icons.favorite : Icons.favorite_border,
                      label: added ? '移出愿望单' : '加入愿望单',
                      selected: false,
                      iconColor: added ? Palette.accent : Palette.text,
                      iconBuilder: (color, size) => DesignSvgIcon(
                        path: added
                            ? _wishlistFilledPath
                            : _wishlistOutlinePath,
                        color: color,
                        size: size,
                      ),
                      slotWidth: StoreCard.rowItemHeight,
                      slotHeight: FgGrid.cell * 1.5,
                      onTap: name.isEmpty
                          ? () {}
                          : () => WishlistStore.toggle(id, name),
                    );
                  },
                ),
          ),
        ),
      ],
    ),
  );

  /// 愿望单/购物车圆钮：只在普通顶栏出现，本体 1.2 x 1.2 格，
  /// 两钮之间固定 1 间距。详情页没有这两个入口，不再支持从详情进入。
  Widget _buildCircleActions() => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      StoreCircleButton(
        icon: Icons.favorite_border,
        label: StoreCard.wishlistPage,
        selected: _selectedPage == StoreCard.wishlistPage,
        iconBuilder: (color, size) =>
            DesignSvgIcon(path: _wishlistOutlinePath, color: color, size: size),
        onTap: () => _selectPage(StoreCard.wishlistPage),
      ),
      const SizedBox(width: FgSpacing.gap),
      StoreCircleButton(
        icon: Icons.shopping_cart_outlined,
        label: StoreCard.cartPage,
        selected: _selectedPage == StoreCard.cartPage,
        iconBuilder: (color, size) =>
            DesignSvgIcon(path: _cartPath, color: color, size: size),
        onTap: () => _selectPage(StoreCard.cartPage),
      ),
    ],
  );

  /// 顶栏唯一一行：普通态页签左对齐、搜索图标 + 愿望单/购物车右对齐；
  /// 搜索态隐藏页签与圆钮，搜索图标平滑延长成搜索框并移到整行正中，
  /// 左侧出现与商品详情页同款的返回按钮。
  Widget _buildHeaderRow() => LayoutBuilder(
    builder: (context, constraints) {
      final width = constraints.maxWidth;
      final rowHeight = FgGrid.cell * 1.5;
      final itemTop = (rowHeight - StoreCard.rowItemHeight) / 2;
      final actionsWidth = StoreCard.rowItemHeight * 2 + FgSpacing.gap;
      final closedLeft =
          (width - actionsWidth - FgSpacing.gap - StoreCard.rowItemHeight)
              .clamp(0.0, width);
      final openLeft = (width - StoreCard.searchWidth) / 2;
      return SizedBox(
        height: rowHeight,
        child: Stack(
          children: [
            // 页签：搜索态淡出，不再接收点击。
            Positioned(
              left: 0,
              top: 0,
              width: StoreCard.unitWidth,
              height: rowHeight,
              child: AnimatedOpacity(
                opacity: _searchOpen ? 0 : 1,
                duration: FgMotion.of(180),
                curve: Curves.easeOutCubic,
                child: IgnorePointer(
                  ignoring: _searchOpen,
                  child: Center(
                    child: SizedBox(
                      width: StoreCard.unitWidth,
                      height: StoreCard.rowItemHeight,
                      child: _StorePageTabs(
                        labels: StoreCard.pageLabels,
                        selected: _selectedPage,
                        onChanged: (label) {
                          if (label == _selectedPage) return;
                          // 走 _selectPage 统一压栈，保证浏览器式返回能回到上一页签。
                          _detailReturnOffset = null;
                          _restoreListOffset = null;
                          _StoreScrollMemory.detailReturnOffset = null;
                          _StoreScrollMemory.listOffset = null;
                          _selectPage(label);
                        },
                      ),
                    ),
                  ),
                ),
              ),
            ),
            // 热销榜/折扣与活动：页签与右侧按钮中间的结算倒计时，居中次要色小字号。
            // 热销榜按每月 1/8/16/24 结算，折扣与活动仍按 1/16。
            if (!_searchOpen &&
                (_selectedPage == '热销榜' || _selectedPage == '折扣与活动'))
              Positioned(
                left: StoreCard.tabsContentWidth + FgSpacing.gap * 0.5,
                right: width - closedLeft + FgSpacing.gap * 0.5,
                top: 0,
                height: rowHeight,
                child: _RefreshCountdown(
                  settleDays: _selectedPage == '热销榜'
                      ? const <int>[1, 8, 16, 24]
                      : const <int>[1, 16],
                ),
              ),
            // 愿望单/购物车：搜索态直接隐藏。不能用 AnimatedOpacity——
            // 额外 Opacity 层会让内部 AdaptiveGlass 的 BackdropFilter 采样偏白，
            // 按钮重新出现时会「亮一下」。
            if (!_searchOpen)
              Positioned(
                right: 0,
                top: itemTop,
                height: StoreCard.rowItemHeight,
                child: _buildCircleActions(),
              ),
            // 返回按钮：与商品详情页左上角的按钮完全一致。同样直接显隐，
            // 避免玻璃淡入发白。
            if (_searchOpen)
              Positioned(
                left: 0,
                top: 0,
                width: StoreCard.rowItemHeight,
                height: rowHeight,
                child: Center(
                  child: StoreCircleButton(
                    icon: Icons.chevron_left,
                    label: '返回',
                    selected: false,
                    slotHeight: rowHeight,
                    onTap: () => NavHistory.goBack(),
                  ),
                ),
              ),
            // 搜索按钮本体：宽度与位置一起补间到正中。
            AnimatedPositioned(
              duration: FgMotion.of(280),
              curve: Curves.easeInOutCubic,
              left: _searchOpen ? openLeft : closedLeft.toDouble(),
              top: itemTop,
              width: _searchOpen
                  ? StoreCard.searchWidth
                  : StoreCard.rowItemHeight,
              height: StoreCard.rowItemHeight,
              child: _buildSearchPill(),
            ),
          ],
        ),
      );
    },
  );

  void _selectPage(String page) {
    // 愿望单/购物车只在普通顶栏切换；普通页之间切页时滚动从头开始。
    if (page == _selectedPage) return;
    NavHistory.recordStep();
    _scroll.resetToOffset(0);
    _restoreListOffset = null;
    _StoreScrollMemory.detailReturnOffset = null;
    _StoreScrollMemory.listOffset = null;
    setState(() => _selectedPage = page);
  }

  /// 左上角返回：逐层回退，返回 true 表示本次已消费（调用方不再弹历史栈）。
  /// 优先级：商品详情 → 搜索 → 愿望单/购物车/其它页签 → 商店首页。
  bool _handleBack() {
    if (!mounted) return false;
    if (_detailId != null) {
      _closeDetail();
      return true;
    }
    if (_searchOpen) {
      _closeSearch();
      return true;
    }
    if (_selectedPage != StoreCard.pageLabels.first) {
      _selectPage(StoreCard.pageLabels.first);
      return true;
    }
    return false;
  }

  /// 普通态是搜索图标按钮；搜索态同一块玻璃变成长条输入框。
  Widget _buildSearchPill() => MouseRegion(
    cursor: _searchOpen ? SystemMouseCursors.text : SystemMouseCursors.click,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _searchOpen ? null : _openSearch,
      child: AdaptiveGlass(
        isInteractive: true,
        useOwnLayer: true,
        quality: GlassQuality.minimal,
        settings: kWhiteGlassSettings,
        shape: const LiquidRoundedSuperellipse(
          borderRadius: StoreCard.rowItemHeight / 2,
        ),
        child: _searchOpen
            ? Padding(
                padding: const EdgeInsets.symmetric(horizontal: FgSpacing.gap),
                // isCollapsed 的 TextField 只有文字高度，不居中会贴顶；
                // 与动态卡/登录框一样用 Center 包裹，保证文本垂直居中。
                child: Center(
                  child: TextField(
                    controller: _search,
                    focusNode: _searchFocus,
                    cursorColor: Palette.accent,
                    style: FgText.regular(
                      fontSize: FgType.small,
                      color: Palette.text,
                    ),
                    decoration: InputDecoration(
                      isCollapsed: true,
                      border: InputBorder.none,
                      hintText: I18n.tr('搜索商店内容...'),
                      hintStyle: FgText.regular(
                        fontSize: FgType.small,
                        color: Palette.muted,
                      ),
                    ),
                  ),
                ),
              )
            : Center(
                child: DesignSvgIcon(
                  path: _storeSearchPath,
                  color: Palette.text,
                  size: FgGrid.circleButtonIcon,
                ),
              ),
      ),
    ),
  );
}

/// 行下分割线：画满整行，无左右缩进。
/// 下划线式页签：与旧客户端商店页一致——小字号、水平左对齐、垂直居中，
/// 选中粉色文字 + 粉色下划线，未选中主要色；下划线平滑滑到当前页。
/// 切到愿望单/购物车或从之切回时，粉色与下划线淡入淡出。
class _StorePageTabs extends StatefulWidget {
  const _StorePageTabs({
    required this.labels,
    required this.selected,
    required this.onChanged,
  });

  final List<String> labels;
  final String selected;
  final ValueChanged<String> onChanged;

  /// 按当前语言译文 + 全局半角间距规则测量，页签与下划线同宽。
  static double measure(String label) {
    final painter = TextPainter(
      text: TextSpan(
        text: FgText.spaced(I18n.tr(label)),
        style: FgText.regular(fontSize: FgType.small),
      ),
      maxLines: 1,
      textDirection: TextDirection.ltr,
    )..layout();
    return painter.width;
  }

  @override
  State<_StorePageTabs> createState() => _StorePageTabsState();
}

class _StorePageTabsState extends State<_StorePageTabs> {
  /// 圆钮页面选中时保留上一个页签位置，让下划线原地淡出而不是跳走。
  int _lastIndex = 0;

  static const double _underlineHeight = 1.5;

  /// 文字在 1.2 格行内垂直居中，下划线紧贴文字下沿再留 2px。
  static const double _underlineTop =
      StoreCard.rowItemHeight / 2 + FgType.small * 0.6 + 2;

  @override
  void didUpdateWidget(covariant _StorePageTabs oldWidget) {
    super.didUpdateWidget(oldWidget);
    final next = widget.labels.indexOf(widget.selected);
    if (next >= 0) _lastIndex = next;
  }

  @override
  Widget build(BuildContext context) {
    final index = widget.labels.indexOf(widget.selected);
    final widths = [
      for (final label in widget.labels) _StorePageTabs.measure(label),
    ];
    final underlineIndex = index >= 0 ? index : _lastIndex;
    var underlineLeft = 0.0;
    for (var i = 0; i < underlineIndex; i++) {
      underlineLeft += widths[i] + FgSpacing.gap;
    }
    return Stack(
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
                onTap: () => widget.onChanged(widget.labels[i]),
                child: MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: SizedBox(
                    width: widths[i],
                    height: StoreCard.rowItemHeight,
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
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
        // 圆钮页面选中时 index = -1：粉色文字淡回主要色，下划线原地淡出。
        AnimatedPositioned(
          duration: FgMotion.of(180),
          curve: Curves.easeOutCubic,
          left: underlineLeft,
          top: _underlineTop,
          width: widths[underlineIndex],
          height: _underlineHeight,
          child: AnimatedOpacity(
            opacity: index >= 0 ? 1 : 0,
            duration: FgMotion.of(180),
            curve: Curves.easeOutCubic,
            child: const DecoratedBox(
              decoration: BoxDecoration(color: Palette.accent),
            ),
          ),
        ),
      ],
    );
  }
}

/// 商店顶栏/详情页图标：设计稿 SVG 路径（viewBox 1024）。
/// 搜索=放大镜，心愿单=空心/实心爱心，购物车=清单。
const String _storeSearchPath = r'''
M797.525333 752.266667c62.069333-72.736 97.28-165.002667 97.28-262.186667C894.816 266.528 713.621333 85.333333 490.08 85.333333 266.538667 85.333333 85.333333 266.538667 85.333333 490.069333 85.333333 713.610667 266.538667 894.826667 490.069333 894.826667a404.693333 404.693333 0 0 0 118.208-17.546667 32 32 0 0 0-18.666666-61.216 340.693333 340.693333 0 0 1-99.541334 14.762667C301.888 830.816 149.333333 678.261333 149.333333 490.069333 149.333333 301.888 301.888 149.333333 490.069333 149.333333 678.261333 149.333333 830.826667 301.888 830.826667 490.069333c0 89.28-35.381333 173.696-97.141334 237.322667a36.992 36.992 0 0 0 0.384 51.925333l149.973334 149.973334a32 32 0 0 0 45.258666-45.248L797.525333 752.266667z
''';

const String _wishlistOutlinePath = r'''
M667.786667 117.333333C832.864 117.333333 938.666667 249.706667 938.666667 427.861333c0 138.250667-125.098667 290.506667-371.573334 461.589334a96.768 96.768 0 0 1-110.186666 0C210.432 718.368 85.333333 566.112 85.333333 427.861333 85.333333 249.706667 191.136 117.333333 356.213333 117.333333c59.616 0 100.053333 20.832 155.786667 68.096C567.744 138.176 608.170667 117.333333 667.786667 117.333333z m0 63.146667c-41.44 0-70.261333 15.189333-116.96 55.04-2.165333 1.845333-14.4 12.373333-17.941334 15.381333a32.32 32.32 0 0 1-41.770666 0c-3.541333-3.018667-15.776-13.536-17.941334-15.381333-46.698667-39.850667-75.52-55.04-116.96-55.04C230.186667 180.48 149.333333 281.258667 149.333333 426.698667 149.333333 537.6 262.858667 675.242667 493.632 834.826667a32.352 32.352 0 0 0 36.736 0C761.141333 675.253333 874.666667 537.6 874.666667 426.698667c0-145.44-80.853333-246.218667-206.88-246.218667z
''';

const String _wishlistFilledPath = r'''
M667.786667 117.333333C832.864 117.333333 938.666667 249.706667 938.666667 427.861333c0 138.250667-125.098667 290.506667-371.573334 461.589334a96.768 96.768 0 0 1-110.186666 0C210.432 718.368 85.333333 566.112 85.333333 427.861333 85.333333 249.706667 191.136 117.333333 356.213333 117.333333c59.616 0 100.053333 20.832 155.786667 68.096C567.744 138.176 608.170667 117.333333 667.786667 117.333333z
''';

/// 历史价格折线图（时钟）图标：设计稿 SVG path，viewBox 1024。
const String _priceHistoryPath = r'''
M822.496 473.152l52.053333 29.290667C869.461333 306.56 709.098667 149.333333 512 149.333333c-200.298667 0-362.666667 162.368-362.666667 362.666667s162.368 362.666667 362.666667 362.666667c122.538667 0 234.645333-61.194667 301.578667-161.152a32 32 0 1 1 53.173333 35.616C788.064 866.634667 656.117333 938.666667 512 938.666667 276.362667 938.666667 85.333333 747.637333 85.333333 512S276.362667 85.333333 512 85.333333s426.666667 191.029333 426.666667 426.666667c0 10.954667-0.853333 26.357333-2.517334 46.528-1.930667 23.242667-27.274667 36.682667-47.594666 25.248l-97.450667-54.848a32 32 0 1 1 31.392-55.786667z m-493.12 176.213333L480 498.762667V320a32 32 0 0 1 64 0v192a32 32 0 0 1-9.376 22.624l-160 160a32 32 0 1 1-45.248-45.248z
''';

const String _cartPath = r'''
M821.333333 256a32 32 0 0 1 64 0v565.333333c0 64.8-52.533333 117.333333-117.333333 117.333334H256c-64.8 0-117.333333-52.533333-117.333333-117.333334V202.666667c0-64.8 52.533333-117.333333 117.333333-117.333334h597.333333a32 32 0 0 1 0 64H256a53.333333 53.333333 0 0 0-53.333333 53.333334v618.666666a53.333333 53.333333 0 0 0 53.333333 53.333334h512a53.333333 53.333333 0 0 0 53.333333-53.333334V256zM341.333333 437.333333a32 32 0 0 1 0-64h341.333334a32 32 0 0 1 0 64H341.333333z m0 170.666667a32 32 0 0 1 0-64h213.333334a32 32 0 0 1 0 64H341.333333z
''';

/// 商店页操作圆钮：与搜索框同款淡白玻璃 + 主要色线性图标，本体 1.2 x 1.2 格。
/// [slotWidth]/[slotHeight] 只控制占位与点击热区（默认 1.2 x 1.2 格），
/// 本体在占位内居中，尺寸与视觉样式始终不变。
/// 不走 GlassIconButton：其按下缩放与拖拽挤压形变这里不需要，省掉额外动画层；
/// hover / 按下只提亮玻璃色作为反馈，不做几何形变。
/// 选中时换成与选中胶囊同款半透明粉玻璃。
class StoreCircleButton extends StatefulWidget {
  const StoreCircleButton({
    super.key,
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
    this.slotWidth = StoreCard.rowItemHeight,
    this.slotHeight = StoreCard.rowItemHeight,
    this.iconColor,
    this.iconBuilder,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final double slotWidth;
  final double slotHeight;

  /// 详情页愿望单心形专用：已加入时图标填粉色，其它入口沿用主要色。
  final Color? iconColor;

  /// 可选：用自绘图标替代 [icon]（例如去掉钥匙孔的锁）。
  final Widget Function(Color color, double size)? iconBuilder;

  @override
  State<StoreCircleButton> createState() => StoreCircleButtonState();
}

class StoreCircleButtonState extends State<StoreCircleButton> {
  bool _hover = false;
  bool _pressed = false;

  /// 选中与未选中只差玻璃色，其余参数完全一致，便于用 ColorTween 平滑过渡。
  LiquidGlassSettings get _baseSettings =>
      widget.selected ? kPinkGlassSettings : kWhiteGlassSettings;

  Color get _targetColor {
    if (widget.selected) {
      if (_pressed) return const Color(0xE0FF72B6);
      if (_hover) return const Color(0xC0FF72B6);
      return Palette.chatPinkGlass;
    }
    if (_pressed) return const Color(0x80FFFFFF);
    if (_hover) return const Color(0x66FFFFFF);
    return Palette.chatWhiteGlass;
  }

  @override
  Widget build(BuildContext context) => MouseRegion(
    cursor: SystemMouseCursors.click,
    onEnter: (_) => setState(() => _hover = true),
    onExit: (_) => setState(() {
      _hover = false;
      _pressed = false;
    }),
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => setState(() => _pressed = true),
      onTapUp: (_) {
        setState(() => _pressed = false);
        widget.onTap();
      },
      onTapCancel: () => setState(() => _pressed = false),
      child: SizedBox(
        width: widget.slotWidth,
        height: widget.slotHeight,
        child: Center(
          child: SizedBox(
            width: StoreCard.rowItemHeight,
            height: StoreCard.rowItemHeight,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Semantics(
                  label: widget.label,
                  child: TweenAnimationBuilder<Color?>(
                    duration: FgMotion.of(180),
                    curve: Curves.easeOutCubic,
                    tween: ColorTween(end: _targetColor),
                    builder: (context, color, _) => AdaptiveGlass(
                      quality: GlassQuality.minimal,
                      useOwnLayer: true,
                      settings: _baseSettings.copyWith(
                        glassColor: color ?? _targetColor,
                      ),
                      shape: const LiquidRoundedSuperellipse(
                        borderRadius: StoreCard.rowItemHeight / 2,
                      ),
                      child: Center(
                        child: widget.iconBuilder != null
                            ? widget.iconBuilder!(
                                widget.iconColor ?? Palette.text,
                                FgGrid.circleButtonIcon,
                              )
                            : Icon(
                                widget.icon,
                                color: widget.iconColor ?? Palette.text,
                                size: FgGrid.circleButtonIcon,
                              ),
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
}

/// 详情页壁纸区：铺满整卡，沿用库存页同款黑色遮罩（全局 20% 黑 +
/// 上浅下深渐变），不加模糊，不额外留白。
class _StoreDetailBody extends StatelessWidget {
  const _StoreDetailBody({required this.activityId});

  final String activityId;

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      Image(
        image: ActivityCache.provider(ActivityCatalog.wallpaper(activityId)),
        fit: BoxFit.cover,
        gaplessPlayback: true,
      ),
      const ColoredBox(color: Color(0x33000000)),
      const DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0x2B000000), Color(0x6B000000)],
          ),
        ),
      ),
    ],
  );
}
