import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 版本更新日志条目。
class VersionNotes {
  const VersionNotes({
    required this.version,
    required this.title,
    required this.lines,
  });

  /// 元素编号（三位补零，如 002 = 氦）。
  final String version;

  /// 标题行：FGSteam V4 <元素名> <功能标题>。
  final String title;

  /// 简短概括行。
  final List<String> lines;
}

/// 从云数据库 017_core_versions 表读取更新日志。
/// version 为元素原子序数三位补零，不再使用旧式 4.NNN 代号。
/// notes 第一项为标题，其余为功能概括。
abstract final class ChangelogStore {
  static final Map<String, VersionNotes> _byCode = {};

  /// 日志加载完成后自增，供界面刷新。
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  /// 取某元素（原子序数）对应的日志；无记录返回 null。
  static VersionNotes? forElement(int atomicNumber) {
    return _byCode[atomicNumber.toString().padLeft(3, '0')];
  }

  static Future<void> load() async {
    try {
      final config = jsonDecode(
        await rootBundle.loadString('assets/supabase.json'),
      ) as Map<String, dynamic>;
      final key = config['anon_key'] as String? ?? '';
      if (key.isEmpty) return;

      final bases =
          <String>[
                (config['url'] as String? ?? '').trim(),
                (config['fallback_url'] as String? ?? '').trim(),
              ]
              .map((base) => base.replaceAll(RegExp(r'/+$'), ''))
              .where((base) => base.isNotEmpty)
              .toList();

      for (final base in bases) {
        final rows = await _fetch(base, key);
        if (rows == null) continue;
        final parsed = <String, VersionNotes>{};
        for (final row in rows) {
          final version = '${row['version'] ?? ''}'.trim();
          if (version.isEmpty) continue;
          final raw = row['notes'];
          var title = '';
          final lines = <String>[];
          if (raw is List) {
            for (final item in raw) {
              final text = '$item'.trim();
              if (text.isEmpty || text == '更新内容') continue;
              if (title.isEmpty && text.startsWith('FGSteam V4 ')) {
                title = text;
                continue;
              }
              lines.add(text.startsWith('- ') ? text.substring(2) : text);
            }
          }
          if (title.isEmpty) title = 'FGSteam V4 $version';
          parsed[version] = VersionNotes(
            version: version,
            title: title,
            lines: lines,
          );
        }
        _byCode
          ..clear()
          ..addAll(parsed);
        revision.value++;
        return;
      }
    } catch (_) {
      // 保留已有数据，不发布 revision。
    }
  }

  static Future<List<Map<String, dynamic>>?> _fetch(
    String base,
    String key,
  ) async {
    final client = HttpClient()
      ..userAgent = 'FGSteam/1.0'
      ..connectionTimeout = const Duration(seconds: 8);
    try {
      final uri = Uri.parse('$base/rest/v1/017_core_versions?select=version,notes');
      final request = await client.getUrl(uri);
      request.headers.set('apikey', key);
      request.headers.set('Authorization', 'Bearer $key');
      final response = await request.close().timeout(
        const Duration(seconds: 20),
      );
      if (response.statusCode != HttpStatus.ok) return null;
      final text = await response.transform(utf8.decoder).join();
      final decoded = jsonDecode(text);
      if (decoded is! List) return null;
      return decoded.whereType<Map<String, dynamic>>().toList();
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }
}
