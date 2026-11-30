import 'package:material_ui/material_ui.dart';

import '../api/copy_models.dart';
import '../state/auth.dart';
import '../theme/copy_theme.dart';
import '../utils/favorites.dart';
import '../widgets/copy_widgets.dart';
import 'comic_detail_page.dart';
import 'history_page.dart';
import 'login_page.dart';

/// 书架：登录后才可用；未登录显示「未登录」并引导去登录。
class BookshelfPage extends StatefulWidget {
  const BookshelfPage({super.key});

  @override
  State<BookshelfPage> createState() => _BookshelfPageState();
}

class _BookshelfPageState extends State<BookshelfPage> {
  List<Comic> _items = const [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final items = await Favorites.load();
    if (!mounted) return;
    setState(() {
      _items = items;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Auth.instance,
      builder: (context, _) {
        final loggedIn = Auth.instance.loggedIn;
        return Scaffold(
          backgroundColor: CopyStyle.pageBg(context),
          appBar: AppBar(
            title: const Text('我的書架'),
            actions: [
              IconButton(
                tooltip: '瀏覽記錄',
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const HistoryPage()),
                ),
                icon: const Icon(Icons.history),
              ),
              if (loggedIn)
                IconButton(
                  tooltip: '刷新',
                  onPressed: _load,
                  icon: const Icon(Icons.refresh),
                ),
            ],
          ),
          body: loggedIn ? _buildShelf(context) : _buildLoggedOut(context),
        );
      },
    );
  }

  Widget _buildLoggedOut(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.lock_outline,
            size: 42,
            color: CopyStyle.subColor(context),
          ),
          const SizedBox(height: 12),
          Text(
            '未登錄',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w600,
              color: CopyStyle.titleColor(context),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            '登錄後才能收藏漫畫',
            style: TextStyle(
              fontSize: 12,
              color: CopyStyle.subColor(context),
            ),
          ),
          const SizedBox(height: 18),
          SizedBox(
            width: 150,
            height: 40,
            child: FilledButton(
              onPressed: () async {
                final ok = await Navigator.of(context).push<bool>(
                  MaterialPageRoute(builder: (_) => const LoginPage()),
                );
                if (ok == true) _load();
              },
              style: FilledButton.styleFrom(
                backgroundColor: CopyStyle.brand,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(6),
                ),
              ),
              child: const Text('去登錄'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildShelf(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    return _items.isEmpty
        ? const CopyEmptyHint(text: '收藏的漫畫會出現在這裡')
        : GridView.builder(
            padding: const EdgeInsets.all(CopyStyle.hPad),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 3,
              mainAxisSpacing: CopyStyle.gridGap,
              crossAxisSpacing: CopyStyle.gridGap,
              childAspectRatio: 0.56,
            ),
            itemCount: _items.length,
            itemBuilder: (_, i) => CopyComicTile(
              comic: _items[i],
              onTap: () async {
                await Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => ComicDetailPage(
                      pathWord: _items[i].pathWord,
                      initialComic: _items[i],
                    ),
                  ),
                );
                _load();
              },
            ),
          );
  }

}
