import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';


import '../api/copy_api.dart';
import '../api/copy_models.dart';
import '../offline/offline_store.dart';
import '../theme/copy_theme.dart';
import '../utils/history.dart';
import '../widgets/comments_sheet.dart';

/// 阅读器：纵向长图、点按切换工具栏、章节连续阅读（滚到末尾自动接下一话）。
///
/// 加载方式：`ListView.builder` + `CachedNetworkImage` 懒加载，另加一层「轻度近邻预取」——
/// 只对当前页后面 3 张图做预取，并发 2、单图 8 秒超时、失败静默丢弃，
/// 任何一张卡住都不会堵住后面的队列（这是之前 10 张预热 + 并发 4 卡死的直接原因）。
/// 同时给所有图限了 `memCacheWidth`，避免长图按原始尺寸解码拖慢滑动。
class ReaderPage extends StatefulWidget {
  const ReaderPage({
    super.key,
    required this.pathWord,
    required this.chapterUuid,
    this.chapterName = '',
    this.comicName = '',
    this.offlineOnly = false,
  });

  final String pathWord;
  final String chapterUuid;
  final String chapterName;
  final String comicName;

  /// 只读本地缓存：从「離線漫畫」进来时开启。
  /// 不会去请求任何没缓存的章节，也不会弹网络错误。
  final bool offlineOnly;

  @override
  State<ReaderPage> createState() => _ReaderPageState();
}

/// 列表中的一行：页面图片，或两话之间的「下一話」隔断。
class _Page {
  const _Page(this.url, this.chapterIndex, this.chapterName);
  final String url;
  final int chapterIndex;
  final String chapterName;

  bool get isDivider => url.isEmpty;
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
  final _prefetch = _PrefetchQueue(concurrent: 2);

  final List<_LoadedChapter> _chapters = [];
  final List<_Page> _pages = [];

  late String _uuid = widget.chapterUuid;
  late String _name = widget.chapterName;
  bool _loading = true;
  Object? _error;
  bool _chromeVisible = true;
  bool _appending = false;

  /// 阅读进度：用每张图的 GlobalKey 量出它在屏幕上的位置，
  /// 取「当前屏幕上可见的这几张」的中间那张作为当前页（跟 Breeze 的 ListViewObserver 一致），
  /// 再按两话之间的隔断行切分，得出「第几张 / 这一话共几张」。
  final Map<int, GlobalKey> _pageKeys = {};
  int _pageIndex = 0;
  bool _syncScheduled = false;
  bool _appendFailed = false;
  String? _shownChapterUuid;

  ChapterDetail? get _current =>
      _chapters.isEmpty ? null : _chapters.last.detail;

  @override
  void initState() {
    super.initState();
    // 缓存目录初始化放后台，不阻塞阅读
    OfflineStore.instance.init();
    _scroll.addListener(_scheduleProgress);
    _open(_uuid);
  }

  GlobalKey _pageKey(int index) =>
      _pageKeys.putIfAbsent(index, () => GlobalKey());

  /// 滚动时按帧节流地量一次位置，只在「第几张」真的变了才重建。
  void _scheduleProgress() {
    if (_syncScheduled) return;
    _syncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _syncScheduled = false;
      _measureProgress();
    });
  }

  void _measureProgress() {
    if (!mounted || _pages.isEmpty) return;

    if (!_scroll.hasClients) return;
    final viewport =
        _scroll.position.context.storageContext.findRenderObject();
    if (viewport is! RenderBox || viewport.size.height <= 0) return;

    // 找出所有正在屏幕里露出来的图
    final visible = <int>[];
    for (final entry in _pageKeys.entries) {
      if (entry.key >= _pages.length) continue;
      if (_pages[entry.key].isDivider) continue;
      final ctx = entry.value.currentContext;
      if (ctx == null) continue;
      final box = ctx.findRenderObject();
      if (box is! RenderBox || !box.hasSize) continue;
      try {
        final top = box.localToGlobal(Offset.zero, ancestor: viewport).dy;
        final bottom = top + box.size.height;
        if (bottom > 0 && top < viewport.size.height) visible.add(entry.key);
      } catch (_) {
        // 不在可滚动视口里就跳过
      }
    }
    if (visible.isEmpty) return;
    visible.sort();

    // 取可见几张里居中的那张（长图阅读时人眼看的是屏幕中间那一页）
    final middle = visible[visible.length ~/ 2];
    if (middle != _pageIndex) setState(() => _pageIndex = middle);
  }

  /// 解码宽度：够屏幕用就行，别按原始尺寸解码长图。
  int get _memWidth {
    final ratio = MediaQuery.of(context).devicePixelRatio;
    final w = (MediaQuery.of(context).size.width * ratio).round();
    return w.clamp(320, 1080);
  }

  /// 预取一张图（走 CachedNetworkImage 同一个缓存，解码宽度和显示一致）。
  Future<void> _prefetchOne(String url) async {
    if (!mounted) return;
    try {
      await precacheImage(
        CachedNetworkImageProvider(url, maxWidth: _memWidth),
        context,
      ).timeout(const Duration(seconds: 8));
    } catch (_) {
      // 预取失败无所谓，真正滚到时 CachedNetworkImage 会自己再请求
    }
  }

  @override
  void dispose() {
    _prefetch.dispose();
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
      _pageIndex = 0;
      _pageKeys.clear();
    });
    try {
      // 缓存过的章节直接读本地，没网也能看（缓存还没准备好就直接走接口）
      final local = OfflineStore.instance.ready
          ? await OfflineStore.instance.localChapter(widget.pathWord, uuid)
          : null;
      if (widget.offlineOnly && local == null) {
        throw StateError('這一話的緩存已不存在');
      }
      final detail = local ?? await _api.chapter(widget.pathWord, uuid);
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
      _pageIndex = 0;
      WidgetsBinding.instance.addPostFrameCallback((_) => _measureProgress());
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
      final chapter = _chapters[c];
      // 只在两话之间加隔断，第一话前面不加
      if (c > 0) _pages.add(_Page('', c, chapter.name));
      for (final url in chapter.detail.contents) {
        _pages.add(_Page(url, c, chapter.name));
      }
    }
  }

  /// 读得越往下，后面的近邻预取也往后走。
  void _onItemBuilt(int index) {
    // 只对当前页后面 3 张做预取（跳过隔断行）
    final urls = <String>[];
    for (var j = index + 1; j <= index + 3 && j < _pages.length; j++) {
      final p = _pages[j];
      if (!p.isDivider && !p.url.startsWith('/')) urls.add(p.url);
    }
    _prefetch.addAll(urls, _prefetchOne);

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

  /// 离线模式下是否存在下一话缓存
  bool get _hasNextCached {
    if (_current == null) return false;
    return OfflineStore.instance.nextCachedChapter(
          widget.pathWord,
          _current!.index,
        ) !=
        null;
  }

  Future<void> _maybeAppendNext() async {
    if (_appending) return;
    if (widget.offlineOnly) {
      await _appendOfflineNext();
      return;
    }
    final next = _current?.next;
    if (next == null || next.isEmpty) return;
    _appending = true;
    try {
      final local = OfflineStore.instance.ready
          ? await OfflineStore.instance.localChapter(widget.pathWord, next)
          : null;
      final detail = local ?? await _api.chapter(widget.pathWord, next);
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

  /// 离线模式：按 index 顺序找下一话已缓存章节，命中就直接接上，不联网。
  Future<void> _appendOfflineNext() async {
    final current = _current;
    if (current == null) return;
    final chapter = OfflineStore.instance.nextCachedChapter(
      widget.pathWord,
      current.index,
    );
    if (chapter == null) return;
    _appending = true;
    try {
      final local = OfflineStore.instance.ready
          ? await OfflineStore.instance.localChapter(
              widget.pathWord,
              chapter.uuid,
            )
          : null;
      if (!mounted || local == null) return;
      _chapters.add(
        _LoadedChapter(
          detail: local,
          uuid: chapter.uuid,
          name: chapter.name,
        ),
      );
      _rebuildPages();
      setState(() => _uuid = chapter.uuid);
    } finally {
      _appending = false;
    }
  }

  void _showAppendError(Object e) {
    // 离线阅读时不弹网络错误，避免打断
    if (widget.offlineOnly) return;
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
                      final page = _pages[i];
                      if (page.isDivider) {
                        return KeyedSubtree(
                          key: _pageKey(i),
                          child: _buildChapterDivider(page),
                        );
                      }
                      if (page.url.startsWith('/')) {
                        return KeyedSubtree(
                          key: _pageKey(i),
                          child: Image.file(
                            File(page.url),
                            fit: BoxFit.fitWidth,
                            width: double.infinity,
                            errorBuilder: (_, _, _) => const SizedBox(
                              height: 120,
                              child: Center(
                                child: Icon(
                                  Icons.broken_image_outlined,
                                  color: Colors.white24,
                                ),
                              ),
                            ),
                          ),
                        );
                      }
                      return KeyedSubtree(
                        key: _pageKey(i),
                        child: CachedNetworkImage(
                        imageUrl: page.url,
                        fit: BoxFit.fitWidth,
                        width: double.infinity,
                        // 长图别按原始尺寸解码，省内存也省解码时间
                        memCacheWidth: _memWidth,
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
                        ),
                      );
                    },
                  ),
          ),
          if (_chromeVisible) _buildTopBar(),
          if (_chromeVisible) _buildBottomBar(),
          _buildProgressPill(),
        ],
      ),
    );
  }

  /// 列表末尾：接下一话的转圈，或「已是最后一話」。
  Widget _buildTail() {
    final noNext = widget.offlineOnly
        ? !_hasNextCached
        : _current?.next == null;
    if (noNext) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 40),
        child: Center(
          child: Text(
            widget.offlineOnly ? '已經是最後一話緩存了' : '已經是最後一話了',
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

  /// 两话之间的间隔提示：一条细线 + 「下一話 · 章节名」，就是列表里的普通一行，不挡内容。
  Widget _buildChapterDivider(_Page page) {
    return Container(
      color: Colors.black,
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
      child: Row(
        children: [
          Expanded(
            child: Container(height: 1, color: Colors.white.withValues(alpha: 0.14)),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Text(
              page.chapterName.isEmpty ? '下一話' : '下一話 · ${page.chapterName}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.55),
                fontSize: 11,
              ),
            ),
          ),
          Expanded(
            child: Container(height: 1, color: Colors.white.withValues(alpha: 0.14)),
          ),
        ],
      ),
    );
  }

  /// 左下角的阅读进度胶囊，例如「16/215」：左边是当前章节内的第几张，右边是这一话总张数。
  Widget _buildProgressPill() {
    if (_loading || _error != null || _pages.isEmpty) {
      return const SizedBox.shrink();
    }
    var start = 0;
    for (var i = _pageIndex; i >= 0 && i < _pages.length; i--) {
      if (_pages[i].isDivider) {
        start = i + 1;
        break;
      }
    }
    var end = _pages.length;
    for (var i = _pageIndex; i < _pages.length; i++) {
      if (_pages[i].isDivider) {
        end = i;
        break;
      }
    }
    final total = end - start;
    if (total <= 0) return const SizedBox.shrink();
    final current = (_pageIndex - start + 1).clamp(1, total);

    return Positioned(
      left: 14,
      bottom: _chromeVisible
          ? 96
          : MediaQuery.of(context).padding.bottom + 20,
      child: IgnorePointer(
        child: AnimatedOpacity(
          duration: const Duration(milliseconds: 160),
          opacity: _chromeVisible ? 0.85 : 1,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.72),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Text(
              '$current/$total',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 13,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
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

/// 近邻预取队列：并发 2、单任务超时由调用方控制，失败不影响队列。
class _PrefetchQueue {
  _PrefetchQueue({this.concurrent = 2});

  final int concurrent;
  final _queue = <String>[];
  final _known = <String>{};
  int _active = 0;
  bool _disposed = false;

  void dispose() {
    _disposed = true;
    _queue.clear();
  }

  void addAll(Iterable<String> urls, Future<void> Function(String) fetch) {
    if (_disposed) return;
    for (final u in urls) {
      if (u.isEmpty || !_known.add(u)) continue;
      _queue.add(u);
    }
    _pump(fetch);
  }

  void _pump(Future<void> Function(String) fetch) {
    while (!_disposed && _active < concurrent && _queue.isNotEmpty) {
      final url = _queue.removeAt(0);
      _active++;
      fetch(url).whenComplete(() {
        _active--;
        if (!_disposed) _pump(fetch);
      });
    }
  }
}
