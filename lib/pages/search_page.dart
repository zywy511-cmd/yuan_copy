import 'package:material_ui/material_ui.dart';

import '../api/copy_api.dart';
import '../api/copy_models.dart';
import '../theme/copy_theme.dart';
import '../utils/search_history.dart';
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
  final _focus = FocusNode();
  final _scroll = ScrollController();

  final _results = <Comic>[];
  int _total = 0;
  bool _loading = false;
  bool _searched = false;
  Object? _error;
  List<String> _history = const [];

  @override
  void initState() {
    super.initState();
    SearchHistory.load().then((v) {
      if (mounted) setState(() => _history = v);
    });
    // 等页面过渡走完再弹键盘，避免进场动画和键盘同时抢帧导致的卡顿
    Future.delayed(const Duration(milliseconds: 260), () {
      if (mounted) _focus.requestFocus();
    });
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
    _focus.dispose();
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
      if (!more) {
        SearchHistory.add(keyword).then((v) {
          if (mounted) setState(() => _history = v);
        });
      }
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
                  focusNode: _focus,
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
    if (_history.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.search, size: 48, color: CopyStyle.subColor(context)),
            const SizedBox(height: 8),
            Text(
              '输入关键词开始搜索',
              style: TextStyle(fontSize: 13, color: CopyStyle.subColor(context)),
            ),
          ],
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(
        CopyStyle.hPad,
        14,
        CopyStyle.hPad,
        20,
      ),
      children: [
        Row(
          children: [
            Text(
              '搜索記錄',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: CopyStyle.titleColor(context),
              ),
            ),
            const Spacer(),
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () async {
                final v = await SearchHistory.clear();
                if (!mounted) return;
                setState(() => _history = v);
              },
              child: Text(
                '清空',
                style: TextStyle(fontSize: 12, color: CopyStyle.subColor(context)),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final k in _history)
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () async {
                  _controller.text = k;
                  await _search();
                  if (!mounted) return;
                  setState(() {});
                },
                child: Container(
                  padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
                  decoration: BoxDecoration(
                    color: CopyStyle.chipBg(context),
                    borderRadius: BorderRadius.circular(15),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 170),
                        child: Text(
                          k,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: CopyStyle.titleColor(context),
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      GestureDetector(
                        onTap: () async {
                          final v = await SearchHistory.remove(k);
                          if (!mounted) return;
                          setState(() => _history = v);
                        },
                        child: Icon(
                          Icons.close,
                          size: 14,
                          color: CopyStyle.subColor(context),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}
