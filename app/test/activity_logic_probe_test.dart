import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:fgsteam/activities/activity_asset_store.dart';
import 'package:fgsteam/activities/activity_cache.dart';
import 'package:fgsteam/activities/event_store.dart';
import 'package:fgsteam/activities/news_store.dart';
import 'package:fgsteam/shell/activity_canvas.dart';

void main() {
  const name = '逻辑校验活动';

  String config(String color) => 'window.FG_EVENT_CONFIG = {'
      '"name":"$name","template":"link",'
      '"theme":{"theme":"$color","page-bg":"#000000",'
      '"shade":"rgba(0,0,0,0.18)","text-light":"#ffffff",'
      '"text-dark":"#000000","black":"#000000","white":"#ffffff",'
      '"secondary":"rgba(255,255,255,0.75)",'
      '"card-bg":"rgba(255,255,255,0.5)",'
      '"card-border":"rgba(255,255,255,0.8)"},'
      '"timeline":[{"label":"节点","start":"2026-12-13",'
      '"end":"2026-12-13","link":"https://example.com"}],'
      '"rewards":[["奖励","1"]]};';

  NewsItem news(String id, int rank, List<String> readBy) => NewsItem(
        id: id,
        title: id,
        body: '',
        imageUrl: null,
        sourceUrl: null,
        rank: rank,
        fetchedAt: DateTime.utc(2026, 12, 13),
        readBy: readBy,
      );

  late Directory probeRoot;

  setUp(() {
    probeRoot = Directory.systemTemp.createTempSync('fg_logic_probe_');
    ActivityCache.overrideRoot = probeRoot.path;
    ActivityAssetStore.sourceRootOverride = '${probeRoot.path}/source';
  });

  tearDown(() {
    ActivityCache.overrideRoot = null;
    ActivityAssetStore.sourceRootOverride = null;
    ActivityAssetStore.invalidate(name);
    if (probeRoot.existsSync()) probeRoot.deleteSync(recursive: true);
    EventStore.items.value = const <EventItem>[];
    NewsStore.items.value = const <NewsItem>[];
  });

  test('events config is read from low-level cache first', () async {
    final cacheDir = Directory('${probeRoot.path}/events')
      ..createSync(recursive: true);
    final sourceDir = Directory('${probeRoot.path}/source')
      ..createSync(recursive: true);
    final cacheFile = File('${cacheDir.path}/$name.js')
      ..writeAsStringSync(config('#123456'));
    final sourceFile = File('${sourceDir.path}/$name.js')
      ..writeAsStringSync(config('#654321'));

    ActivityAssetStore.invalidate(name);
    final fromCache = await ActivityAssetStore.load(name);
    expect(fromCache, isNotNull);
    expect(fromCache!.config.theme.theme.toARGB32(), 0xFF123456);

    cacheFile.deleteSync();
    ActivityAssetStore.invalidate(name);
    final fromSource = await ActivityAssetStore.load(name);
    expect(fromSource, isNotNull);
    expect(fromSource!.config.theme.theme.toARGB32(), 0xFF654321);

    sourceFile.deleteSync();
    ActivityAssetStore.invalidate(name);
    expect(await ActivityAssetStore.load(name), isNull);
  });

  test('timeline progress advances by business day', () {
    final stages = <ActivityStage>[
      const ActivityStage(
        label: 'A', start: '2026-11-15', end: '2026-11-21', link: '',
      ),
      const ActivityStage(
        label: 'B', start: '2026-11-24', end: '2026-11-26', link: '',
      ),
      const ActivityStage(
        label: 'C', start: '2026-11-28', end: '2026-11-28', link: '',
      ),
      const ActivityStage(
        label: 'D', start: '2026-12-07', end: '2026-12-07', link: '',
      ),
    ];
    expect(activityProgress(stages, '2026-11-15'), closeTo(12.5, 0.01));
    expect(activityProgress(stages, '2026-11-20'), greaterThan(12.5));
    expect(activityProgress(stages, '2026-11-20'), lessThan(37.5));
    expect(activityProgress(stages, '2026-12-07'), closeTo(87.5, 0.01));
  });

  test('active event switches exactly at business-day boundary', () {
    final first = EventItem(
      id: 1,
      name: 'A',
      startsAt: DateTime(2026, 12, 13, 4),
      endsAt: DateTime(2026, 12, 14, 4),
      template: 'link',
    );
    final second = EventItem(
      id: 2,
      name: 'B',
      startsAt: DateTime(2026, 12, 14, 4),
      endsAt: DateTime(2026, 12, 15, 4),
      template: 'task',
    );
    EventStore.items.value = <EventItem>[first, second];
    expect(
      EventStore.active(DateTime(2026, 12, 14, 3, 59))?.name,
      'A',
    );
    expect(
      EventStore.active(DateTime(2026, 12, 14, 4, 0))?.name,
      'B',
    );
  });

  test('read-by arrays drive unread news and event state', () {
    NewsStore.items.value = <NewsItem>[
      news('old', 1, const <String>[]),
      news('latest', 0, const <String>['other']),
    ];
    expect(NewsStore.latest?.id, 'latest');
    expect(NewsStore.isLatestUnread('me'), isTrue);

    NewsStore.items.value = <NewsItem>[
      news('old', 1, const <String>[]),
      news('latest', 0, const <String>['other', 'me']),
    ];
    expect(NewsStore.isLatestUnread('me'), isFalse);

    final event = EventItem(
      id: 7,
      name: '活动',
      startsAt: DateTime(2026, 12, 13, 4),
      endsAt: DateTime(2026, 12, 14, 4),
      template: 'link',
      readBy: const <String>['me'],
    );
    expect(event.isReadBy('me'), isTrue);
    expect(event.isReadBy('other'), isFalse);
  });
}
