import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:window_manager/legacy.dart';

import '../net/server_heartbeat.dart';
import '../theme/typography.dart';
import 'top_bar.dart' show closeAppWindow, kTopBarCaptionHeight;

/// 全应用最外层的断网遮罩。
///
/// 半透明黑底 + 循环 gif + 中字号提示。AbsorbPointer 阻断 Flutter 侧其余
/// 命中；但顶部标签栏这一行单独放行、右上角 X 叠在动画层之上，断网期间仍可
/// 拖动与关闭窗口。原生 WebView2
/// 是独立 HWND，浮在 Flutter 窗口之上，因此同时通过 fgsteam/plugin 的
/// setOffline 把它压成全透明并禁用其交互。
class ServerDisconnectedOverlay extends StatefulWidget {
  const ServerDisconnectedOverlay({super.key});

  @override
  State<ServerDisconnectedOverlay> createState() =>
      _ServerDisconnectedOverlayState();
}

class _ServerDisconnectedOverlayState extends State<ServerDisconnectedOverlay> {
  static const MethodChannel _pluginChannel = MethodChannel('fgsteam/plugin');

  @override
  void initState() {
    super.initState();
    ServerHeartbeat.disconnected.addListener(_syncNative);
    _syncNative();
  }

  @override
  void dispose() {
    ServerHeartbeat.disconnected.removeListener(_syncNative);
    if (Platform.isWindows && ServerHeartbeat.disconnected.value) {
      unawaited(_pluginChannel.invokeMethod<void>('setOffline', false));
    }
    super.dispose();
  }

  void _syncNative() {
    if (!Platform.isWindows) return;
    unawaited(
      _pluginChannel.invokeMethod<void>(
        'setOffline',
        ServerHeartbeat.disconnected.value,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: ServerHeartbeat.disconnected,
      builder: (context, offline, _) {
        if (!offline) return const SizedBox.shrink();
        return Stack(
          fit: StackFit.expand,
          children: [
            AbsorbPointer(
              child: ColoredBox(
                color: const Color(0x99000000),
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Image.asset(
                        'assets/loading.gif',
                        width: 320,
                        fit: BoxFit.contain,
                      ),
                      const SizedBox(height: 18),
                      Text(
                        '你已与服务器断开连接!',
                        style: FgText.regular(
                          fontSize: FgType.medium,
                          color: const Color(0xFFFFFFFF),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            // 与正常顶栏一致，只放行最上方标签栏行：断网时仍能移动窗口，
            // 其余区域（含 gif、提示文字与所有页面）继续被遮罩拦截。
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              height: kTopBarCaptionHeight,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                // ignore: deprecated_member_use
                onPanStart: (_) => windowManager.startDragging(),
              ),
            ),
            // 右上角关闭按钮叠在动画层之上：断网期间仍能正常关闭 App。
            if (Platform.isWindows)
              Positioned(
                right: 0,
                top: 0,
                child: WindowCaptionButton.close(
                  brightness: Brightness.dark,
                  onPressed: closeAppWindow,
                ),
              ),
          ],
        );
      },
    );
  }
}
