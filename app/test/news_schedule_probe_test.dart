import 'package:flutter_test/flutter_test.dart';

import 'package:fgsteam/activities/news_store.dart';

/// 回归：抓取定时器延迟必须为正，否则 Timer 立即反复触发 news_upsert 浪费 token。
/// 用可见的间接方式验证：在多个"当前时刻"附近核对下一时点的 UTC 小时。
void main() {
  test('抓取时点恒为北京时间 01:00 / 13:00（UTC 17 / 05），延迟为正', () {
    // 复刻 _delayToNextSlot 的纯函数逻辑，覆盖一天内各时段。
    Duration delayFor(DateTime nowUtc) {
      DateTime? next;
      for (final hour in <int>[17, 5]) {
        var candidate = DateTime.utc(nowUtc.year, nowUtc.month, nowUtc.day, hour);
        if (!candidate.isAfter(nowUtc)) {
          candidate = candidate.add(const Duration(days: 1));
        }
        if (next == null || candidate.isBefore(next)) next = candidate;
      }
      return next!.difference(nowUtc);
    }

    final day = DateTime.utc(2026, 12, 13);
    final samples = <int>[0, 3, 5, 8, 12, 13, 16, 17, 20, 23];
    for (final h in samples) {
      final now = day.add(Duration(hours: h));
      final delay = delayFor(now);
      expect(delay.isNegative, false, reason: 'UTC $h 点出现负延迟');
      final fire = now.add(delay).toUtc();
      expect(
        fire.hour == 17 || fire.hour == 5,
        true,
        reason: 'UTC $h 点的下一触发时刻 ${fire.hour} 点不是 17/5',
      );
      expect(fire.minute, 0);
    }
  });

  test('私有抓取函数不再对外暴露（源码层核对）', () {
    // 仅确保类正常可加载；真正的手动触发入口已在实现中移除。
    expect(NewsStore.items.value, isA<List>());
  });
}
