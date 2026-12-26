import 'dart:io';

import 'package:flutter/foundation.dart';

import '../mobile/mobile_paths.dart';
import 'activity_cache.dart';

/// 一条层级评论：作者名、正文、子回复。
class NewsComment {
  const NewsComment({
    required this.author,
    required this.content,
    required this.replies,
  });

  final String author;
  final String content;
  final List<NewsComment> replies;
}

/// 一个帖子：保留原 txt 的时间/标题/正文，并给出与旧数据库一致的 postId。
class NewsPost {
  const NewsPost({
    required this.postId,
    required this.postKey,
    required this.activityId,
    required this.title,
    required this.time,
    required this.content,
    required this.comments,
  });

  /// 旧 `231_library_posts.id`，与活动顺序 + 段序号一一对应。
  final int postId;
  final String postKey;
  final String activityId;
  final String title;
  final String time;
  final String content;
  final List<NewsComment> comments;

  int get commentCount {
    var count = 0;
    void walk(List<NewsComment> list) {
      for (final comment in list) {
        count++;
        walk(comment.replies);
      }
    }

    walk(comments);
    return count;
  }
}

/// 动态/评论的唯一数据源：只读 `%APPDATA%\FGSteam\resources\<活动>\news.txt`。
///
/// txt 采用旧客户端格式：时间行 + 标题 + `---` + 正文 + `---` + 层级评论
/// （Tab / 4 空格表示一级缩进），空行分段。客户端不联网，文件缺失即为空数据。
abstract final class NewsBundleStore {
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  static final Map<String, List<NewsPost>> _byActivity =
      <String, List<NewsPost>>{};
  static final Map<int, NewsPost> _byId = <int, NewsPost>{};
  static final List<NewsPost> _all = <NewsPost>[];
  static bool _loaded = false;

  /// 读取并解析全部本地 news.txt；重复调用直接复用缓存。
  static Future<void> load() async {
    if (_loaded) return;
    final loaded = await compute(_parseAll, null);
    _byActivity.clear();
    _byId.clear();
    _all.clear();
    for (final entry in loaded.entries) {
      _byActivity[entry.key] = entry.value;
      for (final post in entry.value) {
        _byId[post.postId] = post;
        _all.add(post);
      }
    }
    _loaded = true;
    revision.value++;
  }

  /// 强制重新读盘（缓存文件被替换后调用）。
  static Future<void> reload() async {
    _loaded = false;
    await load();
  }

  static List<NewsPost> posts(String activityId) =>
      _byActivity[activityId] ?? const <NewsPost>[];

  static NewsPost? post(int postId) => _byId[postId];

  /// 全站帖子，按时间从新到旧。
  static List<NewsPost> latest() {
    final list = List<NewsPost>.from(_all);
    list.sort((a, b) {
      final byTime = _parseTime(b.time).compareTo(_parseTime(a.time));
      return byTime != 0 ? byTime : b.postId.compareTo(a.postId);
    });
    return list;
  }

  /// 全部评论的扁平视图（作者 + 正文），供水军发言榜聚合。
  static List<NewsComment> allComments() {
    final list = <NewsComment>[];
    void walk(List<NewsComment> comments) {
      for (final comment in comments) {
        list.add(comment);
        walk(comment.replies);
      }
    }

    for (final post in _all) {
      walk(post.comments);
    }
    return list;
  }

  /// 公开时间解析，供 DynamicItem 复用（仅解析本地时间文本，无副作用）。
  static DateTime parseTimeFor(String value) => _parseTime(value);

  static DateTime _parseTime(String value) {
    final parts = value.split('/');
    if (parts.length != 4) return DateTime.fromMillisecondsSinceEpoch(0);
    final year = int.tryParse(parts[0].trim());
    final month = int.tryParse(parts[1].trim());
    final day = int.tryParse(parts[2].trim());
    final clock = parts[3].split(':');
    final hour = clock.isNotEmpty ? int.tryParse(clock[0].trim()) : null;
    final minute = clock.length > 1 ? int.tryParse(clock[1].trim()) : null;
    if (year == null ||
        month == null ||
        day == null ||
        hour == null ||
        minute == null) {
      return DateTime.fromMillisecondsSinceEpoch(0);
    }
    return DateTime(year, month, day, hour, minute);
  }

  /// 后台 isolate：解析全部 txt，避免主线程卡顿。
  /// 活动列表完全动态发现：扫描缓存 `resources` 下所有含 news.txt 的活动目录，
  /// 按目录名排序。不写死任何活动，新增活动只要 news.txt 随缓存下载即自动解析。
  static Map<String, List<NewsPost>> _parseAll(void _) {
    final result = <String, List<NewsPost>>{};
    final root = ActivityCache.root;
    if (root == null || root.isEmpty) return result;
    var nextId = 1;
    final timePattern = RegExp(r'^\d{4}/\d{1,2}/\d{1,2}/\d{1,2}:\d{2}$');

    final resourcesDir = ActivityCache.dir('resources');
    if (!resourcesDir.existsSync()) return result;
    final activityIds = <String>[];
    for (final entity in resourcesDir.listSync(followLinks: false)) {
      if (entity is! Directory) continue;
      final name = entity.path.split(RegExp(r'[\\/]')).last;
      if (name.isEmpty || activityIds.contains(name)) continue;
      if (File(MobilePaths.join(entity.path, 'news.txt')).existsSync()) {
        activityIds.add(name);
      }
    }
    activityIds.sort();

    for (final activityId in activityIds) {
      final file = ActivityCache.file('resources/$activityId/news.txt');
      String text;
      try {
        if (!file.existsSync()) continue;
        text = file.readAsStringSync();
      } catch (_) {
        continue;
      }
      final posts = <NewsPost>[];
      String? time;
      String title = '';
      final contentLines = <String>[];
      final commentRows = <_CommentRow>[];
      var mode = 0; // 0=idle 1=title 2=content-marker 3=content 4=comments

      void finish() {
        if (time == null) return;
        final comments = _buildCommentTree(commentRows);
        posts.add(
          NewsPost(
            postId: nextId++,
            postKey: 'hotspot-${posts.length}',
            activityId: activityId,
            title: title,
            time: time!,
            content: contentLines.join('\n').replaceAll(RegExp(r'\n+$'), ''),
            comments: comments,
          ),
        );
        time = null;
        title = '';
        contentLines.clear();
        commentRows.clear();
      }

      final lines = text.split(RegExp(r'\r\n|\r|\n'));
      for (final raw in lines) {
        final trimmed = raw.trim();
        if (timePattern.hasMatch(trimmed)) {
          finish();
          time = trimmed;
          mode = 1;
          continue;
        }
        if (time == null) continue;
        if (mode == 1) {
          if (trimmed.isNotEmpty) {
            title = trimmed;
            mode = 2;
          }
        } else if (mode == 2) {
          if (trimmed == '---') mode = 3;
        } else if (mode == 3) {
          if (trimmed == '---') {
            mode = 4;
          } else {
            contentLines.add(raw);
          }
        } else if (mode == 4 && trimmed.isNotEmpty) {
          final row = _commentFromLine(raw);
          if (row != null) commentRows.add(row);
        }
      }
      finish();
      result[activityId] = posts;
    }
    return result;
  }

  static _CommentRow? _commentFromLine(String line) {
    var indent = 0;
    var spaces = 0;
    for (final char in line.runes) {
      if (char == 0x09) {
        indent++;
      } else if (char == 0x20) {
        spaces++;
      } else {
        break;
      }
    }
    indent += (spaces / 4).ceil();
    final raw = line.trim();
    if (raw.isEmpty) return null;
    final colon = RegExp(r'[：:]').firstMatch(raw);
    if (colon == null || colon.start == 0) {
      return _CommentRow(indent, '匿名', raw);
    }
    return _CommentRow(
      indent,
      raw.substring(0, colon.start).trim(),
      raw.substring(colon.end).trim(),
    );
  }

  static List<NewsComment> _buildCommentTree(List<_CommentRow> rows) {
    final roots = <NewsComment>[];
    final stack = <NewsComment>[];
    int? base;
    for (final row in rows) {
      final level = row.level < 0 ? 0 : row.level;
      base ??= level;
      final depth = level - base < 0 ? 0 : level - base;
      final comment = NewsComment(author: row.author, content: row.content, replies: <NewsComment>[]);
      if (depth == 0) {
        roots.add(comment);
        stack
          ..clear()
          ..add(comment);
        continue;
      }
      while (stack.length > depth) {
        stack.removeLast();
      }
      if (stack.isEmpty) {
        roots.add(comment);
        stack.add(comment);
        continue;
      }
      final parent = stack.last;
      parent.replies.add(comment);
      stack.add(comment);
    }
    return roots;
  }
}

class _CommentRow {
  const _CommentRow(this.level, this.author, this.content);

  final int level;
  final String author;
  final String content;
}
