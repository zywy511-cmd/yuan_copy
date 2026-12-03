import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import '../api/copy_api.dart';
import '../api/copy_models.dart';

/// 离线缓存的开关：出问题把这里改回 false，UI 就完全回到纯在线版本。
/// 缓存代码全部集中在 lib/offline/，删掉目录 + 去掉几处接入点即可彻底回滚。
const bool kOfflineCacheEnabled = true;

/// 详情页「下載」按钮是否显示。
/// 想暂时藏起来就先置 false（缓存引擎、离线漫画页、已缓存章节的阅读都不受影响），
/// 以后要恢复只改回 true 即可。
/// 详情页缓存入口不再用编译期开关，改由「我的」右上角连点三下控制
/// （见 lib/state/offline_gate.dart）。

/// 单话缓存任务状态
enum OfflineTaskStatus { pending, active, done, failed }

/// 一话的缓存任务
class OfflineTask {
  OfflineTask({
    required this.pathWord,
    required this.comicName,
    required this.chapterUuid,
    required this.chapterName,
    required this.index,
    this.groupName = '',
  });

  final String pathWord;
  final String comicName;
  final String chapterUuid;
  final String chapterName;
  final int index;
  /// 非默认分组的显示名（单行本 / 全彩版），用来给缓存里的章节名加前缀
  final String groupName;

  OfflineTaskStatus status = OfflineTaskStatus.pending;
  int completed = 0;
  int total = 0;
  String? error;

  String get key => '$pathWord|$chapterUuid';

  double get progress => total <= 0 ? 0 : completed / total;
}

/// 已缓存的一话
class OfflineChapter {
  OfflineChapter({
    required this.uuid,
    required this.name,
    required this.index,
    required this.pageCount,
    required this.bytes,
    required this.savedAt,
  });

  final String uuid;
  final String name;
  final int index;
  final int pageCount;
  final int bytes;
  final DateTime savedAt;

  factory OfflineChapter.fromJson(String uuid, Map<String, dynamic> json) =>
      OfflineChapter(
        uuid: uuid,
        name: json['name']?.toString() ?? '',
        index: (json['index'] as num?)?.toInt() ?? 0,
        pageCount: (json['page_count'] as num?)?.toInt() ?? 0,
        bytes: (json['bytes'] as num?)?.toInt() ?? 0,
        savedAt: DateTime.tryParse(json['saved_at']?.toString() ?? '') ??
            DateTime.fromMillisecondsSinceEpoch(0),
      );

  Map<String, dynamic> toJson() => {
    'name': name,
    'index': index,
    'page_count': pageCount,
    'bytes': bytes,
    'saved_at': savedAt.toIso8601String(),
  };
}

/// 已缓存的一本漫画
class OfflineComic {
  OfflineComic({
    required this.pathWord,
    required this.name,
    required this.cover,
    required this.author,
    required this.chapters,
  });

  final String pathWord;
  final String name;
  final String cover;
  final String author;
  final Map<String, OfflineChapter> chapters;

  int get chapterCount => chapters.length;
  int get bytes => chapters.values.fold(0, (sum, c) => sum + c.bytes);

  factory OfflineComic.fromJson(String pathWord, Map<String, dynamic> json) {
    final chapters = <String, OfflineChapter>{};
    final raw = json['chapters'];
    if (raw is Map) {
      raw.forEach((k, v) {
        if (v is Map) {
          chapters[k.toString()] = OfflineChapter.fromJson(
            k.toString(),
            Map<String, dynamic>.from(v),
          );
        }
      });
    }
    return OfflineComic(
      pathWord: pathWord,
      name: json['name']?.toString() ?? pathWord,
      cover: json['cover']?.toString() ?? '',
      author: json['author']?.toString() ?? '',
      chapters: chapters,
    );
  }

  Map<String, dynamic> toJson() => {
    'name': name,
    'cover': cover,
    'author': author,
    'chapters': {
      for (final entry in chapters.entries) entry.key: entry.value.toJson(),
    },
  };
}

/// 一本漫画当前这一轮批量下载的进度（详情页按钮 / 底部浮条用）
class OfflineBatch {
  OfflineBatch({required this.pathWord, required this.total});
  final String pathWord;
  int total;
  int done = 0;
  OfflineTask? active;

  double get progress {
    final activeProgress = active?.progress ?? 0;
    if (total <= 0) return 0;
    return ((done + activeProgress) / total).clamp(0.0, 1.0);
  }

  bool get finished => done >= total;
}

/// 离线缓存的核心：目录管理、manifest、下载队列（话内 5 路并发）。
class OfflineStore extends ChangeNotifier {
  OfflineStore._();

  static final OfflineStore instance = OfflineStore._();

  static const _rootName = 'copymanga_offline';
  static const _manifestName = 'manifest.json';
  static const _imagesPerChapter = 5; // 话内并发
  static const _timeout = Duration(seconds: 20);

  CopyApi get _api => CopyApi.instance;

  final Map<String, OfflineComic> _comics = {};
  final List<OfflineTask> _queue = [];
  final Set<String> _queued = {};
  final Map<String, OfflineBatch> _batches = {};
  /// 已解析好的章节内容：上一话在下载时，下一话先去解析（不下载图片），
  /// 这样上一话下完可以直接开跑，省掉解析等待。
  final Map<String, ChapterDetail> _prefetched = {};
  final Set<String> _prefetching = {};

  Directory? _root;
  bool _init = false;
  bool _running = false;
  bool _paused = false;
  OfflineTask? _active;
  Dio? _dio;

  bool get ready => _init;

  List<OfflineComic> get comics {
    final list = _comics.values.toList();
    list.sort((a, b) => _lastSaved(b).compareTo(_lastSaved(a)));
    return list;
  }

  /// 正在下载/排队中的任务（先下载中，再排队中）
  List<OfflineTask> get tasks => [
    ?_active,
    ..._queue.where((t) => t.status == OfflineTaskStatus.pending),
  ];

  bool get busy => _active != null || _queue.isNotEmpty;

  bool get paused => _paused;

  /// 暂停：正在下的那一话会下完，后面的排队任务停住。
  void pause() {
    if (_paused) return;
    _paused = true;
    notifyListeners();
  }

  /// 继续缓存
  void resume() {
    if (!_paused) return;
    _paused = false;
    notifyListeners();
    _pump();
  }

  OfflineBatch? batchOf(String pathWord) => _batches[pathWord];

  int get totalBytes => _comics.values.fold(0, (sum, c) => sum + c.bytes);

  DateTime _lastSaved(OfflineComic comic) {
    var latest = DateTime.fromMillisecondsSinceEpoch(0);
    for (final c in comic.chapters.values) {
      if (c.savedAt.isAfter(latest)) latest = c.savedAt;
    }
    return latest;
  }

  // ── 初始化 ──────────────────────────────────────────────────────

  Future<void> init() async {
    if (_init) return;
    try {
      final dir = await getApplicationSupportDirectory();
      final root = Directory('${dir.path}/$_rootName');
      if (!await root.exists()) {
        await root.create(recursive: true);
      }
      _root = root;
    } catch (_) {
      // 测试环境没有 path_provider 插件，这里静默降级为「不可缓存」
      _root = null;
    }
    final manifest = File('${_root!.path}/$_manifestName');
    if (await manifest.exists()) {
      try {
        final raw = jsonDecode(await manifest.readAsString());
        if (raw is Map && raw['comics'] is Map) {
          (raw['comics'] as Map).forEach((k, v) {
            if (v is Map) {
              _comics[k.toString()] = OfflineComic.fromJson(
                k.toString(),
                Map<String, dynamic>.from(v),
              );
            }
          });
        }
      } catch (_) {
        // manifest 坏了就当空的，后面重新下
      }
    }
    _init = true;
    if (_root != null) {
      _dio = Dio(
        BaseOptions(
        connectTimeout: _timeout,
        receiveTimeout: _timeout,
        sendTimeout: _timeout,
        headers: {
          'Referer': 'https://copy3000.com/',
          'User-Agent': 'COPY/3.1.1',
        },
        responseType: ResponseType.bytes,
        ),
      );
    }
    notifyListeners();
  }

  Future<void> _persistManifest() async {
    final root = _root;
    if (root == null) return;
    final data = {
      'comics': {for (final e in _comics.entries) e.key: e.value.toJson()},
    };
    await File(
      '${root.path}/$_manifestName',
    ).writeAsString(jsonEncode(data), flush: true);
  }

  // ── 查询 ────────────────────────────────────────────────────────

  bool isDownloaded(String pathWord, String chapterUuid) =>
      _comics[pathWord]?.chapters.containsKey(chapterUuid) ?? false;

  /// 每一话的第一张图（本地文件），给列表当封面用；没有就跳过。
  Future<Map<String, String>> chapterCovers(
    String pathWord,
    Iterable<String> chapterUuids,
  ) async {
    if (!kOfflineCacheEnabled) return const {};
    await init();
    if (_root == null) return const {};
    final out = <String, String>{};
    for (final uuid in chapterUuids) {
      if (_comics[pathWord]?.chapters[uuid] == null) continue;
      final file = File('${_chapterDir(pathWord, uuid).path}/${_fileName(1)}');
      if (await file.exists()) out[uuid] = file.path;
    }
    return out;
  }

  /// 这一话的本地图片路径（按顺序）；没缓存返回 null。
  /// 阅读器据此「本地优先」，命中就不用再走网络。
  Future<List<String>?> localPages(
    String pathWord,
    String chapterUuid,
  ) async {
    if (!kOfflineCacheEnabled) return null;
    await init();
    if (_root == null) return null;
    final chapter = _comics[pathWord]?.chapters[chapterUuid];
    if (chapter == null) return null;
    final dir = _chapterDir(pathWord, chapterUuid);
    if (!await dir.exists()) return null;
    final files = await dir
        .list()
        .where((e) => e is File && !e.path.endsWith('.json'))
        .cast<File>()
        .toList();
    if (files.isEmpty) return null;
    files.sort((a, b) => a.path.compareTo(b.path));
    return files.map((f) => f.path).toList();
  }

  /// 本地已缓存的一话：构造成 ChapterDetail（contents 是本地文件路径），
  /// 阅读器命中它就不用等接口，断网也能看。
  Future<ChapterDetail?> localChapter(
    String pathWord,
    String chapterUuid,
  ) async {
    if (!kOfflineCacheEnabled) return null;
    await init();
    final chapter = _comics[pathWord]?.chapters[chapterUuid];
    if (chapter == null) return null;
    final pages = await localPages(pathWord, chapterUuid);
    if (pages == null || pages.isEmpty) return null;
    String? prev;
    String? next;
    try {
      final meta = File(
        '${_chapterDir(pathWord, chapterUuid).path}/chapter.json',
      );
      if (await meta.exists()) {
        final json = jsonDecode(await meta.readAsString());
        if (json is Map) {
          prev = json['prev']?.toString();
          next = json['next']?.toString();
        }
      }
    } catch (_) {}
    return ChapterDetail(
      uuid: chapterUuid,
      name: chapter.name,
      index: chapter.index,
      contents: pages,
      prev: prev,
      next: next,
      comicName: _comics[pathWord]?.name ?? '',
      comicPathWord: pathWord,
    );
  }

  // ── 队列 ────────────────────────────────────────────────────────

  /// 把若干话加入缓存队列；已有/已缓存的会跳过。
  Future<void> enqueue(
    Comic comic,
    List<Chapter> chapters, {
    bool toFront = false,
  }) async {
    if (!kOfflineCacheEnabled) return;
    await init();
    if (_root == null) return;
    final fresh = <OfflineTask>[];
    for (final chapter in chapters) {
      if (isDownloaded(comic.pathWord, chapter.uuid)) continue;
      final key = '${comic.pathWord}|${chapter.uuid}';
      if (_queued.contains(key)) continue;
      final task = OfflineTask(
        pathWord: comic.pathWord,
        comicName: comic.name,
        chapterUuid: chapter.uuid,
        chapterName: chapter.name,
        index: chapter.index,
        // 默认分组不加前缀，单行本/全彩版要标出来
        groupName: chapter.group == 'default' ? '' : chapter.groupName,
      );
      _queued.add(key);
      fresh.add(task);
    }
    if (fresh.isEmpty) {
      // 全是已缓存的，也要让按钮状态更新
      notifyListeners();
      return;
    }
    final batch = _batches.putIfAbsent(
      comic.pathWord,
      () => OfflineBatch(pathWord: comic.pathWord, total: 0),
    );
    batch.total += fresh.length;
    if (toFront) {
      _queue.insertAll(0, fresh);
    } else {
      _queue.addAll(fresh);
    }
    // 记一份漫画元信息，供离线列表在没有封面缓存时也能显示
    final info = _comics.putIfAbsent(
      comic.pathWord,
      () => OfflineComic(
        pathWord: comic.pathWord,
        name: comic.name,
        cover: comic.cover,
        author: comic.authorText,
        chapters: {},
      ),
    );
    if (info.name.isEmpty) {
      _comics[comic.pathWord] = OfflineComic(
        pathWord: comic.pathWord,
        name: comic.name,
        cover: comic.cover,
        author: comic.authorText,
        chapters: info.chapters,
      );
    }
    notifyListeners();
    _pump();
  }

  /// 给排队中的下一话做「解析预取」：只请求章节详情拿到图片地址列表。
  Future<void> _prefetchNextDetail() async {
    if (_paused) return;
    final next = _queue
        .where(
          (t) =>
              !_prefetched.containsKey(t.key) && !_prefetching.contains(t.key),
        )
        .toList();
    if (next.isEmpty) return;
    final task = next.first;
    _prefetching.add(task.key);
    try {
      final detail = await _api.chapter(task.pathWord, task.chapterUuid);
      if (detail.contents.isNotEmpty) {
        _prefetched[task.key] = detail;
      }
    } catch (_) {
      // 解析失败就等真正轮到它时再请求
    } finally {
      _prefetching.remove(task.key);
    }
  }

  Future<void> _pump() async {
    if (_running) return;
    _running = true;
    while (_queue.isNotEmpty) {
      if (_paused) break;
      final task = _queue.removeAt(0);
      if (isDownloaded(task.pathWord, task.chapterUuid)) {
        _queued.remove(task.key);
        continue;
      }
      _active = task;
      task.status = OfflineTaskStatus.active;
      // 边下这一话，边解析后面那一话（只解析不下载）
      unawaited(_prefetchNextDetail());
      final batch = _batches[task.pathWord];
      if (batch != null) batch.active = task;
      notifyListeners();
      try {
        await _downloadChapter(task);
        task.status = OfflineTaskStatus.done;
        batch?.done += 1;
        if (batch != null && batch.finished) batch.active = null;
      } catch (e) {
        task.status = OfflineTaskStatus.failed;
        task.error = e.toString();
        if (batch != null) {
          batch.active = null;
          // 失败不占总数，避免进度永远停在 99%
          if (batch.total > 0) batch.total -= 1;
          batch.total += 0;
        }
      } finally {
        _queued.remove(task.key);
        _active = null;
        task.completed = task.total;
        notifyListeners();
      }
    }
    _running = false;
    // 全部结束，清掉已经完成的批次
    _batches.removeWhere((_, b) => b.finished || b.total <= 0);
    notifyListeners();
  }

  /// 一话的实际下载：拿图片列表 → 5 路并发写文件 → 落 chapter.json → 记 manifest。
  Future<void> _downloadChapter(OfflineTask task) async {
    // 取章节图片列表最容易在 0 进度就失败（线路握手/限流），
    // 这里重试两轮，再不够就用串行换线重试，别直接把整话跳过。
    final detail = await _loadDetailWithRetry(task);
    final urls = detail.contents;
    if (urls.isEmpty) throw const HttpException('這壹話沒有圖片');

    final dir = _chapterDir(task.pathWord, task.chapterUuid);
    if (await dir.exists()) {
      // 之前下了一半的目录先清掉，避免新旧文件混在一起
      await dir.delete(recursive: true);
    }
    await dir.create(recursive: true);

    task.total = urls.length;
    task.completed = 0;
    notifyListeners();

    var nextIndex = 0;
    var failed = 0;
    int bytes = 0;

    Future<void> worker() async {
      while (true) {
        final i = nextIndex++;
        if (i >= urls.length) return;
        try {
          final file = File('${dir.path}/${_fileName(i + 1)}');
          final data = await _fetchImage(urls[i]);
          await file.writeAsBytes(data, flush: false);
          bytes += data.length;
        } catch (_) {
          failed++;
          rethrow;
        } finally {
          task.completed += 1;
          notifyListeners();
        }
      }
    }

    try {
      await Future.wait(
        List.generate(
          urls.length < _imagesPerChapter ? urls.length : _imagesPerChapter,
          (_) => worker(),
        ),
      );
    } catch (_) {
      // 一张失败整话回滚，别留半套图
      await dir.delete(recursive: true);
      throw HttpException('下載失敗（$failed 張）');
    }

    final baseName = detail.name.isNotEmpty ? detail.name : task.chapterName;
    final savedName = task.groupName.isEmpty
        ? baseName
        : '${task.groupName} $baseName';

    // 页面顺序写成 001/002…，阅读器按文件名排序
    await File('${dir.path}/chapter.json').writeAsString(
      jsonEncode({
        'name': savedName,
        'index': detail.index,
        'page_count': urls.length,
        'bytes': bytes,
        'prev': detail.prev,
        'next': detail.next,
      }),
    );

    final comic = _comics.putIfAbsent(
      task.pathWord,
      () => OfflineComic(
        pathWord: task.pathWord,
        name: task.comicName,
        cover: '',
        author: '',
        chapters: {},
      ),
    );
    comic.chapters[task.chapterUuid] = OfflineChapter(
      uuid: task.chapterUuid,
      name: savedName,
      index: detail.index,
      pageCount: urls.length,
      bytes: bytes,
      savedAt: DateTime.now(),
    );
    await _persistManifest();
  }

  /// 拿一话的图片列表：预取命中直接用，否则普通重试 2 轮 + 串行换线重试。
  Future<ChapterDetail> _loadDetailWithRetry(OfflineTask task) async {
    final prefetched = _prefetched.remove(task.key);
    if (prefetched != null) return prefetched;
    Object? lastError;
    for (var round = 0; round < 2; round++) {
      if (round > 0) {
        await Future<void>.delayed(Duration(milliseconds: 800 * round));
      }
      try {
        return await _api.chapter(task.pathWord, task.chapterUuid);
      } catch (e) {
        lastError = e;
      }
    }
    try {
      // 串行逐条线路再试一遍，并重拉一次域名池
      return await _api.chapterRetry(task.pathWord, task.chapterUuid);
    } catch (e) {
      lastError = e;
    }
    throw HttpException('章節圖片列表加載失敗：$lastError');
  }

  Future<List<int>> _fetchImage(String url) async {
    final dio = _dio;
    if (dio == null) throw StateError('離線下載未初始化');
    var lastError = '';
    for (var attempt = 0; attempt < 3; attempt++) {
      try {
        final resp = await dio.get<List<int>>(url);
        final data = resp.data;
        if (data == null || data.isEmpty) {
          lastError = '空資料';
        } else {
          final type = (resp.headers.value('content-type') ?? '').toLowerCase();
          // 线路被拦时返回的是 HTML，别把网页存成 jpg
          if (type.isNotEmpty && !type.contains('image')) {
            lastError = '返回了非圖片內容（$type）';
          } else {
            return data;
          }
        }
      } catch (e) {
        lastError = '$e';
      }
      await Future<void>.delayed(Duration(milliseconds: 400 * (attempt + 1)));
    }
    throw HttpException(lastError.isEmpty ? '下載失敗' : lastError);
  }

  String _fileName(int index) => index.toString().padLeft(3, '0');

  Directory _chapterDir(String pathWord, String chapterUuid) {
    final root = _root;
    if (root == null) throw StateError('離線緩存目錄未初始化');
    return Directory('${root.path}/comics/$pathWord/$chapterUuid');
  }

  /// 离线模式下「下一话」：只在这一本已缓存的章节里按顺序找，不碰网络。
  OfflineChapter? nextCachedChapter(String pathWord, int afterIndex) {
    final chapters = _comics[pathWord]?.chapters.values.toList();
    if (chapters == null || chapters.isEmpty) return null;
    chapters.sort((a, b) => a.index.compareTo(b.index));
    for (final c in chapters) {
      if (c.index > afterIndex) return c;
    }
    return null;
  }

  // ── 删除 ────────────────────────────────────────────────────────

  Future<void> deleteChapter(String pathWord, String chapterUuid) async {
    await init();
    final comic = _comics[pathWord];
    comic?.chapters.remove(chapterUuid);
    try {
      final dir = _chapterDir(pathWord, chapterUuid);
      if (await dir.exists()) await dir.delete(recursive: true);
    } catch (_) {}
    if (comic != null && comic.chapters.isEmpty) {
      _comics.remove(pathWord);
      try {
        final dir = Directory('${_root!.path}/comics/$pathWord');
        if (await dir.exists()) await dir.delete(recursive: true);
      } catch (_) {}
    }
    await _persistManifest();
    notifyListeners();
  }

  Future<void> deleteComic(String pathWord) async {
    await init();
    _comics.remove(pathWord);
    try {
      final dir = Directory('${_root!.path}/comics/$pathWord');
      if (await dir.exists()) await dir.delete(recursive: true);
    } catch (_) {}
    await _persistManifest();
    notifyListeners();
  }

  Future<void> clearAll() async {
    await init();
    _comics.clear();
    _batches.clear();
    _queue.clear();
    _queued.clear();
    try {
      final dir = Directory('${_root!.path}/comics');
      if (await dir.exists()) await dir.delete(recursive: true);
    } catch (_) {}
    await _persistManifest();
    notifyListeners();
  }

  /// 队列里还没开始的任务撤销
  void cancelPending(String pathWord) {
    _queue.removeWhere((t) {
      if (t.pathWord != pathWord) return true;
      _queued.remove(t.key);
      return false;
    });
    _batches.remove(pathWord);
    notifyListeners();
  }
}

/// 容量格式化：B / KB / MB / GB
String copyFormatBytes(int bytes) {
  if (bytes <= 0) return '0 B';
  const units = ['B', 'KB', 'MB', 'GB'];
  var value = bytes.toDouble();
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  return '${value.toStringAsFixed(value >= 100 || unit == 0 ? 0 : 1)} ${units[unit]}';
}
