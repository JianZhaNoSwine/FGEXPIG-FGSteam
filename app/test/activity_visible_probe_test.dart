import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:fgsteam/activities/activity_asset_store.dart';
import 'package:fgsteam/activities/activity_cache.dart';
import 'package:fgsteam/activities/event_store.dart';
import 'package:fgsteam/help/app_time.dart';

/// 回归：活动页不得因首次加载的 generation 校验而一直显示「暂无进行中的活动」。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('首次加载即返回 asset（generation 首次为 null 不应判失败）', () async {
    const name = 'FGSteam V4先锋任务';
    final asset = await ActivityAssetStore.load(name);
    expect(asset, isNotNull, reason: '首次加载不得返回 null');
    expect(asset!.config.name, name);
    expect(asset.background, isNotNull, reason: '背景图应已解码');
  });

  test('缓存目录与源码目录文件齐全', () {
    final cache = ActivityAssetStore.cacheRoot;
    final source = ActivityAssetStore.sourceRoot;
    expect(cache, isNotNull);
    for (final base in <String>[cache!, source]) {
      for (final ext in ['js', 'webp']) {
        final file = File('$base\\FGSteam V4先锋任务.$ext');
        expect(file.existsSync(), true, reason: '缺少 $file');
        expect(file.lengthSync(), greaterThan(0));
      }
    }
  });

  test('当前时刻命中进行中的活动', () {
    // 活动2 云端 UTC 窗口：12-07 20:00 ~ 12-15 20:00。
    final item = EventItem(
      id: 2,
      name: 'FGSteam V4先锋任务',
      startsAt: AppTime.parseCloudTime('2026-12-07T20:00:00+00:00')!,
      endsAt: AppTime.parseCloudTime('2026-12-15T20:00:00+00:00')!,
      template: 'task',
    );
    EventStore.items.value = <EventItem>[item];
    final now = DateTime.utc(2026, 12, 13, 13, 10);
    expect(item.isActiveAt(now), true);
    expect(EventStore.active(now)?.name, 'FGSteam V4先锋任务');
  });
}
