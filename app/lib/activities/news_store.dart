import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart'
    show ImageProvider, MemoryImage, NetworkImage;

import '../account/auth_store.dart';
import '../i18n/i18n.dart';
import '../local_settings.dart';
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

class _ParsedNews {
  const _ParsedNews(this.title, this.body, this.imageName);

  final String title;
  final String body;
  final String? imageName;
}

/// Fandom 新闻池：只读云端 542_others_news；采集由本类在后台接力完成。
///
/// 北京时间 01:00 / 13:00 各一次，经 MediaWiki API 读取
/// Template:Gamedescription 的 wikitext，解析「Latest News」段落、换取图片直链，
/// 再经 news_translate 翻译成中文，连同原文经 news_upsert RPC 写回云端。
/// 任何账号打开客户端都可触发采集，upsert 幂等，不会重复堆行。
abstract final class NewsStore {
  static const String _wikiApi =
      'https://fallguysultimateknockout.fandom.com/api.php';
  static const String _wikiPage =
      'https://fallguysultimateknockout.fandom.com/wiki/'
      'Fall_Guys:_Ultimate_Knockout_Wiki';

  static final ValueNotifier<List<NewsItem>> items =
      ValueNotifier<List<NewsItem>>(const <NewsItem>[]);

  static bool _started = false;
  static bool _working = false;
  static Timer? _timer;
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

  /// 新闻数据一律只读云端 542_others_news，不再有本地 news.json。
  ///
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

  /// 启动后台接力；重复调用只生效一次。
  ///
  /// 只从云端读取展示，绝不在此触发抓取。抓取（含 LLM 翻译，消耗 token）
  /// 只允许由北京时间 01:00 / 13:00 的定时器 [_scheduleNext] 自动执行，
  /// 任何手动或启动补抓入口都已移除。
  static void start() {
    if (_started) return;
    _started = true;
    unawaited(_begin());
  }

  static Future<void> _begin() async {
    await load();
    _scheduleNext();
  }

  /// 北京时间（UTC+8）的 01:00 / 13:00 对应 UTC 前一日 17:00 / 当日 05:00。
  /// 全程用 UTC 绝对时刻计算，不能用「数值=北京时、标记=UTC」的 DateTime
  /// 与本地时区构造的 DateTime 相减——那会错位 8 小时得到负 delay，
  /// 令 Timer 立即反复触发抓取、持续浪费 LLM token。
  static const List<int> _fetchHoursUtc = <int>[17, 5];

  /// 距离下一个抓取时点的真实时长，恒为正；不依赖客户端时区。
  static Duration _delayToNextSlot() {
    final now = DateTime.now().toUtc();
    DateTime? next;
    for (final hour in _fetchHoursUtc) {
      var candidate = DateTime.utc(now.year, now.month, now.day, hour);
      if (!candidate.isAfter(now)) {
        candidate = candidate.add(const Duration(days: 1));
      }
      if (next == null || candidate.isBefore(next)) next = candidate;
    }
    final delay = next!.difference(now);
    // 兜底：任何浮点/时钟异常都不允许负延迟触发立即抓取。
    return delay.isNegative ? const Duration(minutes: 1) : delay;
  }

  /// 一次性定时器：到点抓取后重新排下一个时点，避免相对间隔随时区/重启漂移。
  static void _scheduleNext() {
    _timer?.cancel();
    _timer = Timer(_delayToNextSlot(), () {
      unawaited(_fetchAndStore().whenComplete(_scheduleNext));
    });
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

  /// 抓取一次并写回云端；成功才刷新本地列表与抓取时间戳。
  /// 私有：仅由 [_scheduleNext] 在北京时间 01:00/13:00 触发，禁止手动调用。
  static Future<void> _fetchAndStore() async {
    if (_working) return;
    _working = true;
    try {
      await _ensureConfig();
      if (_bases.isEmpty || _key.isEmpty) return;
      final raw = await _getWikitext();
      if (raw == null || raw.isEmpty) return;
      final parsed = _parse(raw);
      if (parsed.isEmpty) return;
      final imageNames = <String>[];
      for (final item in parsed) {
        final name = item.imageName;
        if (name != null && name.isNotEmpty && !imageNames.contains(name)) {
          imageNames.add(name);
        }
      }
      final urls = await _imageUrls(imageNames);
      final stamp = DateTime.now().toUtc().toIso8601String();
      // 云端已有记录（本次抓取前 load() 已刷新）：id -> 旧条目。
      // 只有新增或原文变化的条目才送 LLM；未变化的直接复用已有译文，零 token。
      final existing = <String, NewsItem>{
        for (final it in items.value) it.id: it,
      };
      final rows = <Map<String, dynamic>>[];
      final toTranslate = <Map<String, dynamic>>[];
      for (var i = 0; i < parsed.length; i++) {
        final item = parsed[i];
        final name = item.imageName;
        final id = _slug(item.title);
        final row = <String, dynamic>{
          'id': id,
          'title': item.title,
          'body': item.body,
          'image_url': name == null ? null : urls[name],
          'source_url': _wikiPage,
          'rank': i,
          'fetched_at': stamp,
        };
        final old = existing[id];
        final unchanged =
            old != null && old.title == item.title && old.body == item.body;
        if (unchanged) {
          // 原文没变：复用云端译文，不调用 LLM。
          if (old.titleZh.isNotEmpty) row['title_zh'] = old.titleZh;
          if (old.bodyZh.isNotEmpty) row['body_zh'] = old.bodyZh;
        } else {
          // 新增或原文变化：才需要翻译，才消耗 token。
          toTranslate.add(row);
        }
        rows.add(row);
      }
      // 仅在自动任务里、确实有新增/变化条目时才调翻译，一次翻译即随 upsert 入库。
      if (toTranslate.isNotEmpty) {
        final translated = await _translate(toTranslate);
        if (translated.isNotEmpty) {
          for (final row in toTranslate) {
            final zh = translated['${row['id']}'];
            if (zh == null) continue;
            row['title_zh'] = zh.$1;
            row['body_zh'] = zh.$2;
          }
        }
      }
      var ok = false;
      for (final base in _bases) {
        final result = await ApiClient.postJson(
          '$base/rest/v1/rpc/news_upsert',
          <String, dynamic>{'p_items': rows},
          key: _key,
        );
        if (result != null && result['ok'] == true) {
          ok = true;
          break;
        }
      }
      if (!ok) return;
      LocalSettings.noteNewsFetched(stamp);
      // 只读取数据库：抓取写回云端后重新从云端加载，不落任何本地数据文件。
      await load();
    } catch (_) {
      // 抓取失败保留上一次成功的数据与时间戳，下一轮再试。
    } finally {
      _working = false;
    }
  }

  /// 调 news_translate Edge Function 批量翻译；返回 id -> (标题译文, 正文译文)。
  /// 任何失败都返回空 map，调用方据此保留英文原文。
  static Future<Map<String, (String, String)>> _translate(
    List<Map<String, dynamic>> rows,
  ) async {
    final result = <String, (String, String)>{};
    if (rows.isEmpty) return result;
    final payload = <String, dynamic>{
      'items': rows
          .map(
            (r) => <String, dynamic>{
              'id': '${r['id']}',
              'title': '${r['title']}',
              'body': '${r['body']}',
            },
          )
          .toList(growable: false),
    };
    for (final base in _bases) {
      try {
        final decoded = await ApiClient.postJson(
          '$base/functions/v1/news_translate',
          payload,
          key: _key,
        );
        final list = decoded?['items'];
        if (list is! List) continue;
        for (final entry in list) {
          if (entry is! Map<String, dynamic>) continue;
          final id = '${entry['id'] ?? ''}';
          if (id.isEmpty) continue;
          result[id] = (
            '${entry['title_zh'] ?? ''}',
            '${entry['body_zh'] ?? ''}',
          );
        }
        if (result.isNotEmpty) break;
      } catch (_) {
        // 换下一个 base 重试。
      }
    }
    return result;
  }

  static String _slug(String title) {
    final bytes = utf8.encode(title);
    final buffer = StringBuffer();
    for (final byte in bytes) {
      buffer.write(byte.toRadixString(16).padLeft(2, '0'));
    }
    return buffer.toString();
  }

  static Future<String?> _getWikitext() async {
    final uri = Uri.parse(
      '$_wikiApi?action=parse&page=${Uri.encodeComponent('Template:Gamedescription')}'
      '&prop=wikitext&format=json',
    );
    final decoded = await _getJson(uri);
    if (decoded == null) return null;
    final parse = decoded['parse'];
    if (parse is! Map<String, dynamic>) return null;
    final text = parse['wikitext'];
    if (text is! Map<String, dynamic>) return null;
    return text['*'] as String?;
  }

  static Future<Map<String, String>> _imageUrls(List<String> names) async {
    if (names.isEmpty) return <String, String>{};
    final titles = names.map((name) => 'File:$name').join('|');
    final uri = Uri.parse(
      '$_wikiApi?action=query&titles=${Uri.encodeComponent(titles)}'
      '&prop=imageinfo&iiprop=url&format=json',
    );
    final decoded = await _getJson(uri);
    final result = <String, String>{};
    final query = decoded?['query'];
    if (query is! Map<String, dynamic>) return result;
    final pages = query['pages'];
    if (pages is! Map<String, dynamic>) return result;
    for (final page in pages.values) {
      if (page is! Map<String, dynamic>) continue;
      final title = '${page['title'] ?? ''}';
      if (!title.startsWith('File:')) continue;
      final name = title.substring(5);
      final info = page['imageinfo'];
      if (info is List && info.isNotEmpty && info.first is Map<String, dynamic>) {
        final url = (info.first as Map<String, dynamic>)['url'];
        if (url is String && url.isNotEmpty) result[name] = url;
      }
    }
    return result;
  }

  static Future<Map<String, dynamic>?> _getJson(Uri uri) async {
    try {
      final request = await ApiClient.http.getUrl(uri);
      request.headers.set('User-Agent', 'FGSteam/2.0 (news reader)');
      request.headers.set('Cache-Control', 'no-cache');
      final response = await request.close().timeout(const Duration(seconds: 20));
      if (response.statusCode != 200) return null;
      final text = await response.transform(utf8.decoder).join();
      if (text.isEmpty) return null;
      final decoded = jsonDecode(text);
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    }
  }

  /// 解析 wikitext 中 ==Latest News:== 下所有 ===标题=== 段落。
  static List<_ParsedNews> _parse(String wikitext) {
    const marker = '==Latest News:==';
    final at = wikitext.indexOf(marker);
    if (at < 0) return const <_ParsedNews>[];
    final section = wikitext.substring(at + marker.length);
    final titlePattern = RegExp(r'^===\s*(.+?)\s*===\s*$', multiLine: true);
    final matches = titlePattern.allMatches(section).toList();
    final result = <_ParsedNews>[];
    for (var i = 0; i < matches.length; i++) {
      final match = matches[i];
      final title = match.group(1)!.trim();
      final start = match.end;
      final end = i + 1 < matches.length ? matches[i + 1].start : section.length;
      var segment = section.substring(start, end).trim();
      // 下一段二级标题出现时截断，避免把模板尾部说明混进正文。
      final nextSection = RegExp(r'^==[^=]', multiLine: true).firstMatch(segment);
      if (nextSection != null) {
        segment = segment.substring(0, nextSection.start).trim();
      }
      if (title.isEmpty) continue;
      final imageName = RegExp(r'\[\[File:([^\]|]+)').firstMatch(segment)?.group(1)?.trim();
      final body = _clean(segment);
      result.add(_ParsedNews(title, body, imageName));
    }
    return result;
  }

  /// wikitext 正文清洗为纯文本：去图片、模板值、链接语法与样式标记。
  static String _clean(String raw) {
    var text = raw;
    text = text.replaceAll(RegExp(r'\[\[File:[^\]]*\]\]'), '');
    // 带显示文本的链接取显示文本，裸链接取目标名。
    text = text.replaceAllMapped(
      RegExp(r'\[\[([^\]|]+)\|([^\]]+)\]\]'),
      (m) => m.group(2)!.trim(),
    );
    text = text.replaceAllMapped(
      RegExp(r'\[\[([^\]]+)\]\]'),
      (m) => m.group(1)!.trim(),
    );
    text = text.replaceAllMapped(
      RegExp(r'\[https?://[^\s\]]+\s+([^\]]+)\]'),
      (m) => m.group(1)!.trim(),
    );
    // 已知模板：Date 取参数值；Kudos 图标转成「数值 + 单位」纯文本
    // （原网页渲染为紫色图标，数据库只存文本，单位词交由翻译链路转中文）。
    text = text.replaceAllMapped(
      RegExp(r'\{\{Date\|([^}]+)\}\}', caseSensitive: false),
      (m) => m.group(1)!.trim(),
    );
    text = text.replaceAllMapped(
      RegExp(r'\{\{Kudos\|([^}]+)\}\}', caseSensitive: false),
      (m) => '${m.group(1)!.trim()} Kudos',
    );
    text = text.replaceAllMapped(
      RegExp(r'\{\{[^{}|]+\|[^{}]+\}\}'),
      (m) => m.group(0)!.split('|').last.replaceAll(RegExp(r'\}\}$'), ''),
    );
    text = text.replaceAll(RegExp(r'\{\{[^{}]+\}\}'), '');
    text = text.replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n');
    text = text.replaceAll(RegExp(r'<[^>]+>'), '');
    text = text.replaceAll(RegExp(r"'{2,5}"), '');
    text = text.replaceAll(RegExp(r'\n{3,}'), '\n\n');
    return text.trim();
  }
}
