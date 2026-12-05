/// 全 app 显示语言 / 本地化入口。
///
/// 设计要点：
/// - 所有短 UI 文案（按钮/标签/提示/错误）以简体中文原文为 key，查 [kStrings] 得到译文。
/// - 帖子正文、评论、评测正文、聊天消息等「长文本」不走这里：它们在渲染点传
///   `Text(..., translate: false)`，保持原样不翻译。
/// - 动态短文案（如「3天」「下载失败：$e」）在查不到整句 key 时，按词条表里的
///   中文模板反推占位值并套用译文，因此调用方无需改成模板 API。
/// - 地图名/称号/资源名/DLC 名等数据名不在 UI 词条表里，回退查旧客户端存档
///   生成的 [kDataStrings]，避免数据型短标签漏翻。
/// - 当前语言存于 [locale]，切换后 notify，顶层 ValueListenableBuilder 重建整树。
/// - 语言偏好由 LocalSettings 持久化到 %APPDATA%\FGSteam\settings.json。
library;

import 'package:flutter/widgets.dart';

import '../local_settings.dart';
import '../theme/emoji_name.dart';
import 'data_strings.dart';
import 'strings.dart';

/// 12 种显示语言，顺序固定：中文第 1 位，其后日语、英语、法语、意大利语、
/// 德语、西班牙语、韩语、葡萄牙语（巴西）、俄语、繁体中文、波兰语。
/// 代码与 theme/emoji_name.dart 的 locale 保持一致。
const List<String> kI18nLocales = <String>[
  'zh-hans',
  'ja',
  'en',
  'fr',
  'it',
  'de',
  'es',
  'ko',
  'pt',
  'ru',
  'zh-hant',
  'pl',
];

/// 各语言的本地名称（用各自语言书写），用于「显示语言」二级菜单。
const Map<String, String> kI18nLocaleNames = <String, String>{
  'zh-hans': '简体中文',
  'ja': '日本語',
  'en': 'English',
  'fr': 'Français',
  'it': 'Italiano',
  'de': 'Deutsch',
  'es': 'Español',
  'ko': '한국어',
  'pt': 'Português (Brasil)',
  'ru': 'Русский',
  'zh-hant': '繁體中文',
  'pl': 'Polski',
};

/// 默认语言：英文。首次启动（无缓存）用它。
const String kDefaultLocale = 'en';

abstract final class I18n {
  /// 当前显示语言。切换时 notify，触发整树重建。
  static final ValueNotifier<String> locale = ValueNotifier<String>(
    kDefaultLocale,
  );

  /// 启动时调用：从本地缓存恢复语言，并同步 emoji 名称语言。
  static void boot() {
    final saved = LocalSettings.displayLocale;
    final resolved = kI18nLocales.contains(saved) ? saved : kDefaultLocale;
    locale.value = resolved;
    setEmojiLocale(resolved); // emoji 名称语言跟随显示语言
  }

  /// 切换语言：持久化 + notify。非法代码忽略。
  static void setLocale(String code) {
    if (!kI18nLocales.contains(code) || code == locale.value) return;
    locale.value = code;
    setEmojiLocale(code);
    LocalSettings.saveDisplayLocale(code);
  }

  /// 翻译一段短 UI 文案。中文简体直接返回原文；其余语言先整句查表，
  /// 未命中再按中文动态模板匹配占位值，缺词条时回退英文，最后回退原文。
  static String tr(String key) {
    final lang = locale.value;
    if (lang == 'zh-hans' || key.isEmpty) return key;
    final row = kStrings[key];
    if (row != null) return row[lang] ?? row['en'] ?? key;
    // 数据名（地图/称号/资源/DLC/日程等）来自旧客户端真人确认存档。
    // 必须在动态模板之前精确命中，否则「奥运会 - 第四天」这类数据名会被
    // 宽模板「${...}天」抢走并翻成半中半英。
    final dataRow = kDataStrings[key];
    if (dataRow != null) return dataRow[lang] ?? dataRow['en'] ?? key;
    for (final template in _templatesFor(lang)) {
      final match = template.pattern.firstMatch(key);
      if (match == null) continue;
      var result = template.translation;
      for (var i = 0; i < template.tokens.length; i++) {
        result = result.replaceAll(
          template.tokens[i],
          match.group(i + 1) ?? '',
        );
      }
      return result;
    }
    return key;
  }

  /// 翻译含数据名的组合文案：先按整串模板翻译，再把其中的数据段同步替换成译文。
  /// 例如「升级为青铜会员」→ tr 得到「Upgrade to 青铜 membership」，
  /// 再用 tr('青铜') 把数据段换成 Bronze。
  static String trData(String text, List<String> data) {
    var result = tr(text);
    for (final value in data) {
      if (value.isEmpty) continue;
      final translated = tr(value);
      if (translated != value) result = result.replaceAll(value, translated);
    }
    return result;
  }

  static final Map<String, List<_Template>> _templateCache =
      <String, List<_Template>>{};

  static List<_Template> _templatesFor(String lang) =>
      _templateCache.putIfAbsent(lang, () => _buildTemplates(lang));

  static List<_Template> _buildTemplates(String lang) {
    final list = <_Template>[];
    for (final entry in kStrings.entries) {
      final source = entry.key;
      final translated = entry.value[lang] ?? entry.value['en'];
      if (translated == null) continue;
      final tokens = <String>[];
      final pattern = StringBuffer();
      var cursor = 0;
      for (final m in _templateToken.allMatches(source)) {
        pattern.write(RegExp.escape(source.substring(cursor, m.start)));
        pattern.write('(.*?)');
        tokens.add(m.group(0)!);
        cursor = m.end;
      }
      if (tokens.isEmpty) continue;
      pattern.write(RegExp.escape(source.substring(cursor)));
      // 固定字面量越多越具体。变量名很长的宽模板（如 `${...}天`）必须排在
      // 具体模板（如 `签到${...}天`）之后，否则会把整句抢走造成半翻译。
      final specificity = source.replaceAll(_templateToken, '').length;
      list.add(
        _Template(
          RegExp('^${pattern.toString()}\$', dotAll: true),
          List<String>.unmodifiable(tokens),
          translated,
          specificity,
          source.length,
        ),
      );
    }
    list.sort((a, b) {
      final bySpecificity = b.specificity.compareTo(a.specificity);
      return bySpecificity != 0
          ? bySpecificity
          : b.sourceLength.compareTo(a.sourceLength);
    });
    return list;
  }
}

/// 可复用的动态模板：`$name` / `${expr}` / 单独的 `$`。
final RegExp _templateToken = RegExp(
  r'\$\{[^}]+\}|\$[A-Za-z_][A-Za-z0-9_]*|\$',
);

class _Template {
  const _Template(
    this.pattern,
    this.tokens,
    this.translation,
    this.specificity,
    this.sourceLength,
  );

  final RegExp pattern;
  final List<String> tokens;
  final String translation;

  /// 模板里固定字面量的字符数；越大越具体，匹配优先级越高。
  final int specificity;

  /// 原始 key 长度，仅在具体度相同时作为稳定次序用。
  final int sourceLength;
}
