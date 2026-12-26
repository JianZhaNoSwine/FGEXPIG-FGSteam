import '../i18n/i18n.dart';
import '../theme/fg_ui.dart';
import '../theme/palette.dart';
import '../theme/scroll_behavior.dart';
import 'android_shell.dart';

/// Android 端应用入口：主题与色板沿用 Win，交互/尺寸/字号按 Android 习惯。
class AndroidApp extends StatelessWidget {
  const AndroidApp({super.key});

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
        theme: ThemeData(
          useMaterial3: true,
          brightness: Brightness.dark,
          fontFamily: 'Sarasa',
          fontFamilyFallback: const ['NotoEmoji', 'Segoe UI Emoji'],
          scaffoldBackgroundColor: Palette.appBg,
          canvasColor: Palette.appBg,
          cardColor: Palette.card,
          dialogBackgroundColor: Palette.panel,
          splashColor: Colors.transparent,
          colorScheme: ColorScheme.fromSeed(
            seedColor: Palette.accent,
            brightness: Brightness.dark,
          ),
          appBarTheme: const AppBarTheme(
            backgroundColor: Palette.appBg,
            foregroundColor: Palette.text,
            elevation: 0,
            scrolledUnderElevation: 0,
            centerTitle: true,
            titleTextStyle: TextStyle(
              fontFamily: 'Sarasa',
              fontSize: 18,
              fontWeight: FontWeight.w500,
              color: Palette.text,
            ),
          ),
        ),
        home: AndroidShell(key: ValueKey<String>(lang)),
      ),
    );
  }
}
