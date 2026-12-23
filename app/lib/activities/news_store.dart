import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart'
    show ImageProvider, MemoryImage, NetworkImage;

import '../account/auth_store.dart';
import '../i18n/i18n.dart';
import '../net/api_client.dart';
import '../theme/image_decode.dart';

/// 一条 Fandom「Latest News」新闻，对应云端 542_others_news 一行。
class NewsItem {
  const NewsItem({
    required this.id,
    required this.title,
    required this.body,
    required this.imageUrl,
    required this.sourceUrl,
    required this.rank,
    required this.fetchedAt,
    this.titleZh = '',
    this.bodyZh = '',
    this.readBy = const <String>[],
  });

  final String id;
  final String title;
  final String body;
  final String? imageUrl;
  final String? sourceUrl;
  final int rank;
  final DateTime fetchedAt;

  /// 简体中文译文；空串表示尚无译文，显示时回退英文原文。
  final String titleZh;
  final String bodyZh;

  /// 云端 read_by 列：已读该新闻的账户 id；每则新闻各自维护已读人员。
  final List<String> readBy;

  bool isReadBy(String? userId) =>
      userId != null && userId.isNotEmpty && readBy.contains(userId);

  /// 简中 / 繁中显示中文译文，其余语言显示英文原文。
  /// 译文缺失（未翻译或翻译失败）时统一回退英文，避免中文界面出现空白。
  static bool get _useChinese =>
      I18n.locale.value == 'zh-hans' || I18n.locale.value == 'zh-hant';

  String get displayTitle => _useChinese && titleZh.isNotEmpty ? titleZh : title;
  String get displayBody => _useChinese && bodyZh.isNotEmpty ? bodyZh : body;
}

/// Fandom 新闻池：客户端只读云端 542_others_news。
///
/// 抓取与翻译完全由服务端 Edge Function `news_fetch` 承担，
/// 由 pg_cron 在北京时间 01:00 / 13:00（UTC 17:00 / 05:00）定时执行，
/// 不依赖客户端在线。客户端仅负责读取展示与标记已读。
abstract final class NewsStore {
  static final ValueNotifier<List<NewsItem>> items =
      ValueNotifier<List<NewsItem>>(const <NewsItem>[]);

  static String _key = '';
  static List<String> _bases = const <String>[];

  static List<NewsItem> get news => List<NewsItem>.unmodifiable(items.value);

  /// 当前账户所有未读新闻中「最新的一则」：按网站顺序（rank 升序）取最靠前，
  /// 同 rank 取抓取时刻最新。网站最新新闻不一定 rank=0，故不再固定取首条，
  /// 改由每则新闻各自的 read_by 判定未读。
  static NewsItem? latestUnread(String? userId) {
    if (userId == null || userId.isEmpty) return null;
    NewsItem? best;
    for (final item in items.value) {
      if (item.isReadBy(userId)) continue;
      if (best == null ||
          item.rank < best.rank ||
          (item.rank == best.rank && item.fetchedAt.isAfter(best.fetchedAt))) {
        best = item;
      }
    }
    return best;
  }

  /// 当前账户是否有任一新闻未读。
  static bool hasUnread(String? userId) => latestUnread(userId) != null;

  /// 标记指定新闻已读：令牌鉴权 RPC（按 p_id 精确写行）；成功后同步本地列表。
  static Future<bool> markRead(String id) async {
    final token = AuthStore.token;
    final uid = AuthStore.currentUserId;
    if (token == null || token.isEmpty || uid == null || uid.isEmpty) {
      return false;
    }
    await _ensureConfig();
    if (_bases.isEmpty || _key.isEmpty) return false;
    final payload = <String, Object?>{'p_token': token, 'p_id': id};
    for (final base in _bases) {
      final result = await ApiClient.postJson(
        '$base/rest/v1/rpc/news_mark_read',
        payload,
        key: _key,
      );
      if (result == null || result['ok'] != true) continue;
      final next = <NewsItem>[
        for (final item in items.value)
          item.id == id
              ? NewsItem(
                  id: item.id,
                  title: item.title,
                  body: item.body,
                  imageUrl: item.imageUrl,
                  sourceUrl: item.sourceUrl,
                  rank: item.rank,
                  fetchedAt: item.fetchedAt,
                  titleZh: item.titleZh,
                  bodyZh: item.bodyZh,
                  readBy: List<String>.unmodifiable(
                    <String>[...item.readBy, if (!item.readBy.contains(uid)) uid],
                  ),
                )
              : item,
      ];
      items.value = List<NewsItem>.unmodifiable(next);
      return true;
    }
    return false;
  }

  static List<String> _stringList(Object? raw) {
    if (raw is! List) return const <String>[];
    return List<String>.unmodifiable(
      raw.whereType<Object?>().map((value) => '$value'),
    );
  }

  /// 此目录仅用于配图 webp 缓存（已纳入高级缓存，为全用户下载）；
  /// 数据库只存图片 URL，图片本体仍需从本地缓存或网络读取，故保留。
  static String? get cacheDir {
    final appData = Platform.environment['APPDATA'];
    if (appData == null || appData.isEmpty) return null;
    return '$appData\\FGSteam\\news';
  }

  /// 配图 provider：优先读本地 news\<文件名>.webp（高级缓存已为全用户下载），
  /// 本地缺失时回退 Fandom 线上直链。图片 stem 与缓存文件名严格一致。
  static ImageProvider imageProvider(String? url) {
    if (url != null && url.isNotEmpty) {
      final dir = cacheDir;
      if (dir != null) {
        final stem = _imageStem(url);
        if (stem != null && stem.isNotEmpty) {
          final file = File('$dir\\$stem.webp');
          try {
            if (file.existsSync() && file.lengthSync() > 0) {
              return FgImageDecode.file(file);
            }
          } catch (_) {}
        }
      }
      return FgImageDecode.cap(NetworkImage(url));
    }
    // 无图时用 1×1 透明占位，避免构建失败。
    return _transparent;
  }

  static final MemoryImage _transparent = MemoryImage(
    base64.decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGNgYGBgAAAABQAB/jut8JwAAAABJRU5ErkJggg==',
    ),
  );

  /// 从 Fandom 图片直链里取文件名主干（去扩展名、URL 解码）。
  /// 形如 .../images/1/17/FG_promo_X.png/revision/latest -> FG_promo_X
  static String? _imageStem(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return null;
    const extences = <String>['.png', '.jpg', '.jpeg', '.webp', '.gif', '.bmp'];
    for (final segment in uri.pathSegments) {
      final lower = segment.toLowerCase();
      for (final ext in extences) {
        if (lower.endsWith(ext)) {
          final stem = segment.substring(0, segment.length - ext.length);
          try {
            return Uri.decodeComponent(stem);
          } catch (_) {
            return stem;
          }
        }
      }
    }
    return null;
  }

  /// 启动时读取云端新闻；抓取由服务端 pg_cron 定时执行，客户端不触发。
  static void start() {
    unawaited(load());
  }

  /// 读取新闻：只读云端 542_others_news，按 rank 升序（最新在前）。
  /// 失败时保留已有数据。
  static Future<void> load() => _loadFromCloud();

  /// 从云端读取新闻；失败时保留已有数据。
  static Future<void> _loadFromCloud() async {
    await _ensureConfig();
    if (_bases.isEmpty) return;
    // 带 read_by 优先；若云端尚未建该列导致 400，回退到不含该列的查询，
    // 避免整页新闻因此全空（已读状态降级为空，不影响正文展示）。
    const columns =
        'id,title,body,image_url,source_url,rank,fetched_at,title_zh,body_zh,read_by';
    const fallbackColumns =
        'id,title,body,image_url,source_url,rank,fetched_at,title_zh,body_zh';
    for (final base in _bases) {
      var rows = await ApiClient.getRows(
        '$base/rest/v1/542_others_news?select=$columns&order=rank.asc&limit=50',
        _key,
      );
      rows ??= await ApiClient.getRows(
        '$base/rest/v1/542_others_news?select=$fallbackColumns&order=rank.asc&limit=50',
        _key,
      );
      if (rows == null) continue;
      items.value = rows.map(_fromRow).toList(growable: false);
      return;
    }
  }

  static NewsItem _fromRow(Map<String, dynamic> row) => NewsItem(
        id: '${row['id'] ?? ''}',
        title: '${row['title'] ?? ''}',
        body: '${row['body'] ?? ''}',
        imageUrl: row['image_url'] == null ? null : '${row['image_url']}',
        sourceUrl: row['source_url'] == null ? null : '${row['source_url']}',
        rank: row['rank'] is num ? (row['rank'] as num).round() : 0,
        fetchedAt:
            DateTime.tryParse('${row['fetched_at'] ?? ''}')?.toUtc() ??
                DateTime.fromMillisecondsSinceEpoch(0),
        titleZh: '${row['title_zh'] ?? ''}',
        bodyZh: '${row['body_zh'] ?? ''}',
        readBy: _stringList(row['read_by']),
      );

  static Future<void> _ensureConfig() async {
    if (_key.isNotEmpty) return;
    final spec = await ApiClient.config();
    if (spec == null) return;
    _key = spec.$1;
    _bases = spec.$2;
  }
}
