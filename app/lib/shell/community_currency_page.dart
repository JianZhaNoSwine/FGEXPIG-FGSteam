import 'dart:io';
import 'dart:typed_data';

import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../account/auth_store.dart';
import '../account/payment_qr_store.dart';
import '../currency/currency.dart';
import '../currency/currency_packages.dart';
import '../currency/currency_store.dart';
import '../i18n/i18n.dart';
import '../theme/fade_edge.dart';
import '../theme/fg_ui.dart';
import '../theme/grid.dart';
import '../theme/scroll_behavior.dart';
import '../theme/palette.dart';
import '../theme/spacing.dart';
import '../theme/typography.dart';
import 'app_toast.dart';
import 'glass_button.dart'
    show FgPinkCapsuleFeedback, kPinkCapsuleHover, kSurfaceGlassSettings;
import 'store_carousel.dart' show StoreCardRadius;

/// 支付方式：仅决定弹出的二维码图片，不涉及真实下单/回调。
enum _PayMethod {
  wechat(key: 'wx', label: '微信支付'),
  alipay(key: 'zfb', label: '支付宝支付');

  const _PayMethod({required this.key, required this.label});

  /// 362_commu_payment.method：只向服务端传这个标识，二维码图片不落本地。
  final String key;
  final String label;
}

/// 社区「猪石购买」页：与购物车页同款两列布局——左侧 8 档充值卡平分、
/// 1 格分割线、右列固定 7.5 格。右列是撑满的统计卡和固定 1.5 格高的
/// 「立即支付」按钮；统计卡内部内容底对齐。支付按钮点击后右列改为
/// 二维码浮层，底部圆形关闭按钮退出。充值不支持优惠码。
class CommunityCurrencyPage extends StatefulWidget {
  const CommunityCurrencyPage({super.key});

  @override
  State<CommunityCurrencyPage> createState() => _CommunityCurrencyPageState();
}

class _CommunityCurrencyPageState extends State<CommunityCurrencyPage> {
  final TextEditingController _amountInput = TextEditingController();
  final FocusNode _amountFocus = FocusNode();

  /// 选中的档位下标：0~6 固定档，7 自定义；默认第一档。
  int _selectedTier = 0;

  /// 自定义金额（元）。
  int _customYuan = 0;

  _PayMethod _payMethod = _PayMethod.wechat;

  /// 是否显示二维码浮层。
  bool _qrOpen = false;

  /// 二维码只从云端令牌 RPC 取，解码后留在内存；不写本地文件。
  Uint8List? _qrBytes;
  bool _qrLoading = false;
  String? _qrError;

  /// 支付按钮被按下时金额是否还在输入态：是则本次只退出输入、不弹二维码。
  bool _cancelPayForInput = false;

  @override
  void dispose() {
    _amountInput.dispose();
    _amountFocus.dispose();
    super.dispose();
  }

  void _onPayPointerDown() {
    _cancelPayForInput = _amountFocus.hasFocus;
    if (_cancelPayForInput) _amountFocus.unfocus();
  }

  Future<void> _onPayTap(int yuan) async {
    if (_cancelPayForInput) {
      _amountFocus.unfocus();
      return;
    }
    if (yuan <= 0) return;
    final token = AuthStore.token;
    final userId = AuthStore.currentUserId;
    if (token == null || token.isEmpty || userId == null || userId.isEmpty) {
      AppToasts.show('请先登录', '登录后才能查看收款二维码');
      return;
    }
    final cached = PaymentQrStore.cached(_payMethod.key);
    setState(() {
      _qrOpen = true;
      _qrBytes = cached;
      _qrLoading = cached == null;
      _qrError = null;
    });
    if (cached != null) return;
    final bytes = await PaymentQrStore.load(_payMethod.key);
    if (!mounted || !_qrOpen) return;
    setState(() {
      _qrBytes = bytes;
      _qrLoading = false;
      _qrError = bytes == null ? '二维码加载失败，请稍后重试' : null;
    });
  }

  /// 当前金额与猪石。
  ({int yuan, int stone}) _current() {
    if (_selectedTier < CurrencyPackages.tiers.length) {
      final tier = CurrencyPackages.tiers[_selectedTier];
      return (yuan: tier.yuan, stone: tier.stone);
    }
    final yuan = _customYuan;
    return (yuan: yuan, stone: CurrencyPackages.bestStone(yuan));
  }

  void _selectTier(int index) {
    setState(() => _selectedTier = index);
  }

  void _onAmountChanged(String raw) {
    final digits = raw.replaceAll(RegExp(r'[^0-9]'), '');
    final value = int.tryParse(digits) ?? 0;
    // 最多 4 位（上限 9999），同时避免背包 dp 分配过大数组。
    final yuan = value > 9999 ? 9999 : value;
    // 规范化：去前导 0、空串显示为空；始终回写文本框以消除无意义 0。
    final text = yuan == 0 ? '' : '$yuan';
    if (raw != text) {
      _amountInput.value = _amountInput.value.copyWith(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
    }
    setState(() {
      _customYuan = yuan;
      _selectedTier = CurrencyPackages.tiers.length;
    });
  }

  @override
  Widget build(BuildContext context) =>
      ValueListenableBuilder<Map<Currency, int>>(
        valueListenable: CurrencyStore.balances,
        builder: (context, balances, _) {
          final balance = balances[Currency.stone] ?? 0;
          final current = _current();
          return LayoutBuilder(
            builder: (context, constraints) {
              // 整体上沿留 1 间距（与社区排行榜页一致），内部高度相应扣减。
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
                          child: _TierGrid(
                            height: height,
                            selected: _selectedTier,
                            amountController: _amountInput,
                            amountFocus: _amountFocus,
                            onSelect: _selectTier,
                            onAmountChanged: _onAmountChanged,
                          ),
                        ),
                        const VerticalDivider(
                          width: FgGrid.cell,
                          thickness: 1,
                          color: Color(0x38FFFFFF),
                        ),
                        SizedBox(
                          width: FgGrid.cell * 7.5,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Expanded(
                                    child: _CalculationCard(
                                      balance: balance,
                                      yuan: current.yuan,
                                      stone: current.stone,
                                      method: _payMethod,
                                      onMethod: (method) {
                                        setState(() => _payMethod = method);
                                      },
                                    ),
                                  ),
                                  const SizedBox(height: FgSpacing.gap),
                                  SizedBox(
                                    height: FgGrid.cell * 1.5,
                                    child: _PayButton(
                                      enabled: current.yuan > 0,
                                      label: '立即支付',
                                      onPointerDown: _onPayPointerDown,
                                      onTap: () => _onPayTap(current.yuan),
                                    ),
                                  ),
                                ],
                              ),
                              if (_qrOpen)
                                _QrOverlay(
                                  method: _payMethod,
                                  bytes: _qrBytes,
                                  loading: _qrLoading,
                                  error: _qrError,
                                  onClose: () =>
                                      setState(() => _qrOpen = false),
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
        },
      );
}

/// 左列 8 档充值卡：2 列 4 行平分，只有左列滚动；选中整行高亮。
class _TierGrid extends StatelessWidget {
  const _TierGrid({
    required this.height,
    required this.selected,
    required this.amountController,
    required this.amountFocus,
    required this.onSelect,
    required this.onAmountChanged,
  });

  final double height;
  final int selected;
  final TextEditingController amountController;
  final FocusNode amountFocus;
  final ValueChanged<int> onSelect;
  final ValueChanged<String> onAmountChanged;

  static const int _crossAxisCount = 2;

  @override
  Widget build(BuildContext context) {
    final rows = (CurrencyPackages.tiers.length + 1) / _crossAxisCount;
    final rowCount = rows.ceil();
    final extent = (height - FgSpacing.gap * (rowCount - 1)) / rowCount;
    return FgScrollFade(
      builder: (controller) => GridView.builder(
        controller: controller,
        physics: const FgScrollPhysics(),
        padding: EdgeInsets.zero,
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: _crossAxisCount,
          crossAxisSpacing: FgSpacing.gap,
          mainAxisSpacing: FgSpacing.gap,
          mainAxisExtent: extent,
        ),
        itemCount: CurrencyPackages.tiers.length + 1,
        itemBuilder: (context, index) => _TierCard(
          index: index,
          selected: selected == index,
          amountController: amountController,
          amountFocus: amountFocus,
          onSelect: () => onSelect(index),
          onAmountChanged: onAmountChanged,
        ),
      ),
    );
  }
}

/// 单个充值档位卡：左半边两行文字（垂直居中、左对齐），右半边 ch 图。
/// 自定义档第一行显示「自定义」，第二行是金额输入框。
class _TierCard extends StatefulWidget {
  const _TierCard({
    required this.index,
    required this.selected,
    required this.amountController,
    required this.amountFocus,
    required this.onSelect,
    required this.onAmountChanged,
  });

  final int index;
  final bool selected;
  final TextEditingController amountController;
  final FocusNode amountFocus;
  final VoidCallback onSelect;
  final ValueChanged<String> onAmountChanged;

  @override
  State<_TierCard> createState() => _TierCardState();
}

class _TierCardState extends State<_TierCard> {
  bool _hovered = false;
  bool _inputMode = false;

  @override
  void initState() {
    super.initState();
    _inputMode = widget.amountFocus.hasFocus;
    widget.amountFocus.addListener(_onFocusChanged);
  }

  @override
  void dispose() {
    widget.amountFocus.removeListener(_onFocusChanged);
    super.dispose();
  }

  void _onFocusChanged() {
    if (!mounted) return;
    final focused = widget.amountFocus.hasFocus;
    if (focused != _inputMode) setState(() => _inputMode = focused);
  }

  /// ch1~ch8 原图像素尺寸（透明底宝石钱袋，画布本身由小到大）。
  /// 以 ch8 为最大基准，所有图共用同一缩放系数，故视觉上由小到大。
  static const List<Size> _chSizes = <Size>[
    Size(231, 239), // ch1
    Size(294, 276), // ch2
    Size(285, 326), // ch3
    Size(314, 374), // ch4
    Size(332, 369), // ch5
    Size(318, 336), // ch6
    Size(336, 367), // ch7
    Size(376, 357), // ch8
  ];

  /// 图片统一从 %APPDATA%\FGSteam\ui 读取。
  static String? _chPath(int index) {
    final appdata = Platform.environment['APPDATA'];
    if (appdata == null || appdata.isEmpty) return null;
    final file = File('$appdata\\FGSteam\\ui\\ch${index + 1}.webp');
    return file.existsSync() ? file.path : null;
  }

  @override
  Widget build(BuildContext context) {
    final isCustom = widget.index >= CurrencyPackages.tiers.length;
    final tier = isCustom ? null : CurrencyPackages.tiers[widget.index];
    // 只有鼠标划过的 hover 高亮，不使用选中态高亮。
    final highlight = _hovered;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          widget.onSelect();
          if (isCustom) widget.amountFocus.requestFocus();
        },
        child: Container(
          decoration: BoxDecoration(
            color: Palette.chatWhiteGlass,
            borderRadius: BorderRadius.circular(StoreCardRadius.value),
          ),
          child: Stack(
            children: [
              // 选中/悬停整卡高亮，不叠加模糊层。
              Positioned.fill(
                child: IgnorePointer(
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 120),
                    decoration: BoxDecoration(
                      color: highlight
                          ? const Color(0x24FFFFFF)
                          : const Color(0x00000000),
                      borderRadius: BorderRadius.circular(
                        StoreCardRadius.value,
                      ),
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(FgSpacing.gap),
                child: LayoutBuilder(
                  builder: (context, c) {
                    // 左右各半，中间留半格；右半区给图片、左半区给两行文字。
                    final half = (c.maxWidth - FgSpacing.gap / 2) / 2;
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SizedBox(
                          width: half,
                          child: Center(child: _leftContent(tier, half)),
                        ),
                        const SizedBox(width: FgSpacing.gap / 2),
                        SizedBox(width: half, child: _image()),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 左半区：两行各 1 格高、整体垂直居中、逐行左对齐。
  Widget _leftContent(CurrencyPackage? tier, double width) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      SizedBox(
        height: FgGrid.cell,
        child: tier == null
            ? _amountField(width)
            : Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  '${tier.yuan} ${I18n.tr('元')}',
                  translate: false,
                  maxLines: 1,
                  marquee: false,
                  style: FgText.regular(
                    fontSize: FgType.medium,
                    color: Palette.text,
                  ),
                ),
              ),
      ),
      SizedBox(
        height: FgGrid.cell,
        child: Align(
          alignment: Alignment.centerLeft,
          child: tier == null
              ? Text(
                  '自定义 猪石',
                  maxLines: 1,
                  marquee: false,
                  style: FgText.regular(
                    fontSize: FgType.small,
                    color: Palette.accent,
                  ),
                )
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Text(
                      '${tier.stone} ${I18n.locale.value == 'zh-hans' ? '猪石' : I18n.tr('猪石简')}',
                      translate: false,
                      maxLines: 1,
                      marquee: false,
                      style: FgText.regular(
                        fontSize: FgType.small,
                        color: Palette.accent,
                      ),
                    ),
                    Text(
                      '\u2009',
                      maxLines: 1,
                      marquee: false,
                      style: FgText.regular(
                        fontSize: FgType.small,
                        color: Palette.muted,
                      ),
                    ),
                    Text(
                      '+${tier.bonusPercent}%',
                      maxLines: 1,
                      marquee: false,
                      style: FgText.regular(
                        fontSize: FgType.tiny,
                        color: Palette.muted,
                      ),
                    ),
                  ],
                ),
        ),
      ),
    ],
  );

  /// 计算器式输入：第一行固定 4 位「0000元」——未输入位保持次要色，
  /// 已输入数字与「元」为白色；第二行由 [_leftContent] 显示粉色的
  /// 「自定义 猪石」。系统竖线光标关闭，输入态在 4 位数字下方自绘提示线。
  Widget _amountField(double width) {
    final entered = widget.amountController.text;
    final zeros = '0' * (4 - entered.length.clamp(0, 4));
    final valueStyle = FgText.regular(
      fontSize: FgType.medium,
      color: Colors.white,
    );
    final mutedStyle = FgText.regular(
      fontSize: FgType.medium,
      color: Palette.muted,
    );
    // 4 位数字的精确尺寸：下划线与透明输入框共用同一区域。
    final painter = TextPainter(
      text: TextSpan(text: '0000', style: valueStyle),
      textDirection: TextDirection.ltr,
    )..layout();
    final digitsWidth = painter.width;
    final digitsHeight = painter.height;
    painter.dispose();

    return SizedBox(
      width: width,
      height: FgGrid.cell,
      child: Stack(
        alignment: Alignment.centerLeft,
        children: [
          RichText(
            text: TextSpan(
              children: [
                TextSpan(text: zeros, style: mutedStyle),
                TextSpan(text: entered, style: valueStyle),
                TextSpan(text: '\u2009', style: valueStyle),
                TextSpan(text: I18n.tr('元'), style: valueStyle),
              ],
            ),
            maxLines: 1,
            overflow: TextOverflow.clip,
            textDirection: TextDirection.ltr,
          ),
          // 输入态：4 位数字下方自绘提示线，替代系统竖线光标。
          if (_inputMode)
            Positioned(
              left: 0,
              top: (FgGrid.cell + digitsHeight) / 2 + 1,
              child: CustomPaint(
                size: Size(digitsWidth, 1.5),
                painter: const _DigitUnderlinePainter(),
              ),
            ),
          SizedBox(
            width: digitsWidth,
            child: TextField(
              controller: widget.amountController,
              focusNode: widget.amountFocus,
              onChanged: widget.onAmountChanged,
              onTap: widget.onSelect,
              maxLines: 1,
              textAlign: TextAlign.right,
              textAlignVertical: TextAlignVertical.center,
              // 文字与系统光标都关闭：颜色/输入态提示分别由组合文本和
              // 自绘下划线负责，这里只保留输入能力。
              showCursor: false,
              style: FgText.regular(
                fontSize: FgType.medium,
                color: const Color(0x00000000),
              ),
              decoration: const InputDecoration(
                border: InputBorder.none,
                filled: false,
                isDense: true,
                contentPadding: EdgeInsets.zero,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 右半区：以 ch8 原图适配可用区域为最大，其余图共用缩放系数，
  /// 因此 ch1~ch8 视觉上由小到大。最后一张（ch8）图片右对齐，
  /// 其余图片的中心统一对齐到该图右对齐后的中心。
  Widget _image() {
    final path = _chPath(widget.index);
    if (path == null) return const SizedBox();
    return LayoutBuilder(
      builder: (context, box) {
        final base = _chSizes[_chSizes.length - 1]; // ch8
        final scale = (box.maxWidth / base.width < box.maxHeight / base.height)
            ? box.maxWidth / base.width
            : box.maxHeight / base.height;
        final size = _chSizes[widget.index];
        final w = size.width * scale;
        final h = size.height * scale;
        // ch8 右对齐后的水平中心：所有图片共用这个中心点。
        final ch8Width = base.width * scale;
        final centerX = box.maxWidth - ch8Width / 2;
        return Stack(
          children: [
            Positioned(
              left: centerX - w / 2,
              top: (box.maxHeight - h) / 2,
              child: Image.file(
                File(path),
                width: w,
                height: h,
                fit: BoxFit.fill,
                filterQuality: FilterQuality.high,
              ),
            ),
          ],
        );
      },
    );
  }
}

/// 输入态下 4 位金额下方的提示线，替代系统竖线光标。
class _DigitUnderlinePainter extends CustomPainter {
  const _DigitUnderlinePainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = Palette.accent);
  }

  @override
  bool shouldRepaint(covariant _DigitUnderlinePainter oldDelegate) => false;
}

/// 统计卡：撑满右列上半部分，顶部固定充值说明（每行 0.6 格高），
/// 「猪石持有」及以下内容继续底对齐；统计行每行 1 格高。
class _CalculationCard extends StatelessWidget {
  const _CalculationCard({
    required this.balance,
    required this.yuan,
    required this.stone,
    required this.method,
    required this.onMethod,
  });

  final int balance;
  final int yuan;
  final int stone;
  final _PayMethod method;
  final ValueChanged<_PayMethod> onMethod;

  /// 充值说明：一整段自动排版，不手动拆行。
  static const String _note =
      '汇率为1元100猪石。充值时请备注学号或名称，否则可能充值失败。'
      '充值完成后将于3个工作日内发放猪石。自定义充值已使用最优惠充值法。';

  static Widget get _separator => SizedBox(
    height: FgSpacing.gap,
    child: Center(child: Container(height: 1, color: const Color(0x38FFFFFF))),
  );

  @override
  Widget build(BuildContext context) => _glass(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _noteWidget,
        const Spacer(),
        _row('猪石持有', formatAmount(balance)),
        _separator,
        _row('金额', FgText.spaced('$yuan')),
        _row('货币', formatAmount(stone)),
        SizedBox(
          height: FgGrid.cell,
          child: Row(
            children: [
              Text(
                '支付',
                maxLines: 1,
                marquee: false,
                style: FgText.regular(
                  fontSize: FgType.small,
                  color: Palette.muted,
                ),
              ),
              const Spacer(),
              _methodButton(_PayMethod.wechat, onMethod),
              const SizedBox(width: FgSpacing.gap / 2),
              _methodButton(_PayMethod.alipay, onMethod),
            ],
          ),
        ),
        _separator,
        _row('结算后预计', formatAmount(balance + stone)),
      ],
    ),
  );

  /// 说明文字由 Text 自动折行，行高固定 0.6 格。
  Widget get _noteWidget => Text(
    I18n.tr(_note),
    maxLines: null,
    marquee: false,
    style: FgText.regular(
      fontSize: FgType.small,
      color: Palette.muted,
      height: FgGrid.cell * 0.6 / FgType.small,
    ),
  );

  Widget _methodButton(_PayMethod value, ValueChanged<_PayMethod> onMethod) {
    final selected = method == value;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => onMethod(value),
        child: Container(
          height: FgGrid.cell * 0.75,
          padding: const EdgeInsets.symmetric(horizontal: FgSpacing.gap / 2),
          decoration: BoxDecoration(
            color: selected ? Palette.accent : Palette.chatWhiteGlass,
            borderRadius: BorderRadius.circular(FgGrid.cell / 2),
          ),
          alignment: Alignment.center,
          child: Text(
            value.label,
            maxLines: 1,
            marquee: false,
            style: FgText.regular(
              fontSize: FgType.tiny,
              color: selected ? Colors.white : Palette.text,
            ),
          ),
        ),
      ),
    );
  }

  Widget _row(String label, String value) => SizedBox(
    height: FgGrid.cell,
    child: Row(
      children: [
        Text(
          label,
          maxLines: 1,
          marquee: false,
          style: FgText.regular(fontSize: FgType.small, color: Palette.muted),
        ),
        const Spacer(),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerRight,
          child: Text(
            I18n.tr(value),
            translate: false,
            maxLines: 1,
            marquee: false,
            style: FgText.regular(fontSize: FgType.small, color: Palette.text),
          ),
        ),
      ],
    ),
  );
}

/// 立即支付：与购物车页同款粉色胶囊。
class _PayButton extends StatelessWidget {
  const _PayButton({
    required this.enabled,
    required this.label,
    required this.onPointerDown,
    required this.onTap,
  });

  final bool enabled;
  final String label;
  final VoidCallback onPointerDown;
  final VoidCallback onTap;

  static const double _radius = 24;

  @override
  Widget build(BuildContext context) => TapRegion(
    groupId: EditableText,
    child: Listener(
      onPointerDown: (_) => onPointerDown(),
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
    ),
  );
}

/// 二维码浮层：占满右列，相当于独立页，用不透明卡片遮住原右列内容。
/// 中心为云端图片，底部圆形关闭按钮；图片来自 payment_qr_get 令牌 RPC，
/// 仅内存持有，不读本地文件。
class _QrOverlay extends StatelessWidget {
  const _QrOverlay({
    required this.method,
    required this.bytes,
    required this.loading,
    required this.error,
    required this.onClose,
  });

  final _PayMethod method;
  final Uint8List? bytes;
  final bool loading;
  final String? error;
  final VoidCallback onClose;

  Widget _center() {
    final image = bytes;
    if (image != null) {
      return Container(
        width: FgGrid.cell * 6,
        height: FgGrid.cell * 6,
        decoration: BoxDecoration(
          border: Border.all(color: Colors.white, width: FgGrid.cell / 6),
        ),
        child: Image.memory(
          image,
          width: FgGrid.cell * 6,
          height: FgGrid.cell * 6,
          fit: BoxFit.contain,
        ),
      );
    }
    final qrError = error;
    final message = loading
        ? I18n.tr('二维码加载中…')
        : (qrError != null
              ? I18n.tr(qrError)
              : I18n.trData('${method.label}二维码', [method.label]));
    return Text(
      message,
      maxLines: 1,
      marquee: false,
      style: FgText.regular(fontSize: FgType.small, color: Palette.muted),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: Palette.cardSolid,
        borderRadius: BorderRadius.circular(StoreCardRadius.value),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Center(child: _center()),
          Positioned(
            bottom: FgSpacing.gap,
            left: 0,
            right: 0,
            child: Center(
              child: MouseRegion(
                cursor: SystemMouseCursors.click,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: onClose,
                  child: Container(
                    width: FgGrid.cell * 1.5,
                    height: FgGrid.cell * 1.5,
                    decoration: const BoxDecoration(
                      color: Palette.accent,
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.close,
                      size: FgType.medium,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 玻璃卡：与购物车页一致的底色与圆角。
Widget _glass({required Widget child}) => Container(
  decoration: BoxDecoration(
    color: Palette.chatWhiteGlass,
    borderRadius: BorderRadius.circular(StoreCardRadius.value),
  ),
  child: Padding(padding: const EdgeInsets.all(FgSpacing.gap), child: child),
);
