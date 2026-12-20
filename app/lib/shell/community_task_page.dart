import 'dart:io';

import 'package:flutter/gestures.dart';

import '../account/auth_store.dart';
import '../account/member_store.dart';
import '../activities/dynamic_store.dart';
import '../activities/store_carousel_store.dart'
    show StoreCarouselStore, StoreProduct;
import '../activities/task_reward_store.dart';
import '../currency/currency.dart';
import '../help/app_time.dart';
import '../i18n/i18n.dart';
import '../theme/fade_edge.dart';
import '../theme/fg_ui.dart';
import '../theme/motion.dart';
import '../theme/grid.dart';
import '../theme/palette.dart';
import '../theme/scroll_behavior.dart';
import '../theme/spacing.dart';
import '../theme/typography.dart';
import 'app_toast.dart';

/// 社区「任务与奖励」页：6 个等宽等高玻璃卡片，一行 2 个共 3 行均分所有区域。
/// 顶部 1 间距、卡片之间横纵各 1 间距；每卡竖排标题 + 3 个等高横条，
/// 全部小字号。横条左侧标题、右侧已完成 +N、未完成 N（无加号）或 x/N；
/// 六张卡统一配色规则：未完成整行次要色，已完成整行主要色，不区分最新、不使用粉色。
/// 签到/评论/游玩/测评各有起始边界（见状态内常量），展开态显示范围内全部条目。
class CommunityTaskPage extends StatefulWidget {
  const CommunityTaskPage({super.key});

  @override
  State<CommunityTaskPage> createState() => _CommunityTaskPageState();
}

class _CommunityTaskPageState extends State<CommunityTaskPage> {
  /// 任务条小圆角：全局统一 5px（与价签、顶栏胶囊、社区按钮一致）。
  static const double radius = FgRadius.small;
  static const int _columns = 2;
  static const int _rows = 3;

  /// 任务条范围（含边界项及其更新的项）：
  /// 签到从 2026-12-07 起（旧签到记录已清理）；
  /// 评论从「开催决定 -Resolve-」起；测评从「生日快乐」起；
  /// 游玩从「布鲁克森庄园事件重解版」起。
  /// 范围内不设显示上限，展开态显示全部；起点不存在时该卡不显示，
  /// 不回退成显示范围外全部数据。
  static final DateTime _signinStart = DateTime.utc(2026, 12, 7);
  static const String _commentStartTitle = '开催决定 -Resolve-';
  static const String _activityStartName = '生日快乐';
  static const String _playStartName = '布鲁克森庄园事件重解版';

  /// 展开态多列横滚：固定每列 10 条，行间距 0.2 格。
  /// 行高/列宽都不固定：沿用收起态任务条的实际尺寸（由网格几何算出），
  /// 保证展开后任务条既不变粗也不变长。
  static const int _rowsPerExpandedColumn = 10;
  static const double _taskRowGap = FgGrid.cell * 0.2;

  /// 当前展开的卡片索引（0 签到 / 1 评论 / 2 游玩 / 3 测评），null 表示都收起。
  int? _expandedIndex;

  /// 展开态横向滚动控制器（切换卡片时回到起点）。
  final FgScrollController _expandedScroll = FgScrollController();

  void _toggleExpanded(int index) {
    setState(() {
      _expandedIndex = _expandedIndex == index ? null : index;
    });
    _expandedScroll.resetToOffset(0);
  }

  /// 横向滚动视图默认只吃 dx（触控板横滑），普通鼠标滚轮给的是 dy，
  /// 因此看起来「无法横向滚动」。把 dy 映射成横向滚动，沿用全局平滑补间。
  /// dx 非零时交给 Scrollable 自己处理，不重复消费。
  void _onExpandedWheel(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || event.scrollDelta.dx != 0) return;
    final delta = event.scrollDelta.dy;
    if (delta == 0 || !_expandedScroll.hasClients) return;
    final position = _expandedScroll.position;
    final target = (position.pixels + delta).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    if ((target - position.pixels).abs() < 0.5) return;
    _expandedScroll.animateTo(
      target.toDouble(),
      duration: FgScrollController.wheelDuration,
      curve: FgScrollController.wheelCurve,
    );
    event.respond(allowPlatformDefault: false);
  }

  /// 升级活动各阶段门槛，与云端 member_of(...) 一致。
  static const int _bronzeCheckinTarget = 4;
  static const int _bronzePlayTarget = 10;
  static const int _silverCheckinTarget = 12;
  static const int _silverPlayTarget = 30;
  static const int _goldCheckinTarget = 20;
  static const int _goldPlayTarget = 50;

  /// 评论奖励：单条达标 20 猪币，运营手工插入 331_commu_zhubi 发放。
  static const int _commentReward = 20;

  /// 游戏首发奖励：本体 100 / DLC 80 猪币，手工发放。
  static const int _launchReward = 100;
  static const int _launchDlcReward = 80;

  /// 评测奖励：单个活动本体/DLC 均 50 猪币，手工发放。
  static const int _reviewReward = 50;

  /// 补签/补做消耗：签到 1、评论 2、测评 3、游玩 DLC 4、游玩本体 5。
  static const int _signinCost = 1;
  static const int _commentCost = 2;
  static const int _reviewCost = 3;
  static const int _launchDlcCost = 4;
  static const int _launchCost = 5;

  /// 支持者包 DLC 不参与首发奖励展示。
  static const String _supporterPackName = '支持者包';

  @override
  void initState() {
    super.initState();
    TaskRewardStore.load();
    // 每次进入任务页重算连签天数：宽限「今天过了才归 0」需按当日重新反映。
    TaskRewardStore.refreshStreak();
    MemberStore.load();
    // 展开态需显示全部范围内动态，加载全部后再由收起态 take(3) 限制显示。
    DynamicStore.loadLatest();
  }

  @override
  void dispose() {
    _expandedScroll.dispose();
    super.dispose();
  }

  /// 找到当前用户对应任务的奖励日志：task_type + reference（卡片真实显示名）。
  static Map<String, dynamic>? _rewardLog(
    List<Map<String, dynamic>> logs,
    String type,
    String reference,
  ) {
    for (final row in logs) {
      if ('${row['type']}' == type &&
          '${row['reference'] ?? ''}' == reference) {
        return row;
      }
    }
    return null;
  }

  /// 日志 claimed=true 表示已领取（+N）；false 表示待领取（粉色按钮）。
  static bool _isClaimed(Map<String, dynamic> row) => row['claimed'] == true;

  /// 日志中的奖励额（服务端为准），无日志时用界面预期值。
  static int _rewardAmount(Map<String, dynamic>? row, int fallback) {
    if (row == null) return fallback;
    final value = row['amount'];
    if (value is num) return value.round();
    return int.tryParse('$value') ?? fallback;
  }

  /// 每日签到按会员等级发放：普通/青铜/白银/黄金 = 5/10/12/15。
  /// 与服务端 coin_signin 的定价一致，用于未签卡「预计获取」与已签通知兜底。
  static int _expectedSigninAmount() => switch (MemberStore.currentTier.value) {
    MemberTier.gold => 15,
    MemberTier.silver => 12,
    MemberTier.bronze => 10,
    _ => 5,
  };

  Future<void> _signin() async {
    if (!AuthStore.signedIn) {
      AppToasts.show('请先登录', '登录后才能签到领取猪币');
      return;
    }
    final result = await TaskRewardStore.signin();
    if (!mounted) return;
    if (result == null || result['ok'] != true) {
      AppToasts.showError('签到失败', '请检查你的网络连接');
      return;
    }
    final amount = result['amount'] is num
        ? (result['amount'] as num).round()
        : int.tryParse('${result['amount']}') ?? 0;
    if (amount > 0) {
      AppToasts.show('签到成功', '获取$amount猪币');
    } else {
      // 重复签到时服务端 amount=0，取当日（业务日）签到记录中的实际到账数。
      final today = AppTime.businessDay();
      final todayAmount =
          TaskRewardStore.signins.value[today] ?? _expectedSigninAmount();
      AppToasts.show('今日已签到', '今日已获取$todayAmount猪币');
    }
  }

  /// 领取任务奖励：与签到同款提示。未登录先登录，失败统一网络提示。
  Future<void> _claim(String type, String reference, int expected) async {
    if (!AuthStore.signedIn) {
      AppToasts.show('请先登录', '登录后才能领取猪币');
      return;
    }
    final result = await TaskRewardStore.claim(type, reference);
    if (!mounted) return;
    if (result == null || result['ok'] != true) {
      AppToasts.showError('领取失败', '请检查你的网络连接');
      return;
    }
    final raw = result['amount'];
    final amount = raw is num
        ? raw.round()
        : int.tryParse('$raw') ?? expected;
    AppToasts.show('领取成功', '获取$amount猪币');
  }

  /// 补签/补做历史任务：与领取同款提示，额外说明本次消耗的补签卡数。
  Future<void> _makeup(
    String type,
    String reference,
    int amount,
    int cost,
  ) async {
    if (!AuthStore.signedIn) {
      AppToasts.show('请先登录', '登录后才能使用补签卡');
      return;
    }
    final result = await TaskRewardStore.useMakeupCard(
      type,
      reference,
      amount,
      cost,
    );
    if (!mounted) return;
    if (result == null || result['ok'] != true) {
      AppToasts.showError('补签失败', '请检查补签卡数量或网络连接');
      return;
    }
    final raw = result['amount'];
    final paid = raw is num
        ? raw.round()
        : int.tryParse('$raw') ?? amount;
    AppToasts.show('补签成功', '消耗$cost张补签卡，获取$paid猪币');
  }

  @override
  Widget build(BuildContext context) {
    // 补签卡数量变化时整页重建：展开态货币区与历史任务的绿色补签入口都依赖它。
    return ValueListenableBuilder<int>(
      valueListenable: TaskRewardStore.makeupCards,
      builder: (context, makeupCards, _) => LayoutBuilder(
        builder: (context, constraints) {
        final width = constraints.maxWidth;
        final height = constraints.maxHeight;
        // 收起态网格几何：顶部 1 间距，行/列间各 1 间距，均分。
        final cellW = (width - FgSpacing.gap * (_columns - 1)) / _columns;
        final gridTop = FgSpacing.gap;
        final cellH =
            (height - gridTop - FgSpacing.gap * (_rows - 1)) / _rows;
        // 收起态任务条实际尺寸：高度 = 卡片上下各 1 间距 padding 后 3 条均分；
        // 宽度 = 卡片宽 - 左右 padding - 竖排标题(1格) - 标题与内容间距。
        // 展开后原样沿用，任务条既不变粗也不变长。
        final taskRowHeight =
            (cellH - FgSpacing.gap * 2 - _taskRowGap * (_rows - 1)) / _rows;
        final taskColumnWidth =
            cellW - FgSpacing.gap * 2 - FgGrid.cell - FgSpacing.gap;
        // 展开态：自身卡片补间到整宽、距顶部 1 间距、直到内容区底部。
        final expandedTop = gridTop;
        final expandedHeight = height - expandedTop;
        // 展开态内容区可用高度（卡片上下各 1 间距 padding）。
        final expandedBodyH = expandedHeight - FgSpacing.gap * 2;

        final cards = <Widget>[
          _signinCard(
            expanded: _expandedIndex == 0,
            bodyHeight: expandedBodyH,
            rowHeight: taskRowHeight,
            columnWidth: taskColumnWidth,
          ),
          _commentRewardCard(
            expanded: _expandedIndex == 1,
            bodyHeight: expandedBodyH,
            rowHeight: taskRowHeight,
            columnWidth: taskColumnWidth,
          ),
          _launchCard(
            expanded: _expandedIndex == 2,
            bodyHeight: expandedBodyH,
            rowHeight: taskRowHeight,
            columnWidth: taskColumnWidth,
          ),
          _reviewCard(
            expanded: _expandedIndex == 3,
            bodyHeight: expandedBodyH,
            rowHeight: taskRowHeight,
            columnWidth: taskColumnWidth,
          ),
          _upgradeCard(rowHeight: taskRowHeight),
          _descriptionCard(),
        ];
        // 绘制次序：先画未展开卡片，展开的那张放最后以覆盖其余卡片。
        final order = <int>[
          for (var i = 0; i < cards.length; i++) if (i != _expandedIndex) i,
          ?_expandedIndex,
        ];
        return Stack(
          clipBehavior: Clip.antiAlias,
          children: [
            for (final i in order) _positionedCard(
              index: i,
              card: cards[i],
              width: width,
              height: height,
              cellW: cellW,
              cellH: cellH,
              gridTop: gridTop,
              expandedTop: expandedTop,
              expandedHeight: expandedHeight,
            ),
          ],
        );
        },
      ),
    );
  }

  /// 单张卡片：收起态落在自身网格格位，展开态补间到整宽（距顶部 1 间距）。
  /// 必须给每张卡固定 Key：展开时绘制次序会把该卡移到 Stack 末尾以盖住其余卡，
  /// 没有 Key 时 Flutter 按位置复用 Element，动画状态会串到右下角那张卡上，
  /// 看起来成了「右下角卡片展开」。
  Widget _positionedCard({
    required int index,
    required Widget card,
    required double width,
    required double height,
    required double cellW,
    required double cellH,
    required double gridTop,
    required double expandedTop,
    required double expandedHeight,
  }) {
    final expanded = _expandedIndex == index;
    final row = index ~/ _columns;
    final col = index % _columns;
    final collapsedLeft = col * (cellW + FgSpacing.gap);
    final collapsedTop = gridTop + row * (cellH + FgSpacing.gap);
    final dimmed = _expandedIndex != null && !expanded;
    // 与商品详情页评论卡同款：展开时其余卡片被挤到可视区外（同一行向左右、
    // 其余行向上下），收起时再补间回自己的格位，而不是原地淡出。
    final expandedRow = _expandedIndex == null ? -1 : _expandedIndex! ~/ _columns;
    final expandedCol = _expandedIndex == null ? -1 : _expandedIndex! % _columns;
    var outLeft = collapsedLeft;
    var outTop = collapsedTop;
    if (dimmed) {
      if (row == expandedRow) {
        outLeft = col < expandedCol
            ? -cellW - FgSpacing.gap
            : width + FgSpacing.gap;
      } else {
        outTop = row < expandedRow
            ? -cellH - FgSpacing.gap
            : height + FgSpacing.gap;
      }
    }
    return AnimatedPositioned(
      key: ValueKey<int>(index),
      duration: FgMotion.of(280),
      curve: Curves.easeOutCubic,
      left: expanded ? 0.0 : outLeft,
      top: expanded ? expandedTop : outTop,
      width: expanded ? width : cellW,
      height: expanded ? expandedHeight : cellH,
      child: AnimatedOpacity(
        duration: FgMotion.of(200),
        curve: Curves.easeOutCubic,
        opacity: dimmed ? 0.0 : 1.0,
        // 淡出的卡片不再接收点击，避免拦截展开卡的操作。
        child: IgnorePointer(ignoring: dimmed, child: card),
      ),
    );
  }

  /// 卡 1：签到条范围 2026-12-07 至今天，今天在最上；收起显示最新 3 天，
  /// 展开显示全部。每张第 1 行「x月x日 周几」，第 2 行 +N；今日未签整行次要色且右侧可点击。
  /// 同时监听会员档位：今日未签按等级显示预计可签猪币数。
  Widget _signinCard({
    required bool expanded,
    required double bodyHeight,
    required double rowHeight,
    required double columnWidth,
  }) => ValueListenableBuilder<Map<DateTime, int>>(
    valueListenable: TaskRewardStore.signins,
    builder: (context, signins, _) => ValueListenableBuilder<MemberTier?>(
      valueListenable: MemberStore.currentTier,
      builder: (context, tier, _) {
        final today = AppTime.businessDay();
        final expected = _expectedSigninAmount();
        // 范围从 12-07 到今天（含）；收起态只显示最新 3 天，展开态全显示。
        final totalDays = today.difference(_signinStart).inDays + 1;
        final shown = expanded
            ? (totalDays > 0 ? totalDays : 0)
            : (totalDays > 3 ? 3 : (totalDays > 0 ? totalDays : 0));
        final rows = <Widget>[
          for (var d = 0; d < shown; d++)
            _signinCell(
              today.subtract(Duration(days: d)),
              signins,
              today,
              expected,
              expanded: expanded,
            ),
        ];
        return _TaskCard(
          title: '签到',
          expandable: true,
          expanded: expanded,
          onToggle: () => _toggleExpanded(0),
          content: expanded
              ? _expandedContent(rows, rowHeight, columnWidth,
                showStreak: true)
              : _taskRows(rows, rowHeight),
        );
      },
    ),
  );

  /// 卡 2：评论与回复——从「开催决定 -Resolve-」起（含）到最新的动态帖。
  /// 从上到下为新到旧（最新在最上）；收起取前 3，展开取范围内全部。
  /// reference 用帖子真实标题。
  /// 无日志=次要色 20（无加号）；待领取=粉色按钮；已领取=主要色 +N。
  Widget _commentRewardCard({
    required bool expanded,
    required double bodyHeight,
    required double rowHeight,
    required double columnWidth,
  }) => ValueListenableBuilder<List<DynamicItem>>(
    valueListenable: DynamicStore.latestItems,
    builder: (context, posts, _) =>
        ValueListenableBuilder<List<Map<String, dynamic>>>(
          valueListenable: TaskRewardStore.logs,
          builder: (context, logs, _) {
            // posts 为新→旧；范围从「开催决定 -Resolve-」起（含该帖及更新的帖）。
            final startIndex = posts.indexWhere(
              (p) => p.title == _commentStartTitle,
            );
            final ranged = startIndex < 0
                ? <DynamicItem>[]
                : posts.take(startIndex + 1).toList();
            // 收起取前 3，展开取范围内全部。
            final rows = <Widget>[
              for (final post in expanded ? ranged : ranged.take(3))
                _commentCell(post, logs, expanded: expanded),
            ];
            if (rows.isEmpty) {
              return const _TaskCard(
                title: '评论',
                content: _StaticContent('暂无评论与回复数据'),
              );
            }
            return _TaskCard(
              title: '评论',
              expandable: true,
              expanded: expanded,
              onToggle: () => _toggleExpanded(1),
              content: expanded
                  ? _expandedContent(rows, rowHeight, columnWidth)
                  : _taskRows(rows, rowHeight),
            );
          },
        ),
  );

  /// 单个评论帖格子：无日志次要色 20（无加号），待领取粉色按钮，
  /// 已领取主要色 +N（金额取服务端日志）。
  Widget _commentCell(
    DynamicItem post,
    List<Map<String, dynamic>> logs, {
    required bool expanded,
  }) {
    final row = _rewardLog(logs, 'comment', post.title);
    final claimed = row != null && _isClaimed(row);
    final amount = _rewardAmount(row, _commentReward);
    final isPast = AppTime.businessDay(post.sortTime).isBefore(
      AppTime.businessDay(),
    );
    final canMakeup = expanded &&
        row == null &&
        isPast &&
        TaskRewardStore.makeupCards.value >= _commentCost;
    return _taskRow(
      label: post.title,
      amount: claimed ? amount : 0,
      expected: _commentReward,
      color: claimed ? Palette.text : Palette.muted,
      trailing:
          row != null && !claimed
              ? _activeClaimButton(
                amount,
                () => _claim('comment', post.title, amount),
              )
              : null,
      makeupAmount: canMakeup ? _commentReward : null,
      makeupCost: canMakeup ? _commentCost : null,
      onMakeup: canMakeup
          ? () => _makeup('comment', post.title, _commentReward, _commentCost)
          : null,
    );
  }

  /// 单张签到卡：左侧「yyyy-MM-dd 周几」，右侧 2 格已签 +N。
  /// 已签整行主要色，未签整行次要色并显示 N（按会员等级，无加号）。
  /// 今日未签右侧 2 格是粉色可点击按钮（左缘渐隐虚化），同样显示 N。
  Widget _signinCell(
    DateTime day,
    Map<DateTime, int> signins,
    DateTime today,
    int expected, {
    required bool expanded,
  }) {
    final isToday = day == today;
    final amount = signins[day] ?? 0;
    const weekdays = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
    final datePart =
        '${day.year}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}';
    final label = '$datePart ${I18n.tr(weekdays[day.weekday - 1])}';
    final color = amount == 0 ? Palette.muted : Palette.text;
    final canMakeup = expanded &&
        !isToday &&
        amount == 0 &&
        TaskRewardStore.makeupCards.value >= _signinCost;
    final reference =
        'signin-${AuthStore.currentUserId ?? ''}-${AppTime.keyOf(day)}';
    return _taskRow(
      label: label,
      amount: amount,
      expected: expected,
      color: color,
      trailing: isToday && amount == 0 ? _activeSigninButton(expected) : null,
      makeupAmount: canMakeup ? expected : null,
      makeupCost: canMakeup ? _signinCost : null,
      onMakeup: canMakeup
          ? () => _makeup('signin', reference, expected, _signinCost)
          : null,
    );
  }

  /// 今日未签：右侧 2 格粉色背景可点击区（签到与任务领取同款）。
  Widget _activeSigninButton(int expected) =>
      _activeClaimButton(expected, _signin);

  /// 待领取：右侧 2 格粉色背景可点击区，背景左缘渐隐虚化（透明粉→实粉），
  /// 白色 N 右对齐、垂直居中同标题，无加号。签到与任务领取共用。
  Widget _activeClaimButton(int amount, Future<void> Function() onTap) =>
      MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: onTap,
          child: SizedBox.expand(
            child: Container(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.centerLeft,
                  end: Alignment.centerRight,
                  colors: [Color(0x00FF72B6), Palette.accent, Palette.accent],
                  stops: [0.0, 0.45, 1.0],
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.only(right: FgSpacing.gap / 2),
                child: Align(
                  alignment: Alignment.centerRight,
                  child: Text(
                    '$amount',
                    maxLines: 1,
                    marquee: false,
                    style: FgText.regular(
                      fontSize: FgType.small,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

  /// 卡 3/4 共用：游戏首发、评测——本体 + DLC 混排，从「生日快乐」起（含）
  /// 到最新的已发行活动。支持者包 DLC 排除；从上到下从新到旧。
  /// 收起取前 3，展开取范围内全部。
  /// 奖励日志 reference 用卡片真实显示名，[type] 区分首发/测评。
  /// 无日志=次要色 N（无加号）；待领取=粉色按钮；已领取=主要色 +N。
  /// [gameAmount]/[dlcAmount] 决定无日志时的本体/DLC 预期数（100/80、50/50）。
  Widget _activityCard({
    required String title,
    required String type,
    required int gameAmount,
    required int dlcAmount,
    required String emptyText,
    required String startName,
    required bool useDateBoundary,
    required bool expanded,
    required double bodyHeight,
    required double rowHeight,
    required double columnWidth,
    required int expandIndex,
  }) => ValueListenableBuilder<List<StoreProduct>>(
    valueListenable: StoreCarouselStore.searchProducts,
    builder: (context, products, _) =>
        ValueListenableBuilder<List<Map<String, dynamic>>>(
          valueListenable: TaskRewardStore.logs,
          builder: (context, logs, _) {
            final now = AppTime.businessDay();
            // 不依赖 searchProducts 传入顺序，严格按发行日期取。
            // 支持者包不参与；releaseDate 不可解析（无档期预告）不参与。
            final dated = <StoreProduct>[];
            for (final product in products) {
              if (product.isDlc && product.name == _supporterPackName) continue;
              if (AppTime.parseBusinessDate(product.releaseDate) != null) {
                dated.add(product);
              }
            }
            // release_date 线上统一 YYYY-MM-DD（业务日），只取已发行（<= 今天）。
            // 按日期降序取最新 3 个（最新在前）。
            final released =
                dated.where((p) {
                  final release = AppTime.parseBusinessDate(p.releaseDate);
                  return release != null && !release.isAfter(now);
                }).toList()
                  ..sort((a, b) => b.releaseDate.compareTo(a.releaseDate));
            // released 已是日期降序（最新在前）。
            // 游玩卡按 [startName] 的「发行日期」为边界：取发行日期 >= 该日的
            // 所有活动（含同日本体与 DLC，不受排序位置影响）。
            // 测评卡按名称位置截取：含该项及比它更新的项。
            // 起点不存在时一律返回空列表（该卡不显示），不回退成显示全部数据。
            final startIndex = released.indexWhere(
              (p) => p.name == startName,
            );
            List<StoreProduct> ranged;
            if (startIndex < 0) {
              ranged = <StoreProduct>[];
            } else if (useDateBoundary) {
              final boundary = AppTime.parseBusinessDate(
                released[startIndex].releaseDate,
              );
              ranged = boundary == null
                  ? <StoreProduct>[]
                  : released.where((p) {
                      final date = AppTime.parseBusinessDate(p.releaseDate);
                      return date != null && !date.isBefore(boundary);
                    }).toList();
            } else {
              ranged = released.take(startIndex + 1).toList();
            }
            // 收起取前 3，展开取范围内全部。
            final selected = expanded ? ranged : ranged.take(3);
            final rows = <Widget>[
              for (final product in selected)
                _activityCell(
                  product,
                  type: type,
                  reference: product.name,
                  gameAmount: gameAmount,
                  dlcAmount: dlcAmount,
                  logs: logs,
                  expanded: expanded,
                ),
            ];
            if (rows.isEmpty) {
              return _TaskCard(
                title: title,
                content: _StaticContent(emptyText),
              );
            }
            return _TaskCard(
              title: title,
              expandable: true,
              expanded: expanded,
              onToggle: () => _toggleExpanded(expandIndex),
              content: expanded
                  ? _expandedContent(rows, rowHeight, columnWidth)
                  : _taskRows(rows, rowHeight),
            );
          },
        ),
  );

  /// 卡 3：游戏首发——本体 +100 / DLC +80。
  Widget _launchCard({
    required bool expanded,
    required double bodyHeight,
    required double rowHeight,
    required double columnWidth,
  }) => _activityCard(
    title: '游玩',
    type: 'launch',
    gameAmount: _launchReward,
    dlcAmount: _launchDlcReward,
    emptyText: '暂无首发数据',
    startName: _playStartName,
    useDateBoundary: true,
    expanded: expanded,
    bodyHeight: bodyHeight,
    rowHeight: rowHeight,
    columnWidth: columnWidth,
    expandIndex: 2,
  );

  /// 卡 4：评测——本体 / DLC 均 +50，展示逻辑与游戏首发一致。
  Widget _reviewCard({
    required bool expanded,
    required double bodyHeight,
    required double rowHeight,
    required double columnWidth,
  }) => _activityCard(
    title: '测评',
    type: 'review',
    gameAmount: _reviewReward,
    dlcAmount: _reviewReward,
    emptyText: '暂无评测数据',
    startName: _activityStartName,
    useDateBoundary: false,
    expanded: expanded,
    bodyHeight: bodyHeight,
    rowHeight: rowHeight,
    columnWidth: columnWidth,
    expandIndex: 3,
  );

  /// 单个首发/评测活动/DLC 格：与评论格同款领取交互。
  /// 无日志=次要色 N（无加号）；待领取=粉色按钮；已领取=主要色 +N。
  Widget _activityCell(
    StoreProduct product, {
    required String type,
    required String reference,
    required int gameAmount,
    required int dlcAmount,
    required List<Map<String, dynamic>> logs,
    required bool expanded,
  }) {
    final row = _rewardLog(logs, type, reference);
    final claimed = row != null && _isClaimed(row);
    final expected = product.isDlc ? dlcAmount : gameAmount;
    final amount = _rewardAmount(row, expected);
    final release = AppTime.parseBusinessDate(product.releaseDate);
    final isPast = release != null && release.isBefore(AppTime.businessDay());
    final makeupCost = type == 'review'
        ? _reviewCost
        : product.isDlc
            ? _launchDlcCost
            : _launchCost;
    final canMakeup = expanded &&
        row == null &&
        isPast &&
        TaskRewardStore.makeupCards.value >= makeupCost;
    return _taskRow(
      label: _labelOf(product.name),
      amount: claimed ? amount : 0,
      expected: expected,
      color: claimed ? Palette.text : Palette.muted,
      trailing:
          row != null && !claimed
              ? _activeClaimButton(
                amount,
                () => _claim(type, reference, amount),
              )
              : null,
      makeupAmount: canMakeup ? expected : null,
      makeupCost: canMakeup ? makeupCost : null,
      onMakeup: canMakeup
          ? () => _makeup(type, reference, expected, makeupCost)
          : null,
    );
  }

  /// 卡 6：说明——一整段小字号正文，格式与动态卡正文一致：
  /// small 字号、次要色、Sarasa 固定 strut、0.6 格一行、FgText.spaced 字距、自动换行。
  /// 最多 5 行；预留完整 5 行高度并垂直居中，不足 5 行时正文在该高度内居中。
  Widget _descriptionCard() {
    const text =
        '通过完成活动与任务来争取半年终奖，使用10000猪币兑换10猪元，'
        '青铜、白银、黄金会员分别可享受5%、10%、20%的兑换折扣，'
        '会员权益的月度红包也将与半年终奖一并结算。';
    const maxLines = 5;
    // 行高保持 0.6 格（与动态卡正文一致，5 行能完整放进卡片）。
    const lineCell = 0.6;
    final lineHeight = (FgGrid.cell * lineCell) / FgType.small;
    return _TaskCard(
      title: '说明',
      verticalPadding: 0,
      content: Center(
        child: SizedBox(
          height: FgGrid.cell * lineCell * maxLines,
          child: Center(
            child: RichText(
              // 译文均已控制在 5 行内，不设 maxLines：RenderParagraph 一旦
              // 设了 maxLines 会把绘制裁到 maxLines×行高，正好切掉最后一行
              // 中文字形超出 0.6 格行盒的降部像素。去掉后字形完整绘制，
              // 5 行的预留高度与垂直居中仍由外层 SizedBox 保证。
              // 不设 forceStrutHeight：它会把每行行盒锁死在 0.6 格，
              // Sarasa 中文字形自然高度超出该行盒时降部会被 SkParagraph
              // 裁掉，最后一行底部像素被吞。保留 height 作为行距基准，
              // 让字形按自身 ascent/descent 完整绘制。
              strutStyle: StrutStyle(
                fontFamily: 'Sarasa',
                fontFamilyFallback: FgText.fallback,
                fontSize: FgType.small,
                height: lineHeight,
              ),
              text: TextSpan(
                text: FgText.spaced(I18n.tr(text)),
                style: FgText.regular(
                  fontSize: FgType.small,
                  color: Palette.muted,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 卡 5：升级活动按当前生效档位分阶段——
  /// 普通显示青铜条件与「升级为青铜会员」，青铜显示白银条件与「升级为白银会员」，
  /// 白银及以上显示黄金条件与「升级为黄金会员」。
  /// 三条统一：达标整行主要色，未达标整行次要色，不区分最新、不使用粉色。
  Widget _upgradeCard({required double rowHeight}) => ValueListenableBuilder<int>(
    valueListenable: MemberStore.checkinDays,
    builder: (context, checkinDays, _) => ValueListenableBuilder<int>(
      valueListenable: MemberStore.playCount,
      builder: (context, playCount, _) => ValueListenableBuilder<MemberTier?>(
        valueListenable: MemberStore.currentTier,
        builder: (context, tier, _) => ValueListenableBuilder<DateTime?>(
          valueListenable: MemberStore.expiresAt,
          builder: (context, expiresAt, _) {
            final effective = MemberStore.effectiveTier(tier, expiresAt);
            final target = _upgradeTargetOf(effective);
            final reached =
                MemberStore.rankOf(effective) >= MemberStore.rankOf(target);
            return _TaskCard(
              title: '升级',
              content: _taskRows([
                _progressRow('签到天数', checkinDays, _checkinTargetOf(target)),
                _progressRow('游玩局数', playCount, _playTargetOf(target)),
                _progressRow(
                  I18n.trData('升级为${_memberNameOf(target)}会员', [
                    _memberNameOf(target),
                  ]),
                  reached ? 1 : 0,
                  1,
                ),
              ], rowHeight),
            );
          },
        ),
      ),
    ),
  );

  /// 普通 → 青铜；青铜 → 白银；白银及以上 → 黄金。
  static MemberTier _upgradeTargetOf(MemberTier? effective) {
    final rank = MemberStore.rankOf(effective);
    if (rank >= 2) return MemberTier.gold;
    if (rank == 1) return MemberTier.silver;
    return MemberTier.bronze;
  }

  static int _checkinTargetOf(MemberTier tier) => switch (tier) {
    MemberTier.bronze => _bronzeCheckinTarget,
    MemberTier.silver => _silverCheckinTarget,
    MemberTier.gold => _goldCheckinTarget,
  };

  static int _playTargetOf(MemberTier tier) => switch (tier) {
    MemberTier.bronze => _bronzePlayTarget,
    MemberTier.silver => _silverPlayTarget,
    MemberTier.gold => _goldPlayTarget,
  };

  static String _memberNameOf(MemberTier tier) => switch (tier) {
    MemberTier.bronze => '青铜',
    MemberTier.silver => '白银',
    MemberTier.gold => '黄金',
  };

  /// 进度横条：未达标整行次要色；已达标整行主要色。
  /// 右侧显示封顶后的 x/N。
  Widget _progressRow(String label, int current, int target) {
    final reached = current >= target;
    final shown = reached ? target : (current < 0 ? 0 : current);
    final color = reached ? Palette.text : Palette.muted;
    return _taskRow(
      label: label,
      amount: 0,
      color: color,
      trailing: _progressTrailing(shown, target, color),
    );
  }

  Widget _progressTrailing(int current, int target, Color color) => Padding(
    padding: const EdgeInsets.only(right: FgSpacing.gap / 2),
    child: Align(
      alignment: Alignment.centerRight,
      child: Text(
        '$current/$target',
        maxLines: 1,
        marquee: false,
        style: FgText.regular(fontSize: FgType.small, color: color),
      ),
    ),
  );

  /// 行卡片纵向堆叠：上下间距由外层 _TaskCard 的 1 间距 padding 提供，
  /// 行之间固定 0.2 格，每行固定收起态行高（与展开态任务条完全同尺寸）。
  /// 禁止均分思想：不足 3 条时保持原行高，剩余槽位空着，不拉伸已有行。
  Widget _taskRows(List<Widget> rows, double rowHeight) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (var i = 0; i < rows.length; i++) ...[
        if (i > 0) SizedBox(height: _taskRowGap),
        SizedBox(height: rowHeight, child: rows[i]),
      ],
    ],
  );

  /// 展开态任务条：宽高都与收起态完全一致（不变长也不变粗），每列固定 10 条，
  /// 列间 1 间距，整行横向滚动查看所有列。
  Widget _taskColumns(
    List<Widget> rows,
    double rowHeight,
    double columnWidth,
  ) {
    if (rows.isEmpty) return const _StaticContent('');
    const perColumn = _rowsPerExpandedColumn;
    final columns = <Widget>[];
    for (var start = 0; start < rows.length; start += perColumn) {
      final slice = rows.skip(start).take(perColumn).toList();
      columns.add(
        SizedBox(
          width: columnWidth,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < slice.length; i++) ...[
                if (i > 0) SizedBox(height: _taskRowGap),
                SizedBox(height: rowHeight, child: slice[i]),
              ],
            ],
          ),
        ),
      );
    }
    return FgScrollFade(
      controller: _expandedScroll,
      direction: Axis.horizontal,
      builder: (scrollController) => Listener(
        // 鼠标滚轮的 dy 默认不会驱动横向 Scrollable，在这里映射成平滑横滚。
        onPointerSignal: _onExpandedWheel,
        child: SingleChildScrollView(
          controller: scrollController,
          scrollDirection: Axis.horizontal,
          physics: const FgScrollPhysics(),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < columns.length; i++) ...[
                if (i > 0) const SizedBox(width: FgSpacing.gap),
                columns[i],
              ],
            ],
          ),
        ),
      ),
    );
  }

  /// 展开态内容：上方是可横滚的任务列，底部留 1 格给补签卡货币区
  /// （指示条压在卡片最下面 0.5 格间距内，与货币区不重叠）。
  Widget _expandedContent(
    List<Widget> rows,
    double rowHeight,
    double columnWidth, {
    bool showStreak = false,
  }) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Expanded(child: _taskColumns(rows, rowHeight, columnWidth)),
      // 货币区相对整张大卡片居中，而非右侧内容区：内容区左侧是竖排标题+间距，
      // 右侧补 (1 格标题 + 1 间距) 的 padding 后，Center 会左移半个标题宽度。
      Padding(
        padding: const EdgeInsets.only(right: FgGrid.cell + FgSpacing.gap),
        child: SizedBox(
          height: FgGrid.cell,
          child: _MakeupCurrency(showStreak: showStreak),
        ),
      ),
    ],
  );

  /// 单个自适应高度任务行卡片：宽度撑满、左右内边距为当前卡片间间距；
  /// 左侧文字单行省略并垂直居中，最右 2 格：已完成 +N、未完成 N（无加号）、
  /// 升级活动 x/N（今日未签为可点击区）。字号与右留白与原来一致。
  Widget _taskRow({
    required String label,
    required int amount,
    int? expected,
    required Color color,
    Widget? trailing,
    int? makeupAmount,
    int? makeupCost,
    Future<void> Function()? onMakeup,
  }) => Container(
    // 右侧不内边距：让最右 2 格的结果区贴到卡片右边缘；
    // 左侧只留半间距，行卡片圆角裁剪与结果区右缘一致。
    padding: const EdgeInsets.only(left: FgSpacing.gap / 2),
    decoration: BoxDecoration(
      color: Palette.chatWhiteGlass,
      borderRadius: BorderRadius.circular(radius),
    ),
    clipBehavior: Clip.antiAlias,
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          // Column 的 stretch 给 Text 紧的宽度约束（跑马灯才能测到有限宽度，
          // 过长时省略号 + Windows 悬停横向滚动）；mainAxis.center 让活动名
          // 单行文本在行卡片内垂直居中，不再贴顶。
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                label,
                maxLines: 1,
                style: FgText.regular(fontSize: FgType.small, color: color),
              ),
            ],
          ),
        ),
        // 标题与结果区之间的分割线：占 1 间距带宽，线画在其中点，区分两区。
        const VerticalDivider(
          width: FgSpacing.gap,
          thickness: 1,
          color: Color(0x38FFFFFF),
        ),
        SizedBox(
          width: FgGrid.cell * 2,
          child: onMakeup != null && makeupAmount != null && makeupCost != null
              ? _MakeupHoverArea(
                cost: makeupCost,
                onTap: onMakeup,
                child:
                    trailing ??
                    _plainTrailing(amount, expected, color),
              )
              : trailing ?? _plainTrailing(amount, expected, color),
        ),
      ],
    ),
  );

  /// 无按钮时的普通奖励区：右侧数字，已领取带 + 号。
  Widget _plainTrailing(int amount, int? expected, Color color) => Padding(
    padding: const EdgeInsets.only(right: FgSpacing.gap / 2),
    child: Align(
      alignment: Alignment.centerRight,
      child: Text(
        amount > 0 ? '+$amount' : '${expected ?? 0}',
        maxLines: 1,
        marquee: false,
        style: FgText.regular(fontSize: FgType.small, color: color),
      ),
    ),
  );

  static String _labelOf(String text) => text.isEmpty ? '—' : text;
}

/// 单张任务卡：左侧竖排标题（1 格宽、垂直居中）+ 1 间距 + 内容区。
/// 可展开卡在卡片最下面的 0.5 格间距内叠一条指示条（同商品详情页评论卡）。
class _TaskCard extends StatelessWidget {
  const _TaskCard({
    required this.title,
    required this.content,
    this.verticalPadding = FgSpacing.gap,
    this.expandable = false,
    this.expanded = false,
    this.onToggle,
  });

  final String title;
  final Widget content;

  /// 卡片上下内边距，默认 1 间距；说明卡传 0 让 5 行正文贴满卡片高度。
  final double verticalPadding;

  /// 是否可展开、是否处于展开态、点击指示条回调。
  final bool expandable;
  final bool expanded;
  final VoidCallback? onToggle;

  @override
  Widget build(BuildContext context) {
    final body = Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 竖排标题：占 1 格宽，整列在卡片内垂直居中。卡片尺寸补间时
        // Center 会带着标题平滑移动到展开后的垂直居中位置。
        SizedBox(width: FgGrid.cell, child: _VerticalTitle(title)),
        const SizedBox(width: FgSpacing.gap),
        Expanded(child: content),
      ],
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Stack(
        children: [
          Positioned.fill(
            child: Container(
              color: Palette.chatWhiteGlass,
              padding: EdgeInsets.symmetric(
                vertical: verticalPadding,
                horizontal: FgSpacing.gap,
              ),
              child: body,
            ),
          ),
          // 指示条：整个底部 0.5 格间距为热区，胶囊在其中居中。
          if (expandable && onToggle != null)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: FgSpacing.gap,
              child: _TaskHint(expanded: expanded, onTap: onToggle!),
            ),
        ],
      ),
    );
  }
}

/// 任务卡底部指示条：与商品详情页评论卡 / 日程卡同款，整条底部间距为热区，
/// hover 变粉、点击切换展开/收起，胶囊在横条中居中。
class _TaskHint extends StatefulWidget {
  const _TaskHint({required this.expanded, required this.onTap});

  final bool expanded;
  final VoidCallback onTap;

  @override
  State<_TaskHint> createState() => _TaskHintState();
}

class _TaskHintState extends State<_TaskHint> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    const height = FgGrid.cell * 0.1;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: Center(
          child: AnimatedContainer(
            duration: FgMotion.of(150),
            curve: Curves.easeOutCubic,
            width: widget.expanded ? FgGrid.cell * 3 : FgGrid.cell * 2,
            height: height,
            decoration: BoxDecoration(
              color: _hovered ? Palette.accent : Palette.muted,
              borderRadius: BorderRadius.circular(height / 2),
            ),
          ),
        ),
      ),
    );
  }
}

/// 任务奖励区悬停补签：不悬停时保持原有数字/领取按钮，鼠标移到右侧奖励区时
/// 换成登录绿按钮（与签到按钮同款，仅换颜色），按钮显示 -N（N 为预计消耗卡数）。
class _MakeupHoverArea extends StatefulWidget {
  const _MakeupHoverArea({
    required this.cost,
    required this.onTap,
    required this.child,
  });

  /// 预计消耗的补签卡数，悬停按钮显示为 -N。
  final int cost;
  final Future<void> Function() onTap;
  final Widget child;

  @override
  State<_MakeupHoverArea> createState() => _MakeupHoverAreaState();
}

class _MakeupHoverAreaState extends State<_MakeupHoverArea> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) => MouseRegion(
    cursor: SystemMouseCursors.click,
    onEnter: (_) => setState(() => _hover = true),
    onExit: (_) => setState(() => _hover = false),
    child: GestureDetector(
      onTap: _hover ? () => widget.onTap() : null,
      child: SizedBox.expand(
        child: _hover ? _button(widget.cost) : widget.child,
      ),
    ),
  );

  Widget _button(int cost) => Container(
    decoration: const BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.centerLeft,
        end: Alignment.centerRight,
        colors: [Color(0x003BE86E), Palette.online, Palette.online],
        stops: [0.0, 0.45, 1.0],
      ),
    ),
    child: Padding(
      padding: const EdgeInsets.only(right: FgSpacing.gap / 2),
      child: Align(
        alignment: Alignment.centerRight,
        child: Text(
          '-$cost',
          maxLines: 1,
          marquee: false,
          style: FgText.regular(fontSize: FgType.small, color: Colors.white),
        ),
      ),
    ),
  );
}

/// 展开卡底部货币区：1 格高，补签卡图标高度 1 格，右侧小字号计数垂直居中。
/// 图标与计数之间 0.25 格，与邮箱附件的图标+数字间距完全一致。
class _MakeupCurrency extends StatefulWidget {
  const _MakeupCurrency({this.showStreak = false});

  /// 仅签到卡展开时在补签卡行右对齐显示「最近连续签到天数」。
  final bool showStreak;

  @override
  State<_MakeupCurrency> createState() => _MakeupCurrencyState();
}

class _MakeupCurrencyState extends State<_MakeupCurrency> {
  late final String? _path = _resolveIcon();

  String? _resolveIcon() {
    for (final dir in CurrencyAssets.searchDirs) {
      for (final ext in CurrencyAssets.extensions) {
        final path = '$dir\\buqian.$ext';
        if (File(path).existsSync()) return path;
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
    valueListenable: TaskRewardStore.makeupCards,
    builder: (context, count, _) => ValueListenableBuilder<int>(
      valueListenable: TaskRewardStore.streakDays,
      builder: (context, streak, _) => Stack(
        alignment: Alignment.center,
        children: [
          Center(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                SizedBox(
                  width: FgGrid.cell,
                  height: FgGrid.cell,
                  child: _path == null
                      ? _placeholder()
                      : Image.file(
                        File(_path),
                        width: FgGrid.cell,
                        height: FgGrid.cell,
                        fit: BoxFit.contain,
                        filterQuality: FilterQuality.high,
                        gaplessPlayback: true,
                        errorBuilder: (_, _, _) => _placeholder(),
                      ),
                ),
                const SizedBox(width: FgGrid.cell / 4),
                Text(
                  '$count',
                  translate: false,
                  style: FgText.regular(
                    fontSize: FgType.small,
                    color: Palette.text,
                  ),
                ),
              ],
            ),
          ),
          if (widget.showStreak)
            Align(
              alignment: Alignment.centerRight,
              child: Text(
                I18n.tr('最近连续签到天数：$streak'),
                translate: false,
                maxLines: 1,
                style: FgText.regular(
                  fontSize: FgType.small,
                  color: Palette.muted,
                ),
              ),
            ),
        ],
      ),
    ),
  );

  Widget _placeholder() => Center(
    child: Text(
      '补',
      translate: false,
      style: FgText.regular(fontSize: FgType.small, color: Palette.online),
    ),
  );
}

/// 竖排标题：CJK 逐字从上到下；字母型语言整词横排后整体旋转 180 度
///（从右往左读，quarterTurns=3），保持固定字号不缩放。
class _VerticalTitle extends StatelessWidget {
  const _VerticalTitle(this.text);

  final String text;

  static final RegExp _cjk = RegExp(
    r'[\u4e00-\u9fff\u3040-\u30ff\uac00-\ud7af]',
  );

  @override
  Widget build(BuildContext context) {
    final label = I18n.tr(text);
    final style = FgText.regular(fontSize: FgType.medium, color: Palette.text);

    // 字母型语言按整词横排后整体旋转 180 度（在当前 90 度基础上再转半圈），
    // 绝不拆成一字母一行；译文本身已简化到短词，固定字号无需缩放。
    if (!_cjk.hasMatch(label)) {
      return Center(
        child: RotatedBox(
          quarterTurns: 3,
          child: Text(
            label,
            maxLines: 1,
            // 不换行才能让 Text 用固有宽度布局；否则它会撑满可用高度，
            // 旋转后只露出前半段并整体偏下（法语标题曾因此不在卡片中居中）。
            softWrap: false,
            marquee: false,
            style: style,
          ),
        ),
      );
    }

    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final ch in label.split(''))
            SizedBox(
              height: FgGrid.cell * 0.75,
              child: Center(
                child: Text(
                  ch,
                  maxLines: 1,
                  marquee: false,
                  strutStyle: const StrutStyle(
                    fontSize: FgType.medium,
                    height: 1,
                    forceStrutHeight: true,
                  ),
                  style: style,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _StaticContent extends StatelessWidget {
  const _StaticContent(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Center(
    child: Text(
      text,
      maxLines: 1,
      marquee: false,
      textAlign: TextAlign.center,
      style: FgText.regular(fontSize: FgType.small, color: Palette.muted),
    ),
  );
}
