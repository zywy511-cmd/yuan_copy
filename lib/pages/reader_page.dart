import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';

import '../api/copy_api.dart';
import '../api/copy_models.dart';
import '../theme/copy_theme.dart';
import '../utils/history.dart';
import '../widgets/comments_sheet.dart';

/// 阅读器：纵向长图 + 点按切换工具栏 + 上下章切换。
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

class _ReaderPageState extends State<ReaderPage> {
  final _api = CopyApi.instance;
  final _scroll = ScrollController();

  late String _uuid = widget.chapterUuid;
  late String _name = widget.chapterName;
  ChapterDetail? _detail;
  bool _loading = true;
  Object? _error;
  bool _chromeVisible = true;

  @override
  void initState() {
    super.initState();
    _load(_uuid);
  }

  Future<void> _load(String uuid) async {
    setState(() {
      _loading = true;
      _error = null;
      _uuid = uuid;
    });
    try {
      final detail = await _api.chapter(widget.pathWord, uuid);
      if (!mounted) return;
      setState(() {
        _detail = detail;
        _name = detail.name.isNotEmpty ? detail.name : _name;
        _loading = false;
      });
      HistoryStore.updateChapter(
        pathWord: widget.pathWord,
        comicName: widget.comicName,
        chapterName: _name,
      );
      if (_scroll.hasClients) _scroll.jumpTo(0);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e;
      });
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final images = _detail?.contents ?? const <String>[];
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
                        itemCount: images.length,
                        itemBuilder: (_, i) => CachedNetworkImage(
                          imageUrl: images[i],
                          fit: BoxFit.fitWidth,
                          width: double.infinity,
                          fadeInDuration: const Duration(milliseconds: 160),
                          placeholder: (_, _) => const SizedBox(
                            height: 300,
                            child: Center(
                              child: CircularProgressIndicator(
                                color: Colors.white24,
                                strokeWidth: 2,
                              ),
                            ),
                          ),
                          errorWidget: (_, _, _) => const SizedBox(
                            height: 120,
                            child: Center(
                              child: Icon(
                                Icons.broken_image_outlined,
                                color: Colors.white24,
                              ),
                            ),
                          ),
                        ),
                      ),
          ),
          if (_chromeVisible) _buildTopBar(),
          if (_chromeVisible) _buildBottomBar(),
        ],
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
            onPressed: () => _load(_uuid),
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
    final detail = _detail;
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
                onPressed: hasPrev
                    ? () => _load(detail!.prev!)
                    : null,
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
                  _detail?.index != null ? '第 ${_detail!.index + 1} 話' : '',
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
                onPressed: hasNext
                    ? () => _load(detail!.next!)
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
