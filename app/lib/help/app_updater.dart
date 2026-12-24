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

  /// 持久化更新目录：意外关闭 App 后分卷进度保留，重启按 Range 续下。
  static Directory? get _updateRoot {
    final appData = Platform.environment['APPDATA'];
    if (appData == null || appData.isEmpty) return null;
    final dir = Directory('$appData\\FGSteam\\updates');
    if (!dir.existsSync()) dir.createSync(recursive: true);
    return dir;
  }

  /// 单卷断点续下：已落盘字节作为 HTTP Range 起点；206 追加，200 从头覆盖。
  /// [onProgress] 回调当前卷已落盘总字节，供上层汇总真实进度。
  static Future<bool> _downloadPart(
    HttpClient client,
    String url,
    File part,
    void Function(int current) onProgress,
  ) async {
    var start = 0;
    if (part.existsSync()) {
      try {
        start = part.lengthSync();
      } catch (_) {}
    }
    try {
      final request = await client.getUrl(Uri.parse(url));
      if (start > 0) request.headers.set('Range', 'bytes=$start-');
      final response = await request.close().timeout(_timeout);
      final append =
          start > 0 && response.statusCode == HttpStatus.partialContent;
      if (response.statusCode != HttpStatus.ok &&
          response.statusCode != HttpStatus.partialContent) {
        await response.drain<void>();
        return false;
      }
      final sink = part.openWrite(
        mode: append ? FileMode.append : FileMode.write,
      );
      var flushed = 0;
      try {
        await for (final chunk in response) {
          sink.add(chunk);
          flushed += chunk.length;
          // 定期 flush，保证意外退出时已接收数据落盘，可精确续下。
          if (flushed >= 1024 * 1024) {
            await sink.flush();
            flushed = 0;
            onProgress(part.lengthSync());
          }
        }
        await sink.flush();
        onProgress(part.lengthSync());
      } finally {
        await sink.close();
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  /// 按方案里的 URL 顺序断点续下并拼接到 [dest]。每个分卷独立落在 [planDir]
  /// 的 `0.part` / `1.part`，已下字节通过 Range 续传；任一 URL 失败即放弃
  /// 该方案并保留断点，由调用方尝试下一方案。
  static Future<bool> _downloadPlan(
    HttpClient client,
    List<String> urls,
    Directory planDir,
    File dest,
  ) async {
    final totals = <int>[for (final _ in urls) 0];
    for (var i = 0; i < urls.length; i++) {
      totals[i] = await _probeTotal(client, urls[i]);
    }
    final parts = <File>[
      for (var i = 0; i < urls.length; i++)
        File('${planDir.path}${Platform.pathSeparator}$i.part'),
    ];
    final current = List<int>.filled(parts.length, 0);
    for (var i = 0; i < parts.length; i++) {
      if (parts[i].existsSync()) {
        try {
          current[i] = parts[i].lengthSync();
        } catch (_) {}
      }
    }
    void publish() {
      final total = totals.fold<int>(0, (a, b) => a + b);
      final received = current.fold<int>(0, (a, b) => a + b);
      progress.value = AppUpdateProgress(
        running: true,
        received: received,
        total: total > 0 ? total : received,
      );
    }

    publish();
    for (var i = 0; i < urls.length; i++) {
      // 线上分卷更新后长度可能变小：丢弃过长的旧断点重新下载。
      if (totals[i] > 0 && current[i] > totals[i]) {
        try {
          await parts[i].delete();
        } catch (_) {}
        current[i] = 0;
      }
      if (totals[i] > 0 && current[i] >= totals[i]) continue;
      final ok = await _downloadPart(client, urls[i], parts[i], (now) {
        current[i] = now;
        publish();
      });
      if (!ok) return false;
      if (totals[i] <= 0 && current[i] > 0) totals[i] = current[i];
    }
    publish();

    final tmp = File('${dest.path}.tmp');
    try {
      final sink = tmp.openWrite();
      try {
        for (final part in parts) {
          await for (final chunk in part.openRead()) {
            sink.add(chunk);
          }
        }
      } finally {
        await sink.close();
      }
      if (await dest.exists()) await dest.delete();
      await tmp.rename(dest.path);
      return true;
    } catch (_) {
      return false;
    } finally {
      try {
        if (await tmp.exists()) await tmp.delete();
      } catch (_) {}
    }
  }

  static Future<void> _downloadAndInstall(_InstallerInfo info) async {
    // 一进入下载阶段就置 running，进度条立即显示（total 未知时画扫描条）。
    progress.value = const AppUpdateProgress(running: true);
    final workDir =
        _updateRoot ?? await Directory.systemTemp.createTemp('FGSteamUpdate');
    final dest = File(
      '${workDir.path}${Platform.pathSeparator}FGSteam-Setup-${info.version}.exe',
    );
    final plans = _sourcePlans(info);
    final client = HttpClient()
      ..userAgent = 'FGSteam/${AppVersion.code}'
      ..connectionTimeout = _timeout;
    var downloaded = false;
    try {
      for (var p = 0; p < plans.length; p++) {
        // 换方案时重置进度，避免上一方案的字节数污染新方案显示。
        progress.value = const AppUpdateProgress(running: true);
        final planDir = Directory(
          '${workDir.path}${Platform.pathSeparator}${info.version}_$p',
        );
        if (!planDir.existsSync()) planDir.createSync(recursive: true);
        if (await _downloadPlan(client, plans[p], planDir, dest)) {
          downloaded = true;
          // 成功后清掉其他方案的断点目录，避免旧分卷残留。
          for (var q = 0; q < plans.length; q++) {
            if (q == p) continue;
            final other = Directory(
              '${workDir.path}${Platform.pathSeparator}${info.version}_$q',
            );
            try {
              if (other.existsSync()) await other.delete(recursive: true);
            } catch (_) {}
          }
          break;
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
