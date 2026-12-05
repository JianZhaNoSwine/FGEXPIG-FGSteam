import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'app_version.dart';
import 'cache_downloader.dart';

/// App 更新下载进度。顶栏胶囊行上方用它绘制绿色进度条。
class AppUpdateProgress {
  const AppUpdateProgress({
    this.running = false,
    this.received = 0,
    this.total = 0,
  });

  final bool running;
  final int received;
  final int total;

  double get value {
    if (total <= 0) return 0;
    return (received / total).clamp(0.0, 1.0);
  }
}

class _InstallerInfo {
  const _InstallerInfo({required this.version, required this.url});

  final String version;
  final String url;
}

/// 启动阶段的静默 App 更新器。
///
/// 数据来源为 Supabase `016_core_installers`，version 为内部版号，
/// download_url 与官网下载按钮同款。发现新版后自动下载、静默安装并重启，
/// 全程不弹窗、不等待用户操作。失败时静默跳过，不影响后续资源同步。
abstract final class AppUpdater {
  static final ValueNotifier<AppUpdateProgress> progress =
      ValueNotifier<AppUpdateProgress>(const AppUpdateProgress());

  static const Duration _timeout = Duration(seconds: 20);

  /// 确认存在新版并进入下载/安装阶段后为 true。
  /// 资源同步据此暂停：重启后由新一轮启动流程继续下载资源。
  static bool isUpdating = false;

  static Future<void> checkAndUpdate() async {
    if (!Platform.isWindows) return;
    try {
      final info = await _fetchLatest();
      if (info == null) return;
      if (!AppVersion.isNewer(info.version, AppVersion.code)) return;
      isUpdating = true;
      CacheDownloader.suspendForAppUpdate();
      await _downloadAndInstall(info);
    } catch (_) {
      progress.value = const AppUpdateProgress();
    } finally {
      // 成功路径已在 _downloadAndInstall 内 exit(0)；走到这里说明更新失败
      // 或未真正开始，恢复资源同步，不阻塞正常启动。
      if (isUpdating) {
        isUpdating = false;
        CacheDownloader.resumeAfterAppUpdate();
      }
    }
  }

  static Future<_InstallerInfo?> _fetchLatest() async {
    final config = jsonDecode(
      await rootBundle.loadString('assets/supabase.json'),
    ) as Map<String, dynamic>;
    final key = config['anon_key'] as String? ?? '';
    if (key.isEmpty) return null;
    final bases = <String>[
      (config['url'] as String? ?? '').trim(),
      (config['fallback_url'] as String? ?? '').trim(),
    ]
        .map((base) => base.replaceAll(RegExp(r'/+$'), ''))
        .where((base) => base.isNotEmpty)
        .toList();

    for (final base in bases) {
      final client = HttpClient()
        ..userAgent = 'FGSteam/${AppVersion.code}'
        ..connectionTimeout = _timeout;
      try {
        final uri = Uri.parse(
          '$base/rest/v1/016_core_installers'
          '?select=id,platform,version,download_url'
          '&platform=eq.windows'
          '&order=version.desc'
          '&limit=1',
        );
        final request = await client.getUrl(uri);
        request.headers
          ..set('apikey', key)
          ..set('Authorization', 'Bearer $key');
        final response = await request.close().timeout(_timeout);
        if (response.statusCode != HttpStatus.ok) continue;
        final text = await response.transform(utf8.decoder).join();
        final decoded = jsonDecode(text);
        if (decoded is! List || decoded.isEmpty) continue;
        final row = decoded.first;
        if (row is! Map<String, dynamic>) continue;
        final version = '${row['version'] ?? ''}'.trim();
        final url = '${row['download_url'] ?? ''}'.trim();
        if (version.isNotEmpty && url.isNotEmpty) {
          return _InstallerInfo(version: version, url: url);
        }
      } catch (_) {
        // 换下一个 base 重试。
      } finally {
        client.close(force: true);
      }
    }
    return null;
  }

  /// 先探测 Content-Length，让进度条从第一字节起就按真实总大小显示。
  /// GitHub Release 资源支持 HEAD；探测失败时退回下载响应的 Content-Length。
  static Future<int> _probeTotal(HttpClient client, String url) async {
    try {
      final request = await client.headUrl(Uri.parse(url));
      final response = await request.close().timeout(_timeout);
      await response.drain<void>();
      if (response.statusCode == HttpStatus.ok ||
          response.statusCode == HttpStatus.partialContent) {
        return response.contentLength;
      }
    } catch (_) {
      // 不支持 HEAD 时由 GET 响应给出长度。
    }
    return 0;
  }

  static Future<void> _downloadAndInstall(_InstallerInfo info) async {
    // total 为 0 时进度条暂不显示，避免占位值造成进度瞬间满格后回落。
    progress.value = const AppUpdateProgress(running: true);
    final dir = await Directory.systemTemp.createTemp('FGSteamUpdate');
    final dest = File(
      '${dir.path}${Platform.pathSeparator}FGSteam-Setup-${info.version}.exe',
    );
    final client = HttpClient()
      ..userAgent = 'FGSteam/${AppVersion.code}'
      ..connectionTimeout = _timeout;
    var total = 0;
    try {
      total = await _probeTotal(client, info.url);
      final request = await client.getUrl(Uri.parse(info.url));
      final response = await request.close().timeout(_timeout);
      if (response.statusCode != HttpStatus.ok &&
          response.statusCode != HttpStatus.partialContent) {
        throw HttpException('installer download failed: ${response.statusCode}');
      }
      // GET 的长度优先：HEAD 与 GET 可能发生重定向差异。
      if (response.contentLength > 0) total = response.contentLength;
      var received = 0;
      final sink = dest.openWrite();
      await for (final chunk in response) {
        received += chunk.length;
        sink.add(chunk);
        if (total > 0) {
          progress.value = AppUpdateProgress(
            running: true,
            received: received,
            total: total,
          );
        }
      }
      await sink.close();
    } finally {
      client.close(force: true);
    }

    progress.value = AppUpdateProgress(
      running: true,
      received: total > 0 ? total : 1,
      total: total > 0 ? total : 1,
    );
    // 安装包以 /S 静默安装，脚本内部会关闭旧进程并在完成后重新打开 App。
    await Process.start(dest.path, const <String>['/S'], mode: ProcessStartMode.detached);
    exit(0);
  }
}
