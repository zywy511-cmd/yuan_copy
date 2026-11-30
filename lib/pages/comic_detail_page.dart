import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../api/copy_api.dart';
import '../api/copy_models.dart';
import '../theme/copy_theme.dart';
import '../utils/favorites.dart';
import '../state/auth.dart';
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
  bool _loading = true;
  Object? _error;
  Object? _chapterError;
  int _commentCount = 0;
  bool _ascending = true;
  bool _fav = false;

  @override
  void initState() {
    super.initState();
    _comic = widget.initialComic;
    LastViewed.lastPathWord = widget.pathWord;
    _load();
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

    ({List<Chapter> list, int total})? chapterData;
    Object? chapterError;
    try {
      chapterData = await _api.chapters(widget.pathWord);
    } catch (e) {
      chapterError = e;
    }

    if (!mounted) return;
    final resolved = comic ?? _comic;
    final uuidNow = resolved?.uuid ?? '';
    if (uuidNow.isNotEmpty) {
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
      _chapters = chapterData?.list ?? const [];
      _chapterError = chapterError;
      _error = (comic == null && _comic == null) ? (detailError ?? '详情加载失败') : null;
      _loading = false;
    });
  }

  void _showComicComments() {
    final api = _api;
    final uuid = _comic?.uuid ?? '';
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(14)),
      ),
      builder: (ctx) => SizedBox(
        height: MediaQuery.of(ctx).size.height * 0.66,
        child: Column(
          children: [
            const SizedBox(height: 12),
            Text(
              '全部評論',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: CopyStyle.titleColor(ctx),
              ),
            ),
            const SizedBox(height: 6),
            Expanded(
              child: CopyCommentList(
                shrinkWrap: true,
                loader: (limit, offset) =>
                    api.comicComments(uuid, limit: limit, offset: offset),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _openChapter(Chapter chapter) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ReaderPage(
          pathWord: widget.pathWord,
          chapterUuid: chapter.uuid,
          chapterName: chapter.name,
          comicName: _comic?.name ?? '',
        ),
      ),
    );
  }

  void _readFromStart() {
    if (_chapters.isEmpty) return;
    _openChapter(_chapters.first);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: CopyStyle.pageBg(context),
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
    final comicUuid = comic.uuid ?? '';
    final headerHeight = math.min(width * 0.6, 240.0);

    return CustomScrollView(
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
                SizedBox(
                  width: double.infinity,
                  height: 40,
                  child: FilledButton(
                    onPressed: _chapters.isEmpty ? null : _readFromStart,
                    style: FilledButton.styleFrom(
                      backgroundColor: CopyStyle.brand,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                    child: const Text('開始閱讀'),
                  ),
                ),
              ],
            ),
          ),
        ),
        SliverToBoxAdapter(
          child: Container(
            color: CopyStyle.sectionBg(context),
            margin: const EdgeInsets.only(top: CopyStyle.gridGap),
            child: CopySectionHeader(
              title: '章節列表（${_chapters.length}）',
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
          padding: const EdgeInsets.symmetric(horizontal: CopyStyle.hPad),
          sliver: _chapters.isEmpty
              ? SliverToBoxAdapter(
                  child: _chapterError == null
                      ? const CopyEmptyHint(text: '暂无章节')
                      : CopyErrorHint(
                          message: '章節加載失敗：$_chapterError',
                          onRetry: _load,
                        ),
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
                    return GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => _openChapter(source),
                      child: Container(
                        alignment: Alignment.center,
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        decoration: BoxDecoration(
                          color: CopyStyle.chipBg(context),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          source.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: CopyStyle.titleColor(context),
                          ),
                        ),
                      ),
                    );
                  }, childCount: _chapters.length),
                ),
        ),
        SliverToBoxAdapter(
          child: Container(
            color: CopyStyle.sectionBg(context),
            margin: const EdgeInsets.only(top: CopyStyle.gridGap),
            child: CopySectionHeader(
              title: '漫畫評論（${_commentCount > 0 ? _commentCount : '…'}）',
              trailing: TextButton(
                onPressed: _showComicComments,
                child: const Text('全部', style: TextStyle(fontSize: 12)),
              ),
            ),
          ),
        ),
        SliverToBoxAdapter(
          child: Container(
            color: CopyStyle.sectionBg(context),
            // 评论必须等详情回来、拿到 comic uuid 之后才能请求：
            // 之前列表在首帧就拿空 uuid 发了请求，结果首次always失败，得手动点重试才行。
            child: comicUuid.isEmpty
                ? Padding(
                    padding: const EdgeInsets.symmetric(vertical: 20),
                    child: Center(
                      child: SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: CopyStyle.subColor(context),
                        ),
                      ),
                    ),
                  )
                : CopyCommentList(
                    key: ValueKey('comic-comments-$comicUuid'),
                    shrinkWrap: true,
                    emptyText: '還沒有評論',
                    loader: (limit, offset) async {
                      final page = await _api.comicComments(
                        comicUuid,
                        limit: limit,
                        offset: offset,
                      );
                      if (_commentCount != page.total && mounted) {
                        setState(() => _commentCount = page.total);
                      }
                      return page;
                    },
                  ),
          ),
        ),
        SliverToBoxAdapter(
          child: SizedBox(height: 24 + MediaQuery.of(context).padding.bottom),
        ),
      ],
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
