import '../theme/fg_ui.dart';

import '../theme/palette.dart';
import '../theme/typography.dart';
import 'app_version.dart';

/// 版本信息弹窗：当前版本、发布时间、操作系统版本等。
class VersionDialog extends StatelessWidget {
  const VersionDialog({super.key});

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Palette.popup,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: Palette.border),
      ),
      child: SizedBox(
        width: 380,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 22, 24, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '版本信息',
                      style: FgText.regular(
                        fontSize: FgType.medium,
                        color: Palette.text,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, color: Palette.muted),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              _row('当前版本', AppVersion.displayName),
              _row('内部代号', AppVersion.code),
              _row('发布时间', AppVersion.publishDate),
              _row('操作系统', AppVersion.osVersion),
            ],
          ),
        ),
      ),
    );
  }

  Widget _row(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 72,
            child: Text(
              label,
              style: FgText.regular(fontSize: 13, color: Palette.muted),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: FgText.regular(fontSize: 13, color: Palette.text),
            ),
          ),
        ],
      ),
    );
  }
}
