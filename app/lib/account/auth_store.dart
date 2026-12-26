import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import '../mobile/mobile_paths.dart';
import '../net/api_client.dart';

/// 登录态与"登过的号"。
///
/// 存储：`%APPDATA%\FGSteam\accounts.json`
/// ```json
/// {"current":"fgexpig001","accounts":[{"user":"...","nickname":"...","token":"...","savedAt":0}]}
/// ```
/// 令牌有效期 30 天；改过密码会让旧令牌失效，校验失败即从列表剔除。
/// 令牌只是登录凭证，不保存密码。
abstract final class AuthStore {
  static final ValueNotifier<AuthState> state = ValueNotifier<AuthState>(
    AuthState.signedOut,
  );

  /// 「登过的号」列表变化时自增，供界面刷新。
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  /// 启动自动登录结束（成功或彻底失败）后完成。界面必须等它就绪再按
  /// 最终身份计算默认活动，避免先按访客口径落定、登录完成后不刷新。
  static final Completer<void> ready = Completer<void>();
  static Future<void>? _preload;

  /// 开屏阶段与活动目录并行预加载登录态；重复调用只执行一次。
  static Future<void> preload() {
    _preload ??= load().whenComplete(() {
      if (!ready.isCompleted) ready.complete();
    });
    return _preload!;
  }

  static List<SavedAccount> _saved = <SavedAccount>[];
  static String? _current;

  static List<SavedAccount> get saved =>
      List<SavedAccount>.unmodifiable(_saved);

  static String? get token => state.value.token;

  static bool get signedIn => state.value.signedIn;

  /// 未登录即访客：权限只限库存页，成员隐私内容一律不可见。
  static bool get isGuest => !signedIn;

  /// 仅此账户可见开发者选项等本地维护入口。未登录或其它账户一律隐藏。
  static bool get isDeveloper => signedIn && currentUserId == 'fgexpig007';

  static String? get currentUserId => state.value.userId;

  static String? get currentNickname => state.value.nickname;

  /// 当前账号佩戴的称号（自动佩戴：最高等级、最新获得）。
  static String? get currentTitle => state.value.title;

  /// 令牌被服务端判定失效（非主动退出）时置位，由 UI 消费一次后清零。
  static bool _expiredPending = false;

  static bool consumeExpiredNotice() {
    final pending = _expiredPending;
    _expiredPending = false;
    return pending;
  }

  /// 某个已登录号的头像相对路径（`profile/猪.webp`）。
  static String? avatarOf(String? userId) {
    if (userId == null || userId.isEmpty) return null;
    for (final account in _saved) {
      if (account.userId == userId) return account.avatarUrl;
    }
    return null;
  }

  static File? get _file {
    final mobile = MobilePaths.file('accounts.json');
    if (mobile != null) return mobile;
    final dir = Platform.environment['APPDATA'];
    if (dir == null || dir.isEmpty) return null;
    return File('$dir\\FGSteam\\accounts.json');
  }

  /// 启动时调用：读本地列表 → 用有效令牌自动登录。
  static Future<void> load() async {
    _readFile();
    // 先试当前账号，再试其它登过的号；令牌失效（改过密码/过期）就地剔除。
    final order = <SavedAccount>[
      ..._saved.where((account) => account.userId == _current),
      ..._saved.where((account) => account.userId != _current),
    ];
    for (final account in order) {
      final checked = await _profileCheck(account.token);
      if (checked.profile != null) {
        final profile = checked.profile!;
        _current = account.userId;
        _replace(
          account.copyWith(
            nickname: profile.nickname,
            avatarUrl: profile.avatarUrl,
          ),
        );
        state.value = AuthState(
          userId: account.userId,
          nickname: profile.nickname,
          title: profile.title,
          token: account.token,
        );
        _writeFile();
        revision.value++;
        return;
      }
      if (!checked.reachedServer) {
        // 网络不可用时按本地已保存账号恢复登录态，绝不误判令牌失效而掉登录。
        _current = account.userId;
        state.value = AuthState(
          userId: account.userId,
          nickname: account.nickname,
          token: account.token,
        );
        revision.value++;
        return;
      }
      _dropToken(account.userId, expired: true);
    }
    _writeFile();
    revision.value++;
  }

  /// 账号密码登录。
  static Future<LoginResult> signIn(String userId, String password) async {
    final previousToken = state.value.token;
    final id = userId.trim();
    if (id.isEmpty) return const LoginResult.failure('请输入账号');
    if (password.isEmpty) return const LoginResult.failure('请输入密码');

    final result = await _rpc('login', <String, Object?>{
      'p_user': id,
      'p_password': password,
    });
    if (result == null) return const LoginResult.failure('网络异常，请稍后重试');
    if (result['ok'] != true) {
      return LoginResult.failure(
        result['error'] == 'password' ? '账号或密码不正确' : '账号不存在或已停用',
      );
    }
    final token = '${result['token'] ?? ''}';
    if (token.isEmpty) return const LoginResult.failure('登录失败');

    final profile = await _profile(token);
    if (profile == null) return const LoginResult.failure('登录状态校验失败');

    // 已登录状态下再用密码登录别的号：先把旧会话标为离线。不能直接删 session，
    // 否则本地保存的旧令牌下次快速切回会失效；只改 presence 可立即更新好友列表。
    if (previousToken != null &&
        previousToken.isNotEmpty &&
        previousToken != token) {
      await _rpc('presence_heartbeat', <String, Object?>{
        'p_token': previousToken,
        'p_presence': 'offline',
      });
    }

    final account = SavedAccount(
      userId: profile.userId,
      nickname: profile.nickname,
      token: token,
      savedAt: DateTime.now().millisecondsSinceEpoch,
      avatarUrl: profile.avatarUrl,
    );
    _replace(account);
    _current = account.userId;
    state.value = AuthState(
      userId: account.userId,
      nickname: account.nickname,
      title: profile.title,
      token: token,
    );
    _writeFile();
    revision.value++;
    return LoginResult.success(account.nickname);
  }

  /// 修改当前账号密码：校验原密码，成功后服务端只注销其它会话，
  /// 当前令牌继续有效。返回 null 表示成功，否则返回可直接显示的中文错误。
  static Future<String?> changePassword(
    String oldPassword,
    String newPassword,
  ) async {
    final token = state.value.token;
    if (token == null || token.isEmpty) return '登录状态已失效，请重新登录';
    if (oldPassword.isEmpty) return '请输入原密码';
    if (newPassword.isEmpty) return '请输入新密码';

    final result = await _rpc('change_password', <String, Object?>{
      'p_token': token,
      'p_old': oldPassword,
      'p_new': newPassword,
    });
    if (result == null) return '网络异常，请稍后重试';
    if (result['ok'] == true) return null;
    return switch (result['error']) {
      'old' => '原密码不正确',
      'empty' => '新密码不能为空',
      'session' => '登录状态已失效，请重新登录',
      _ => '网络异常，请稍后重试',
    };
  }

  /// 用已保存的令牌快速切号；令牌失效返回 false（需要重新输密码）。
  static Future<bool> switchTo(String userId) async {
    final previousToken = state.value.token;
    final account = _saved.firstWhere(
      (item) => item.userId == userId,
      orElse: () => SavedAccount.empty,
    );
    if (account.userId.isEmpty) return false;
    final profile = await _profile(account.token);
    if (profile == null) {
      _dropToken(userId, expired: true);
      _writeFile();
      revision.value++;
      return false;
    }
    // 切号时把旧会话标为离线：好友列表立即更新，不再等 90 秒心跳超时。
    // 不能删 session，否则本地保存的旧令牌下次切回会失效；presence_heartbeat
    // 只改状态，不动令牌有效性。心跳随后由 _onAuthChanged 切到新令牌。
    if (previousToken != null &&
        previousToken.isNotEmpty &&
        previousToken != account.token) {
      await _rpc('presence_heartbeat', <String, Object?>{
        'p_token': previousToken,
        'p_presence': 'offline',
      });
    }
    _current = userId;
    _replace(
      account.copyWith(
        nickname: profile.nickname,
        avatarUrl: profile.avatarUrl,
      ),
    );
    state.value = AuthState(
      userId: userId,
      nickname: profile.nickname,
      title: profile.title,
      token: account.token,
    );
    _writeFile();
    revision.value++;
    return true;
  }

  /// 退出当前账号：作废服务端会话，并移除本地令牌。
  static Future<void> signOut() async {
    final current = state.value;
    if (current.token != null) {
      await _rpc('logout', <String, Object?>{'p_token': current.token});
      _dropToken(current.userId ?? '');
    }
    state.value = AuthState.signedOut;
    _writeFile();
    revision.value++;
  }

  /// 把某个号从列表里彻底移除。
  static void forget(String userId) {
    _dropToken(userId);
    _writeFile();
    revision.value++;
  }

  // ---- 本地文件 ----

  static void _readFile() {
    try {
      final file = _file;
      if (file == null || !file.existsSync()) return;
      final raw = jsonDecode(file.readAsStringSync());
      if (raw is! Map) return;
      _current = raw['current'] as String?;
      final list = raw['accounts'];
      if (list is List) {
        final loaded = [
          for (final item in list)
            if (item is Map) ?SavedAccount.fromJson(item),
        ];
        // 按保存时间倒序，最多保留 3 条最近的快速切换记录。
        loaded.sort((a, b) => b.savedAt.compareTo(a.savedAt));
        _saved = loaded.take(3).toList();
      }
    } catch (_) {
      // 文件损坏按未登录处理。
      _saved = <SavedAccount>[];
      _current = null;
    }
  }

  static void _writeFile() {
    try {
      final file = _file;
      if (file == null) return;
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(
        jsonEncode(<String, Object?>{
          'current': _current,
          'accounts': [for (final account in _saved) account.toJson()],
        }),
      );
    } catch (_) {
      // 写盘失败不影响本次会话。
    }
  }

  /// 放到第一位：登过但非第一位的提到最新位置；新号插到首位并淘汰最老的一条，
  /// 列表最多保留 3 条最近的快速切换记录。
  static void _replace(SavedAccount account) {
    final rest = _saved.where((item) => item.userId != account.userId).toList();
    _saved = [account, ...rest.take(2)];
  }

  static void _dropToken(String userId, {bool expired = false}) {
    _saved = [
      for (final account in _saved)
        if (account.userId != userId) account,
    ];
    if (_current == userId) _current = null;
    if (expired) _expiredPending = true;
  }

  // ---- 网络 ----

  static Future<Map<String, dynamic>?> _rpc(
    String function,
    Map<String, Object?> payload,
  ) async {
    try {
      final spec = await ApiClient.config();
      final key = spec?.$1 ?? '';
      if (key.isEmpty) return null;
      final bases = spec?.$2 ?? const <String>[];
      for (final base in bases) {
        final result = await _post('$base/rest/v1/rpc/$function', key, payload);
        if (result != null) return result;
      }
    } catch (_) {
      // 落到 null，由调用方给统一错误。
    }
    return null;
  }

  static Future<Map<String, dynamic>?> _post(
    String url,
    String key,
    Map<String, Object?> payload,
  ) async => ApiClient.postJson(url, payload, key: key);
  /// 用令牌换当前用户资料；令牌无效返回 null。
  static Future<UserProfile?> _profile(String token) async {
    final result = await _rpc('my_data', <String, Object?>{'p_token': token});
    if (result == null || result['ok'] != true) return null;
    final profile = result['profile'];
    if (profile is! Map) return null;
    final userId = '${profile['user_id'] ?? ''}';
    if (userId.isEmpty) return null;
    final avatar = '${profile['avatar_url'] ?? ''}'.trim();
    // my_data RPC 把 equipped_title 放在返回值顶层（与 profile 并列），不在 profile 内。
    // 服务端按「账号佩戴设置」解析：NULL=自动佩戴最高等级最新称号，非 NULL=手动选中。
    final equipped = result['equipped_title'];
    String? title;
    if (equipped is Map) {
      final text = '${equipped['title_text'] ?? ''}'.trim();
      if (text.isNotEmpty) title = text;
    }
    return UserProfile(
      userId: userId,
      nickname: '${profile['nickname'] ?? userId}',
      avatarUrl: avatar.isEmpty ? null : avatar,
      title: title,
    );
  }

  /// 启动自动登录专用：区分「网络不可达」与「服务端明确拒绝令牌」。
  /// 只有 reachedServer=true 且 profile=null 才可判定令牌失效并剔除。
  static Future<({UserProfile? profile, bool reachedServer})> _profileCheck(
    String token,
  ) async {
    final result = await _rpc('my_data', <String, Object?>{'p_token': token});
    if (result == null) return (profile: null, reachedServer: false);
    if (result['ok'] != true) return (profile: null, reachedServer: true);
    final profile = result['profile'];
    if (profile is! Map) return (profile: null, reachedServer: true);
    final userId = '${profile['user_id'] ?? ''}';
    if (userId.isEmpty) return (profile: null, reachedServer: true);
    final avatar = '${profile['avatar_url'] ?? ''}'.trim();
    final equipped = result['equipped_title'];
    String? title;
    if (equipped is Map) {
      final text = '${equipped['title_text'] ?? ''}'.trim();
      if (text.isNotEmpty) title = text;
    }
    return (
      profile: UserProfile(
        userId: userId,
        nickname: '${profile['nickname'] ?? userId}',
        avatarUrl: avatar.isEmpty ? null : avatar,
        title: title,
      ),
      reachedServer: true,
    );
  }
}

/// 登录态。
class AuthState {
  const AuthState({this.userId, this.nickname, this.title, this.token});

  final String? userId;
  final String? nickname;
  final String? title;
  final String? token;

  bool get signedIn => userId != null && token != null;

  static const AuthState signedOut = AuthState();
}

/// 服务端返回的当前用户资料。
class UserProfile {
  const UserProfile({
    required this.userId,
    required this.nickname,
    this.avatarUrl,
    this.title,
  });

  final String userId;
  final String nickname;

  /// 形如 `profile/猪.webp`，对应缓存目录下的相对路径。
  final String? avatarUrl;

  /// 当前佩戴的称号文本（服务端已按自动/手动设置解析）。
  final String? title;
}

/// 登过的号（含令牌，不含密码）。
class SavedAccount {
  const SavedAccount({
    required this.userId,
    required this.nickname,
    required this.token,
    required this.savedAt,
    this.avatarUrl,
  });

  final String userId;
  final String nickname;
  final String token;
  final int savedAt;

  /// 形如 `profile/猪.webp`，相对缓存根目录。
  final String? avatarUrl;

  static const SavedAccount empty = SavedAccount(
    userId: '',
    nickname: '',
    token: '',
    savedAt: 0,
  );

  SavedAccount copyWith({
    String? nickname,
    String? token,
    int? savedAt,
    String? avatarUrl,
  }) {
    return SavedAccount(
      userId: userId,
      nickname: nickname ?? this.nickname,
      token: token ?? this.token,
      savedAt: savedAt ?? this.savedAt,
      avatarUrl: avatarUrl ?? this.avatarUrl,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'user': userId,
    'nickname': nickname,
    'token': token,
    'savedAt': savedAt,
    'avatar': avatarUrl,
  };

  static SavedAccount? fromJson(Map<dynamic, dynamic> json) {
    final userId = '${json['user'] ?? ''}';
    final token = '${json['token'] ?? ''}';
    if (userId.isEmpty || token.isEmpty) return null;
    final avatar = '${json['avatar'] ?? ''}';
    return SavedAccount(
      userId: userId,
      nickname: '${json['nickname'] ?? userId}',
      token: token,
      savedAt: (json['savedAt'] as num?)?.toInt() ?? 0,
      avatarUrl: avatar.isEmpty ? null : avatar,
    );
  }
}

/// 登录结果。
class LoginResult {
  const LoginResult.success(this.nickname) : error = null;

  const LoginResult.failure(this.error) : nickname = null;

  final String? nickname;
  final String? error;

  bool get ok => error == null;
}
