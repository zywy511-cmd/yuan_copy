import 'package:material_ui/material_ui.dart';

import '../api/copy_models.dart';
import '../theme/copy_theme.dart';
import '../utils/favorites.dart';
import '../widgets/copy_widgets.dart';
import 'comic_detail_page.dart';

/// 书架：本地收藏列表。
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
    return Scaffold(
      backgroundColor: CopyStyle.pageBg(context),
      appBar: AppBar(
        title: const Text('我的書架'),
        actions: [
          IconButton(
            tooltip: '刷新',
            onPressed: _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _items.isEmpty
              ? const CopyEmptyHint(text: '收藏的漫畫會出現在這裡')
              : GridView.builder(
                  padding: const EdgeInsets.all(CopyStyle.hPad),
                  gridDelegate:
                      const SliverGridDelegateWithFixedCrossAxisCount(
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
                ),
    );
  }
}
