import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../activities/activity_catalog.dart';
import '../help/app_time.dart';
import '../help/cache_downloader.dart';

/// 插件目录条目。展示信息全部来自本地 plugin.json，downloadUrl 仅用于版本更新。
class PluginItem {
  const PluginItem({
    required this.id,
    required this.category,
    required this.code,
    required this.name,
    required this.author,
    required this.version,
    required this.updatedAt,
    this.downloadUrl = '',
    this.previewUrl = '',
  });

  final int id;
  final String category;
  final String code;
  final String name;
  final String author;
  final String version;
  final DateTime updatedAt;
  final String downloadUrl;

  /// 官网发布的预览图地址；本地预览未下载时直接读云端，不留空白。
  final String previewUrl;

  bool get isGame => category == '小游戏';

  PluginItem withId(int nextId) => PluginItem(
        id: nextId,
        category: category,
        code: code,
        name: name,
        author: author,
        version: version,
        updatedAt: updatedAt,
        downloadUrl: downloadUrl,
        previewUrl: previewUrl,
      );
}

/// 插件目录：功能全部本地运行，只有版本检查与更新包下载会联网。
/// 目录数据来自 `%APPDATA%\FGSteam\plugins` 下的本地清单，网络失败时照常离线使用。
abstract final class PluginStore {
  static final ValueNotifier<List<PluginItem>> items =
      ValueNotifier<List<PluginItem>>(<PluginItem>[]);

  /// 已安装代号 -> 本地 plugin.json 中的版本号。
  static final ValueNotifier<Map<String, String>> installedVersions =
      ValueNotifier<Map<String, String>>(<String, String>{});

  static bool _loaded = false;

  /// 官网清单发布的插件版本；本地清单更新后自动刷新卡片与静默更新。
  static List<PluginRelease> _releases = <PluginRelease>[];

  static PluginRelease? _releaseFor(String code) {
    for (final release in _releases) {
      if (release.id == code) return release;
    }
    return null;
  }

  static Future<void> _catalogChanged() async {
    _releases = await CacheDownloader.pluginReleases();
    await _refresh();
    await _checkUpdates(await _readIndex());
  }

  static String _absoluteUrl(String url) {
    if (url.startsWith('http://') || url.startsWith('https://')) return url;
    if (url.startsWith('/')) return '${ActivityCatalog.baseUrl}$url';
    return url;
  }

  /// The plugin page lists cards by catalog id descending. This bundled map
  /// mirrors the database ids for offline use; a successful `plugins_list`
  /// call replaces it with the live ids.
  static Map<String, int> _remoteOrder = const <String, int>{
    'draw': 1,
    'zhubiao': 2,
    'jfes110game': 3,
    'livetip': 4,
    'gacha': 5,
  };

  static List<PluginItem> _ordered(List<PluginItem> source) {
    final sorted = List<PluginItem>.from(source);
    if (_remoteOrder.isNotEmpty) {
      sorted.sort((a, b) {
        final byId = (_remoteOrder[b.code] ?? 0).compareTo(
          _remoteOrder[a.code] ?? 0,
        );
        if (byId != 0) return byId;
        return a.name.compareTo(b.name);
      });
    }
    return [for (var i = 0; i < sorted.length; i++) sorted[i].withId(i + 1)];
  }

  /// 用户建的数据保存在各插件文件夹内，安装/更新/卸载都不删除这些文件，
  /// 打包 zip 时也会排除，避免把开发机上的数据带进分发包。
  static const Set<String> userDataFiles = <String>{
    'user_data.json',
    'user_data.js',
  };

  static Directory get root {
    final appData = Platform.environment['APPDATA'];
    if (appData == null || appData.isEmpty) {
      return Directory('plugins');
    }
    return Directory('$appData\\FGSteam\\plugins');
  }

  static Directory pluginDir(String code) => Directory('${root.path}\\$code');

  /// 安装/回滚包与版本预览都随插件放在各自文件夹内，plugins 根目录下
  /// 不再出现 packages/previews 这类集中缓存目录。
  static String packagePath(String code) => '${root.path}\\$code\\$code.zip';

  static bool isInstalled(String code) =>
      installedVersions.value.containsKey(code);

  /// 启动时调用一次：先完整读取本地目录，再后台静默检查版本更新。
  static Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    CacheDownloader.catalogRevision
        .addListener(() => unawaited(_catalogChanged()));
    await root.create(recursive: true);
    _releases = await CacheDownloader.pluginReleases();
    final index = await _readIndex();
    _scanInstalled();
    _loadItems(index);
    unawaited(_checkUpdates(index));
  }

  static void _loadItems(Map<String, String> index) {
    final manifests = <Map<String, dynamic>>[];
    final dirs =
        root
            .listSync()
            .whereType<Directory>()
            .where((dir) => _isPluginDir(_nameOf(dir.path)))
            .toList()
          ..sort((a, b) => _nameOf(a.path).compareTo(_nameOf(b.path)));

    for (final dir in dirs) {
      final manifest = File('${dir.path}\\plugin.json');
      if (!manifest.existsSync()) continue;
      try {
        final decoded = jsonDecode(manifest.readAsStringSync());
        if (decoded is! Map<String, dynamic>) continue;
        final code = '${decoded['id'] ?? ''}';
        if (code.isEmpty || code != _nameOf(dir.path)) continue;
        final entry = '${decoded['entry'] ?? 'index.html'}';
        if (!File('${dir.path}\\$entry').existsSync()) continue;
        manifests.add(decoded);
      } catch (_) {
        // 损坏的清单直接跳过，离线功能不受影响。
      }
    }

    // 官网清单中的可安装插件也进入卡片列表，用户点安装时才联网下载。
    final installedCodes = <String>{
      for (final decoded in manifests) '${decoded['id']}',
    };
    for (final release in _releases) {
      if (release.id.isEmpty || installedCodes.contains(release.id)) continue;
      manifests.add(<String, dynamic>{
        'id': release.id,
        'category': release.id == 'jfes110game' ? '小游戏' : '插件',
        'name': release.name.isEmpty ? release.id : release.name,
        'author': release.author,
        'version': release.version,
        'updated': release.updated,
        'download': _absoluteUrl(release.download),
      });
    }

    // 插件与小游戏统一按更新时间由新到旧排列；同日按名称稳定排序。
    DateTime updatedAt(Map<String, dynamic> decoded) {
      final text = '${decoded['updated'] ?? ''}';
      return AppTime.parseBusinessDate(text) ??
          AppTime.parseCloudTime(text) ??
          DateTime(1970);
    }
    manifests.sort((a, b) {
      final byDate = updatedAt(b).compareTo(updatedAt(a));
      if (byDate != 0) return byDate;
      return '${a['name'] ?? a['id'] ?? ''}'.compareTo(
        '${b['name'] ?? b['id'] ?? ''}',
      );
    });

    items.value = _ordered([
      for (final decoded in manifests)
        PluginItem(
          id: 0,
          category: '${decoded['category'] ?? '插件'}',
          code: '${decoded['id']}',
          name: '${decoded['name'] ?? decoded['id']}',
          author: '${decoded['author'] ?? ''}',
          version: '${decoded['version'] ?? ''}',
          updatedAt: updatedAt(decoded),
          downloadUrl:
              index['${decoded['id']}'] ?? '${decoded['download'] ?? ''}',
          previewUrl: _absoluteUrl(
            _releaseFor('${decoded['id']}')?.preview ??
                '${decoded['preview'] ?? ''}',
          ),
        ),
    ]);
  }

  /// 用户点安装时按选择联网下载并解包；官网清单不可用时回退本地随包 zip。
  static Future<bool> install(PluginItem item) async {
    final release = _releaseFor(item.code);
    if (release != null) {
      final url = _absoluteUrl(
        release.download.isNotEmpty ? release.download : item.downloadUrl,
      );
      if (url.isNotEmpty) {
        final ok = await _installFromUrl(item, url, release.sha256);
        if (ok) {
          await _downloadPreview(
            item.code,
            release.version.isEmpty ? item.version : release.version,
            release,
          );
          await _refresh();
          return isInstalled(item.code);
        }
        // 网络不可用时退回随包 zip，保证插件页仍可离线安装。
      }
    }
    final zip = File(packagePath(item.code));
    if (!await zip.exists()) return false;
    final ok = await _expandInto(zip, pluginDir(item.code));
    if (!ok) return false;
    await _refresh();
    return isInstalled(item.code);
  }

  /// 卸载：只删除随包分发的文件，用户数据留在原插件文件夹里，
  /// 之后从本地 zip 重新安装即可接着用。
  static Future<void> uninstall(PluginItem item) async {
    final dir = pluginDir(item.code);
    try {
      if (await dir.exists()) {
        final entries = await dir.list().toList();
        for (final entry in entries) {
          final name = _nameOf(entry.path);
          // The local rollback package lives inside this plugin folder and
          // must survive uninstall so reinstall works without the network.
          if (userDataFiles.contains(name) || name == '${item.code}.zip') {
            continue;
          }
          await entry.delete(recursive: true);
        }
      }
    } catch (_) {
      // 目录被占用时保留原状态。
      return;
    }
    final next = <String, String>{...installedVersions.value}
      ..remove(item.code);
    installedVersions.value = next;
  }

  /// 已安装插件的更新与资源缓存一样静默强制：官网清单优先，云数据库兜底。
  static Future<void> _checkUpdates(Map<String, String> index) async {
    final checksums = await _readChecksums();
    final result = await _rpc('plugins_list', <String, Object?>{});
    final remote = <String, String>{};
    final remoteOrder = <String, int>{};
    if (result is List) {
      for (final row in result) {
        if (row is! Map<String, dynamic>) continue;
        final code = '${row['code'] ?? ''}';
        if (code.isEmpty) continue;
        remote[code] = '${row['version'] ?? ''}';
        final value = row['id'];
        final catalogId = value is int
            ? value
            : value is num
                ? value.toInt()
                : int.tryParse('$value');
        if (catalogId != null) remoteOrder[code] = catalogId;
      }
    }
    if (remoteOrder.isNotEmpty) {
      _remoteOrder = remoteOrder;
      items.value = _ordered(items.value);
    }
    for (final item in items.value) {
      final release = _releaseFor(item.code);
      if (release != null && release.version.isNotEmpty) {
        if (_versionCompare(item.version, release.version) < 0) {
          final url = _absoluteUrl(
            release.download.isNotEmpty
                ? release.download
                : index[item.code] ?? '',
          );
          if (url.isNotEmpty) {
            unawaited(_update(item, url, release.sha256, release));
          }
        }
        continue;
      }
      final target = remote[item.code];
      final url = index[item.code];
      if (target == null ||
          target.isEmpty ||
          url == null ||
          url.isEmpty ||
          _versionCompare(item.version, target) >= 0) {
        continue;
      }
      unawaited(_update(item, url, checksums[item.code] ?? '', null));
    }
  }

  static Future<void> _update(
    PluginItem item,
    String url,
    String expectedSha,
    PluginRelease? release,
  ) async {
    final ok = await _installFromUrl(item, url, expectedSha);
    if (!ok) return;
    await _downloadPreview(
      item.code,
      release?.version ?? item.version,
      release,
    );
    await _refresh();
  }

  /// 下载 zip、校验 sha256、解包并同步回滚包；失败时保留旧版本。
  static Future<bool> _installFromUrl(
    PluginItem item,
    String url,
    String expectedSha,
  ) async {
    final bytes = await _downloadBytes(url);
    if (bytes == null) return false;
    // 官网缓存的旧包可能仍在服务：校验失败就跳过，绝不覆盖本地新版本。
    if (expectedSha.isNotEmpty &&
        sha256.convert(bytes).toString().toLowerCase() !=
            expectedSha.toLowerCase()) {
      debugPrint('Plugin update skipped, checksum mismatch: ${item.code}');
      return false;
    }
    final temp = Directory(
      '${root.path}\\.tmp-${item.code}-${DateTime.now().microsecondsSinceEpoch}',
    );
    final zip = File('${temp.path}\\plugin.zip');
    try {
      await temp.create(recursive: true);
      await zip.writeAsBytes(bytes, flush: true);
      if (!await _expandInto(zip, pluginDir(item.code))) return false;
      await File(packagePath(item.code)).writeAsBytes(bytes, flush: true);
      return true;
    } catch (_) {
      return false;
    } finally {
      if (await temp.exists()) {
        await temp.delete(recursive: true);
      }
    }
  }

  static Future<void> _downloadPreview(
    String code,
    String version,
    PluginRelease? release,
  ) async {
    if (release == null || release.preview.isEmpty) return;
    final url = _absoluteUrl(release.preview);
    final bytes = await _downloadBytes(url);
    if (bytes == null) return;
    try {
      final file = File(previewPath(code, version));
      await file.parent.create(recursive: true);
      await file.writeAsBytes(bytes, flush: true);
    } catch (_) {}
  }

  static Future<bool> _expandInto(File zip, Directory target) async {
    final temp = Directory(
      '${root.path}\\.tmp-${_nameOf(target.path)}-${DateTime.now().microsecondsSinceEpoch}',
    );
    final stage = Directory('${temp.path}\\content');
    try {
      await temp.create(recursive: true);
      await stage.create(recursive: true);
      final result = await Process.run(
        'powershell.exe',
        <String>['-NoProfile', '-EncodedCommand', _encodedExpand()],
        environment: <String, String>{
          'FG_ZIP': zip.path,
          'FG_DEST': stage.path,
        },
      );
      if (result.exitCode != 0) return false;
      final entries = await stage.list().toList();
      if (entries.isEmpty) return false;
      // 不再整目录删除：用户数据文件与随包资源同放在插件文件夹里，
      // 安装和版本更新都必须原样保留。
      await target.create(recursive: true);
      for (final entry in entries) {
        final name = _nameOf(entry.path);
        if (userDataFiles.contains(name)) continue;
        final destination = FileSystemEntity.isDirectorySync(entry.path)
            ? Directory('${target.path}\\$name')
            : File('${target.path}\\$name');
        await _copyEntry(entry, destination);
      }
      return true;
    } catch (_) {
      return false;
    } finally {
      if (await temp.exists()) {
        await temp.delete(recursive: true);
      }
    }
  }

  static Future<void> _refresh() async {
    final index = await _readIndex();
    _scanInstalled();
    _loadItems(index);
  }

  /// 只读取本地 index.json 中的下载地址，不读取其中的预览链接。
  static Future<Map<String, String>> _readIndex() async {
    final file = File('${root.path}\\index.json');
    try {
      if (!await file.exists()) return <String, String>{};
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map<String, dynamic>) return <String, String>{};
      final rows = decoded['plugins'];
      if (rows is! List) return <String, String>{};
      final result = <String, String>{};
      for (final row in rows) {
        if (row is! Map<String, dynamic>) continue;
        final code = '${row['id'] ?? ''}';
        if (code.isEmpty) continue;
        result[code] = '${row['download'] ?? ''}';
      }
      return result;
    } catch (_) {
      return <String, String>{};
    }
  }

  /// 下载包校验值，用来拒绝官网仍缓存的旧版本包。
  static Future<Map<String, String>> _readChecksums() async {
    final file = File('${root.path}\\index.json');
    try {
      if (!await file.exists()) return <String, String>{};
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map<String, dynamic>) return <String, String>{};
      final rows = decoded['plugins'];
      if (rows is! List) return <String, String>{};
      final result = <String, String>{};
      for (final row in rows) {
        if (row is! Map<String, dynamic>) continue;
        final code = '${row['id'] ?? ''}';
        if (code.isEmpty) continue;
        result[code] = '${row['sha256'] ?? ''}';
      }
      return result;
    } catch (_) {
      return <String, String>{};
    }
  }

  static void _scanInstalled() {
    final found = <String, String>{};
    if (!root.existsSync()) return;
    for (final entity in root.listSync()) {
      if (entity is! Directory) continue;
      final code = _nameOf(entity.path);
      if (!_isPluginDir(code)) continue;
      final manifest = File('${entity.path}\\plugin.json');
      if (!manifest.existsSync()) continue;
      try {
        final decoded = jsonDecode(manifest.readAsStringSync());
        if (decoded is! Map<String, dynamic>) continue;
        final id = '${decoded['id'] ?? ''}';
        if (id.isEmpty || id != code) continue;
        final entry = '${decoded['entry'] ?? 'index.html'}';
        if (!File('${entity.path}\\$entry').existsSync()) continue;
        found[id] = '${decoded['version'] ?? ''}';
      } catch (_) {
        // 损坏的清单视为未安装。
      }
    }
    installedVersions.value = found;
  }

  static bool _isPluginDir(String name) =>
      name.isNotEmpty &&
      !name.startsWith('.') &&
      name != 'packages' &&
      name != 'previews' &&
      name != 'webview2-plugin' &&
      name != 'webview2-cache';

  /// 预览图固定来自该插件文件夹，与插件版本一一对应。
  static String previewPath(String code, String version) =>
      '${root.path}\\$code\\previews\\$code-$version.webp';

  static String _nameOf(String path) =>
      path.split(RegExp(r'[\\/]')).where((part) => part.isNotEmpty).last;

  static Future<void> _copyEntry(
    FileSystemEntity source,
    FileSystemEntity target,
  ) async {
    if (source is Directory) {
      await (target as Directory).create(recursive: true);
      await for (final child in source.list()) {
        await _copyEntry(
          child,
          FileSystemEntity.isDirectorySync(child.path)
              ? Directory('${target.path}\\${_nameOf(child.path)}')
              : File('${target.path}\\${_nameOf(child.path)}'),
        );
      }
      return;
    }
    if (source is File) {
      final file = target as File;
      await file.parent.create(recursive: true);
      if (await file.exists()) await file.delete();
      await source.copy(file.path);
    }
  }

  static String _encodedExpand() {
    // Expand-Archive via -EncodedCommand: UTF-16LE base64 keeps paths with
    // spaces or non-ASCII characters intact without shell quoting issues.
    final script =
        'Expand-Archive -LiteralPath \$env:FG_ZIP '
        '-DestinationPath \$env:FG_DEST -Force';
    final codes = script.codeUnits;
    final bytes = <int>[];
    for (final code in codes) {
      bytes.add(code & 0xFF);
      bytes.add(code >> 8);
    }
    return base64.encode(bytes);
  }

  static Future<Uint8List?> _downloadBytes(String url) async {
    final client = HttpClient()
      ..userAgent = 'FGSteam/1.0'
      ..connectionTimeout = const Duration(seconds: 8);
    try {
      final request = await client.getUrl(Uri.parse(url));
      final response = await request.close().timeout(
        const Duration(seconds: 30),
      );
      if (response.statusCode != HttpStatus.ok) return null;
      return await consolidateHttpClientResponseBytes(response);
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  /// 点号版本号比较：1.10 > 1.9；非数字段按字符串比较。
  static int _versionCompare(String a, String b) {
    final left = a.split('.');
    final right = b.split('.');
    final length = left.length > right.length ? left.length : right.length;
    for (var i = 0; i < length; i++) {
      final l = i < left.length ? left[i] : '0';
      final r = i < right.length ? right[i] : '0';
      final ln = int.tryParse(l);
      final rn = int.tryParse(r);
      final result = ln != null && rn != null
          ? ln.compareTo(rn)
          : l.compareTo(r);
      if (result != 0) return result;
    }
    return 0;
  }

  static Future<dynamic> _rpc(
    String function,
    Map<String, Object?> payload,
  ) async {
    try {
      final config = jsonDecode(
        await rootBundle.loadString('assets/supabase.json'),
      ) as Map<String, dynamic>;
      final key = config['anon_key'] as String? ?? '';
      if (key.isEmpty) return null;
      final bases =
          <String>[
                (config['url'] as String? ?? '').trim(),
                (config['fallback_url'] as String? ?? '').trim(),
              ]
              .map((base) => base.replaceAll(RegExp(r'/+$'), ''))
              .where((base) => base.isNotEmpty)
              .toList();
      for (final base in bases) {
        final result = await _post('$base/rest/v1/rpc/$function', key, payload);
        if (result != null) return result;
      }
    } catch (_) {
      // 网络不可用时保持本地目录，不弹通知。
    }
    return null;
  }

  static Future<dynamic> _post(
    String url,
    String key,
    Map<String, Object?> payload,
  ) async {
    final client = HttpClient()
      ..userAgent = 'FGSteam/1.0'
      ..connectionTimeout = const Duration(seconds: 8);
    try {
      final request = await client.postUrl(Uri.parse(url));
      request.headers.set('apikey', key);
      request.headers.set('Authorization', 'Bearer $key');
      request.headers.set('Content-Type', 'application/json; charset=utf-8');
      request.add(utf8.encode(jsonEncode(payload)));
      final response = await request.close().timeout(
        const Duration(seconds: 20),
      );
      if (response.statusCode != HttpStatus.ok) return null;
      return jsonDecode(await utf8.decoder.bind(response).join());
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }
}
