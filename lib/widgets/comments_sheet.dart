import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';

import '../api/copy_api.dart';
import '../api/copy_models.dart';
import '../pages/login_page.dart';
import '../state/auth.dart';
import '../theme/copy_theme.dart';
import 'load_more_listener.dart';

/// 评论列表：懒加载 + 分页 + 空/错状态，章节吐槽和漫画评论共用。
class CopyCommentList extends StatefulWidget {
  const CopyCommentList({
    super.key,
    required this.loader,
    this.emptyText = '還沒有評論，來說兩句吧',
    this.pageBg,
    this.shrinkWrap = false,
  });

  /// 由调用方决定拉章节吐槽还是漫画评论，签名统一成 (limit, offset)
  final Future<({List<CopyComment> list, int total})> Function(
    int limit,
    int offset,
  ) loader;

  final String emptyText;
  final Color? pageBg;

  /// 放在 CustomScrollView 的 Sliver 里时需要撑开真实高度
  final bool shrinkWrap;

  @override
  State<CopyCommentList> createState() => CopyCommentListState();
}

class CopyCommentListState extends State<CopyCommentList> {
  final List<CopyComment> _items = [];
  int _total = 0;
  bool _loading = true;
  bool _loadingMore = false;
  Object? _error;
  static const _pageSize = 20;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  /// 外部想重新加载时调用
  Future<void> refresh() => _refresh();

  /// 外部（滑到底上拖）触发的加载更多
  Future<void> loadMore() => _loadMore();

  Future<void> _refresh() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await widget.loader(_pageSize, 0);
      if (!mounted) return;
      setState(() {
        _items
          ..clear()
          ..addAll(page.list);
        _total = page.total;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e;
      });
    }
  }

  Future<void> _loadMore() async {
    if (_loadingMore || _items.length >= _total) return;
    setState(() => _loadingMore = true);
    try {
      final page = await widget.loader(_pageSize, _items.length);
      if (!mounted) return;
      setState(() {
        _items.addAll(page.list);
        _total = page.total;
        _loadingMore = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadingMore = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 18),
        child: Center(
          child: SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: CopyStyle.subColor(context),
            ),
          ),
        ),
      );
    }
    if (_error != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 16),
        child: Column(
          children: [
            Text(
              '評論加載失敗',
              style: TextStyle(
                fontSize: 12,
                color: CopyStyle.subColor(context),
              ),
            ),
            TextButton(
              onPressed: _refresh,
              child: const Text('重試'),
            ),
          ],
        ),
      );
    }
    if (_items.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 22),
        child: Center(
          child: Text(
            widget.emptyText,
            style: TextStyle(
              fontSize: 12,
              color: CopyStyle.subColor(context),
            ),
          ),
        ),
      );
    }

    final list = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final c in _items) _CommentRow(comment: c),
        if (_items.length < _total)
          InkWell(
            onTap: _loadMore,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 14),
              child: Center(
                child: _loadingMore
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Text(
                        '查看更多評論（${_items.length}/$_total）',
                        style: TextStyle(
                          fontSize: 12,
                          color: CopyStyle.brand,
                        ),
                      ),
              ),
            ),
          ),
      ],
    );

    if (widget.shrinkWrap) return list;
    return ListView(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      children: [list],
    );
  }
}

class _CommentRow extends StatelessWidget {
  const _CommentRow({required this.comment});

  final CopyComment comment;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipOval(
            child: SizedBox(
              width: 30,
              height: 30,
              child: comment.avatar.isEmpty
                  ? ColoredBox(
                      color: CopyStyle.placeholderBg(context),
                      child: const Icon(Icons.person, size: 16),
                    )
                  : CachedNetworkImage(
                      imageUrl: comment.avatar,
                      fit: BoxFit.cover,
                      fadeInDuration: const Duration(milliseconds: 200),
                      errorWidget: (_, _, _) => ColoredBox(
                        color: CopyStyle.placeholderBg(context),
                        child: const Icon(Icons.person, size: 16),
                      ),
                    ),
            ),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        comment.userName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: CopyStyle.titleColor(context),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      _shortTime(comment.createdAt),
                      style: TextStyle(
                        fontSize: 10,
                        color: CopyStyle.subColor(context),
                      ),
                    ),
                  ],
                ),
                if (comment.parentUserName != null) ...[
                  const SizedBox(height: 4),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: CopyStyle.chipBg(context),
                      borderRadius: BorderRadius.circular(3),
                    ),
                    child: Text(
                      '回覆 ${comment.parentUserName}：${comment.parentContent ?? ''}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        color: CopyStyle.subColor(context),
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 4),
                Text(
                  comment.content,
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.4,
                    color: CopyStyle.titleColor(context),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  static String _shortTime(String raw) {
    if (raw.isEmpty) return '';
    // 服务端给的是 "2026-11-30 07:57:09"，只留月日
    final parts = raw.split(' ');
    final date = parts.first.split('-');
    if (date.length == 3 && parts.length == 2) {
      return '${date[1]}-${date[2]} ${parts[1].substring(0, 5)}';
    }
    return raw;
  }
}

/// 章节吐槽的弹层（阅读器底部「評論」按钮触发）。
Future<void> showChapterCommentsSheet(
  BuildContext context, {
  required String chapterUuid,
  String chapterName = '',
}) {
  final api = CopyApi.instance;
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Theme.of(context).scaffoldBackgroundColor,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(14)),
    ),
    builder: (ctx) {
      final listKey = GlobalKey<CopyCommentListState>();
      // 键盘弹出时把弹层整体抬到键盘上方，不然输入框会被键盘盖住
      final insets = MediaQuery.viewInsetsOf(ctx).bottom;
      final screen = MediaQuery.of(ctx).size.height;
      final height = insets > 0
          ? screen - MediaQuery.paddingOf(ctx).top - 12
          : screen * 0.62;
      return AnimatedContainer(
        duration: const Duration(milliseconds: 240),
        curve: Curves.easeOutCubic,
        height: height,
        child: Column(
          children: [
            const SizedBox(height: 10),
            Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: CopyStyle.dividerColor(ctx),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 8, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      chapterName.isEmpty ? '本章評論' : '$chapterName · 評論',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: CopyStyle.titleColor(ctx),
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(ctx).maybePop(),
                    icon: const Icon(Icons.close, size: 18),
                  ),
                ],
              ),
            ),
            Expanded(
              child: LoadMoreListener(
                onLoadMore: () => listKey.currentState?.loadMore(),
                child: SingleChildScrollView(
                  physics: const BouncingScrollPhysics(
                    parent: AlwaysScrollableScrollPhysics(),
                  ),
                child: CopyCommentList(
                  key: listKey,
                  shrinkWrap: true,
                  emptyText: '這一話還沒有人評論',
                  loader: (limit, offset) => api.chapterComments(
                    chapterUuid,
                    limit: limit,
                    offset: offset,
                  ),
                ),
              ),
              ),
            ),
            _CommentComposer(
              onSend: (text) => api.postChapterComment(chapterUuid, text),
              onSent: () => listKey.currentState?.refresh(),
            ),
          ],
        ),
      );
    },
  );
}

/// 漫画评论弹层（详情页「評論」入口）：看评论 + 登录后可发表。
Future<void> showComicCommentsSheet(
  BuildContext context, {
  required String comicUuid,
  String comicName = '',
}) {
  final api = CopyApi.instance;
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Theme.of(context).scaffoldBackgroundColor,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(14)),
    ),
    builder: (ctx) {
      final listKey = GlobalKey<CopyCommentListState>();
      final insets = MediaQuery.viewInsetsOf(ctx).bottom;
      final screen = MediaQuery.of(ctx).size.height;
      return AnimatedContainer(
        duration: const Duration(milliseconds: 240),
        curve: Curves.easeOutCubic,
        height: insets > 0
            ? screen - MediaQuery.paddingOf(ctx).top - 12
            : screen * 0.66,
        child: Column(
          children: [
            const SizedBox(height: 10),
            Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: CopyStyle.dividerColor(ctx),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 8, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      comicName.isEmpty ? '漫畫評論' : '$comicName · 評論',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: CopyStyle.titleColor(ctx),
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(ctx).maybePop(),
                    icon: const Icon(Icons.close, size: 18),
                  ),
                ],
              ),
            ),
            Expanded(
              child: LoadMoreListener(
                onLoadMore: () => listKey.currentState?.loadMore(),
                child: SingleChildScrollView(
                  physics: const BouncingScrollPhysics(
                    parent: AlwaysScrollableScrollPhysics(),
                  ),
                child: CopyCommentList(
                  key: listKey,
                  shrinkWrap: true,
                  emptyText: '還沒有人評論，來說兩句吧',
                  loader: (limit, offset) => api.comicComments(
                    comicUuid,
                    limit: limit,
                    offset: offset,
                  ),
                ),
              ),
              ),
            ),
            _CommentComposer(
              onSend: (text) => api.postComicComment(comicUuid, text),
              onSent: () => listKey.currentState?.refresh(),
            ),
          ],
        ),
      );
    },
  );
}

/// 底部输入条：已登录可发，未登录引导去登录。
class _CommentComposer extends StatefulWidget {
  const _CommentComposer({required this.onSend, this.onSent});

  final Future<void> Function(String text) onSend;
  final VoidCallback? onSent;

  @override
  State<_CommentComposer> createState() => _CommentComposerState();
}

class _CommentComposerState extends State<_CommentComposer> {
  final _ctrl = TextEditingController();
  final _focus = FocusNode();
  bool _busy = false;

  @override
  void dispose() {
    _ctrl.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final text = _ctrl.text.trim();
    if (text.isEmpty || _busy) return;
    setState(() => _busy = true);
    try {
      await widget.onSend(text);
      if (!mounted) return;
      _ctrl.clear();
      _focus.unfocus();
      widget.onSent?.call();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$e')),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final insets = MediaQuery.viewInsetsOf(context).bottom;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
      padding: EdgeInsets.fromLTRB(
        12,
        8,
        12,
        // 键盘弹出时让它自己顶上来，收起来才用安全区底部
        insets > 0 ? insets : MediaQuery.paddingOf(context).bottom + 8,
      ),
      decoration: BoxDecoration(
        color: CopyStyle.sectionBg(context),
        border: Border(
          top: BorderSide(color: CopyStyle.dividerColor(context)),
        ),
      ),
      child: AnimatedBuilder(
        animation: Auth.instance,
        builder: (context, _) {
          if (!Auth.instance.loggedIn) {
            return Row(
              children: [
                Expanded(
                  child: Text(
                    '登錄後可以發表評論',
                    style: TextStyle(
                      fontSize: 12,
                      color: CopyStyle.subColor(context),
                    ),
                  ),
                ),
                TextButton(
                  onPressed: () async {
                    final ok = await Navigator.of(context).push<bool>(
                      MaterialPageRoute(builder: (_) => const LoginPage()),
                    );
                    if (ok == true && mounted) setState(() {});
                  },
                  child: const Text('去登錄', style: TextStyle(fontSize: 12)),
                ),
              ],
            );
          }
          return Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _ctrl,
                  focusNode: _focus,
                  minLines: 1,
                  maxLines: 4,
                  maxLength: 200,
                  textInputAction: TextInputAction.send,
                  scrollPadding: const EdgeInsets.only(bottom: 140),
                  onSubmitted: (_) => _send(),
                  style: const TextStyle(fontSize: 13),
                  decoration: InputDecoration(
                    hintText: '說兩句…（3–200 字）',
                    hintStyle: TextStyle(
                      fontSize: 12,
                      color: CopyStyle.subColor(context),
                    ),
                    counterText: '',
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    filled: true,
                    fillColor: CopyStyle.chipBg(context),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(18),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                height: 34,
                child: FilledButton(
                  onPressed: _busy ? null : _send,
                  style: FilledButton.styleFrom(
                    backgroundColor: CopyStyle.brand,
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(17),
                    ),
                  ),
                  child: _busy
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Text('發送', style: TextStyle(fontSize: 12)),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
