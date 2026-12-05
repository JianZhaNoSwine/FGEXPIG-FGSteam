import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:characters/characters.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'news_bundle_store.dart';

/// 社区排行榜的一行：名次 + 名称 + 数值 + 头像（可选）+ tooltip。
class LeaderboardRow {
  const LeaderboardRow({
    required this.rank,
    required this.name,
    required this.value,
    this.avatarUrl = '',
    this.stats = const <String, num>{},
  });

  final int rank;
  final String name;
  final double value;
  final String avatarUrl;

  /// 悬停时展示的明细数值：地图榜 plays/likes/dislikes/likeRate/likeRatio，
  /// 发言榜 zh/en/punct/sticker，资产榜 stock/worth/coin/stone。
  /// 在显示层按当前语言组装文案；value 是仅用于排序的内部积分。
  final Map<String, num> stats;
}

/// 社区三榜数据：地图流行榜复用 [MapStatsStore]；这里提供
/// 水军发言榜（本地 news.txt 评论按昵称聚合，沿用旧客户端计分公式）与
/// 富豪资产榜（库存价值 / 称号身价 / 猪币 / 猪石，走只读 RPC）。
abstract final class CommunityLeaderboardStore {
  static final ValueNotifier<List<LeaderboardRow>> commentRows =
      ValueNotifier<List<LeaderboardRow>>(const <LeaderboardRow>[]);
  static final ValueNotifier<List<LeaderboardRow>> wealthRows =
      ValueNotifier<List<LeaderboardRow>>(const <LeaderboardRow>[]);

  /// 悬停排行榜某行时显示在整个 app 窗口左下角的明细文案（显示层已按当前
  /// 语言组装）；离开或离开排行榜页时清空。
  static final ValueNotifier<String> hoverDetail = ValueNotifier<String>('');

  static String _key = '';
  static List<String> _bases = const <String>[];

  static Future<void> load() async {
    await _ensureConfig();
    await Future.wait<void>(<Future<void>>[_loadComments(), _loadWealth()]);
  }

  static Map<String, String> get _headers => <String, String>{
        'apikey': _key,
        'Authorization': 'Bearer $_key',
        'Content-Type': 'application/json; charset=utf-8',
        'User-Agent': 'FGSteam/1.0',
      };

  static Future<void> _ensureConfig() async {
    if (_key.isNotEmpty) return;
    final config = jsonDecode(
      await rootBundle.loadString('assets/supabase.json'),
    ) as Map<String, dynamic>;
    _key = '${config['anon_key'] ?? ''}';
    _bases = <String>[
      '${config['url'] ?? ''}',
      '${config['fallback_url'] ?? ''}',
    ].map((base) => base.trim().replaceAll(RegExp(r'/+$'), ''))
        .where((base) => base.isNotEmpty)
        .toList();
  }

  static Future<dynamic> _get(String path) async {
    for (final base in _bases) {
      try {
        final request = await HttpClient().getUrl(Uri.parse('$base$path'));
        _headers.forEach(request.headers.set);
        final response = await request.close().timeout(const Duration(seconds: 15));
        if (response.statusCode != 200) {
          await response.drain<void>();
          continue;
        }
        return jsonDecode(await utf8.decoder.bind(response).join());
      } catch (_) {}
    }
    return null;
  }

  /// PostgREST 默认 max-rows=1000，`limit=5000` 也会被截断。
  /// 按页拉取直到返回不足一页，确保拿到全量评论（当前 5000+ 条）。
  static Future<List<dynamic>> _getAll(String path) async {
    const pageSize = 1000;
    final all = <dynamic>[];
    for (var offset = 0;; offset += pageSize) {
      final page = await _get('$path&limit=$pageSize&offset=$offset');
      if (page is! List) break;
      all.addAll(page);
      if (page.length < pageSize) break;
    }
    return all;
  }

  static Future<dynamic> _rpc(String name) async {
    for (final base in _bases) {
      try {
        final request = await HttpClient().postUrl(Uri.parse('$base/rest/v1/rpc/$name'));
        _headers.forEach(request.headers.set);
        request.write('{}');
        final response = await request.close().timeout(const Duration(seconds: 15));
        if (response.statusCode != 200) {
          await response.drain<void>();
          continue;
        }
        return jsonDecode(await utf8.decoder.bind(response).join());
      } catch (_) {}
    }
    return null;
  }

  /// 水军发言榜：评论全部来自本地 news.txt，聚合与计分放进后台 isolate，
  /// 避免几千条评论的字素遍历阻塞 UI（社区页不影响商店页加载）。
  static Future<void> _loadComments() async {
    await NewsBundleStore.load();
    final rows = NewsBundleStore.allComments();
    if (rows.isEmpty) return;
    commentRows.value = await compute(_aggregateNewsComments, rows);
  }

  /// 富豪资产榜：只读 RPC 返回真实库存价值、称号等级总和（折算身价）、猪币/猪石。
  /// fgexpig007 已在服务端排除。服务端按积分降序；
  /// 积分 = 库存×100 + 称号等级总和×100 + 猪币 + 猪石，仅作内部排序。
  static Future<void> _loadWealth() async {
    final data = await _rpc('wealth_leaderboard');
    if (data is! List) return;
    final result = <LeaderboardRow>[];
    var rank = 1;
    var previous = -1.0;
    for (var index = 0; index < data.length; index++) {
      final row = data[index];
      if (row is! Map<String, dynamic>) continue;
      double number(String key) => row[key] is num
          ? (row[key] as num).toDouble()
          : double.tryParse('${row[key] ?? 0}') ?? 0;
      final value = number('score');
      if (index > 0 && value != previous) rank = index + 1;
      previous = value;
      result.add(LeaderboardRow(
        rank: rank,
        name: '${row['nickname'] ?? ''}',
        value: value,
        avatarUrl: '${row['avatar_url'] ?? ''}',
        stats: <String, num>{
          // 原始值用于悬停明细；分块宽度按对总积分的贡献计算。
          'stock': number('stock_yuan'),
          // 服务端返回所有称号等级之和；1 级 = 100 积分，除回 100 即身价数值。
          'worth': number('title_level'),
          'coin': number('coin'),
          'stone': number('stone'),
          'stockScore': (number('stock_yuan') * 100).round(),
          'worthScore': number('title_level') * 100,
          'coinScore': number('coin'),
          'stoneScore': number('stone'),
        },
      ));
    }
    wealthRows.value = result;
  }
}

/// 后台 isolate：全量评论按昵称聚合为水军发言榜。
/// 计分对齐旧客户端 profile.rs：独立表情包（\xxx）=5 分；其余 strip_formatting
/// 后按 Unicode 字素簇遍历，含大字素字符的字素=2 分、其余=1 分，全空白跳过；
/// 字素含 emoji 或标点记标点数，中文表意字记中文数，其余字母数字记英文数；
/// 独立表情包只记表情数。昵称按 trim+lowercase 归一，明细在显示层按语言组装。
List<LeaderboardRow> _aggregateNewsComments(List<NewsComment> rows) {
  final totals = <String, _CommentTotals>{};
  for (final row in rows) {
    final name = row.author.trim();
    if (name.isEmpty) continue;
    final metrics = _commentMetrics(row.content);
    final total = totals.putIfAbsent(name.toLowerCase(), () => _CommentTotals(name));
    total.score += metrics.score;
    total.zh += metrics.zh;
    total.zhScore += metrics.zhScore;
    total.en += metrics.en;
    total.enScore += metrics.enScore;
    total.punct += metrics.punct;
    total.punctScore += metrics.punctScore;
    total.stickers += metrics.stickers;
    total.stickerScore += metrics.stickerScore;
  }
  final sorted = totals.values.where((entry) => entry.score > 0).toList()
    ..sort((a, b) {
      final byScore = b.score.compareTo(a.score);
      return byScore != 0 ? byScore : a.name.compareTo(b.name);
    });
  var rank = 1;
  final result = <LeaderboardRow>[];
  for (var index = 0; index < sorted.length; index++) {
    if (index > 0 && sorted[index].score != sorted[index - 1].score) {
      rank = index + 1;
    }
    final entry = sorted[index];
    result.add(LeaderboardRow(
      rank: rank,
      name: entry.name,
      value: entry.score.toDouble(),
      stats: <String, num>{
        // 原始数量用于悬停明细；分块宽度按分类积分贡献计算。
        'zh': entry.zh,
        'en': entry.en,
        'punct': entry.punct,
        'sticker': entry.stickers,
        'zhScore': entry.zhScore,
        'enScore': entry.enScore,
        'punctScore': entry.punctScore,
        'stickerScore': entry.stickerScore,
      },
    ));
  }
  return result;
}

_CommentTotals _commentMetrics(String raw) {
  final total = _CommentTotals();
  final text = raw.trim();
  if (_standaloneEmoji(text)) {
    total.score = 5;
    total.stickerScore = 5;
    total.stickers = 1;
    return total;
  }
  for (final grapheme in _stripFormatting(text).characters) {
    if (grapheme.trim().isEmpty) continue;
    final chars = grapheme.characters.toList();
    final large = chars.any((c) => _isLarge(c.runes.first));
    final points = large ? 2 : 1;
    total.score += points;
    final emoji = chars.any((c) => _isEmojiChar(c.runes.first));
    final punctuation = chars.any(_isPunctuationChar);
    final language =
        !emoji && !punctuation && chars.every(_isAlphanumericChar);
    if (!language) {
      // Emoji 与标点（含 CJK 标点）都记入标点数；\xxx 表情包单独记表情数。
      total.punct++;
      total.punctScore += points;
    } else if (chars.any(_isChineseChar)) {
      total.zh++;
      total.zhScore += points;
    } else {
      total.en++;
      total.enScore += points;
    }
  }
  return total;
}

/// CJK 标点单独归标点数（旧口径里被 is_alphanumeric 误算作文本）。
bool _isPunctuationChar(String char) =>
    _isEmojiChar(char.runes.first) ||
    _inRange(char.runes.first, 0x3000, 0x303F) ||
    _inRange(char.runes.first, 0xFE30, 0xFE4F) ||
    _inRange(char.runes.first, 0xFF01, 0xFF0F) ||
    _inRange(char.runes.first, 0xFF1A, 0xFF20) ||
    _inRange(char.runes.first, 0xFF3B, 0xFF40) ||
    _inRange(char.runes.first, 0xFF5B, 0xFF65);

/// 中文/日文/韩文表意字素都归入中文数；拉丁字母与数字归英文数。
bool _isChineseChar(String char) {
  final r = char.runes.first;
  return _inRange(r, 0x2E80, 0x2FFF) ||
      _inRange(r, 0x3040, 0x30FF) ||
      _inRange(r, 0x31F0, 0x31FF) ||
      _inRange(r, 0x3400, 0x4DBF) ||
      _inRange(r, 0x4E00, 0x9FFF) ||
      _inRange(r, 0xAC00, 0xD7AF) ||
      _inRange(r, 0xF900, 0xFAFF);
}

bool _inRange(int value, int start, int end) =>
    value >= start && value <= end;

bool _standaloneEmoji(String text) {
  if (!text.startsWith('\\')) return false;
  final body = text.substring(1);
  if (body.isEmpty || body.contains('\\')) return false;
  const punctuation =
      '\\/.,!?;:\'"()[]{}<>《》「」『』【】〔〕、，。！？；：…—～~·•-_+=|@#\$%^&*';
  return !body.runes.any((r) {
    final c = String.fromCharCode(r);
    return c.trim().isEmpty || punctuation.contains(c);
  });
}

/// 去掉旧客户端的格式标记：\#RRGGBB 与 \n \t \c \r \m \e \b \i（\bi 整段）。
String _stripFormatting(String text) {
  final chars = text.runes.toList();
  final out = StringBuffer();
  var index = 0;
  while (index < chars.length) {
    if (chars[index] == 0x5C) {
      var after = index;
      while (after < chars.length && chars[after] == 0x5C && after - index < 2) {
        after++;
      }
      if (after < chars.length &&
          chars[after] == 0x23 &&
          after + 6 < chars.length &&
          chars.sublist(after + 1, after + 7).every(_isHex)) {
        index = after + 7;
        continue;
      }
      if (index + 1 < chars.length) {
        final next = chars[index + 1];
        if (next == 0x5C ||
            next == 0x6E ||
            next == 0x74 ||
            next == 0x63 ||
            next == 0x72 ||
            next == 0x62 ||
            next == 0x69 ||
            next == 0x6D ||
            next == 0x65) {
          index += (next == 0x62 &&
                  index + 2 < chars.length &&
                  chars[index + 2] == 0x69)
              ? 3
              : 2;
          continue;
        }
      }
      out.writeCharCode(0x5C);
      index++;
      continue;
    }
    out.writeCharCode(chars[index]);
    index++;
  }
  return out.toString();
}

bool _isHex(int rune) =>
    (rune >= 0x30 && rune <= 0x39) ||
    (rune >= 0x41 && rune <= 0x46) ||
    (rune >= 0x61 && rune <= 0x66);

/// Rust char::is_alphanumeric 的主要口径：ASCII 字母数字 + CJK/假名/韩文等
/// 表意文字；全角区只认字母数字，emoji 与标点不算。
bool _isAlphanumericChar(String char) {
  final rune = char.runes.first;
  if ((rune >= 0x30 && rune <= 0x39) ||
      (rune >= 0x41 && rune <= 0x5A) ||
      (rune >= 0x61 && rune <= 0x7A)) {
    return true;
  }
  if (!_isLarge(rune)) return false;
  if (rune >= 0xFF01 && rune <= 0xFF60) {
    return (rune >= 0xFF10 && rune <= 0xFF19) ||
        (rune >= 0xFF21 && rune <= 0xFF3A) ||
        (rune >= 0xFF41 && rune <= 0xFF5A);
  }
  if ((rune >= 0x1F000 && rune <= 0x1FAFF) ||
      (rune >= 0x2600 && rune <= 0x27BF)) {
    return false;
  }
  return true;
}

/// 对齐旧客户端 is_large_grapheme_char（计 2 分的字符范围）。
bool _isLarge(int rune) =>
    (rune >= 0x1F000 && rune <= 0x1FAFF) ||
    (rune >= 0x2600 && rune <= 0x27BF) ||
    rune == 0xFE0F ||
    (rune >= 0x2E80 && rune <= 0x2FFF) ||
    (rune >= 0x3000 && rune <= 0x303F) ||
    (rune >= 0x3040 && rune <= 0x30FF) ||
    (rune >= 0x31F0 && rune <= 0x31FF) ||
    (rune >= 0x3400 && rune <= 0x4DBF) ||
    (rune >= 0x4E00 && rune <= 0x9FFF) ||
    (rune >= 0xAC00 && rune <= 0xD7AF) ||
    (rune >= 0xF900 && rune <= 0xFAFF) ||
    (rune >= 0xFE30 && rune <= 0xFE4F) ||
    (rune >= 0xFF01 && rune <= 0xFF60) ||
    (rune >= 0xFFE0 && rune <= 0xFFE6);

bool _isEmojiChar(int rune) =>
    (rune >= 0x1F000 && rune <= 0x1FAFF) ||
    (rune >= 0x2600 && rune <= 0x27BF) ||
    (rune >= 0x2B00 && rune <= 0x2BFF) ||
    rune == 0xFE0F ||
    rune == 0x200D;

class _CommentTotals {
  _CommentTotals([this.name = '']);

  String name;
  int score = 0;
  int zh = 0;
  int zhScore = 0;
  int en = 0;
  int enScore = 0;
  int punct = 0;
  int punctScore = 0;
  int stickers = 0;
  int stickerScore = 0;
}
