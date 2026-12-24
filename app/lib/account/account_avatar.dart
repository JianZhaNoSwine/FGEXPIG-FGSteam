import '../activities/activity_cache.dart';
import '../activities/activity_catalog.dart';
import '../theme/fg_ui.dart';

import '../theme/palette.dart';

import '../theme/typography.dart';

/// 账号头像：缓存优先、官网备用。
///
/// `accounts.avatar_url` 形如 `profile/猪.webp`，对应
/// `%APPDATA%\FGSteam\profile\猪.webp`（缓存由官网同步得到）；
/// 缓存未就绪时回退官网 `https://fgexpig.cc/profile/猪.webp`。
/// 两侧都不可用时用不透明粉色圆形 + 昵称首字，不显示假图。
/// 头像整体禁透明：图片下方垫不透明粉色底，透明通道不透出背景。
class AccountAvatar extends StatefulWidget {
  const AccountAvatar({
    super.key,
    required this.nickname,
    this.avatarUrl,
    this.size = 36,
    this.radius,
  });

  final String nickname;
  final String? avatarUrl;
  final double size;

  /// 圆角半径：为 null 时裁剪为圆形（登录页/菜单默认）；
  /// 传入值则裁剪为圆角矩形（如卡牌头像配合头像框的方形窗口）。
  final double? radius;

  @override
  State<AccountAvatar> createState() => _AccountAvatarState();
}

class _AccountAvatarState extends State<AccountAvatar> {
  String? _url;

  @override
  void initState() {
    super.initState();
    _url = _resolve(widget.avatarUrl);
  }

  @override
  void didUpdateWidget(covariant AccountAvatar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.avatarUrl != widget.avatarUrl) {
      _url = _resolve(widget.avatarUrl);
    }
  }

  static String? _resolve(String? avatarUrl) {
    final url = avatarUrl?.trim();
    if (url == null || url.isEmpty) return null;
    final parts = url
        .replaceAll('\\', '/')
        .split('/')
        .where((part) => part.isNotEmpty)
        .map(Uri.encodeComponent)
        .join('/');
    return parts.isEmpty ? null : '${ActivityCatalog.baseUrl}/$parts';
  }

  @override
  Widget build(BuildContext context) {
    final size = widget.size;
    final url = _url;
    final fallback = _initial();
    final child = url == null
        ? fallback
        : Image(
            image: ActivityCache.provider(url),
            width: size,
            height: size,
            fit: BoxFit.cover,
            gaplessPlayback: true,
            errorBuilder: (context, error, stack) => fallback,
          );
    final radius = widget.radius;
    // 头像禁透明：垫一层不透明粉色底，图片透明区域不透出背景。
    final opaqueChild = Container(
      width: size,
      height: size,
      color: Palette.accent,
      child: child,
    );
    return SizedBox(
      width: size,
      height: size,
      child: radius == null
          ? ClipOval(child: opaqueChild)
          : ClipRRect(
              borderRadius: BorderRadius.circular(radius),
              child: opaqueChild,
            ),
    );
  }

  Widget _initial() {
    final size = widget.size;
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      color: Palette.accent,
      child: Text(
        _initialText(),
        style: FgText.regular(
          fontSize: size * 0.42,
          height: 1.0,
          color: Palette.text,
        ),
      ),
    );
  }

  String _initialText() {
    final nickname = widget.nickname.trim();
    if (nickname.isEmpty) return '?';
    return nickname.substring(0, 1);
  }
}

/// 头像尺寸常量（登录卡片 / 菜单共用）。
abstract final class AvatarSize {
  static const double list = 36;
  static const double menu = 20;
}
