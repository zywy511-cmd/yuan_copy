import 'package:material_ui/material_ui.dart';

import '../api/copy_api.dart';
import '../api/copy_models.dart';
import '../theme/copy_theme.dart';
import '../widgets/copy_widgets.dart';
import 'comic_detail_page.dart';

/// 搜索页：顶栏搜索框 + 结果三列网格 + 上拉加载更多。
class SearchPage extends StatefulWidget {
  const SearchPage({super.key});

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  final _api = CopyApi.instance;
  final _controller = TextEditingController();
  final _scroll = ScrollController();

  final _results = <Comic>[];
  int _total = 0;
  bool _loading = false;
  bool _searched = false;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (!_scroll.hasClients) return;
      if (_scroll.position.pixels >= _scroll.position.maxScrollExtent - 300) {
        _search(more: true);
      }
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _search({bool more = false}) async {
    final keyword = _controller.text.trim();
    if (keyword.isEmpty) return;
    if (_loading) return;
    if (more && _results.length >= _total && _total > 0) return;
    setState(() {
      _loading = true;
      _searched = true;
    });
    try {
      final res = await _api.search(
        keyword,
        offset: more ? _results.length : 0,
      );
      if (!mounted) return;
      setState(() {
        if (!more) _results.clear();
        _results.addAll(res.list);
        _total = res.total;
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: CopyStyle.pageBg(context),
      appBar: AppBar(
        titleSpacing: 0,
        title: Container(
          height: 34,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(17),
          ),
          child: Row(
            children: [
              Icon(
                Icons.search,
                size: 17,
                color: CopyStyle.brandDeep.withValues(alpha: 0.8),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: TextField(
                  controller: _controller,
                  autofocus: true,
                  textInputAction: TextInputAction.search,
                  onSubmitted: (_) => _search(),
                  style: const TextStyle(fontSize: 13, color: Colors.black87),
                  decoration: InputDecoration(
                    isDense: true,
                    border: InputBorder.none,
                    hintText: '搜索漫畫、作者',
                    hintStyle: TextStyle(
                      fontSize: 13,
                      color: Colors.black.withValues(alpha: 0.3),
                    ),
                  ),
                ),
              ),
              GestureDetector(
                onTap: () {
                  _controller.clear();
                  setState(() {
                    _results.clear();
                    _searched = false;
                  });
                },
                child: const Icon(
                  Icons.close,
                  size: 16,
                  color: Colors.black45,
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _search,
            child: const Text(
              '搜索',
              style: TextStyle(color: Colors.white, fontSize: 13),
            ),
          ),
        ],
      ),
      body: !_searched
          ? _buildHint()
          : _loading && _results.isEmpty
              ? const Center(child: CircularProgressIndicator())
              : _results.isEmpty
                  ? CopyErrorHint(
                      message: _error == null ? '没有找到相关漫画' : '搜索失败：$_error',
                      onRetry: _search,
                    )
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
                      itemCount: _results.length,
                      itemBuilder: (_, i) => CopyComicTile(
                        comic: _results[i],
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => ComicDetailPage(
                              pathWord: _results[i].pathWord,
                              initialComic: _results[i],
                            ),
                          ),
                        ),
                      ),
                    ),
    );
  }

  Widget _buildHint() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.search,
            size: 48,
            color: CopyStyle.subColor(context),
          ),
          const SizedBox(height: 8),
          Text(
            '输入关键词开始搜索',
            style: TextStyle(fontSize: 13, color: CopyStyle.subColor(context)),
          ),
        ],
      ),
    );
  }
}
