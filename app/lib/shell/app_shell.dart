import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/gestures.dart' show kMiddleMouseButton, PointerDownEvent;
import 'package:flutter/services.dart';

import '../theme/fg_ui.dart';

import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:window_manager/legacy.dart';

import '../account/auth_store.dart';
import '../account/chat_store.dart';
import '../account/cart_store.dart';
import '../account/dock_collection_store.dart';
import '../account/friend_store.dart';
import '../account/member_store.dart';
import '../account/presence_store.dart';
import '../account/login_page.dart';
import '../account/wishlist_store.dart';
import '../account/message_store.dart';
import '../account/plugin_store.dart';
import '../activities/activity_asset_store.dart';
import '../activities/activity_catalog.dart';
import '../activities/activity_music.dart';
import '../activities/activity_store.dart';
import '../activities/event_store.dart';
import '../activities/community_leaderboard_store.dart';
import '../activities/price_history_store.dart';
import '../activities/dynamic_store.dart';
import '../activities/fortune_store.dart';
import '../activities/map_hot_store.dart';
import '../activities/map_store.dart';
import '../activities/map_stats_store.dart';
import '../activities/news_bundle_store.dart';
import '../activities/news_store.dart';
import '../activities/pian_shop_store.dart';
import '../activities/schedule_store.dart';
import '../activities/store_banner_store.dart';
import '../activities/store_carousel_store.dart';
import '../activities/task_reward_store.dart';
import '../activities/trophy_store.dart';
import '../currency/currency_store.dart';
import '../develop/develop_menu.dart';
import '../help/cache_downloader.dart';
import '../help/update_flow.dart';
import '../i18n/i18n.dart';
import '../local_settings.dart';
import '../net/data_refresher.dart';
import '../net/realtime_client.dart';
import '../net/server_heartbeat.dart';
import '../theme/grid.dart';
import '../theme/palette.dart';
import '../theme/spacing.dart';
import '../theme/typography.dart';
import '../theme/motion.dart';
import 'activity_backdrop.dart';
import 'activity_dock.dart';
import 'activity_page.dart';
import 'app_update_progress_bar.dart';
import 'cache_progress_bar.dart';
import 'music_lyrics_bar.dart';
import 'app_page.dart';
import 'nav_history.dart';
import 'app_toast.dart';
import 'dock_detail.dart';
import 'dock_detail_state.dart';
import 'dynamic_card.dart';
import 'start_game_bar.dart';
import 'store_card.dart';
import 'currency_bar.dart';
import 'glass_button.dart';
import 'level_bar.dart';
import 'plugin_card.dart';
import 'community_card.dart';
import 'community_home_page.dart';
import 'top_bar.dart';
import 'top_capsule_band.dart';
import 'news_island.dart';
import 'page_content.dart';
import 'quick_nav_capsules.dart';
import 'window_info_bar.dart';
import 'rail_icon.dart';
import 'schedule_card.dart';
import 'trophy_card.dart';
import 'window_preset.dart';

const double _kTopBarHeight = 56;
// 圆形按钮与中央导航空胶囊同高。
const double _kButtonSize = 44;
const List<String> _fontFallback = ['NotoEmoji', 'Segoe UI Emoji'];

class AppShell extends StatefulWidget {
  const AppShell({super.key, this.active = true, this.onFirstFrame});

  final bool active;
  final VoidCallback? onFirstFrame;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell>
    with WindowListener, SingleTickerProviderStateMixin {
  static const MethodChannel _windowChannel = MethodChannel('fgsteam/window');

  int _navIndex = 1;
  AppPage _page = AppPage.library;
  // 导航历史栈：每次导航把「导航前」的完整状态压栈，返回时弹出并恢复，
  // 行为与浏览器后退一致（按实际访问顺序，而非固定层级）。
  final List<NavSnapshot> _pageHistory = <NavSnapshot>[];
  /// 当前选中的活动 id：以 id 而非下标为准，云队列晚到/账号切换都不会错位。
  String _activityId = '';

  /// 底栏只在数据库活动目录与登录态都就绪后显示。
  /// 登录态晚到会让默认活动先按访客口径落定，因此两者缺一不可。
  bool get _dockReady => ActivityStore.loadedFromCloud && AuthStore.ready.isCompleted;

  int get _activityIndex {
    final ids = _dockActivities;
    if (ids.isEmpty) return 0;
    final index = ids.indexOf(_activityId);
    return index >= 0 ? index : 0;
  }

  // 唯一的窗口状态：最大化。普通状态下原生把窗口锁定在 33×20 的比例，
  // 内容按固定基准画布等比缩放；最大化时顶栏独立贴顶，其余内容居中放大。
  bool _windowMaximized = false;
  // 账户页打开：保留壁纸与顶栏，其余元素全部让位给三张玻璃卡片。
  // 修改密码已是账户页内的一个卡片形态，不再由顶栏菜单单独打开。
  bool _loginOpen = false;
  // 上一次已登录账户：切号时先清空好友卡，避免残留旧账户的列表/状态。
  String? _lastFriendAccount;
  // 账户态变化可能连发多次；只让最后一次的合集重载刷新界面，避免旧号数据覆盖新号。
  int _accountLoadGeneration = 0;

  // 壁纸擦写：上层液态玻璃 Ticker 每帧都会重建 AppShell，因此背景实例必须
  // 恒定；页面切换只通过通知器下发方向指令，壁纸 id 也单独通知，避免每帧
  // new ActivityBackdrop 造成重复解码与灰屏。
  late final ValueNotifier<WallpaperWipeCommand> _wallpaperCommand;
  late final ValueNotifier<String> _wallpaperId;
  late final Widget _background;

  /// 深色底始终存在；壁纸只是其上的可裁剪组件。这样擦除时不会露出其它色，
  /// 也不会改变 GlassScaffold 的 background 实例。
  Widget _buildBackground() => Stack(
    fit: StackFit.expand,
    children: [
      const ColoredBox(color: Palette.appBg),
      Positioned.fill(
        child: WallpaperWipeSurface(
          command: _wallpaperCommand,
          wallpaperId: _wallpaperId,
        ),
      ),
    ],
  );

  /// 当前合集真正显示在底栏的活动（默认=规则 9 格，自定义=非空槽位）。
  /// 壁纸/音乐必须跟着它走，否则切换合集后界面仍像停在默认合集。
  /// 自定义合集只保留账号已拥有的活动；默认合集照常全部显示。
  List<String> get _dockActivities {
    // 访客没有合集：壁纸/音乐跟随全部 display=1 的活动队列。
    if (AuthStore.isGuest) return ActivityCatalog.orderedIds;
    final slots = DockCollectionStore.currentSlots
        .where((id) => id.isNotEmpty)
        .toList();
    if (slots.isEmpty) return ActivityCatalog.ids;
    if (DockCollectionStore.activeIndex.value > 0) {
      final owned = MapStore.ownedActivityIds;
      if (owned.isNotEmpty) {
        final visible = slots.where(owned.contains).toList();
        if (visible.isNotEmpty) return visible;
      }
    }
    return slots;
  }

  String get _currentActivityId => _activityId;

  /// 数据库口径的默认活动：访客取最新已发行，登录态取最近未发行。
  String get _defaultActivityId => AuthStore.isGuest
      ? ActivityStore.latestReleasedId
      : ActivityCatalog.defaultId;

  /// 强制把默认活动写入选中项：云端目录就绪、账号切换、回库存首页都走这里。
  void _applyDefaultActivity() => _applyActivity(_defaultActivityId);

  void _applyActivity(String id) {
    if (_activityId != id) _activityId = id;
  }

  /// 当前 id 不在新队列（例如切到自定义合集）时才需要显式改选。
  void _ensureActivitySelection() {
    final ids = _dockActivities;
    if (ids.isEmpty) return;
    if (!ids.contains(_activityId)) _applyDefaultActivity();
  }

  void _syncWallpaperId() {
    final id = _currentActivityId;
    if (_wallpaperId.value != id) _wallpaperId.value = id;
  }

  @override
  void initState() {
    super.initState();
    // Android 单列：收起常驻好友卡列，让 23 格商店/社区卡铺满整屏宽。
    if (Platform.isAndroid) {
      FriendCard.maximized.value = false;
      FriendCard.collapsed.value = true;
    }
    // 20 秒一拍的全局数据实时刷新（与好友轮询/心跳同步）。
    DataRefresher.start();
    // 注册全局导航服务，供各卡片在自身导航动作前压栈、返回钮统一回退。
    NavHistory.capture = _captureNav;
    NavHistory.restore = _restoreNav;
    NavHistory.record = _recordNav;
    NavHistory.back = _goBack;
    NavHistory.backFromStoreDetail = _backFromStoreDetail;
    _wallpaperCommand = ValueNotifier(
      WallpaperWipeCommand.initial(_page == AppPage.library),
    );
    // 首帧只读数据库默认活动，不取任何本地兜底下标。
    _applyDefaultActivity();
    _wallpaperId = ValueNotifier<String>(_currentActivityId);
    _background = _buildBackground();
    ActivityStore.revision.addListener(_onActivitiesChanged);
    // 默认活动同时依赖活动目录与登录身份：两者都就绪后按最终身份重选一次，
    // 避免云端先到、令牌校验后到时错误地停在访客的「最新已发行」。
    unawaited(Future.wait<void>(<Future<void>>[
      AuthStore.ready.future,
      ActivityStore.ready.future,
    ]).then((_) {
      if (!mounted) return;
      setState(_applyDefaultActivity);
      _syncWallpaperId();
      _syncMusic();
      // Message 标签的粉色提示依赖登录身份：自动登录结束后才拉邮件。
      unawaited(MessageStore.load());
    }));
    if (Platform.isWindows) {
      _windowChannel.setMethodCallHandler(_onWindowCall);
      windowManager.addListener(this);
      queryWindowMaximized().then((value) {
        if (mounted && value != _windowMaximized) {
          setState(() => _windowMaximized = value);
        }
      });
    }
    if (widget.active) {
      _syncMusic();
    }
    // 活动中心：后台预热全部活动数据与背景图（已解码），切页时零加载帧。
    unawaited(
      EventStore.load().then(
        (_) => ActivityAssetStore.preload(
          EventStore.items.value.map((event) => event.name),
        ),
      ),
    );
    // 猪片商店目录：同步落盘缓存首帧即用，后台静默刷新，进入页面零等待。
    PianShopStore.warmupFromDisk();
    PianShopStore.warmup();
    // 任务与奖励页动态帖：本地 news.txt 预热，进入页面直接命中，无等待。
    // news.txt 被缓存下载器更新后会 reload 并自增 revision，这里监听后
    // 自动重拉动态帖/发言榜，无需重启或从不开界面。
    NewsBundleStore.revision.addListener(_onNewsRevision);
    DynamicStore.loadLatest();
    // 货币余额：先出本地缓存，再按登录令牌拉真实数据；失败不影响界面。
    CurrencyStore.load();
    DockCollectionStore.load();
    // 购物车：读取当前账号已加入的商品 id，未登录时为空集合。
    CartStore.load();
    // 愿望单：读取当前账号已加入的活动，未登录时为空集合。
    WishlistStore.load();
    // 地图分享码：云端 241_library_codes，按活动 id 过滤（库存页左下角开始游戏条）。
    MapStore.load();
    // 地图统计：云端 321_commu_maps 只读；后台接力领取剩余地图并回传结果。
    MapStatsStore.load();
    MapStatsStore.start();
    // 顶栏灵动岛新闻：云端 542_others_news 只读；后台每 12 小时采集一次。
    NewsStore.load();
    NewsStore.start();
    // 热销榜：当日 2 周游玩数快照与名次变更，由服务端每日统一计算。
    MapHotStore.load();
    // 商店横幅：广告表 + 日程优先级，和库存活动数据独立加载。
    StoreBannerStore.load();
    // 轮播数据在启动时就拉取，进入商店页时图片已就绪，不必等云端往返。
    // 商店 7 页（首页/热销/折扣/日历/愿望单/购物车/搜索）与库存 1 页的数据源
    // 全部在此预热：轮播、热销、横幅、购物车、愿望单、地图、地图统计、社区图片。
    unawaited(StoreCarouselStore.load().then((_) {
      if (mounted) CommunityHomePage.loadPictures();
    }));
    // 社区 7 页：排行榜两榜（发言/资产）预热；社区首页图片由轮播回包后触发。
    CommunityLeaderboardStore.load();
    // 插件 2 页（插件首页/小游戏）：清单元数据预热，进入即命中本地索引。
    PluginStore.load();
    // 登录态变化（登录/切号/退出）后立刻刷新余额。
    AuthStore.state.addListener(_onAuthChanged);
    // 音乐作用域在下拉菜单中改变时立即生效，无需重启或切页。
    LocalSettings.musicGlobal.addListener(_syncMusic);
    // 广告横幅会在每次进入商店页/回首页时重选；音乐必须跟随当前实际投放的广告。
    StoreBannerStore.current.addListener(_syncMusic);
    // 启动时用已保存的令牌自动登录（开屏已并行预取，这里不会重复校验）。
    AuthStore.preload().then((_) {
      if (!mounted) return;
      if (AuthStore.consumeExpiredNotice()) {
        AppToasts.showError('登录已过期', '部分账户令牌发生了变动');
      }
      _onAuthChanged();
      // 每日运势：开屏阶段即为当前账号读签/抽签并计入云端；
      // 通知与音效由开屏层在菜单擦除完成后触发（见 StartupRoot）。
      unawaited(FortuneStore.prepare());
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      widget.onFirstFrame?.call();
      // 线性更新流程已在开屏阶段启动（UpdateFlow 幂等）。此处兜底调用，
      // 覆盖绕过开屏直达主界面的路径；重复调用不会二次检查或下载。
      UpdateFlow.start();
    });
  }

  @override
  void didUpdateWidget(covariant AppShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.active && widget.active) {
      _syncMusic();
    }
  }

  /// 音乐作用域：默认只在库存页播放；「音乐媒体 - 全局」勾选后任意页面
  /// 都播放当前音乐。广告投放期内登录用户优先播放广告音乐，且跟随音乐
  /// 作用域：默认仅库存页，全局时扩散到任意页面。访客不受广告影响。
  void _syncMusic() {
    // 主界面在开屏/主菜单背后预构建时也会因为数据到达、切号等走到这里。
    // 这时绝不能抢占主菜单音乐：先停掉活动音乐，等 active 真正为 true 再播。
    if (!widget.active) {
      ActivityMusic.stop();
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !widget.active) return;
      // 是否处于音乐作用域：默认仅库存页，全局则任意页面。
      final inScope =
          _page == AppPage.library || LocalSettings.musicGlobal.value;
      if (!inScope) {
        ActivityMusic.stop();
        return;
      }
      // 访客权限极小，广告与其无关：只对登录用户做广告音乐劫持。
      final ad = AuthStore.isGuest ? null : StoreBannerStore.activeAd();
      if (ad != null) {
        ActivityMusic.playAd(ad.code);
        return;
      }
      final ids = _dockActivities;
      if (ids.isEmpty) {
        ActivityMusic.stop();
        return;
      }
      ActivityMusic.play(ids[_activityIndex % ids.length]);
    });
  }

  /// 原生窗口交互：焦点/最小化状态与最大化状态变化。
  Future<void> _onWindowCall(MethodCall call) async {
    switch (call.method) {
      case 'windowFocusChanged':
        // 原生直接上报焦点变化，避免 window_manager 的事件桥漏掉 blur。
        if (call.arguments is bool) {
          if (call.arguments == true) {
            PresenceStore.setForeground();
          } else {
            PresenceStore.setBackground();
          }
        }
        break;
      case 'windowMinimized':
        PresenceStore.setBackground();
        break;
      case 'windowRestored':
        PresenceStore.setForeground();
        break;
      case 'windowMaximizedChanged':
        // 原生确认几何变化后才切换布局，避免出现一帧“新布局 + 旧窗口”。
        if (call.arguments is bool &&
            mounted &&
            call.arguments != _windowMaximized) {
          setState(() => _windowMaximized = call.arguments as bool);
        }
        break;
    }
  }

  @override
  void dispose() {
    DataRefresher.stop();
    NavHistory.capture = null;
    NavHistory.restore = null;
    NavHistory.record = null;
    NavHistory.back = null;
    NavHistory.backFromStoreDetail = null;
    if (Platform.isWindows) {
      _windowChannel.setMethodCallHandler(null);
    }
    ActivityStore.revision.removeListener(_onActivitiesChanged);
    NewsBundleStore.revision.removeListener(_onNewsRevision);
    AuthStore.state.removeListener(_onAuthChanged);
    LocalSettings.musicGlobal.removeListener(_syncMusic);
    StoreBannerStore.current.removeListener(_syncMusic);
    PresenceStore.stop();
    FriendStore.stopPolling();
    RealtimeClient.stop();
    ActivityMusic.stop();
    _wallpaperCommand.dispose();
    _wallpaperId.dispose();
    if (Platform.isWindows) {
      windowManager.removeListener(this);
    }
    super.dispose();
  }

  /// 登录态变化：刷新货币（登出则回到空数据），并关掉登录页。
  void _onAuthChanged() {
    if (!mounted) return;
    // 账户 id 变化（登录新号/切号/退出）：立即清空好友卡，
    // 避免心跳或列表拉取在途期间仍显示上一账户的资料与在线状态。
    final account = AuthStore.currentUserId;
    final accountChanged = account != _lastFriendAccount;
    if (accountChanged) {
      _lastFriendAccount = account;
      FriendStore.clear();
      // 旧账号的频道订阅必须断开后再按新账号重连，否则会收到上一账号的回执。
      ChatStore.clear();
      RealtimeClient.stop();
    }
    // 切换账号后称号列表属于旧账号，直接回到好友列表。
    FriendCard.closeTitles();
    CurrencyStore.load();
    // 任务与奖励页：登录态就绪即预热签到/补签卡/奖励日志与会员档位，
    // 两者按账号去重，进入页面不再等 RPC 往返。
    TaskRewardStore.load();
    MemberStore.load();
    // 合集是异步拉取的：拉完必须重置活动下标并重建整壳，否则只有底栏刻度
    // 跟着新账号变，壁纸/音乐/四张卡还停在旧账号的活动上。
    unawaited(_reloadAccountContent(++_accountLoadGeneration, accountChanged));
    // 地图：登录态变化后重新拉 own library，切换账号/退出立即刷新拥有列表。
    MapStore.load();
    // 购物车：切号/退出后立即换成对应账号的数据。
    CartStore.load();
    // 愿望单：切号/退出后立即换成对应账号的数据。
    WishlistStore.load();
    // 个人邮箱：切号/退出立即清空缓存并按新身份重拉。
    MessageStore.reset();
    MessageStore.load();
    // 开发者选项仅 fgexpig007 可见：切到其它账户或登出时立刻收掉网格线，
    // 避免上一个账户留下的开发辅助层继续显示。
    if (!AuthStore.isDeveloper) showGridLines.value = false;
    // Realtime：登录后建立会话频道连接，登出断开；3 秒轮询仅作断线兜底。
    if (AuthStore.signedIn) {
      unawaited(RealtimeClient.start());
    } else {
      RealtimeClient.stop();
    }
    // 在线状态：登录后按当前窗口焦点启动心跳 + 好友状态轮询；登出则全部停止。
    // 断网遮罩直接复用这条心跳的结果，登录态不再额外发探测请求。
    ServerHeartbeat.setPresenceSource(AuthStore.signedIn);
    if (AuthStore.signedIn) {
      // 登录后补下访客阶段跳过的媒体（emoji/profile、详情资源）。
      // 缓存只增不减：登出不清缓存，重新登录也不重复下载。
      CacheDownloader.requestFullSync();
      FriendStore.startPolling();
      // 先把新账号的在线状态写入云端，再拉好友列表，
      // 否则好友列表会在心跳到达前读到新号默认 offline，切号后短暂显示离线。
      unawaited(_refreshPresenceThenFriends());
    } else {
      FriendStore.load();
      PresenceStore.stop();
      FriendStore.stopPolling();
    }
    setState(() {
      if (AuthStore.signedIn) {
        _loginOpen = false;
      } else {
        // 退出后成为访客：强制回到库存页并清空历史，杜绝残留的其它页面。
        if (_page != AppPage.library) {
          _pageHistory.clear();
          _page = AppPage.library;
          _navIndex = AppPage.navPages.indexOf(AppPage.library);
        }
        DockDetailState.close();
      }
    });
  }

  /// 账户态变化后重载合集：等云端结果回来再统一刷新整壳。
  /// 切号时先丢掉旧账号的详情草稿，并回到默认合集/默认活动；
  /// 同一账户的重复状态更新只重载数据，不重置用户当前选中的活动。
  Future<void> _reloadAccountContent(
    int generation,
    bool accountChanged,
  ) async {
    if (accountChanged && DockDetailState.expanded.value) {
      DockDetailState.expanded.value = false;
      DockCollectionStore.cancelEdit();
    }
    await DockCollectionStore.load();
    if (!mounted || generation != _accountLoadGeneration) return;
    if (accountChanged) {
      DockCollectionStore.activeIndex.value = 0;
      _applyDefaultActivity();
    } else {
      _ensureActivitySelection();
    }
    setState(() {});
    _syncWallpaperId();
    _syncMusic();
  }

  /// 登录/切号后：上报在线 → 等云端确认 → 刷新好友卡。
  Future<void> _refreshPresenceThenFriends() async {
    await PresenceStore.setForeground();
    if (!mounted || !AuthStore.signedIn) return;
    await FriendStore.load();
  }

  void _onActivitiesChanged() {
    if (!mounted) return;
    setState(() {
      if (_dockActivities.isEmpty) return;
      // 身份未就绪时不能定默认项：访客与登录口径不同，等最终身份到齐后
      // 由 ready 回调统一重选，避免先落到「最新已发行」再改。
      if (!AuthStore.ready.isCompleted) return;
      _applyDefaultActivity();
    });
    _syncWallpaperId();
    StoreBannerStore.load();
    if (widget.active) {
      _syncMusic();
    }
  }

  /// news.txt 被缓存下载器更新并 reload 后触发：重拉依赖本地帖子的三个
  /// 数据源，令动态卡/评论/发言榜在当前会话内立即刷新，无需重启 App。
  void _onNewsRevision() {
    if (!mounted) return;
    unawaited(DynamicStore.loadLatest());
    unawaited(CommunityLeaderboardStore.load());
    final activityId = _currentActivityId;
    if (activityId.isNotEmpty) unawaited(DynamicStore.load(activityId));
  }

  Future<void> _toggleMaximize() async {
    // 图标与布局都等原生确认 windowMaximizedChanged 后再变，避免出现一帧
    // “新布局 + 旧窗口几何”。普通窗口的拖拽缩放由原生锁定宽高比。
    try {
      await setWindowMaximized(!_windowMaximized);
    } catch (_) {
      // 原生窗口不可用时保持当前状态。
    }
  }

  /// 网格提示线：移除顶栏井字按钮后改由 app 空白处单击鼠标中键切换。
  /// 仍仅管理员可用，避免普通账户误触开发辅助层。
  void _onMiddleClickGrid(PointerDownEvent event) {
    if (event.buttons & kMiddleMouseButton == 0) return;
    if (!AuthStore.isDeveloper) return;
    showGridLines.value = !showGridLines.value;
  }

  // ---- 在线状态：窗口焦点即 app 前后台 ----

  /// 隐身开关：先落本地设置，再立即用新口径重报心跳并刷新好友卡，
  /// 自己看到 invisible（显示隐身），他人由云端映射为 offline。
  Future<void> _toggleStealth() async {
    LocalSettings.setStealth(!LocalSettings.stealth.value);
    await PresenceStore.refresh();
    if (!mounted || !AuthStore.signedIn) return;
    await FriendStore.load();
  }

  @override
  void onWindowFocus() {
    PresenceStore.setForeground();
  }

  @override
  void onWindowBlur() {
    PresenceStore.setBackground();
  }

  @override
  void onWindowMinimize() {
    PresenceStore.setBackground();
  }

  @override
  void onWindowRestore() {
    PresenceStore.setForeground();
  }

  @override
  void onWindowClose() {
    // 关闭：先停心跳，再以单次 2 秒请求上报 offline；来不及则由服务端 30 秒超时兜底。
    PresenceStore.shutdown();
    FriendStore.stopPolling();
    RealtimeClient.stop();
  }

  /// 同步导航页下标：若目标页属于导航页则更新，否则保留上次导航选中项。
  void _syncNavIndex(AppPage page) {
    final index = AppPage.navPages.indexOf(page);
    if (index >= 0) _navIndex = index;
  }

  /// 次要页：非导航胶囊页且非库存（更新日志、下载、我的等）。
  bool _isSecondary(AppPage page) =>
      !AppPage.navPages.contains(page) && page != AppPage.library;

  /// 非导航页没有胶囊位置，按库存右侧处理。
  int _pageSideRank(AppPage page) {
    final index = AppPage.navPages.indexOf(page);
    if (index >= 0) return index;
    return AppPage.navPages.indexOf(AppPage.library) + 1;
  }

  /// 按“来源/目标页相对库存胶囊的位置”决定壁纸擦写方向。
  /// 胶囊顺序：商店 → 库存 → 社区 → 插件。
  /// 次要页（更新日志等）没有胶囊位置，改用垂直擦写：
  /// 库存 → 次要页从上往下擦除；次要页 → 库存从下往上擦写。
  void _queueWallpaperWipe(AppPage from, AppPage to) {
    final fromLibrary = from == AppPage.library;
    final toLibrary = to == AppPage.library;
    if (fromLibrary == toLibrary) return;

    final otherPage = fromLibrary ? to : from;
    final WallpaperWipeDirection direction;
    if (_isSecondary(otherPage)) {
      direction = toLibrary
          ? WallpaperWipeDirection.revealFromBottom
          : WallpaperWipeDirection.eraseToBottom;
    } else {
      final libraryRank = AppPage.navPages.indexOf(AppPage.library);
      final otherOnLeft = _pageSideRank(otherPage) < libraryRank;
      // 用户实测后确认上一版方向全部相反，这里按实际视觉反转。
      direction = toLibrary
          ? (otherOnLeft
                ? WallpaperWipeDirection.revealFromRight
                : WallpaperWipeDirection.revealFromLeft)
          : (otherOnLeft
                ? WallpaperWipeDirection.eraseToRight
                : WallpaperWipeDirection.eraseToLeft);
    }
    _wallpaperCommand.value = WallpaperWipeCommand(
      visible: toLibrary,
      direction: direction,
    );
  }

  /// 统一页面跳转入口：切页 + 下发壁纸擦写 + 音乐同步，当前页压入历史栈。
  /// 页面切换不带控件位移动画，直接 setState 生效。
  void _navigateTo(AppPage page) {
    if (page == _page) return;
    // 访客权限：只允许库存页。其它页面入口一律拦截，避免从菜单/详情页绕入。
    if (AuthStore.isGuest && page != AppPage.library) return;
    // 先捕获「离开前」完整状态（含详情/子页），再收起详情、切页。
    _recordNav();
    _closeDockDetail();
    final from = _page;
    _queueWallpaperWipe(from, page);
    setState(() {
      _page = page;
      _syncNavIndex(page);
    });
    _syncMusic();
  }

  /// 全局规则：点顶栏胶囊里的项 = 跳到对应页面的首页。
  /// 在库存详情页再点「库存」不再是原地不动，而是丢弃草稿、收起详情并
  /// 回到库存默认活动；其余胶囊项走统一跳转入口。
  /// 从其它页面切回库存时保留原有的选中合集/活动，不重置回默认。
  void _selectNav(int index) {
    final pages = Platform.isAndroid ? FgGlassNavBar.mobilePages : AppPage.navPages;
    if (index < 0 || index >= pages.length) return;
    final page = pages[index];
    if (page == _page) {
      // 点当前胶囊回首页同样是一次导航，压栈以便返回时回到原站点。
      _recordNav();
      _closeDockDetail();
      if (page == AppPage.library) _resetLibraryHome();
      if (page == AppPage.store) StoreCard.resetHome();
      if (page == AppPage.community) CommunityCard.resetHome();
      if (page == AppPage.plugins) PluginCard.resetHome();
      setState(() {});
      _syncWallpaperId();
      _syncMusic();
      return;
    }
    _navigateTo(page);
  }

  /// 库存首页：默认合集 + 默认活动，清掉自定义合集的残留选中。
  void _resetLibraryHome() {
    DockCollectionStore.activeIndex.value = 0;
    _applyDefaultActivity();
  }

  void _openPage(AppPage page) => _navigateTo(page);

  /// 捕获当前完整导航状态。各卡片未挂载时由其静态快照保留最后一次状态。
  NavSnapshot _captureNav() => NavSnapshot(
        page: _page,
        store: StoreCard.captureNav(),
        community: CommunityCard.captureNav(),
        plugin: PluginCard.captureNav(),
        library: LibraryNav(detailOpen: DockDetailState.expanded.value),
      );

  /// 记录一次导航：把「导航前」状态压栈。浏览器式返回据此逐步回退。
  void _recordNav() {
    _pageHistory.add(_captureNav());
  }

  /// 恢复快照：切回目标主页面，并让各卡片回到快照记录的子页状态。
  void _restoreNav(NavSnapshot snapshot) {
    final from = _page;
    if (snapshot.page != _page) {
      _queueWallpaperWipe(from, snapshot.page);
      setState(() {
        _page = snapshot.page;
        _syncNavIndex(snapshot.page);
      });
      _syncMusic();
    }
    StoreCard.restoreNav(snapshot.store);
    CommunityCard.restoreNav(snapshot.community);
    PluginCard.restoreNav(snapshot.plugin);
    // 库存详情的展开/收起必须走专用方法，保证合集编辑态、活动下标、
    // 壁纸与音乐一并同步（不能直接改 expanded.value）。
    if (!snapshot.library.detailOpen && DockDetailState.expanded.value) {
      _closeDockDetail();
    } else if (snapshot.library.detailOpen &&
        !DockDetailState.expanded.value) {
      DockCollectionStore.beginEdit();
      DockDetailState.expanded.value = true;
    }
  }

  /// 浏览器式返回：弹栈顶快照并恢复；栈空则无动作。
  void _goBack() {
    if (_pageHistory.isEmpty) return;
    final snapshot = _pageHistory.removeLast();
    _restoreNav(snapshot);
  }

  /// 商品详情页左上角返回：恢复到进入详情前的商店页，并丢弃这次进详情后
  /// 产生的全部历史（包括中途去过的其它主页面）。目标快照本身也出栈，
  /// 因此下一次全局返回会回到该商店页的上一步。
  bool _backFromStoreDetail() {
    final current = _captureNav();
    if (current.store.detailId == null) return false;

    var targetIndex = -1;
    for (var i = _pageHistory.length - 1; i >= 0; i--) {
      final candidate = _pageHistory[i];
      if (candidate.page != AppPage.store ||
          candidate.store.detailId != null) {
        continue;
      }
      // 优先匹配同一个商店子页/搜索态；找不到时退回最近一次「无详情」的
      // 商店快照，避免详情期间切过主页面后无法定位来源。
      if (candidate.store.section == current.store.section &&
          candidate.store.searchOpen == current.store.searchOpen) {
        targetIndex = i;
        break;
      }
      if (targetIndex < 0) targetIndex = i;
    }

    if (targetIndex >= 0) {
      final target = _pageHistory[targetIndex];
      _pageHistory.removeRange(targetIndex, _pageHistory.length);
      _restoreNav(target);
      return true;
    }

    // 历史栈里没有来源快照（例如直接从外部状态恢复出详情）：至少回到
    // 当前商店子页的列表态，不清空更早的历史。
    _restoreNav(NavSnapshot(
      page: AppPage.store,
      store: StoreNav(
        section: current.store.section,
        searchOpen: current.store.searchOpen,
      ),
      community: current.community,
      plugin: current.plugin,
      library: current.library,
    ));
    return true;
  }

  /// 历史栈非空即可返回（左上角按钮是否可点）。
  bool _canBackSubPage() => _pageHistory.isNotEmpty;

  void _selectActivity(int index) {
    final ids = _dockActivities;
    if (index < 0 || index >= ids.length) return;
    _applyActivity(ids[index]);
    setState(() {});
    _syncWallpaperId();
    _syncMusic();
  }

  /// 点击刻度条：内容区+底栏整体平移让位，不改动任何卡片的展开状态，
  /// 避免在进出详情时触发左列单独的重排动画。
  void _openDockDetail() {
    // 打开库存详情是一次导航，压栈以便返回按钮回到库存列表。
    _recordNav();
    DockCollectionStore.beginEdit();
    DockDetailState.expanded.value = true;
  }

  /// 收起库存详情。详情里可能已切到另一个合集，必须同步重置活动下标，
  /// 并把壁纸/音乐一起切过去，否则返回后只有刻度变了，内容还是旧合集。
  void _closeDockDetail() {
    if (!DockDetailState.expanded.value) return;
    DockCollectionStore.cancelEdit();
    DockDetailState.expanded.value = false;
    if (DockCollectionStore.activeIndex.value <= 0) {
      _applyDefaultActivity();
    } else {
      final ids = _dockActivities;
      if (ids.isNotEmpty) _applyActivity(ids.first);
    }
    setState(() {});
    _syncWallpaperId();
    _syncMusic();
  }

  /// 滚轮 / 左右箭头 / 长按拖动刻度线切换合集。
  void _selectDockCollection(int index) {
    if (index == DockCollectionStore.activeIndex.value) return;
    DockCollectionStore.activeIndex.value = index;
    // 切到默认合集时恢复大改前的固定规则默认选中项；自定义合集直接选中
    // 第 1 个，避免底栏视觉中心停在旧合集的位置而显示错乱。
    if (index <= 0) {
      _applyDefaultActivity();
    } else {
      // 自定义合集：底栏默认选中第 1 个。
      final ids = _dockActivities;
      if (ids.isNotEmpty) _applyActivity(ids.first);
    }
    DockCollectionStore.revision.value++;
    setState(() {});
    _syncWallpaperId();
    _syncMusic();
  }

  @override
  Widget build(BuildContext context) {
    // 必须与壁纸同源：_activityIndex 是当前合集槽位内的下标，而不是全局
    // 活动目录的下标。否则切到自定义合集后壁纸变了，四张卡还在读默认合集。
    final activityId = _currentActivityId;
    final isLibrary = _page == AppPage.library;
    // 账户页打开时只保留壁纸与顶栏标题行，胶囊导航、好友卡、底栏一律让位。
    final authPageOpen = _loginOpen;
    // 圆角导航胶囊只在四个导航页（及其子页）显示；其余页面在相同位置
    // 居中显示大字号主要色的页面标题。
    final isAndroid = Platform.isAndroid;
    final mobilePages = FgGlassNavBar.mobilePages;
    final showCapsule = isAndroid
        ? mobilePages.contains(_page)
        : AppPage.navPages.contains(_page);
    // 灵动岛形变胶囊本体：把顶栏导航胶囊交给 NewsIslandOverlay，由它在原位
    // 形变成新闻卡；非导航页 / 登录页 / 访客不参与。
    // Android 单列 5 导航改为底部悬浮玻璃条，不占用顶栏胶囊位。
    final islandNav = !isAndroid && showCapsule && !authPageOpen && !AuthStore.isGuest
        ? FgGlassNavBar(index: _navIndex, onSelected: _selectNav)
        : null;

    // 顶栏在最大化时由 _WindowCanvas 单独贴在窗口最上方；普通窗口里仍属于
    // 固定基准画布的一部分，随画布一起等比缩放。
    final topBar = ValueListenableBuilder<bool>(
      valueListenable: DockDetailState.expanded,
      builder: (context, detailExpanded, _) => ValueListenableBuilder<bool>(
        valueListenable: PluginCard.detailOpen,
        builder: (context, pluginDetailOpen, _) => TopBar(
          maximized: _windowMaximized,
          onToggleMaximize: _toggleMaximize,
          canBack: _pageHistory.isNotEmpty ||
              detailExpanded ||
              pluginDetailOpen ||
              _canBackSubPage(),
          onBack: _goBack,
          onOpenChangelog: () => _openPage(AppPage.changelog),
          onOpenLogin: () => setState(() => _loginOpen = true),
          onToggleStealth: _toggleStealth,
        ),
      ),
    );

    final shell = DefaultTextStyle(
      style: FgText.regular(color: Palette.text, fontSize: FgType.medium),
      child: GlassScaffold(
        // 真实背景已经提到壳外面（见下面的 content）：这里是**透明**的一层，
        // 只用来让 CupertinoPageScaffold 不要自己铺不透明底色。
        background: const SizedBox.expand(
          child: ColoredBox(color: Color(0x00000000)),
        ),
        // 关闭背景 GPU 纹理采样：壁纸是深色底+渐变，玻璃用合成 frost 即可。
        // 采样会在窗口 resize 时逐帧重新捕获背景，导致壁纸闪烁与缩放延迟。
        enableBackgroundSampling: false,
        extendBody: false,
        appBarHeight: _kTopBarHeight,
        // 最大化时真实顶栏由 _WindowCanvas 画在画布之外，这里仍保留一段
        // 不可见的 56px 占位：更新日志/邮箱页按内容区（标签栏下方）居中，
        // 否则会以整块画布居中，视觉上比窗口化时偏上 28px。
        appBar: _windowMaximized ? const SizedBox.shrink() : topBar,
        // 占位 appBar 不应触发额外的顶部虚化。
        topEdgeFade: _windowMaximized ? false : null,
        // 账户页：三张卡片（修改密码/快速登录/登录）共用一个容器，
        // 打开时重建一次即可，形态切换与动画由 LoginPage 内部管理。
        body: SafeArea(
          top: false,
          child: authPageOpen
              ? LoginPage(onClose: () => setState(() => _loginOpen = false))
              : PageContent(page: _page),
        ),
      ),
    );

    final content = Stack(
      fit: StackFit.expand,
      children: [
        // 背景已提到画布外面（见 _WindowCanvas）：库存壁纸始终铺满整个
        // 客户区，最大化时也不会被居中画布两侧的留白截断。
        Stack(
          fit: StackFit.expand,
          children: [
            shell,
            // 全 app 点击空白处收起展开卡片：置于 shell 之上、底栏/顶栏/
              // 左列卡片/好友卡之下。这些交互控件在上层优先命中，除它们之外
              // 的任意空白区域（不限内容区）都落到本层，收起当前展开态。
              // 顶栏区域（窗口标题栏 + 胶囊导航带，至 bandTop+bandHeight）
              // 不参与收起判定：本层 top 从顶栏下边界开始，顶栏空白点击不透传。
              // 仅库存页、有卡片展开且未登录时存在，四态互斥。
              if (isLibrary && !authPageOpen)
                ValueListenableBuilder<bool>(
                  valueListenable: TrophyCard.expanded,
                  builder: (context, trophyExpanded, _) => ValueListenableBuilder<bool>(
                    valueListenable: ScheduleCard.expanded,
                    builder: (context, scheduleExpanded, _) =>
                        ValueListenableBuilder<bool>(
                          valueListenable: DynamicCard.expanded,
                          builder: (context, dynamicExpanded, _) =>
                              ValueListenableBuilder<bool>(
                                valueListenable: StartGameBar.expanded,
                                builder: (context, mapExpanded, _) =>
                                    ValueListenableBuilder<bool>(
                                      valueListenable: FriendCard.maximized,
                                      builder: (context, friendMaximized, _) =>
                                          trophyExpanded ||
                                              scheduleExpanded ||
                                              dynamicExpanded ||
                                              mapExpanded ||
                                              friendMaximized
                                          ? Positioned(
                                              // 顶栏区域不参与收起：从胶囊带下边界往下铺满。
                                              left: 0,
                                              right: 0,
                                              top:
                                                  CurrencyBar.bandTop +
                                                  CurrencyBar.bandHeight,
                                              bottom: 0,
                                              child: GestureDetector(
                                                behavior:
                                                    HitTestBehavior.opaque,
                                                onTap: () {
                                                  if (TrophyCard
                                                      .expanded
                                                      .value) {
                                                    TrophyCard.toggleExpanded();
                                                  } else if (ScheduleCard
                                                      .expanded
                                                      .value) {
                                                    ScheduleCard.toggleExpanded();
                                                  } else if (DynamicCard
                                                      .expanded
                                                      .value) {
                                                    DynamicCard.toggleExpanded();
                                                  } else if (StartGameBar
                                                      .expanded
                                                      .value) {
                                                    StartGameBar.toggleExpanded();
                                                  } else if (FriendCard
                                                      .maximized
                                                      .value) {
                                                    FriendCard.toggleMaximized();
                                                  }
                                                },
                                              ),
                                            )
                                          : const SizedBox.shrink(),
                                    ),
                              ),
                        ),
                  ),
                ),
              // 胶囊行上沿的两条进度条：绿色为 App 更新下载，
              // 粉色为资源缓存同步。App 更新优先显示在最上层。
              Positioned(
                left: 0,
                right: 0,
                top: 0,
                height: CurrencyBar.bandTop,
                child: Stack(
                  children: [
                    if (!_windowMaximized) const MusicLyricsBar(),
                    const CacheProgressBar(),
                    const AppUpdateProgressBar(),
                  ],
                ),
              ),
              // 顶栏圆角胶囊行：中央导航 + 右侧货币。
              // 与页面内容、底栏共用 42 格宽度上限，窗口再宽也不外扩。
              // 登录页 / 改密页、以及访客整行隐藏。
              if (!authPageOpen && !AuthStore.isGuest)
                Positioned(
                  key: const ValueKey('top-capsule-band'),
                  left: 0,
                  right: 0,
                  top: CurrencyBar.bandTop,
                  height: CurrencyBar.bandHeight,
                  // 顶栏是固定元素：切页时始终原位常驻，不参与位移动画。
                  // 选中胶囊为 GlassTabBar.bottom 库默认实现（含自身滑动）。
                  child: TopCapsuleBand(
                    showExtras: showCapsule,
                    // 行左侧三枚 2.5×1 格圆角胶囊：邮箱 / 活动 / 宠物。
                    // 邮箱取代原顶栏 Message 文字入口，后两者暂为空页。
                    // 与右侧货币同受 showExtras 控制：仅主要导航页出现。
                    left: QuickNavCapsules(
                      onOpenMail: () => _openPage(AppPage.message),
                      onOpenActivity: () => _openPage(AppPage.activity),
                      onOpenPet: () => _openPage(AppPage.pet),
                      onlyActivity: isAndroid,
                    ),
                    // 导航胶囊本体已交给 NewsIslandOverlay 做形变，原位只留
                    // 同尺寸占位维持货币条对齐；非导航页仍显示页面标题。
                    center: islandNav != null
                        ? const SizedBox(
                            width: NewsIsland.collapsedWidth,
                            height: NewsIsland.collapsedHeight,
                          )
                        : _page == AppPage.activity
                            ? ValueListenableBuilder<String>(
                                valueListenable: ActivityPage.title,
                                builder: (context, title, _) =>
                                    _PageTitle(title: title),
                              )
                            : _PageTitle(title: _page.heading),
                  ),
                ),
              // 满高度好友卡：仅主要导航页显示（沿用原用户大卡的显示范围）。
              // 右对齐、距内容带右边界 1 间距；上、下各距参照边界 1 格（32px）——
              // 上边界始终是圆角胶囊行下边界；下边界有底栏时取底栏选中卡的
              // 上边界，没有底栏时取 app 下边界。位置/尺寸变化走平滑过渡动画。
              // 登录页 / 改密页同样隐藏。
              // 访客仍可浏览库存左列四卡（成就/日程/动态/开始游戏），
              // 这里只隐藏好友卡，不再把整列内容一起裁掉。
              if (showCapsule && !authPageOpen)
                Positioned.fill(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      // 固定尺寸动画期间整壳已 offstage；正常状态下这里始终
                      // 使用真实窗口高度，不再存在拖动冻结高度的分支。
                      final maxH = constraints.maxHeight;
                      final bandWidth =
                          constraints.maxWidth < FgGrid.maxContentWidth
                          ? constraints.maxWidth
                          : FgGrid.maxContentWidth;
                      // 底栏 bottom=8 + dock 高度 = 选中卡上边界距窗口底。
                      final dockSelectedTop =
                          8 + ActivityDock.heightFor(constraints.biggest);
                      final bottomGap = isLibrary
                          ? dockSelectedTop + FgGrid.cell
                          : FgGrid.cell;
                      // 库存页左侧一列可用高度：从胶囊行下边界 + 1 格，
                      // 到开始游戏距底栏的固定下边界；动态卡吃掉剩余空间。
                      final leftColumnTop =
                          CurrencyBar.bandTop +
                          CurrencyBar.bandHeight +
                          FgGrid.cell;
                      final leftBottomInset =
                          dockSelectedTop + 2 * FgSpacing.gap;
                      final dynamicCardHeight =
                          maxH -
                          leftColumnTop -
                          leftBottomInset -
                          TrophyCard.height -
                          ScheduleCard.height -
                          StartGameBar.collapsedHeight -
                          3 * FgSpacing.gap;

                      // 四块 + 两条指示条的锚定计算集中于此，两处 builder 共用，
                      // 保证指示条始终贴在各自卡片底部间距里，随三向挤压一起移动。
                      final trophyExpandedHeight =
                          maxH - bottomGap - leftColumnTop;
                      final startTopCollapsed =
                          maxH - leftBottomInset - StartGameBar.collapsedHeight;
                      final mapExtraFull =
                          StartGameBar.expandedHeightFor(
                            MapStore.mapsOf(activityId).length,
                          ) -
                          StartGameBar.stripHeight;

                      // 返回四块 top 与三条指示条 top；相邻块间距恒为 1 间距，
                      // 挤压源增长多少，被挤方块就位移多少（"被推走"而非自移动）。
                      // 四个展开态互斥：成就向下撑、日程上下撑、动态上下撑、地图向上撑。
                      ({
                        double trophyTop,
                        double scheduleTop,
                        double dynamicTop,
                        double startTop,
                        double trophyHintTop,
                        double scheduleHintTop,
                        double dynamicHintTop,
                      })
                      columnFor(
                        bool trophyExpanded,
                        bool scheduleExpanded,
                        bool dynamicExpanded,
                        bool mapExpanded,
                        double detailShift,
                      ) {
                        final mapExtra = mapExpanded ? mapExtraFull : 0.0;
                        // 日程卡高度（展开撑满内容区）。
                        final scheduleCardHeight = scheduleExpanded
                            ? trophyExpandedHeight
                            : ScheduleCard.height;
                        double trophyTop;
                        double scheduleTop;
                        double dynamicTop;
                        double startTop;
                        if (dynamicExpanded) {
                          // 动态卡撑满内容区：上方成就+日程被推出顶部，
                          // 下方开始游戏条被推出底部。
                          dynamicTop = leftColumnTop;
                          startTop =
                              leftColumnTop +
                              trophyExpandedHeight +
                              FgSpacing.gap;
                          scheduleTop =
                              dynamicTop - FgSpacing.gap - ScheduleCard.height;
                          trophyTop =
                              scheduleTop - FgSpacing.gap - TrophyCard.height;
                        } else if (scheduleExpanded) {
                          // 日程卡撑满内容区：成就推出顶部，动态+开始推出底部。
                          scheduleTop = leftColumnTop;
                          dynamicTop =
                              scheduleTop +
                              trophyExpandedHeight +
                              FgSpacing.gap;
                          startTop =
                              dynamicTop + dynamicCardHeight + FgSpacing.gap;
                          trophyTop =
                              scheduleTop - FgSpacing.gap - TrophyCard.height;
                        } else if (trophyExpanded) {
                          // 顶部成就卡向下撑：其余紧贴其底边被推走。
                          trophyTop = leftColumnTop;
                          scheduleTop =
                              leftColumnTop +
                              trophyExpandedHeight +
                              FgSpacing.gap;
                          dynamicTop =
                              scheduleTop + ScheduleCard.height + FgSpacing.gap;
                          startTop =
                              dynamicTop + dynamicCardHeight + FgSpacing.gap;
                        } else if (mapExpanded) {
                          // 底部地图列表向上撑：上面三块紧贴其顶边被推走。
                          startTop = startTopCollapsed - mapExtra;
                          dynamicTop =
                              startTop - FgSpacing.gap - dynamicCardHeight;
                          scheduleTop =
                              dynamicTop - FgSpacing.gap - ScheduleCard.height;
                          trophyTop =
                              scheduleTop - FgSpacing.gap - TrophyCard.height;
                        } else {
                          trophyTop = leftColumnTop;
                          scheduleTop =
                              leftColumnTop + TrophyCard.height + FgSpacing.gap;
                          dynamicTop =
                              scheduleTop + ScheduleCard.height + FgSpacing.gap;
                          startTop = startTopCollapsed;
                        }
                        // 详情进出时所有元素同步平移同一个量：四卡、指示条
                        // 一起移动，视觉上就是一个整体；展开态不变，因此不会
                        // 触发任何内部的单独重排动画。
                        trophyTop += detailShift;
                        scheduleTop += detailShift;
                        dynamicTop += detailShift;
                        startTop += detailShift;
                        final trophyCardHeight = trophyExpanded
                            ? trophyExpandedHeight
                            : TrophyCard.height;
                        final dynamicCardHeightNow = dynamicExpanded
                            ? trophyExpandedHeight
                            : dynamicCardHeight;
                        return (
                          trophyTop: trophyTop,
                          scheduleTop: scheduleTop,
                          dynamicTop: dynamicTop,
                          startTop: startTop,
                          trophyHintTop:
                              trophyTop +
                              trophyCardHeight -
                              TrophyCard.hintAreaHeight,
                          scheduleHintTop:
                              scheduleTop +
                              scheduleCardHeight -
                              ScheduleCard.hintAreaHeight,
                          dynamicHintTop:
                              dynamicTop +
                              dynamicCardHeightNow -
                              DynamicCard.hintAreaHeight,
                        );
                      }

                      return ValueListenableBuilder<bool>(
                        valueListenable: DockDetailState.expanded,
                        builder: (context, detailExpanded, _) {
                          // 详情进出时所有元素同步上移同一距离；平时为 0，
                          // 各卡片保持独立的伸缩/挤压动画，不被整体容器包裹。
                          // 上移后顶部不超过胶囊行下 1 格，由外层固定 ClipRect 裁掉。
                          final detailShift = detailExpanded
                              ? -(maxH - leftColumnTop)
                              : 0.0;
                          return Center(
                            child: SizedBox(
                              width: bandWidth,
                              height: maxH,
                              child: Stack(
                                fit: StackFit.expand,
                                clipBehavior: Clip.none,
                                children: [
                                  // 固定裁剪窗口：上边界=胶囊行下 1 格、下边界=底栏上方。
                                  // 被挤出上下的卡片在此截断，不出现在内容区外。
                                  // 裁剪下边界跟随底栏有无平滑过渡：好友卡的 bottom 也是
                                  // bottomGap，两者用同一时长/曲线才能保证「变长变短」
                                  // 在切页两个方向都可见（否则裁剪瞬间到位吃掉动画）。
                                  TweenAnimationBuilder<double>(
                                    key: const ValueKey('content-clip'),
                                    duration: FgMotion.of(280),
                                    curve: Curves.easeOutCubic,
                                    tween: Tween<double>(end: maxH - bottomGap),
                                    builder: (context, clipBottom, child) =>
                                        ClipRect(
                                          clipper: _ContentClipper(
                                            leftColumnTop,
                                            clipBottom,
                                          ),
                                          child: child,
                                        ),
                                    child: Stack(
                                      clipBehavior: Clip.none,
                                      children: [
                                        // 页面专属卡片层（库存四卡/商店/社区/插件及提示条）。
                                        // 次要页与主要页之间不做切换动画；好友卡层在下方常驻。
                                        // 内部 Stack 撑满外层，保证各 AnimatedPositioned
                                        // 的绝对定位坐标系不变。
                                        Stack(
                                          fit: StackFit.expand,
                                          clipBehavior: Clip.none,
                                          children: [
                                        // 库存页左列：四块独立定位 + 四向挤压。
                                        // ① 成就卡（顶）② 日程卡 ③ 动态卡 ④ 开始游戏+地图（底）。
                                        // - 成就卡展开（顶部向下撑）：① 撑满内容区，其余推出底部；
                                        // - 日程卡展开（中间上下撑）：② 撑满，① 出顶、③④ 出底；
                                        // - 动态卡展开（中间上下撑+横向扩宽）：③ 撑满并向右扩到
                                        //   距好友卡 1 间距，① ② 出顶、④ 出底；
                                        // - 地图列表展开（底部向上撑）：④ 向上长高，①②③ 出顶。
                                        // 四个展开状态互斥（见各自 toggleExpanded）。
                                        if (isLibrary)
                                          ValueListenableBuilder<bool>(
                                            key: const ValueKey(
                                              'library-left-column',
                                            ),
                                            valueListenable:
                                                TrophyCard.expanded,
                                            builder: (context, trophyExpanded, _) => ValueListenableBuilder<bool>(
                                              valueListenable:
                                                  ScheduleCard.expanded,
                                              builder: (context, scheduleExpanded, _) => ValueListenableBuilder<bool>(
                                                valueListenable:
                                                    DynamicCard.expanded,
                                                builder: (context, dynamicExpanded, _) => ValueListenableBuilder<bool>(
                                                  valueListenable:
                                                      StartGameBar.expanded,
                                                  builder: (context, mapExpanded, _) {
                                                    final pos = columnFor(
                                                      trophyExpanded,
                                                      scheduleExpanded,
                                                      dynamicExpanded,
                                                      mapExpanded,
                                                      detailShift,
                                                    );
                                                    // 切尺寸期间归零：揭幕那一帧左列
                                                    // 直接落在最终位置，不再自己补一段
                                                    // 归位动画。
                                                    final animDuration =
                                                        FgMotion.of(280);
                                                    // 左列作为 positioned child 排在透明收起层
                                                    // 之后（绘制在其上），否则透明层抢先命中。
                                                    return Positioned.fill(
                                                      child: Stack(
                                                        clipBehavior: Clip.none,
                                                        children: [
                                                          // ① 成就卡。
                                                          AnimatedPositioned(
                                                            key: const ValueKey(
                                                              'trophy-card',
                                                            ),
                                                            duration:
                                                                animDuration,
                                                            curve: Curves
                                                                .easeOutCubic,
                                                            left: FgSpacing.gap,
                                                            top: pos.trophyTop,
                                                            width: TrophyCard
                                                                .width,
                                                            child: TrophyCard(
                                                              activityId:
                                                                  activityId,
                                                              expandedHeight:
                                                                  trophyExpandedHeight,
                                                            ),
                                                          ),
                                                          // ② 日程卡：自身高度带 280ms 动画。
                                                          AnimatedPositioned(
                                                            key: const ValueKey(
                                                              'schedule-card',
                                                            ),
                                                            duration:
                                                                animDuration,
                                                            curve: Curves
                                                                .easeOutCubic,
                                                            left: FgSpacing.gap,
                                                            top:
                                                                pos.scheduleTop,
                                                            width: TrophyCard
                                                                .width,
                                                            child: ScheduleCard(
                                                              activityId:
                                                                  activityId,
                                                              expandedHeight:
                                                                  trophyExpandedHeight,
                                                            ),
                                                          ),
                                                          // ③ 动态卡：宽度随好友卡状态平滑变化，
                                                          // 展开时由自身 AnimatedContainer 扩宽。
                                                          AnimatedPositioned(
                                                            key: const ValueKey(
                                                              'dynamic-card',
                                                            ),
                                                            duration:
                                                                animDuration,
                                                            curve: Curves
                                                                .easeOutCubic,
                                                            left: FgSpacing.gap,
                                                            top: pos.dynamicTop,
                                                            // 宽度交给 DynamicCard 内部 AnimatedContainer
                                                            // 控制：收起 8.5 格、展开扩至距好友卡 1 间距。
                                                            child: DynamicCard(
                                                              height:
                                                                  dynamicCardHeight,
                                                              expandedHeight:
                                                                  trophyExpandedHeight,
                                                              contentWidth:
                                                                  bandWidth,
                                                              activityId:
                                                                  activityId,
                                                            ),
                                                          ),
                                                          // ④ 开始游戏 + 地图列表。
                                                          AnimatedPositioned(
                                                            key: const ValueKey(
                                                              'library-lower-column',
                                                            ),
                                                            duration:
                                                                animDuration,
                                                            curve: Curves
                                                                .easeOutCubic,
                                                            left: FgSpacing.gap,
                                                            top: pos.startTop,
                                                            width: TrophyCard
                                                                .width,
                                                            child: StartGameBar(
                                                              activityId:
                                                                  activityId,
                                                            ),
                                                          ),
                                                        ],
                                                      ),
                                                    );
                                                  },
                                                ),
                                              ),
                                            ),
                                          ),
                                        // 商店页卡片宽度固定：小窗 23 格 / 大窗 32 格，
                                        // 只需维护两套布局。好友卡展开=常规左侧；最大化=
                                        // 挤出左边留一条可点边（点它按偏好还原好友卡）；
                                        // 收起=隐藏最外层玻璃并水平居中整个 app。
                                        if (_page == AppPage.store)
                                          ValueListenableBuilder<bool>(
                                            key: const ValueKey(
                                              'store-card-layer',
                                            ),
                                            valueListenable:
                                                FriendCard.maximized,
                                            builder:
                                                (
                                                  context,
                                                  friendMaximized,
                                                  _,
                                                ) => ValueListenableBuilder<bool>(
                                                  valueListenable:
                                                      FriendCard.collapsed,
                                                  builder: (context, friendCollapsed, _) {
                                                    final storeWidth =
                                                        FgGrid.cell * 23;
                                                    // 最大化时挤出左边：商店卡右边缘贴住好友卡
                                                    // 左边缘并保留 1 间距，其余部分被内容裁剪区挡住；
                                                    // 收起时在内容带内水平居中（内容带本身在 app 中居中）。
                                                    final double storeLeft;
                                                    if (friendMaximized) {
                                                      // 好友卡右对齐 1 间距、最大化宽 = 内容带 - 8.5 格
                                                      // - 3 间距，故其左边缘恒为 8.5 格 + 2 间距。
                                                      const friendLeft =
                                                          FgGrid.cell * 8.5 +
                                                          2 * FgSpacing.gap;
                                                      storeLeft =
                                                          friendLeft -
                                                          FgSpacing.gap -
                                                          storeWidth;
                                                    } else if (friendCollapsed) {
                                                      storeLeft =
                                                          (bandWidth -
                                                              storeWidth) /
                                                          2;
                                                    } else {
                                                      storeLeft = FgSpacing.gap;
                                                    }
                                                    return AnimatedPositioned(
                                                      key: const ValueKey(
                                                        'store-card',
                                                      ),
                                                      duration: FgMotion.of(
                                                        280,
                                                      ),
                                                      curve:
                                                          Curves.easeOutCubic,
                                                      left: storeLeft,
                                                      top:
                                                          leftColumnTop +
                                                          detailShift,
                                                      width: storeWidth,
                                                      height:
                                                          trophyExpandedHeight,
                                                      // 好友卡三态切换时本卡只改位置，
                                                      // 用重绘边界缓存整卡绘制，避免每帧重画网格。
                                                      child: RepaintBoundary(
                                                        child: StoreCard(
                                                          maximized:
                                                              friendMaximized,
                                                          collapsed:
                                                              friendCollapsed,
                                                        ),
                                                      ),
                                                    );
                                                  },
                                                ),
                                          ),
                                        // 社区页大卡片：与商店页同款宽度（小窗 23 格 / 大窗 32 格）
                                        // 和好友卡三态定位。顶栏对标商店页：四个下划线页签 +
                                        // 搜索/邮件/添加三个按钮；四个子页面与其余入口暂留空。
                                        if (_page == AppPage.community)
                                          ValueListenableBuilder<bool>(
                                            key: const ValueKey(
                                              'community-card-layer',
                                            ),
                                            valueListenable:
                                                FriendCard.maximized,
                                            builder:
                                                (
                                                  context,
                                                  friendMaximized,
                                                  _,
                                                ) => ValueListenableBuilder<bool>(
                                                  valueListenable:
                                                      FriendCard.collapsed,
                                                  builder: (context, friendCollapsed, _) {
                                                    final communityWidth =
                                                        FgGrid.cell * 23;
                                                    // 与商店卡完全相同的三态锚定：好友卡最大化时
                                                    // 挤出左边，收起时在内容带内居中，常规时贴左。
                                                    final double communityLeft;
                                                    if (friendMaximized) {
                                                      const friendLeft =
                                                          FgGrid.cell * 8.5 +
                                                          2 * FgSpacing.gap;
                                                      communityLeft =
                                                          friendLeft -
                                                          FgSpacing.gap -
                                                          communityWidth;
                                                    } else if (friendCollapsed) {
                                                      communityLeft =
                                                          (bandWidth -
                                                              communityWidth) /
                                                          2;
                                                    } else {
                                                      communityLeft =
                                                          FgSpacing.gap;
                                                    }
                                                    return AnimatedPositioned(
                                                      key: const ValueKey(
                                                        'community-card',
                                                      ),
                                                      duration: FgMotion.of(
                                                        280,
                                                      ),
                                                      curve:
                                                          Curves.easeOutCubic,
                                                      left: communityLeft,
                                                      top:
                                                          leftColumnTop +
                                                          detailShift,
                                                      width: communityWidth,
                                                      height:
                                                          trophyExpandedHeight,
                                                      child: RepaintBoundary(
                                                        child: CommunityCard(
                                                          maximized:
                                                              friendMaximized,
                                                          collapsed:
                                                              friendCollapsed,
                                                        ),
                                                      ),
                                                    );
                                                  },
                                                ),
                                          ),
                                        // 插件页大卡片：与商店/社区同款宽度（小窗 23 格 / 大窗 32 格）
                                        // 与好友卡三态定位。打开插件后原生 WebView2 覆盖在卡片
                                        // 剩余区域之上，Flutter 侧只保留顶栏返回钮。
                                        if (_page == AppPage.plugins)
                                          ValueListenableBuilder<bool>(
                                            key: const ValueKey(
                                              'plugin-card-layer',
                                            ),
                                            valueListenable:
                                                FriendCard.maximized,
                                            builder:
                                                (
                                                  context,
                                                  friendMaximized,
                                                  _,
                                                ) => ValueListenableBuilder<bool>(
                                                  valueListenable:
                                                      FriendCard.collapsed,
                                                  builder: (context, friendCollapsed, _) {
                                                    final pluginWidth =
                                                        FgGrid.cell * 23;
                                                    final double pluginLeft;
                                                    if (friendMaximized) {
                                                      const friendLeft =
                                                          FgGrid.cell * 8.5 +
                                                          2 * FgSpacing.gap;
                                                      pluginLeft =
                                                          friendLeft -
                                                          FgSpacing.gap -
                                                          pluginWidth;
                                                    } else if (friendCollapsed) {
                                                      pluginLeft =
                                                          (bandWidth -
                                                              pluginWidth) /
                                                          2;
                                                    } else {
                                                      pluginLeft =
                                                          FgSpacing.gap;
                                                    }
                                                    return AnimatedPositioned(
                                                      key: const ValueKey(
                                                        'plugin-card',
                                                      ),
                                                      duration: FgMotion.of(
                                                        280,
                                                      ),
                                                      curve:
                                                          Curves.easeOutCubic,
                                                      left: pluginLeft,
                                                      top:
                                                          leftColumnTop +
                                                          detailShift,
                                                      width: pluginWidth,
                                                      height:
                                                          trophyExpandedHeight,
                                                      child: RepaintBoundary(
                                                        child: PluginCard(
                                                          maximized:
                                                              friendMaximized,
                                                          collapsed:
                                                              friendCollapsed,
                                                        ),
                                                      ),
                                                    );
                                                  },
                                                ),
                                          ),
                                        // 成就卡指示条：叠在三块之上，位置由 columnFor 与三块
                                        // 同源计算，双向挤压（成就向下 / 地图向上）都跟随成就卡
                                        // 底部间距一起移动。同时监听两个展开态；胶囊自身 const，
                                        // 重建时 hover 状态保留、内部不重绘。
                                        // 成就卡指示条：与四块同源计算，跟随成就卡底部间距。
                                        if (isLibrary)
                                          ValueListenableBuilder<TrophyCounts>(
                                            valueListenable: TrophyStore.counts,
                                            // 没有奖杯时隐藏整条提示区（同时去掉展开入口）。
                                            builder: (context, _, __) {
                                              if (!TrophyStore.hasTrophies(
                                                activityId,
                                              )) {
                                                return const SizedBox.shrink();
                                              }
                                              return ValueListenableBuilder<
                                                bool
                                              >(
                                                valueListenable:
                                                    TrophyCard.expanded,
                                                builder: (context, trophyExpanded, _) => ValueListenableBuilder<bool>(
                                                  valueListenable:
                                                      ScheduleCard.expanded,
                                                  builder: (context, scheduleExpanded, _) => ValueListenableBuilder<bool>(
                                                    valueListenable:
                                                        DynamicCard.expanded,
                                                    builder:
                                                        (
                                                          context,
                                                          dynamicExpanded,
                                                          _,
                                                        ) => ValueListenableBuilder<bool>(
                                                          valueListenable:
                                                              StartGameBar
                                                                  .expanded,
                                                          builder: (context, mapExpanded, _) {
                                                            final hintTop = columnFor(
                                                              trophyExpanded,
                                                              scheduleExpanded,
                                                              dynamicExpanded,
                                                              mapExpanded,
                                                              detailShift,
                                                            ).trophyHintTop;
                                                            return AnimatedPositioned(
                                                              key: const ValueKey(
                                                                'trophy-hint',
                                                              ),
                                                              duration:
                                                                  FgMotion.of(
                                                                    280,
                                                                  ),
                                                              curve: Curves
                                                                  .easeOutCubic,
                                                              left:
                                                                  FgSpacing.gap,
                                                              top: hintTop,
                                                              width: TrophyCard
                                                                  .width,
                                                              height: TrophyCard
                                                                  .hintAreaHeight,
                                                              child:
                                                                  const TrophyHintCapsule(),
                                                            );
                                                          },
                                                        ),
                                                  ),
                                                ),
                                              );
                                            },
                                          ),
                                        // 日程卡指示条：跟随日程卡底部间距。
                                        // 无日程时不渲染（展开入口随提示条一起消失）。
                                        if (isLibrary)
                                          ValueListenableBuilder<
                                            List<ScheduleItem>
                                          >(
                                            valueListenable:
                                                ScheduleStore.items,
                                            builder: (context, items, _) {
                                              if (ScheduleStore
                                                          .loadedActivityId !=
                                                      activityId ||
                                                  items.isEmpty) {
                                                return const SizedBox.shrink();
                                              }
                                              return ValueListenableBuilder<
                                                bool
                                              >(
                                                valueListenable:
                                                    TrophyCard.expanded,
                                                builder: (context, trophyExpanded, _) => ValueListenableBuilder<bool>(
                                                  valueListenable:
                                                      ScheduleCard.expanded,
                                                  builder: (context, scheduleExpanded, _) => ValueListenableBuilder<bool>(
                                                    valueListenable:
                                                        DynamicCard.expanded,
                                                    builder:
                                                        (
                                                          context,
                                                          dynamicExpanded,
                                                          _,
                                                        ) => ValueListenableBuilder<bool>(
                                                          valueListenable:
                                                              StartGameBar
                                                                  .expanded,
                                                          builder: (context, mapExpanded, _) {
                                                            final hintTop = columnFor(
                                                              trophyExpanded,
                                                              scheduleExpanded,
                                                              dynamicExpanded,
                                                              mapExpanded,
                                                              detailShift,
                                                            ).scheduleHintTop;
                                                            return AnimatedPositioned(
                                                              key: const ValueKey(
                                                                'schedule-hint',
                                                              ),
                                                              duration:
                                                                  FgMotion.of(
                                                                    280,
                                                                  ),
                                                              curve: Curves
                                                                  .easeOutCubic,
                                                              left:
                                                                  FgSpacing.gap,
                                                              top: hintTop,
                                                              width: TrophyCard
                                                                  .width,
                                                              height: ScheduleCard
                                                                  .hintAreaHeight,
                                                              child:
                                                                  const ScheduleHintCapsule(),
                                                            );
                                                          },
                                                        ),
                                                  ),
                                                ),
                                              );
                                            },
                                          ),
                                        // 动态卡指示条：跟随动态卡底部间距。
                                        // 无动态时不渲染（展开入口随提示条一起消失）。
                                        if (isLibrary)
                                          ValueListenableBuilder<
                                            List<DynamicItem>
                                          >(
                                            valueListenable: DynamicStore.items,
                                            builder: (context, items, _) {
                                              if (DynamicStore
                                                          .loadedActivityId !=
                                                      activityId ||
                                                  items.isEmpty) {
                                                return const SizedBox.shrink();
                                              }
                                              return ValueListenableBuilder<
                                                bool
                                              >(
                                                valueListenable:
                                                    TrophyCard.expanded,
                                                builder: (context, trophyExpanded, _) => ValueListenableBuilder<bool>(
                                                  valueListenable:
                                                      ScheduleCard.expanded,
                                                  builder: (context, scheduleExpanded, _) => ValueListenableBuilder<bool>(
                                                    valueListenable:
                                                        DynamicCard.expanded,
                                                    builder: (context, dynamicExpanded, _) => ValueListenableBuilder<bool>(
                                                      valueListenable:
                                                          StartGameBar.expanded,
                                                      builder: (context, mapExpanded, _) {
                                                        final hintTop =
                                                            columnFor(
                                                              trophyExpanded,
                                                              scheduleExpanded,
                                                              dynamicExpanded,
                                                              mapExpanded,
                                                              detailShift,
                                                            ).dynamicHintTop;
                                                        // 指示条宽度跟随动态卡实际宽度：收起=单位列宽，
                                                        // 展开=扩到距好友卡 1 间距。好友卡伸缩时同步重算，
                                                        // AnimatedPositioned 让宽度/位置变化平滑移动，
                                                        // 胶囊 Center 于整条宽度即居中于展开卡片底部间距。
                                                        return ValueListenableBuilder<
                                                          bool
                                                        >(
                                                          valueListenable:
                                                              FriendCard
                                                                  .collapsed,
                                                          builder: (context, friendCollapsed, _) {
                                                            // 访客没有好友卡：动态卡展开时不为其预留宽度。
                                                            final friendWidth =
                                                                AuthStore
                                                                    .isGuest
                                                                ? 0.0
                                                                : (friendCollapsed
                                                                      ? FriendCard
                                                                            .collapsedWidth
                                                                      : FriendCard
                                                                            .width);
                                                            final expandedCardWidth =
                                                                bandWidth -
                                                                friendWidth -
                                                                (AuthStore.isGuest
                                                                        ? 2
                                                                        : 3) *
                                                                    FgSpacing
                                                                        .gap;
                                                            return AnimatedPositioned(
                                                              key: const ValueKey(
                                                                'dynamic-hint',
                                                              ),
                                                              duration:
                                                                  FgMotion.of(
                                                                    280,
                                                                  ),
                                                              curve: Curves
                                                                  .easeOutCubic,
                                                              left:
                                                                  FgSpacing.gap,
                                                              top: hintTop,
                                                              width:
                                                                  dynamicExpanded
                                                                  ? expandedCardWidth
                                                                  : TrophyCard
                                                                        .width,
                                                              height: DynamicCard
                                                                  .hintAreaHeight,
                                                              child:
                                                                  const DynamicHintCapsule(),
                                                            );
                                                          },
                                                        );
                                                      },
                                                    ),
                                                  ),
                                                ),
                                              );
                                            },
                                          ),
                                          ],
                                        ),
                                        // 好友卡宽度随收起状态平滑变化（展开 8.5 格 /
                                        // 收起 2 格）。key 稳定保证 element 身份不变，
                                        // width 变化触发 AnimatedPositioned 自身过渡。
                                        // 访客禁止浏览好友隐私，整层隐藏。
                                        // 好友卡跨所有页面常驻，故置于页面 Switcher 之外。
                                        if (!AuthStore.isGuest && !isAndroid)
                                          ValueListenableBuilder<bool>(
                                            key: const ValueKey(
                                              'friend-card-layer',
                                            ),
                                            valueListenable:
                                                FriendCard.maximized,
                                            builder:
                                                (
                                                  context,
                                                  friendMaximized,
                                                  _,
                                                ) => ValueListenableBuilder<bool>(
                                                  valueListenable:
                                                      FriendCard.collapsed,
                                                  builder: (context, collapsed, _) {
                                                    final friendWidth =
                                                        friendMaximized
                                                        ? bandWidth -
                                                              FgGrid.cell *
                                                                  8.5 -
                                                              3 * FgSpacing.gap
                                                        : (collapsed
                                                              ? FriendCard
                                                                    .collapsedWidth
                                                              : FriendCard
                                                                    .width);
                                                    return AnimatedPositioned(
                                                      key: const ValueKey(
                                                        'friend-card',
                                                      ),
                                                      duration: FgMotion.of(
                                                        280,
                                                      ),
                                                      curve:
                                                          Curves.easeOutCubic,
                                                      right: FgSpacing.gap,
                                                      top:
                                                          leftColumnTop +
                                                          detailShift,
                                                      bottom:
                                                          bottomGap -
                                                          detailShift,
                                                      width: friendWidth,
                                                      child: FriendCard(
                                                        contentWidth: bandWidth,
                                                      ),
                                                    );
                                                  },
                                                ),
                                          ),
                                        // 好友卡底部指示条：仅展开态（非收起）显示，
                                        // 贴在好友卡底部 1 间距内，点击切换最大化。
                                        // 访客同样隐藏。
                                        if (!AuthStore.isGuest && !isAndroid)
                                          ValueListenableBuilder<bool>(
                                            key: const ValueKey(
                                              'friend-hint-layer',
                                            ),
                                            valueListenable:
                                                FriendCard.maximized,
                                            builder:
                                                (
                                                  context,
                                                  friendMaximized,
                                                  _,
                                                ) => ValueListenableBuilder<bool>(
                                                  valueListenable:
                                                      FriendCard.collapsed,
                                                  builder: (context, collapsed, _) {
                                                    if (collapsed) {
                                                      return const SizedBox.shrink();
                                                    }
                                                    final hintWidth =
                                                        friendMaximized
                                                        ? bandWidth -
                                                              FgGrid.cell *
                                                                  8.5 -
                                                              3 * FgSpacing.gap
                                                        : FriendCard.width;
                                                    return AnimatedPositioned(
                                                      key: const ValueKey(
                                                        'friend-hint',
                                                      ),
                                                      duration: FgMotion.of(
                                                        280,
                                                      ),
                                                      curve:
                                                          Curves.easeOutCubic,
                                                      right: FgSpacing.gap,
                                                      bottom:
                                                          bottomGap -
                                                          detailShift,
                                                      width: hintWidth,
                                                      height: FriendCard
                                                          .hintAreaHeight,
                                                      child:
                                                          const FriendHintCapsule(),
                                                    );
                                                  },
                                                ),
                                          ),
                                      ],
                                    ),
                                  ),
                                  // 底栏独立裁剪窗口：上边界=胶囊行下 1 格，上移后
                                  // 越过该边界的部分被裁掉，绝不出现在顶栏区域。
                                  if (isLibrary && !authPageOpen && _dockReady)
                                    Positioned.fill(
                                      child: ClipRect(
                                        clipper: _ContentClipper(
                                          leftColumnTop,
                                          maxH,
                                        ),
                                        child: Stack(
                                          clipBehavior: Clip.none,
                                          children: [
                                            ValueListenableBuilder<int>(
                                              valueListenable:
                                                  DockCollectionStore.revision,
                                              builder: (context, _, __) =>
                                                  AnimatedPositioned(
                                                    key: const ValueKey(
                                                      'activity-dock',
                                                    ),
                                                    left: 0,
                                                    right: 0,
                                                    bottom: detailExpanded
                                                        ? 8 +
                                                              maxH -
                                                              leftColumnTop
                                                        : 8,
                                                    duration: FgMotion.of(320),
                                                    curve: Curves.easeOutCubic,
                                                    child: ActivityDock(
                                                      selected: _activityIndex,
                                                      dataRevision:
                                                          ActivityStore
                                                              .revision.value,
                                                      collectionIndex:
                                                          DockCollectionStore
                                                              .activeIndex
                                                              .value,
                                                      onSelected:
                                                          _selectActivity,
                                                      onOpenDetail:
                                                          AuthStore.isGuest
                                                          ? null
                                                          : _openDockDetail,
                                                      onSelectCollection:
                                                          AuthStore.isGuest
                                                          ? null
                                                          : _selectDockCollection,
                                                    ),
                                                  ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  // 库存详情区：与内容整体相互独立，从下方滑入/滑出。
                                  // 位置固定在胶囊行下 1 格到距 app 底 1 格。
                                  // 访客没有库存合集，详情编辑区一律不显示。
                                  if (isLibrary && !AuthStore.isGuest)
                                    AnimatedPositioned(
                                      key: const ValueKey('dock-detail'),
                                      duration: FgMotion.of(320),
                                      curve: Curves.easeOutCubic,
                                      left: FgSpacing.gap,
                                      right: FgSpacing.gap,
                                      top: detailExpanded
                                          ? leftColumnTop
                                          : maxH,
                                      height:
                                          maxH - leftColumnTop - FgGrid.cell,
                                      child: IgnorePointer(
                                        ignoring: !detailExpanded,
                                        child: DockDetail(
                                          onClose: _closeDockDetail,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          );
                        },
                      );
                    },
                  ),
                ),
            ],
          ),
        // 开发者选项：32px 网格辅助线（忽略命中，不影响交互）；移动端去掉网格版。
        if (!isAndroid) const Positioned.fill(child: GridOverlay()),
        // 社区排行榜悬停明细：窗口左下角信息条，与库存合集名/更新日志信息
        // 同一套样式（WindowInfoBar）。只在社区页显示，离开页面时由排行榜页
        // dispose 清空，避免残留。
        if (_page == AppPage.community)
          ValueListenableBuilder<String>(
            valueListenable: CommunityLeaderboardStore.hoverDetail,
            builder: (context, detail, _) => WindowInfoBar(left: detail),
          ),
        // 商店详情页历史价格折线图悬停明细：窗口左下角信息条，离开图表即清空。
        // 仅在折扣折线显示开启时挂载：收起态的图表仍以 Opacity(0) 占位，
        // 若不门控，鼠标划过购买卡会误触发悬停并在左下角显示折扣信息。
        if (_page == AppPage.store)
          ValueListenableBuilder<bool>(
            valueListenable: PriceHistoryStore.expanded,
            builder: (context, expanded, _) {
              if (!expanded) return const SizedBox.shrink();
              return ValueListenableBuilder<String>(
                valueListenable: PriceHistoryStore.hoverDetail,
                builder: (context, detail, _) => WindowInfoBar(left: detail),
              );
            },
          ),
        // 顶栏灵动岛：导航胶囊本体在此形变为新闻卡；短线条可展开、点空白关闭。
        NewsIslandOverlay(navCapsule: islandNav),
        // Android 单列 5 导航：沿用 Win 同款 GlassTabBar 液态玻璃底栏。
        if (isAndroid && !authPageOpen)
          Positioned(
            left: FgGrid.cell,
            right: FgGrid.cell,
            bottom: FgGrid.cell * 0.5,
            child: FgGlassNavBar(
              index: mobilePages.indexOf(_page) >= 0
                  ? mobilePages.indexOf(_page)
                  : _navIndex,
              onSelected: _selectNav,
              mobile: true,
            ),
          ),
        // 应用内通知条：优先级最高，浮在所有控件之上。
        const AppToastOverlay(),
      ],
    );

    // 快捷键由原生 RegisterHotKey 处理（不依赖 Flutter 焦点）。
    return _WindowCanvas(
      maximized: _windowMaximized,
      topBar: topBar,
      background: _background,
      // 网格提示线改由空白处单击鼠标中键切换；translucent 保证事件在
      // 其它控件命中时仍能冒泡到本层，不干扰任何既有点击/拖拽。
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: _onMiddleClickGrid,
        child: content,
      ),
    );
  }
}

/// 窗口画布：固定按 33×20 格排布内容，再用 Transform 等比缩放到窗口。
///
/// - 普通窗口：原生已锁定宽高比，整块画布（含顶栏）从左上角等比放大，
///   等同于安卓模拟器的分辨率缩放；拖动过程不触发卡片重新布局。
/// - 最大化：顶栏脱离画布贴在窗口最顶端并保持原始字号/按钮尺寸；下方画布
///   按剩余空间的最大等比缩放后居中，圆角胶囊、货币胶囊和页面卡片一起放大。
class _WindowCanvas extends StatelessWidget {
  const _WindowCanvas({
    required this.maximized,
    required this.topBar,
    required this.background,
    required this.child,
  });

  final bool maximized;
  final Widget topBar;
  final Widget background;
  final Widget child;

  /// 壁纸源图为 16:9。固定按源图比例布局，再整体 cover 到窗口，视觉与
  /// 直接按窗口 cover 一致；逻辑尺寸不随窗口变化，拖动时不会重采样大图。
  static const Size _wallpaperCanvas = Size(1920, 1080);

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final height = constraints.maxHeight;
        final base = kWindowBaseSize;

        Widget scaledCanvas(double scale) {
          // 移动端缩放比 > 1，Transform + UnconstrainedBox 会触发
          // RenderConstraintsTransformBox 溢出断言；FittedBox 等价等比缩放且不报溢出。
          if (Platform.isAndroid || Platform.isIOS) {
            return RepaintBoundary(
              child: FittedBox(
                fit: BoxFit.contain,
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: base.width,
                  height: base.height,
                  child: child,
                ),
              ),
            );
          }
          return RepaintBoundary(
              // 关键：把整块内容画布缓存成一张固定基准尺寸的纹理。拖动窗口
              // 时只改外层 Transform 的合成矩阵，不重绘整棵液态玻璃控件树
              // （几十个 BackdropFilter + shader 逐帧重采样是卡顿主因），
              // 与安卓模拟器按固定分辨率渲染再拉伸的行为一致。
              child: Transform.scale(
                scale: scale,
                alignment: Alignment.topLeft,
                // 父级约束是窗口/定位尺寸，必须解除后才能让画布保持基准尺寸，
                // 否则 SizedBox 会被父级的紧约束改写，缩放就变成了二次拉伸。
                child: UnconstrainedBox(
                  alignment: Alignment.topLeft,
                  // 画布必须有明确边界：最大化且窗口比基准比例更高时，画布垂直
                  // 居中、下方留白，收起在 top=maxH 的库存详情页会画进留白区，
                  // 看起来就像库存页下面露出了详情页。这里在基准尺寸处硬裁剪，
                  // 只截掉溢出画布的内容：壁纸是外层 Stack 的独立子项不受影响，
                  // 各滚动区虚化的透明端点也在内容内部的 1px 外扩区，不贴画布边。
                  child: ClipRect(
                    child: SizedBox(
                      width: base.width,
                      height: base.height,
                      child: child,
                    ),
                  ),
                ),
              ),
            );
        }

        // 壁纸按固定 16:9 逻辑画布布局，只靠 Transform 放大到覆盖客户区：
        // Image 的解码尺寸恒定，拖动时不会按每个新窗口尺寸重新采样 4K 图。
        // 关键是用 Positioned.fill 给 ClipRect **紧约束**：此前 ClipRect 直接
        // 作为 Stack 子项，在 loose 约束下只取到画布自身尺寸，窗口大于画布时
        // 右侧/底部就露出黑边。
        Widget fullScreenBackground() {
          if (Platform.isAndroid || Platform.isIOS) {
            return Positioned.fill(
              child: ClipRect(
                child: FittedBox(
                  fit: BoxFit.cover,
                  alignment: Alignment.topLeft,
                  child: SizedBox(
                    width: _wallpaperCanvas.width,
                    height: _wallpaperCanvas.height,
                    child: background,
                  ),
                ),
              ),
            );
          }
          return Positioned.fill(
              child: LayoutBuilder(
                builder: (context, box) {
                  final wallpaper = _wallpaperCanvas;
                  // 多铺 1 逻辑像素并向左上各偏 1：不同显示器的 DPR 舍入
                  // 方向不同，严格 cover 时可能在上边或下边露半像素缝。
                  final cover = math.max(
                    (box.maxWidth + 2) / wallpaper.width,
                    (box.maxHeight + 2) / wallpaper.height,
                  );
                  return ClipRect(
                    child: Transform.translate(
                      offset: const Offset(-1, -1),
                      child: Transform.scale(
                        scale: cover,
                        alignment: Alignment.topLeft,
                        child: UnconstrainedBox(
                          alignment: Alignment.topLeft,
                          child: SizedBox(
                            width: wallpaper.width,
                            height: wallpaper.height,
                            child: background,
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            );
        }

        // 顶部遮罩只覆盖标签栏那一行，且始终在所有控件下层。最大化时顶栏
        // 已被压到 kTopBarCaptionHeight 高，遮罩跟着缩短，不再在胶囊上方留黑带。
        Widget topShade() => Positioned(
              left: 0,
              right: 0,
              top: 0,
              height: maximized ? kTopBarCaptionHeight : kTopBarHeight,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Palette.bg, Palette.bg.withValues(alpha: 0.0)],
                  ),
                ),
              ),
            );

        if (!maximized) {
          return Stack(
            fit: StackFit.expand,
            children: [
              fullScreenBackground(),
              topShade(),
              scaledCanvas(
                math.min(width / base.width, height / base.height),
              ),
            ],
          );
        }

        // 顶栏只占最上方「FGSteam 那一行」的高度。画布内的胶囊带本身从
        // CurrencyBar.bandTop(32) 开始，最大化时把画布上移 bandTop*scale，
        // 让胶囊正好贴着标签栏下边界，不留一条空白。真正被放大并居中的是
        // bandTop 以下的页面内容（圆角胶囊 / 货币胶囊 / 全部卡片）。
        final dpr = MediaQuery.of(context).devicePixelRatio;
        double snapDown(double value) => (value * dpr).floorToDouble() / dpr;
        double snapUp(double value) => (value * dpr).ceilToDouble() / dpr;

        final contentHeight = math.max(1.0, base.height - CurrencyBar.bandTop);
        final availableHeight = math.max(0.0, height - kTopBarCaptionHeight);
        // 等比缩放保持 MuMu 式行为；150% 显示器上的缝隙实际来自虚化端点
        // 的半像素透明行，不是画布留白，因此撤销高度优先铺满（会裁两侧）。
        final scale =
            math.min(width / base.width, availableHeight / contentHeight);
        final contentHeightScaled = contentHeight * scale;
        final rawLeft = math.max(0.0, (width - base.width * scale) / 2);
        final rawTop = kTopBarCaptionHeight +
            math.max(0.0, (availableHeight - contentHeightScaled) / 2) -
            CurrencyBar.bandTop * scale;
        // 顶/底一律向下、向上取整到物理像素：不同 DPR 的显示器舍入方向
        // 不同，之前 fractional 的 canvasTop/canvasHeight 会在一边露缝。
        final left = snapDown(rawLeft);
        final top = snapDown(rawTop);
        final bottom = snapUp(rawTop + base.height * scale);
        // 缩放补到刚好覆盖像素对齐后的高度（最多 1 物理像素），避免底部
        // 因向下对齐的 top 少掉半像素；横向同理补到右边界。
        final fittedScale = math.max(
          scale,
          (bottom - top) / base.height,
        );
        final right = snapUp(left + base.width * fittedScale);
        return Stack(
          fit: StackFit.expand,
          children: [
            fullScreenBackground(),
            // 遮罩在控件下层：圆角胶囊、货币胶囊与页面卡片都不被压暗。
            topShade(),
            Positioned(
              left: left,
              top: top,
              width: right - left,
              height: bottom - top,
              child: scaledCanvas(fittedScale),
            ),
            // 顶栏最后绘制，始终压在画布之上。
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              height: kTopBarCaptionHeight,
              child: topBar,
            ),
          ],
        );
      },
    );
  }
}

/// 内容区裁剪：上下边界之间的区域，超出部分直接截断。
/// 上边界 = 胶囊行下边界 + 1 格；下边界 = 左列/好友卡的底部锚线。
/// 被地图挤出上方的卡片、被成就挤出下方的卡片都落在裁剪区外。
class _ContentClipper extends CustomClipper<Rect> {
  const _ContentClipper(this.top, this.bottom);

  final double top;
  final double bottom;

  @override
  Rect getClip(Size size) {
    final height = bottom - top;
    return Rect.fromLTWH(0, top, size.width, height > 0 ? height : 0);
  }

  @override
  bool shouldReclip(_ContentClipper oldClipper) =>
      oldClipper.top != top || oldClipper.bottom != bottom;
}

/// 非导航页在导航胶囊位置居中显示的页面标题。
/// 大字号、主要色（白），与胶囊同高。
class _PageTitle extends StatelessWidget {
  const _PageTitle({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: _kButtonSize,
      child: Center(
        child: Text(
          title,
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontFamily: 'Sarasa',
            fontFamilyFallback: _fontFallback,
            fontSize: FgType.large,
            fontWeight: FontWeight.w400,
            color: Palette.text,
            height: 1.0,
            decoration: TextDecoration.none,
          ),
        ),
      ),
    );
  }
}

class FgGlassNavBar extends StatelessWidget {
  const FgGlassNavBar({
    super.key,
    required this.index,
    required this.onSelected,
    this.mobile = false,
  });

  final int index;
  final ValueChanged<int> onSelected;

  /// Android 单列 5 导航：沿用完全相同的 GlassTabBar 玻璃参数与 RailIcon，
  /// 仅把底部悬浮条的宽度/项数按手机单列展开。
  final bool mobile;

  // 网格规范：整条 8x1.5 格（256x48），每个选项 2 格宽（64），选中胶囊 2xa。
  static const double _barHeight = 48;
  static const double _horizontalPadding = 0;

  /// Android 5 导航目标页：好友页承载邮箱，社区页承载活动，
  /// 其余顶栏入口沿用 Win 顶栏/菜单组件。
  static const List<AppPage> mobilePages = <AppPage>[
    AppPage.store,
    AppPage.library,
    AppPage.message,
    AppPage.community,
    AppPage.changelog,
  ];

  static const List<String> mobileRails = <String>[
    'store',
    'library',
    'changelog',
    'community',
    'profile',
  ];

  static const List<String> mobileLabels = <String>[
    '商店',
    '库存',
    '好友',
    '社区',
    '我的',
  ];

  double widthFor(bool compact) => mobile ? 21 * 32.0 : 256;

  @override
  Widget build(BuildContext context) {
    // Android 底栏由外层 Padding 给出屏宽；在此处读取宽度，使 resize 只重建
    // 胶囊本身，而不牵连整个 AppShell。
    return LayoutBuilder(
      builder: (context, constraints) {
    final compact = MediaQuery.sizeOf(context).width < 820;
    final iconSize = compact ? 20.0 : 22.0;
    // 选中胶囊：宽按 2 格放大 1.3 倍（不取整网格）；高度必须比整条胶囊更高，
    // 上下各外扩 4px，形成浮起的玻璃块。
    const double magnification = 1.3;
    final pages = mobile ? mobilePages : AppPage.navPages;
    final barWidth = mobile
        ? (constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : widthFor(compact))
        : widthFor(compact);
    final tabWidth = mobile ? barWidth / pages.length : 64.25;
    final indicatorW = mobile ? tabWidth * 1.06 : 64 * magnification;
    final indicatorH = _barHeight + 8;
    // indicatorExpansion 是「在库内基准胶囊之上向外扩张的像素数」，负数会缩小。
    // 库内基准胶囊 = 先按 EdgeInsets.all(4) 内缩，再按 1/itemCount 分宽：
    //   宽 = (条宽 - 8) / 项数，高 = 条高 - 8。
    // 必须用「目标尺寸 - 基准尺寸」求差，直接拿条宽/条高去减会得到负数而反向缩小。
    const double libInset = 4;
    // 画布 +1px（右/下各半像素），基准宽度同步用 +1 后的画布宽，
    // 否则 indicatorExpansion 差值算错，选中胶囊会比预期略窄。
    // Android 端缩放比 > 1，不做 +1 半像素微调，直接用实际条宽。
    final canvasWidth = mobile ? barWidth : widthFor(compact) + 1;
    final baseW = (canvasWidth - libInset * 2) / pages.length;
    final baseH = (_barHeight + 1) - libInset * 2;
    final bar = GlassTabBar.bottom(
        selectedIndex: index,
        onTabSelected: onSelected,
        // quality 只作用于选中胶囊（背景条用 backgroundQuality）。minimal 档几乎
        // 不出边缘折射，改用 standard 才有镜片/描边高光。
        quality: GlassQuality.standard,
        backgroundQuality: GlassQuality.minimal,
        settings: kCapsuleGlassSettings,
        indicatorSettings: kCapsuleIndicatorSettings,
        barHeight: _barHeight + 1,
        horizontalPadding: _horizontalPadding,
        verticalPadding: 0,
        spacing: 0,
        barBorderRadius: GlassDefaults.capsuleRadius,
        indicatorBorderRadius: GlassDefaults.capsuleRadius,
        tabWidth: tabWidth,
        tabPadding: const EdgeInsets.symmetric(horizontal: 2),
        iconLabelSpacing: 2,
        iconSize: iconSize,
        labelFontSize: FgType.tiny,
        textStyle: const TextStyle(
          fontFamily: 'Sarasa',
          fontSize: FgType.tiny,
          fontFamilyFallback: _fontFallback,
          decoration: TextDecoration.none,
        ),
        // per-state 样式会最后 merge 覆盖 labelFontSize，必须显式传 tiny，
        // 否则 FgText.regular 默认的 small(14) 会把底栏字顶大。
        selectedLabelStyle: FgText.regular(
          color: const Color(0xFFFFFFFF),
          fontSize: FgType.tiny,
        ),
        unselectedLabelStyle: FgText.regular(
          color: const Color(0xFFFFFFFF),
          fontSize: FgType.tiny,
        ),
        selectedIconColor: Colors.white,
        unselectedIconColor: Colors.white,
        selectedLabelColor: Colors.white,
        unselectedLabelColor: const Color(0xE6FFFFFF),
        // 选中胶囊：与聊天发送方气泡同款粉色玻璃。
        indicatorColor: Palette.chatPinkGlass,
        indicatorExpansion: EdgeInsets.symmetric(
          horizontal: (indicatorW - baseW) / 2,
          vertical: (indicatorH - baseH) / 2,
        ),
        // 0 = 关闭「凹透镜」压陷：胶囊应读作向外鼓起的玻璃块，而不是被压进去的坑。
        indicatorPinchStrength: 0,
        magnification: 1.3,
        tabs: [
          for (var i = 0; i < pages.length; i++)
            GlassTab(
              icon: RailIcon(
                mobile ? mobileRails[i] : pages[i].rail,
                selected: false,
                size: iconSize,
              ),
              activeIcon: RailIcon(
                mobile ? mobileRails[i] : pages[i].rail,
                size: iconSize,
              ),
              label: mobile
                  ? mobileLabels[i]
                  : (compact ? null : I18n.tr(pages[i].shortLabel)),
              semanticLabel: mobile ? mobileLabels[i] : I18n.tr(pages[i].title),
            ),
        ],
    );
    // 移动端缩放比 > 1，+1px 抗锯齿画布会触发 UnconstrainedBox 0.5px 溢出断言；
    // 直接使用精确尺寸；Win 端保留原有半像素微调。
    return SizedBox(
      width: barWidth,
      height: _barHeight,
      child: mobile
          ? bar
          : UnconstrainedBox(
              child: SizedBox(
                width: widthFor(compact) + 1,
                height: _barHeight + 1,
                child: bar,
              ),
            ),
    );
      },
    );
  }
}
