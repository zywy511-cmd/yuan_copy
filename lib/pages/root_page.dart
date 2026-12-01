import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../offline/offline_progress_bar.dart';
import '../offline/offline_store.dart';
import '../theme/copy_theme.dart';
import 'bookshelf_page.dart';
import 'home_page.dart';
import 'profile_page.dart';

/// 底部导航外壳：精選 / 書架 / 我的。
class RootPage extends StatefulWidget {
  const RootPage({super.key});

  @override
  State<RootPage> createState() => _RootPageState();
}

class _RootPageState extends State<RootPage> {
  int _index = 0;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: CopyStyle.pageBg(context),
      body: Column(
        children: [
          Expanded(
            // 三个页面一直挂载、只做透明度切换：
            // 之前用 AnimatedSwitcher + ValueKey(_index)，切 Tab 会把整棵子树销毁重建，
            // 首页四个栏目的数据存在 State 里，回来就重新请求一次。
            child: Stack(
              fit: StackFit.expand,
              children: [
                _page(0, const HomePage()),
                _page(1, const BookshelfPage()),
                _page(2, const ProfilePage()),
              ],
            ),
          ),
          if (kOfflineCacheEnabled) const OfflineProgressBar(),
        ],
      ),
      bottomNavigationBar: Container(
        decoration: BoxDecoration(
          color: CopyStyle.sectionBg(context),
          border: Border(
            top: BorderSide(color: CopyStyle.dividerColor(context), width: 0.5),
          ),
        ),
        child: SafeArea(
          top: false,
          child: SizedBox(
            height: 52,
            child: Row(
              children: [
                _navItem(0, Icons.home_filled, Icons.home_outlined, '精選'),
                _navItem(1, Icons.menu_book, Icons.menu_book_outlined, '書架'),
                _navItem(2, Icons.person, Icons.person_outline, '我的'),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 常驻挂载 + 淡入淡出显隐，隐藏时不接收点击。
  Widget _page(int index, Widget child) {
    final active = _index == index;
    return IgnorePointer(
      ignoring: !active,
      child: AnimatedOpacity(
        opacity: active ? 1 : 0,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
        child: child,
      ),
    );
  }

  Widget _navItem(int index, IconData active, IconData inactive, String label) {
    final selected = _index == index;
    final color = selected ? CopyStyle.brand : CopyStyle.subColor(context);
    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          if (_index == index) return;
          HapticFeedback.selectionClick();
          setState(() => _index = index);
        },
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(selected ? active : inactive, size: 21, color: color),
            const SizedBox(height: 2),
            AnimatedDefaultTextStyle(
              duration: const Duration(milliseconds: 160),
              style: TextStyle(
                fontSize: selected ? 11.5 : 11,
                color: color,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
              ),
              child: Text(label),
            ),
          ],
        ),
      ),
    );
  }
}
