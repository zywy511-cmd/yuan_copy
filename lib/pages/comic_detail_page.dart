import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../api/copy_api.dart';
import '../api/copy_models.dart';
import '../offline/offline_store.dart';
import '../theme/copy_theme.dart';
import '../utils/favorites.dart';
import '../state/auth.dart';
import '../state/offline_gate.dart';
import '../utils/history.dart';
import '../utils/last_viewed.dart';
import '../widgets/comments_sheet.dart';
import '../widgets/copy_widgets.dart';
import 'login_page.dart';
import 'reader_page.dart';

/// 漫画详情页：大图头图 + 基本信息 + 开始阅读 + 章节列表（可切换正序/倒序）。
class ComicDetailPage extends StatefulWidget {
  const ComicDetailPage({
    super.key,
    required this.pathWord,
    this.initialComic,
  });

  final String pathWord;
  final Comic? initialComic;

  @override
  State<ComicDetailPage> createState() => _ComicDetailPageState();
}

class _ComicDetailPageState extends State<ComicDetailPage> {
  final _api = CopyApi.instance;

  Comic? _comic;
  List<Chapter> _chapters = const [];

  String get _updateText => _lastUpdate;

  /// 章节接口默认按 index 正序，首页拿到的是**最早**的几话，
  /// 所以最近更新时间要单独去拉最后一页，取其中最大的 `datetime_created`。
  Future<void> _loadLastUpdate(({List<Chapter> list, int total})? chapterData) async {
    var newest = copyFormatDate(_comic?.datetimeUpdated);
    try {
      final total = chapterData?.total ?? 0;
      if (total > 0) {
        final tail = await _api.chapters(
          widget.pathWord,
          group: _group,
          limit: 3,
          offset: total >= 3 ? total - 3 : 0,
        );
        for (final c in tail.list) {
          final d = copyFormatDate(c.datetimeCreated);
          if (d.isNotEmpty && d.compareTo(newest) > 0) newest = d;
        }
      }
    } catch (_) {
      // 拿不到就用详情里的更新时间兜底
    }
    if (mounted && newest.isNotEmpty && newest != _lastUpdate) {
      setState(() => _lastUpdate = newest);
    }
  }
  bool _loading = true;
  Object? _error;
  Object? _chapterError;
  int _commentCount = 0;
  String _readChapterUuid = ''; // 上次读到的章节，章节列表里高亮
  String _readChapterName = '';
  /// 最近更新日期：取最新一話的发布时间，拿不到再退回详情接口的 `datetime_updated`。
  String _lastUpdate = '';
  bool _ascending = true;
  bool _fav = false;
  /// 章节多选缓存模式：点「下載」→ 選「下載選中」后进入，格子上出现勾选框。
  bool _selecting = false;
  final Set<String> _selected = {};
  /// 分组（默認 / 单行本 / 全彩版…）与每组章节缓存
  List<ChapterGroup> _groups = const [];
  String _group = 'default';
  bool _chapterBusy = false;
  bool _loadingMore = false;
  int _chaptersTotal = 0;
  static const _chapterPageSize = 100;
  final Map<String, ({List<Chapter> list, int total})> _chaptersByGroup = {};
  /// 拖动多选：长按起手，手指划过哪些格子就选中/取消哪些。
  bool _dragSelectAdd = true;
  bool _dragArmed = false;
  Timer? _armTimer;
  String? _pressUuid;
  double _pressMoved = 0;
  final Map<String, GlobalKey> _tileKeys = {};

  @override
  void initState() {
    super.initState();
    _comic = widget.initialComic;
    LastViewed.lastPathWord = widget.pathWord;
    _loadReadState();
    _load();
    OfflineStore.instance.init().then((_) {
      if (mounted) setState(() {});
    });
    OfflineStore.instance.addListener(_onOfflineChanged);
  }

  void _onOfflineChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _loadReadState() async {
    final items = await HistoryStore.load();
    final hit = items
        .where((e) => e.pathWord == widget.pathWord)
        .toList();
    if (hit.isEmpty || !mounted) return;
    setState(() {
      _readChapterUuid = hit.first.chapterUuid;
      _readChapterName = hit.first.chapterName;
    });
  }


  /// 详情页动作区的「下載」按钮：图标 + 细进度环，下完变对勾。
  Widget _buildDownloadButton() {
    final store = OfflineStore.instance;
    final chapters = _chapters;
    final downloaded = chapters
        .where((c) => store.isDownloaded(widget.pathWord, c.uuid))
        .length;
    final allDone = chapters.isNotEmpty && downloaded == chapters.length;
    final batch = store.batchOf(widget.pathWord);
    final progress = batch?.progress ?? 0;

    final Widget icon = _selecting
        ? Icon(
            Icons.checklist,
            size: 18,
            color: CopyStyle.brand,
          )
        : allDone
        ? const Icon(Icons.offline_pin, size: 18, color: CopyStyle.brand)
        : batch != null && !batch.finished
        ? SizedBox(
            width: 20,
            height: 20,
            child: Stack(
              alignment: Alignment.center,
              children: [
                SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(
                    value: progress,
                    strokeWidth: 2,
                    backgroundColor: CopyStyle.chipBg(context),
                    valueColor: AlwaysStoppedAnimation(CopyStyle.brand),
                  ),
                ),
                Text(
                  '${(progress * 100).round()}',
                  style: TextStyle(
                    fontSize: 8,
                    color: CopyStyle.brand,
                  ),
                ),
              ],
            ),
          )
        : Icon(
            Icons.download_outlined,
            size: 18,
            color: CopyStyle.brand,
          );

    return SizedBox(
      height: 40,
      child: OutlinedButton(
        onPressed: chapters.isEmpty
            ? null
            : (_selecting ? _confirmSelection : _showDownloadSheet),
        style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          foregroundColor: CopyStyle.brand,
          side: BorderSide(color: CopyStyle.brand.withValues(alpha: 0.6)),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(4),
          ),
        ),
        child: icon,
      ),
    );
  }

  /// 点「下載」先给两个选择：全部緩存 / 下載選中。
  Future<void> _showDownloadSheet() async {
    final comic = _comic;
    if (comic == null) return;
    final store = OfflineStore.instance;
    final pending = _chapters
        .where((c) => !store.isDownloaded(widget.pathWord, c.uuid))
        .length;

    final choice = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: CopyStyle.sectionBg(context),
      barrierColor: Theme.of(context).brightness == Brightness.dark
          ? Colors.black54
          : Colors.black26,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(14)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 8),
            ListTile(
              leading: const Icon(Icons.checklist),
              title: const Text('下載選中', style: TextStyle(fontSize: 14)),
              subtitle: const Text(
                '先勾選要緩存的章節，再開始下載',
                style: TextStyle(fontSize: 11),
              ),
              onTap: () => Navigator.of(ctx).pop('pick'),
            ),
            ListTile(
              leading: const Icon(Icons.download_for_offline_outlined),
              title: const Text('全部緩存', style: TextStyle(fontSize: 14)),
              subtitle: Text(
                '把還沒緩存的 $pending 話全部下載',
                style: const TextStyle(fontSize: 11),
              ),
              onTap: () => Navigator.of(ctx).pop('all'),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (!mounted) return;
    if (choice == 'all') {
      // 分页时 _chapters 只有前 100 话，先把整组拉全再入队
      final all = _hasMoreChapters ? await _loadAllChapters() : _chapters;
      if (!mounted) return;
      final rest = all
          .where((c) => !store.isDownloaded(widget.pathWord, c.uuid))
          .toList();
      if (rest.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('全部章節都已緩存')),
        );
        return;
      }
      store.enqueue(comic, rest);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已加入緩存：${rest.length} 話')),
      );
    } else if (choice == 'pick') {
      setState(() {
        _selecting = true;
        // 默认一个都不勾，让用户自己挑
        _selected.clear();
      });
    }
  }

  /// 按住 ~150ms 后进入拖动选择；没到就抬手算点击，快速滑动则让列表正常滚动。
  static const _dragArmDelay = Duration(milliseconds: 150);

  void _onTilePointerDown(String uuid, Offset global) {
    if (!_selecting) return;
    _armTimer?.cancel();
    _pressUuid = uuid;
    _pressMoved = 0;
    _armTimer = Timer(_dragArmDelay, () {
      if (!mounted || _pressUuid != uuid) return;
      _dragSelectAdd = !_selected.contains(uuid);
      _applyDragSelect(uuid);
      setState(() => _dragArmed = true);
    });
  }

  void _onTilePointerMove(Offset global, Offset delta) {
    if (!_selecting) return;
    _pressMoved += delta.distance;
    if (_dragArmed) {
      _dragSelectUpdate(global);
    } else if (_pressMoved > 8) {
      // 先动了，说明是想滚动列表，别进入选择
      _armTimer?.cancel();
    }
  }

  void _onTilePointerUp() {
    final armed = _dragArmed;
    _armTimer?.cancel();
    final pressed = _pressUuid;
    _pressUuid = null;
    if (armed) {
      setState(() => _dragArmed = false);
      return;
    }
    // 没进入拖动，且基本没移动 = 正常的点击勾选
    if (pressed != null && _pressMoved <= 8) {
      setState(() {
        _selected.contains(pressed)
            ? _selected.remove(pressed)
            : _selected.add(pressed);
      });
    }
  }

  void _onTilePointerCancel() {
    _armTimer?.cancel();
    _pressUuid = null;
    if (_dragArmed) setState(() => _dragArmed = false);
  }

  void _dragSelectUpdate(Offset global) {
    final uuid = _chapterUuidAt(global);
    if (uuid == null) return;
    _applyDragSelect(uuid);
  }

  void _applyDragSelect(String uuid) {
    final has = _selected.contains(uuid);
    if (_dragSelectAdd && !has) {
      setState(() => _selected.add(uuid));
    } else if (!_dragSelectAdd && has) {
      setState(() => _selected.remove(uuid));
    }
  }

  /// 手指当前落在哪个格子上（按已构建格子的实际矩形判断）。
  String? _chapterUuidAt(Offset global) {
    for (final entry in _tileKeys.entries) {
      final ctx = entry.value.currentContext;
      if (ctx == null) continue;
      final box = ctx.findRenderObject();
      if (box is! RenderBox || !box.attached || !box.hasSize) continue;
      final rect = box.localToGlobal(Offset.zero) & box.size;
      if (rect.contains(global)) return entry.key;
    }
    return null;
  }

  @override
  void dispose() {
    _armTimer?.cancel();
    super.dispose();
  }

  void _confirmSelection() {
    final comic = _comic;
    if (comic == null) return;
    final store = OfflineStore.instance;
    final picked = _chapters
        .where(
          (c) =>
              _selected.contains(c.uuid) &&
              !store.isDownloaded(widget.pathWord, c.uuid),
        )
        .toList();
    if (picked.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('選中的章節都已經緩存過了')),
      );
      return;
    }
    store.enqueue(comic, picked);
    setState(() {
      _selecting = false;
      _selected.clear();
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('開始緩存：${picked.length} 話')),
    );
  }

  /// 多选缓存时贴在章节列表上方的操作条。
  Widget _selectionBar(BuildContext context, {Key? key}) {
    final store = OfflineStore.instance;
    final selectable = _chapters
        .where((c) => !store.isDownloaded(widget.pathWord, c.uuid))
        .length;
    return Container(
      key: key,
      margin: const EdgeInsets.fromLTRB(
        CopyStyle.hPad,
        CopyStyle.gridGap,
        CopyStyle.hPad,
        0,
      ),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: CopyStyle.sectionBg(context),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: CopyStyle.dividerColor(context)),
      ),
      child: Row(
        children: [
          Text(
            '已選 ${_selected.length} 話',
            style: TextStyle(
              fontSize: 12,
              color: CopyStyle.titleColor(context),
            ),
          ),
          const Spacer(),
          TextButton(
            onPressed: () async {
              if (_selected.isEmpty && _hasMoreChapters) {
                await _loadAllChapters();
              }
              if (!mounted) return;
              setState(() {
                if (_selected.length == selectable) {
                  _selected.clear();
                } else {
                  _selected
                    ..clear()
                    ..addAll(
                      _chapters
                          .where(
                            (c) =>
                                !store.isDownloaded(widget.pathWord, c.uuid),
                          )
                          .map((c) => c.uuid),
                    );
                }
              });
            },
            child: Text(
              _selected.length == selectable ? '全不選' : '全選',
              style: const TextStyle(fontSize: 12),
            ),
          ),
          TextButton(
            onPressed: () => setState(() {
              _selecting = false;
              _selected.clear();
            }),
            child: Text(
              '取消',
              style: TextStyle(
                fontSize: 12,
                color: CopyStyle.subColor(context),
              ),
            ),
          ),
          const SizedBox(width: 4),
          FilledButton(
            onPressed: _confirmSelection,
            style: FilledButton.styleFrom(
              backgroundColor: CopyStyle.brand,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(4),
              ),
              visualDensity: VisualDensity.compact,
            ),
            child: Text(
              '開始緩存',
              style: const TextStyle(fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
      _chapterError = null;
    });

    // 详情与章节分开请求、分开容错：章节挂了也要能把封面/简介渲染出来，
    // 而不是整页一起白掉。
    Comic? comic;
    Object? detailError;
    try {
      comic = await _api.comicDetail(widget.pathWord);
    } catch (e) {
      detailError = e;
    }

    // 分组：接口给了几组就显示几个标签；历史记录停在哪个分组就先进哪个
    final groups = comic?.groups ?? const <ChapterGroup>[];
    if (groups.isNotEmpty) {
      if (!groups.any((g) => g.pathWord == _group)) {
        _group = groups.first.pathWord;
      }
      final hist = await HistoryStore.load();
      final hit = hist.where((e) => e.pathWord == widget.pathWord).firstOrNull;
      final histGroup = hit?.chapterGroup ?? '';
      if (histGroup.isNotEmpty &&
          groups.any((g) => g.pathWord == histGroup)) {
        _group = histGroup;
      }
    }

    ({List<Chapter> list, int total})? chapterData;
    Object? chapterError;
    try {
      chapterData = await _fetchChapters(_group);
    } catch (e) {
      chapterError = e;
    }

    if (!mounted) return;
    final resolved = comic ?? _comic;
    final uuidNow = resolved?.uuid ?? '';
    if (uuidNow.isNotEmpty) {
      _loadCommentCount(uuidNow);
      final hasUuid = uuidNow;
      Favorites.contains(hasUuid).then((v) {
        if (mounted) setState(() => _fav = v);
      });
    }
    if (resolved != null) {
      HistoryStore.touch(
        pathWord: widget.pathWord,
        name: resolved.name,
        cover: resolved.cover,
      );
    }
    setState(() {
      _comic = comic ?? _comic;
      _groups = groups;
      _chapters = chapterData?.list ?? const [];
      _chaptersTotal = chapterData?.total ?? 0;
      _chapterError = chapterError;
      _error = (comic == null && _comic == null) ? (detailError ?? '详情加载失败') : null;
      _loading = false;
    });
    _loadLastUpdate(chapterData);
    _autoLoadRestChapters();
  }

  /// 分组切换：白底 + 灰边的小方块，底部留出一段空白，不贴着下面的分隔线。
  Widget _buildGroupTabs(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final boxBg = dark ? const Color(0xFF232323) : Colors.white;
    final boxBorder = dark ? const Color(0xFF3D3D3D) : const Color(0xFFDDDDDD);
    return Container(
      color: CopyStyle.sectionBg(context),
      padding: const EdgeInsets.fromLTRB(
        CopyStyle.hPad,
        10,
        CopyStyle.hPad,
        10,
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (final g in _groups)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _switchGroup(g.pathWord),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 7,
                    ),
                    decoration: BoxDecoration(
                      color: boxBg,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(
                        color: g.pathWord == _group
                            ? CopyStyle.brand.withValues(alpha: 0.65)
                            : boxBorder,
                        width: 1,
                      ),
                    ),
                    child: Text(
                      g.count > 0 ? '${g.name}（${g.count}）' : g.name,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: g.pathWord == _group
                            ? FontWeight.w600
                            : FontWeight.w400,
                        color: g.pathWord == _group
                            ? CopyStyle.brand
                            : CopyStyle.titleColor(context),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  String _groupNameOf(String g) {
    for (final x in _groups) {
      if (x.pathWord == g) return x.name;
    }
    return '';
  }

  /// 拉某一组的章节列表，并给每话标上分组信息（缓存命名要用）。
  Future<({List<Chapter> list, int total})> _fetchChapters(
    String group, {
    int offset = 0,
  }) async {
    final data = await _api.chapters(
      widget.pathWord,
      group: group,
      limit: _chapterPageSize,
      offset: offset,
    );
    final name = _groupNameOf(group);
    final tagged = data.list.map((c) => c.withGroup(group, name)).toList();
    final rec = (list: tagged, total: data.total);
    if (offset == 0) _chaptersByGroup[group] = rec;
    return rec;
  }

  bool get _hasMoreChapters =>
      _chaptersTotal > 0 && _chapters.length < _chaptersTotal;

  /// 滚到底部继续拉下一批章节（接口按 100 一页，300 多话的漫画不会被截断）
  Future<void> _loadMoreChapters() async {
    if (_loadingMore || !_hasMoreChapters) return;
    final group = _group;
    setState(() => _loadingMore = true);
    try {
      final rec = await _fetchChapters(group, offset: _chapters.length);
      if (!mounted || group != _group) return;
      final seen = _chapters.map((c) => c.uuid).toSet();
      final more = rec.list.where((c) => !seen.contains(c.uuid)).toList();
      setState(() {
        _chapters = [..._chapters, ...more];
        _chaptersTotal = rec.total;
        _loadingMore = false;
        // 接口没给新东西就当到底了，避免死循环
        if (more.isEmpty) _chaptersTotal = _chapters.length;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  /// 首屏出来后继续自动把剩余分页拉完，不等用户滑到底。
  /// 拉取期间列表末尾显示「正在加載更多章節（x/y）」。
  Future<void> _autoLoadRestChapters() async {
    if (_loadingMore || !_hasMoreChapters) return;
    setState(() => _loadingMore = true);
    var guard = 0;
    while (mounted && _hasMoreChapters && guard < 20) {
      guard++;
      final group = _group;
      try {
        final rec = await _fetchChapters(group, offset: _chapters.length);
        if (!mounted || group != _group) break;
        final seen = _chapters.map((c) => c.uuid).toSet();
        final more = rec.list.where((c) => !seen.contains(c.uuid)).toList();
        if (more.isEmpty) {
          setState(() => _chaptersTotal = _chapters.length);
          break;
        }
        setState(() => _chapters = [..._chapters, ...more]);
      } catch (_) {
        // 失败就停在这里，用户点重试或切组会再拉
        break;
      }
    }
    if (mounted) setState(() => _loadingMore = false);
  }

  /// 一次把这一组的所有章节拉完（全部緩存 / 全選要用）
  Future<List<Chapter>> _loadAllChapters() async {
    var list = [..._chapters];
    var guard = 0;
    while (list.length < _chaptersTotal && guard < 10) {
      guard++;
      final rec = await _fetchChapters(_group, offset: list.length);
      final seen = list.map((c) => c.uuid).toSet();
      final more = rec.list.where((c) => !seen.contains(c.uuid)).toList();
      if (more.isEmpty) break;
      list = [...list, ...more];
    }
    if (mounted) setState(() => _chapters = list);
    return list;
  }

  Future<void> _switchGroup(String group) async {
    if (group == _group) return;
    setState(() {
      _group = group;
      _selecting = false;
      _selected.clear();
      _chapterError = null;
      _chapters = const [];
      _chaptersTotal = 0;
    });
    final cached = _chaptersByGroup[group];
    if (cached != null) {
      setState(() {
        _chapters = cached.list;
        _chaptersTotal = cached.total;
      });
      _loadLastUpdate(cached);
      _autoLoadRestChapters();
      return;
    }
    setState(() => _chapterBusy = true);
    try {
      final data = await _fetchChapters(group);
      if (!mounted || _group != group) return;
      setState(() {
        _chapters = data.list;
        _chaptersTotal = data.total;
        _chapterBusy = false;
      });
      _loadLastUpdate(data);
      _autoLoadRestChapters();
    } catch (e) {
      if (!mounted || _group != group) return;
      setState(() {
        _chapterBusy = false;
        _chapterError = e;
      });
    }
  }

  /// 拉一次评论总数，只用于「評論 N」按钮上的数字。
  Future<void> _loadCommentCount(String uuid) async {
    try {
      final page = await _api.comicComments(uuid, limit: 1);
      if (mounted) setState(() => _commentCount = page.total);
    } catch (_) {
      // 数量拿不到就不显示，不影响入口
    }
  }

  void _showComicComments() {
    final comic = _comic;
    if (comic == null) return;
    showComicCommentsSheet(
      context,
      comicUuid: comic.uuid ?? '',
      comicName: comic.name,
    );
  }

  Future<void> _openChapter(Chapter chapter) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ReaderPage(
          pathWord: widget.pathWord,
          chapterUuid: chapter.uuid,
          chapterName: chapter.name,
          comicName: _comic?.name ?? '',
          chapterGroup: chapter.group,
        ),
      ),
    );
    // 从阅读器回来：刷新「读到哪一话」，章节列表里那一格会加深
    if (mounted) await _loadReadState();
  }

  /// 上次读到的那一话（还在当前章节列表里才算）
  Chapter? get _resumeChapter {
    if (_readChapterUuid.isEmpty && _readChapterName.isEmpty) return null;
    for (final c in _chapters) {
      if (_readChapterUuid.isNotEmpty && c.uuid == _readChapterUuid) return c;
      if (_readChapterUuid.isEmpty && c.name == _readChapterName) return c;
    }
    return null;
  }

  /// 有阅读记录就从上次那一话接着看，没有才从第一话开始
  void _readOrResume() {
    if (_chapters.isEmpty) return;
    _openChapter(_resumeChapter ?? _chapters.first);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: CopyStyle.sectionBg(context),
      appBar: AppBar(
        title: Text(_comic?.name ?? '漫畫詳情'),
        actions: [
          IconButton(
            tooltip: _fav ? '取消收藏' : '收藏',
            onPressed: _comic == null
                ? null
                : () async {
                    final navigator = Navigator.of(context);
                    final messenger = ScaffoldMessenger.of(context);
                    // 收藏需要登录：未登录先引导去登录
                    if (!Auth.instance.loggedIn) {
                      final ok = await navigator.push<bool>(
                        MaterialPageRoute(builder: (_) => const LoginPage()),
                      );
                      if (ok != true || !mounted) return;
                    }
                    final now = await Favorites.toggle(_comic!);
                    if (!mounted) return;
                    setState(() => _fav = now);
                    messenger.showSnackBar(
                      SnackBar(
                        content: Text(now ? '已加入書架' : '已取消收藏'),
                        duration: const Duration(milliseconds: 1200),
                      ),
                    );
                  },
            icon: Icon(
              _fav ? Icons.bookmark : Icons.bookmark_border,
            ),
          ),
        ],
      ),
      body: _loading && _comic == null
          ? _buildSkeleton(context)
          : _error != null && _comic == null
              ? CopyErrorHint(message: '加载失败：$_error\n\n${_api.lastErrorLog}', onRetry: _load)
              : _buildContent(_comic!),
    );
  }

  /// 加载中的骨架屏：比转圈更接近官方那种「内容先占位、随后浮现」的观感。
  Widget _buildSkeleton(BuildContext context) {
    final width = MediaQuery.of(context).size.width;
    return SingleChildScrollView(
      physics: const NeverScrollableScrollPhysics(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Stack(
            children: [
              CopyShimmerBox(height: math.min(width * 0.6, 240), width: width),
              Positioned(
                left: CopyStyle.hPad,
                right: CopyStyle.hPad,
                bottom: 12,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    CopyShimmerBox(width: 84, height: 112),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          CopyShimmerBox(height: 16, width: width * 0.5),
                          const SizedBox(height: 8),
                          CopyShimmerBox(height: 12, width: width * 0.3),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          Container(
            color: CopyStyle.sectionBg(context),
            padding: const EdgeInsets.all(CopyStyle.hPad),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CopyShimmerBox(height: 12, width: width * 0.35),
                const SizedBox(height: 10),
                CopyShimmerBox(height: 12, width: width * 0.8),
                const SizedBox(height: 10),
                CopyShimmerBox(height: 40, width: width - CopyStyle.hPad * 2),
              ],
            ),
          ),
          const SizedBox(height: CopyStyle.gridGap),
          Container(
            color: CopyStyle.sectionBg(context),
            padding: const EdgeInsets.all(CopyStyle.hPad),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (var i = 0; i < 9; i++) CopyShimmerBox(width: 76, height: 34),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildContent(Comic comic) {
    final width = MediaQuery.of(context).size.width;
    final headerHeight = math.min(width * 0.6, 240.0);

    return ColoredBox(
      color: CopyStyle.sectionBg(context),
      child: NotificationListener<ScrollNotification>(
      onNotification: (n) {
        if (n.metrics.extentAfter < 1200) {
          _loadMoreChapters();
        }
        return false;
      },
      child: CustomScrollView(
      physics: _dragArmed ? const NeverScrollableScrollPhysics() : null,
      slivers: [
        SliverToBoxAdapter(
          child: Stack(
            children: [
              SizedBox(
                height: headerHeight,
                width: double.infinity,
                child: CopyCover(url: comic.cover, radius: 0, fit: BoxFit.cover),
              ),
              Positioned.fill(
                child: DecoratedBox(
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Colors.transparent, Colors.black87],
                    ),
                  ),
                ),
              ),
              Positioned(
                left: CopyStyle.hPad,
                right: CopyStyle.hPad,
                bottom: 12,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    SizedBox(
                      width: 84,
                      height: 84 / CopyStyle.coverAspect,
                      child: CopyCover(url: comic.cover),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            comic.name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            comic.authorText,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              color: Colors.white.withValues(alpha: 0.8),
                            ),
                          ),
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              const Icon(
                                Icons.local_fire_department,
                                size: 13,
                                color: CopyStyle.fire,
                              ),
                              Text(
                                copyFormatPopular(comic.popular),
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: Colors.white,
                                ),
                              ),
                              if (comic.statusName.isNotEmpty) ...[
                                const SizedBox(width: 8),
                                Text(
                                  comic.statusName,
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: Colors.white.withValues(alpha: 0.85),
                                  ),
                                ),
                              ],
                              if (comic.freeTypeDisplay.isNotEmpty) ...[
                                const SizedBox(width: 8),
                                Text(
                                  comic.freeTypeDisplay,
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: Colors.white.withValues(alpha: 0.85),
                                  ),
                                ),
                              ],
                            ],
                          ),
                          if (_updateText.isNotEmpty) ...[
                            const SizedBox(height: 4),
                            Text(
                              '最後更新：$_updateText',
                              style: TextStyle(
                                fontSize: 11,
                                color: Colors.white.withValues(alpha: 0.75),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        SliverToBoxAdapter(
          child: Container(
            color: CopyStyle.sectionBg(context),
            padding: const EdgeInsets.fromLTRB(
              CopyStyle.hPad,
              12,
              CopyStyle.hPad,
              12,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (comic.themes.isNotEmpty)
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final theme in comic.themes.take(8))
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: CopyStyle.chipBg(context),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            theme.name,
                            style: TextStyle(
                              fontSize: 11,
                              color: CopyStyle.titleColor(context),
                            ),
                          ),
                        ),
                    ],
                  ),
                if (comic.brief.trim().isNotEmpty) ...[
                  const SizedBox(height: 10),
                  _ExpandableBrief(text: comic.brief.trim()),
                ],
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: SizedBox(
                        height: 40,
                        child: FilledButton(
                          onPressed: _chapters.isEmpty ? null : _readOrResume,
                          style: FilledButton.styleFrom(
                            backgroundColor: CopyStyle.brand,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(4),
                            ),
                          ),
                          child: Text(
                            _resumeChapter == null ? '開始閱讀' : '繼續閱讀',
                          ),
                        ),
                      ),
                    ),
                    if (kOfflineCacheEnabled)
                      ValueListenableBuilder<bool>(
                        valueListenable: OfflineGate.visible,
                        builder: (context, visible, _) {
                          if (!visible) return const SizedBox.shrink();
                          return Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const SizedBox(width: 8),
                              _buildDownloadButton(),
                            ],
                          );
                        },
                      ),
                    const SizedBox(width: 8),
                    SizedBox(
                      height: 40,
                      child: OutlinedButton.icon(
                        onPressed: _comic == null ? null : _showComicComments,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: CopyStyle.brand,
                          side: BorderSide(
                            color: CopyStyle.brand.withValues(alpha: 0.6),
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(4),
                          ),
                        ),
                        icon: const Icon(Icons.chat_bubble_outline, size: 16),
                        label: Text(
                          _commentCount > 0 ? '評論 $_commentCount' : '評論',
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        SliverToBoxAdapter(
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 240),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeIn,
            transitionBuilder: (child, animation) => SizeTransition(
              sizeFactor: animation,
              alignment: Alignment.topCenter,
              child: FadeTransition(opacity: animation, child: child),
            ),
            child: _selecting
                ? _selectionBar(context, key: const ValueKey('selected'))
                : const SizedBox(
                    key: ValueKey('idle'),
                    width: double.infinity,
                  ),
          ),
        ),
        if (_groups.length > 1)
          SliverToBoxAdapter(child: _buildGroupTabs(context)),
        SliverToBoxAdapter(
          child: Container(
            color: CopyStyle.sectionBg(context),
            child: CopySectionHeader(
              title:
                  '章節列表（${_chaptersTotal > 0 ? _chaptersTotal : _chapters.length}）',
              trailing: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => setState(() => _ascending = !_ascending),
                child: Row(
                  children: [
                    Icon(
                      _ascending
                          ? Icons.arrow_upward
                          : Icons.arrow_downward,
                      size: 14,
                      color: CopyStyle.subColor(context),
                    ),
                    const SizedBox(width: 3),
                    Text(
                      _ascending ? '正序' : '倒序',
                      style: TextStyle(
                        fontSize: 12,
                        color: CopyStyle.subColor(context),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(
            CopyStyle.hPad,
            10,
            CopyStyle.hPad,
            0,
          ),
          sliver: _chapters.isEmpty
              ? SliverToBoxAdapter(
                  child: _chapterError != null
                      ? CopyErrorHint(
                          message: '章節加載失敗：$_chapterError',
                          onRetry: _load,
                        )
                      : (_loading || _chapterBusy)
                      ? Padding(
                          padding: const EdgeInsets.symmetric(vertical: 28),
                          child: Column(
                            children: [
                              SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: CopyStyle.subColor(context),
                                ),
                              ),
                              const SizedBox(height: 10),
                              Text(
                                '章節加載中…',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: CopyStyle.subColor(context),
                                ),
                              ),
                            ],
                          ),
                        )
                      : const CopyEmptyHint(text: '暂无章节'),
                )
              : SliverGrid(
                  gridDelegate:
                      const SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: 3,
                        mainAxisSpacing: 8,
                        crossAxisSpacing: 8,
                        mainAxisExtent: 40,
                      ),
                  delegate: SliverChildBuilderDelegate((_, i) {
                    final source = _ascending
                        ? _chapters[i]
                        : _chapters[_chapters.length - 1 - i];
                    final read = _readChapterUuid.isNotEmpty &&
                        (source.uuid == _readChapterUuid ||
                            source.name == _readChapterName);
                    final picked = _selected.contains(source.uuid);
                    final tile = GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: _selecting ? null : () => _openChapter(source),
                      child: Container(
                        alignment: Alignment.center,
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        decoration: BoxDecoration(
                          color: picked
                              ? CopyStyle.brand.withValues(alpha: 0.22)
                              : read
                              ? CopyStyle.brand.withValues(alpha: 0.16)
                              : CopyStyle.chapterBg(context),
                          borderRadius: BorderRadius.circular(4),
                          border: Border.all(
                            color: (read || picked)
                                ? CopyStyle.brand.withValues(alpha: 0.7)
                                : CopyStyle.chapterBorder(context),
                            width: 1,
                          ),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Flexible(
                              child: Text(
                                source.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: read
                                      ? FontWeight.w600
                                      : FontWeight.w400,
                                  color: read
                                      ? CopyStyle.brand
                                      : CopyStyle.titleColor(context),
                                ),
                              ),
                            ),
                            if (kOfflineCacheEnabled && _selecting)
                              Padding(
                                padding: const EdgeInsets.only(left: 2),
                                child: Icon(
                                  picked
                                      ? Icons.check_circle
                                      : Icons.radio_button_unchecked,
                                  size: 11,
                                  color: CopyStyle.brand,
                                ),
                              ),
                          ],
                        ),
                      ),
                    );
                    final key = _tileKeys.putIfAbsent(
                      source.uuid,
                      () => GlobalKey(),
                    );
                    if (!_selecting) {
                      return KeyedSubtree(key: key, child: tile);
                    }
                    return Listener(
                      key: key,
                      onPointerDown: (e) =>
                          _onTilePointerDown(source.uuid, e.position),
                      onPointerMove: (e) =>
                          _onTilePointerMove(e.position, e.delta),
                      onPointerUp: (_) => _onTilePointerUp(),
                      onPointerCancel: (_) => _onTilePointerCancel(),
                      child: tile,
                    );
                  }, childCount: _chapters.length),
                ),
        ),
        if (_chapters.isNotEmpty && (_hasMoreChapters || _loadingMore))
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: CopyStyle.subColor(context),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '正在加載更多章節（${_chapters.length}/$_chaptersTotal）',
                    style: TextStyle(
                      fontSize: 12,
                      color: CopyStyle.subColor(context),
                    ),
                  ),
                ],
              ),
            ),
          ),
        SliverToBoxAdapter(
          child: SizedBox(height: 24 + MediaQuery.of(context).padding.bottom),
        ),
      ],
      ),
      ),
    );
  }
}

class _ExpandableBrief extends StatefulWidget {
  const _ExpandableBrief({required this.text});

  final String text;

  @override
  State<_ExpandableBrief> createState() => _ExpandableBriefState();
}

class _ExpandableBriefState extends State<_ExpandableBrief> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () => setState(() => _expanded = !_expanded),
      child: Text(
        widget.text,
        maxLines: _expanded ? null : 3,
        overflow: _expanded ? null : TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 12,
          height: 1.5,
          color: CopyStyle.subColor(context),
        ),
      ),
    );
  }
}
