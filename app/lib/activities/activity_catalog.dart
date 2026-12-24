import 'activity_store.dart';

abstract final class ActivityCatalog {
  static const String baseUrl = 'https://fgexpig.cc';

  static List<String> get ids => ActivityStore.ids;

  /// 全部 display=1 的可见活动（底栏同一排序规则，不限前 9 个）。
  /// 访客没有库存合集，底栏直接使用这份完整队列。
  static List<String> get orderedIds => ActivityStore.orderedIds;

  static String get defaultId => ActivityStore.defaultId;

  static String logo(String id) => '$baseUrl/resources/.core/$id.webp';
  static String wallpaper(String id) =>
      '$baseUrl/resources/.core/${id}_wallpaper.webp';
  static String music(String id) => '$baseUrl/resources/.core/$id.mp3';

  /// 评论作者头像：与官网 profile 目录一致，按昵称取 webp。
  static String avatar(String nickname) =>
      '$baseUrl/profile/${Uri.encodeComponent(nickname)}.webp';

  /// 表情包：评论正文以 \ 开头时，取其后名称为 webp（动态 webp）。
  static String sticker(String name) =>
      '$baseUrl/emoji/${Uri.encodeComponent(name)}.webp';
}
