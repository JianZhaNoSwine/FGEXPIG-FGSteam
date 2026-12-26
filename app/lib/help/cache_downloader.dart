import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../account/auth_store.dart';
import '../activities/activity_asset_store.dart';
import '../local_settings.dart';
import '../activities/activity_cache.dart';
import '../activities/activity_catalog.dart';
import '../activities/news_bundle_store.dart';
import 'app_version.dart';
import '../shell/wallpaper_video.dart';

/// 下载进度。顶栏只用它画一条极简进度条。
class CacheProgress {
  const CacheProgress({
    this.running = false,
    this.done = 0,
    this.total = 0,
    this.bytesDone = 0,
    this.bytesTotal = 0,
  });

  final bool running;
  final int done;
  final int total;
  final int bytesDone;
  final int bytesTotal;

  /// 以已完成文件数为主进度：文件完成是离散、均匀递增的事件，
  /// 用户能稳定看到进度条推进。字节进度仅作为文件尚未完成时的即时反馈，
  /// 并压低权重，避免前几个大文件下载时进度条停在零点附近看起来像没动。
  double get value {
    final byFiles = total > 0 ? done / total : 0.0;
    // 字节部分用 0.35 权重封顶：只在文件数落后时补一点即时反馈。
    final byBytes = bytesTotal > 0 ? (bytesDone / bytesTotal) * 0.35 : 0.0;
    final v = byFiles > byBytes ? byFiles : byBytes;
    return v.clamp(0.0, 1.0);
  }
}

class CachedFile {
  const CachedFile({
    required this.path,
    required this.url,
    required this.sha256,
    required this.size,
  });

  final String path;
  final String url;
  final String sha256;
  final int size;

  factory CachedFile.fromJson(Map<String, dynamic> json) => CachedFile(
    path: '${json['path'] ?? ''}',
    url: '${json['url'] ?? ''}',
    sha256: '${json['sha256'] ?? ''}',
    size: json['size'] is int ? json['size'] as int : 0,
  );
}

class PluginRelease {
  const PluginRelease({
    required this.id,
    required this.name,
    required this.author,
    required this.version,
    required this.updated,
    required this.download,
    required this.preview,
    required this.sha256,
  });

  final String id;
  final String name;
  final String author;
  final String version;
  final String updated;
  final String download;
  final String preview;
  final String sha256;

  factory PluginRelease.fromJson(Map<String, dynamic> json) => PluginRelease(
    id: '${json['id'] ?? ''}',
    name: '${json['name'] ?? ''}',
    author: '${json['author'] ?? ''}',
    version: '${json['version'] ?? ''}',
    updated: '${json['updated'] ?? ''}',
    download: '${json['download'] ?? ''}',
    preview: '${json['preview'] ?? ''}',
    sha256: '${json['sha256'] ?? ''}',
  );

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'name': name,
    'author': author,
    'version': version,
    'updated': updated,
    'download': download,
    'preview': preview,
    'sha256': sha256,
  };
}

class _CacheState {
  _CacheState({Map<String, String>? files, List<PluginRelease>? plugins})
    : files = files ?? <String, String>{},
      plugins = plugins ?? <PluginRelease>[];

  final Map<String, String> files;
  final List<PluginRelease> plugins;
}

class _RemoteManifest {
  _RemoteManifest(this.files, this.plugins);

  final List<CachedFile> files;
  final List<PluginRelease> plugins;
}

class _DigestSink implements Sink<Digest> {
  Digest? value;

  @override
  void add(Digest data) => value = data;

  @override
  void close() {}
}

/// 启动即静默同步官网媒体资源。清单逐文件带 sha256，只下载新增或变化的
/// 文件；缓存命中后所有媒体读取优先本地，未下完的部分由 ActivityCache /
/// ActivityMusic 临时回退云端。
///
/// 下载采用 [parallel] 路并发，并按资源类型优先级排队；进度按已接收字节
/// 实时聚合，因此顶栏进度条在下载大文件期间也会持续推进。
abstract final class CacheDownloader {
  static const String baseUrl = ActivityCatalog.baseUrl;
  static const String manifestUrl = '$baseUrl/cache-manifest.json';

  /// 并发下载路数。HTTP 是 I/O 密集任务，事件循环并发即可，无需逐请求 Isolate。
  static const int parallel = 12;

  /// 资源优先级：数字越小越先下载。
  /// resources（访客唯一目录） > profile > emoji > news（登录后额外下载）
  /// （ui / i18n 已随安装包分发；plugins 按需）
  static const Map<String, int> _folderPriority = <String, int>{
    'resources': 0,
    'profile': 1,
    'emoji': 2,
    'news': 3,
  };

  static final ValueNotifier<CacheProgress> progress =
      ValueNotifier<CacheProgress>(const CacheProgress());

  /// 插件目录发布后自增，供 PluginStore 刷新可安装列表。
  static final ValueNotifier<int> catalogRevision = ValueNotifier(0);

  static final HttpClient _http = HttpClient()
    ..userAgent = 'FGSteam/2.0'
    ..connectionTimeout = const Duration(seconds: 8)
    ..maxConnectionsPerHost = parallel + 2;

  static bool _running = false;

  /// App 更新下载/安装期间暂停资源同步。资源下载留到重启后的新一轮启动流程，
  /// 避免两条下载链路争抢带宽，也避免安装覆盖文件时资源仍在写入。
  static bool _suspendedByUpdate = false;

  /// 线性流程门控：阶段一（App 更新检查/安装）结束前为 false。
  /// 防止登录后的 [requestFullSync] 抢在 App 更新之前启动资源同步，破坏
  /// 「先 App 后资源」的顺序。由 UpdateFlow 在阶段一结束后调用 [openLinearGate]。
  static bool _linearGateOpen = false;

  /// 放行资源阶段（由 UpdateFlow 在 App 更新阶段结束后调用）。
  static void openLinearGate() {
    _linearGateOpen = true;
  }

  /// 由 AppUpdater 在确认新版后调用。
  static void suspendForAppUpdate() {
    _suspendedByUpdate = true;
  }

  /// 仅在更新失败或未真正开始时调用；成功路径会直接退出进程。
  static void resumeAfterAppUpdate() {
    _suspendedByUpdate = false;
  }

  /// 已经完成过一次完整（登录态）同步。缓存只增不减：登出后不再重下，
  /// 也不删除任何已缓存文件，访客只是不再下载不可见的资源。
  static bool _fullSynced = false;

  /// 访客阶段下载途中发生登录时置位，收尾后补跑一轮完整同步。
  static bool _fullRequested = false;

  static String get _statePath {
    final root = ActivityCache.root;
    return root == null ? '' : ActivityCache.path('cache-manifest.json');
  }

  /// 访客下载白名单：仅 `resources`（含平铺的 `.core` 核心资源与
  /// 各活动 icons / news.txt / awards 等）。`emoji` / `news` / `profile`
  /// 由登录后 [requestFullSync] 补下；`plugins` 始终按需下载。
  static bool _guestVisible(String path) {
    final parts = path.replaceAll('\\', '/').toLowerCase().split('/');
    return parts.isNotEmpty && parts.first == 'resources';
  }

  /// 登录态下调用：补下访客阶段跳过的资源。
  /// 已缓存文件不删除、不重下（sha256 命中即跳过），纯增量补齐。
  static void requestFullSync() {
    if (!_linearGateOpen || _suspendedByUpdate) {
      // App 更新阶段尚未放行：只记录需求，待 UpdateFlow 进入资源阶段后补跑。
      _fullRequested = true;
      return;
    }
    if (AuthStore.isGuest || _fullSynced) return;
    if (_running) {
      // 访客同步还在跑，等它收尾后自动续跑一轮完整同步。
      _fullRequested = true;
      return;
    }
    unawaited(sync());
  }

  static Future<void> sync() async {
    // 门控未开（App 更新阶段进行中）或已在跑，均不启动资源同步，保证线性。
    if (_running || !_linearGateOpen || _suspendedByUpdate) return;
    _running = true;
    // 每次同步前清理上次意外退出遗留的临时文件，确保缓存目录不出现 .tmp。
    await _cleanTempFiles();
    // 启动时身份可能尚未加载完（main 早于 AuthStore.load），按当时身份定范围；
    // 登录后由 requestFullSync 再跑一轮完整同步补齐。
    final full = !AuthStore.isGuest;
    try {
      final remote = await _fetchManifest();
      if (remote == null) return;
      if (full) _fullSynced = true;

      // 先发布插件目录，插件页无需等 400MB 资源下载完就能显示可安装项。
      final state = await _readState();
      await _writeState(
        _CacheState(files: state.files, plugins: remote.plugins),
      );
      catalogRevision.value++;

      final hashes = <String, String>{...state.files};
      // 每次 App 升级后在首次完整同步时检查清理一次：删除缓存目录中
      // 不在清单内的全部无效文件与空目录，避免历史目录残留。
      if (full && LocalSettings.cacheCleanedVersion != AppVersion.code) {
        final validPaths = <String>{
          for (final file in remote.files) file.path,
        };
        await _cleanInvalidFiles(validPaths);
        hashes.removeWhere((path, _) => !validPaths.contains(path));
        LocalSettings.setCacheCleanedVersion(AppVersion.code);
      }
      final pending = <CachedFile>[];
      for (final file in remote.files) {
        if (file.path.isEmpty || file.url.isEmpty) continue;
        // ui / i18n 已随安装包分发（直接包内读取），
        // 无论清单是否仍列出都不再从官网下载。
        if (_isBundled(file.path)) continue;
        // 访客只取白名单；非访客资源一律留到登录后补下，已缓存的不删除。
        if (!full && !_guestVisible(file.path)) continue;
        // 状态清单哈希命中通常意味着无需动作。但 news.txt / news/*.js
        // 这类文件用户/工具可能就地编辑（如改完 news.txt 未重生成清单），
        // 磁盘内容与状态清单不符时若直接跳过，就永远不会自愈。对这些文件
        // 强制纳入 pending，由 worker 的 _localMatches 做磁盘实测：一致则
        // 仅校验不下载，不符则重新下载，收尾时回写正确哈希。
        if (hashes[file.path] == file.sha256 && !_needsDiskVerify(file.path)) {
          continue;
        }
        pending.add(file);
      }

      if (pending.isEmpty) {
        await _writeState(_CacheState(files: hashes, plugins: remote.plugins));
        return;
      }

      final ordered = _prioritized(pending);
      final bytesTotal = ordered.fold<int>(0, (sum, f) => sum + _sizeOf(f));

      // 进度条只在真正发生网络下载时才亮出：纯本地指纹命中（无下载）全程
      // running=false，避免每次打开 App 顶部一闪而过的粉色进度条。
      progress.value = CacheProgress(
        running: false,
        done: 0,
        total: ordered.length,
        bytesDone: 0,
        bytesTotal: bytesTotal,
      );

      // 每个 worker 上报自己当前文件已接收的字节。进度发布走三条路径：
      // 字节回调节流发布、文件完成强制发布、Timer 兜底，避免密集同步校验
      // 占住事件循环时定时器迟迟不触发、进度条停在 0。
      final received = List<int>.filled(parallel, 0);
      var next = 0;
      var completed = 0;
      var lastPublish = DateTime.fromMillisecondsSinceEpoch(0);
      // 是否有文件真正走了网络下载。只有它为真才对外发布 running=true。
      var networkDownloadStarted = false;

      void publish({bool force = false}) {
        final now = DateTime.now();
        if (!force && now.difference(lastPublish).inMilliseconds < 60) return;
        lastPublish = now;
        var bytes = 0;
        for (final value in received) {
          bytes += value;
        }
        progress.value = CacheProgress(
          running: networkDownloadStarted,
          done: completed,
          total: ordered.length,
          bytesDone: bytes,
          bytesTotal: bytesTotal,
        );
      }

      void report(int workerId, int bytes) {
        received[workerId] = bytes;
        publish();
      }

      final timer = Timer.periodic(const Duration(milliseconds: 120), (_) {
        publish(force: true);
      });

      Future<void> worker(int id) async {
        // App 更新确认后立刻停止派发新文件；已开始的文件正常收尾，
        // 未完成部分留给重启后的新一轮同步。
        while (!_suspendedByUpdate) {
          final index = next++;
          if (index >= ordered.length) return;
          final file = ordered[index];
          received[id] = 0;
          try {
            // 本地已有同指纹文件时直接复用，不重复下载。
            // 校验过程也上报字节，进度条在本地命中阶段同样会推进。
            var saved = false;
            // 本地指纹命中只是校验，不上报下载字节、不点亮进度条。
            if (await _localMatches(file, (_) {})) {
              hashes[file.path] = file.sha256;
              saved = true;
            } else {
              // 走到这里才真的要联网下载，此刻起进度条才允许出现。
              if (!networkDownloadStarted) {
                networkDownloadStarted = true;
                publish(force: true);
              }
              if (await _download(file, (n) => report(id, n))) {
                hashes[file.path] = file.sha256;
                saved = true;
              }
            }
            // 视频壁纸与图片共用 wallpaper 目录；缓存新增/更新后立即通知
            // 正在显示的视频层重新解析，无需切换页面或重启。
            if (saved && _isWallpaperVideo(file.path)) {
              WallpaperVideoSource.invalidate();
            }
            // 活动配置/背景图落盘后立即使旧解码结果失效，切活动时直接读新缓存。
            if (saved) {
              final eventName = _eventNameFromPath(file.path);
              if (eventName.isNotEmpty) ActivityAssetStore.invalidate(eventName);
            }
            // news.txt 落盘后强制重读：NewsBundleStore 首次 load 后 _loaded 常驻，
            // 旧实现仅靠重启才生效，导致动态/评论永远停在旧内容。reload 会自增
            // revision，监听方（AppShell）据此刷新动态帖与发言榜。
            if (saved && _isNewsFile(file.path)) {
              unawaited(NewsBundleStore.reload());
            }
          } catch (_) {
            // 单文件失败不影响其余并发任务，下次启动会重试。
          }
          received[id] = _sizeOf(file);
          completed++;
          publish(force: true);
          if (_isImage(file.path)) ActivityCache.clearProviderCache();
        }
      }

      try {
        final workers = <Future<void>>[];
        for (var i = 0; i < parallel; i++) {
          workers.add(worker(i));
        }
        await Future.wait(workers);
      } finally {
        timer.cancel();
      }

      // 收尾时按真实累计值刷新一次，避免定时器取消时停在 99%。
      // 本轮若全是本地命中，networkDownloadStarted 仍为 false，收尾也不显示。
      progress.value = CacheProgress(
        running: networkDownloadStarted,
        done: completed,
        total: ordered.length,
        bytesDone: bytesTotal,
        bytesTotal: bytesTotal,
      );
      await _writeState(_CacheState(files: hashes, plugins: remote.plugins));
    } catch (_) {
      // 静默同步：网络失败不影响离线使用。
    } finally {
      _running = false;
      progress.value = const CacheProgress();
      // 访客同步期间完成登录：紧接着补下完整资源。
      // 更新期间不续跑，重启后由正常启动流程处理。
      if (_fullRequested &&
          !_fullSynced &&
          !AuthStore.isGuest &&
          !_suspendedByUpdate) {
        _fullRequested = false;
        unawaited(sync());
      }
    }
  }

  /// 插件页读取官网发布的插件版本，用于按需安装与静默更新。
  static Future<List<PluginRelease>> pluginReleases() async =>
      (await _readState()).plugins;

  /// 清理缓存目录内所有残留的 `.fg-tmp-*` / `*.tmp` 临时文件（跳过 plugins）。
  /// 每次同步前执行，避免意外退出导致的临时文件堆积。
  static Future<void> _cleanTempFiles() async {
    final root = ActivityCache.root;
    if (root == null) return;
    final rootDir = Directory(root);
    if (!rootDir.existsSync()) return;
    Future<void> walk(Directory dir) async {
      List<FileSystemEntity> children;
      try {
        children = dir.listSync(followLinks: false);
      } catch (_) {
        return;
      }
      for (final entity in children) {
        final name = entity.path.split(Platform.pathSeparator).last;
        if (entity is Directory) {
          if (name == 'plugins') continue;
          await walk(entity);
        } else if (entity is File &&
            (name.contains('.fg-tmp-') || name.endsWith('.tmp'))) {
          try {
            await entity.delete();
          } catch (_) {}
        }
      }
    }
    await walk(rootDir);
  }

  /// 缓存根目录内必须保留的运行数据目录（设置/状态清单、按需插件、安装包续传）。
  static const Set<String> _keepDirs = <String>{'data', 'plugins', 'updates'};

  /// 缓存根目录内必须保留的运行文件：登录令牌、本地偏好、汇率与下载状态清单。
  /// 这些文件不在媒体清单中，升级清理绝不能删除，否则每次更新都会掉登录。
  static const Set<String> _keepRootFiles = <String>{
    'accounts.json',
    'settings.json',
    'currency.json',
    'cache-manifest.json',
  };

  /// 删除缓存目录内不在 [validPaths] 中的全部文件与随后变空的目录。
  /// 直接永久删除，不经过回收站；仅由升级后的首次完整同步触发一次。
  static Future<void> _cleanInvalidFiles(Set<String> validPaths) async {
    final root = ActivityCache.root;
    if (root == null) return;
    final rootDir = Directory(root);
    if (!rootDir.existsSync()) return;
    final valid = <String>{
      for (final path in validPaths) path.replaceAll('\\', '/'),
    };
    Future<void> walk(Directory dir) async {
      List<FileSystemEntity> children;
      try {
        children = dir.listSync(followLinks: false);
      } catch (_) {
        return;
      }
      for (final entity in children) {
        final name = entity.path.split(Platform.pathSeparator).last;
        if (entity is Directory) {
          if (_keepDirs.contains(name)) continue;
          await walk(entity);
          try {
            if (await entity.list().isEmpty) await entity.delete();
          } catch (_) {}
        } else if (entity is File) {
          final relative = entity.path
              .substring(rootDir.path.length)
              .replaceAll('\\', '/')
              .replaceFirst(RegExp(r'^/'), '');
          if (!valid.contains(relative) && !_keepRootFiles.contains(relative)) {
            try {
              await entity.delete();
            } catch (_) {}
          }
        }
      }
    }
    await walk(rootDir);
  }

  /// 随安装包分发的目录，不参与网络同步。
  static bool _isBundled(String path) {
    final lower = path.replaceAll('\\', '/').toLowerCase();
    return lower.startsWith('ui/') || lower.startsWith('i18n/');
  }

  static int _priority(String path) {
    final folder = path.toLowerCase().split(RegExp(r'[\\/]')).first;
    return _folderPriority[folder] ?? 5;
  }

  /// 稳定排序：同优先级保持清单原顺序。
  static List<CachedFile> _prioritized(List<CachedFile> files) {
    final indexed = <MapEntry<int, CachedFile>>[];
    for (var i = 0; i < files.length; i++) {
      indexed.add(MapEntry(i, files[i]));
    }
    indexed.sort((a, b) {
      final p = _priority(a.value.path).compareTo(_priority(b.value.path));
      return p != 0 ? p : a.key.compareTo(b.key);
    });
    return <CachedFile>[for (final entry in indexed) entry.value];
  }

  static int _sizeOf(CachedFile file) => file.size > 0 ? file.size : 1;

  /// 核心资源目录下的 mp4 与图片走同一条缓存链路。
  static bool _isWallpaperVideo(String path) {
    final lower = path.replaceAll('\\', '/').toLowerCase();
    return lower.startsWith('resources/.core/') && lower.endsWith('.mp4');
  }

  /// `resources/<活动名>/news.txt` 判定：与访客白名单口径一致。
  static bool _isNewsFile(String path) {
    final parts = path.replaceAll('\\', '/').split('/');
    return parts.length == 3 &&
        parts.first.toLowerCase() == 'resources' &&
        parts.last == 'news.txt';
  }

  /// 可能被就地编辑、需要每次启动实测磁盘内容的文件：各活动 news.txt 与
  /// news 根目录的活动配置 js。其余媒体文件一旦缓存几乎不变，无需重复校验。
  static bool _needsDiskVerify(String path) {
    final lower = path.replaceAll('\\', '/').toLowerCase();
    if (_isNewsFile(path)) return true;
    final parts = lower.split('/');
    return parts.length == 2 &&
        parts.first == 'news' &&
        parts.last.endsWith('.js');
  }

  /// `news/<活动名>.js|webp` → 活动名；广告子目录与其他路径返回空串。
  static String _eventNameFromPath(String path) {
    final parts = path.replaceAll('\\', '/').split('/');
    if (parts.length != 2 || parts.first.toLowerCase() != 'news') return '';
    final file = parts.last;
    final dot = file.lastIndexOf('.');
    final name = dot > 0 ? file.substring(0, dot) : file;
    return Uri.decodeComponent(name);
  }

  static bool _isImage(String path) {
    final lower = path.toLowerCase();
    return lower.endsWith('.webp') ||
        lower.endsWith('.png') ||
        lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.gif') ||
        lower.endsWith('.bmp');
  }

  static File _localFile(String relative) => ActivityCache.file(relative);

  /// 流式 sha256：逐块读取并上报字节，大文件不会整块占内存，
  /// 校验阶段也能实时推进进度条。
  static Future<String> _digest(
    File file, {
    void Function(int bytes)? onProgress,
  }) async {
    final sink = _DigestSink();
    final input = sha256.startChunkedConversion(sink);
    final stream = file.openRead();
    var consumed = 0;
    await for (final chunk in stream) {
      input.add(chunk);
      consumed += chunk.length;
      onProgress?.call(consumed);
    }
    input.close();
    return sink.value?.toString() ?? '';
  }

  static Future<bool> _localMatches(
    CachedFile file,
    void Function(int bytes) onProgress,
  ) async {
    try {
      final target = _localFile(file.path);
      if (!await target.exists()) return false;
      if (file.size > 0) {
        final stat = await target.stat();
        if (stat.size != file.size) return false;
      }
      if (file.sha256.isEmpty) return true;
      return await _digest(target, onProgress: onProgress) == file.sha256;
    } catch (_) {
      return false;
    }
  }

  static Future<_RemoteManifest?> _fetchManifest() async {
    try {
      // 清单推送后下一次启动就要看到新版本，禁止命中 CDN/代理旧副本。
      final request = await _http.getUrl(Uri.parse(manifestUrl))
        ..headers.set('Cache-Control', 'no-store')
        ..headers.set('Pragma', 'no-cache');
      final response = await request.close().timeout(
        const Duration(seconds: 20),
      );
      if (response.statusCode != HttpStatus.ok) {
        await response.drain<void>();
        return null;
      }
      final decoded = jsonDecode(await utf8.decoder.bind(response).join());
      if (decoded is! Map<String, dynamic>) return null;
      final files = <CachedFile>[];
      final rawFiles = decoded['files'];
      if (rawFiles is List) {
        for (final row in rawFiles) {
          if (row is! Map<String, dynamic>) continue;
          final file = CachedFile.fromJson(row);
          if (file.path.isNotEmpty && file.url.isNotEmpty) files.add(file);
        }
      }
      final plugins = <PluginRelease>[];
      final rawPlugins = decoded['plugins'];
      if (rawPlugins is List) {
        for (final row in rawPlugins) {
          if (row is! Map<String, dynamic>) continue;
          final plugin = PluginRelease.fromJson(row);
          if (plugin.id.isNotEmpty) plugins.add(plugin);
        }
      }
      return _RemoteManifest(files, plugins);
    } catch (_) {
      return null;
    }
  }

  static Future<_CacheState> _readState() async {
    final path = _statePath;
    if (path.isEmpty) return _CacheState();
    try {
      final file = File(path);
      if (!await file.exists()) return _CacheState();
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map<String, dynamic>) return _CacheState();
      final files = <String, String>{};
      final rawFiles = decoded['files'];
      if (rawFiles is List) {
        for (final row in rawFiles) {
          if (row is! Map<String, dynamic>) continue;
          final key = '${row['path'] ?? ''}';
          final hash = '${row['sha256'] ?? ''}';
          if (key.isNotEmpty && hash.isNotEmpty) files[key] = hash;
        }
      }
      final plugins = <PluginRelease>[];
      final rawPlugins = decoded['plugins'];
      if (rawPlugins is List) {
        for (final row in rawPlugins) {
          if (row is! Map<String, dynamic>) continue;
          final plugin = PluginRelease.fromJson(row);
          if (plugin.id.isNotEmpty) plugins.add(plugin);
        }
      }
      return _CacheState(files: files, plugins: plugins);
    } catch (_) {
      return _CacheState();
    }
  }

  static Future<void> _writeState(_CacheState state) async {
    final path = _statePath;
    if (path.isEmpty) return;
    File? temp;
    try {
      final file = File(path);
      await file.parent.create(recursive: true);
      final payload = <String, dynamic>{
        'files': [
          for (final entry in state.files.entries)
            <String, dynamic>{'path': entry.key, 'sha256': entry.value},
        ],
        'plugins': [for (final plugin in state.plugins) plugin.toJson()],
      };
      temp = File(
        '$path.fg-tmp-${DateTime.now().microsecondsSinceEpoch}',
      );
      await temp.writeAsString(jsonEncode(payload), flush: true);
      if (await file.exists()) await file.delete();
      await temp.rename(path);
    } catch (_) {
    } finally {
      // 任何失败路径都不残留 .fg-tmp 临时文件。
      try {
        if (temp != null && await temp.exists()) await temp.delete();
      } catch (_) {}
    }
  }

  static Future<bool> _download(
    CachedFile file,
    void Function(int bytes) onProgress,
  ) async {
    final target = _localFile(file.path);
    final temp = File(
      '${target.path}.fg-tmp-${DateTime.now().microsecondsSinceEpoch}-${file.path.hashCode}',
    );
    try {
      await target.parent.create(recursive: true);
      final request = await _http.getUrl(Uri.parse('$baseUrl${file.url}'));
      final response = await request.close().timeout(
        const Duration(seconds: 60),
      );
      if (response.statusCode != HttpStatus.ok) {
        await response.drain<void>();
        return false;
      }
      final sink = temp.openWrite();
      var consumed = 0;
      try {
        await for (final chunk in response) {
          sink.add(chunk);
          consumed += chunk.length;
          onProgress(consumed);
        }
      } finally {
        await sink.close();
      }
      final digest = await _digest(temp);
      if (file.sha256.isNotEmpty && digest != file.sha256) return false;
      if (await target.exists()) await target.delete();
      await temp.rename(target.path);
      return true;
    } catch (_) {
      return false;
    } finally {
      try {
        if (await temp.exists()) await temp.delete();
      } catch (_) {}
    }
  }
}
