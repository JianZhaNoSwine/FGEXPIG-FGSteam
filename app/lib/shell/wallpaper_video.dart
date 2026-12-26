import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:video_player/video_player.dart';

import '../activities/activity_cache.dart';

/// 动态壁纸的视频源解析。
///
/// 视频与图片走同一条缓存链路：由 CacheDownloader 按官网
/// `cache-manifest.json` 下载到 `%APPDATA%\FGSteam\resources\.core\<id>.mp4`。
/// 安装包内不携带任何视频素材；缓存未就绪时保持静态壁纸。
abstract final class WallpaperVideoSource {
  static final Map<String, Future<String?>> _resolved =
      <String, Future<String?>>{};

  /// 缓存目录内容变化后自增，正在显示的视频层据此重新解析。
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  static Future<String?> resolve(String id) =>
      _resolved.putIfAbsent(id, () => _resolve(id));

  /// 缓存里的视频新增或更新后调用，清除解析结果并通知当前视频层重开。
  static void invalidate() {
    _resolved.clear();
    revision.value++;
  }

  static Future<String?> _resolve(String id) async {
    if (id.isEmpty) return null;
    final root = ActivityCache.root;
    if (root == null) return null;
    try {
      final cached = ActivityCache.file('resources/.core/$id.mp4');
      if (cached.existsSync() && cached.lengthSync() > 0) return cached.path;
    } catch (_) {}
    return null;
  }
}

/// 视频壁纸层。静音、无限循环；底层静态壁纸始终保留，
/// 因此解码、循环回绕或临时丢帧时显示的是同一张静态图，而不是黑屏或加载动画。
class WallpaperVideoLayer extends StatefulWidget {
  const WallpaperVideoLayer({super.key, required this.id});

  final String id;

  @override
  State<WallpaperVideoLayer> createState() => _WallpaperVideoLayerState();
}

class _WallpaperVideoLayerState extends State<WallpaperVideoLayer> {
  VideoPlayerController? _controller;
  bool _ready = false;
  bool _visible = false;

  @override
  void initState() {
    super.initState();
    WallpaperVideoSource.revision.addListener(_onCacheChanged);
    _open(widget.id);
  }

  void _onCacheChanged() => _open(widget.id);

  @override
  void didUpdateWidget(covariant WallpaperVideoLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.id != widget.id) _open(widget.id);
  }

  Future<void> _open(String id) async {
    final previous = _controller;
    if (mounted) setState(() => _visible = false);

    String? path;
    try {
      path = await WallpaperVideoSource.resolve(id);
    } catch (_) {
      path = null;
    }
    if (!mounted || widget.id != id) {
      await previous?.dispose();
      return;
    }
    if (path == null) {
      if (mounted) setState(() => _ready = false);
      await previous?.dispose();
      return;
    }

    final controller = VideoPlayerController.file(File(path));
    try {
      await controller.initialize();
      await controller.setLooping(true);
      await controller.setVolume(0);
      await controller.play();
    } catch (_) {
      await controller.dispose();
      await previous?.dispose();
      return;
    }
    if (!mounted || widget.id != id) {
      await controller.dispose();
      await previous?.dispose();
      return;
    }
    await previous?.dispose();
    if (!mounted || widget.id != id) {
      await controller.dispose();
      return;
    }
    setState(() {
      _controller = controller;
      _ready = true;
    });
    // 首帧已解码后再淡入，避免把未绘制的视频帧暴露给用户。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || widget.id != id) return;
      setState(() => _visible = true);
    });
  }

  @override
  void dispose() {
    WallpaperVideoSource.revision.removeListener(_onCacheChanged);
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    if (!_ready || controller == null || !controller.value.isInitialized) {
      return const SizedBox.shrink();
    }
    final aspect = controller.value.aspectRatio;
    return AnimatedOpacity(
      opacity: _visible ? 1 : 0,
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeInOut,
      child: SizedBox.expand(
        child: FittedBox(
          fit: BoxFit.cover,
          clipBehavior: Clip.hardEdge,
          child: SizedBox(
            width: 1600 * aspect,
            height: 1600,
            child: VideoPlayer(controller),
          ),
        ),
      ),
    );
  }
}
