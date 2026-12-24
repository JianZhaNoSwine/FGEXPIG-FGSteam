import 'dart:async';

import '../account/auth_store.dart';
import '../account/cart_store.dart';
import '../account/member_store.dart';
import '../account/message_store.dart';
import '../account/title_store.dart';
import '../account/wishlist_store.dart';
import '../activities/community_leaderboard_store.dart';
import '../activities/map_hot_store.dart';
import '../activities/map_stats_store.dart';
import '../activities/pian_shop_store.dart';
import '../activities/task_reward_store.dart';
import '../currency/currency_store.dart';
import '../help/cache_downloader.dart';
import 'server_heartbeat.dart';

/// 全局数据实时刷新：与好友轮询 / 在线心跳回报同步（20 秒一拍）。
///
/// 分层刷新以兼顾实时性与请求量：
/// - 每 20 秒：邮箱、货币余额（用户最敏感的实时数据）；
/// - 每 60 秒：购物车、愿望单、任务、会员、称号、猪片商店与排行榜；
/// - 每 5 分钟：资源清单增量检查（活动配置 js / news.txt 等）。
/// 固化表（活动/价格/广告/日程等）由 StaticCache 同周期按 revision 增量刷新。
/// 离线或登录态为访客时不发请求；同一拍未结束不叠加。
abstract final class DataRefresher {
  static const Duration interval = Duration(seconds: 20);

  static Timer? _timer;
  static int _tick = 0;
  static bool _busy = false;

  static void start() {
    if (_timer != null) return;
    _timer = Timer.periodic(interval, (_) => unawaited(_run()));
  }

  static void stop() {
    _timer?.cancel();
    _timer = null;
    _tick = 0;
  }

  static Future<void> _run() async {
    if (_busy || !AuthStore.signedIn || ServerHeartbeat.disconnected.value) {
      return;
    }
    _busy = true;
    final tick = ++_tick;
    try {
      await Future.wait<void>(<Future<void>>[
        MessageStore.refresh(),
        CurrencyStore.load(),
      ]);
      if (ServerHeartbeat.disconnected.value) return;
      if (tick % 3 == 0) {
        await Future.wait<void>(<Future<void>>[
          CartStore.load(),
          WishlistStore.load(),
          TaskRewardStore.load(),
          MemberStore.load(),
          TitleStore.load(),
          PianShopStore.load(),
          CommunityLeaderboardStore.load(),
          MapHotStore.load(),
          MapStatsStore.load(),
        ]);
      }
      if (tick % 15 == 0 && !ServerHeartbeat.disconnected.value) {
        unawaited(CacheDownloader.sync());
      }
    } catch (_) {
      // 单拍失败不中断后续周期。
    } finally {
      _busy = false;
    }
  }
}
