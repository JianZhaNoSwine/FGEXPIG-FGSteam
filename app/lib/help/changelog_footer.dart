import '../theme/fg_ui.dart';
import '../i18n/i18n.dart';
import '../shell/window_preset.dart';
import '../shell/window_info_bar.dart';
import 'app_version.dart';

/// 更新日志页左下角版本信息：固定英文 Latest / Update / OS 三项。
/// 位置与样式统一走 [WindowInfoBar]（窗口最底 1 格、小字号主要色、左对齐）。
class ChangelogFooter extends StatefulWidget {
  const ChangelogFooter({super.key});

  @override
  State<ChangelogFooter> createState() => _ChangelogFooterState();
}

class _ChangelogFooterState extends State<ChangelogFooter> {
  String _os = '';

  @override
  void initState() {
    super.initState();
    queryOsVersion().then((value) {
      if (!mounted) return;
      setState(() => _os = value);
    });
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<String>(
        valueListenable: I18n.locale,
        builder: (context, _, __) {
          // 固定英文，不随显示语言切换；保留 locale 监听确保父级重建时同步刷新。
          final info = [
            'Latest: ${AppVersion.displayNameLatest}',
            'Update: ${AppVersion.updateDate}',
            'OS: $_os',
          ].join(', ');

          return WindowInfoBar(left: info);
        },
      );
}
