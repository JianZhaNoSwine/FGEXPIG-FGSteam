import 'dart:io';

import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../account/auth_store.dart';
import '../account/member_store.dart';
import '../currency/currency.dart';
import '../currency/currency_store.dart';
import '../i18n/i18n.dart';
import '../theme/fg_ui.dart';
import '../theme/grid.dart';
import '../theme/motion.dart';
import '../theme/palette.dart';
import '../theme/spacing.dart';
import '../theme/typography.dart';
import 'app_toast.dart';
import 'glass_button.dart'
    show FgPinkCapsuleFeedback, kPinkCapsuleHover, kSurfaceGlassSettings;
import 'store_carousel.dart' show StoreCardRadius;

/// 社区「会员与成长」页：与购物车页同款两列——左侧一张满宽自适应高对比表，
/// 右侧 7.5 格结算。表格为 4 列（说明 + 3 等级），行结构
/// 「1 格等级标题 / 0.5 行分割 / 2 行条件 / 0.5 行分割 / 3 行权益 /
/// 0.5 行分割 / 3 行定价」，等级行纳入卡片内；等级色列与灰色底卡是
/// 两层交错卡片，但只渲染上层可见部分（上层不透明、下层被完全遮住，不叠加）。
/// 顶部统一留 1 格间距；等级列再向上出头 1 格放满会员钻石标（无多余间距），
/// 定价行单选驱动右侧结算。右列顶部为固定 3 格高的当前会员状态卡，
/// 结算卡与支付按钮维持底对齐。
class CommunityMembershipPage extends StatefulWidget {
  const CommunityMembershipPage({super.key});

  @override
  State<CommunityMembershipPage> createState() =>
      _CommunityMembershipPageState();
}

class _CommunityMembershipPageState extends State<CommunityMembershipPage> {
  MemberTier? _tier = MemberTier.gold;
  MemberDuration? _duration = MemberDuration.month;
  bool _paying = false;

  @override
  void initState() {
    super.initState();
    MemberStore.load();
  }

  void _select(MemberTier tier, MemberDuration duration) {
    setState(() {
      _tier = tier;
      _duration = duration;
    });
  }

  Future<void> _pay(int balance) async {
    final tier = _tier;
    final duration = _duration;
    if (_paying || tier == null || duration == null) return;
    // 高级会员不可购买低级套餐；与服务端 member_purchase 同规则，提前拦截。
    final effective = MemberStore.effectiveTier(
      MemberStore.currentTier.value,
      MemberStore.expiresAt.value,
    );
    if (MemberStore.rankOf(tier) < MemberStore.rankOf(effective)) {
      AppToasts.showError('无法购买', '当前会员等级高于所选套餐');
      return;
    }
    final price = MemberStore.priceOf(tier, duration);
    if (price <= 0 || balance < price) return;
    final token = AuthStore.token;
    if (token == null || token.isEmpty) {
      AppToasts.show('请先登录', '登录后才能购买会员');
      return;
    }
    setState(() => _paying = true);
    final result = await MemberStore.purchase(tier: tier, duration: duration);
    if (!mounted) return;
    setState(() => _paying = false);
    if (result == null || result['ok'] != true) {
      final error = result?['error'];
      if (error == 'downgrade_not_allowed') {
        AppToasts.showError('无法购买', '当前会员等级高于所选套餐');
      } else {
        AppToasts.showError('支付失败', '请检查你的网络连接');
      }
      return;
    }
    AppToasts.show('支付成功', '会员已更新');
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<MemberTier?>(
    valueListenable: MemberStore.currentTier,
    builder: (context, currentTier, _) => ValueListenableBuilder<DateTime?>(
      valueListenable: MemberStore.expiresAt,
      builder: (context, expiresAt, _) => ValueListenableBuilder<Map<Currency, int>>(
        valueListenable: CurrencyStore.balances,
        builder: (context, balances, _) {
          final balance = balances[Currency.stone] ?? 0;
          final price = _tier == null || _duration == null
              ? 0
              : MemberStore.priceOf(_tier!, _duration!);
          // 当前生效档位：过期会员视为普通，可重新从低级买起。
          final effective = MemberStore.effectiveTier(currentTier, expiresAt);
          final isDowngrade =
              _tier != null &&
              MemberStore.rankOf(_tier!) < MemberStore.rankOf(effective);
          final isUpgrade =
              _tier != null &&
              MemberStore.rankOf(_tier!) > MemberStore.rankOf(effective);
          final expectedExpiry = _duration == null
              ? null
              : _expectedExpiry(
                  expiresAt,
                  _duration!,
                  // 升级会丢弃原时长，从现在重新起算；同级续期才顺延。
                  reset: isUpgrade,
                );
          // 与购物车「立即支付」同款：支付中视同禁用，按钮整体变灰。
          // 低级套餐不可选（等级次序低于当前生效档位）。
          final canPay =
              price > 0 && balance >= price && !_paying && !isDowngrade;
          return LayoutBuilder(
            builder: (context, constraints) {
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
                          child: Center(
                            // 徽标区向上出头（1 间距 + 1 格图标）、向下出头 1 间距，
                            // 顶部补同样差值让整块（含出头）真正垂直居中。
                            child: Padding(
                              padding: EdgeInsets.only(
                                top: _MemberTable._badgeHeight,
                              ),
                              child: _MemberTable(
                                selectedTier: _tier,
                                selectedDuration: _duration,
                                effectiveTier: effective,
                                onSelect: _select,
                              ),
                            ),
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
                                child: _glass(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      _currentStatusRow(currentTier),
                                      _currentExpiryRow(expiresAt),
                                    ],
                                  ),
                                ),
                              ),
                              const SizedBox(height: FgSpacing.gap),
                              const Spacer(),
                              _glass(
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    _row('猪石持有', formatAmount(balance)),
                                    _separator,
                                    _row(
                                      '会员',
                                      _tier == null || _duration == null
                                          ? '—'
                                          : '${MemberStore.planOf(_tier!).name}'
                                                '${MemberStore.daysOf(_duration!)}天',
                                    ),
                                    _row(
                                      '到期',
                                      expectedExpiry == null
                                          ? '—'
                                          : _formatDate(expectedExpiry),
                                    ),
                                    _row(
                                      '价格',
                                      price == 0 ? '—' : formatAmount(price),
                                    ),
                                    _separator,
                                    _row(
                                      '结算后预计',
                                      formatAmount(balance - price),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: FgSpacing.gap),
                              SizedBox(
                                height: FgGrid.cell * 1.5,
                                child: FgPinkCapsuleFeedback(
                                  enabled: canPay,
                                  onPressed: () => _pay(balance),
                                  builder: (hovered, _) => AdaptiveGlass(
                                    shape: const LiquidRoundedSuperellipse(
                                      borderRadius: 24,
                                    ),
                                    settings: kSurfaceGlassSettings,
                                    quality: GlassQuality.minimal,
                                    child: Container(
                                      alignment: Alignment.center,
                                      decoration: BoxDecoration(
                                        borderRadius: BorderRadius.circular(24),
                                        color: !canPay
                                            ? const Color(0x59595959)
                                            : (hovered
                                                  ? kPinkCapsuleHover
                                                  : Palette.accent),
                                      ),
                                      child: Text(
                                        _paying ? '支付中...' : '立即支付',
                                        maxLines: 1,
                                        marquee: false,
                                        style: FgText.regular(
                                          fontSize: FgType.medium,
                                          color: !canPay
                                              ? const Color(0xCCFFFFFF)
                                              : Colors.white,
                                        ),
                                      ),
                                    ),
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
        },
      ),
    ),
  );

  /// 顶部状态卡第一行：当前档位，普通用主要色，会员用对应等级色。
  Widget _currentStatusRow(MemberTier? tier) => SizedBox(
    height: FgGrid.cell,
    child: Center(
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          tier == null ? '普通会员' : '${_MemberTable._shortNameOf(tier)}会员',
          maxLines: 1,
          marquee: false,
          textAlign: TextAlign.center,
          style: FgText.regular(
            fontSize: FgType.medium,
            color: tier == null ? Palette.text : _tierColor(tier),
          ),
        ),
      ),
    ),
  );

  /// 顶部状态卡第二行：仅展示当前账号自身到期时间。
  Widget _currentExpiryRow(DateTime? expiresAt) => SizedBox(
    height: FgGrid.cell,
    child: Center(
      child: Text(
        '到期时间：${_formatDate(expiresAt)}',
        maxLines: 1,
        marquee: false,
        textAlign: TextAlign.center,
        style: FgText.regular(fontSize: FgType.small, color: Palette.muted),
      ),
    ),
  );

  static Widget get _separator => SizedBox(
    height: FgSpacing.gap,
    child: Center(child: Container(height: 1, color: const Color(0x38FFFFFF))),
  );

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

Color _tierColor(MemberTier tier) => switch (tier) {
  MemberTier.bronze => Palette.trophyBronze,
  MemberTier.silver => Palette.trophySilver,
  MemberTier.gold => Palette.trophyGold,
};

/// 会员对比表的白银列背景：奖杯银色过亮会压掉白色文字，
/// 这里单独压暗为冷灰以提升小字号可读性，不影响奖杯等其他模块用色。
Color _tierCardColor(MemberTier tier) => switch (tier) {
  MemberTier.bronze => Palette.trophyBronze,
  MemberTier.silver => const Color(0xFF9A9EA6),
  MemberTier.gold => Palette.trophyGold,
};

/// 预计到期时间：升级[reset]时丢弃原时长、从现在起算；
/// 同级续期则从当前到期时间顺延，无有效会员也从现在起算。
DateTime _expectedExpiry(
  DateTime? expiresAt,
  MemberDuration duration, {
  required bool reset,
}) {
  final now = DateTime.now();
  if (reset) return now.add(Duration(days: MemberStore.daysOf(duration)));
  final base = expiresAt != null && expiresAt.isAfter(now) ? expiresAt : now;
  return base.add(Duration(days: MemberStore.daysOf(duration)));
}

String _formatDate(DateTime? date) {
  if (date == null) return '无';
  // 云端时间戳统一转 Windows 本地时区后再取年月日展示。
  final local = date.toLocal();
  String two(int value) => value.toString().padLeft(2, '0');
  return '${local.year.toString().padLeft(4, '0')}-${two(local.month)}-${two(local.day)}';
}

/// 会员对比表：灰色底卡 + 3 根不透明等级色列。上层实色完全遮住下层，
/// 只显示一层；等级列上出头放标题、下出头 1 间距，右边距大卡 1 间距。
class _MemberTable extends StatelessWidget {
  const _MemberTable({
    required this.selectedTier,
    required this.selectedDuration,
    required this.effectiveTier,
    required this.onSelect,
  });

  final MemberTier? selectedTier;
  final MemberDuration? selectedDuration;

  /// 当前生效档位：低于它的套餐不可选。
  final MemberTier? effectiveTier;
  final void Function(MemberTier tier, MemberDuration duration) onSelect;

  static const double _row = FgGrid.cell;
  static const double _divider = FgGrid.cell * 0.5;
  static const double _header = FgGrid.cell;
  static const double _badgeHeight = FgGrid.cell;
  static const double _body =
      _header + _divider + _row * 2 + _divider + _row * 3 + _divider + _row * 3;
  static const double _labelWidth = FgGrid.cell * 3;

  static double _priceLeft(
    int tierIndex,
    double columnWidth,
    double columnGap,
  ) => _labelWidth + tierIndex * (columnWidth + columnGap);

  static double _priceTop(int durationIndex) =>
      _body - _row * 3 + durationIndex * _row;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final gap = FgSpacing.gap;
      final columnGap = gap * 0.5;
      final count = MemberStore.plans.length;
      final columnWidth =
          (constraints.maxWidth - _labelWidth - gap - columnGap * (count - 1)) /
          count;
      return SizedBox(
        height: _body,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            // 下层底卡与右侧结算卡同款玻璃底色；上层为不透明实色等级列，
            // 覆盖处不再透出底层，只有第 1 列标签区露出玻璃背景。
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Palette.chatWhiteGlass,
                  borderRadius: BorderRadius.circular(StoreCardRadius.value),
                ),
              ),
            ),
            // 第 1 列：等级行已纳入卡片内，徽标区才是唯一的向上出头。
            Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              width: _labelWidth,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(height: _header, child: _sectionLabel('等级')),
                  const SizedBox(height: _divider),
                  SizedBox(height: _row * 2, child: _sectionLabel('条件')),
                  const SizedBox(height: _divider),
                  SizedBox(height: _row * 3, child: _sectionLabel('权益')),
                  const SizedBox(height: _divider),
                  SizedBox(height: _row * 3, child: _sectionLabel('定价')),
                ],
              ),
            ),
            // 第 2~4 列：等级实色列，仅徽标向上出头、底部出头 1 间距。
            Positioned(
              left: _labelWidth,
              right: gap,
              top: -_badgeHeight - gap,
              bottom: -gap,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < count; i++) ...[
                    if (i > 0) SizedBox(width: columnGap),
                    SizedBox(
                      width: columnWidth,
                      child: _tierColumn(MemberStore.plans[i]),
                    ),
                  ],
                ],
              ),
            ),
            // 定价选中矩形：整表只有一个，切换时用 AnimatedPositioned 平滑移动，
            // 不随单元格销毁重建。
            if (selectedTier != null && selectedDuration != null)
              AnimatedPositioned(
                key: const ValueKey('price-highlight'),
                duration: FgMotion.of(240),
                curve: Curves.easeOutCubic,
                left: _priceLeft(
                  MemberTier.values.indexOf(selectedTier!),
                  columnWidth,
                  columnGap,
                ),
                top: _priceTop(
                  MemberDuration.values.indexOf(selectedDuration!),
                ),
                width: columnWidth,
                height: _row,
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(color: Palette.accent),
                  ),
                ),
              ),
            // 定价文字层：盖在粉色矩形之上，点任意格只移动同一个矩形。
            for (var i = 0; i < count; i++)
              for (var d = 0; d < MemberDuration.values.length; d++)
                Positioned(
                  left: _priceLeft(i, columnWidth, columnGap),
                  top: _priceTop(d),
                  width: columnWidth,
                  height: _row,
                  child: _priceCell(
                    MemberStore.plans[i].tier,
                    MemberDuration.values[d],
                    disabled:
                        MemberStore.rankOf(MemberStore.plans[i].tier) <
                        MemberStore.rankOf(effectiveTier),
                  ),
                ),
            // 横向分割线：等级/条件、条件/权益、权益/定价，贯通整张大卡。
            for (final y in <double>[
              _header + _divider / 2,
              _header + _divider + _row * 2 + _divider / 2,
              _header +
                  _divider +
                  _row * 2 +
                  _divider +
                  _row * 3 +
                  _divider / 2,
            ])
              Positioned(
                left: 0,
                right: 0,
                top: y,
                height: 1,
                child: DecoratedBox(
                  decoration: BoxDecoration(color: Color(0x66FFFFFF)),
                ),
              ),
          ],
        ),
      );
    },
  );

  Widget _sectionLabel(String text) => Center(
    child: Text(
      text,
      maxLines: 1,
      marquee: false,
      style: FgText.regular(fontSize: FgType.small, color: Palette.text),
    ),
  );

  Widget _tierColumn(MemberPlan plan) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: _tierCardColor(plan.tier),
        borderRadius: BorderRadius.circular(StoreCardRadius.value),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _badge(plan.tier),
          SizedBox(
            height: _header,
            child: Center(
              child: Text(
                I18n.tr(_shortNameOf(plan.tier)),
                translate: false,
                maxLines: 1,
                marquee: false,
                style: FgText.regular(
                  fontSize: FgType.medium,
                  color: Colors.white,
                ),
              ),
            ),
          ),
          const SizedBox(height: _divider),
          SizedBox(
            height: _row * 2,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _cell('签到${_signInOf(plan.tier)}天'),
                _cell('局数${_gamesOf(plan.tier)}局'),
              ],
            ),
          ),
          const SizedBox(height: _divider),
          SizedBox(
            height: _row * 3,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _cell('悬赏+${_bonusOf(plan.tier)}'),
                _cell(_vinylOf(plan.tier)),
                _cell(_packetOf(plan.tier)),
              ],
            ),
          ),
          const SizedBox(height: _divider),
          // 定价单元格由整表统一的粉色矩形 + 独立文字层覆盖，这里只占位保持卡片高度。
          const SizedBox(height: _row * 3),
          const SizedBox(height: FgSpacing.gap),
        ],
      ),
    );
  }

  /// 会员钻石标区：图标 1 格高、上方留 1 间距，紧贴下方等级标题无多余间距。
  Widget _badge(MemberTier tier) {
    final path = _vipPath(tier);
    return Padding(
      padding: const EdgeInsets.only(top: FgSpacing.gap),
      child: SizedBox(
        height: _badgeHeight,
        child: Center(
          child: path == null
              ? const SizedBox.shrink()
              : Image.file(
                  File(path),
                  height: _badgeHeight,
                  fit: BoxFit.contain,
                ),
        ),
      ),
    );
  }

  /// 会员钻石标：bronze→vip1、silver→vip2、gold→vip3，
  /// 与好友卡一致按「缓存 → 官网 → ui 根目录」查找。
  static String? _vipPath(MemberTier tier) {
    final stem = switch (tier) {
      MemberTier.bronze => 'vip1',
      MemberTier.silver => 'vip2',
      MemberTier.gold => 'vip3',
    };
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

  Widget _cell(String text) => SizedBox(
    height: _row,
    child: Center(
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          I18n.tr(text),
          translate: false,
          maxLines: 1,
          marquee: false,
          textAlign: TextAlign.center,
          style: FgText.regular(fontSize: FgType.small, color: Colors.white),
        ),
      ),
    ),
  );

  /// 定价格：低于当前生效档位时禁用（不可点、无手型、次要色文字）。
  Widget _priceCell(
    MemberTier tier,
    MemberDuration duration, {
    required bool disabled,
  }) => MouseRegion(
    cursor: disabled ? SystemMouseCursors.basic : SystemMouseCursors.click,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: disabled ? null : () => onSelect(tier, duration),
      child: SizedBox(
        width: double.infinity,
        height: _row,
        child: Center(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            I18n.tr(_priceLabel(tier, duration)),
            translate: false,
            maxLines: 1,
            marquee: false,
            textAlign: TextAlign.center,
            style: FgText.regular(
              fontSize: FgType.small,
              color: disabled ? Palette.muted : Colors.white,
            ),
          ),
        ),
        ),
      ),
    ),
  );

  static String _shortNameOf(MemberTier tier) => switch (tier) {
    MemberTier.bronze => '青铜',
    MemberTier.silver => '白银',
    MemberTier.gold => '黄金',
  };

  static String _signInOf(MemberTier tier) => switch (tier) {
    MemberTier.bronze => '4',
    MemberTier.silver => '12',
    MemberTier.gold => '20',
  };

  static String _gamesOf(MemberTier tier) => switch (tier) {
    MemberTier.bronze => '10',
    MemberTier.silver => '30',
    MemberTier.gold => '50',
  };

  static String _bonusOf(MemberTier tier) => switch (tier) {
    MemberTier.bronze => '5%',
    MemberTier.silver => '10%',
    MemberTier.gold => '20%',
  };

  /// 定价只在此处使用「￥金额每单位」；斜杠已按用户口径改为「每」。
  static String _priceLabel(MemberTier tier, MemberDuration duration) {
    final yuan = MemberStore.priceOf(tier, duration);
    // 直接用完整周期短语，避免「每」与单位被其它模板拆开后留下「每Month」。
    final suffix = switch (duration) {
      MemberDuration.month => I18n.tr('每月'),
      MemberDuration.quarter => I18n.tr('每季'),
      MemberDuration.year => I18n.tr('每年'),
    };
    final integer = yuan ~/ 100;
    final cents = (yuan % 100).toString().padLeft(2, '0');
    // 缩写后缀（/M /Q /Y）紧贴金额；中文「每月」等仍保留一个空格。
    final sep = I18n.locale.value == 'zh-hans' ? ' ' : '';
    return '￥$integer.$cents$sep$suffix';
  }

  /// 福利表用短译：中文显示「福袋/大福袋」，其它语言显示简化直译词条。
  /// 与猪石购买页的「猪石简」同一口径。
  static String _vinylOf(MemberTier tier) => switch (tier) {
    MemberTier.bronze => '/',
    _ => I18n.locale.value == 'zh-hans' ? '福袋' : '福袋简',
  };

  static String _packetOf(MemberTier tier) => tier == MemberTier.gold
      ? (I18n.locale.value == 'zh-hans' ? '大福袋' : '大福袋简')
      : '/';
}

/// 与购物车结算卡一致的底色与圆角。
Widget _glass({required Widget child}) => Container(
  decoration: BoxDecoration(
    color: Palette.chatWhiteGlass,
    borderRadius: BorderRadius.circular(StoreCardRadius.value),
  ),
  child: Padding(padding: const EdgeInsets.all(FgSpacing.gap), child: child),
);
