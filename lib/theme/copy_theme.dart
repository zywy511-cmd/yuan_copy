import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart';

/// 官方「拷貝漫畫」App 的视觉基准。
class CopyStyle {
  CopyStyle._();

  static const brand = Color(0xFF1FA9E2);
  static const brandDeep = Color(0xFF0C93D0);
  static const brandLight = Color(0xFF45BEF0);
  static const fire = Color(0xFFFF6B00);
  static const redTag = Color(0xFFE5382F);
  static const rankGold = Color(0xFFFFB300);

  static const hPad = 12.0;
  static const cardRadius = 4.0;
  static const gridGap = 10.0;
  static const coverAspect = 3 / 4;

  static const LinearGradient headerGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [brandLight, brand, brandDeep],
  );

  static bool _dark(BuildContext c) => Theme.of(c).brightness == Brightness.dark;

  static Color pageBg(BuildContext c) =>
      _dark(c) ? const Color(0xFF0F0F0F) : const Color(0xFFF2F3F5);

  static Color sectionBg(BuildContext c) =>
      _dark(c) ? const Color(0xFF1B1B1B) : Colors.white;

  static Color titleColor(BuildContext c) =>
      _dark(c) ? const Color(0xFFEDEDED) : const Color(0xFF1A1A1A);

  static Color subColor(BuildContext c) =>
      _dark(c) ? const Color(0xFF9A9A9A) : const Color(0xFF9B9B9B);

  static Color dividerColor(BuildContext c) =>
      _dark(c) ? const Color(0xFF2A2A2A) : const Color(0xFFEDEDED);

  static Color chipBg(BuildContext c) =>
      _dark(c) ? const Color(0xFF262626) : const Color(0xFFF5F6F7);

  /// 章节格子的底色：比 chipBg 更实，和页面底色拉开对比（原来几乎看不出边框）
  static Color chapterBg(BuildContext c) =>
      _dark(c) ? const Color(0xFF2C2C2C) : const Color(0xFFE9EEF4);

  /// 章节格子的描边：常驻一条细边，格子边界清楚
  static Color chapterBorder(BuildContext c) =>
      _dark(c) ? const Color(0xFF3D3D3D) : const Color(0xFFD5DEE8);

  static Color placeholderBg(BuildContext c) =>
      _dark(c) ? const Color(0xFF232323) : const Color(0xFFEDEFF1);
}

/// 全局滚动行为：iOS 上要跟手、有回弹，不能像网页一样硬切。
class CopyScrollBehavior extends MaterialScrollBehavior {
  const CopyScrollBehavior();

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) =>
      const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics());

  @override
  Widget buildOverscrollIndicator(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) => child; // iOS 风格：不要安卓那道蓝色水波纹发光
}

/// 全局主题：以品牌蓝为种子色，浅色为主，暗色跟随系统。
ThemeData buildCopyTheme(Brightness brightness) {
  final scheme = ColorScheme.fromSeed(
    seedColor: CopyStyle.brand,
    brightness: brightness,
  ).copyWith(primary: CopyStyle.brand, secondary: CopyStyle.fire);

  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    // 页面切换用 iOS 的横向推入 + 返回手势，别再要安卓那种淡入淡出
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {
        TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
        TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
        TargetPlatform.android: ZoomPageTransitionsBuilder(),
      },
    ),
    visualDensity: VisualDensity.standard,
    splashFactory: InkSparkle.splashFactory,
    scaffoldBackgroundColor: brightness == Brightness.dark
        ? const Color(0xFF0F0F0F)
        : const Color(0xFFF2F3F5),
    appBarTheme: const AppBarTheme(
      backgroundColor: CopyStyle.brand,
      foregroundColor: Colors.white,
      elevation: 0,
      centerTitle: true,
    ),
  );
}
