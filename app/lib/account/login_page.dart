import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../i18n/i18n.dart';
import '../theme/fg_ui.dart';

import '../theme/grid.dart';
import '../theme/spacing.dart';
import '../theme/motion.dart';
import '../theme/palette.dart';
import '../theme/typography.dart';
import 'account_avatar.dart';
import 'auth_store.dart';
import '../shell/app_toast.dart';
import '../shell/glass_button.dart';

/// 账户页：壁纸与顶栏由外层保留，这里是一张居中的玻璃卡片，
/// 卡片内按「修改密码 → 快速登录 → 登录」固定顺序承载三个形态。
///
/// 三形态共用同一张卡片容器，按索引决定平滑滑动方向：
/// 索引增大向右推入，减小向左推入。
///
/// 每张卡片宽 12 格、高按网格行数自适应：
/// - 1~2 行：完全居中的标题；
/// - 3~4 / 5~6 / 7~8 行：三个胶囊槽，胶囊高 1.5 格，槽下方留 1 间距；
/// - 9 行：全部文本按钮横排，按钮之间空 1 格；
/// - 文本按钮下方留 1 间距（登录卡的「返回快速登录」右对齐，改密卡左对齐）。
/// 三张卡片等高：快速登录始终占满 3 个胶囊槽，不足的用空槽占位。
class LoginPage extends StatefulWidget {
  const LoginPage({super.key, required this.onClose});

  final VoidCallback onClose;

  @override
  State<LoginPage> createState() => _LoginPageState();
}

/// 卡片形态的固定排序：动画方向完全由 index 决定。
enum _Pane { changePassword, switchAccount, login }

class _LoginPageState extends State<LoginPage> {
  // 卡片宽 12 格；左右各留 1/2 格内边距，胶囊落在 11 格内容区里。
  static const double _cardWidth = FgGrid.cell * 12;
  static const double _horizontalPad = FgGrid.half;
  // 胶囊统一高 1.5 格，槽下方留 1 间距（半格），槽总高 2 格。
  static const double _capsuleHeight = FgGrid.cell * 1.5;
  static const double _slotGap = FgGrid.half;
  static const double _capsuleRadius = FgGrid.cell * 0.75;
  // 文本按钮之间的水平间距：1 格。
  static const double _actionSpacing = FgGrid.cell;

  // 几何动画（卡片高度 / 重对齐位置）与形态内容切换动画。
  // 切窗口尺寸期间归零，卡片直接落在最终位置，不再补归位动画。
  static Duration get _geomDuration => FgMotion.of(280);
  static const Curve _geomCurve = Curves.easeOutCubic;
  static Duration get _switchDuration => FgMotion.of(240);

  final TextEditingController _user = TextEditingController();
  final TextEditingController _password = TextEditingController();
  final FocusNode _passwordFocus = FocusNode();

  _Pane _pane = _Pane.login;
  int _previousPaneIndex = _Pane.login.index;
  String? _selectedUserId;
  String? _error;
  bool _busy = false;

  /// 有已保存的号先进快速登录卡片，否则直接进登录卡片。
  static String? _pickInitialSelection(List<SavedAccount> saved) {
    if (saved.isEmpty) return null;
    final current = AuthStore.currentUserId;
    if (current != null && saved.any((a) => a.userId == current)) {
      return current;
    }
    return saved.first.userId;
  }

  @override
  void initState() {
    super.initState();
    final saved = AuthStore.saved;
    _pane = saved.isEmpty ? _Pane.login : _Pane.switchAccount;
    _previousPaneIndex = _pane.index;
    _selectedUserId = _pickInitialSelection(saved);
    AuthStore.revision.addListener(_onAuthChanged);
  }

  @override
  void dispose() {
    AuthStore.revision.removeListener(_onAuthChanged);
    _user.dispose();
    _password.dispose();
    _passwordFocus.dispose();
    super.dispose();
  }

  void _onAuthChanged() {
    if (!mounted) return;
    setState(() {
      final saved = AuthStore.saved;
      // 选中的号被删除/失效时，重新落到第一项。
      if (_selectedUserId == null ||
          !saved.any((a) => a.userId == _selectedUserId)) {
        _selectedUserId = _pickInitialSelection(saved);
      }
      // 最后一条快速登录记录被删掉后，切到登录卡片。
      if (saved.isEmpty && _pane == _Pane.switchAccount) {
        _previousPaneIndex = _pane.index;
        _pane = _Pane.login;
      }
    });
  }

  /// 切换形态：记录旧索引供动画判方向，同时清掉上一张卡的残留输入与错误。
  void _setPane(_Pane pane) {
    if (pane == _pane) return;
    setState(() {
      _previousPaneIndex = _pane.index;
      _pane = pane;
      _error = null;
      _busy = false;
      _user.clear();
      _password.clear();
    });
  }

  /// 删除某条快速登录记录；同步修正选中项与形态。
  void _forget(String userId) {
    AuthStore.forget(userId);
    final saved = AuthStore.saved;
    setState(() {
      if (_selectedUserId == userId) {
        _selectedUserId = _pickInitialSelection(saved);
      }
      if (saved.isEmpty && _pane == _Pane.switchAccount) {
        _previousPaneIndex = _pane.index;
        _pane = _Pane.login;
      }
    });
  }

  Future<void> _submit() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final result = await AuthStore.signIn(_user.text, _password.text);
    if (!mounted) return;
    if (result.ok) {
      _password.clear();
      AppToasts.show(
        '登录成功',
        I18n.tr('欢迎回来，${result.nickname ?? AuthStore.currentNickname ?? ''}'),
      );
      widget.onClose();
      return;
    }
    setState(() {
      _busy = false;
      _error = result.error;
    });
  }

  /// 修改密码：第一栏原密码、第二栏新密码；成功后按用户口径提示并关闭卡片。
  Future<void> _submitPassword() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final error = await AuthStore.changePassword(_user.text, _password.text);
    if (!mounted) return;
    if (error == null) {
      _user.clear();
      _password.clear();
      AppToasts.show(
        I18n.tr('密码修改成功'),
        I18n.tr('你成功的更新了你的密码'),
      );
      widget.onClose();
      return;
    }
    setState(() {
      _busy = false;
      _error = error;
    });
  }

  /// 快速登录卡片上直接点登录记录切号，无登录/取消按钮。
  /// 点到当前已登录的号直接返回，不再走一遍登录校验，避免浪费请求。
  Future<void> _switch(String userId) async {
    if (_busy) return;
    if (AuthStore.signedIn && AuthStore.currentUserId == userId) {
      widget.onClose();
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final ok = await AuthStore.switchTo(userId);
    if (!mounted) return;
    if (ok) {
      AppToasts.show('登录成功', I18n.tr('欢迎回来，${AuthStore.currentNickname ?? userId}'));
      widget.onClose();
      return;
    }
    if (AuthStore.consumeExpiredNotice()) {
      AppToasts.showError('登录已过期', '部分账户令牌发生了变动');
    }
    setState(() {
      _busy = false;
      _error = '该账号的登录状态已失效，请重新输入密码';
      _user.text = userId;
      _previousPaneIndex = _pane.index;
      _pane = _Pane.login;
    });
  }

  Future<void> _signOut() async {
    if (_busy) return;
    setState(() => _busy = true);
    await AuthStore.signOut();
    if (!mounted) return;
    AppToasts.show('账户已退出', '以访客的身份浏览');
    setState(() => _busy = false);
  }

  /// 一个胶囊槽：胶囊 1.5 格高，槽下方留 1 间距，总高 2 格。
  Widget _slot(Widget child) => SizedBox(
    height: FgGrid.cell * 2,
    width: double.infinity,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [child, const SizedBox(height: _slotGap)],
    ),
  );

  /// 标题：1~2 行，完全居中。
  Widget _title(String text) => SizedBox(
    height: FgGrid.cell * 2,
    width: double.infinity,
    child: Center(
      child: Text(
        text,
        style: FgText.regular(fontSize: FgType.large, color: Palette.text),
      ),
    ),
  );

  // 顶栏高度：body 在顶栏下方，body 内居中点相对整个窗口低 28px。
  // 与 app_shell.dart 的 _kTopBarHeight 保持一致。
  static const double _topBarHeight = 56;

  /// 卡片实际高度：三形态统一等高（标题 2 + 三个胶囊槽 6 + 文本按钮 1
  /// 行 + 底部 1 间距），错误行额外占 1 格。用于把卡片吸附到窗口网格线。
  static double _cardHeight({required bool hasError}) {
    const rows = 2 + 3 * 2 + 1;
    return FgGrid.cell * rows + FgSpacing.gap + (hasError ? FgGrid.cell : 0);
  }

  @override
  Widget build(BuildContext context) {
    final saved = AuthStore.saved;
    // 快速登录卡片最多展示 3 条最近的快速切换记录。
    final accounts = _pane == _Pane.switchAccount
        ? saved.take(3).toList()
        : const <SavedAccount>[];

    return Material(
      color: Colors.transparent,
      child: LayoutBuilder(
        builder: (context, constraints) {
          // 网格线从窗口 y=0 起每 32px 一条，body 从顶栏下方开始。
          // 目标：相对整个窗口居中后吸附到最近的窗口整格线。
          final height = _cardHeight(hasError: _error != null);
          final windowCenterTop =
              (constraints.maxHeight + _topBarHeight - height) / 2;
          final alignedTop =
              (windowCenterTop / FgGrid.cell).round() * FgGrid.cell;
          final topInBody = alignedTop - _topBarHeight;
          final left = (constraints.maxWidth - _cardWidth) / 2;

          return Stack(
            children: [
              AnimatedPositioned(
                duration: _geomDuration,
                curve: _geomCurve,
                left: left,
                top: topInBody,
                width: _cardWidth,
                child: AnimatedContainer(
                  duration: _geomDuration,
                  curve: _geomCurve,
                  height: height,
                  child: GlassContainer(
                    useOwnLayer: true,
                    // 与库存页底栏卡片同一档：模糊 2.5，霜面质感。
                    quality: GlassQuality.minimal,
                    settings: kSurfaceGlassSettings,
                    shape: const LiquidRoundedSuperellipse(borderRadius: 24),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: _horizontalPad,
                      ),
                      child: AnimatedSwitcher(
                        duration: _switchDuration,
                        switchInCurve: Curves.easeOutCubic,
                        switchOutCurve: Curves.easeInCubic,
                        layoutBuilder: (currentChild, previousChildren) =>
                            Stack(
                              alignment: Alignment.center,
                              children: [...previousChildren, ?currentChild],
                            ),
                        transitionBuilder: (child, animation) {
                          // 形态按 修改密码(0) → 快速登录(1) → 登录(2) 排序：
                          // 索引增大从右侧推入，减小从左侧推入。
                          final incoming = child.key == ValueKey(_pane);
                          final direction =
                              _pane.index >= _previousPaneIndex ? 1.0 : -1.0;
                          final from = incoming ? direction : -direction;
                          return SlideTransition(
                            position: Tween<Offset>(
                              begin: Offset(from * 0.35, 0),
                              end: Offset.zero,
                            ).animate(animation),
                            child: FadeTransition(
                              opacity: animation,
                              child: child,
                            ),
                          );
                        },
                        child: KeyedSubtree(
                          key: ValueKey(_pane),
                          child: _pane == _Pane.switchAccount
                              ? _switchBody(accounts)
                              : _formBody(_pane == _Pane.changePassword),
                        ),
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

  /// 表单形态（登录 / 修改密码）：标题2 + 三个胶囊槽 + 错误(可选)
  /// + 文本按钮1 + 底部空1。
  Widget _formBody(bool passwordMode) {
    final actions = <Widget>[
      _TextAction(
        label: '返回快速登录',
        onTap: _busy ? null : () => _setPane(_Pane.switchAccount),
      ),
    ];
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _title(passwordMode ? '修改密码' : '登录'),
        _slot(
          _CapsuleField(
            controller: _user,
            hint: passwordMode ? '原密码' : '账号',
            obscure: passwordMode,
            autofocus: !passwordMode && _user.text.trim().isEmpty,
            onSubmitted: (_) => _passwordFocus.requestFocus(),
          ),
        ),
        _slot(
          _CapsuleField(
            controller: _password,
            hint: passwordMode ? '新密码' : '密码',
            obscure: true,
            focusNode: _passwordFocus,
            onSubmitted: (_) =>
                passwordMode ? _submitPassword() : _submit(),
          ),
        ),
        _slot(_buttons(passwordMode)),
        if (_error != null) _errorRow(_error!),
        _actionsRow(
          actions,
          alignment: passwordMode ? Alignment.centerLeft : Alignment.centerRight,
        ),
        const SizedBox(height: FgSpacing.gap),
      ],
    );
  }

  /// 快速登录形态：标题2 + 固定 3 个账户胶囊槽（不足留空占位，保证三张
  /// 卡片等高）+ 文本按钮1 + 底部 1 间距。
  /// 文本按钮：修改密码左对齐、退出登录居中、切换账户右对齐。
  Widget _switchBody(List<SavedAccount> accounts) {
    final rows = <Widget>[_title('快速登录')];
    for (var i = 0; i < 3; i++) {
      final account = i < accounts.length ? accounts[i] : null;
      rows.add(
        _slot(
          account == null
              ? const SizedBox.shrink()
              : _AccountRow(
                  account: account,
                  onTap: _busy ? null : () => _switch(account.userId),
                  onDelete: _busy ? null : () => _forget(account.userId),
                ),
        ),
      );
    }
    rows.add(
      SizedBox(
        height: FgGrid.cell,
        child: Row(
          children: [
            Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: _TextAction(
                  label: '修改密码',
                  onTap: _busy || !AuthStore.signedIn
                      ? null
                      : () => _setPane(_Pane.changePassword),
                ),
              ),
            ),
            _TextAction(
              label: '退出登录',
              onTap: _busy || !AuthStore.signedIn ? null : _signOut,
            ),
            Expanded(
              child: Align(
                alignment: Alignment.centerRight,
                child: _TextAction(
                  label: '切换账户',
                  onTap: _busy ? null : () => _setPane(_Pane.login),
                ),
              ),
            ),
          ],
        ),
      ),
    );
    rows.add(const SizedBox(height: FgSpacing.gap));
    if (_error != null) rows.add(_errorRow(_error!));
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: rows,
    );
  }

  /// 第 7~8 行：两个短胶囊，间距 1 间距。
  Widget _buttons(bool passwordMode) {
    return Row(
      children: [
        Expanded(
          child: _CapsuleButton(
            label: '取消',
            onTap: _busy ? null : widget.onClose,
          ),
        ),
        const SizedBox(width: _slotGap),
        Expanded(
          child: _CapsuleButton(
            label: passwordMode
                ? '确定'
                : (_busy ? '登录中…' : '登录'),
            primary: true,
            onTap: _busy
                ? null
                : () => passwordMode ? _submitPassword() : _submit(),
          ),
        ),
      ],
    );
  }

  /// 第 9 行：全部文本按钮放一行，按钮之间空 1 格；对齐方式由调用方指定。
  Widget _actionsRow(
    List<Widget> actions, {
    Alignment alignment = Alignment.centerLeft,
  }) {
    final children = <Widget>[];
    for (var i = 0; i < actions.length; i++) {
      if (i > 0) children.add(const SizedBox(width: _actionSpacing));
      children.add(actions[i]);
    }
    return SizedBox(
      height: FgGrid.cell,
      width: double.infinity,
      child: Align(
        alignment: alignment,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: children,
        ),
      ),
    );
  }

  Widget _errorRow(String message) => SizedBox(
    height: FgGrid.cell,
    child: Align(
      alignment: Alignment.centerLeft,
      child: _ErrorText(message),
    ),
  );
}

/// 圆角胶囊输入框（液态玻璃）；高 1.5 格，文字统一小字号。
class _CapsuleField extends StatelessWidget {
  const _CapsuleField({
    required this.controller,
    required this.hint,
    this.obscure = false,
    this.autofocus = false,
    this.focusNode,
    this.onSubmitted,
  });

  final TextEditingController controller;
  final String hint;
  final bool obscure;
  final bool autofocus;
  final FocusNode? focusNode;
  final ValueChanged<String>? onSubmitted;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: _LoginPageState._capsuleHeight,
      // 用 AdaptiveGlass(isInteractive) 而非 GlassContainer：切换动画期间
      // 该层 bounds 持续变化，库会省略 minimal 档的 BackdropFilter，避免
      // 每帧重采样背景导致的短暂变白/闪烁。模糊感由外层大卡片提供。
      child: AdaptiveGlass(
        isInteractive: true,
        useOwnLayer: true,
        quality: GlassQuality.minimal,
        clipBehavior: Clip.none,
        settings: kWhiteGlassSettings,
        shape: const LiquidRoundedSuperellipse(
          borderRadius: _LoginPageState._capsuleRadius,
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18),
          child: Center(
            child: TextField(
              controller: controller,
              focusNode: focusNode,
              obscureText: obscure,
              autofocus: autofocus,
              onSubmitted: onSubmitted,
              cursorColor: Palette.accent,
              style: FgText.regular(
                fontSize: FgType.small,
                color: Palette.text,
              ),
              decoration: InputDecoration(
                isCollapsed: true,
                border: InputBorder.none,
                hintText: I18n.tr(hint),
                hintStyle: FgText.regular(
                  fontSize: FgType.small,
                  color: Color(0x73FFFFFF),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 圆角胶囊按钮（液态玻璃）；高 1.5 格，取消/确定/登录文字统一中字号。
class _CapsuleButton extends StatefulWidget {
  const _CapsuleButton({required this.label, this.onTap, this.primary = false});

  final String label;
  final VoidCallback? onTap;
  final bool primary;

  @override
  State<_CapsuleButton> createState() => _CapsuleButtonState();
}

class _CapsuleButtonState extends State<_CapsuleButton> {
  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null;
    return FgPinkCapsuleFeedback(
      enabled: enabled,
      onPressed: widget.onTap,
      builder: (hovered, _) => SizedBox(
        height: _LoginPageState._capsuleHeight,
        child: AdaptiveGlass(
          isInteractive: true,
          useOwnLayer: true,
          quality: GlassQuality.minimal,
          clipBehavior: Clip.none,
          settings: widget.primary
              ? kSurfaceGlassSettings
              : kWhiteGlassSettings,
          shape: const LiquidRoundedSuperellipse(
            borderRadius: _LoginPageState._capsuleRadius,
          ),
          child: Container(
            alignment: Alignment.center,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(
                _LoginPageState._capsuleRadius,
              ),
              color: !enabled
                  ? const Color(0x59595959)
                  : widget.primary
                  ? (hovered ? kPinkCapsuleHover : Palette.accent)
                  : Colors.transparent,
            ),
            child: Text(
              widget.label,
              style: FgText.regular(
                fontSize: FgType.medium,
                color: !enabled
                    ? const Color(0xCCFFFFFF)
                    : widget.primary
                    ? Colors.white
                    : Palette.text,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 登过的号：头像 + 昵称 + 账号，1.5 格高胶囊行；点整行直接切号，
/// 点右侧 X 删除快速登录记录。两行文字分别为小字号 / 极小字号。
class _AccountRow extends StatefulWidget {
  const _AccountRow({
    required this.account,
    this.onTap,
    this.onDelete,
  });

  final SavedAccount account;
  final VoidCallback? onTap;
  final VoidCallback? onDelete;

  @override
  State<_AccountRow> createState() => _AccountRowState();
}

class _AccountRowState extends State<_AccountRow> {
  bool _hover = false;
  bool _deleteHover = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: SizedBox(
          height: _LoginPageState._capsuleHeight,
          width: double.infinity,
          child: AdaptiveGlass(
            isInteractive: true,
            useOwnLayer: true,
            quality: GlassQuality.minimal,
            clipBehavior: Clip.none,
            settings: kWhiteGlassSettings,
            shape: const LiquidRoundedSuperellipse(
              borderRadius: _LoginPageState._capsuleRadius,
            ),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(
                  _LoginPageState._capsuleRadius,
                ),
                color: Colors.transparent,
                border: Border.all(
                  color: _hover ? Palette.chatWhiteGlass : Colors.transparent,
                  width: 1,
                ),
              ),
              child: Row(
                children: [
                  AccountAvatar(
                    nickname: widget.account.nickname,
                    avatarUrl: widget.account.avatarUrl,
                    size: 30,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.account.nickname,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: FgText.regular(
                            fontSize: FgType.small,
                            color: Palette.text,
                            height: 1.05,
                          ),
                        ),
                        Text(
                          widget.account.userId,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: FgText.regular(
                            fontSize: FgType.tiny,
                            color: Palette.muted,
                            height: 1.05,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (widget.onDelete != null)
                    MouseRegion(
                      cursor: SystemMouseCursors.click,
                      onEnter: (_) => setState(() => _deleteHover = true),
                      onExit: (_) => setState(() => _deleteHover = false),
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: widget.onDelete,
                        child: Padding(
                          padding: const EdgeInsets.all(4),
                          child: Icon(
                            Icons.close,
                            size: 16,
                            color: _deleteHover
                                ? Palette.danger
                                : Palette.muted,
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
    );
  }
}

/// 文本按钮：返回快速登录 / 切换账户 / 修改密码 / 退出登录。
class _TextAction extends StatefulWidget {
  const _TextAction({required this.label, this.onTap});

  final String label;
  final VoidCallback? onTap;

  @override
  State<_TextAction> createState() => _TextActionState();
}

class _TextActionState extends State<_TextAction> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null;
    return MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Text(
            widget.label,
            style: FgText.regular(
              fontSize: FgType.small,
              color: !enabled
                  ? const Color(0x59FFFFFF)
                  : (_hover ? Palette.accent : const Color(0xCCFFFFFF)),
            ),
          ),
        ),
      ),
    );
  }
}

class _ErrorText extends StatelessWidget {
  const _ErrorText(this.message);

  final String message;

  @override
  Widget build(BuildContext context) {
    return Text(
      message,
      style: FgText.regular(fontSize: FgType.small, color: Palette.dangerText),
    );
  }
}
