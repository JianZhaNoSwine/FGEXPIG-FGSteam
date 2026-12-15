import 'i18n/i18n.dart';
import 'theme/fg_ui.dart';

import 'shell/app_shell.dart';
import 'theme/palette.dart';
import 'theme/scroll_behavior.dart';

class FgSteamApp extends StatelessWidget {
  const FgSteamApp({super.key, this.active = true, this.onFirstFrame});

  final bool active;
  final VoidCallback? onFirstFrame;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String>(
      valueListenable: I18n.locale,
      builder: (context, lang, _) => MaterialApp(
        title: 'FGSteam',
        debugShowCheckedModeBanner: false,
        themeMode: ThemeMode.dark,
        locale: Locale(
          lang.split('-').first,
          lang.contains('-') ? lang.split('-').last : null,
        ),
        scrollBehavior: const FgScrollBehavior(),
        // 放弃系统无障碍字号：无论 Windows 文本大小调到多少，应用固定 100%。
        builder: fgFixedTextScale,
        theme: ThemeData(
          useMaterial3: true,
          brightness: Brightness.dark,
          fontFamily: 'Sarasa',
          fontFamilyFallback: const ['NotoEmoji', 'Segoe UI Emoji'],
          scaffoldBackgroundColor: Palette.bg,
          colorScheme: ColorScheme.fromSeed(
            seedColor: Palette.accent,
            brightness: Brightness.dark,
          ),
          textTheme: const TextTheme().apply(
            fontFamily: 'Sarasa',
            fontFamilyFallback: const ['NotoEmoji', 'Segoe UI Emoji'],
            bodyColor: Palette.text,
            displayColor: Palette.text,
          ),
        ),
        // MaterialApp.home 变化不会重建已经存在的 Navigator 路由。
        // 把语言监听放进路由内部，切换语言时直接重建 AppShell，
        // 否则排行榜/任务/工单/会员/充值等只在 initState 构建的页面会停留在旧语言。
        home: ValueListenableBuilder<String>(
          valueListenable: I18n.locale,
          builder: (context, _, __) =>
              AppShell(active: active, onFirstFrame: onFirstFrame),
        ),
      ),
    );
  }
}
