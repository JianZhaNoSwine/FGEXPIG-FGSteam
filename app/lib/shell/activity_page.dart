import 'dart:async';

import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../account/auth_store.dart';
import '../activities/activity_asset_store.dart';
import '../activities/event_store.dart';
import '../help/app_time.dart';
import '../theme/fg_ui.dart';
import '../theme/grid.dart';
import '../theme/palette.dart';
import '../theme/spacing.dart';
import '../theme/typography.dart';
import 'activity_canvas.dart';
import 'glass_button.dart' show kSurfaceGlassSettings;

/// 活动页：与邮箱页同尺寸的大卡片，卡片内全部由 Flutter 原生绘制。
/// 数据来自 543_others_events，布局/主题/文案来自缓存优先的
/// `events/<活动名>.js`，背景图来自 `events/<活动名>.webp`。
/// 页面标题由顶栏按当前展示的活动名渲染；页面按业务日自动切换活动并推进时间条。
class ActivityPage extends StatefulWidget {
  const ActivityPage({super.key});

  /// 当前展示活动的标题：顶栏胶囊带据此显示活动名。
  static final ValueNotifier<String> title = ValueNotifier<String>('');

  @override
  State<ActivityPage> createState() => _ActivityPageState();
}

class _ActivityPageState extends State<ActivityPage> {
  /// 卡片基准宽度：27 格（与邮箱页一致）。
  static const double _cardWidth = FgGrid.cell * 27;
  static const double _cardHeight = FgGrid.cell * 15;

  EventItem? _shown;
  ActivityAsset? _asset;

  /// 业务日记忆：跨日强制重拉活动列表并切换。
  String _day = '';

  /// 标题只在值变化时更新，避免顶栏每帧重建。
  void _setTitle(String value) {
    if (ActivityPage.title.value != value) ActivityPage.title.value = value;
  }

  @override
  void initState() {
    super.initState();
    _setTitle('');
    _day = AppTime.dayKey();
    EventStore.items.addListener(_onEventsChanged);
    EventStore.clock.addListener(_onClock);
    ActivityAssetStore.revision.addListener(_onAssetRevision);
    unawaited(EventStore.load().then((_) => _onEventsChanged()));
  }

  @override
  void dispose() {
    EventStore.clock.removeListener(_onClock);
    EventStore.items.removeListener(_onEventsChanged);
    ActivityAssetStore.revision.removeListener(_onAssetRevision);
    // 离开活动页时清空标题，避免其它页面顶栏残留上一个活动名。
    _setTitle('');
    super.dispose();
  }

  void _onClock() {
    if (!mounted) return;
    final day = AppTime.dayKey();
    if (day == _day) {
      // 同一业务日内也重建一次，让时间条的日间进度随时间推进。
      setState(() {});
      return;
    }
    _day = day;
    // 跨业务日：重新拉取时间窗，预热新活动资源，再无缝切到命中活动。
    unawaited(
      EventStore.load(force: true).then((_) async {
        if (!mounted) return;
        await ActivityAssetStore.preload(
          EventStore.items.value.map((event) => event.name),
        );
        if (!mounted) return;
        _onEventsChanged();
        setState(() {});
      }),
    );
  }

  void _onEventsChanged() {
    if (!mounted) return;
    if (AuthStore.isGuest) {
      _setTitle('');
      if (_shown != null || _asset != null) {
        setState(() {
          _shown = null;
          _asset = null;
        });
      }
      return;
    }
    final active = EventStore.active();
    if (active == null) {
      _setTitle('');
      if (_shown != null || _asset != null) {
        setState(() {
          _shown = null;
          _asset = null;
        });
      }
      return;
    }
    _setTitle(active.name);
    // 展示中的活动即视为已读，写入 543.read_by（当前账户 id）。
    if (!active.isReadBy(AuthStore.currentUserId)) {
      unawaited(EventStore.markRead(active.id));
    }
    if (_shown?.id == active.id && _asset != null) return;
    unawaited(ActivityAssetStore.load(active.name).then((asset) {
      if (!mounted || asset == null) return;
      setState(() {
        _shown = active;
        _asset = asset;
      });
    }));
  }

  /// 活动资源文件（events/<活动名>.js|webp）被下载器更新后会 invalidate 缓存
  /// 并自增 revision。此前页面无感知，同一活动 id 下 _asset 永不重解，须重启
  /// 或切活动才更新。这里在当前活动资源失效后强制重读磁盘、重新解码。
  void _onAssetRevision() {
    if (!mounted || AuthStore.isGuest) return;
    final active = EventStore.active();
    if (active == null) return;
    final id = active.id;
    // invalidate 已清掉该活动的 _cache/_pending，load 会读回磁盘最新文件。
    unawaited(ActivityAssetStore.load(active.name).then((asset) {
      if (!mounted || asset == null) return;
      // 期间活动可能已切换，只更新仍是当前命中的那一个。
      final now = EventStore.active();
      if (now == null || now.id != id) return;
      setState(() {
        _shown = now;
        _asset = asset;
      });
    }));
  }

  @override
  Widget build(BuildContext context) {
    // 卡片定位与邮箱页一致；临时测试切换器已移除。
    return Padding(
      padding: EdgeInsets.only(
        top: FgGrid.cell + FgSpacing.gap,
        bottom: FgGrid.cell,
      ),
      child: Center(
        child: SizedBox(
          width: _cardWidth,
          height: _cardHeight,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: GlassContainer(
              useOwnLayer: true,
              quality: GlassQuality.minimal,
              settings: kSurfaceGlassSettings,
              shape: const LiquidRoundedSuperellipse(borderRadius: 16),
              child: SizedBox.expand(
                child: _asset == null
                    ? Center(
                        child: Text(
                          '暂无进行中的活动',
                          translate: false,
                          style: FgText.regular(
                            fontSize: FgType.small,
                            color: Palette.muted,
                          ),
                        ),
                      )
                    : ActivityCanvas(asset: _asset!),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
