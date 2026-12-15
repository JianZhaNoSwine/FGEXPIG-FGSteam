import 'dart:async';

import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../account/message_store.dart';
import '../currency/currency.dart';
import '../theme/fade_edge.dart';
import '../theme/fg_ui.dart';
import '../theme/grid.dart';
import '../theme/palette.dart';
import '../theme/scroll_behavior.dart';
import '../theme/spacing.dart';
import '../theme/typography.dart';
import 'currency_bar.dart' show CurrencyIcon;
import 'dynamic_card.dart' show bodyEmojiSpans;
import 'glass_button.dart' show kSurfaceGlassSettings;

/// 个人邮箱页。标题「个人邮箱」由 AppShell 在非导航页的胶囊带位置渲染，
/// 这里只绘制内容区：标题下 1 间距起，底部留 1 行。
class MailPage extends StatefulWidget {
  const MailPage({super.key});

  @override
  State<MailPage> createState() => _MailPageState();
}

class _MailPageState extends State<MailPage> {
  /// 与动态卡正文完全相同的行高口径：0.6 格 emoji 占位 / small 字号。
  static const double _bodyHeight = (FgGrid.cell * 0.6) / FgType.small;

  int? _selectedId;
  /// 无附件邮件打开即自动归档；记录已发起的 id，避免 rebuild 重复调用 RPC。
  final Set<int> _autoArchiveRequested = <int>{};
  final FgScrollController _listScroll = FgScrollController();
  final FgScrollController _contentScroll = FgScrollController();

  @override
  void initState() {
    super.initState();
    unawaited(MessageStore.load());
  }

  @override
  void dispose() {
    _listScroll.dispose();
    _contentScroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<List<MailItem>>(
      valueListenable: MessageStore.items,
      builder: (context, items, _) {
        // 默认选中第一封；选中项被移除时回退到第一封。
        final selectedId = _selectedId;
        MailItem? selected;
        for (final item in items) {
          if (item.id == selectedId) {
            selected = item;
            break;
          }
        }
        selected ??= items.isEmpty ? null : items.first;

        // 无附件邮件没有领取动作：进入详情即静默归档，重复查看不会再次请求。
        if (selected != null &&
            !selected.hasAttachment &&
            !selected.isRead &&
            !_autoArchiveRequested.contains(selected.id)) {
          _autoArchiveRequested.add(selected.id);
          final id = selected.id;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            unawaited(_autoArchive(id));
          });
        }

        return Padding(
          padding: EdgeInsets.only(
            top: FgGrid.cell + FgSpacing.gap,
            bottom: FgGrid.cell,
          ),
          child: Center(
            child: SizedBox(
              width: FgGrid.cell * 27,
              height: FgGrid.cell * 15,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: GlassContainer(
                  useOwnLayer: true,
                  quality: GlassQuality.minimal,
                  settings: kSurfaceGlassSettings,
                  shape: const LiquidRoundedSuperellipse(borderRadius: 16),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // 左 4：邮件列表（平滑滚轮 + 上下边缘虚化）。
                      SizedBox(
                        width: FgGrid.cell * 27 * 0.4,
                        child: _buildList(items, selected?.id),
                      ),
                      // 无间距分割线。
                      const SizedBox(
                        width: 1,
                        child: ColoredBox(color: Color(0x33FFFFFF)),
                      ),
                      // 右 6：邮件详情。
                      Expanded(
                        child: _buildDetail(selected),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildList(List<MailItem> items, int? selectedId) {
    if (items.isEmpty) {
      return Center(
        child: Text(
          '暂无邮件',
          style: FgText.regular(
            fontSize: FgType.small,
            color: Palette.muted,
          ),
        ),
      );
    }
    return FgScrollFade(
      controller: _listScroll,
      builder: (controller) => ListView.builder(
        controller: controller,
        physics: const FgScrollPhysics(),
        padding: const EdgeInsets.all(FgSpacing.gap),
        itemCount: items.length,
        itemBuilder: (context, index) {
          final item = items[index];
          final selected = item.id == selectedId;
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              setState(() => _selectedId = item.id);
              _scrollContentToTop();
            },
            child: Container(
              margin: const EdgeInsets.only(bottom: FgSpacing.gap / 2),
              padding: const EdgeInsets.symmetric(
                horizontal: FgSpacing.gap,
                vertical: FgSpacing.gap / 2,
              ),
              decoration: BoxDecoration(
                color: selected
                    ? Palette.accentSoft
                    : const Color(0x14FFFFFF),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    item.title,
                    translate: false,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: FgText.regular(
                      fontSize: FgType.small,
                      // 已读次要色、未读主要色；不再使用粉色圆点。
                      color: item.isRead ? Palette.muted : Palette.text,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    _formatTime(item.createdAt),
                    translate: false,
                    style: FgText.regular(
                      fontSize: FgType.tiny,
                      color: Palette.muted,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  static String _formatTime(DateTime time) {
    final m = time.month.toString().padLeft(2, '0');
    final d = time.day.toString().padLeft(2, '0');
    final h = time.hour.toString().padLeft(2, '0');
    final min = time.minute.toString().padLeft(2, '0');
    return '${time.year}-$m-$d $h:$min';
  }

  void _scrollContentToTop() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_contentScroll.hasClients) return;
      _contentScroll.animateTo(
        0.0,
        duration: FgScrollController.wheelDuration,
        curve: FgScrollController.wheelCurve,
      );
    });
  }

  /// 自动已读失败时移除标记，下次查看该邮件可重试。
  Future<void> _autoArchive(int id) async {
    final ok = await MessageStore.archive(id, silent: true);
    if (!ok && mounted) _autoArchiveRequested.remove(id);
  }

  Widget _buildDetail(MailItem? item) {
    if (item == null) {
      return Center(
        child: Text(
          '选择一封邮件',
          style: FgText.regular(
            fontSize: FgType.small,
            color: Palette.muted,
          ),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 上 2 格：仅标题，垂直居中，不显示日期。
        SizedBox(
          height: FgGrid.cell * 2,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: FgSpacing.gap),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                item.title,
                translate: false,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: FgText.regular(
                  fontSize: FgType.medium,
                  color: Palette.text,
                ),
              ),
            ),
          ),
        ),
        // 无间距分割线。
        const SizedBox(
          height: 1,
          child: ColoredBox(color: Color(0x33FFFFFF)),
        ),
        // 中间：正文，emoji 行内处理与库存动态正文完全一致。
        Expanded(
          child: FgScrollFade(
            controller: _contentScroll,
            builder: (controller) => SingleChildScrollView(
              controller: controller,
              physics: const FgScrollPhysics(),
              padding: const EdgeInsets.all(FgSpacing.gap),
              child: RichText(
                strutStyle: StrutStyle(
                  fontFamily: 'Sarasa',
                  fontFamilyFallback: FgText.fallback,
                  fontSize: FgType.small,
                  height: _bodyHeight,
                  forceStrutHeight: true,
                ),
                text: TextSpan(
                  children: bodyEmojiSpans(
                    item.content.isEmpty ? '（暂无正文）' : item.content,
                    FgText.regular(
                      fontSize: FgType.small,
                      color: Palette.text,
                      height: _bodyHeight,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        // 无附件邮件不保留附件/按钮行，正文占满剩余空间。
        if (item.hasAttachment)
          const SizedBox(
            height: 1,
            child: ColoredBox(color: Color(0x33FFFFFF)),
          ),
        // 下 2 格：附件 + 最右归档按钮。
        if (item.hasAttachment)
          SizedBox(
            height: FgGrid.cell * 2,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: FgSpacing.gap),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: _attachments(item),
                    ),
                  ),
                  const SizedBox(width: FgSpacing.gap),
                  Align(
                    alignment: Alignment.centerRight,
                    child: item.isRead
                        ? Text(
                            '已归档',
                            style: FgText.regular(
                              fontSize: FgType.small,
                              color: Palette.muted,
                            ),
                          )
                        : _ArchiveButton(
                            label: '领取',
                            onTap: () =>
                                unawaited(MessageStore.archive(item.id)),
                          ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  /// 每个附件：1×1 格图标 + 0.25 格间距 + 小字号数字；附件之间 1 格间距。
  List<Widget> _attachments(MailItem item) {
    final result = <Widget>[];
    void add(Currency currency, int amount) {
      if (result.isNotEmpty) {
        result.add(const SizedBox(width: FgGrid.cell));
      }
      result.add(
        Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            SizedBox(
              width: FgGrid.cell,
              height: FgGrid.cell,
              child: CurrencyIcon(currency: currency, size: FgGrid.cell),
            ),
            const SizedBox(width: FgGrid.cell / 4),
            Text(
              '$amount',
              translate: false,
              style: FgText.regular(
                fontSize: FgType.small,
                color: Palette.text,
              ),
            ),
          ],
        ),
      );
    }

    // 附件显示顺序：猪币 → 猪片 → 猪石 → 补签卡。
    final coin = item.giftCoin ?? 0;
    final zhupian = item.giftZhupian ?? 0;
    final stone = item.giftStone ?? 0;
    final makeupCard = item.giftMakeupCard ?? 0;
    if (coin > 0) {
      add(Currency.coin, coin);
    }
    if (zhupian > 0) {
      add(Currency.zhupian, zhupian);
    }
    if (stone > 0) {
      add(Currency.stone, stone);
    }
    if (makeupCard > 0) {
      add(Currency.makeupCard, makeupCard);
    }
    return result;
  }
}

/// 附件领取按钮：不透明粉色圆角矩形，文字为主要色白色，悬停显示可点击光标。
/// 无附件邮件没有此按钮，打开详情即自动已读。
class _ArchiveButton extends StatelessWidget {
  const _ArchiveButton({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          height: FgGrid.cell,
          padding: const EdgeInsets.symmetric(horizontal: FgSpacing.gap),
          decoration: BoxDecoration(
            color: Palette.accent,
            borderRadius: BorderRadius.circular(8),
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            style: FgText.regular(
              fontSize: FgType.small,
              color: Palette.text,
            ),
          ),
        ),
      ),
    );
  }
}
