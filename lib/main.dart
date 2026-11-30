import 'package:material_ui/material_ui.dart';

import 'api/copy_api.dart';
import 'pages/root_page.dart';
import 'theme/copy_theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const CopyMangaApp());
}

class CopyMangaApp extends StatefulWidget {
  const CopyMangaApp({super.key});

  @override
  State<CopyMangaApp> createState() => _CopyMangaAppState();
}

class _CopyMangaAppState extends State<CopyMangaApp> {
  @override
  void initState() {
    super.initState();
    // 启动后后台刷新线路与接口版本，失败静默，不阻塞首屏。
    CopyApi.instance.refreshAppVersion();
    CopyApi.instance.refreshDomains();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '拷貝漫畫',
      debugShowCheckedModeBanner: false,
      theme: buildCopyTheme(Brightness.light),
      darkTheme: buildCopyTheme(Brightness.dark),
      themeMode: ThemeMode.system,
      scrollBehavior: const CopyScrollBehavior(),
      home: const RootPage(),
    );
  }
}
