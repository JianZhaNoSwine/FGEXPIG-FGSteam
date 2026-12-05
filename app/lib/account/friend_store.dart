import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../help/app_time.dart';
import 'auth_store.dart';
import 'chat_store.dart';
import 'pinyin_initial.dart';
import 'presence_store.dart';
import '../level/level_store.dart';
import '../shell/app_toast.dart';

/// 好友条目：来自云端只读 RPC `friend_list` 的公开资料（无假数据）。
class Friend {
  const Friend({
    required this.userId,
    required this.nickname,
    required this.avatarUrl,
    this.title,
    this.memberLevel = MemberLevel.normal,
    this.memberExpiresAt,
    this.presence = Presence.offline,
    this.unreadCount = 0,
  });

  final String userId;
  final String nickname;

  /// 形如 `profile/猪.webp`，对应本地缓存相对路径。
  final String? avatarUrl;

  /// 当前佩戴的称号文本；无称号为 null。
  final String? title;

  /// 当前会员等级（青铜/白银/黄金/普通），来自 351_commu_vip.member_level。
  final MemberLevel memberLevel;

  /// 会员到期时间，来自 351_commu_vip.member_expires_at；null 表示无期限/普通。
  final DateTime? memberExpiresAt;

  /// 在线状态（前台/后台/离线/封禁），来自 friend_list.presence。
  final Presence presence;

  /// 当前登录用户收到且未读的消息数，来自 friend_list.unread_count。
  final int unreadCount;
}

/// 好友数据层（数据永远走云数据库，不落本地缓存文件）。
///
/// 通过 anon key 调用只读 RPC `friend_list(p_me)`，拿到全部 active/disabled 账户的
/// 头像/昵称/称号/会员等级/在线状态/当前用户未读消息数。50 级经验值系统已移除。
/// 云端按在线>离开>离线、会员等级排序；客户端仅把当前登录账号提到首位
/// （与其余好友用分割线隔开），其余保持云端顺序。
/// UI 通过 [list] 的 ValueListenableBuilder 刷新。
abstract final class FriendStore {
  static final ValueNotifier<List<Friend>> list = ValueNotifier<List<Friend>>(
    const <Friend>[],
  );

  /// 当前正在查看的会话对象：该好友的新消息不再弹通知。
  static String? viewingPeerUserId;

  /// 连续拉取失败只弹一次通知，成功后再重置；
  /// 否则 20 秒轮询会把「好友列表获取失败」一直刷在右上角。
  static bool _loadFailureNotified = false;

  static void setViewingPeer(String? peer) => viewingPeerUserId = peer;

  /// 好友排序规则（用户设定 2026-11-26）：
  /// 未读消息数降序 > 在线状态（online/away/offline/banned） >
  /// 会员等级（gold/silver/bronze/normal） > 昵称首字母。
  ///
  /// 首字母规则：拉丁字母型（昵称以 A-Z/a-z 开头）整组排在汉字型之前；
  /// 组内按首字母 A-Z 排。汉字型按首字拼音首字母 A-Z；其余（符号等）排在最后。
  /// 完全相同时用昵称、userId 兜底，保证顺序稳定、不抖动。
  ///
  /// 第一项为自己，恒定置顶、不参与排序；只对其余好友排序。
  static List<Friend> sort(List<Friend> friends) {
    if (friends.length <= 2) return friends;
    final self = friends.first;
    final others = friends.sublist(1)..sort(_compare);
    return List<Friend>.unmodifiable(<Friend>[self, ...others]);
  }

  /// 首字母排序键：[类别, 字母序号]。
  /// 类别 0=拉丁字母、1=汉字、2=其他；字母序号取大写字母的 codeUnit。
  static List<int> _initialKey(String nickname) {
    if (nickname.isEmpty) return const <int>[2, 0];
    final first = nickname.codeUnits.first;
    if (first >= 0x41 && first <= 0x5A) return <int>[0, first];
    if (first >= 0x61 && first <= 0x7A) return <int>[0, first - 32];
    final pinyin = pinyinInitialCode(nickname.substring(0, 1));
    if (pinyin != null) return <int>[1, pinyin];
    return const <int>[2, 0];
  }

  static int _compare(Friend a, Friend b) {
    // 1) 未读消息数降序。
    final unread = b.unreadCount.compareTo(a.unreadCount);
    if (unread != 0) return unread;
    // 2) 状态：Presence.values = [online, away, offline, banned]，index 升序。
    final presence = a.presence.index.compareTo(b.presence.index);
    if (presence != 0) return presence;
    // 3) 会员：MemberLevel.values = [normal, bronze, silver, gold]，index 降序。
    final member = b.memberLevel.index.compareTo(a.memberLevel.index);
    if (member != 0) return member;
    // 4) 昵称首字母：字母型在前、汉字型在后，各自按 A-Z。
    final ka = _initialKey(a.nickname);
    final kb = _initialKey(b.nickname);
    final category = ka[0].compareTo(kb[0]);
    if (category != 0) return category;
    final initial = ka[1].compareTo(kb[1]);
    if (initial != 0) return initial;
    // 稳定兜底。
    final name = a.nickname.compareTo(b.nickname);
    if (name != 0) return name;
    return a.userId.compareTo(b.userId);
  }

  /// 当前自动排序结果里「其余好友」的 id 顺序（不含自己）。
  /// 进入最大化时用快照冻结这个顺序。
  static List<String> sortedIds(List<Friend> friends) =>
      sort(friends).skip(1).map((f) => f.userId).toList();

  /// 按冻结的 id 顺序重排好友（最大化固定顺序用）。
  /// 自己恒第一；[order] 中的 id 依次排列；快照之后新增、不在快照里的好友
  /// 追加到末尾（按自动排序规则），保证数据刷新不会丢人。
  static List<Friend> orderByIds(List<Friend> friends, List<String> order) {
    if (friends.isEmpty) return friends;
    final self = friends.first;
    final byId = <String, Friend>{for (final f in friends.skip(1)) f.userId: f};
    final ordered = <Friend>[];
    for (final id in order) {
      final friend = byId.remove(id);
      if (friend != null) ordered.add(friend);
    }
    if (byId.isNotEmpty) {
      final extra = byId.values.toList()..sort(_compare);
      ordered.addAll(extra);
    }
    return List<Friend>.unmodifiable(<Friend>[self, ...ordered]);
  }

  /// 未读基线：首次成功拉取只建立基线，之后的轮询才按增量通知。
  static Map<String, int> _lastUnreadCounts = <String, int>{};
  static bool _unreadBaselineReady = false;

  /// 好友状态轮询间隔：20 秒（与心跳一致，状态变化最多 20 秒后反映到 UI）。
  static const Duration pollInterval = Duration(seconds: 20);
  static Timer? _pollTimer;

  /// 账号切换时清空上一账户的好友数据，避免心跳/拉取在途期间好友卡仍显示旧账户状态。
  static void clear() {
    list.value = const <Friend>[];
    _lastUnreadCounts.clear();
    _unreadBaselineReady = false;
    _loadFailureNotified = false;
    viewingPeerUserId = null;
  }

  /// 启动状态轮询（登录后）。重复调用安全。
  static void startPolling() {
    _pollTimer ??= Timer.periodic(pollInterval, (_) => load());
  }

  /// 停止轮询（退出登录 / app 关闭）。
  static void stopPolling() {
    _pollTimer?.cancel();
    _pollTimer = null;
  }

  /// 启动或登录态变化时调用。拉取失败保留空列表，界面不显示假数据。
  static Future<void> load() async {
    final me = AuthStore.currentUserId;
    if (me == null || me.isEmpty) {
      list.value = const <Friend>[];
      _loadFailureNotified = false;
      return;
    }
    try {
      final config = jsonDecode(
        await rootBundle.loadString('assets/supabase.json'),
      ) as Map<String, dynamic>;
      final key = config['anon_key'] as String? ?? '';
      if (key.isEmpty) {
        _reportLoadFailure();
        return;
      }

      final bases =
          <String>[
                (config['url'] as String? ?? '').trim(),
                (config['fallback_url'] as String? ?? '').trim(),
              ]
              .map((base) => base.replaceAll(RegExp(r'/+$'), ''))
              .where((base) => base.isNotEmpty)
              .toList();

      for (final base in bases) {
        final raw = await _post(
          '$base/rest/v1/rpc/friend_list',
          key,
          <String, Object?>{'p_me': me},
        );
        if (raw == null) continue;
        final rows = raw['data'];
        if (rows is! List) continue;

        final friends = <Friend>[];
        for (final item in rows) {
          if (item is! Map) continue;
          final userId = '${item['user_id'] ?? ''}';
          if (userId.isEmpty) continue;
          final nickname = '${item['nickname'] ?? ''}';
          if (nickname.isEmpty) continue;
          final avatar = '${item['avatar_url'] ?? ''}'.trim();
          final title = '${item['title'] ?? ''}'.trim();
          friends.add(
            Friend(
              userId: userId,
              nickname: nickname,
              avatarUrl: avatar.isEmpty ? null : avatar,
              title: title.isEmpty ? null : title,
              memberLevel: MemberLevel.fromCode(
                item['member_level'] as String?,
              ),
              memberExpiresAt: AppTime.parseCloudTime(
                '${item['member_expires_at'] ?? ''}',
              ),
              presence: Presence.fromCode(item['presence'] as String?),
              unreadCount: (item['unread_count'] as num?)?.toInt() ?? 0,
            ),
          );
        }

        // 云端已按状态/会员排序；仅把当前登录账号提到首位。
        if (me.isNotEmpty) {
          final index = friends.indexWhere((f) => f.userId == me);
          if (index > 0) {
            final self = friends.removeAt(index);
            friends.insert(0, self);
          }
        }
        _loadFailureNotified = false;
        _applyLoaded(List<Friend>.unmodifiable(friends));
        return;
      }
      _reportLoadFailure();
    } catch (_) {
      _reportLoadFailure();
    }
  }

  /// 连续失败只通知一次；恢复成功后下一轮失败才会再弹。
  static void _reportLoadFailure() {
    if (_loadFailureNotified) return;
    _loadFailureNotified = true;
    AppToasts.showDataFailure('好友列表');
  }

  /// 写入好友列表，并按未读增量触发「收到新消息」通知。
  /// 首次成功拉取只建立基线，避免切号后把历史未读一次性弹完。
  static void _applyLoaded(List<Friend> friends) {
    final previous = _lastUnreadCounts;
    final baselineReady = _unreadBaselineReady;
    _lastUnreadCounts = <String, int>{
      for (final friend in friends) friend.userId: friend.unreadCount,
    };
    _unreadBaselineReady = true;
    list.value = friends;
    if (!baselineReady) return;
    unawaited(_notifyNewMessages(friends, previous));
  }

  static Future<void> _notifyNewMessages(
    List<Friend> friends,
    Map<String, int> previous,
  ) async {
    final me = AuthStore.currentUserId;
    if (me == null || me.isEmpty) return;
    for (final friend in friends) {
      if (friend.userId == me || friend.userId == viewingPeerUserId) continue;
      final before = previous[friend.userId] ?? 0;
      if (friend.unreadCount <= before) continue;
      final content = await ChatStore.latestIncomingContent(friend.userId);
      if (content == null || content.isEmpty) continue;
      AppToasts.show('${friend.nickname}的消息', content);
    }
  }

  static Future<Map<String, dynamic>?> _post(
    String url,
    String key,
    Map<String, Object?> payload,
  ) async {
    // 主站偶发 SSL 握手超时：同一地址重试一次再放弃，避免单次网络抖动
    // 就弹「好友列表获取失败」。fallback 地址不可用时也不会立即误报。
    final body = utf8.encode(jsonEncode(payload));
    for (var attempt = 0; attempt < 2; attempt++) {
      final client = HttpClient()
        ..userAgent = 'FGSteam/1.0'
        ..connectionTimeout = const Duration(seconds: 8);
      try {
        final request = await client.postUrl(Uri.parse(url));
        request.headers.set('apikey', key);
        request.headers.set('Authorization', 'Bearer $key');
        // user_id 可能是中文，显式 UTF-8 并用 bytes 写入，否则 HttpClient
        // 按 Latin-1 编码会让整个 friend_list 请求在 postUrl 阶段直接失败。
        request.headers.set('Content-Type', 'application/json; charset=utf-8');
        request.add(body);
        final response = await request.close().timeout(
          const Duration(seconds: 20),
        );
        final text = await response.transform(utf8.decoder).join();
        if (response.statusCode != HttpStatus.ok) continue;
        final decoded = jsonDecode(text);
        // RPC 返回 jsonb 数组，PostgREST 直接就是 JSON 数组；统一包一层 data。
        if (decoded is List) {
          return <String, dynamic>{'data': decoded};
        }
        return decoded is Map<String, dynamic> ? decoded : null;
      } catch (_) {
        // 重试一次。
      } finally {
        client.close(force: true);
      }
    }
    return null;
  }
}
