import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

/// 全 app 共享的呼吸时钟：由单一 ticker 驱动，邮箱 / 活动等所有未读提示
/// 读取同一个相位值，因此严格同相位、同节奏（2 倍速：1.2 秒一个来回）。
///
/// 用 [SchedulerBinding] 直接建 ticker，不依赖任何 State 的 vsync，
/// 因此可在顶栏任意重建时保持连续。首个订阅者挂载时启动，最后一个离开时停止。
abstract final class BreathPulse {
  /// 0 → 1 → 0 的三角波相位，所有订阅者共用。
  static final ValueNotifier<double> value = ValueNotifier<double>(0);

  /// 2 倍速：原 2.4 秒一轮改为 1.2 秒一轮。
  static const Duration period = Duration(milliseconds: 1200);

  static Ticker? _ticker;
  static int _subscribers = 0;

  static void attach() {
    _subscribers++;
    if (_ticker != null) return;
    _ticker = const _ClockTickerProvider().createTicker((elapsed) {
      final t = (elapsed.inMilliseconds % period.inMilliseconds) /
          period.inMilliseconds;
      value.value = t < 0.5 ? t * 2 : (1 - t) * 2;
    });
    _ticker!.start();
  }

  static void detach() {
    if (_subscribers > 0) _subscribers--;
    if (_subscribers == 0 && _ticker != null) {
      _ticker!.dispose();
      _ticker = null;
      value.value = 0;
    }
  }
}

class _ClockTickerProvider implements TickerProvider {
  const _ClockTickerProvider();

  @override
  Ticker createTicker(TickerCallback onTick) => Ticker(onTick);
}
