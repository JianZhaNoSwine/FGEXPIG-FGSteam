import '../account/auth_store.dart';
import '../account/member_store.dart';
import '../activities/dynamic_store.dart';
import '../activities/store_carousel_store.dart'
    show StoreCarouselStore, StoreProduct;
import '../activities/task_reward_store.dart';
import '../help/app_time.dart';
import '../i18n/i18n.dart';
import '../theme/fg_ui.dart';
import '../theme/grid.dart';
import '../theme/palette.dart';
import '../theme/spacing.dart';
import '../theme/typography.dart';
import 'app_toast.dart';

/// 社区「任务与奖励」页：6 个等宽等高玻璃卡片，一行 2 个共 3 行均分所有区域。
/// 顶部 1 间距、卡片之间横纵各 1 间距；每卡竖排标题 + 3 个等高横条，
/// 全部小字号。横条左侧标题、右侧已完成 +N、未完成 N（无加号）或 x/N；
/// 六张卡统一配色规则：未完成整行次要色，已完成整行主要色，不区分最新、不使用粉色。
class CommunityTaskPage extends StatefulWidget {
  const CommunityTaskPage({super.key});

  @override
  State<CommunityTaskPage> createState() => _CommunityTaskPageState();
}

class _CommunityTaskPageState extends State<CommunityTaskPage> {
  /// 签到小卡圆角：与商店商品卡图片 ClipRRect 圆角一致（4）。
  static const double radius = 4;
  static const int _columns = 2;
  static const int _rows = 3;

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

  /// 支持者包 DLC 不参与首发奖励展示。
  static const String _supporterPackName = '支持者包';

  @override
  void initState() {
    super.initState();
    TaskRewardStore.load();
    MemberStore.load();
    DynamicStore.loadLatest(3);
  }

  /// 帖子是否已完成评论奖励发放：reference 精确为 comment-<帖子id>。
  static bool _commentRewarded(List<Map<String, dynamic>> logs, int postId) =>
      logs.any(
        (row) =>
            '${row['type']}' == 'comment' &&
            '${row['reference'] ?? ''}' == 'comment-$postId',
      );

  /// 活动/DLC 是否已完成某类奖励发放（首发 / 评测共用）。
  /// 本体 reference=`<type>-<活动id>`；DLC reference=`<type>-dlc-<商品id>`：
  /// launch → `launch-<id>` / `launch-dlc-<shopItemId>`；
  /// review → `review-<id>` / `review-dlc-<shopItemId>`。
  static bool _activityRewarded(
    List<Map<String, dynamic>> logs,
    StoreProduct product,
    String type,
  ) {
    final reference = product.isDlc
        ? '$type-dlc-${product.shopItemId}'
        : '$type-${product.id}';
    return logs.any(
      (row) =>
          '${row['type']}' == type && '${row['reference'] ?? ''}' == reference,
    );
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

  @override
  Widget build(BuildContext context) {
    final cards = <Widget>[
      _signinCard(),
      _commentRewardCard(),
      _launchCard(),
      _reviewCard(),
      _upgradeCard(),
      _specialEventCard(),
    ];
    return Padding(
      padding: const EdgeInsets.only(top: FgSpacing.gap),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var r = 0; r < _rows; r++) ...[
            if (r > 0) const SizedBox(height: FgSpacing.gap),
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var c = 0; c < _columns; c++) ...[
                    if (c > 0) const SizedBox(width: FgSpacing.gap),
                    Expanded(child: cards[r * _columns + c]),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// 卡 1：标题下 3 张签到卡（前天 / 昨天 / 今天，今天在最后 1 张）。
  /// 每张第 1 行「x月x日 周几」，第 2 行 +N；今日未签整行次要色且右侧可点击。
  /// 同时监听会员档位：今日未签按等级显示预计可签猪币数。
  Widget _signinCard() => ValueListenableBuilder<Map<DateTime, int>>(
    valueListenable: TaskRewardStore.signins,
    builder: (context, signins, _) => ValueListenableBuilder<MemberTier?>(
      valueListenable: MemberStore.currentTier,
      builder: (context, tier, _) {
        final today = AppTime.businessDay();
        final days = <DateTime>[
          today.subtract(const Duration(days: 2)),
          today.subtract(const Duration(days: 1)),
          today,
        ];
        final expected = _expectedSigninAmount();
        return _TaskCard(
          title: '每日签到',
          content: _taskRows([
            for (final day in days) _signinCell(day, signins, today, expected),
          ]),
        );
      },
    ),
  );

  /// 卡 2：评论与回复——3 个全站最新动态帖格子（每格 2 行：标题 / +N）。
  /// 从左到右为从旧到新（最新在最右）。
  /// 奖励由运营手工插入日志发放（reference=comment-<帖子id>），无按钮。
  /// 未完成=次要色 20（无加号）；已完成=主要色 +20，不区分最新。
  Widget _commentRewardCard() => ValueListenableBuilder<List<DynamicItem>>(
    valueListenable: DynamicStore.latestItems,
    builder: (context, posts, _) =>
        ValueListenableBuilder<List<Map<String, dynamic>>>(
          valueListenable: TaskRewardStore.logs,
          builder: (context, logs, _) {
            // posts 为新→旧；反转后从左到右为从旧到新，最新落在最右格。
            final rows = posts.take(3).toList().reversed.toList();
            if (rows.isEmpty) {
              return const _TaskCard(
                title: '动态评论',
                content: _StaticContent('暂无评论与回复数据'),
              );
            }
            return _TaskCard(
              title: '动态评论',
              content: _taskRows([
                for (final post in rows) _commentCell(post, logs),
              ]),
            );
          },
        ),
  );

  /// 单个评论帖格子：未完成次要色 20（无加号），已完成主要色 +20。
  Widget _commentCell(DynamicItem post, List<Map<String, dynamic>> logs) {
    final rewarded = _commentRewarded(logs, post.postId);
    final color = rewarded ? Palette.text : Palette.muted;
    return _taskRow(
      label: post.title,
      amount: rewarded ? _commentReward : 0,
      expected: _commentReward,
      color: color,
    );
  }

  /// 单张签到卡：左侧「yyyy-MM-dd 周几」，右侧 2 格已签 +N。
  /// 已签整行主要色，未签整行次要色并显示 N（按会员等级，无加号）。
  /// 今日未签右侧 2 格是粉色可点击按钮（左缘渐隐虚化），同样显示 N。
  Widget _signinCell(
    DateTime day,
    Map<DateTime, int> signins,
    DateTime today,
    int expected,
  ) {
    final isToday = day == today;
    final amount = signins[day] ?? 0;
    const weekdays = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
    final datePart =
        '${day.year}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}';
    final label = '$datePart ${I18n.tr(weekdays[day.weekday - 1])}';
    final color = amount == 0 ? Palette.muted : Palette.text;
    return _taskRow(
      label: label,
      amount: amount,
      expected: expected,
      color: color,
      trailing: isToday && amount == 0 ? _activeSigninButton(expected) : null,
    );
  }

  /// 今日未签：右侧 2 格粉色背景可点击区，背景左缘渐隐虚化（透明粉→实粉），
  /// 白色 N（按会员等级）右对齐、垂直居中同标题，无加号。
  Widget _activeSigninButton(int expected) => MouseRegion(
    cursor: SystemMouseCursors.click,
    child: GestureDetector(
      onTap: _signin,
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
                '$expected',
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

  /// 卡 3/4 共用：游戏首发、评测——本体 + DLC 混排取最新 3 个已发行活动，
  /// 共最多 3 格。支持者包 DLC 排除；从左到右从旧到新，最右为最新已发行。
  /// 奖励运营手工插入，无按钮：未完成=次要色 N（无加号）；
  /// 已完成=主要色 +N，不区分最新。
  /// [type] 决定日志匹配前缀：`<type>-<活动id>` / `<type>-dlc-<商品id>`；
  /// [gameAmount]/[dlcAmount] 决定本体/DLC 奖励数（首发 100/80，评测 50/50）。
  Widget _activityCard({
    required String title,
    required String type,
    required int gameAmount,
    required int dlcAmount,
    required String emptyText,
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
            // 从左到右从旧到新：released[2] → released[1] → released[0]（最新）。
            final rows = released.take(3).toList().reversed.toList();
            if (rows.isEmpty) {
              return _TaskCard(
                title: title,
                content: _StaticContent(emptyText),
              );
            }
            return _TaskCard(
              title: title,
              content: _taskRows([
                for (final product in rows)
                  _activityCell(
                    product,
                    type: type,
                    gameAmount: gameAmount,
                    dlcAmount: dlcAmount,
                    logs: logs,
                  ),
              ]),
            );
          },
        ),
  );

  /// 卡 3：游戏首发——本体 +100 / DLC +80。
  Widget _launchCard() => _activityCard(
    title: '深度首发',
    type: 'launch',
    gameAmount: _launchReward,
    dlcAmount: _launchDlcReward,
    emptyText: '暂无首发数据',
  );

  /// 卡 4：评测——本体 / DLC 均 +50，展示逻辑与游戏首发一致。
  Widget _reviewCard() => _activityCard(
    title: '优秀测评',
    type: 'review',
    gameAmount: _reviewReward,
    dlcAmount: _reviewReward,
    emptyText: '暂无评测数据',
  );

  /// 单个首发/评测活动/DLC 格：与普通奖励格同款。
  /// 未完成=次要色 N（无加号）；已完成=主要色 +N，不区分最新。
  Widget _activityCell(
    StoreProduct product, {
    required String type,
    required int gameAmount,
    required int dlcAmount,
    required List<Map<String, dynamic>> logs,
  }) {
    final rewarded = _activityRewarded(logs, product, type);
    final amount = product.isDlc ? dlcAmount : gameAmount;
    final shown = rewarded ? amount : 0;
    final color = rewarded ? Palette.text : Palette.muted;
    return _taskRow(
      label: _labelOf(product.name),
      amount: shown,
      expected: amount,
      color: color,
    );
  }

  /// 卡 5：升级活动按当前生效档位分阶段——
  /// 普通显示青铜条件与「升级为青铜会员」，青铜显示白银条件与「升级为白银会员」，
  /// 白银及以上显示黄金条件与「升级为黄金会员」。
  /// 三条统一：达标整行主要色，未达标整行次要色，不区分最新、不使用粉色。
  Widget _upgradeCard() => ValueListenableBuilder<int>(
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
              title: '升级活动',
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
              ]),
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

  /// 卡 6：特殊活动进行情况（服务端运营手工维护）。
  /// 与其他任务卡一致：3 横条，每行为「标题 | 分割线 | +N」；
  /// 不足 3 条时空行隐藏但仍占位（保持 3 等分高度）。
  Widget _specialEventCard() =>
      ValueListenableBuilder<List<Map<String, dynamic>>>(
        valueListenable: TaskRewardStore.events,
        builder: (context, events, _) =>
            ValueListenableBuilder<List<Map<String, dynamic>>>(
              valueListenable: TaskRewardStore.logs,
              builder: (context, logs, _) {
                if (events.isEmpty) {
                  return const _TaskCard(
                    title: '特殊活动',
                    content: _StaticContent('暂无进行中的特殊活动'),
                  );
                }
                final shown = events.take(3).toList();
                return _TaskCard(
                  title: '特殊活动',
                  content: _taskRows([
                    for (var i = 0; i < 3; i++)
                      if (i < shown.length)
                        _specialEventCell(shown[i], logs)
                      else
                        // 不足 3 条：隐藏但占位（Expanded 仍分配等高）。
                        const Opacity(opacity: 0, child: SizedBox.expand()),
                  ]),
                );
              },
            ),
      );

  /// 特殊活动奖励是否发放：reference 为 `special-<事件id>` 或
  /// `special-<事件id>-<用户id>`（后者兼容运营手工插入的带用户名格式）。
  /// 已发放返回日志中的金额，否则 0。
  static int _specialRewardAmount(
    List<Map<String, dynamic>> logs,
    Object? eventId,
  ) {
    final id = '$eventId';
    for (final row in logs) {
      if ('${row['type']}' != 'special') continue;
      final ref = '${row['reference'] ?? ''}';
      if (ref == 'special-$id' || ref.startsWith('special-$id-')) {
        final amount = row['amount'];
        return amount is num ? amount.round() : int.tryParse('$amount') ?? 0;
      }
    }
    return 0;
  }

  /// 特殊活动未完成时的展示值：运营在 description 中写「赢500猪币」，取猪币前的数字；
  /// 未写时按 0 展示，不额外造数。
  static int _expectedSpecialAmount(Map<String, dynamic> event) {
    final match = RegExp(r'(\d+)\s*猪币')
        .firstMatch('${event['description'] ?? ''}');
    return match == null ? 0 : int.tryParse(match.group(1) ?? '') ?? 0;
  }

  /// 特殊活动行：与其他卡片同款（标题 + 分割线 + +N）。
  /// 已完成整行主要色 +N，未完成整行次要色 N（无加号）；不区分最新、不显粉色。
  Widget _specialEventCell(
    Map<String, dynamic> event,
    List<Map<String, dynamic>> logs,
  ) {
    final amount = _specialRewardAmount(logs, event['id']);
    final color = amount == 0 ? Palette.muted : Palette.text;
    return _taskRow(
      label: _labelOf('${event['title'] ?? ''}'),
      amount: amount,
      expected: _expectedSpecialAmount(event),
      color: color,
    );
  }

  /// 3 个等高行卡片纵向堆叠：上下间距由外层 _TaskCard 的 1 间距 padding 提供，
  /// 行之间固定 0.2 格，剩余高度由 3 个 Expanded 平分（高自适应）。
  Widget _taskRows(List<Widget> rows) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (var i = 0; i < rows.length; i++) ...[
        if (i > 0) const SizedBox(height: FgGrid.cell * 0.2),
        Expanded(child: rows[i]),
      ],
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
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(
              label,
              maxLines: 1,
              marquee: false,
              style: FgText.regular(fontSize: FgType.small, color: color),
            ),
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
          child:
              trailing ??
              Padding(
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
              ),
        ),
      ],
    ),
  );

  static String _labelOf(String text) => text.isEmpty ? '—' : text;
}

/// 单张任务卡：左侧竖排标题（1 格宽、垂直居中）+ 1 间距 + 内容区。
class _TaskCard extends StatelessWidget {
  const _TaskCard({required this.title, required this.content});

  final String title;
  final Widget content;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(12),
    child: Container(
      color: Palette.chatWhiteGlass,
      padding: const EdgeInsets.all(FgSpacing.gap),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 竖排标题：占 1 格宽，整列在卡片内垂直居中。
          SizedBox(width: FgGrid.cell, child: _VerticalTitle(title)),
          const SizedBox(width: FgSpacing.gap),
          Expanded(child: content),
        ],
      ),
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
    final style = FgText.regular(fontSize: FgType.small, color: Palette.text);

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
              height: FgGrid.cell * 0.6,
              child: Center(
                child: Text(
                  ch,
                  maxLines: 1,
                  marquee: false,
                  strutStyle: const StrutStyle(
                    fontSize: FgType.small,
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
