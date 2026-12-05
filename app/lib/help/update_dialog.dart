import 'dart:convert';
import 'dart:io';

import '../theme/fg_ui.dart';

import '../shell/glass_button.dart';
import '../theme/palette.dart';
import '../theme/typography.dart';
import 'app_version.dart';

/// 检查更新弹窗，沿用旧版客户端版式：
/// 图标 + "检查更新"标题 + 大胶囊按钮 + 一行当前/最新版本小字。
class UpdateDialog extends StatefulWidget {
  const UpdateDialog({super.key});

  @override
  State<UpdateDialog> createState() => _UpdateDialogState();
}

enum _Phase { idle, checking, latest, downloading, ready, failed }

class _UpdateDialogState extends State<UpdateDialog> {
  _Phase _phase = _Phase.idle;
  String? _latestVersion;
  String? _latestUrl;
  String? _error;
  double _progress = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _check());
  }

  Future<Map<String, dynamic>?> _fetchInfo() async {
    final client = HttpClient()
      ..userAgent = 'FGSteam/1.0'
      ..connectionTimeout = const Duration(seconds: 8);
    try {
      final request = await client.getUrl(Uri.parse(AppVersion.updateUrl));
      final response = await request.close().timeout(
        const Duration(seconds: 20),
      );
      if (response.statusCode != HttpStatus.ok) return null;
      final text = await response.transform(utf8.decoder).join();
      final decoded = jsonDecode(text);
      if (decoded is! Map<String, dynamic>) return null;
      return decoded;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  Future<void> _check() async {
    if (_phase == _Phase.checking || _phase == _Phase.downloading) return;
    setState(() {
      _phase = _Phase.checking;
      _error = null;
    });
    final info = await _fetchInfo();
    if (!mounted) return;
    if (info == null) {
      setState(() {
        _phase = _Phase.failed;
        _error = '无法连接更新服务器';
      });
      return;
    }
    final remote = '${info['version'] ?? ''}'.trim();
    final url = '${info['url'] ?? ''}'.trim();
    if (remote.isEmpty || url.isEmpty) {
      setState(() {
        _phase = _Phase.failed;
        _error = '更新信息不完整';
      });
      return;
    }
    if (!AppVersion.isNewer(remote, AppVersion.code)) {
      setState(() {
        _phase = _Phase.latest;
        _latestVersion = remote;
      });
      return;
    }
    setState(() {
      _phase = _Phase.idle;
      _latestVersion = remote;
      _latestUrl = url;
    });
    // 检查后自动下载。
    _download(url, remote);
  }

  Future<void> _download(String url, String version) async {
    if (_phase == _Phase.downloading) return;
    setState(() {
      _phase = _Phase.downloading;
      _progress = 0;
      _error = null;
    });
    try {
      final dir = await Directory.systemTemp.createTemp('FGSteamUpdate');
      final dest = File(
        '${dir.path}${Platform.pathSeparator}FGSteam-Setup-$version.exe',
      );
      final client = HttpClient()
        ..userAgent = 'FGSteam/1.0'
        ..connectionTimeout = const Duration(seconds: 10);
      final request = await client.getUrl(Uri.parse(url));
      final response = await request.close().timeout(
        const Duration(seconds: 30),
      );
      if (response.statusCode != HttpStatus.ok) {
        client.close(force: true);
        throw const HttpException('下载失败');
      }
      final total = response.contentLength;
      var received = 0;
      final sink = dest.openWrite();
      await for (final chunk in response) {
        received += chunk.length;
        if (total > 0) {
          final p = received / total;
          if (mounted) setState(() => _progress = p.clamp(0.0, 1.0));
        }
        sink.add(chunk);
      }
      await sink.close();
      client.close(force: true);
      if (!mounted) return;
      setState(() => _phase = _Phase.ready);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _phase = _Phase.failed;
        _error = '下载失败：$e';
      });
    }
  }

  void _onAction() {
    switch (_phase) {
      case _Phase.idle:
        final url = _latestUrl;
        if (url != null && url.isNotEmpty && _latestVersion != null) {
          _download(url, _latestVersion!);
        }
        break;
      case _Phase.failed:
        _check();
        break;
      case _Phase.ready:
        // 安装流程留到正式发布前验证，本轮不启动安装包。
        break;
      default:
        break;
    }
  }

  String get _buttonLabel {
    switch (_phase) {
      case _Phase.idle:
        return '下载更新';
      case _Phase.checking:
        return '检查中…';
      case _Phase.latest:
        return '已是最新';
      case _Phase.downloading:
        return _progress > 0 ? '${(_progress * 100).round()}%' : '更新中…';
      case _Phase.ready:
        return '立即更新';
      case _Phase.failed:
        return '重试';
    }
  }

  bool get _buttonEnabled =>
      _phase == _Phase.failed ||
      (_phase == _Phase.idle && _latestVersion != null);

  @override
  Widget build(BuildContext context) {
    final latest = _latestVersion ?? AppVersion.code;
    final hint = switch (_phase) {
      _Phase.latest => '当前已是最新 $AppVersion.code 版本',
      _Phase.failed => _error ?? '更新失败',
      _Phase.idle ||
      _Phase.downloading ||
      _Phase.ready => '当前版本 ${AppVersion.code} / 最新版本 $latest',
      _Phase.checking => '检查中…',
    };
    final hintColor = _phase == _Phase.failed
        ? Palette.dangerText
        : Palette.muted;

    return Dialog(
      backgroundColor: Palette.popup,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: Palette.border),
      ),
      child: SizedBox(
        width: 380,
        height: 320,
        child: Stack(
          children: [
            Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 64,
                    height: 64,
                    decoration: BoxDecoration(
                      color: Palette.card,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: const Icon(
                      Icons.update,
                      size: 36,
                      color: Palette.accent,
                    ),
                  ),
                  const SizedBox(height: 20),
                  Text(
                    '检查更新',
                    style: FgText.regular(
                      fontSize: FgType.medium,
                      color: Palette.text,
                    ),
                  ),
                  const SizedBox(height: 36),
                  SizedBox(
                    width: 200,
                    height: 36,
                    child: FgPinkCapsuleFeedback(
                      enabled: _buttonEnabled,
                      onPressed: _onAction,
                      builder: (hovered, _) => Container(
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: !_buttonEnabled
                              ? Palette.search
                              : (hovered ? kPinkCapsuleHover : Palette.accent),
                          borderRadius: BorderRadius.circular(18),
                        ),
                        child: Text(
                          _buttonLabel,
                          style: FgText.regular(
                            fontSize: FgType.small,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 24),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Text(
                      hint,
                      textAlign: TextAlign.center,
                      style: FgText.regular(fontSize: 12, color: hintColor),
                    ),
                  ),
                ],
              ),
            ),
            Positioned(
              top: 8,
              right: 8,
              child: IconButton(
                icon: const Icon(Icons.close, color: Palette.muted),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
