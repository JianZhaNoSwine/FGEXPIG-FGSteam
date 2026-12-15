import 'package:flutter/foundation.dart';

import 'news_bundle_store.dart';

/// 单条活动动态：帖子数据库 id、原始编号、标题、发布时间文本、正文、评论数。
class DynamicItem {
  const DynamicItem({
    required this.postId,
    required this.index,
    required this.title,
    required this.time,
    required this.content,
    required this.commentCount,
    required this.sortTime,
  });

  /// 旧 231_library_posts.id：仅作历史编号；331 任务奖励按帖子真实显示标题匹配。
  final int postId;

  /// 左侧序号徽标编号：post_key（如 hotspot-15）的数字 + 1，
  /// 面向用户的序号一律从 1 开始。
  final int index;
  final String title;
  final String time;

  /// 帖子正文（展开态自适应列顶部显示）。
  final String content;
  final int commentCount;

  /// 仅用于按新到旧排序；界面显示仍用原始 time 文本。
  final DateTime sortTime;

  /// 解析形如 2026/11/13/17:22 或 2026/2/14/12:00 的时间文本。
  static DateTime parseTime(String value) =>
      NewsBundleStore.parseTimeFor(value);
}

/// 单条评论：作者名 + 正文 + 时间 + 回复对象。
class CommentItem {
  const CommentItem({
    required this.id,
    required this.author,
    required this.content,
    required this.createdAt,
    this.replyTo,
  });

  final int id;
  final String author;
  final String content;
  final DateTime createdAt;

  /// 被回复者名字（父评论作者）；null=非回复。
  final String? replyTo;
}

/// 动态数据源：只读本地 `%APPDATA%\FGSteam\resources\<活动>\news.txt`。
/// 按发布时间从新到旧排序；无网络请求，文件缺失时留空（不写假数据）。
abstract final class DynamicStore {
  static final ValueNotifier<List<DynamicItem>> items =
      ValueNotifier<List<DynamicItem>>(const <DynamicItem>[]);

  /// 当前已加载的活动 id，避免卡片切换时短暂显示上个活动的数据。
  static String? loadedActivityId;

  /// 评论列表：按当前选中的帖子 id 从本地 txt 索引取。
  static final ValueNotifier<List<CommentItem>> comments =
      ValueNotifier<List<CommentItem>>(const <CommentItem>[]);

  /// 评论数据对应的帖子 id（避免切换选中项时短暂显示上个帖子的评论）。
  static int? loadedCommentsPostId;

  /// 全站最新帖（跨活动），任务页「评论与回复」卡使用。
  /// 与按活动加载的 items 相互独立，避免任务页覆盖库存页当前活动数据。
  static final ValueNotifier<List<DynamicItem>> latestItems =
      ValueNotifier<List<DynamicItem>>(const <DynamicItem>[]);

  static DynamicItem _convert(NewsPost post) {
    final digits = RegExp(r'\d+').firstMatch(post.postKey)?[0];
    return DynamicItem(
      postId: post.postId,
      index: (int.tryParse(digits ?? '') ?? 0) + 1,
      title: post.title,
      time: post.time,
      content: post.content,
      commentCount: post.commentCount,
      sortTime: DynamicItem.parseTime(post.time),
    );
  }

  /// 读取全站最新帖；[limit] 为空时加载全部（任务页展开态不设显示上限）。
  static Future<void> loadLatest([int? limit]) async {
    await NewsBundleStore.load();
    final posts = NewsBundleStore.latest();
    final list = <DynamicItem>[
      for (final post in limit == null ? posts : posts.take(limit))
        _convert(post),
    ];
    latestItems.value = list;
  }

  static Future<void> load(String activityId) async {
    await NewsBundleStore.load();
    final list = <DynamicItem>[
      for (final post in NewsBundleStore.posts(activityId)) _convert(post),
    ];
    list.sort((a, b) => b.sortTime.compareTo(a.sortTime));
    loadedActivityId = activityId;
    items.value = list;
  }

  /// 取指定帖子的评论（作者、正文、层级回复），按 txt 中的顺序展开。
  static Future<void> loadComments(int postId) async {
    if (loadedCommentsPostId == postId) return;
    await NewsBundleStore.load();
    final post = NewsBundleStore.post(postId);
    final list = <CommentItem>[];
    var nextId = 1;
    void walk(List<NewsComment> comments, String? replyTo) {
      for (final comment in comments) {
        list.add(
          CommentItem(
            id: nextId++,
            author: comment.author,
            content: comment.content,
            createdAt: DateTime.fromMillisecondsSinceEpoch(0),
            replyTo: replyTo,
          ),
        );
        walk(comment.replies, comment.author);
      }
    }

    if (post != null) walk(post.comments, null);
    loadedCommentsPostId = postId;
    comments.value = list;
  }
}
