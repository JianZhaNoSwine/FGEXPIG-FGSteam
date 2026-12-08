import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show ValueListenable;

import '../theme/fg_ui.dart';

import '../activities/activity_cache.dart';
import '../activities/activity_catalog.dart';
import '../local_settings.dart';
import '../theme/palette.dart';
import 'wallpaper_video.dart';

/// 壁纸擦写方向。命名直接描述视觉结果：
/// - revealFromLeft：壁纸从左侧出现，边界向右推进
/// - revealFromRight：壁纸从右侧出现，边界向左推进
/// - eraseToLeft：从右向左擦除，右侧先消失
/// - eraseToRight：从左向右擦除，左侧先消失
/// - revealFromBottom：壁纸从下方出现，边界向上推进（次要页 → 库存，从下往上擦写）
/// - eraseToBottom：从上向下擦除，上侧先消失（库存 → 次要页，从上往下擦除）
enum WallpaperWipeDirection {
  revealFromLeft,
  revealFromRight,
  eraseToLeft,
  eraseToRight,
  revealFromBottom,
  eraseToBottom,
}

/// 一次壁纸擦写指令。由页面切换逻辑发给 [WallpaperWipeSurface]。
class WallpaperWipeCommand {
  const WallpaperWipeCommand({required this.visible, required this.direction});

  final bool visible;
  final WallpaperWipeDirection direction;

  /// 初始状态不播放动画：可见时停在“擦入完成”，隐藏时停在“擦除完成”。
  static WallpaperWipeCommand initial(bool visible) => WallpaperWipeCommand(
    visible: visible,
    direction: visible
        ? WallpaperWipeDirection.revealFromLeft
        : WallpaperWipeDirection.eraseToRight,
  );
}

/// 库存壁纸的擦写外壳。
///
/// 视觉参考是开屏图层被擦走的效果：500ms、fastOutSlowIn、羽化渐变边界；
/// 不是主菜单幻灯片那种 1500ms 硬边竖线。为避免此前背景子树 saveLayer
/// 造成的整屏发灰，这里用 CustomPainter 直接绘制羽化黑幕，而不是 ShaderMask：
/// 壁纸始终完整绘制，黑幕从不透明到透明渐变，覆盖掉不需要显示的一侧。
class WallpaperWipeSurface extends StatelessWidget {
  const WallpaperWipeSurface({
    super.key,
    required this.command,
    required this.wallpaperId,
  });

  final ValueListenable<WallpaperWipeCommand> command;
  final ValueListenable<String> wallpaperId;

  /// 用 ValueListenableBuilder 把当前指令直接作为 widget 参数传给动画组件。
  /// 之前只靠内部 addListener 下发，进主页后首次切换存在监听器尚未生效、
  /// 指令丢失的情况，表现为壁纸停在原位并出现在其他页面。
  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<WallpaperWipeCommand>(
      valueListenable: command,
      builder: (context, current, _) =>
          _WallpaperWipeAnimator(command: current, wallpaperId: wallpaperId),
    );
  }
}

class _WallpaperWipeAnimator extends StatefulWidget {
  const _WallpaperWipeAnimator({
    required this.command,
    required this.wallpaperId,
  });

  final WallpaperWipeCommand command;
  final ValueListenable<String> wallpaperId;

  @override
  State<_WallpaperWipeAnimator> createState() => _WallpaperWipeAnimatorState();
}

class _WallpaperWipeAnimatorState extends State<_WallpaperWipeAnimator>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 500),
    value: 1,
  );
  late final Animation<double> _progress = CurvedAnimation(
    parent: _controller,
    curve: Curves.fastOutSlowIn,
  );

  @override
  void didUpdateWidget(covariant _WallpaperWipeAnimator oldWidget) {
    super.didUpdateWidget(oldWidget);
    final old = oldWidget.command;
    final now = widget.command;
    if (old.visible != now.visible || old.direction != now.direction) {
      _controller.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _progress,
      child: ValueListenableBuilder<String>(
        valueListenable: widget.wallpaperId,
        builder: (context, id, _) => ActivityBackdrop(id: id),
      ),
      builder: (context, child) => CustomPaint(
        foregroundPainter: _WallpaperWipePainter(
          direction: widget.command.direction,
          progress: _progress.value,
        ),
        child: child,
      ),
    );
  }
}

class _WallpaperWipePainter extends CustomPainter {
  const _WallpaperWipePainter({
    required this.direction,
    required this.progress,
  });

  final WallpaperWipeDirection direction;
  final double progress;

  /// 开屏擦除用 3 倍宽矩形的 0.35~0.65 段做渐变，换算到屏宽是 0.9 倍。
  static const double _featherRatio = 0.9;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    if (w <= 0 || h <= 0) return;

    final vertical =
        direction == WallpaperWipeDirection.revealFromBottom ||
        direction == WallpaperWipeDirection.eraseToBottom;
    final p = progress.clamp(0.0, 1.0);
    final revealing =
        direction == WallpaperWipeDirection.revealFromLeft ||
        direction == WallpaperWipeDirection.revealFromRight ||
        direction == WallpaperWipeDirection.revealFromBottom;
    final coverage = revealing ? 1 - p : p;

    final axisSize = vertical ? h : w;
    final crossSize = vertical ? w : h;
    final feather = axisSize * _featherRatio;

    // 黑幕在轴末端（水平=右）还是近端。垂直方向黑幕始终贴上侧（近端），
    // 于是从上往下擦除 = coverage 递增；从下往上擦写 = coverage 递减。
    final blackOnEnd =
        !vertical &&
        (direction == WallpaperWipeDirection.revealFromLeft ||
            direction == WallpaperWipeDirection.eraseToLeft);

    // coverage=0 时黑幕完全在屏外；coverage=1 时正好铺满屏幕。
    final boundary = blackOnEnd
        ? ui.lerpDouble(axisSize + feather / 2, -feather / 2, coverage)!
        : ui.lerpDouble(-feather / 2, axisSize + feather / 2, coverage)!;

    // 只重绘「幕布实体区 + 羽化过渡带」两块，而不是每帧给整屏铺 shader。
    // 渐变两端外的颜色是背景色/全透明的，直接画矩形等价但像素填充量小得多。
    final bandStart = boundary - feather / 2;
    final bandEnd = boundary + feather / 2;
    final band = vertical
        ? Rect.fromLTWH(0, bandStart, crossSize, feather)
        : Rect.fromLTWH(bandStart, 0, feather, crossSize);
    final solid = blackOnEnd
        ? (vertical
              ? Rect.fromLTWH(0, bandEnd, crossSize, h - bandEnd)
              : Rect.fromLTWH(bandEnd, 0, w - bandEnd, h))
        : (vertical
              ? Rect.fromLTWH(0, 0, crossSize, bandStart)
              : Rect.fromLTWH(0, 0, bandStart, h));
    if (solid.width > 0 && solid.height > 0) {
      canvas.drawRect(solid, Paint()..color = Palette.appBg);
    }
    if (band.width > 0 && band.height > 0) {
      final gradient = LinearGradient(
        begin: vertical ? Alignment.topCenter : Alignment.centerLeft,
        end: vertical ? Alignment.bottomCenter : Alignment.centerRight,
        colors: blackOnEnd
            ? [Colors.transparent, Palette.appBg]
            : [Palette.appBg, Colors.transparent],
      ).createShader(band);
      canvas.drawRect(band, Paint()..shader = gradient);
    }
  }

  @override
  bool shouldRepaint(covariant _WallpaperWipePainter oldDelegate) =>
      oldDelegate.direction != direction || oldDelegate.progress != progress;
}

class ActivityBackdrop extends StatefulWidget {
  const ActivityBackdrop({
    super.key,
    required this.id,
    this.filterQuality = FilterQuality.medium,
  });

  final String id;

  /// 采样档位。正常显示用 medium（带 mipmap，缩小后细节稳定）；
  /// 固定尺寸动画逐帧改变缩放时改用 low：mipmap 在每个缩放档位之间切换
  /// 会呈现为两层图像叠在一起的“残影”，双线性不会。
  final FilterQuality filterQuality;

  @override
  State<ActivityBackdrop> createState() => _ActivityBackdropState();
}

class _ActivityBackdropState extends State<ActivityBackdrop> {
  /// 壁纸源图为 3840x2160（16:9）。以下解码档位均为 16:9，与源图同比例，
  /// 交给 BoxFit.cover 后按窗口等比裁剪填充，不会拉伸变形。
  static const List<Size> _decodeTiers = [
    Size(1920, 1080), // 1080p
    Size(2560, 1440), // 2K
    Size(3840, 2160), // 4K
  ];

  /// 按主显示器物理分辨率选一次档位并缓存。屏幕分辨率在运行期恒定，
  /// 因此 provider 不随窗口 resize 变化——避免跨档位时反复解码大图导致
  /// 壁纸闪烁与窗口缩放卡顿。首次调用计算，后续直接返回缓存。
  Size? _cachedDecodeSize;

  Size _decodeSize() {
    final cached = _cachedDecodeSize;
    if (cached != null) return cached;

    // 主显示器物理尺寸（不含 DPI 换算，Display.size 已是物理像素）。
    Size screen;
    try {
      final displays = ui.PlatformDispatcher.instance.displays;
      screen = displays.isNotEmpty
          ? displays.first.size
          : const Size(1920, 1080);
    } catch (_) {
      screen = const Size(1920, 1080);
    }

    // 屏幕按比例取能覆盖它的最小 16:9 档位（cover 所需的等效宽度）。
    const sourceAspect = 16 / 9;
    final requiredWidth = screen.width > screen.height * sourceAspect
        ? screen.width
        : screen.height * sourceAspect;
    Size chosen = _decodeTiers.last;
    for (final tier in _decodeTiers) {
      if (requiredWidth <= tier.width) {
        chosen = tier;
        break;
      }
    }
    _cachedDecodeSize = chosen;
    return chosen;
  }

  /// 预缓存与实际显示共用同一 provider（含相同 ResizeImage 尺寸），
  /// 保证缓存键一致，切换壁纸时不会发生二次解码或闪烁。
  /// 稳定缓存每个 id 的 provider，避免 build 每帧都创建新的 ResizeImage。
  /// 实测窗口 resize / 动画期间 build 每帧触发，若每帧 new provider，会导致
  /// 4K 图在 imageCache 中反复驱逐与重新解码（重载式闪烁）。
  final Map<String, ImageProvider> _providerCache = {};

  ImageProvider _wallpaperProvider(String id) {
    final cached = _providerCache[id];
    if (cached != null) return cached;
    final size = _decodeSize();
    final provider = ResizeImage(
      ActivityCache.provider(ActivityCatalog.wallpaper(id)),
      width: size.width.toInt(),
      height: size.height.toInt(),
    );
    _providerCache[id] = provider;
    return provider;
  }

  late String _current = widget.id;
  String? _incoming;
  double _incomingOpacity = 0;
  int _token = 0;

  @override
  void didUpdateWidget(covariant ActivityBackdrop oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.id != widget.id) {
      _swap(widget.id);
    }
  }

  /// 预载完成后新图叠在原图上方淡入：底层始终不透明，切换过程不会发黑。
  Future<void> _swap(String id) async {
    if (id == _current && _incoming == null) return;
    final token = ++_token;
    try {
      await precacheImage(_wallpaperProvider(id), context);
    } catch (_) {
      // 网络不可用时保留当前壁纸。
    }
    if (!mounted || token != _token) return;
    setState(() {
      _incoming = id;
      _incomingOpacity = 0;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || token != _token) return;
      setState(() => _incomingOpacity = 1);
    });
  }

  Widget _layer(String id) {
    return SizedBox.expand(
      key: ValueKey(id),
      child: Image(
        image: _wallpaperProvider(id),
        fit: BoxFit.cover,
        filterQuality: widget.filterQuality,
        gaplessPlayback: true,
        errorBuilder: (context, error, stackTrace) =>
            const ColoredBox(color: Palette.appBg),
      ),
    );
  }

  /// 缓存整棵壁纸子树。上层（液态玻璃）每帧重建时会调用本 build，
  /// 若每次都 new Stack/Image，即使 provider 相同也会触发子树 didUpdateWidget
  /// 与 image stream 重新监听（重载式闪烁）。返回同一实例可让 Flutter
  /// 完全跳过子树更新。仅在 current/incoming/opacity 真正变化时失效。
  Widget? _cachedTree;
  String? _cachedTreeCurrent;
  String? _cachedTreeIncoming;
  double _cachedTreeOpacity = -1;
  FilterQuality? _cachedTreeQuality;

  @override
  Widget build(BuildContext context) {
    if (_cachedTree != null &&
        _cachedTreeCurrent == _current &&
        _cachedTreeIncoming == _incoming &&
        _cachedTreeOpacity == _incomingOpacity &&
        _cachedTreeQuality == widget.filterQuality) {
      return _cachedTree!;
    }
    _cachedTreeCurrent = _current;
    _cachedTreeIncoming = _incoming;
    _cachedTreeOpacity = _incomingOpacity;
    _cachedTreeQuality = widget.filterQuality;

    return _cachedTree = RepaintBoundary(
      child: Stack(
        fit: StackFit.expand,
        children: [
          const ColoredBox(color: Palette.appBg),
          _layer(_current),
          // 视频层压在静态壁纸之上。无视频源、解码中或循环回绕时，
          // 下方同一活动的静态图仍在，绝不出现黑屏或加载占位。
          Positioned.fill(
            child: ValueListenableBuilder<bool>(
              valueListenable: LocalSettings.wallpaperVideo,
              builder: (context, videoMode, _) => videoMode
                  ? WallpaperVideoLayer(key: ValueKey(_current), id: _current)
                  : const SizedBox.shrink(),
            ),
          ),
          if (_incoming != null)
            AnimatedOpacity(
              opacity: _incomingOpacity,
              duration: const Duration(milliseconds: 500),
              curve: Curves.easeInOut,
              onEnd: () {
                if (!mounted || _incomingOpacity < 1) return;
                setState(() {
                  _current = _incoming!;
                  _incoming = null;
                  _incomingOpacity = 0;
                });
              },
              child: _layer(_incoming!),
            ),
          // 全局 20% 黑色遮罩：压暗壁纸提升卡片文本可读性。
          // 纯色 ColoredBox 直接绘制，不用 opacity/saveLayer，不触发背景发灰。
          const ColoredBox(color: Color(0x33000000)),
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0x2B000000), Color(0x6B000000)],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
