import 'dart:async';
import 'dart:collection';
import 'dart:io';

import '../theme/fg_ui.dart';
import '../theme/grid.dart';
import '../theme/motion.dart';
import '../theme/palette.dart';
import '../theme/spacing.dart';
import '../theme/typography.dart';
import 'currency_bar.dart';

/// 通知配色：常规粉色 / 失败淡红（与禁言警告同色系）。
enum AppToastTone { pink, danger }

/// 应用内通知条：右上角渐变彩条，浮在所有控件之上。
/// 取代原生托盘气泡。默认展示 5 秒、点击关闭；最多同时显示 3 条，
/// 超出的进入 FIFO 队列，等前面的退场后再依次滑入。
abstract final class AppToasts {
  static const int maxVisible = 3;
  static const Duration defaultDuration = Duration(seconds: 5);
  static const Duration _exitDuration = Duration(milliseconds: 220);
  static const Duration _tick = Duration(milliseconds: 50);

  /// 显式 key 的冷却时间：数据获取失败等高频错误在短时间内只弹一次。
  static const Duration _keyCooldown = Duration(seconds: 10);
  static final Map<String, DateTime> _lastShownAt = <String, DateTime>{};

  static final ValueNotifier<List<AppToastMessage>> items =
      ValueNotifier<List<AppToastMessage>>(const <AppToastMessage>[]);

  static final Queue<AppToastMessage> _waiting = Queue<AppToastMessage>();
  static Timer? _clock;
  static int _nextId = 0;
  static int _hoverCount = 0;

  /// 弹出一条通知。
  /// [duration] 可自定义展示时长；[onTap] 供特殊通知跳转，默认点击即关闭。
  /// [key] 用于去重与冷却；同一 key 在展示/排队中或冷却期内不会重复弹。
  static void show(
    String title,
    String body, {
    Duration duration = defaultDuration,
    VoidCallback? onTap,
    AppToastTone tone = AppToastTone.pink,
    String? key,
    String? imagePath,
    String? glowPath,
    bool bodyTranslate = true,
  }) {
    final dedupeKey = key ?? '$title\u0000$body';
    if (_waiting.any((item) => item.dedupeKey == dedupeKey) ||
        items.value.any((item) => item.dedupeKey == dedupeKey)) {
      return;
    }
    final now = DateTime.now();
    final last = _lastShownAt[dedupeKey];
    if (key != null && last != null && now.difference(last) < _keyCooldown) {
      return;
    }
    if (key != null) _lastShownAt[dedupeKey] = now;

    final item = AppToastMessage(
      ++_nextId,
      title,
      body,
      duration.inMilliseconds,
      onTap,
      tone,
      dedupeKey,
      imagePath: imagePath,
      glowPath: glowPath,
      bodyTranslate: bodyTranslate,
    );
    _waiting.addLast(item);
    _startClock();
    _pump();
  }

  /// 失败类通知：淡红渐变（与禁言警告同色），文字保持白色。
  static void showError(
    String title,
    String body, {
    Duration duration = defaultDuration,
    VoidCallback? onTap,
    String? key,
  }) => show(
    title,
    body,
    duration: duration,
    onTap: onTap,
    tone: AppToastTone.danger,
    key: key,
  );

  /// 数据层获取失败：[kind] 填具体数据类型，例如「好友列表」「地图」，
  /// 通知标题会变成「好友列表获取失败」。同类失败共用冷却 key。
  static void showDataFailure(String kind) => showError(
    '$kind获取失败',
    '请检查你的网络连接',
    key: 'data-fetch-$kind',
  );

  static void enterHover() => _hoverCount++;

  static void exitHover() {
    if (_hoverCount > 0) _hoverCount--;
  }

  static void dismiss(int id) {
    final index = items.value.indexWhere((item) => item.id == id);
    if (index < 0 || items.value[index].leaving) return;
    items.value[index].leaving = true;
    items.value = List<AppToastMessage>.from(items.value);
    Timer(_exitDuration, () => _remove(id));
  }

  static void _pump() {
    while (items.value.length < maxVisible && _waiting.isNotEmpty) {
      final next = _waiting.removeFirst();
      items.value = <AppToastMessage>[...items.value, next];
    }
  }

  static void _remove(int id) {
    items.value = items.value.where((item) => item.id != id).toList();
    _pump();
    if (items.value.isEmpty && _waiting.isEmpty) {
      _clock?.cancel();
      _clock = null;
    }
  }

  static void _startClock() {
    if (_clock != null) return;
    _clock = Timer.periodic(_tick, (_) {
      // hover 时暂停所有通知的计时（包括排队中的通知）。
      if (_hoverCount > 0) return;
      for (final item in items.value) {
        if (item.leaving) continue;
        item.remainingMs -= _tick.inMilliseconds;
        if (item.remainingMs <= 0) dismiss(item.id);
      }
    });
  }
}

class AppToastMessage {
  AppToastMessage(
    this.id,
    this.title,
    this.body,
    this.remainingMs,
    this.onTap,
    this.tone,
    this.dedupeKey, {
    this.imagePath,
    this.glowPath,
    this.bodyTranslate = true,
  });

  final int id;
  final String title;
  final String body;
  final VoidCallback? onTap;
  final AppToastTone tone;
  final String dedupeKey;

  /// 运势等通知左侧图片；[glowPath] 为图片下方闪烁光效。
  final String? imagePath;
  final String? glowPath;

  /// 正文是否参与翻译。云端数据（如邮件标题）传 false 直接显示原文。
  final bool bodyTranslate;

  /// 剩余展示毫秒数；hover 期间不递减。
  int remainingMs;

  /// 退场中：动画滑出后从列表移除。
  bool leaving = false;
}

/// 插到 AppShell 根 Stack 的最上层（尺寸切换幕布之下），优先级高于所有控件。
class AppToastOverlay extends StatelessWidget {
  const AppToastOverlay({super.key});

  @override
  Widget build(BuildContext context) {
    return Positioned(
      // 顶栏圆角胶囊带下边界 + 1 间距；通知条贴 app 最右边缘，不留间距。
      top: CurrencyBar.bandTop + CurrencyBar.bandHeight + FgSpacing.gap,
      right: 0,
      child: ValueListenableBuilder<List<AppToastMessage>>(
        valueListenable: AppToasts.items,
        builder: (context, items, _) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            for (var i = 0; i < items.length; i++) ...[
              _AppToastTile(key: ValueKey(items[i].id), item: items[i]),
              // 每条通知之间空 0.5 格；最后一条下方不再占位。
              if (i < items.length - 1) const SizedBox(height: FgGrid.cell / 2),
            ],
          ],
        ),
      ),
    );
  }
}

class _AppToastTile extends StatefulWidget {
  const _AppToastTile({super.key, required this.item});

  final AppToastMessage item;

  @override
  State<_AppToastTile> createState() => _AppToastTileState();
}

class _AppToastTileState extends State<_AppToastTile>
    with SingleTickerProviderStateMixin {
  bool _shown = false;
  bool _hovered = false;
  AnimationController? _glow;

  @override
  void initState() {
    super.initState();
    if (widget.item.glowPath != null) {
      _glow = AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 850),
      )..repeat(reverse: true);
    }
    // 先以「屏外 + 透明」落树，下一帧再滑入，保证首次绘制就是动画起点。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _shown = true);
    });
  }

  @override
  void dispose() {
    _glow?.dispose();
    if (_hovered) AppToasts.exitHover();
    super.dispose();
  }

  void _onTap() {
    widget.item.onTap?.call();
    AppToasts.dismiss(widget.item.id);
  }

  @override
  Widget build(BuildContext context) {
    final visible = _shown && !widget.item.leaving;
    final exit = widget.item.leaving;
    final danger = widget.item.tone == AppToastTone.danger;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) {
        if (!mounted || _hovered) return;
        setState(() => _hovered = true);
        AppToasts.enterHover();
      },
      onExit: (_) {
        if (!mounted || !_hovered) return;
        setState(() => _hovered = false);
        AppToasts.exitHover();
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _onTap,
        child: AnimatedSlide(
          offset: visible ? Offset.zero : const Offset(0.45, 0),
          duration: FgMotion.of(exit ? 220 : 260),
          curve: exit ? Curves.easeInCubic : Curves.easeOutCubic,
          child: AnimatedOpacity(
            opacity: visible ? 1 : 0,
            duration: FgMotion.of(exit ? 220 : 260),
            curve: exit ? Curves.easeInCubic : Curves.easeOutCubic,
            child: Container(
              width: FgGrid.cell * 8,
              height: FgGrid.cell * 2,
              decoration: BoxDecoration(
                // 直角无圆角；右实左透。失败态换成淡红（与禁言警告同色系）。
                gradient: LinearGradient(
                  begin: Alignment.centerRight,
                  end: Alignment.centerLeft,
                  colors: danger
                      ? const <Color>[
                          Palette.dangerText,
                          Color(0xE6FF8FA3),
                          Color(0x99FF8FA3),
                          Color(0x40FF8FA3),
                          Color(0x00FF8FA3),
                        ]
                      : const <Color>[
                          Palette.accent,
                          Color(0xE6FF72B6),
                          Palette.chatPinkGlass,
                          Color(0x40FF72B6),
                          Color(0x00FF72B6),
                        ],
                  stops: const <double>[0.0, 0.45, 0.75, 0.92, 1.0],
                ),
              ),
              child: Stack(
                children: [
                  // 失败态额外压一层极淡白，得到「带淡白的红色」。
                  if (danger)
                    const Positioned.fill(
                      child: ColoredBox(color: Color(0x12FFFFFF)),
                    ),
                  // 运势图贴在文本左侧：图片只占整条 80% 高；光效留在图片
                  // 下层居中闪烁，尺寸放大到 150%（3 格高）从图片四周露出。
                  if (widget.item.imagePath != null)
                    Positioned(
                      left: FgGrid.cell / 2,
                      top: 0,
                      bottom: 0,
                      child: SizedBox(
                        width: FgGrid.cell * 4.1,
                        height: FgGrid.cell * 2,
                        child: Stack(
                          clipBehavior: Clip.none,
                          children: [
                            if (widget.item.glowPath != null && _glow != null)
                              IgnorePointer(
                                child: Center(
                                  child: OverflowBox(
                                    alignment: Alignment.center,
                                    maxWidth: FgGrid.cell * 3,
                                    maxHeight: FgGrid.cell * 3,
                                    child: FadeTransition(
                                      opacity: _glow!,
                                      child: Image.file(
                                        File(widget.item.glowPath!),
                                        height: FgGrid.cell * 3,
                                        fit: BoxFit.contain,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            Center(
                              child: Image.file(
                                File(widget.item.imagePath!),
                                height: FgGrid.cell * 1.6,
                                fit: BoxFit.contain,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  // hover 高亮：整条提亮，不叠加模糊/ saveLayer。
                  Positioned.fill(
                    child: AnimatedContainer(
                      duration: FgMotion.of(120),
                      color: _hovered
                          ? const Color(0x24FFFFFF)
                          : const Color(0x00000000),
                    ),
                  ),
                  Padding(
                    // 左侧给运势图留出 4.6 格，文本仍右对齐；无图时左右各 0.5 格。
                    padding: EdgeInsets.only(
                      left: widget.item.imagePath != null
                          ? FgGrid.cell * 4.6
                          : FgGrid.cell / 2,
                      right: FgGrid.cell / 2,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        SizedBox(
                          height: FgGrid.cell,
                          width: double.infinity,
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.bottomRight,
                            child: Text(
                              widget.item.title,
                              maxLines: 1,
                              // 右对齐必须关掉跑马灯；用等比缩放保证译文完整显示。
                              marquee: false,
                              textAlign: TextAlign.right,
                              style: FgText.regular(
                                fontSize: FgType.medium,
                                color: Palette.text,
                              ),
                            ),
                          ),
                        ),
                        SizedBox(
                          height: FgGrid.cell,
                          width: double.infinity,
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerRight,
                            child: Text(
                              widget.item.body,
                              translate: widget.item.bodyTranslate,
                              maxLines: 1,
                              marquee: false,
                              textAlign: TextAlign.right,
                              style: FgText.regular(
                                fontSize: FgType.small,
                                color: Palette.text,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
