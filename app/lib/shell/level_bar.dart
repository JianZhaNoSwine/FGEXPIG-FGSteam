import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../theme/fg_ui.dart';

import '../account/account_avatar.dart';
import '../account/auth_store.dart';
import '../account/friend_store.dart';
import '../account/presence_store.dart';
import '../i18n/i18n.dart';
import '../account/chat_store.dart';
import '../net/realtime_client.dart';
import '../account/chat_moderation_store.dart';
import '../account/chat_profanity.dart';
import '../account/title_store.dart';
import '../level/level_store.dart';
import '../local_settings.dart';
import '../theme/fade_edge.dart';
import '../theme/emoji_name.dart';
import '../theme/grid.dart';
import '../theme/palette.dart';
import '../theme/scroll_behavior.dart';
import '../theme/spacing.dart';
import '../theme/typography.dart';
import '../theme/motion.dart';
import 'app_toast.dart';
import 'dock_detail_state.dart';
import 'dynamic_card.dart';
import 'glass_button.dart';

/// 内容区右侧的满高度好友卡：宽 8.5 格，液态玻璃圆角矩形，右对齐。
///
/// 数据来自云端只读 RPC friend_list（FriendStore）：第一项是自己，其下一条
/// 分割线（1 间距高、横跨内容区全宽），其余为全部账户按状态/会员等级/昵称排序。
/// 每项占 1.5 格垂直居中 = 左 1.2 格圆形头像 + 1 间距 + 右侧 0.9 格高的
/// 名字（小字号/主要色）左上、称号（极小字号/次要色）左下，项间无间距。
/// 列表平滑滚动 + 边界渐隐：只按该项是否完整显示判断——中间滚动两侧一直
/// 虚化，滚到顶/底两端时按实际像素位置检测该项是否完整显示决定虚化。
///
/// 卡片高度由外部定位的 top/bottom 决定；上下内边距各 1 间距，
/// 连同分割行共 3 间距。
class FriendCard extends StatefulWidget {
  const FriendCard({super.key, required this.contentWidth});

  /// 展开态卡片宽 8.5 格；高度由外部定位（top/bottom）决定。
  static const double width = FgGrid.cell * 8.5;

  /// 收起宽 2 格：只保留一列头像。卡片右对齐，故从左侧平滑收窄。
  static const double collapsedWidth = FgGrid.cell * 2;

  /// 收起状态：仅自己的头像可点击切换；AppShell 与本卡片共同监听。
  /// 初始值来自本地偏好（不进数据库），最大化期间保留该值不被改写。
  static final ValueNotifier<bool> collapsed = ValueNotifier<bool>(
    LocalSettings.friendCollapsed,
  );

  /// 切换收起 / 展开；收到最小态时退出称号列表。
  static void toggleCollapsed() {
    collapsed.value = !collapsed.value;
    LocalSettings.saveFriendCollapsed(collapsed.value);
    if (collapsed.value) showingTitles.value = false;
    // 非最大化态不保留会话对象；回到最大化时从「从左边选择对话」重新开始。
    selectedUserId.value = null;
  }

  /// 从任意状态直接收到最小态（最大化时点自己头像走这里）。
  /// 必须先关最大化，否则外层宽度仍按最大化算，只剩头像列留在宽卡里。
  static void collapseToMin() {
    showingTitles.value = false;
    if (maximized.value) unfreezeOnRestore();
    maximized.value = false;
    selectedUserId.value = null;
    collapsed.value = true;
    LocalSettings.saveFriendCollapsed(true);
  }

  /// 退出最大化：按本地偏好还原为展开或收起（不是强制展开）。
  /// 商店页被挤出后点卡片回来也走这里。
  static void restoreFromMaximized() {
    if (!maximized.value) return;
    unfreezeOnRestore();
    collapsed.value = LocalSettings.friendCollapsed;
    maximized.value = false;
    selectedUserId.value = null;
  }

  /// 分割线下方是否显示称号列表（而不是好友列表）。
  /// 只在展开/最大化时可进入；收起态自己头像仍只负责折叠。
  static final ValueNotifier<bool> showingTitles = ValueNotifier<bool>(false);

  static void closeTitles() => showingTitles.value = false;

  /// 点自己所在项：展开态原地打开称号列表；最大化态先缩回展开再打开。
  /// 已打开时再点一次回到好友列表。头像区域的折叠由 _SelfAvatarToggle 单独处理。
  static void openTitles() {
    if (collapsed.value) return;
    if (maximized.value) {
      restoreFromMaximized();
      // 打开称号列表必然是展开态，更新为最后一次实际使用的形态。
      collapsed.value = false;
      LocalSettings.saveFriendCollapsed(false);
    } else if (showingTitles.value) {
      showingTitles.value = false;
      return;
    }
    showingTitles.value = true;
    unawaited(TitleStore.load());
  }

  /// 最大化状态：卡片向左扩到距左侧动态卡（收起态）1 间距处，内部 2 列布局。
  /// 与 [DynamicCard.expanded] 互斥——两者同一时刻只能开一个。
  static final ValueNotifier<bool> maximized = ValueNotifier<bool>(false);

  /// 最大化期间冻结的好友顺序（其余好友 id，不含自己）。
  /// 进入最大化时快照当前自动排序结果；最大化期间数据刷新仍实时更新，但顺序
  /// 固定不变；回到展开/收起时清空，恢复自动排序。null = 用自动排序。
  static List<String>? frozenOrder;

  /// 进入最大化：先冻结当前自动排序的顺序。
  static void _freezeOrderOnMaximize() {
    frozenOrder = FriendStore.sortedIds(FriendStore.list.value);
  }

  /// 退出最大化（回到展开/收起）：清空冻结，恢复自动排序。
  static void unfreezeOnRestore() {
    frozenOrder = null;
  }

  /// 按当前状态解析应显示的好友列表：最大化用冻结顺序，其余用自动排序。
  static List<Friend> displayFriends(List<Friend> raw) {
    final frozen = frozenOrder;
    if (maximized.value && frozen != null && raw.isNotEmpty) {
      return FriendStore.orderByIds(raw, frozen);
    }
    return FriendStore.sort(raw);
  }

  /// 当前打开会话的好友 user_id；未选中为 null（显示占位空态）。
  static final ValueNotifier<String?> selectedUserId = ValueNotifier<String?>(
    null,
  );

  /// 内容区总宽（用于计算最大化宽度 = 内容宽 - 动态卡宽 - 3 间距）。
  final double contentWidth;

  /// 最大化宽度：左边界距动态卡（收起态 8.5 格）1 间距，右边界对齐内容区右边距。
  /// 与 DynamicCard.expandedWidth 同一口径：内容宽 - 对侧卡宽 - 3 间距。
  double get maximizedWidth =>
      contentWidth - FgGrid.cell * 8.5 - 3 * FgSpacing.gap;

  /// 底部提示区高度：1 个间距（0.5 格）。
  static const double hintAreaHeight = FgSpacing.gap;
  static const double hintWidth = FgGrid.cell * 2;
  static const double hintHeight = FgGrid.cell * 0.1;

  /// 展开态第一列单位列宽（= 动态展开卡第 1 列），好友列表固定用此宽。
  static const double unitColumnWidth = FgGrid.cell * 8.5;

  /// 最大化展开 / 还原。退出时按本地偏好还原展开/收起，不改写偏好。
  static void toggleMaximized() {
    if (maximized.value) {
      restoreFromMaximized();
      return;
    }
    // 进入最大化前冻结当前自动排序顺序；最大化期间数据刷新不改顺序。
    // 不改写 collapsed：它是用户最后一次展开/收起的选择，退出最大化时原样还原。
    _freezeOrderOnMaximize();
    showingTitles.value = false;
    DynamicCard.collapse();
    DockDetailState.close();
    // 不替用户默认选人：刚进 app 或从底部指示条进入最大化时保持未选中，
    // 右侧显示「从左边选择对话」占位，由用户显式点好友开启会话。
    maximized.value = true;
  }

  /// 点击好友行：首次选中直接进入最大化聊天页；再次点同一人取消选中，
  /// 保留最大化布局但右侧回到「从左边选择对话」占位（不出现输入框）。
  /// 收起 / 展开态点击都一步到位（与动态卡点某行直接进入展开详情一致）；
  /// 底部指示条仍只在非收起态显示，收起态不会因误点指示条而最大化。
  static void selectFriend(String userId) {
    if (selectedUserId.value == userId) {
      selectedUserId.value = null;
      return;
    }
    selectedUserId.value = userId;
    // 点击进入会话即本地清角标：不等待 markRead 的网络往返，
    // 用户已经开始查看，该好友不应继续显示未读。
    FriendStore.clearUnread(userId);
    if (!maximized.value) toggleMaximized();
  }

  /// 当前选中的会话对象；未选中为 null（右侧显示占位空态，不出现输入框）。
  static String? chatTarget(List<Friend> friends) {
    final current = selectedUserId.value;
    if (current != null && friends.any((f) => f.userId == current)) {
      return current;
    }
    return null;
  }

  /// 卡片四周内边距：1 个间距。
  static const double padding = FgSpacing.gap;

  /// 卡片圆角半径。
  static const double radius = 12;

  /// 头像 1.2 x 1.2 格，圆形。
  static const double avatarSize = FgGrid.cell * 1.2;

  /// 每项占 1.5 格高，内容垂直居中；项间无间距。
  static const double itemHeight = FgGrid.cell * 1.5;

  /// 好友列表（自己以下）的跨状态滚动进度。收起/展开/最大化三态的列表
  /// 行高与列宽完全一致（1.5 格行、8.5 格单位列），因此直接按像素共享
  /// 进度即可：任一态滚动都写回这里，切换后新列表首帧从这里恢复。
  static double listScrollOffset = 0;

  /// 头像与右侧文本之间的间距；分割线距内容区左右各 1 间距。
  static const double itemGap = FgSpacing.gap;

  /// 自己与其余账户之间的分割行高度：1 间距，水平线画满内容区宽度。
  static const double dividerRowHeight = FgSpacing.gap;

  @override
  State<FriendCard> createState() => _FriendCardState();
}

/// 好友列表专用控制器：列表因状态切换卸载/重建后，新 position 从
/// [FriendCard.listScrollOffset] 恢复进度；滚动时再把最新像素写回共享值。
/// 恢复未就绪前不写，避免新 position 挂载瞬间的 0 覆盖掉真实进度。
class _FriendListController extends FgScrollController {
  _FriendListController()
    : super(restoreOffsetProvider: () => FriendCard.listScrollOffset) {
    addListener(_onScroll);
  }

  void _onScroll() {
    if (!hasClients || !didRestoreOnLayout) return;
    FriendCard.listScrollOffset = position.pixels;
  }

  @override
  void dispose() {
    removeListener(_onScroll);
    super.dispose();
  }
}

class _FriendCardState extends State<FriendCard> {
  final FgScrollController _controller = _FriendListController();
  final FgScrollController _listController = FgScrollController();
  final FgScrollController _titleController = FgScrollController();

  @override
  void dispose() {
    _controller.dispose();
    _listController.dispose();
    _titleController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: FriendCard.maximized,
      builder: (context, maximized, _) => ValueListenableBuilder<bool>(
        valueListenable: FriendCard.collapsed,
        builder: (context, collapsed, _) {
          // 聊天页可见时不给同一好友再弹新消息通知；收起/切页后自动恢复。
          final viewing = maximized
              ? FriendCard.chatTarget(FriendStore.list.value)
              : null;
          if (FriendStore.viewingPeerUserId != viewing) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) FriendStore.setViewingPeer(viewing);
            });
          }
          // 宽度由外层 AnimatedPositioned 统一过渡；这里只提供与之一致的目标宽。
          final targetWidth = maximized
              ? widget.maximizedWidth
              : (collapsed ? FriendCard.collapsedWidth : FriendCard.width);
          return SizedBox(
            width: targetWidth,
            child: AdaptiveGlass(
              shape: LiquidRoundedRectangle(borderRadius: FriendCard.radius),
              settings: kSurfaceGlassSettings,
              quality: GlassQuality.minimal,
              child: maximized
                  ? _MaximizedBody(maximizedWidth: widget.maximizedWidth)
                  : _buildListBody(collapsed),
            ),
          );
        },
      ),
    );
  }

  /// 收起 / 展开态：单列好友列表。收起态水平内边距缩到头像居中。
  /// 与动态卡一致：外层只留上下 padding，水平缩进交给每行内部，
  /// 这样 hover 高亮色才能铺满整行而不会被左右间距截断。
  Widget _buildListBody(bool collapsed) {
    final horizontalPad = collapsed
        ? (FriendCard.collapsedWidth - FriendCard.avatarSize) / 2
        : FriendCard.padding;
    return AnimatedPadding(
      duration: FgMotion.of(200),
      curve: Curves.easeOutCubic,
      padding: const EdgeInsets.symmetric(vertical: FriendCard.padding),
      child: ValueListenableBuilder<List<Friend>>(
        valueListenable: FriendStore.list,
        builder: (context, raw, _) {
          if (raw.isEmpty) {
            return Center(
              child: Text(
                '暂无好友',
                style: FgText.regular(
                  fontSize: FgType.small,
                  color: Palette.muted,
                ),
              ),
            );
          }
          // 收起/展开态：实时自动排序；最大化态由 displayFriends 用冻结顺序。
          final friends = FriendCard.displayFriends(raw);
          final hasOthers = friends.length > 1;
          // 收起/展开态不显示常驻选中（只 hover）；选中态只在最大化列表出现。
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 第一项自己：固定常驻，不参与滚动、不参与排序。
              _FriendItem(
                friend: friends[0],
                collapsed: collapsed,
                isSelf: true,
                horizontalPadding: horizontalPad,
                // 收起态自己只保留头像折叠；展开态可点整行切换称号列表。
                onTap: collapsed ? null : FriendCard.openTitles,
              ),
              if (hasOthers)
                Divider(
                  height: FriendCard.dividerRowHeight,
                  thickness: 1,
                  indent: FriendCard.padding,
                  endIndent: FriendCard.padding,
                  color: const Color(0x38FFFFFF),
                ),
              // 其余好友 / 称号列表：仅此区可滚动，等高项边界表 [0, h, 2h, ...]。
              Expanded(
                child: ValueListenableBuilder<bool>(
                  valueListenable: FriendCard.showingTitles,
                  builder: (context, showingTitles, _) => showingTitles
                      ? _TitleList(controller: _titleController)
                      : _animatedFriendList(
                          sorted: friends,
                          controller: _controller,
                          collapsed: collapsed,
                          horizontalPad: horizontalPad,
                          withSelection: false,
                          selectedUserId: null,
                        ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// 其余好友的动画列表：Stack + AnimatedPositioned，以 userId 为稳定 key，
/// 排序变化时各项平滑滑到新位置；滚动与上下虚化沿用全局 FgItemFadeScroll。
/// [sorted] 为已解析好的显示列表（[0] 是自己），只渲染其后的好友。
Widget _animatedFriendList({
  required List<Friend> sorted,
  required FgScrollController controller,
  required bool collapsed,
  required double horizontalPad,
  required bool withSelection,
  required String? selectedUserId,
}) {
  final others = sorted.length > 1 ? sorted.sublist(1) : const <Friend>[];
  if (others.isEmpty) return const SizedBox.shrink();
  return FgItemFadeScroll(
    controller: controller,
    boundaries: [
      for (var i = 0; i <= others.length; i++) i * FriendCard.itemHeight,
    ],
    child: SizedBox(
      height: others.length * FriendCard.itemHeight,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          for (var i = 0; i < others.length; i++)
            AnimatedPositioned(
              key: ValueKey('friend-row-${others[i].userId}'),
              left: 0,
              right: 0,
              top: i * FriendCard.itemHeight,
              height: FriendCard.itemHeight,
              duration: FgMotion.of(280),
              curve: Curves.easeOutCubic,
              child: _FriendItem(
                friend: others[i],
                collapsed: collapsed,
                isSelf: false,
                horizontalPadding: horizontalPad,
                selected: withSelection && selectedUserId == others[i].userId,
                onTap: () => FriendCard.selectFriend(others[i].userId),
              ),
            ),
        ],
      ),
    ),
  );
}

/// 单个好友项：占 1.5 格垂直居中。
/// 展开态：左 1.2 格圆形头像 + 1 间距 + 右侧 0.9 格高的名字（小字号）左上、
/// 称号（极小字号）左下；收起态：只留头像。
/// 与动态卡一致：所有好友项 hover 时整行高亮淡白玻璃色，高亮铺满整行；
/// 水平缩进由行内 padding 完成，外层不能套水平 padding（否则高亮被截断）。
/// 常驻选中高亮只在最大化列表传入；收起/展开态仅 hover。
/// 点击某项即选中该好友为会话对象（收起态同时展开卡），自己仍是切换收起/展开。
class _FriendItem extends StatefulWidget {
  const _FriendItem({
    required this.friend,
    required this.collapsed,
    required this.isSelf,
    this.selected = false,
    this.horizontalPadding = FgSpacing.gap,
    this.onTap,
  });

  final Friend friend;
  final bool collapsed;
  final bool isSelf;

  /// 是否为当前会话对象（仅最大化列表传 true，常驻高亮）。
  final bool selected;

  /// 行内水平缩进：高亮铺满整行，内容用此 padding 缩进。
  final double horizontalPadding;

  /// 点击回调（自己为 null，走 _SelfAvatarToggle 的切换逻辑）。
  final VoidCallback? onTap;

  @override
  State<_FriendItem> createState() => _FriendItemState();
}

class _FriendItemState extends State<_FriendItem> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final avatar = Stack(
      clipBehavior: Clip.none,
      children: [
        // 头像在右下角状态圆点、左上角未读角标处裁出透明缺口，替代描边：
        // 洞比圆点略大，形成一圈透出卡片底色的间隙；无未读时只裁状态圆点。
        ClipPath(
          clipper: _AvatarHolesClipper(
            showUnread: !widget.isSelf && widget.friend.unreadCount > 0,
          ),
          child: AccountAvatar(
            nickname: widget.friend.nickname,
            avatarUrl: widget.friend.avatarUrl,
            size: FriendCard.avatarSize,
          ),
        ),
        // 右下角状态圆点：绿=前台在线、黄=后台离开、灰=离线、红=封禁。
        Positioned(
          right: _presenceDotInset,
          bottom: _presenceDotInset,
          child: _PresenceDot(
            presence: widget.friend.presence,
            adminInvisible: _adminInvisible(widget.friend),
          ),
        ),
        // 左上角未读角标：只统计当前登录用户收到且未读的消息（自己不显示）。
        if (!widget.isSelf && widget.friend.unreadCount > 0)
          Positioned(
            left: _unreadBadgeInset,
            top: _unreadBadgeInset,
            child: _UnreadBadge(count: widget.friend.unreadCount),
          ),
      ],
    );

    final content = widget.collapsed
        ? SizedBox(
            height: FriendCard.itemHeight,
            child: Center(
              child: widget.isSelf
                  ? _SelfAvatarToggle(
                      collapsed: widget.collapsed,
                      child: avatar,
                    )
                  : avatar,
            ),
          )
        : SizedBox(
            height: FriendCard.itemHeight,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                widget.isSelf
                    ? _SelfAvatarToggle(
                        collapsed: widget.collapsed,
                        child: avatar,
                      )
                    : avatar,
                const SizedBox(width: FriendCard.itemGap),
                Expanded(
                  child: SizedBox(
                    height: FgGrid.cell * 0.9,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        RichText(
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          text: TextSpan(
                            style: FgText.regular(
                              fontSize: FgType.small,
                              height: 1.0,
                              color: widget.friend.memberLevel.isGold
                                  ? _vipGoldName
                                  : Palette.text,
                            ),
                            text: FgText.spaced(
                              I18n.tr(widget.friend.nickname),
                            ),
                          ),
                        ),
                        Text(
                          widget.friend.title ?? '暂未佩戴称号',
                          maxLines: 1,
                          style: FgText.regular(
                            fontSize: FgType.tiny,
                            height: 1.0,
                            color: Palette.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: FriendCard.itemGap),
                // 钻石标 + 状态文本：右对齐（Expanded 撑满后自然贴右）、垂直居中。
                // 钻石标保持小字号(FgType.small)尺寸，状态文本仍是极小字号(FgType.tiny)，
                // 两者独立渲染，互不影响字号。
                Row(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    if (widget.friend.memberLevel != MemberLevel.normal) ...[
                      VipBadge(level: widget.friend.memberLevel),
                      const SizedBox(width: FgSpacing.gap / 4),
                    ],
                    Text(
                      _presenceLabel(widget.friend.presence),
                      maxLines: 1,
                      style: FgText.regular(
                        fontSize: FgType.tiny,
                        height: 1.0,
                        color: _presenceTextColor(
                          widget.friend.presence,
                          adminInvisible: _adminInvisible(widget.friend),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          );

    // 自己：头像区仍由 _SelfAvatarToggle 单独处理折叠；展开态整行可点开称号列表。
    // 自己也必须走同一份水平缩进，否则外层取消水平 padding 后头像会贴左。
    if (widget.isSelf) {
      final padded = Padding(
        padding: EdgeInsets.symmetric(horizontal: widget.horizontalPadding),
        child: content,
      );
      if (widget.collapsed || widget.onTap == null) return padded;
      return MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: FgMotion.of(160),
            curve: Curves.easeOutCubic,
            color: _hovered ? Palette.chatWhiteGlass : Colors.transparent,
            child: padded,
          ),
        ),
      );
    }

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: FgMotion.of(160),
          curve: Curves.easeOutCubic,
          color: widget.selected || _hovered
              ? Palette.chatWhiteGlass
              : Colors.transparent,
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: widget.horizontalPadding),
            child: content,
          ),
        ),
      ),
    );
  }
}

/// 好友卡最大化态主体：横向 2 列。
/// 第 1 列固定 8.5 格（与动态展开卡第 1 列一致）= 好友列表；
/// 第 2 列自适应 = 简易聊天页。列间 1 间距带零宽分割线。
class _MaximizedBody extends StatelessWidget {
  const _MaximizedBody({required this.maximizedWidth});

  final double maximizedWidth;

  @override
  Widget build(BuildContext context) {
    // 只留上下 1 间距；左右由各列自带（相邻列 padding 合成 1 格，分割线居中）。
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: FriendCard.padding),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // ① 好友列表列：固定 8.5 格单位列宽。
          // 水平缩进交给每条好友行内部（hover 高亮必须铺满整行），
          // 这里不能再套 Padding，否则高亮两端被截断。
          const SizedBox(
            width: FriendCard.unitColumnWidth,
            child: _FriendListColumn(),
          ),
          const _ColumnDivider(),
          // ② 聊天页列：自适应剩余宽度。
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: FgSpacing.gap),
              child: const _ChatPane(),
            ),
          ),
        ],
      ),
    );
  }
}

/// 最大化态第 1 列：好友列表（自己 + 分割线 + 可滚动好友）。
class _FriendListColumn extends StatefulWidget {
  const _FriendListColumn();

  @override
  State<_FriendListColumn> createState() => _FriendListColumnState();
}

class _FriendListColumnState extends State<_FriendListColumn> {
  final FgScrollController _controller = _FriendListController();
  final FgScrollController _titleController = FgScrollController();

  @override
  void dispose() {
    _controller.dispose();
    _titleController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<List<Friend>>(
      valueListenable: FriendStore.list,
      builder: (context, raw, _) {
        if (raw.isEmpty) {
          return Center(
            child: Text(
              '暂无好友',
              style: FgText.regular(
                fontSize: FgType.small,
                color: Palette.muted,
              ),
            ),
          );
        }
        // 最大化期间顺序固定为进入时的快照，数据仍随 raw 实时刷新。
        final friends = FriendCard.displayFriends(raw);
        final hasOthers = friends.length > 1;
        return ValueListenableBuilder<String?>(
          valueListenable: FriendCard.selectedUserId,
          builder: (context, selectedUserId, _) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _FriendItem(
                friend: friends[0],
                collapsed: false,
                isSelf: true,
                horizontalPadding: FgSpacing.gap,
                onTap: FriendCard.openTitles,
              ),
              if (hasOthers)
                const Divider(
                  height: FriendCard.dividerRowHeight,
                  thickness: 1,
                  indent: FgSpacing.gap,
                  endIndent: FgSpacing.gap,
                  color: Color(0x38FFFFFF),
                ),
              Expanded(
                child: ValueListenableBuilder<bool>(
                  valueListenable: FriendCard.showingTitles,
                  builder: (context, showingTitles, _) => showingTitles
                      ? _TitleList(controller: _titleController)
                      : _animatedFriendList(
                          sorted: friends,
                          controller: _controller,
                          collapsed: false,
                          horizontalPad: FgSpacing.gap,
                          withSelection: true,
                          selectedUserId: selectedUserId,
                        ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// 好友卡分割线下方：称号列表（替换好友列表）。
/// 与地图选择列表同款 UI：整行文字 + 选中对勾，选中的文字与对勾用粉色。
/// 首行固定为「自动佩戴」（accounts.equipped_user_title_id = NULL）。
class _TitleList extends StatelessWidget {
  const _TitleList({required this.controller});

  final FgScrollController controller;

  static const double _rowHeight = FgGrid.cell;

  Future<void> _equip(int? id) async {
    // 写入期间忽略再次点击：只锁交互，不改任何视觉表现。
    if (TitleStore.switching) return;
    final previous = TitleStore.equippedId.value;
    final matched = id == null
        ? <TitleItem>[]
        : TitleStore.titles.value
              .where((item) => item.id == id)
              .toList(growable: false);
    final titleName = matched.isEmpty ? '自动佩戴' : matched.first.text;
    // 立即把目标行切成粉色选中态，等云端确认后再返回好友列表。
    TitleStore.switching = true;
    TitleStore.equippedId.value = id;
    final ok = await TitleStore.equip(id);
    if (!ok) {
      // 写入失败：回滚到写入前的佩戴态，避免显示与云端不一致。
      TitleStore.equippedId.value = previous;
      TitleStore.switching = false;
      AppToasts.showError('称号佩戴失败', '请检查你的网络连接');
      return;
    }
    AppToasts.show('称号已佩戴', titleName);
    FriendCard.closeTitles();
    TitleStore.switching = false;
    unawaited(FriendStore.load());
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<List<TitleItem>>(
      valueListenable: TitleStore.titles,
      builder: (context, titles, _) => ValueListenableBuilder<int?>(
        valueListenable: TitleStore.equippedId,
        builder: (context, equippedId, _) {
          if (titles.isEmpty) {
            return Center(
              child: Text(
                '暂无称号',
                style: FgText.regular(
                  fontSize: FgType.small,
                  color: Palette.muted,
                ),
              ),
            );
          }
          final rows = titles.length + 1;
          return FgItemFadeScroll(
            controller: controller,
            boundaries: [for (var i = 0; i <= rows; i++) i * _rowHeight],
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _TitleRow(
                  label: '自动佩戴',
                  active: equippedId == null,
                  onTap: () => _equip(null),
                ),
                for (final title in titles)
                  _TitleRow(
                    label: title.text,
                    active: equippedId == title.id,
                    onTap: () => _equip(title.id),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// 称号选择行：与地图列表同款（hover 淡白玻璃，选中整行文字+对勾粉色）。
class _TitleRow extends StatefulWidget {
  const _TitleRow({
    required this.label,
    required this.active,
    required this.onTap,
  });

  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  State<_TitleRow> createState() => _TitleRowState();
}

class _TitleRowState extends State<_TitleRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: FgMotion.of(160),
          curve: Curves.easeOutCubic,
          color: _hovered ? Palette.chatWhiteGlass : Colors.transparent,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: FgSpacing.gap),
            child: SizedBox(
              height: FgGrid.cell,
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: FgText.regular(
                        fontSize: FgType.small,
                        color: widget.active ? Palette.accent : Palette.text,
                      ),
                    ),
                  ),
                  if (widget.active)
                    SizedBox.square(
                      dimension: 16,
                      child: CustomPaint(
                        painter: const _TitleCheckPainter(
                          color: Palette.accent,
                        ),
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

/// 与地图选择列表一致的对勾绘制。
class _TitleCheckPainter extends CustomPainter {
  const _TitleCheckPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 2.2
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;
    final path = Path()
      ..moveTo(size.width * 0.2, size.height * 0.52)
      ..lineTo(size.width * 0.44, size.height * 0.76)
      ..lineTo(size.width * 0.82, size.height * 0.24);
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _TitleCheckPainter oldDelegate) =>
      oldDelegate.color != color;
}

/// 黄金会员名字的金色（与 vip3 钻石的金色一致）。
const Color _vipGoldName = Color(0xFFFFD166);

/// 在线状态色：绿=前台、黄=后台、灰=离线（隐身默认同灰）、红=封禁。
const Color _presenceAway = Color(0xFFE0A32E);
const Color _presenceOffline = Palette.muted;

/// 管理员视角下好友隐身的亮紫色；仅 fgexpig007 查看他人时生效。
const Color _presenceInvisibleAdmin = Color(0xFFC77DFF);

/// 仅管理员 fgexpig007 查看「他人」的隐身状态时使用亮紫色。
/// 自己与其它账号看到的隐身仍沿用离线灰，避免隐身功能对外泄露。
bool _adminInvisible(Friend friend) =>
    AuthStore.isDeveloper &&
    friend.userId != AuthStore.currentUserId &&
    friend.presence == Presence.invisible;

/// 状态色：圆点用原色（封禁红保持醒目），文本用淡一档的警告色。
Color _presenceColor(Presence p, {bool adminInvisible = false}) => switch (p) {
  Presence.online => Palette.online,
  Presence.away => _presenceAway,
  Presence.banned => Palette.danger,
  Presence.offline => _presenceOffline,
  Presence.invisible =>
    adminInvisible ? _presenceInvisibleAdmin : _presenceOffline,
};

Color _presenceTextColor(Presence p, {bool adminInvisible = false}) =>
    p == Presence.banned
        ? Palette.dangerText
        : _presenceColor(p, adminInvisible: adminInvisible);

/// 状态文本：展开/最大化态好友项行末右对齐显示。
String _presenceLabel(Presence p) => switch (p) {
  Presence.online => '在线',
  Presence.away => '离开',
  Presence.offline => '离线',
  Presence.invisible => '隐身',
  Presence.banned => '封禁',
};

/// 状态圆点整体占位直径（含描边），保持原有视觉尺寸不变。
double get _presenceDotOuter => FriendCard.avatarSize * 0.3;

/// 圆点与头像之间的透明间隙（单侧），等于原描边宽度，透出卡片底色。
double get _presenceDotGap => _presenceDotOuter * 0.14;

/// 圆点实际彩色直径（去掉描边后的可见部分）。
double get _presenceDotSize => _presenceDotOuter - 2 * _presenceDotGap;

/// 供其它模块复用的好友卡状态圆点可见直径（如商品详情版本对比卡圆点）。
double get friendPresenceDotSize => _presenceDotSize;

/// 圆点距头像右下角的内缩量：等于间隙宽度，使可见圆点与描边版的彩色部分完全重合。
double get _presenceDotInset => _presenceDotGap;

/// 未读角标直径 0.5 格；负内缩让圆心落在圆形头像的左上边缘。
const double _unreadBadgeSize = FgGrid.cell * 0.5;
const double _unreadBadgeInset = -FgGrid.cell * 0.075;

/// 未读角标与头像之间的透明间隙（单侧），与状态圆点同一口径。
double get _unreadBadgeGap => _unreadBadgeSize * 0.14;

/// 把圆形头像在状态圆点（右下）与未读角标（左上）处裁出透明洞，
/// 让圆点与头像之间留一圈透明间隙，视觉上替代描边。无未读时只裁状态圆点。
class _AvatarHolesClipper extends CustomClipper<ui.Path> {
  const _AvatarHolesClipper({required this.showUnread});

  /// 是否显示左上角未读角标（与 [FriendItem] 的显示条件一致）。
  final bool showUnread;

  @override
  ui.Path getClip(ui.Size size) {
    final a = FriendCard.avatarSize;
    final head = ui.Path()..addOval(ui.Rect.fromLTWH(0, 0, a, a));

    // 右下角状态圆点：洞半径 = 可见圆点半径 + 间隙。
    final pCenter = a - _presenceDotInset - _presenceDotSize / 2;
    final presenceHole = ui.Path()
      ..addOval(
        ui.Rect.fromCircle(
          center: ui.Offset(pCenter, pCenter),
          radius: _presenceDotSize / 2 + _presenceDotGap,
        ),
      );
    var result = ui.Path.combine(
      ui.PathOperation.difference,
      head,
      presenceHole,
    );

    // 左上角未读角标：只在实际显示时裁洞，避免空态也缺一块头像。
    if (showUnread) {
      final uCenter = _unreadBadgeInset + _unreadBadgeSize / 2;
      final unreadHole = ui.Path()
        ..addOval(
          ui.Rect.fromCircle(
            center: ui.Offset(uCenter, uCenter),
            radius: _unreadBadgeSize / 2 + _unreadBadgeGap,
          ),
        );
      result = ui.Path.combine(ui.PathOperation.difference, result, unreadHole);
    }
    return result;
  }

  @override
  bool shouldReclip(covariant _AvatarHolesClipper oldClipper) =>
      oldClipper.showUnread != showUnread;
}

/// 好友头像右下角的在线状态圆点（无描边；分隔由头像上的透明裁洞实现）。
class _PresenceDot extends StatelessWidget {
  const _PresenceDot({required this.presence, this.adminInvisible = false});

  final Presence presence;
  final bool adminInvisible;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: _presenceDotSize,
      height: _presenceDotSize,
      decoration: BoxDecoration(
        color: _presenceColor(presence, adminInvisible: adminInvisible),
        shape: BoxShape.circle,
      ),
    );
  }
}

/// 头像左上角的未读消息数角标：粉色圆形 + 极小字号白色数字，最多 1 位，≥9 显示 9。
class _UnreadBadge extends StatelessWidget {
  const _UnreadBadge({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: _unreadBadgeSize,
      height: _unreadBadgeSize,
      alignment: Alignment.center,
      decoration: const BoxDecoration(
        color: Palette.accent,
        shape: BoxShape.circle,
      ),
      child: Center(
        // 给 Text 固定整圆宽度，textAlign 才能真正居中，而不是按字宽左对齐。
        child: SizedBox(
          width: _unreadBadgeSize,
          child: Text(
            count >= 9 ? '9' : '$count',
            textAlign: TextAlign.center,
            maxLines: 1,
            // 全局 Text 的单行跑马灯用 CustomPaint 从 x=0 绘制，忽略 textAlign；
            // 角标必须走原生 Text 才能真正居中。
            marquee: false,
            style: FgText.regular(
              fontSize: FgType.tiny,
              height: 1.0,
              color: Palette.text,
            ),
          ),
        ),
      ),
    );
  }
}

/// 会员钻石标：bronze→vip1、silver→vip2、gold→vip3（好友卡与社区 VIP 卡共用）。
/// 图标来自 ui 资产（缓存→官网→ui 根），按 alpha 包围盒裁掉四周透明像素后，
/// 高度贴合名字字号、宽度按裁剪后的内容宽高比自适应；缺图时不占位。
class VipBadge extends StatefulWidget {
  const VipBadge({required this.level});

  final MemberLevel level;

  @override
  State<VipBadge> createState() => _VipBadgeState();
}

class _VipBadgeState extends State<VipBadge> {
  /// 同一图标只测一次 alpha 包围盒，多条好友卡共享。
  static final Map<String, ({Rect bounds, Size canvas})> _decoded = {};

  ui.Image? _image;
  Rect? _bounds;
  Size? _canvas;
  ImageStream? _stream;
  ImageStreamListener? _listener;
  bool _failed = false;
  int _generation = 0;

  static String _stem(MemberLevel level) => switch (level) {
    MemberLevel.bronze => 'vip1',
    MemberLevel.silver => 'vip2',
    MemberLevel.gold => 'vip3',
    MemberLevel.normal => '',
  };

  /// 单帧非透明像素包围盒（alpha>8，与动态表情包口径一致）。
  static Future<Rect?> _frameBounds(ui.Image image) async {
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (data == null) return null;
    final bytes = data.buffer.asUint8List(
      data.offsetInBytes,
      data.lengthInBytes,
    );
    var minX = image.width, minY = image.height, maxX = -1, maxY = -1;
    for (var y = 0; y < image.height; y++) {
      for (var x = 0; x < image.width; x++) {
        if (bytes[(y * image.width + x) * 4 + 3] > 8) {
          if (x < minX) minX = x;
          if (x > maxX) maxX = x;
          if (y < minY) minY = y;
          if (y > maxY) maxY = y;
        }
      }
    }
    if (maxX < 0) return null;
    return Rect.fromLTRB(
      minX.toDouble(),
      minY.toDouble(),
      (maxX + 1).toDouble(),
      (maxY + 1).toDouble(),
    );
  }

  static final Map<String, Future<({Rect bounds, Size canvas})?>> _pending = {};

  static Future<({Rect bounds, Size canvas})?> _measure(File file) async {
    try {
      final codec = await ui.instantiateImageCodec(await file.readAsBytes());
      final frame = await codec.getNextFrame();
      final canvas = Size(
        frame.image.width.toDouble(),
        frame.image.height.toDouble(),
      );
      final bounds = await _frameBounds(frame.image);
      frame.image.dispose();
      codec.dispose();
      if (bounds != null) return (bounds: bounds, canvas: canvas);
    } catch (_) {}
    return null;
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant VipBadge oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.level != widget.level) {
      _detach();
      _image = null;
      _bounds = null;
      _canvas = null;
      _failed = false;
      _load();
    }
  }

  void _load() {
    final stem = _stem(widget.level);
    if (stem.isEmpty) return;
    final path = _resolveCardPath(stem);
    if (path == null) return;
    final file = File(path);
    final generation = ++_generation;

    final cached = _decoded[stem];
    if (cached != null) {
      _bounds = cached.bounds;
      _canvas = cached.canvas;
    } else {
      var pending = _pending[stem];
      pending ??= _measure(file);
      _pending[stem] = pending;
      pending
          .then((measured) {
            if (!mounted || generation != _generation || measured == null)
              return;
            _decoded[stem] = measured;
            setState(() {
              _bounds = measured.bounds;
              _canvas = measured.canvas;
            });
          })
          .catchError((_) {});
    }

    final stream = FileImage(file).resolve(ImageConfiguration.empty);
    final listener = ImageStreamListener(
      (info, _) {
        if (!mounted || generation != _generation) return;
        setState(() => _image = info.image);
      },
      onError: (_, __) {
        if (!mounted || generation != _generation) return;
        setState(() => _failed = true);
      },
    );
    _stream = stream;
    _listener = listener;
    stream.addListener(listener);
  }

  void _detach() {
    final stream = _stream;
    final listener = _listener;
    if (stream != null && listener != null) stream.removeListener(listener);
    _stream = null;
    _listener = null;
  }

  @override
  void dispose() {
    _detach();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final image = _image;
    final bounds = _bounds;
    if (_failed || image == null || bounds == null) {
      return const SizedBox.shrink();
    }
    // 高度贴合名字字号；宽度按裁剪后内容宽高比自适应。
    final height = FgType.small;
    final width = height * bounds.width / bounds.height;
    final scale = height / bounds.height;
    final frameW = image.width * scale;
    final frameH = image.height * scale;
    return SizedBox(
      width: width,
      height: height,
      child: ClipRect(
        child: Stack(
          clipBehavior: Clip.hardEdge,
          children: [
            Positioned(
              left: -bounds.left * scale,
              top: -bounds.top * scale,
              width: frameW,
              height: frameH,
              child: RawImage(image: image, fit: BoxFit.fill),
            ),
          ],
        ),
      ),
    );
  }
}

/// ui 资产查找：与货币图标一致，缓存 → 官网 → ui 根目录。
String? _resolveCardPath(String stem) {
  final appData = Platform.environment['APPDATA'];
  if (appData == null || appData.isEmpty) return null;
  final base = '$appData\\FGSteam\\ui';
  for (final dir in <String>['$base\\缓存', '$base\\官网', base]) {
    for (final ext in const <String>['webp', 'png']) {
      final path = '$dir\\$stem.$ext';
      if (File(path).existsSync()) return path;
    }
  }
  return null;
}

/// 聊天消息显示宽度上限：全角字符算 2，半角字符算 1。
const int kChatMaxDisplayWidth = 500;

/// 半角字符：ASCII 与半角片假名；其余（CJK / emoji / 全角标点）按全角算 2。
bool _isHalfWidthRun(int rune) =>
    rune < 0x80 || (rune >= 0xFF61 && rune <= 0xFF9F);

/// 按显示宽度计算文本长度（全角 2、半角 1）。
int _displayWidth(String text) {
  var width = 0;
  for (final rune in text.runes) {
    width += _isHalfWidthRun(rune) ? 1 : 2;
  }
  return width;
}

/// 按显示宽度截断文本；按 Unicode 标量截断，不会拆开代理对。
String _limitChatWidth(String text) {
  if (_displayWidth(text) <= kChatMaxDisplayWidth) return text;
  final buffer = StringBuffer();
  var width = 0;
  for (final rune in text.runes) {
    final runeWidth = _isHalfWidthRun(rune) ? 1 : 2;
    if (width + runeWidth > kChatMaxDisplayWidth) break;
    buffer.writeCharCode(rune);
    width += runeWidth;
  }
  return buffer.toString();
}

/// 输入框文本格式化：把输入的 emoji 字符转成 [中文名] 纯文本标记，
/// 避免字体直接渲染 emoji 字形偏上的问题。聊天气泡侧按同一张表还原成图片。
///
/// - 输入法组字期间（composing 有效）不处理，避免打断中文输入；
/// - 整段扫描 emoji 并替换，按替换产生的长度差平移光标/选区，保持编辑位置。
class _EmojiTokenFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    // 组字中不转换，等上屏后（composing 无效）那一次再处理。
    if (newValue.composing.isValid) return newValue;

    final text = newValue.text;
    var converted = text;
    // 有 emoji 时先转成 [名称] 纯文本标记；没有则原样，零开销。
    if (kEmojiRun.hasMatch(text)) {
      final buffer = StringBuffer();
      var i = 0;
      while (i < text.length) {
        final emoji = takeEmojiAt(text, i);
        if (emoji != null && emoji.isNotEmpty) {
          buffer.write(emojiToToken(emoji));
          i += emoji.length;
        } else {
          // 普通字符按一个 Unicode 标量（可能是代理对）拷贝，不拆开。
          final unit = text.codeUnitAt(i);
          final ch = (unit >= 0xD800 && unit <= 0xDBFF && i + 1 < text.length)
              ? text.substring(i, i + 2)
              : String.fromCharCode(unit);
          buffer.write(ch);
          i += ch.length;
        }
      }
      converted = buffer.toString();
    }

    // 上限按最终文本计算（全角 2 / 半角 1），emoji 转成的 [名称] 同样计入。
    final limited = _limitChatWidth(converted);
    if (limited == text) return newValue;

    // 聊天输入几乎都在末尾打字：光标置于末尾，且严格 clamp 在合法范围内，
    // 杜绝 selection 越界导致 EditableText 断言崩溃（曾因此红屏）。
    final caret = limited.length.clamp(0, limited.length);
    return TextEditingValue(
      text: limited,
      selection: TextSelection.collapsed(offset: caret),
      composing: TextRange.empty,
    );
  }
}

/// 输入区四态：普通 / 审核中 / 违规警告 / 禁言倒计时。
enum _ChatInputPhase { normal, reviewing, warning, muted }

/// 简易聊天页（细节后续再定）：顶部会话对象名 + 消息气泡列表 + 底部输入框。
/// 数据全部走 ChatStore（云端只读/写入 RPC），无假数据；空会话显示空态。
class _ChatPane extends StatefulWidget {
  const _ChatPane();

  @override
  State<_ChatPane> createState() => _ChatPaneState();
}

class _ChatPaneState extends State<_ChatPane> {
  final FgScrollController _controller = FgScrollController();
  final TextEditingController _input = TextEditingController();

  /// 输入格式化器保持稳定实例：把 emoji 转成 [中文名] 标记。
  final _emojiFormatter = _EmojiTokenFormatter();

  /// 当前界面显示的目标会话对象（供按键回调使用，避免捕获 build 局部变量）。
  String _currentPeer = '';

  /// 点发送按钮时输入法仍在组字：等组字结束、文字上屏后再真正发送。
  String? _pendingSendPeer;

  /// 输入区当前态：审核中/警告/禁言时都吞掉点击，只显示对应提示。
  _ChatInputPhase _phase = _ChatInputPhase.normal;

  /// 禁言态每秒刷新倒计时；审核/警告用 Future.delayed 并在回调里检查 mounted。
  Timer? _muteClockTimer;

  /// 输入框焦点节点：只截获 Shift+回车用于手动插入换行。
  /// 普通回车完全交给引擎转成 TextInputAction.send 触发 onSubmitted——
  /// 这样输入法组字时的回车先用于确认候选词，不会把中文吞掉或误发送。
  late final FocusNode _inputFocus = FocusNode(
    onKeyEvent: (node, event) {
      if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
        return KeyEventResult.ignored;
      }
      if (event.logicalKey != LogicalKeyboardKey.enter &&
          event.logicalKey != LogicalKeyboardKey.numpadEnter) {
        return KeyEventResult.ignored;
      }
      if (!HardwareKeyboard.instance.isShiftPressed) {
        return KeyEventResult.ignored;
      }
      // 组字中 Shift+回车也先让输入法完成候选确认。
      final composing = _input.value.composing;
      if (composing.isValid && composing.end > composing.start) {
        return KeyEventResult.ignored;
      }
      _insertNewline();
      return KeyEventResult.handled;
    },
  );

  /// 在光标处插入换行（多行输入）。
  void _insertNewline() {
    final value = _input.value;
    final selection = value.selection;
    _input.value = TextEditingValue(
      text: value.text.replaceRange(selection.start, selection.end, '\n'),
      selection: TextSelection.collapsed(offset: selection.start + 1),
    );
  }

  /// 已发起加载的会话对象，避免同帧多次 build 重复拉取。
  String? _requestedPeer;

  /// 会话兜底轮询：Realtime 为主路径，此定时器仅在网络断线或订阅未建立时
  /// 维持原有感知能力，避免事件丢失导致消息停滞。
  Timer? _sessionPollTimer;
  static const Duration _sessionPollInterval = Duration(seconds: 3);

  /// Realtime 事件回调：对方发来消息或已读我方消息时立即拉取，不走等待。
  void _onRealtimeChatEvent(String event) {
    if (!mounted || _currentPeer.isEmpty) return;
    unawaited(_refreshSessionFromCloud());
  }

  /// 并发刷新代次：Realtime 事件与兜底轮询可能同时触发。旧请求若比新请求晚
  /// 返回，必须丢弃，否则会把刚拉到的新消息覆盖回入库前的旧列表。
  int _refreshGeneration = 0;

  /// 供订阅与轮询共用的会话刷新：拉取消息并对新消息即时标已读。
  Future<void> _refreshSessionFromCloud() async {
    final peerAtStart = _currentPeer;
    if (!mounted || peerAtStart.isEmpty) return;
    final generation = ++_refreshGeneration;
    await ChatStore.poll();
    if (generation != _refreshGeneration ||
        !mounted ||
        _currentPeer != peerAtStart) {
      return;
    }
    final hasIncomingUnread = ChatStore.messages.value.any(
      (m) => !m.mine && !m.isRead,
    );
    if (hasIncomingUnread) {
      await ChatStore.markRead(peerAtStart);
      if (generation != _refreshGeneration || !mounted) return;
      FriendStore.clearUnread(peerAtStart);
    }
  }

  /// 会话刚切换、首帧消息尚未落位：此时滚动须直接跳到底部而非播放动画。
  bool _pendingInitialJump = false;

  /// 收到新消息时是否应把历史消息上推。用于区分首次落位与增量刷新。
  int _lastMessageCount = 0;

  @override
  void initState() {
    super.initState();
    ChatStore.messages.addListener(_onMessagesChanged);
    ChatModerationStore.revision.addListener(_onModerationChanged);
    RealtimeClient.connected.addListener(_onRealtimeStateChanged);
    RealtimeClient.joinedRevision.addListener(_onRealtimeStateChanged);
    _input.addListener(_onInputChanged);
  }

  /// 连接或频道 join 状态变化时重建轮询周期：频道已订阅成功才降频，
  /// WebSocket 通了但频道未 join 时仍保持 3 秒兜底。
  void _onRealtimeStateChanged() {
    if (!mounted || _currentPeer.isEmpty) return;
    _startSessionPolling();
  }

  /// 云端禁言状态被其它入口刷新时，同步本地禁用态。
  void _onModerationChanged() {
    if (!mounted) return;
    if (ChatModerationStore.banned) {
      _setPhase(_ChatInputPhase.muted);
    } else if (_phase == _ChatInputPhase.muted) {
      _setPhase(_ChatInputPhase.normal);
    }
  }

  /// 消息变化后滚到底部：会话首次落位直接跳到底部（无动画），
  /// 之后新增消息用平滑动画把历史消息上推。
  void _onMessagesChanged() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_controller.hasClients) return;
      final count = ChatStore.messages.value.length;
      final isInitial = _pendingInitialJump;
      final countChanged = count != _lastMessageCount;
      _pendingInitialJump = false;
      _lastMessageCount = count;
      // 已读态变化也会走到这里：立即按待回执情况重算轮询周期。
      _startSessionPolling();
      final bottom = _controller.position.maxScrollExtent;
      if (isInitial) {
        // 刚打开会话：直接停在最新消息，不播放从顶到底的滚动动画。
        _controller.jumpTo(bottom);
      } else if (countChanged) {
        // 自动刷新收到新消息：把历史消息平滑上推，从当前位置滚到底部。
        // 已读态变化（未读→已读）不改变消息数，不滚动以免打断阅读。
        _controller.animateTo(
          bottom,
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeOutCubic,
        );
      }
    });
  }

  /// 会话存在期间持续轮询：感知新消息与已读变化，并把对方新消息即时标已读。
  /// 因用户正在查看该会话，不应保留任何未读：云端 is_read 由 markRead 落库，
  /// 左侧对应好友角标同步清零；其它好友不受影响。
  void _startSessionPolling() {
    // 频道未 join 或我发出消息仍未被对方读时保持 3 秒：前者防事件丢失，
    // 后者防 read 广播偶发丢失后「未读」长时间不掉。只有频道已订阅成功
    // 且没有待回执消息时才降到 30 秒兜底。
    final hasOutgoingUnread = ChatStore.messages.value.any(
      (m) => m.mine && !m.isRead,
    );
    // 即便频道已 join，broadcast 仍可能偶发丢失；30 秒兜底会让「计数点已出、
    // 聊天区还没消息」的窗口过长。10 秒是体验与请求量的折中：18 个在线用户
    // 同时开会话时约 1.8 次/秒，远低于免费额度，但最坏延迟缩短到 1/3。
    final interval =
        hasOutgoingUnread || !ChatStore.isPeerJoined(_currentPeer)
            ? _sessionPollInterval
            : const Duration(seconds: 10);
    final current = _sessionPollTimer;
    if (current != null && _pollInterval == interval) return;
    current?.cancel();
    _pollInterval = interval;
    _sessionPollTimer = Timer.periodic(interval, (_) {
      unawaited(_refreshSessionFromCloud());
    });
  }

  Duration? _pollInterval;

  void _stopSessionPolling() {
    _sessionPollTimer?.cancel();
    _sessionPollTimer = null;
    _pollInterval = null;
  }

  /// 进入会话：先订阅频道，再拉取消息 → 标已读 → 静默刷新本地已读态。
  /// 订阅放在网络请求之前，避免加载期间到达的消息只能等轮询。
  Future<void> _enterSession(String peer) async {
    // 作废旧会话的在途刷新，防止其晚返回时覆盖新会话列表或清错角标。
    _refreshGeneration++;
    // 先订阅并建立 3 秒兜底；频道 join 成功后 joinedRevision 会把轮询降到 30 秒。
    unawaited(ChatStore.subscribePeer(peer, _onRealtimeChatEvent));
    _startSessionPolling();
    await ChatModerationStore.load();
    await ChatStore.load(peer);
    await ChatStore.markRead(peer);
    // 进入会话即视为全部已读：本地立刻清角标，不等 FriendStore.load 往返。
    FriendStore.clearUnread(peer);
    // 再拉好友列表，让云端计数与本地一致（也刷新在线状态等）。
    FriendStore.load();
    if (!mounted || _currentPeer != peer) return;
    await ChatStore.poll();
  }

  @override
  void dispose() {
    _stopSessionPolling();
    if (_currentPeer.isNotEmpty) ChatStore.unsubscribePeer(_currentPeer);
    RealtimeClient.connected.removeListener(_onRealtimeStateChanged);
    RealtimeClient.joinedRevision.removeListener(_onRealtimeStateChanged);
    _muteClockTimer?.cancel();
    ChatStore.messages.removeListener(_onMessagesChanged);
    ChatModerationStore.revision.removeListener(_onModerationChanged);
    _input.removeListener(_onInputChanged);
    _inputFocus.dispose();
    _controller.dispose();
    _input.dispose();
    super.dispose();
  }

  /// 非普通态下替代输入框与按钮的居中提示。
  Widget? _phaseMessage() {
    switch (_phase) {
      case _ChatInputPhase.normal:
        return null;
      case _ChatInputPhase.reviewing:
        return Text(
          '正在审核此内容...',
          textAlign: TextAlign.center,
          marquee: false,
          style: FgText.regular(fontSize: FgType.small, color: Palette.muted),
        );
      case _ChatInputPhase.warning:
        return Text(
          '此内容含不当文本，无法发送！',
          textAlign: TextAlign.center,
          marquee: false,
          style: FgText.regular(
            fontSize: FgType.small,
            color: Palette.dangerText,
          ),
        );
      case _ChatInputPhase.muted:
        return Text(
          I18n.tr('禁言中，剩余 ${ChatModerationStore.remainingLabel}'),
          translate: false,
          textAlign: TextAlign.center,
          marquee: false,
          style: FgText.regular(
            fontSize: FgType.small,
            color: Palette.dangerText,
          ),
        );
    }
  }

  /// 切换输入区状态；禁言态每秒刷新倒计时，到期自动恢复。
  void _setPhase(_ChatInputPhase next) {
    if (!mounted || _phase == next) return;
    setState(() => _phase = next);
    _muteClockTimer?.cancel();
    _muteClockTimer = null;
    if (next != _ChatInputPhase.muted) return;
    _muteClockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      if (!ChatModerationStore.banned) {
        _setPhase(_ChatInputPhase.normal);
      } else {
        setState(() {}); // 只刷新剩余秒数，不重建整页。
      }
    });
  }

  /// 发送消息。命中本地屏蔽词时不访问消息写入接口：
  /// 审核中 2 秒 → 红色警告 5 秒 → 恢复（第 3 次违规则进入禁言倒计时）。
  Future<void> _send(String peer) async {
    // formatter 已在输入时截断；这里再兜一层，防止粘贴/代码路径绕过 formatter。
    final text = _limitChatWidth(_input.text.trim());
    if (peer.isEmpty || text.isEmpty) return;
    _setPhase(_ChatInputPhase.reviewing);

    if (ChatProfanity.contains(text)) {
      // 立即上报服务端累计连续违规；界面仍按 2 秒审核 + 5 秒警告展示。
      final report = ChatModerationStore.report();
      await Future<void>.delayed(const Duration(seconds: 2));
      if (!mounted) return;
      await report;
      if (!mounted) return;
      _setPhase(_ChatInputPhase.warning);
      await Future<void>.delayed(const Duration(seconds: 5));
      if (!mounted) return;
      _setPhase(
        ChatModerationStore.banned
            ? _ChatInputPhase.muted
            : _ChatInputPhase.normal,
      );
      return;
    }

    final result = await ChatStore.send(peer, text);
    if (!mounted) return;
    if (result.ok) {
      ChatModerationStore.noteSuccess();
      _input.clear();
      // 恢复普通输入态：否则成功发送后输入区永久停留在「正在审核此内容...」。
      _setPhase(_ChatInputPhase.normal);
      // 新消息处于待回执状态：把轮询切回 3 秒，防止 read 广播丢失后久等。
      _startSessionPolling();
      return; // 成功即结束，避免继续走到下方失败 Toast。
    } else if (result.error == 'muted') {
      // 本地状态过期时由服务端兜底拦截，并同步剩余禁言时间。
      ChatModerationStore.applyMuted(<String, dynamic>{
        'remaining_seconds': result.remainingSeconds,
      });
      _setPhase(
        ChatModerationStore.banned
            ? _ChatInputPhase.muted
            : _ChatInputPhase.normal,
      );
      return;
    }
    // 失败时保留输入内容，方便重试/排查，并用红色通知明确告知结果。
    AppToasts.showError('消息发送失败', '请检查你的网络连接');
    _setPhase(_ChatInputPhase.normal);
  }

  /// 按钮点击入口：组字未结束时先记下待发送请求，等文字上屏后再发。
  void _requestSend(String peer) {
    if (_phase != _ChatInputPhase.normal || _pendingSendPeer != null) return;
    if (ChatModerationStore.banned) {
      _setPhase(_ChatInputPhase.muted);
      return;
    }
    final composing = _input.value.composing;
    if (composing.isValid && composing.end > composing.start) {
      _pendingSendPeer = peer;
      return;
    }
    _send(peer);
  }

  /// 输入法组字结束（文字上屏）后，补发之前挂起的发送请求。
  void _onInputChanged() {
    final pending = _pendingSendPeer;
    if (pending == null) return;
    final composing = _input.value.composing;
    if (composing.isValid && composing.end > composing.start) return;
    if (_input.text.trim().isEmpty) return;
    _pendingSendPeer = null;
    _send(pending);
  }

  @override
  Widget build(BuildContext context) {
    // 必须监听 selectedUserId：否则切换好友时本组件不重建，顶栏会话人、气泡、
    // 发送目标都会停留在上一位好友（之前顶栏一直不变的根因）。
    return ValueListenableBuilder<String?>(
      valueListenable: FriendCard.selectedUserId,
      builder: (context, selected, _) => ValueListenableBuilder<List<Friend>>(
        valueListenable: FriendStore.list,
        builder: (context, friends, _) {
          final targetId = FriendCard.chatTarget(friends);
          if (targetId == null) {
            // 未选中任何人：消息区与输入框都不显示，只留左侧引导文案。
            // 清掉上一次会话的请求标记与未读轮询，重新选中时可完整重进会话。
            _requestedPeer = null;
            if (_currentPeer.isNotEmpty) {
              ChatStore.unsubscribePeer(_currentPeer);
            }
            _currentPeer = '';
            _stopSessionPolling();
            return Center(
              child: Text(
                '从左边选择对话',
                style: FgText.regular(
                  fontSize: FgType.small,
                  color: Palette.muted,
                ),
              ),
            );
          }
          // 会话切换时清空旧消息并重新拉取云端消息（每个对象只发一次）。
          // 放在 postFrame，避免在 build 期间通知其它 ValueListenableBuilder。
          if (_requestedPeer != targetId) {
            _requestedPeer = targetId;
            // 新会话首帧消息落位时直接显示底部，不播放从顶到底的动画。
            _pendingInitialJump = true;
            _lastMessageCount = 0;
            if (_currentPeer.isNotEmpty) {
              ChatStore.unsubscribePeer(_currentPeer);
            }
            _stopSessionPolling();
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) _enterSession(targetId);
            });
          }
          final peer = targetId;
          _currentPeer = peer;
          final phaseMessage = _phaseMessage();
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 顶部会话名与分割线已按需求去掉，整个区域只留给消息与输入。
              // 消息列表。
              Expanded(
                child: ValueListenableBuilder<List<ChatMessage>>(
                  valueListenable: ChatStore.messages,
                  builder: (context, messages, _) {
                    if (messages.isEmpty) {
                      return Center(
                        child: Text(
                          '暂无消息',
                          style: FgText.regular(
                            fontSize: FgType.small,
                            color: Palette.muted,
                          ),
                        ),
                      );
                    }
                    return FgScrollFade(
                      controller: _controller,
                      builder: (controller) => SingleChildScrollView(
                        controller: controller,
                        physics: const FgScrollPhysics(),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (final message in messages)
                              _ChatBubble(message: message),
                            const SizedBox(height: FgSpacing.gap),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
              // 底部输入区：胶囊内 2 列（① 输入区 ② 发送按钮）。
              // 上下 0.3 格间距只作用于文字列：单行文字 0.6 格 + 上下各 0.3 = 1.2 格；
              // 随行数增至最多 5 行（3.6 格）。按钮列自带 1×1 格、不受上下间距影响，
              // 由 Row 垂直居中，始终完整 1 格显示。
              // 发送中/警告/禁言：整块输入区吞掉点击，输入与按钮替换为居中提示。
              AbsorbPointer(
                absorbing: _phase != _ChatInputPhase.normal,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    minHeight: FriendCard.itemHeight,
                  ),
                  child: Center(
                    // 输入胶囊淡白玻璃：与接收方气泡同色同参数。
                    child: AdaptiveGlass(
                      isInteractive: true,
                      useOwnLayer: true,
                      quality: GlassQuality.minimal,
                      clipBehavior: Clip.none,
                      settings: kWhiteGlassSettings,
                      shape: LiquidRoundedSuperellipse(
                        borderRadius: FgGrid.cell * 0.6,
                      ),
                      child: phaseMessage != null
                          ? SizedBox(
                              width: double.infinity,
                              // 与原输入行同高：0.6 格文字 + 上下各 0.3 格间距 = 1.2 格。
                              // 不能用 itemHeight（1.5 格）：外层 ConstrainedBox 的
                              // minHeight 只撑外层占位，胶囊本身仍跟内容 1.2 格走。
                              height: FgGrid.cell * 1.2,
                              child: Center(child: phaseMessage),
                            )
                          : Row(
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                // 第 1 列：输入区，四周 0.3 格间距（右侧改半间距给按钮）。
                                Expanded(
                                  child: Padding(
                                    padding: const EdgeInsets.only(
                                      left: FgGrid.cell * 0.3,
                                      top: FgGrid.cell * 0.3,
                                      bottom: FgGrid.cell * 0.3,
                                      right: FgSpacing.gap / 2,
                                    ),
                                    child: TextField(
                                      controller: _input,
                                      focusNode: _inputFocus,
                                      maxLines: 5,
                                      minLines: 1,
                                      // 输入的 emoji 转成 [中文名] 纯文本，气泡侧再还原成图片。
                                      inputFormatters: [_emojiFormatter],
                                      textInputAction: TextInputAction.send,
                                      onSubmitted: (_) =>
                                          _requestSend(_currentPeer),
                                      style: FgText.regular(
                                        fontSize: FgType.small,
                                        height:
                                            FgGrid.cell * 0.6 / FgType.small,
                                        color: Palette.text,
                                      ),
                                      // 与评论/气泡同款 0.6 格行高：输入框无法插 WidgetSpan，
                                      // 用 strutStyle 固定行盒，emoji 不撑高输入框、与文字同基线。
                                      strutStyle: StrutStyle(
                                        fontFamily: 'Sarasa',
                                        fontFamilyFallback: FgText.fallback,
                                        fontSize: FgType.small,
                                        height:
                                            FgGrid.cell * 0.6 / FgType.small,
                                        forceStrutHeight: true,
                                      ),
                                      decoration: InputDecoration(
                                        hintText: I18n.tr('输入消息...'),
                                        hintStyle: FgText.regular(
                                          fontSize: FgType.small,
                                          height:
                                              FgGrid.cell * 0.6 / FgType.small,
                                          color: Palette.muted,
                                        ),
                                        border: InputBorder.none,
                                        isDense: true,
                                        contentPadding: EdgeInsets.zero,
                                      ),
                                    ),
                                  ),
                                ),
                                // 第 2 列：胶囊内右间距 0.1 格、1×1 格粉色圆形按钮 + 白色箭头。
                                Padding(
                                  padding: const EdgeInsets.only(
                                    right: FgGrid.cell * 0.1,
                                  ),
                                  child: MouseRegion(
                                    cursor: SystemMouseCursors.click,
                                    child: GestureDetector(
                                      behavior: HitTestBehavior.opaque,
                                      onTap: () => _requestSend(_currentPeer),
                                      child: Container(
                                        width: FgGrid.cell,
                                        height: FgGrid.cell,
                                        decoration: const BoxDecoration(
                                          color: Palette.accent,
                                          shape: BoxShape.circle,
                                        ),
                                        child: Center(
                                          child: Icon(
                                            Icons.arrow_forward,
                                            size: FgGrid.cell * 0.55,
                                            color: Colors.white,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// yyyy/MM/dd HH:mm:ss：聊天时间行固定格式（按本地时间）。
String _formatChatTime(DateTime t) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${t.year}/${two(t.month)}/${two(t.day)} '
      '${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
}

/// 单条消息：气泡 + 下方 0.3 格高时间行。
/// 自己发出靠右粉色、对方靠左淡白色（足够可见，不再用极淡的 10% 白）。
/// 时间行极小字号次要色；自己发出且未读时，时间左侧加粉色「未读」标记。
/// 两行都按收发方两端对齐。
class _ChatBubble extends StatelessWidget {
  const _ChatBubble({required this.message});

  final ChatMessage message;

  @override
  Widget build(BuildContext context) {
    final mine = message.mine;
    return Padding(
      padding: const EdgeInsets.only(bottom: FgSpacing.gap / 2),
      child: Column(
        crossAxisAlignment: mine
            ? CrossAxisAlignment.end
            : CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          // 气泡宽度随聊天区自适应：最多占聊天区宽度 80%，不再固定 8.5 格。
          // Column 的两端对齐给的是松散约束，LayoutBuilder 拿到的 maxWidth
          // 就是聊天区可用宽度；短消息仍按内容自然收缩。
          LayoutBuilder(
            builder: (context, constraints) => ConstrainedBox(
              constraints: BoxConstraints(maxWidth: constraints.maxWidth * 0.8),
              child: Container(
                // 四边各 0.3 格内边距，文字 0.6 格一行。
                padding: const EdgeInsets.all(FgGrid.cell * 0.3),
                decoration: BoxDecoration(
                  color: mine ? Palette.chatPinkGlass : Palette.chatWhiteGlass,
                  borderRadius: BorderRadius.circular(8),
                ),
                // 与动态评论同款 emoji 处理：字形裁切后按 0.5×0.5 格
                // middle 对齐插入，strutStyle 固定 0.6 格行高。
                child: RichText(
                  strutStyle: StrutStyle(
                    fontFamily: 'Sarasa',
                    fontFamilyFallback: FgText.fallback,
                    fontSize: FgType.small,
                    height: FgGrid.cell * 0.6 / FgType.small,
                    forceStrutHeight: true,
                  ),
                  text: TextSpan(
                    children: chatEmojiSpans(
                      message.content,
                      FgText.regular(
                        fontSize: FgType.small,
                        height: FgGrid.cell * 0.6 / FgType.small,
                        color: Palette.text,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          // 时间行：上下各 0.15 格留白（合计 0.3 格），文字用自然行高，
          // 不再用固定 0.3 格 SizedBox 裁剪——10px 极小字号自然行高约 12px，
          // 固定 9.6px 会把下缘像素切掉。垂直居中、按收发方两端对齐。
          Padding(
            padding: const EdgeInsets.symmetric(vertical: FgGrid.cell * 0.15),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                // 自己发出且对方未读：时间左边加粉色「未读」。
                if (mine && !message.isRead) ...[
                  Text(
                    '未读',
                    style: FgText.regular(
                      fontSize: FgType.tiny,
                      color: Palette.accent,
                    ),
                  ),
                  const SizedBox(width: FgSpacing.gap / 2),
                ],
                Text(
                  _formatChatTime(message.createdAt),
                  style: FgText.regular(
                    fontSize: FgType.tiny,
                    color: Palette.muted,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 好友卡底部指示条：整条底部间距为热区，点击切换最大化。
class FriendHintCapsule extends StatefulWidget {
  const FriendHintCapsule({super.key});

  @override
  State<FriendHintCapsule> createState() => _FriendHintCapsuleState();
}

class _FriendHintCapsuleState extends State<FriendHintCapsule> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: FriendCard.toggleMaximized,
        child: Center(
          child: AnimatedContainer(
            duration: FgMotion.of(150),
            curve: Curves.easeOutCubic,
            width: FriendCard.hintWidth,
            height: FriendCard.hintHeight,
            decoration: BoxDecoration(
              color: _hovered ? Palette.accent : Palette.muted,
              borderRadius: BorderRadius.circular(FriendCard.hintHeight / 2),
            ),
          ),
        ),
      ),
    );
  }
}

/// 列间竖直分割线：零宽，线画在中央（相邻两列 padding 合成 1 格间距）。
class _ColumnDivider extends StatelessWidget {
  const _ColumnDivider();

  @override
  Widget build(BuildContext context) {
    return const VerticalDivider(
      width: 0,
      thickness: 1,
      color: Color(0x38FFFFFF),
    );
  }
}

/// 自己的头像：hover 叠黑色半透明遮罩 + 简约箭头，点击切换收起/展开。
/// 展开态显示右箭头（点击收起），收起态显示水平翻转的左箭头（点击展开）。
/// 遮罩用 AnimatedOpacity 只覆盖 1.2 格头像本身，不触及背景子树，不会灰屏。
class _SelfAvatarToggle extends StatefulWidget {
  const _SelfAvatarToggle({required this.collapsed, required this.child});

  final Widget child;
  final bool collapsed;

  @override
  State<_SelfAvatarToggle> createState() => _SelfAvatarToggleState();
}

class _SelfAvatarToggleState extends State<_SelfAvatarToggle> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final size = FriendCard.avatarSize;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          // 最大化态下点自己头像要一步回到最小态，只改 collapsed 会被
          // maximized 的宽度覆盖，所以统一走 collapseToMin。
          if (FriendCard.maximized.value) {
            FriendCard.collapseToMin();
          } else {
            FriendCard.toggleCollapsed();
          }
        },
        child: SizedBox(
          width: size,
          height: size,
          child: Stack(
            alignment: Alignment.center,
            children: [
              widget.child,
              IgnorePointer(
                child: AnimatedOpacity(
                  opacity: _hovered ? 1 : 0,
                  duration: FgMotion.of(180),
                  curve: Curves.easeOutCubic,
                  child: ClipOval(
                    child: Container(
                      width: size,
                      height: size,
                      color: const Color(0x99000000),
                      child: Center(
                        child: Icon(
                          widget.collapsed
                              ? Icons.chevron_left
                              : Icons.chevron_right,
                          size: size * 0.55,
                          color: Palette.text,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
