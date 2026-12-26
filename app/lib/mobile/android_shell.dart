import 'dart:async';

import 'package:flutter/services.dart';

import '../account/auth_store.dart';
import '../account/cart_store.dart';
import '../account/chat_store.dart';
import '../account/dock_collection_store.dart';
import '../account/friend_store.dart';
import '../account/login_page.dart';
import '../account/member_store.dart';
import '../account/message_store.dart';
import '../account/plugin_store.dart';
import '../account/wishlist_store.dart';
import '../activities/activity_asset_store.dart';
import '../activities/activity_music.dart';
import '../activities/activity_store.dart';
import '../activities/community_leaderboard_store.dart';
import '../activities/dynamic_store.dart';
import '../activities/event_store.dart';
import '../activities/fortune_store.dart';
import '../activities/map_hot_store.dart';
import '../activities/map_stats_store.dart';
import '../activities/map_store.dart';
import '../activities/news_store.dart';
import '../activities/pian_shop_store.dart';
import '../activities/store_banner_store.dart';
import '../activities/store_carousel_store.dart';
import '../activities/task_reward_store.dart';
import '../currency/currency.dart';
import '../currency/currency_store.dart';
import '../help/cache_downloader.dart';
import '../help/changelog_store.dart';
import '../help/update_flow.dart';
import '../i18n/i18n.dart';
import '../local_settings.dart';
import '../net/data_refresher.dart';
import '../net/realtime_client.dart';
import '../net/static_cache.dart';
import '../shell/app_toast.dart';
import '../shell/activity_page.dart';
import '../shell/community_card.dart';
import '../shell/community_home_page.dart';
import '../shell/dynamic_card.dart';
import '../shell/level_bar.dart';
import '../shell/mail_page.dart';
import '../shell/app_shell.dart';
import '../shell/schedule_card.dart';
import '../shell/start_game_bar.dart';
import '../shell/trophy_card.dart';
import 'android_store_page.dart';
import 'android_store_tabs.dart';
import '../theme/fg_ui.dart';
import '../theme/palette.dart';

enum _Tab { store, library, friends, community, me }

const List<String> _labels = <String>[
  '商店',
  '库存',
  '好友',
  '社区',
  '我的',
];

/// Android 原生习惯壳层：
/// - SafeArea 让出状态栏与系统导航栏，不重叠；
/// - 去掉 Win 顶栏（返回/FGSteam/Element/窗口按钮），使用 Android AppBar；
/// - 单列自适应、悬浮液态玻璃 5 导航，页面切换可靠；
/// - 各 Win 卡片内部布局原样保留，仅等比适配到手机宽度。
class AndroidShell extends StatefulWidget {
  const AndroidShell({super.key});

  @override
  State<AndroidShell> createState() => _AndroidShellState();
}

class _AndroidShellState extends State<AndroidShell> {
  final GlobalKey<AndroidStorePageState> _storeKey =
      GlobalKey<AndroidStorePageState>();
  _Tab _tab = _Tab.store;
  int _friendsSegment = 0;
  int _communitySegment = 0;
  String _activityId = '';
  String? _lastFriendAccount;

  @override
  void initState() {
    super.initState();
    // 与 Win AppShell.initState 完全一致的启动链路：记住登录、记住设置、
    // 缓存清单同步、20 秒实时刷新与各 Store 预热。
    StaticCache.prewarm();
    DataRefresher.start();
    UpdateFlow.start();
    unawaited(ActivityStore.load());
    unawaited(EventStore.load().then(
      (_) => ActivityAssetStore.preload(
        EventStore.items.value.map((e) => e.name),
      ),
    ));
    PianShopStore.warmupFromDisk();
    PianShopStore.warmup();
    DynamicStore.loadLatest();
    CurrencyStore.load();
    DockCollectionStore.load();
    CartStore.load();
    WishlistStore.load();
    MapStore.load();
    MapStatsStore.load();
    MapStatsStore.start();
    NewsStore.load();
    NewsStore.start();
    MapHotStore.load();
    StoreBannerStore.load();
    unawaited(StoreCarouselStore.load().then((_) {
      if (mounted) CommunityHomePage.loadPictures();
    }));
    CommunityLeaderboardStore.load();
    PluginStore.load();
    unawaited(ChangelogStore.load());
    unawaited(MessageStore.load());
    AuthStore.state.addListener(_onAuth);
    ActivityStore.revision.addListener(_onActivity);
    _activityId = ActivityStore.defaultId;
    // 读取本地 accounts.json 并用令牌自动恢复登录（与 Win 同一套持久化）。
    unawaited(AuthStore.preload().then((_) {
      if (!mounted) return;
      if (AuthStore.consumeExpiredNotice()) {
        AppToasts.showError('登录已过期', '部分账户令牌发生了变动');
      }
      _onAuth();
      unawaited(FortuneStore.prepare());
    }));
    _onAuth();
  }

  @override
  void dispose() {
    AuthStore.state.removeListener(_onAuth);
    ActivityStore.revision.removeListener(_onActivity);
    DataRefresher.stop();
    FriendStore.stopPolling();
    RealtimeClient.stop();
    ActivityMusic.stop();
    super.dispose();
  }

  /// 与 Win _onAuthChanged 一致：切号/登录/登出后刷新全部账号相关数据。
  void _onAuth() {
    final account = AuthStore.currentUserId;
    final accountChanged = account != _lastFriendAccount;
    if (accountChanged) {
      _lastFriendAccount = account;
      FriendStore.clear();
      ChatStore.clear();
      RealtimeClient.stop();
    }
    CurrencyStore.load();
    TaskRewardStore.load();
    MemberStore.load();
    MapStore.load();
    CartStore.load();
    WishlistStore.load();
    MessageStore.reset();
    MessageStore.load();
    FriendStore.load();
    if (AuthStore.signedIn) {
      FriendStore.startPolling();
      unawaited(RealtimeClient.start());
      CacheDownloader.requestFullSync();
    } else {
      FriendStore.stopPolling();
      RealtimeClient.stop();
    }
    if (mounted) setState(() {});
  }

  void _onActivity() {
    final id = ActivityStore.defaultId;
    if (id.isNotEmpty && id != _activityId) {
      if (mounted) setState(() => _activityId = id);
    }
  }

  void _select(_Tab tab) {
    if (tab == _tab) return;
    setState(() => _tab = tab);
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    return PopScope<Object?>(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        if (_tab != _Tab.store) {
          setState(() => _tab = _Tab.store);
          return;
        }
        if (_storeKey.currentState?.goBack() ?? false) return;
        SystemNavigator.pop();
      },
      child: AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarIconBrightness: Brightness.light,
        systemNavigationBarDividerColor: Colors.transparent,
        systemNavigationBarContrastEnforced: false,
      ),
      child: Scaffold(
          backgroundColor: Palette.appBg,
          // 商店首页由 AndroidStorePage 自绘大标题栏（含返回/3按钮/4标签），
          // 不叠 Win 顶栏与猪片余额。
          appBar: _tab == _Tab.store
              ? null
              : AppBar(
                  title: Text(_labels[_tab.index]),
                ),
          // 内容铺满全屏（含状态栏与导航栏区），液态玻璃胶囊悬浮在内容之上。
          body: Stack(
            fit: StackFit.expand,
            children: [
              IndexedStack(
                index: _tab.index,
                children: [
                  AndroidStorePage(key: _storeKey),
                  AndroidScrollFade(
                    builder: (controller) =>
                        _LibraryTab(activityId: _activityId, controller: controller),
                  ),
                  AndroidScrollFade(
                    builder: (controller) => _FriendsTab(
                      segment: _friendsSegment,
                      onSegment: (i) => setState(() => _friendsSegment = i),
                      onOpenLogin: () => showDialog<void>(
                        context: context,
                        builder: (_) => Dialog(
                          backgroundColor: Palette.panel,
                          child: _ScaledCard(
                            designWidth: 384,
                            designHeight: 560,
                            child: LoginPage(
                                onClose: () => Navigator.of(context).pop()),
                          ),
                        ),
                      ),
                      controller: controller,
                    ),
                  ),
                  AndroidScrollFade(
                    builder: (controller) => _CommunityTab(
                      segment: _communitySegment,
                      onSegment: (i) => setState(() => _communitySegment = i),
                      controller: controller,
                    ),
                  ),
                  AndroidScrollFade(
                    builder: (controller) => _MeTab(
                      onOpenLogin: () => showDialog<void>(
                        context: context,
                        builder: (_) => Dialog(
                          backgroundColor: Palette.panel,
                          child: _ScaledCard(
                            designWidth: 384,
                            designHeight: 560,
                            child: LoginPage(
                                onClose: () => Navigator.of(context).pop()),
                          ),
                        ),
                      ),
                      controller: controller,
                    ),
                  ),
                ],
              ),
              Positioned(
                left: kAndroidGap,
                right: kAndroidGap,
                bottom: kAndroidGap + bottomInset,
                child: FgGlassNavBar(
                  index: _tab.index,
                  onSelected: (i) => _select(_Tab.values[i]),
                  mobile: true,
                ),
              ),
            ],
          ),
      ),
      ),
    );
  }
}

/// 卡片等比适配：保持 Win 卡片内部布局完全不变，仅缩放到手机单列宽度。
class _ScaledCard extends StatelessWidget {
  const _ScaledCard({
    required this.designWidth,
    required this.designHeight,
    required this.child,
  });

  final double designWidth;
  final double designHeight;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final height = designHeight * (width / designWidth);
        return SizedBox(
          width: width,
          height: height,
          child: FittedBox(
            fit: BoxFit.fitWidth,
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: designWidth,
              height: designHeight,
              child: child,
            ),
          ),
        );
      },
    );
  }
}

/// Android 习惯分段切换器。
class _Segments extends StatelessWidget {
  const _Segments({
    required this.labels,
    required this.selected,
    required this.onChanged,
  });

  final List<String> labels;
  final int selected;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
      child: Row(
        children: [
          for (var i = 0; i < labels.length; i++)
            Expanded(
              child: Padding(
                padding: EdgeInsets.only(left: i == 0 ? 0 : 8),
                child: GestureDetector(
                  onTap: () => onChanged(i),
                  child: Container(
                    height: 40,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(12),
                      color: selected == i
                          ? Palette.accentSoft
                          : const Color(0x1AFFFFFF),
                      border: Border.all(
                        color: selected == i
                            ? Palette.accent
                            : const Color(0x22FFFFFF),
                      ),
                    ),
                    child: Text(
                      labels[i],
                      style: TextStyle(
                        fontSize: 14,
                        color:
                            selected == i ? Palette.accent : Palette.text,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _LibraryTab extends StatelessWidget {
  const _LibraryTab({required this.activityId, this.controller});

  final String activityId;
  final ScrollController? controller;

  @override
  Widget build(BuildContext context) {
    final id = activityId.isEmpty ? ActivityStore.defaultId : activityId;
    return ListView(controller: controller, 
      padding: EdgeInsets.fromLTRB(12, 8, 12, androidBottomReserve(context)),
      children: [
        _ScaledCard(
          designWidth: 272,
          designHeight: TrophyCard.height,
          child: TrophyCard(
            activityId: id,
            expandedHeight: 600,
          ),
        ),
        _ScaledCard(
          designWidth: 272,
          designHeight: ScheduleCard.height,
          child: ScheduleCard(
            activityId: id,
            expandedHeight: 600,
          ),
        ),
        _ScaledCard(
          designWidth: 272,
          designHeight: 480,
          child: DynamicCard(
            height: 480,
            expandedHeight: 900,
            contentWidth: 272,
            activityId: id,
          ),
        ),
        _ScaledCard(
          designWidth: 272,
          designHeight: StartGameBar.collapsedHeight,
          child: StartGameBar(activityId: id),
        ),
      ],
    );
  }
}

class _FriendsTab extends StatelessWidget {
  const _FriendsTab({
    required this.segment,
    required this.onSegment,
    required this.onOpenLogin,
    this.controller,
  });

  final int segment;
  final ValueChanged<int> onSegment;
  final VoidCallback onOpenLogin;
  final ScrollController? controller;

  @override
  Widget build(BuildContext context) {
    final guest = AuthStore.isGuest;
    return Column(
      children: [
        _Segments(
          labels: const ['好友', '邮箱'],
          selected: segment,
          onChanged: onSegment,
        ),
        Expanded(
          child: guest
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          segment == 0 ? '登录后查看好友列表' : '登录后查看个人邮箱',
                          style: const TextStyle(
                            fontSize: 15,
                            color: Palette.muted,
                          ),
                        ),
                        const SizedBox(height: 16),
                        FilledButton(
                          onPressed: onOpenLogin,
                          style: FilledButton.styleFrom(
                            backgroundColor: Palette.accent,
                            foregroundColor: Palette.chrome,
                          ),
                          child: const Text('链接 FGSteam 账户'),
                        ),
                      ],
                    ),
                  ),
                )
              : segment == 0
                  ? ListView(controller: controller, 
                      padding: EdgeInsets.fromLTRB(12, 0, 12, androidBottomReserve(context)),
                      children: [
                        _ScaledCard(
                          designWidth: 272,
                          designHeight: 1000,
                          child: FriendCard(contentWidth: 272),
                        ),
                      ],
                    )
                  : ListView(controller: controller, 
                      padding: EdgeInsets.only(bottom: androidBottomReserve(context)),
                      children: [
                        _ScaledCard(
                          designWidth: 864,
                          designHeight: 1120,
                          child: MailPage(),
                        ),
                      ],
                    ),
        ),
      ],
    );
  }
}

class _CommunityTab extends StatelessWidget {
  const _CommunityTab({
    required this.segment,
    required this.onSegment,
    this.controller,
  });

  final int segment;
  final ValueChanged<int> onSegment;
  final ScrollController? controller;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        _Segments(
          labels: const ['社区', '活动'],
          selected: segment,
          onChanged: onSegment,
        ),
        Expanded(
          child: segment == 0
              ? ListView(controller: controller, 
                  padding: EdgeInsets.only(bottom: androidBottomReserve(context)),
                  children: [
                    _ScaledCard(
                      designWidth: 736,
                      designHeight: 1120,
                      child: CommunityCard(maximized: false, collapsed: false),
                    ),
                  ],
                )
              : ListView(controller: controller, 
                  padding: EdgeInsets.only(bottom: androidBottomReserve(context)),
                  children: [
                    _ScaledCard(
                      designWidth: 864,
                      designHeight: 1120,
                      child: ActivityPage(),
                    ),
                  ],
                ),
        ),
      ],
    );
  }
}

class _MeTab extends StatefulWidget {
  const _MeTab({required this.onOpenLogin, this.controller});

  final VoidCallback onOpenLogin;
  final ScrollController? controller;

  @override
  State<_MeTab> createState() => _MeTabState();
}

class _MeTabState extends State<_MeTab> {
  @override
  void initState() {
    super.initState();
    unawaited(CurrencyStore.load());
  }

  @override
  Widget build(BuildContext context) {
    final auth = AuthStore.state.value;
    final signedIn = !AuthStore.isGuest;
    return ListView(controller: widget.controller, 
      padding: EdgeInsets.fromLTRB(12, 8, 12, androidBottomReserve(context)),
      children: [
        _section('账户'),
        _tile(
          title: signedIn ? (auth.nickname ?? auth.userId ?? '') : '链接 FGSteam 账户',
          subtitle: signedIn ? '${auth.userId}' : '登录以同步库存与邮件',
          trailing: signedIn ? '退出' : '登录',
          onTap: signedIn
              ? () => unawaited(AuthStore.signOut())
              : widget.onOpenLogin,
        ),
        _section('货币'),
        ValueListenableBuilder<Map<Currency, int>>(
          valueListenable: CurrencyStore.balances,
          builder: (context, balances, _) => Row(
            children: [
              for (final c in Currency.all)
                Expanded(
                  child: Card(
                    color: Palette.card,
                    margin: const EdgeInsets.only(right: 6),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Column(
                        children: [
                          Text(c.label,
                              style: TextStyle(fontSize: 12, color: c.tint)),
                          Text('${balances[c] ?? 0}',
                              style: const TextStyle(
                                  fontSize: 16, color: Palette.text)),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        _section('显示语言'),
        _tile(
          title: '显示语言',
          subtitle: kI18nLocaleNames[I18n.locale.value] ?? I18n.locale.value,
          onTap: _showLanguage,
        ),
        _section('个性设置'),
        _switchTile('启用顶栏歌词显示', LocalSettings.topBarLyrics,
            LocalSettings.setTopBarLyrics),
        _switchTile('隐身模式', LocalSettings.stealth, LocalSettings.setStealth),
        _switchTile('启用全局音乐播放', LocalSettings.musicGlobal,
            LocalSettings.setMusicGlobal),
        _switchTile('启用动态视频壁纸', LocalSettings.wallpaperVideo,
            LocalSettings.setWallpaperVideo),
        _switchTile('减少运势通知频率', LocalSettings.fortuneOncePerDay,
            LocalSettings.setFortuneOncePerDay),
        _switchTile('禁用运势通知音效', LocalSettings.fortuneSilent,
            LocalSettings.setFortuneSilent),
        _section('Element · 更新日志与工具'),
        _tile(
          title: '检查更新',
          subtitle: '同步应用与资源缓存',
          onTap: () => UpdateFlow.start(),
        ),
        _tile(
          title: '手动同步缓存',
          subtitle: '按官网清单增量下载缺失文件',
          onTap: () => unawaited(CacheDownloader.sync()),
        ),
        ValueListenableBuilder<int>(
          valueListenable: ChangelogStore.revision,
          builder: (context, _, __) {
            final notes = ChangelogStore.forElement(84);
            if (notes == null) return const SizedBox.shrink();
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _section(notes.title),
                _tile(
                  title: notes.version,
                  subtitle: notes.lines.join('\n'),
                ),
              ],
            );
          },
        ),
      ],
    );
  }

  Widget _section(String title) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 14, 4, 6),
        child: Text(
          title,
          style: const TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            color: Palette.accent,
          ),
        ),
      );

  Widget _tile({
    required String title,
    String? subtitle,
    String? trailing,
    VoidCallback? onTap,
  }) {
    return Card(
      color: Palette.card,
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        title: Text(title, style: const TextStyle(fontSize: 15)),
        subtitle: subtitle == null
            ? null
            : Text(subtitle, style: const TextStyle(fontSize: 12)),
        trailing: trailing == null
            ? null
            : Text(trailing,
                style: const TextStyle(fontSize: 13, color: Palette.accent)),
        onTap: onTap,
      ),
    );
  }

  Widget _switchTile(
    String title,
    ValueNotifier<bool> notifier,
    ValueChanged<bool> onChanged,
  ) {
    return ValueListenableBuilder<bool>(
      valueListenable: notifier,
      builder: (context, value, _) => Card(
        color: Palette.card,
        margin: const EdgeInsets.only(bottom: 8),
        child: SwitchListTile(
          title: Text(title, style: const TextStyle(fontSize: 15)),
          value: value,
          onChanged: onChanged,
          activeThumbColor: Palette.accent,
        ),
      ),
    );
  }

  void _showLanguage() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Palette.panel,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.symmetric(vertical: 8),
          children: [
            for (final code in kI18nLocales)
              ListTile(
                title: Text(
                  kI18nLocaleNames[code] ?? code,
                  style: TextStyle(
                    fontSize: 15,
                    color: code == I18n.locale.value
                        ? Palette.accent
                        : Palette.text,
                  ),
                ),
                onTap: () {
                  I18n.setLocale(code);
                  Navigator.of(ctx).pop();
                },
              ),
          ],
        ),
      ),
    );
  }
}
