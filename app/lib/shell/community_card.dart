import 'dart:async';

import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../activities/map_stats_store.dart';
import '../activities/store_carousel_store.dart';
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
import 'community_currency_page.dart';
import 'community_home_page.dart';
import 'community_leaderboard_page.dart';
import 'community_membership_page.dart';
import 'community_pian_shop_page.dart';
import 'community_task_page.dart';
import 'community_ticket_page.dart';
import 'glass_button.dart' show kPinkGlassSettings, kWhiteGlassSettings;
import 'level_bar.dart';
import 'nav_history.dart';

/// 排行榜页顶栏中间的「上次刷新于」标签：取服务端确认一轮全部地图刷新
/// 完成后落库的真实时间（MapStatsStore.lastFetchedAt），显示距今多久。
/// 自带每秒定时器，只重建自身，不影响整张社区卡片。
class _LastRefreshLabel extends StatefulWidget {
  const _LastRefreshLabel();

  @override
  State<_LastRefreshLabel> createState() => _LastRefreshLabelState();
}

class _LastRefreshLabelState extends State<_LastRefreshLabel> {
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

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
    valueListenable: MapStatsStore.revision,
    builder: (context, _, _) {
      final fetched = MapStatsStore.lastFetchedAt;
      final label = fetched == null
          ? '${I18n.tr('刷新')}: ${I18n.tr('暂无数据')}'
          : _label(_now.difference(fetched.toLocal()));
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
    },
  );

  /// 与商店刷新倒计时同款：只翻译「刷新」，D/h/m 缩写紧凑排列，
  /// 为 0 的天/时不显示，分作为最小单位始终保留。
  static String _label(Duration left) {
    final parts = <String>[];
    final days = left.inDays;
    final hours = left.inHours % 24;
    final minutes = left.inMinutes % 60;
    if (days > 0) parts.add('${days}D');
    if (hours > 0) parts.add('${hours}h');
    if (minutes > 0 || parts.isEmpty) parts.add('${minutes}m');
    return '${I18n.tr('刷新')}: ${parts.join(' ')}';
  }
}

/// 顶栏中间结算倒计时：会员按月结（下月 1 日），任务按半年结
/// （2 月或 8 月最后一天）；结算点统一为业务日切换时刻 UTC+0 20:00，
/// 显示给用户时换算为 Windows 本地时区。自带每秒定时器，只重建自身。
enum _SettlementMode { monthly, halfYear }

class _SettlementCountdown extends StatefulWidget {
  const _SettlementCountdown({required this.mode});

  final _SettlementMode mode;

  @override
  State<_SettlementCountdown> createState() => _SettlementCountdownState();
}

class _SettlementCountdownState extends State<_SettlementCountdown> {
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

  @override
  Widget build(BuildContext context) {
    final businessDay = AppTime.businessDay(_now);
    final nextDay = widget.mode == _SettlementMode.monthly
        ? DateTime.utc(businessDay.year, businessDay.month + 1, 1)
        : _nextHalfYearEnd(_now);
    final left = AppTime.localStart(nextDay).difference(_now);
    // 与商店刷新倒计时完全同款：只翻译「结算」，单位用固定缩写
    //（天大写 D，时/分小写 h/m），0 的天/时不显示，分作为最小单位始终保留。
    final parts = <String>[];
    final days = left.inDays;
    final hours = left.inHours % 24;
    final minutes = left.inMinutes % 60;
    if (days > 0) parts.add('${days}D');
    if (hours > 0) parts.add('${hours}h');
    if (minutes > 0 || parts.isEmpty) parts.add('${minutes}m');
    final label = '${I18n.tr('结算')}: ${parts.join(' ')}';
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

  /// 下一个半年结算完成的业务日（2 月末 / 8 月末的 20:00 UTC 之后）。
  static DateTime _nextHalfYearEnd(DateTime now) {
    final day = AppTime.businessDay(now);
    DateTime afterFeb(int year) => DateTime.utc(year, 3, 1);
    DateTime afterAug(int year) => DateTime.utc(year, 9, 1);
    for (final candidate in <DateTime>[
      afterFeb(day.year),
      afterAug(day.year),
      afterFeb(day.year + 1),
      afterAug(day.year + 1),
    ]) {
      if (candidate.isAfter(day)) return candidate;
    }
    return afterFeb(day.year + 1);
  }
}

/// 社区页左侧大玻璃卡片。
///
/// 对外口径与商店页完全一致：小窗 23 格 / 大窗 32 格，宽度由 AppShell 传入；
/// 好友卡最大化时被挤出左边、收起时隐藏背景并居中，最大化态点击任意处还原好友卡。
///
/// 顶栏对标商店页：左侧三个下划线式页签（社区首页/排行榜/任务与奖励），
/// 右侧添加、会员与成长、猪石购买三个自绘图标圆钮。
/// 三个圆钮切换到各自页面并沿用选中态粉色玻璃。社区首页按半年日期区间 /
/// 活动 / 图片查看器三列排布，添加入口为工单提交页。
class CommunityCard extends StatefulWidget {
  const CommunityCard({
    super.key,
    required this.maximized,
    required this.collapsed,
  });

  static const double radius = 12;

  /// 好友卡是否最大化：该态下卡片被挤出左边，点击卡片即还原好友卡。
  final bool maximized;

  /// 好友卡是否收起：该态下隐藏大卡片背景并水平居中。
  final bool collapsed;

  /// 顶栏页签区宽度：按当前显示语言下的三个页签实测，不照搬商店的固定格数。
  /// 用 getter 而非缓存常量，切换语言后整树重建时立即重新测量。
  static double get unitWidth => _CommunityPageTabs.tabsWidth([
    for (final label in pageLabels) I18n.tr(label),
  ]);

  /// 行内元素高度：1.2 格，在 1.5 格行内垂直居中。
  static const double rowItemHeight = FgGrid.cell * 1.2;

  /// 顶栏指示器文案：顺序固定，选中粉色文字 + 粉色下划线。
  static const List<String> pageLabels = <String>[
    '社区首页',
    '排行榜',
    '任务与奖励',
    '猪片商店',
  ];

  /// 页签与右侧圆钮对应的页面标识。
  static const String membershipPage = '会员与成长';
  static const String pigPurchasePage = '猪石购买';
  static const String taskPage = '任务与奖励';
  static const String pianShopPage = '猪片商店';
  static const String addPage = '添加';

  /// 点顶栏「社区」胶囊（已在社区页）时回到社区首页。
  static final ValueNotifier<int> homeRevision = ValueNotifier<int>(0);

  static void resetHome() {
    homeRevision.value++;
  }

  /// 左上角全局返回按钮：社区内部任意子页（排行榜/会员与成长/猪石购买/
  /// 任务与奖励/添加）退回社区首页。已到首页时返回 false，交给 AppShell
  /// 弹出主页面历史栈。社区卡不自行绘制返回按钮。
  static bool Function()? _backHandler;

  static bool consumeBack() {
    final handler = _backHandler;
    return handler != null && handler();
  }

  /// 社区卡是否已挂载（用于顶栏判断返回按钮是否可点）。
  static bool get hasHandler => _backHandler != null;

  /// 当前社区导航状态快照；AppShell 压栈时读取。
  static CommunityNav _nav = const CommunityNav();
  static CommunityNav captureNav() => _nav;

  static void restoreNav(CommunityNav nav) {
    _nav = nav;
    _navInstance?.applyNav(nav);
  }

  static _CommunityCardState? _navInstance;

  @override
  State<CommunityCard> createState() => _CommunityCardState();
}

class _CommunityCardState extends State<CommunityCard> {
  final FgScrollController _homeScroll = FgScrollController();

  /// 3 个页签 + 添加/会员与成长/猪石购买三个入口互斥。
  String _selectedPage = CommunityCard.pageLabels.first;

  late final bool Function() _backCallback = _handleBack;

  bool _handleBack() {
    if (!mounted) return false;
    if (_selectedPage == CommunityCard.pageLabels.first) return false;
    _selectPage(CommunityCard.pageLabels.first);
    return true;
  }

  /// 由 AppShell 历史回退调用，恢复到指定社区子页。
  void applyNav(CommunityNav nav) {
    if (!mounted) return;
    setState(() => _selectedPage = nav.section);
  }

  @override
  void initState() {
    super.initState();
    CommunityCard.homeRevision.addListener(_resetHome);
    CommunityCard._backHandler = _backCallback;
    CommunityCard._navInstance = this;
    applyNav(CommunityCard._nav);
    StoreCarouselStore.products.addListener(_loadPictures);
    _loadPictures();
  }

  @override
  void dispose() {
    CommunityCard.homeRevision.removeListener(_resetHome);
    if (identical(CommunityCard._backHandler, _backCallback)) {
      CommunityCard._backHandler = null;
    }
    if (identical(CommunityCard._navInstance, this)) {
      CommunityCard._navInstance = null;
    }
    StoreCarouselStore.products.removeListener(_loadPictures);
    _homeScroll.dispose();
    super.dispose();
  }

  void _loadPictures() {
    CommunityHomePage.loadPictures();
  }

  void _resetHome() {
    if (!mounted) return;
    _homeScroll.resetToOffset(0);
    CommunityHomePage.reset();
    setState(() => _selectedPage = CommunityCard.pageLabels.first);
  }

  void _selectPage(String page) {
    if (page == _selectedPage) return;
    NavHistory.recordStep();
    _homeScroll.resetToOffset(0);
    setState(() => _selectedPage = page);
  }

  @override
  Widget build(BuildContext context) {
    // 每次构建都把返回处理器指向当前活跃实例，避免重建空窗导致返回失效。
    CommunityCard._backHandler = _backCallback;
    // 同步当前子页到快照，供 AppShell 压栈捕获。
    CommunityCard._nav = CommunityNav(section: _selectedPage);
    // 收起态隐藏外卡背景；从收起直接进最大化时仍正常显示卡片背景。
    final hideBackground = widget.collapsed && !widget.maximized;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.maximized ? FriendCard.restoreFromMaximized : null,
      child: Stack(
        fit: StackFit.expand,
        children: [
          IgnorePointer(
            ignoring: widget.collapsed,
            child: AnimatedContainer(
              duration: FgMotion.of(280),
              curve: Curves.easeOutCubic,
              decoration: BoxDecoration(
                color: hideBackground
                    ? Colors.transparent
                    : const Color(0xFF464649),
                borderRadius: BorderRadius.circular(CommunityCard.radius),
              ),
            ),
          ),
          IgnorePointer(
            ignoring: widget.maximized,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(CommunityCard.radius),
              child: Padding(
                padding: const EdgeInsets.all(FgSpacing.gap),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _buildHeaderRow(),
                    // 标签栏（上一行）固定不动；只有标签栏以下的内容区随子页切换
                    // 做淡入淡出。
                    Expanded(
                      child: FgFadeSwitch(
                        switchKey: _selectedPage,
                        // 与商店愿望单/购物车一致：子页外面套一层不虚化的
                        // FgFadeEdges（始终保留 ShaderMask 层）。没有这层时，
                        // 工单页的 AdaptiveGlass 单选圆点/提交按钮直接暴露在
                        // FgFadeSwitch 的 Opacity 下，BackdropFilter 采样会把
                        // 玻璃由正常逐渐采暗；补层后采样与商店两页完全同构。
                        // fadeTop/fadeBottom 恒 false，视觉上不产生任何边缘虚化。
                        child: FgFadeEdges(
                          fadeTop: false,
                          fadeBottom: false,
                          child: _selectedPage == CommunityCard.pageLabels.first
                              ? CommunityHomePage(
                                controller: _homeScroll,
                                hideBackground: hideBackground,
                              )
                              : _selectedPage == '排行榜'
                              // 不能写成 const：父级重建时 const 实例相同，
                              // updateChild 会直接跳过更新，页面会停留在旧语言。
                              ? CommunityLeaderboardPage()
                              : _selectedPage == CommunityCard.membershipPage
                              ? CommunityMembershipPage()
                              : _selectedPage == CommunityCard.pigPurchasePage
                              ? CommunityCurrencyPage()
                              : _selectedPage == CommunityCard.taskPage
                              ? CommunityTaskPage()
                              : _selectedPage == CommunityCard.pianShopPage
                              ? CommunityPianShopPage()
                              : _selectedPage == CommunityCard.addPage
                              ? CommunityTicketPage()
                              : const SizedBox.expand(),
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

  /// 顶栏唯一一行：页签左对齐、中间为约定位置（排行榜刷新时间/会员与任务结算倒计时）、
  /// 添加/会员与成长/猪石购买圆钮右对齐。
  Widget _buildHeaderRow() => SizedBox(
    height: FgGrid.cell * 1.5,
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        SizedBox(
          width: CommunityCard.unitWidth,
          height: CommunityCard.rowItemHeight,
          child: Center(
            child: SizedBox(
              width: CommunityCard.unitWidth,
              height: CommunityCard.rowItemHeight,
              child: _CommunityPageTabs(
                labels: CommunityCard.pageLabels,
                selected: _selectedPage,
                onChanged: _selectPage,
              ),
            ),
          ),
        ),
        // 顶栏中间约定位置：排行榜显示刷新时间，会员/任务显示各自结算倒计时。
        if (_selectedPage == '排行榜')
          const Expanded(child: _LastRefreshLabel())
        else if (_selectedPage == CommunityCard.membershipPage)
          const Expanded(
            child: _SettlementCountdown(mode: _SettlementMode.monthly),
          )
        else if (_selectedPage == CommunityCard.taskPage)
          const Expanded(
            child: _SettlementCountdown(mode: _SettlementMode.halfYear),
          )
        else
          const Spacer(),
        _buildCircleActions(),
      ],
    ),
  );

  /// 添加、会员与成长、猪石购买入口：图标全部自绘，不用系统图标或图片资源。
  Widget _buildCircleActions() => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      _CommunityCircleButton(
        iconPath: _ticketIconPath,
        label: CommunityCard.addPage,
        selected: _selectedPage == CommunityCard.addPage,
        onTap: () => _selectPage(CommunityCard.addPage),
      ),
      const SizedBox(width: FgSpacing.gap),
      _CommunityCircleButton(
        iconPath: _membershipIconPath,
        label: CommunityCard.membershipPage,
        selected: _selectedPage == CommunityCard.membershipPage,
        onTap: () => _selectPage(CommunityCard.membershipPage),
      ),
      const SizedBox(width: FgSpacing.gap),
      _CommunityCircleButton(
        iconPath: _rechargeIconPath,
        label: CommunityCard.pigPurchasePage,
        selected: _selectedPage == CommunityCard.pigPurchasePage,
        onTap: () => _selectPage(CommunityCard.pigPurchasePage),
      ),
    ],
  );
}

/// 下划线式页签：与商店页完全一致——小字号、水平左对齐、垂直居中，
/// 选中粉色文字 + 粉色下划线，未选中主要色；下划线平滑滑到当前页。
/// 添加/会员与成长/猪石购买入口选中时没有对应页签，下划线原地淡出。
class _CommunityPageTabs extends StatefulWidget {
  const _CommunityPageTabs({
    required this.labels,
    required this.selected,
    required this.onChanged,
  });

  final List<String> labels;
  final String selected;
  final ValueChanged<String> onChanged;

  /// 三个页签文案宽度 + 之间的间距，即顶栏页签区实际占宽。
  static double tabsWidth(List<String> labels) {
    if (labels.isEmpty) return 0;
    var total = 0.0;
    for (final label in labels) {
      total += _measure(label);
    }
    return total + FgSpacing.gap * (labels.length - 1);
  }

  /// 按当前语言译文 + 全局半角间距规则测量，标签宽度始终等于完整文字宽度。
  static double _measure(String label) {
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
  State<_CommunityPageTabs> createState() => _CommunityPageTabsState();
}

class _CommunityPageTabsState extends State<_CommunityPageTabs> {
  int _lastIndex = 0;

  static const double _underlineHeight = 1.5;
  static const double _underlineTop =
      CommunityCard.rowItemHeight / 2 + FgType.small * 0.6 + 2;

  @override
  void didUpdateWidget(covariant _CommunityPageTabs oldWidget) {
    super.didUpdateWidget(oldWidget);
    final next = widget.labels.indexOf(widget.selected);
    if (next >= 0) _lastIndex = next;
  }

  @override
  Widget build(BuildContext context) {
    final index = widget.labels.indexOf(widget.selected);
    final widths = [
      for (final label in widget.labels) _CommunityPageTabs._measure(label),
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
                    height: CommunityCard.rowItemHeight,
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

/// 社区页顶栏圆钮：与搜索框同款淡白玻璃 + 自绘主要色线性图标，
/// 本体 1.2 x 1.2 格；hover / 按下只提亮玻璃色，选中换成半透明粉玻璃。
class _CommunityCircleButton extends StatefulWidget {
  const _CommunityCircleButton({
    required this.iconPath,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String iconPath;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_CommunityCircleButton> createState() => _CommunityCircleButtonState();
}

class _CommunityCircleButtonState extends State<_CommunityCircleButton> {
  bool _hover = false;
  bool _pressed = false;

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
        width: CommunityCard.rowItemHeight,
        height: CommunityCard.rowItemHeight,
        child: Center(
          child: SizedBox(
            width: CommunityCard.rowItemHeight,
            height: CommunityCard.rowItemHeight,
            child: Semantics(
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
                    borderRadius: CommunityCard.rowItemHeight / 2,
                  ),
                  child: Center(
                    child: SizedBox(
                      child: DesignSvgIcon(
                        path: widget.iconPath,
                        color: Palette.text,
                        size: FgGrid.circleButtonIcon,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// 社区顶栏三个入口图标：工单（聊天气泡）、会员（皇冠）、充值（礼盒）。
/// 设计稿 SVG 路径（viewBox 1024）由 theme/design_svg_icon.dart 统一解析。
const String _ticketIconPath = r'''
M157.568 751.296c-11.008-18.688-18.218667-31.221333-21.802667-37.909333A424.885333 424.885333 0 0 1 85.333333 512C85.333333 276.362667 276.362667 85.333333 512 85.333333s426.666667 191.029333 426.666667 426.666667-191.029333 426.666667-426.666667 426.666667a424.778667 424.778667 0 0 1-219.125333-60.501334 2786.56 2786.56 0 0 0-20.053334-11.765333l-104.405333 28.48c-23.893333 6.506667-45.802667-15.413333-39.285333-39.296l28.437333-104.288z m65.301333 3.786667l-17.258666 63.306666 63.306666-17.258666a32 32 0 0 1 24.522667 3.210666 4515.84 4515.84 0 0 1 32.352 18.944A360.789333 360.789333 0 0 0 512 874.666667c200.298667 0 362.666667-162.368 362.666667-362.666667S712.298667 149.333333 512 149.333333 149.333333 311.701333 149.333333 512c0 60.586667 14.848 118.954667 42.826667 171.136 3.712 6.912 12.928 22.826667 27.370667 47.232a32 32 0 0 1 3.338666 24.714667z m145.994667-70.773334a32 32 0 1 1 40.917333-49.205333A159.189333 159.189333 0 0 0 512 672c37.888 0 73.674667-13.173333 102.186667-36.885333a32 32 0 0 1 40.917333 49.216A223.178667 223.178667 0 0 1 512 736a223.178667 223.178667 0 0 1-143.136-51.690667z
''';

const String _membershipIconPath = r'''
M311.114667 371.242667L471.146667 169.098667a52.106667 52.106667 0 0 1 81.706666 0l160.032 202.144 153.152-65.632a52.106667 52.106667 0 0 1 71.541334 58.474666l-89.44 430.933334a112.416 112.416 0 0 1-110.08 89.568H285.941333a112.416 112.416 0 0 1-110.08-89.568l-89.429333-430.933334a52.106667 52.106667 0 0 1 71.541333-58.474666l153.152 65.632zM512 220.608L355.648 418.101333a52.106667 52.106667 0 0 1-61.376 15.552l-140.544-60.234666 84.8 408.586666a48.416 48.416 0 0 0 47.402667 38.581334h452.138666a48.416 48.416 0 0 0 47.402667-38.581334l84.8-408.586666-140.544 60.234666a52.106667 52.106667 0 0 1-61.376-15.552L512 220.608z
''';

const String _rechargeIconPath = r'''
M384 592.021333c-15.402667 16.426667-36.832 33.834667-64.426667 52.949334a32 32 0 1 1-36.448-52.608c23.957333-16.597333 41.6-31.114667 52.8-42.592-22.4-4.341333-42.453333-11.232-58.08-20.693334-57.322667-34.688-56.362667-111.989333-4.48-143.978666C307.2 364.234667 346.325333 370.24 384 400.32V202.666667H202.666667a53.333333 53.333333 0 0 0-53.333334 53.333333v512a53.333333 53.333333 0 0 0 53.333334 53.333333h181.333333V592.021333z m64-12.885333V821.333333h373.333333a53.333333 53.333333 0 0 0 53.333334-53.333333V256a53.333333 53.333333 0 0 0-53.333334-53.333333H448v187.509333c39.893333-23.370667 83.232-18.506667 114.592 12.992l1.92 1.92 1.568 2.24c23.498667 33.386667 22.005333 69.269333-3.296 96.629333-14.325333 15.488-35.456 27.370667-61.418667 35.893334 20.373333 15.114667 45.578667 28.693333 75.765334 40.672a32 32 0 0 1-23.594667 59.498666c-42.368-16.810667-77.621333-37.056-105.536-60.885333z m0-100.693333c1.472 2.528 2.933333 5.098667 4.394667 7.701333l0.074666 0.149333c3.605333-0.661333 7.178667-1.408 10.688-2.208 25.546667-5.888 44.48-14.762667 52.64-23.573333 3.936-4.266667 4.394667-6.634667-0.373333-13.888-16.874667-14.698667-41.92-6.773333-67.424 29.226667v2.592zM202.666667 138.666667h618.666666c64.8 0 117.333333 52.533333 117.333334 117.333333v512c0 64.8-52.533333 117.333333-117.333334 117.333333H202.666667c-64.8 0-117.333333-52.533333-117.333334-117.333333V256c0-64.8 52.533333-117.333333 117.333334-117.333333z m108.309333 335.669333c12.821333 7.754667 32.864 13.002667 55.957333 15.413333 1.728-3.626667 3.477333-7.168 5.258667-10.634666-28.32-38.186667-51.968-47.712-65.237333-39.530667-11.626667 7.157333-11.84 25.141333 4.021333 34.752z
''';
