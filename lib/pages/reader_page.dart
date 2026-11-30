import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';

import '../api/copy_api.dart';
import '../api/copy_models.dart';
import '../theme/copy_theme.dart';
import '../utils/history.dart';
import '../widgets/comments_sheet.dart';

/// 阅读器：纵向长图、点按切换工具栏、章节连续阅读（滚到末尾自动接下一话）。
///
/// 加载方式回到最朴素的懒加载：`ListView.builder` + `CachedNetworkImage` 按需构建、
/// 按需下载（不做事先预热）。章节仍然会自动接续，接上来的部分同样按需加载。
class ReaderPage extends StatefulWidget {
  const ReaderPage({
    super.key,
    required this.pathWord,
    required this.chapterUuid,
    this.chapterName = '',
    this.comicName = '',
  });

  final String pathWord;
  final String chapterUuid;
  final String chapterName;
  final String comicName;

  @override
  State<ReaderPage> createState() => _ReaderPageState();
}

/// 一页：图片地址 + 它属于第几话（用于标题跟着阅读位置变）。
class _Page {
  const _Page(this.url, this.chapterIndex);
  final String url;
  final int chapterIndex;
}

class _LoadedChapter {
  const _LoadedChapter({
    required this.detail,
    required this.uuid,
    required this.name,
  });
  final ChapterDetail detail;
  final String uuid;
  final String name;
}

class _ReaderPageState extends State<ReaderPage> {
  final _api = CopyApi.instance;
  final _scroll = ScrollController();

  final List<_LoadedChapter> _chapters = [];
  final List<_Page> _pages = [];

  late String _uuid = widget.chapterUuid;
  late String _name = widget.chapterName;
  bool _loading = true;
  Object? _error;
  bool _chromeVisible = true;
  bool _appending = false;
  bool _appendFailed = false;
  String? _shownChapterUuid;

  ChapterDetail? get _current =>
      _chapters.isEmpty ? null : _chapters.last.detail;

  @override
  void initState() {
    super.initState();
    _open(_uuid);
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// 打开一话（重置列表），用于首次进入与「上一章」。
  Future<void> _open(String uuid) async {
    setState(() {
      _loading = true;
      _error = null;
      _appendFailed = false;
      _uuid = uuid;
      _chapters.clear();
      _pages.clear();
      _shownChapterUuid = null;
    });
    try {
      final detail = await _api.chapter(widget.pathWord, uuid);
      if (!mounted) return;
      _chapters.add(
        _LoadedChapter(
          detail: detail,
          uuid: detail.uuid.isNotEmpty ? detail.uuid : uuid,
          name: detail.name.isNotEmpty ? detail.name : widget.chapterName,
        ),
      );
      _rebuildPages();
      setState(() {
        _name = _chapters.last.name;
        _shownChapterUuid = _chapters.last.uuid;
        _loading = false;
      });
      HistoryStore.updateChapter(
        pathWord: widget.pathWord,
        comicName: widget.comicName,
        chapterName: _name,
        chapterUuid: _chapters.last.uuid,
      );
      if (_scroll.hasClients) _scroll.jumpTo(0);
      _maybeAppendNext();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e;
      });
    }
  }

  void _rebuildPages() {
    _pages.clear();
    for (var c = 0; c < _chapters.length; c++) {
      for (final url in _chapters[c].detail.contents) {
        _pages.add(_Page(url, c));
      }
    }
  }

  /// 读得越往下，预热窗口也往后走。
  void _onItemBuilt(int index) {
    if (index < _pages.length) {
      final ch = _chapters[_pages[index].chapterIndex];
      // itemBuilder 在 build 期间被调用，这里不能直接 setState，推到下一帧
      if (_shownChapterUuid != ch.uuid) {
        _shownChapterUuid = ch.uuid;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          setState(() => _name = ch.name);
          HistoryStore.updateChapter(
            pathWord: widget.pathWord,
            comicName: widget.comicName,
            chapterName: ch.name,
            chapterUuid: ch.uuid,
          );
        });
      }
    }

    // 快到底就把下一话接上，不用再点按钮
    if (index >= _pages.length - 3) _maybeAppendNext();
  }

  Future<void> _maybeAppendNext() async {
    if (_appending) return;
    final next = _current?.next;
    if (next == null || next.isEmpty) return;
    _appending = true;
    try {
      final detail = await _api.chapter(widget.pathWord, next);
      if (!mounted) return;
      _chapters.add(
        _LoadedChapter(
          detail: detail,
          uuid: detail.uuid.isNotEmpty ? detail.uuid : next,
          name: detail.name.isNotEmpty ? detail.name : '',
        ),
      );
      _rebuildPages();
      setState(() {
        _appendFailed = false;
        _uuid = _chapters.last.uuid;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _appendFailed = true);
      _showAppendError(e);
    } finally {
      _appending = false;
    }
  }

  void _showAppendError(Object e) {
    final messenger = ScaffoldMessenger.of(context);
    messenger.showSnackBar(
      SnackBar(
        content: Text('下一話加載失敗：$e'),
        action: SnackBarAction(
          label: '重試',
          onPressed: () {
            if (!mounted) return;
            setState(() => _appendFailed = false);
            _maybeAppendNext();
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          GestureDetector(
            onTap: () => setState(() => _chromeVisible = !_chromeVisible),
            child: _loading
                ? const Center(
                    child: CircularProgressIndicator(color: Colors.white),
                  )
                : _error != null
                ? _buildError()
                : ListView.builder(
                    controller: _scroll,
                    padding: EdgeInsets.zero,
                    // 末尾多一格：画「正在接下一话」或「已是最后一話」
                    itemCount: _pages.length + 1,
                    itemBuilder: (_, i) {
                      if (i >= _pages.length) return _buildTail();
                      _onItemBuilt(i);
                      return CachedNetworkImage(
                        imageUrl: _pages[i].url,
                        fit: BoxFit.fitWidth,
                        width: double.infinity,
                        fadeInDuration: const Duration(milliseconds: 120),
                        placeholder: (_, _) => const SizedBox(
                          height: 300,
                          child: Center(
                            child: CircularProgressIndicator(
                              color: Colors.white24,
                              strokeWidth: 2,
                            ),
                          ),
                        ),
                        errorWidget: (_, _, _) => SizedBox(
                          height: 120,
                          child: Center(
                            child: Icon(
                              Icons.broken_image_outlined,
                              color: Colors.white24,
                            ),
                          ),
                        ),
                      );
                    },
                  ),
          ),
          if (_chromeVisible) _buildTopBar(),
          if (_chromeVisible) _buildBottomBar(),
          _buildProgressBar(),
        ],
      ),
    );
  }

  /// 列表末尾：接下一话的转圈，或「已是最后一話」。
  Widget _buildTail() {
    if (_current?.next == null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 40),
        child: Center(
          child: Text(
            '已經是最後一話了',
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.45),
              fontSize: 12,
            ),
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 32),
      child: Center(
        child: _appendFailed
            ? TextButton(
                onPressed: () {
                  setState(() => _appendFailed = false);
                  _maybeAppendNext();
                },
                child: const Text(
                  '加載失敗，點此重試下一話',
                  style: TextStyle(color: Colors.white70, fontSize: 12),
                ),
              )
            : const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                  color: Colors.white24,
                  strokeWidth: 2,
                ),
              ),
      ),
    );
  }

  /// 阅读进度条：贴在屏幕最底部，工具栏收起时也能看进度。
  Widget _buildProgressBar() {
    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      child: IgnorePointer(
        child: AnimatedBuilder(
          animation: _scroll,
          builder: (context, _) {
            final p = _readablePosition(_scroll);
            final max = p?.maxScrollExtent ?? 0;
            final value = max <= 0 ? 0.0 : (p!.pixels / max).clamp(0.0, 1.0);
            return Container(
              height: 3,
              color: Colors.white.withValues(alpha: 0.12),
              alignment: Alignment.centerLeft,
              child: FractionallySizedBox(
                widthFactor: value,
                child: Container(color: CopyStyle.brandLight),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildError() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.cloud_off, color: Colors.white54, size: 40),
          const SizedBox(height: 10),
          Text(
            '章节加载失败\n$_error',
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white70, fontSize: 12),
          ),
          const SizedBox(height: 12),
          OutlinedButton(
            onPressed: () => _open(_uuid),
            style: OutlinedButton.styleFrom(
              foregroundColor: Colors.white,
              side: const BorderSide(color: Colors.white38),
            ),
            child: const Text('重试'),
          ),
        ],
      ),
    );
  }

  Widget _buildTopBar() {
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: Container(
        padding: EdgeInsets.only(
          top: MediaQuery.of(context).padding.top,
          left: 4,
          right: 12,
          bottom: 6,
        ),
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Colors.black87, Colors.transparent],
          ),
        ),
        child: Row(
          children: [
            IconButton(
              onPressed: () => Navigator.of(context).maybePop(),
              icon: const Icon(Icons.arrow_back_ios_new, color: Colors.white),
              iconSize: 20,
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (widget.comicName.isNotEmpty)
                    Text(
                      widget.comicName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white54,
                        fontSize: 11,
                      ),
                    ),
                ],
              ),
            ),
            _ProgressLabel(scroll: _scroll),
          ],
        ),
      ),
    );
  }

  Widget _buildBottomBar() {
    final detail = _current;
    final hasPrev = detail?.prev != null;
    final hasNext = detail?.next != null;
    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      child: Container(
        padding: EdgeInsets.only(
          bottom: MediaQuery.of(context).padding.bottom + 8,
          top: 10,
          left: 16,
          right: 16,
        ),
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.bottomCenter,
            end: Alignment.topCenter,
            colors: [Colors.black87, Colors.transparent],
          ),
        ),
        child: Row(
          children: [
            Expanded(
              child: TextButton(
                onPressed: hasPrev ? () => _open(detail!.prev!) : null,
                child: Text(
                  '上一章',
                  style: TextStyle(
                    color: hasPrev ? Colors.white : Colors.white38,
                  ),
                ),
              ),
            ),
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  _current?.index != null ? '第 ${_current!.index + 1} 話' : '',
                  style: const TextStyle(color: Colors.white70, fontSize: 11),
                ),
                InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: () => showChapterCommentsSheet(
                    context,
                    chapterUuid: _uuid,
                    chapterName: _name,
                  ),
                  child: const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    child: Row(
                      children: [
                        Icon(
                          Icons.chat_bubble_outline,
                          color: Colors.white70,
                          size: 15,
                        ),
                        SizedBox(width: 4),
                        Text(
                          '評論',
                          style: TextStyle(
                            color: Colors.white70,
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            Expanded(
              child: TextButton(
                // 下一章：把下一话直接接在当前内容后面，不跳页
                onPressed: hasNext && !_appending
                    ? () {
                        _maybeAppendNext();
                        if (_scroll.hasClients) {
                          _scroll.animateTo(
                            _scroll.position.maxScrollExtent,
                            duration: const Duration(milliseconds: 400),
                            curve: Curves.easeOut,
                          );
                        }
                      }
                    : null,
                child: Text(
                  '下一章',
                  style: TextStyle(
                    color: hasNext ? CopyStyle.brandLight : Colors.white38,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 只有在布局完成后才可以读 maxScrollExtent，否则会空指针（首帧就是这种情况）。
ScrollPosition? _readablePosition(ScrollController c) {
  if (!c.hasClients) return null;
  final p = c.position;
  return p.hasContentDimensions ? p : null;
}

/// 顶部工具栏右侧的「12%」进度文字。
class _ProgressLabel extends StatelessWidget {
  const _ProgressLabel({required this.scroll});

  final ScrollController scroll;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: scroll,
      builder: (context, _) {
        final p = _readablePosition(scroll);
        final max = p?.maxScrollExtent ?? 0;
        final value = max <= 0 ? 0.0 : (p!.pixels / max).clamp(0.0, 1.0);
        return Padding(
          padding: const EdgeInsets.only(left: 8),
          child: Text(
            '${(value * 100).toStringAsFixed(0)}%',
            style: const TextStyle(color: Colors.white70, fontSize: 11),
          ),
        );
      },
    );
  }
}
