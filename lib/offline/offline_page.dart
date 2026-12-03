import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/copy_theme.dart';
import '../pages/reader_page.dart';
import '../widgets/copy_widgets.dart';
import 'offline_store.dart';

/// 「離線漫畫」：已缓存的漫画列表 + 正在下载的任务 + 存储管理。
class OfflinePage extends StatefulWidget {
  const OfflinePage({super.key});

  @override
  State<OfflinePage> createState() => _OfflinePageState();
}

class _OfflinePageState extends State<OfflinePage> {
  final _store = OfflineStore.instance;

  @override
  void initState() {
    super.initState();
    _store.init().then((_) {
      if (mounted) setState(() {});
    });
    _store.addListener(_refresh);
  }

  @override
  void dispose() {
    _store.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final comics = _store.comics;
    final tasks = _store.tasks;

    return Scaffold(
      backgroundColor: CopyStyle.pageBg(context),
      appBar: AppBar(
        backgroundColor: CopyStyle.sectionBg(context),
        title: const Text('離線漫畫', style: TextStyle(fontSize: 16)),
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          _header(comics.length, _store.totalBytes),
          if (tasks.isNotEmpty) ...[
            const SizedBox(height: 8),
            _taskSection(tasks),
          ],
          if (comics.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 80),
              child: Column(
                children: [
                  Icon(
                    Icons.cloud_download_outlined,
                    size: 44,
                    color: CopyStyle.subColor(context),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    '還沒有緩存的漫畫\n在詳情頁點「下載」就會出現在這裡',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.6,
                      color: CopyStyle.subColor(context),
                    ),
                  ),
                ],
              ),
            )
          else
            for (final comic in comics)
              _comicTile(context, comic),
        ],
      ),
    );
  }

  Widget _header(int count, int bytes) {
    return Container(
      margin: const EdgeInsets.fromLTRB(
        CopyStyle.hPad,
        12,
        CopyStyle.hPad,
        0,
      ),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: CopyStyle.sectionBg(context),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '$count 本 · ${copyFormatBytes(bytes)}',
              style: TextStyle(
                fontSize: 12,
                color: CopyStyle.subColor(context),
              ),
            ),
          ),
          if (_store.tasks.isNotEmpty)
            TextButton(
              onPressed: () {
                HapticFeedback.selectionClick();
                _store.paused ? _store.resume() : _store.pause();
              },
              child: Text(
                _store.paused ? '繼續緩存' : '暫停緩存',
                style: const TextStyle(fontSize: 12),
              ),
            ),
          if (count > 0)
            TextButton(
              onPressed: _confirmClearAll,
              child: const Text('清理全部', style: TextStyle(fontSize: 12)),
            ),
        ],
      ),
    );
  }

  Widget _taskSection(List<OfflineTask> tasks) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: CopyStyle.hPad),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
      decoration: BoxDecoration(
        color: CopyStyle.sectionBg(context),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                '正在緩存',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: CopyStyle.titleColor(context),
                ),
              ),
              const Spacer(),
              Text(
                '${tasks.length} 話',
                style: TextStyle(
                  fontSize: 11,
                  color: CopyStyle.subColor(context),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          for (final task in tasks.take(3)) ...[
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${task.comicName} · ${task.chapterName}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      color: CopyStyle.titleColor(context),
                    ),
                  ),
                ),
                Text(
                  task.status == OfflineTaskStatus.active
                      ? '${task.completed}/${task.total}'
                      : '排隊中',
                  style: TextStyle(
                    fontSize: 11,
                    color: CopyStyle.subColor(context),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            LinearProgressIndicator(
              value: task.status == OfflineTaskStatus.active
                  ? task.progress
                  : 0,
              minHeight: 2,
              backgroundColor: CopyStyle.chipBg(context),
              valueColor: AlwaysStoppedAnimation(CopyStyle.brand),
            ),
            const SizedBox(height: 8),
          ],
        ],
      ),
    );
  }

  Widget _comicTile(BuildContext context, OfflineComic comic) {
    return InkWell(
      onTap: () => _showComicSheet(comic),
      child: Container(
        margin: const EdgeInsets.fromLTRB(
          CopyStyle.hPad,
          10,
          CopyStyle.hPad,
          0,
        ),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: CopyStyle.sectionBg(context),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          children: [
            SizedBox(
              width: 52,
              height: 52 / CopyStyle.coverAspect,
              child: CopyCover(url: comic.cover),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    comic.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: CopyStyle.titleColor(context),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${comic.chapterCount} 話 · ${copyFormatBytes(comic.bytes)}',
                    style: TextStyle(
                      fontSize: 11,
                      color: CopyStyle.subColor(context),
                    ),
                  ),
                ],
              ),
            ),
            IconButton(
              onPressed: () => _confirmDeleteComic(comic),
              icon: const Icon(Icons.delete_outline, size: 18),
              color: CopyStyle.subColor(context),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showComicSheet(OfflineComic comic) async {
    final covers = await OfflineStore.instance.chapterCovers(
      comic.pathWord,
      comic.chapters.keys,
    );
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: CopyStyle.sectionBg(context),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(14)),
      ),
      builder: (ctx) => AnimatedBuilder(
        animation: OfflineStore.instance,
        builder: (ctx, _) {
          // 删完可能整本都没了，这里从 store 里重新取当前状态
          final current = OfflineStore.instance.comics
              .where((c) => c.pathWord == comic.pathWord)
              .firstOrNull;
          if (current == null) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (ctx.mounted) Navigator.of(ctx).maybePop();
            });
            return const SizedBox.shrink();
          }
          return SizedBox(
        height: MediaQuery.of(ctx).size.height * 0.6,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      current.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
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
              child: ListView.builder(
                itemCount: current.chapters.length,
                itemBuilder: (_, i) {
                  final chapters = current.chapters.values.toList()
                    ..sort((a, b) => a.index.compareTo(b.index));
                  final chapter = chapters[i];
                  final cover = covers[chapter.uuid];
                  return ListTile(
                    dense: true,
                    leading: SizedBox(
                      width: 36,
                      height: 36 / CopyStyle.coverAspect,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(3),
                        child: cover == null
                            ? Container(
                                color: CopyStyle.chipBg(context),
                                child: Icon(
                                  Icons.image_outlined,
                                  size: 16,
                                  color: CopyStyle.subColor(context),
                                ),
                              )
                            : Image.file(
                                File(cover),
                                fit: BoxFit.cover,
                                cacheWidth: 108,
                                errorBuilder: (_, _, _) => Container(
                                  color: CopyStyle.chipBg(context),
                                  child: Icon(
                                    Icons.image_outlined,
                                    size: 16,
                                    color: CopyStyle.subColor(context),
                                  ),
                                ),
                              ),
                      ),
                    ),
                    onTap: () {
                      Navigator.of(ctx).maybePop();
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => ReaderPage(
                            pathWord: current.pathWord,
                            chapterUuid: chapter.uuid,
                            chapterName: chapter.name,
                            comicName: current.name,
                            offlineOnly: true,
                          ),
                        ),
                      );
                    },
                    title: Text(
                      chapter.name,
                      style: const TextStyle(fontSize: 13),
                    ),
                    subtitle: Text(
                      '${chapter.pageCount} 頁 · ${copyFormatBytes(chapter.bytes)}',
                      style: const TextStyle(fontSize: 11),
                    ),
                    trailing: IconButton(
                      icon: const Icon(Icons.delete_outline, size: 18),
                      onPressed: () async {
                        final ok = await _confirm(
                          '刪除「${chapter.name}」的緩存？',
                        );
                        if (!ok) return;
                        await OfflineStore.instance.deleteChapter(
                          current.pathWord,
                          chapter.uuid,
                        );
                      },
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      );
        },
      ),
    );
  }

  Future<bool> _confirm(String title) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        content: Text(title, style: const TextStyle(fontSize: 13)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('刪除'),
          ),
        ],
      ),
    );
    return ok == true;
  }

  Future<void> _confirmDeleteComic(OfflineComic comic) async {
    final ok = await _confirm('刪除「${comic.name}」的全部緩存？');
    if (!ok) return;
    await OfflineStore.instance.deleteComic(comic.pathWord);
  }

  Future<void> _confirmClearAll() async {
    final ok = await _confirm('清空全部離線緩存？此操作不可恢復');
    if (!ok) return;
    await OfflineStore.instance.clearAll();
  }
}
