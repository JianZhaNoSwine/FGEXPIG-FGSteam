import '../theme/fg_ui.dart';

import '../help/changelog_footer.dart';
import 'activity_page.dart';
import 'mail_page.dart';
import '../help/periodic_table.dart';
import '../theme/grid.dart';
import 'app_page.dart';

class PageContent extends StatelessWidget {
  const PageContent({super.key, required this.page});

  final AppPage page;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        // 内容区宽度上限 42 格：窗口再宽，内容也固定在此宽度内居中，
        // 加长窗口时 UI 不会跟着扩展/移动。
        final w = constraints.maxWidth < FgGrid.maxContentWidth
            ? constraints.maxWidth
            : FgGrid.maxContentWidth;
        final Widget content;
        if (page == AppPage.changelog) {
          // 不能写成 const children：父级重建时 const 实例相同，
          // updateChild 会跳过更新，更新日志页和左下角信息停留在旧语言。
          content = Stack(
            children: [
              Padding(
                padding: const EdgeInsets.all(24),
                child: PeriodicTable(),
              ),
              ChangelogFooter(),
            ],
          );
        } else if (page == AppPage.message) {
          content = const MailPage();
        } else if (page == AppPage.activity) {
          content = const ActivityPage();
        } else {
          content = const SizedBox.expand();
        }
        return Center(
          child: SizedBox(
            width: w,
            height: constraints.maxHeight,
            child: content,
          ),
        );
      },
    );
  }
}
