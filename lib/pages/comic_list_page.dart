import 'package:material_ui/material_ui.dart';

import '../api/copy_api.dart';
import '../api/copy_models.dart';
import '../theme/copy_theme.dart';
import '../widgets/copy_widgets.dart';
import 'comic_detail_page.dart';

enum ComicListKind { recommend, newest, finished, theme }

/// 通用「更多」列表：三列网格 + 上拉加载更多。
class ComicListPage extends StatefulWidget {
  const ComicListPage({
    super.key,
    required this.kind,
    this.theme,
    this.title,
  });

  final ComicListKind kind;
  final String? theme;
  final String? title;

  @override
  State<ComicListPage> createState() => _ComicListPageState();
}

class _ComicListPageState extends State<ComicListPage> {
  final _api = CopyApi.instance;
  final _items = <Comic>[];
  final _scroll = ScrollController();
  int _total = 0;
  bool _loading = false;
  bool _firstLoaded = false;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    _load();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    if (_scroll.position.pixels >= _scroll.position.maxScrollExtent - 300) {
      _load(more: true);
    }
  }

  Future<void> _load({bool more = false}) async {
    if (_loading) return;
    if (more && _items.length >= _total && _total > 0) return;
    setState(() => _loading = true);
    try {
      final (:list, :total) = switch (widget.kind) {
        ComicListKind.recommend => await _api.recommendations(
          offset: _items.length,
        ),
        ComicListKind.newest => await _api.newest(offset: _items.length),
        ComicListKind.finished => await _api.comics(
          ordering: '-datetime_updated',
          offset: _items.length,
        ),
        ComicListKind.theme => await _api.comics(
          theme: widget.theme,
          offset: _items.length,
        ),
      };
      if (!mounted) return;
      setState(() {
        if (!more) _items.clear();
        _items.addAll(list);
        _total = total;
        _loading = false;
        _firstLoaded = true;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _firstLoaded = true;
        _error = e;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final title = widget.title ?? switch (widget.kind) {
      ComicListKind.recommend => '漫畫推薦',
      ComicListKind.newest => '全新上架',
      ComicListKind.finished => '已完結',
      ComicListKind.theme => '分類',
    };

    return Scaffold(
      backgroundColor: CopyStyle.pageBg(context),
      appBar: AppBar(title: Text(title)),
      body: !_firstLoaded
          ? const Center(child: CircularProgressIndicator())
          : _items.isEmpty
              ? (CopyErrorHint(
                  message: _error == null ? '暂无内容' : '加载失败：$_error',
                  onRetry: _load,
                ))
              : GridView.builder(
                  controller: _scroll,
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
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => ComicDetailPage(
                          pathWord: _items[i].pathWord,
                          initialComic: _items[i],
                        ),
                      ),
                    ),
                  ),
                ),
    );
  }
}
