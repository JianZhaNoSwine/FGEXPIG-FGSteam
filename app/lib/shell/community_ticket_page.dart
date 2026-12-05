import 'package:flutter/services.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../account/auth_store.dart';
import '../account/ticket_store.dart';
import '../i18n/i18n.dart';
import '../theme/fade_edge.dart';
import '../theme/fg_ui.dart';
import '../theme/grid.dart';
import '../theme/motion.dart';
import '../theme/palette.dart';
import '../theme/scroll_behavior.dart';
import '../theme/spacing.dart';
import '../theme/typography.dart';
import 'app_toast.dart';
import 'glass_button.dart'
    show
        FgPinkCapsuleFeedback,
        kPinkCapsuleHover,
        kPinkGlassSettings,
        kSurfaceGlassSettings,
        kWhiteGlassSettings;
import 'store_carousel.dart' show StoreCardRadius;

/// 社区「添加」工单页：与充值页同款两列布局——上沿 1 间距，左列大输入卡、
/// 1 格分割线、右列固定 7.5 格。左列整张卡都是可滚动输入区（0.6 格行高、
/// 输入上限与聊天同规则）；右列自上而下为标题卡、类型选择卡，底部固定
/// 1.5 格高的「立即提交」按钮，点击直接提交工单。
class CommunityTicketPage extends StatefulWidget {
  const CommunityTicketPage({super.key});

  @override
  State<CommunityTicketPage> createState() => _CommunityTicketPageState();
}

class _CommunityTicketPageState extends State<CommunityTicketPage> {
  final FgScrollController _contentScroll = FgScrollController();
  final TextEditingController _contentInput = TextEditingController();
  final TextEditingController _titleInput = TextEditingController();
  final FocusNode _contentFocus = FocusNode();
  final FocusNode _titleFocus = FocusNode();
  final _WidthLimitFormatter _widthLimit = const _WidthLimitFormatter();

  /// 五选一，默认「游戏评测」。
  int _selectedType = 0;
  bool _submitting = false;

  @override
  void dispose() {
    _contentScroll.dispose();
    _contentInput.dispose();
    _titleInput.dispose();
    _contentFocus.dispose();
    _titleFocus.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_submitting) return;
    final title = _titleInput.text.trim();
    final content = _contentInput.text.trim();
    if (title.isEmpty) {
      AppToasts.showError('无法提交', '请输入工单标题');
      return;
    }
    if (content.isEmpty) {
      AppToasts.showError('无法提交', '请描述你的诉求');
      return;
    }
    if (AuthStore.token == null || AuthStore.token!.isEmpty) {
      AppToasts.showError('无法提交', '请先登录后再提交工单');
      return;
    }
    _contentFocus.unfocus();
    _titleFocus.unfocus();
    setState(() => _submitting = true);
    final result = await TicketStore.submit(
      type: ticketTypes[_selectedType],
      title: title,
      content: content,
    );
    if (!mounted) return;
    setState(() => _submitting = false);
    if (!result.ok) {
      // 网络失败已由 TicketStore 提示；这里覆盖服务端拒绝，文案统一，
      // AppToasts 按标题+正文去重，不会重复弹出。
      AppToasts.showError('提交失败', '请检查你的网络连接');
      return;
    }
    _titleInput.clear();
    _contentInput.clear();
    _contentScroll.resetToOffset(0);
    AppToasts.show('提交成功', '工单已提交');
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      // 上沿留 1 间距，与充值页/排行榜页一致。
      final height = constraints.maxHeight - FgSpacing.gap;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: FgSpacing.gap),
          SizedBox(
            height: height,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: _ContentCard(
                    controller: _contentInput,
                    focus: _contentFocus,
                    scroll: _contentScroll,
                    formatter: _widthLimit,
                  ),
                ),
                const VerticalDivider(
                  width: FgGrid.cell,
                  thickness: 1,
                  color: Color(0x38FFFFFF),
                ),
                SizedBox(
                  width: FgGrid.cell * 7.5,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(
                        height: FgGrid.cell * 3,
                        child: _TitleCard(
                          controller: _titleInput,
                          focus: _titleFocus,
                        ),
                      ),
                      const SizedBox(height: FgSpacing.gap),
                      _TypeCard(
                        selected: _selectedType,
                        onChanged: (index) {
                          if (index == _selectedType) return;
                          setState(() => _selectedType = index);
                        },
                      ),
                      const Spacer(),
                      const SizedBox(height: FgSpacing.gap),
                      SizedBox(
                        height: FgGrid.cell * 1.5,
                        child: AnimatedBuilder(
                          animation: Listenable.merge([
                            _titleInput,
                            _contentInput,
                          ]),
                          builder: (context, _) => _SubmitButton(
                            enabled:
                                !_submitting &&
                                _titleInput.text.trim().isNotEmpty &&
                                _contentInput.text.trim().isNotEmpty,
                            label: _submitting ? '提交中...' : '立即提交',
                            onTap: _submit,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      );
    },
  );
}

/// 左列整卡输入区：玻璃卡在外层（不进 ShaderMask），内部四周 1 间距，
/// 滚动区套统一平滑虚化；文本框 0.6 格行高，未输入显示占位提示。
class _ContentCard extends StatelessWidget {
  const _ContentCard({
    required this.controller,
    required this.focus,
    required this.scroll,
    required this.formatter,
  });

  final TextEditingController controller;
  final FocusNode focus;
  final FgScrollController scroll;
  final TextInputFormatter formatter;

  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      color: Palette.chatWhiteGlass,
      borderRadius: BorderRadius.circular(StoreCardRadius.value),
    ),
    child: Padding(
      padding: const EdgeInsets.all(FgSpacing.gap),
      child: FgScrollFade(
        controller: scroll,
        builder: (scrollController) => SingleChildScrollView(
          controller: scrollController,
          physics: const FgScrollPhysics(),
          child: TextField(
            controller: controller,
            focusNode: focus,
            maxLines: null,
            minLines: null,
            inputFormatters: [formatter],
            style: FgText.regular(
              fontSize: FgType.small,
              height: FgGrid.cell * 0.6 / FgType.small,
              color: Palette.text,
            ),
            // 0.6 格固定行盒：与聊天输入/气泡同款，换行不撑高。
            strutStyle: StrutStyle(
              fontFamily: 'Sarasa',
              fontFamilyFallback: FgText.fallback,
              fontSize: FgType.small,
              height: FgGrid.cell * 0.6 / FgType.small,
              forceStrutHeight: true,
            ),
            decoration: InputDecoration(
              hintText: I18n.tr('描述你的诉求...'),
              hintStyle: FgText.regular(
                fontSize: FgType.small,
                height: FgGrid.cell * 0.6 / FgType.small,
                color: Palette.muted,
              ),
              border: InputBorder.none,
              isDense: true,
              contentPadding: EdgeInsets.zero,
            ),
          ),
        ),
      ),
    ),
  );
}

/// 标题卡：与购物车页优惠码卡同款——上下各 1 间距内边距，两行各 1 格，
/// 第一行「工单标题」，第二行圆角矩形输入框，提示文本「输入标题」。
class _TitleCard extends StatelessWidget {
  const _TitleCard({required this.controller, required this.focus});

  final TextEditingController controller;
  final FocusNode focus;

  @override
  Widget build(BuildContext context) => _glass(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: FgGrid.cell,
          child: Align(
            alignment: Alignment.centerLeft,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                '工单标题',
                maxLines: 1,
                marquee: false,
                style: FgText.regular(
                  fontSize: FgType.small,
                  color: Palette.text,
                ),
              ),
            ),
          ),
        ),
        SizedBox(
          height: FgGrid.cell,
          child: Container(
            decoration: BoxDecoration(
              color: Palette.chatWhiteGlass,
              borderRadius: BorderRadius.circular(FgGrid.cell / 2),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: FgSpacing.gap),
              child: TextField(
                controller: controller,
                focusNode: focus,
                maxLines: 1,
                textAlignVertical: TextAlignVertical.center,
                style: FgText.regular(
                  fontSize: FgType.small,
                  color: Palette.text,
                ),
                decoration: InputDecoration(
                  hintText: I18n.tr('输入标题'),
                  hintStyle: FgText.regular(
                    fontSize: FgType.small,
                    color: Palette.muted,
                  ),
                  border: InputBorder.none,
                  isDense: true,
                  contentPadding: EdgeInsets.zero,
                ),
              ),
            ),
          ),
        ),
      ],
    ),
  );
}

/// 类型选择卡：与心愿单右列排序卡同款玻璃容器——标题「工单类型」+
/// 5 个单选项，hover 整行淡白底，选中粉色玻璃圆点。
class _TypeCard extends StatelessWidget {
  const _TypeCard({required this.selected, required this.onChanged});

  final int selected;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      color: Palette.chatWhiteGlass,
      borderRadius: BorderRadius.circular(StoreCardRadius.value),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: FgSpacing.gap),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: FgSpacing.gap),
            child: SizedBox(
              height: FgGrid.cell,
              child: Align(
                alignment: Alignment.centerLeft,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    '工单类型',
                    maxLines: 1,
                    marquee: false,
                    style: FgText.regular(
                      fontSize: FgType.small,
                      color: Palette.text,
                    ),
                  ),
                ),
              ),
            ),
          ),
          for (var i = 0; i < ticketTypes.length; i++)
            _RadioRow(
              label: ticketTypes[i],
              checked: selected == i,
              onTap: () => onChanged(i),
            ),
        ],
      ),
    ),
  );
}

class _RadioRow extends StatefulWidget {
  const _RadioRow({
    required this.label,
    required this.checked,
    required this.onTap,
  });

  final String label;
  final bool checked;
  final VoidCallback onTap;

  @override
  State<_RadioRow> createState() => _RadioRowState();
}

class _RadioRowState extends State<_RadioRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) => MouseRegion(
    cursor: SystemMouseCursors.click,
    onEnter: (_) => setState(() => _hover = true),
    onExit: (_) => setState(() => _hover = false),
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap,
      child: AnimatedContainer(
        duration: FgMotion.of(160),
        color: _hover ? const Color(0x14FFFFFF) : Colors.transparent,
        height: FgGrid.cell,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: FgSpacing.gap),
          child: Row(
            children: [
              SizedBox(
                width: FgType.small,
                height: FgType.small,
                child: AdaptiveGlass(
                  quality: GlassQuality.minimal,
                  useOwnLayer: true,
                  settings: widget.checked
                      ? kPinkGlassSettings
                      : kWhiteGlassSettings,
                  shape: const LiquidRoundedSuperellipse(borderRadius: 99),
                  child: const SizedBox.expand(),
                ),
              ),
              const SizedBox(width: FgSpacing.gap * 0.5),
              Expanded(
                child: Text(
                  widget.label,
                  maxLines: 1,
                  style: FgText.regular(
                    fontSize: FgType.small,
                    color: widget.checked ? Palette.text : Palette.muted,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// 立即提交：与充值/购物车页同款粉色胶囊，中字号文字。
/// 与输入框同组 TapRegion：提交按钮在输入态点击仍直接提交（用户要求）。
class _SubmitButton extends StatelessWidget {
  const _SubmitButton({
    required this.enabled,
    required this.label,
    required this.onTap,
  });

  final bool enabled;
  final String label;
  final VoidCallback onTap;

  static const double _radius = 24;

  @override
  Widget build(BuildContext context) => TapRegion(
    groupId: EditableText,
    child: FgPinkCapsuleFeedback(
      enabled: enabled,
      onPressed: onTap,
      builder: (hovered, _) => AdaptiveGlass(
        shape: const LiquidRoundedSuperellipse(borderRadius: _radius),
        settings: kSurfaceGlassSettings,
        quality: GlassQuality.minimal,
        child: Container(
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(_radius),
            color: !enabled
                ? const Color(0x59595959)
                : (hovered ? kPinkCapsuleHover : Palette.accent),
          ),
          child: Text(
            label,
            maxLines: 1,
            marquee: false,
            style: FgText.regular(
              fontSize: FgType.medium,
              color: !enabled ? const Color(0xCCFFFFFF) : Colors.white,
            ),
          ),
        ),
      ),
    ),
  );
}

/// 玻璃卡：与购物车页优惠码卡一致的底色与圆角。
Widget _glass({required Widget child}) => Container(
  decoration: BoxDecoration(
    color: Palette.chatWhiteGlass,
    borderRadius: BorderRadius.circular(StoreCardRadius.value),
  ),
  child: Padding(padding: const EdgeInsets.all(FgSpacing.gap), child: child),
);

/// 输入上限：与聊天同规则——按显示宽度计算（全角算 2、半角算 1），
/// 上限 500，按 Unicode 标量截断不拆代理对；组字期间不处理，避免打断中文输入。
class _WidthLimitFormatter extends TextInputFormatter {
  const _WidthLimitFormatter();

  static const int maxDisplayWidth = 500;

  static bool _isHalfWidth(int rune) =>
      rune < 0x80 || (rune >= 0xFF61 && rune <= 0xFF9F);

  static int _displayWidth(String text) {
    var width = 0;
    for (final rune in text.runes) {
      width += _isHalfWidth(rune) ? 1 : 2;
    }
    return width;
  }

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    if (newValue.composing.isValid) return newValue;
    final text = newValue.text;
    if (_displayWidth(text) <= maxDisplayWidth) return newValue;
    final buffer = StringBuffer();
    var width = 0;
    for (final rune in text.runes) {
      final runeWidth = _isHalfWidth(rune) ? 1 : 2;
      if (width + runeWidth > maxDisplayWidth) break;
      buffer.writeCharCode(rune);
      width += runeWidth;
    }
    final limited = buffer.toString();
    final caret = limited.length.clamp(0, limited.length);
    return TextEditingValue(
      text: limited,
      selection: TextSelection.collapsed(offset: caret),
      composing: TextRange.empty,
    );
  }
}
