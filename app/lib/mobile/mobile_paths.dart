import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// 跨平台本地数据/缓存根目录。
///
/// Windows 沿用 `%APPDATA%\FGSteam`；Android 使用应用专属外部目录
/// `/sdcard/Android/data/<包名>/files/FGSteam`（无需存储权限，可在
/// Android/data 下直接查看与清理），iOS 使用应用支持目录 `FGSteam`。
/// 与 Win 一样跨启动持久化登录令牌、设置、清单与全部媒体缓存。
abstract final class MobilePaths {
  static String? _mobileAppData;

  static bool get isMobile => Platform.isAndroid || Platform.isIOS;

  /// 首帧前调用：解析移动端应用目录，必须先于 LocalSettings/AuthStore 读取。
  static Future<void> init() async {
    if (!isMobile) return;
    try {
      Directory? root;
      if (Platform.isAndroid) {
        root = await getExternalStorageDirectory();
        if (root != null) {
          try {
            await _migrateLegacy(root);
          } catch (_) {
            // 迁移失败不阻断启动，缓存同步器会按需补齐。
          }
        }
      }
      root ??= await getApplicationSupportDirectory();
      _mobileAppData = root.path;
    } catch (_) {
      _mobileAppData = null;
    }
  }

  /// 将旧内部私有目录 `<support>/FGSteam` 一次性复制到 Android/data 专属目录，
  /// 保留登录、设置、清单与已下载缓存；旧目录不删除，避免数据风险。
  static Future<void> _migrateLegacy(Directory extRoot) async {
    final legacy = await getApplicationSupportDirectory();
    final src = Directory('${legacy.path}/FGSteam');
    final dst = Directory('${extRoot.path}/FGSteam');
    if (!src.existsSync()) return;
    if (dst.existsSync() &&
        File('${dst.path}/cache-manifest.json').existsSync()) {
      return;
    }
    await _copyMissing(src, dst);
  }

  static Future<void> _copyMissing(Directory src, Directory dst) async {
    if (!dst.existsSync()) await dst.create(recursive: true);
    await for (final entity in src.list()) {
      final name = entity.path.split('/').last;
      if (entity is Directory) {
        await _copyMissing(entity, Directory('${dst.path}/$name'));
      } else if (entity is File) {
        final target = File('${dst.path}/$name');
        if (!target.existsSync() || target.lengthSync() != entity.lengthSync()) {
          await entity.copy(target.path);
        }
      }
    }
  }

  /// 与 Windows `%APPDATA%` 等价的父目录。
  static String? get appData => isMobile
      ? (_mobileAppData ?? Directory.systemTemp.path)
      : Platform.environment['APPDATA'];

  /// 与 Windows `%APPDATA%\FGSteam` 等价的缓存根目录。
  static String? get directory {
    final base = appData;
    return base == null ? null : join(base, 'FGSteam');
  }

  /// 当前平台路径分隔符。
  static String get sep => isMobile ? '/' : '\\';

  /// 按平台分隔符拼接相对路径（兼容清单中的 `/` 与 Windows 的 `\`）。
  static String join(String base, String relative) =>
      '$base$sep${relative.replaceAll('\\', '/').replaceAll('/', sep)}';

  static File? file(String name) {
    final dir = directory;
    if (dir == null) return null;
    return File(join(dir, name));
  }
}
