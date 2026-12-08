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
  const _InstallerInfo({
    required this.version,
    required this.url,
    required this.bases,
  });

  final String version;
  final String url;
  final List<String> bases;
}

/// 启动阶段的静默 App 更新器。
///
/// 数据来源为 Supabase `016_core_installers`，version 为内部版号。下载源按
/// 优先级尝试：Supabase Storage 公共桶 `installers/latest.exe`（国内可达，
/// 主源），失败后回退到表里 download_url（GitHub Release，备用源）。
/// 发现新版后自动下载、静默安装并重启，全程不弹窗、不等待用户操作。
/// 失败时静默跳过，不影响后续资源同步。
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
          return _InstallerInfo(version: version, url: url, bases: bases);
        }
      } catch (_) {
        // 换下一个 base 重试。
      } finally {
        client.close(force: true);
      }
    }
    return null;
  }

  /// 一个下载方案：按顺序拼接 [urls] 得到完整安装包。
  /// Supabase 免费桶单文件上限 50MB，安装包被拆成 part1/part2 两个对象；
  /// GitHub Release 无此限制，用单文件整包作为备用。
  static List<List<String>> _sourcePlans(_InstallerInfo info) {
    final plans = <List<String>>[];
    final seen = <String>{};
    for (final base in info.bases) {
      final prefix = '$base/storage/v1/object/public/installers/';
      final parts = <String>['${prefix}latest.part1', '${prefix}latest.part2'];
      if (parts.every((u) => seen.add(u))) plans.add(parts);
    }
    if (info.url.isNotEmpty) plans.add(<String>[info.url]);
    return plans;
  }

  /// 先探测 Content-Length，让进度条从第一字节起就按真实总大小显示。
  /// 探测失败时退回下载响应的 Content-Length；两者都拿不到则为 0，
  /// 由进度条改用不确定扫描条，不影响下载本身。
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

  /// 按方案里的 URL 顺序下载并拼接到 [dest]。先累加各分卷的 Content-Length
  /// 得到总大小，使进度条从第一字节起就按真实比例显示；任一 URL 失败即
  /// 放弃该方案，由调用方尝试下一方案。
  static Future<bool> _downloadPlan(
    HttpClient client,
    List<String> urls,
    File dest,
  ) async {
    final totals = <int>[for (final _ in urls) 0];
    for (var i = 0; i < urls.length; i++) {
      totals[i] = await _probeTotal(client, urls[i]);
    }
    var grandTotal = totals.reduce((a, b) => a + b);
    var receivedAll = 0;
    IOSink? sink;
    var completed = false;
    try {
      sink = dest.openWrite();
      for (var i = 0; i < urls.length; i++) {
        HttpClientResponse? response;
        var streamConsumed = false;
        try {
          final request = await client.getUrl(Uri.parse(urls[i]));
          response = await request.close().timeout(_timeout);
          if (response.statusCode != HttpStatus.ok &&
              response.statusCode != HttpStatus.partialContent) {
            return false;
          }
          // GET 的长度优先：HEAD 与 GET 可能发生重定向差异。
          final getLength = response.contentLength;
          if (getLength > 0 && totals[i] <= 0) {
            totals[i] = getLength;
            grandTotal = totals.reduce((a, b) => a + b);
          }
          await for (final chunk in response) {
            receivedAll += chunk.length;
            sink.add(chunk);
            if (grandTotal > 0) {
              progress.value = AppUpdateProgress(
                running: true,
                received: receivedAll,
                total: grandTotal,
              );
            }
          }
          // await for 已完整消费单订阅流；重复 drain 会抛 StateError。
          streamConsumed = true;
        } catch (_) {
          return false;
        } finally {
          // 仅在流未消费完（中途失败）时排空，释放底层连接。
          if (!streamConsumed && response != null) {
            try {
              await response.drain<void>();
            } catch (_) {}
          }
        }
      }
      await sink.close();
      sink = null;
      completed = true;
      return true;
    } catch (_) {
      return false;
    } finally {
      // 失败路径也要关闭 sink，避免文件句柄占用导致换源后无法重建目标文件。
      if (!completed) {
        try {
          await sink?.close();
        } catch (_) {}
      }
    }
  }

  static Future<void> _downloadAndInstall(_InstallerInfo info) async {
    // 一进入下载阶段就置 running，进度条立即显示（total 未知时画扫描条）。
    progress.value = const AppUpdateProgress(running: true);
    final dir = await Directory.systemTemp.createTemp('FGSteamUpdate');
    final dest = File(
      '${dir.path}${Platform.pathSeparator}FGSteam-Setup-${info.version}.exe',
    );
    final client = HttpClient()
      ..userAgent = 'FGSteam/${AppVersion.code}'
      ..connectionTimeout = _timeout;
    var downloaded = false;
    try {
      for (final plan in _sourcePlans(info)) {
        // 换方案时重置进度，避免上一方案的字节数污染新方案显示。
        progress.value = const AppUpdateProgress(running: true);
        if (await _downloadPlan(client, plan, dest)) {
          downloaded = true;
          break;
        }
        if (dest.existsSync()) {
          try {
            await dest.delete();
          } catch (_) {}
        }
      }
    } finally {
      client.close(force: true);
    }
    if (!downloaded) {
      throw HttpException('no available installer source');
    }

    progress.value = AppUpdateProgress(
      running: true,
      received: 1,
      total: 1,
    );
    // 安装包以 /S 静默安装，脚本内部会关闭旧进程并在完成后重新打开 App。
    await Process.start(
      dest.path,
      const <String>['/S'],
      mode: ProcessStartMode.detached,
    );
    exit(0);
  }
}
