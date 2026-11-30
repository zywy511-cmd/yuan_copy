import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'copy_models.dart';

class CopyApiException implements Exception {
  CopyApiException(this.message, {this.code});

  final String message;
  final int? code;

  @override
  String toString() => message;
}

/// 拷贝漫画接口客户端，业务逻辑与 kira 仓库保持一致：
///
/// * 请求头固定 `User-Agent: COPY/{version}` + `source: copyApp` + `platform: 3`
/// * 统一信封 `{code, message, results}`，`code != 200` 视为失败
/// * 多线路域名池：当前线路失败自动轮换，启动后可用 `system/network2` 刷新线路
///
/// 只依赖 dio，不引入仓库里的 AppDio / DataCache 等基础设施。
class CopyApi {
  CopyApi._();

  /// 测试用的可替换入口：单元测试里可以把 [instance] 换成一个返回固定数据的假实现。
  static CopyApi instance = CopyApi._();

  /// 供单元测试构造假实现（子类可覆盖各业务方法）。
  CopyApi.forTest();

  /// 默认线路：官方 App 自己内置的那条。
  static const defaultHost = 'api.manga2026.xyz';

  /// 默认 App 版本，用于请求头。
  static const defaultVersion = '3.1.1';

  /// 内置线路池：前半段是从 APK 的 libapp.so 里挖出来的官方域名，
  /// 后半段是实测能返回真实数据的节点。
  ///
  /// 拷贝漫画这套服务分裂成好几个频道：`api.copy202601.com` 那组给的是
  /// 另一套（正版）书库，对本频道的漫画会返回 `code=200` 但空数据；
  /// 真正有书的其实是 `api.manga2026.xyz` 和它下发的 `mapi.*` 集群。
  /// 所以池子里两类都留着，靠内容判定去挑真正有数据的那个。
  static const embeddedHosts = <String>[
    'api.manga2026.xyz',
    'mapi.hotmangasg.com',
    'mapi.hotmangasd.com',
    'mapi.hotmangasf.com',
    'mapi.elfgjfghkk.club',
    'mapi.fgjfghkk.club',
    'api.copy202602.com',
    'api.copy202601.com',
    'api.copy4000.com',
    'api.copy2000.online',
    'mapi.mangacopy.com',
  ];

  final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 6),
      receiveTimeout: const Duration(seconds: 15),
      validateStatus: (_) => true,
      responseType: ResponseType.json,
    ),
  );

  /// 最近一次全线路失败时的诊断信息，页面可直接展示给用户排查。
  String lastErrorLog = '';

  String _host = defaultHost;
  String _version = defaultVersion;
  List<String> _pool = [...embeddedHosts];

  /// 成功响应的短时缓存：详情页重建、返回列表再点回来都不必重跑竞速。
  final Map<String, ({Map<String, dynamic> data, DateTime at})> _cache = {};
  static const _cacheTtl = Duration(seconds: 90);

  String get host => _host;
  String get version => _version;
  List<String> get pool => List.unmodifiable(_pool);

  Map<String, String> get _headers => {
    'User-Agent': 'COPY/$_version',
    'Accept': 'application/json',
    'source': 'copyApp',
    'platform': '3',
    'version': _version,
    'webp': '1',
  };

  // ── 底层请求 ──────────────────────────────────────────────────────

  /// 线路竞速：所有线路并发请求，谁先拿到 **符合要求** 的 `results` 谁赢。
  ///
  /// 早先是串行重试，一条线路连不上就要等满超时（7 条线路串起来能白屏一分多钟），
  /// 真机上表现就是「详情页一直转圈」。改成并发后最坏情况等于单条线路的超时时间。
  ///
  /// 但并发也带来新问题：有的线路数据是残缺的（接口返回 `code=200` 却给空列表），
  /// 谁快谁赢就会拿到残缺数据。所以这里加了 [prefer] 判定——只有内容合格才算成功；
  /// 全都不合格时才退回第一条成功的响应，避免真的空数据时页面永远转圈。
  Future<Map<String, dynamic>> _get(
    String path, {
    Map<String, dynamic>? params,
    bool Function(Map<String, dynamic> results)? prefer,
    Map<String, String>? headers,
  }) async {
    final cacheKey = '$path|${params == null ? '' : jsonEncode(params)}';
    final cached = _cache[cacheKey];
    if (cached != null &&
        DateTime.now().difference(cached.at) < _cacheTtl) {
      return cached.data;
    }

    // 同一批线路最多试两轮：第一轮挑数据最全的，第二轮把所有线路再问一遍，
    // 用来抵消偶发的 Cloudflare 拦截页（同一节点第二次往往就放行）。
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        final data = await _race(
          path,
          params: params,
          prefer: prefer,
          headers: headers,
        );
        // 空列表不进缓存，否则第二次重试会直接拿到同一份空数据
        final lists = data.values.whereType<List>();
        if (!(lists.isNotEmpty && lists.every((l) => l.isEmpty))) {
          _cache[cacheKey] = (data: data, at: DateTime.now());
        }
        return data;
      } catch (e) {
        if (attempt == 1) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
    }
    throw CopyApiException('请求失败');
  }

  Future<Map<String, dynamic>> _race(
    String path, {
    Map<String, dynamic>? params,
    bool Function(Map<String, dynamic> results)? prefer,
    Map<String, String>? headers,
  }) async {
    final hosts = <String>[_host, ..._pool.where((h) => h != _host)];
    final completer = Completer<Map<String, dynamic>>();
    final log = <String>[];
    Map<String, dynamic>? fallback;
    String? fallbackHost;
    var finished = 0;

    void finish(String host, Map<String, dynamic> results) {
      if (!completer.isCompleted) {
        if (host != _host) {
          _host = host;
          _savePool();
        }
        completer.complete(results);
      }
    }

    void launch(String host) {
      _request(host, path, params, headers).then((results) {
        finished++;
        final ok = prefer == null || prefer(results);
        if (ok) {
          finish(host, results);
        } else {
          fallback ??= results;
          fallbackHost ??= host;
          if (finished == hosts.length && !completer.isCompleted) {
            finish(fallbackHost!, fallback!);
          }
        }
      }).catchError((Object e) {
        finished++;
        log.add('$host: ${e is CopyApiException ? e.message : e}');
        if (finished == hosts.length && !completer.isCompleted) {
          lastErrorLog = log.join(' | ');
          if (fallback != null) {
            finish(fallbackHost!, fallback!);
          } else {
            completer.completeError(
              CopyApiException('所有线路均不可用：${log.take(3).join('；')}'),
            );
          }
        }
      });
    }

    // 当前线路先跑，给它 1.2 秒的领先时间；慢了再把其余线路一起放出去并发，
    // 既省流量又不会因为一条死线路把首屏拖到十几秒。
    launch(hosts.first);
    final starter = Timer(const Duration(milliseconds: 1200), () {
      if (completer.isCompleted) return;
      for (final host in hosts.skip(1)) {
        if (finished + 1 >= hosts.length && completer.isCompleted) break;
        launch(host);
      }
    });
    return completer.future.whenComplete(starter.cancel);
  }

  /// 单条线路的一次请求，返回非空的 `results`。
  Future<Map<String, dynamic>> _request(
    String host,
    String path,
    Map<String, dynamic>? params,
    Map<String, String>? extraHeaders,
  ) async {
    final resp = await _dio.get(
      'https://$host$path',
      queryParameters: params,
      options: Options(headers: {..._headers, ...?extraHeaders}),
    );
    final data = _decode(resp.data);
    if (data is! Map) {
      throw CopyApiException('无法解析返回内容（HTTP ${resp.statusCode}）');
    }
    final code = data['code'];
    if (code != 200) {
      throw CopyApiException(
        data['message']?.toString() ?? '请求失败',
        code: code is int ? code : int.tryParse('$code'),
      );
    }
    final results = data['results'];
    if (results is Map) return Map<String, dynamic>.from(results);
    if (results is List) return {'list': results};
    // 某些线路会返回 code=200 但 results 为 null（空壳响应），当失败处理继续换线路。
    throw CopyApiException('线路返回空结果');
  }

  dynamic _decode(dynamic data) {
    if (data is String && data.isNotEmpty) {
      final text = data.trim();
      if (text.startsWith('<')) {
        return null; // 命中“服务器升级中”的 HTML 兜底页
      }
      try {
        return jsonDecode(text);
      } catch (_) {
        return null;
      }
    }
    return data;
  }

  // ── 线路管理 ──────────────────────────────────────────────────────

  /// 从多个候选域名各自拉一次 `system/network2`，把它下发的 `api` 路由合并进池。
  ///
  /// 这里**不做替换**：不同频道下发的是不同集群（copy 那组给的是另一套书库），
  /// 直接用某一家下发的列表会把可用线路换掉，所以只做追加，让内容判定去挑。
  Future<void> refreshDomains() async {
    final discovered = <String>[];
    await Future.wait(
      embeddedHosts.take(4).map((seed) async {
        try {
          final resp = await _dio.get(
            'https://$seed/api/v3/system/network2',
            queryParameters: {'platform': 3},
            options: Options(headers: _headers),
          );
          final data = _decode(resp.data);
          if (data is! Map) return;
          final results = data['results'];
          if (results is! Map) return;
          final api = results['api'];
          if (api is! List) return;
          for (final route in api) {
            if (route is! List) continue;
            for (final h in route) {
              final host = h?.toString().trim() ?? '';
              if (host.isNotEmpty) discovered.add(host);
            }
          }
        } catch (_) {
          // 单个种子失败不影响整体
        }
      }),
    );

    if (discovered.isNotEmpty) {
      _pool = _dedupe([..._pool, ...discovered]);
      await _savePool();
    }
  }

  List<String> _dedupe(List<String> hosts) {
    final seen = <String>{};
    return [
      for (final h in hosts)
        if (h.isNotEmpty && seen.add(h)) h,
    ];
  }

  // ── 线路持久化 ────────────────────────────────────────────────────

  static const _prefsKeyPool = 'copy_host_pool_v2';
  static const _prefsKeyHost = 'copy_last_host_v2';

  /// 启动时恢复上次跑通的线路池与上次命中的线路。
  Future<void> restore() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getStringList(_prefsKeyPool);
      if (saved != null && saved.isNotEmpty) {
        _pool = _dedupe([...embeddedHosts, ...saved]);
      }
      final host = prefs.getString(_prefsKeyHost);
      if (host != null && _pool.contains(host)) _host = host;
    } catch (_) {
      // 读不到就继续用内置池
    }
  }

  Future<void> _savePool() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_prefsKeyPool, _pool);
      await prefs.setString(_prefsKeyHost, _host);
    } catch (_) {
      // 静默
    }
  }

  /// 手动指定线路（「我的」页可切换，便于在特定网络下钉住能用的节点）。
  void pinHost(String host) {
    if (!_pool.contains(host)) return;
    _host = host;
    _cache.clear();
    _savePool();
  }

  /// 拉取最新 App 版本号，用于请求头（`/api/v3/system/appVersion/last`）。
  Future<void> refreshAppVersion() async {
    try {
      final results = await _get(
        '/api/v3/system/appVersion/last',
        params: {'platform': 3},
      );
      final android = results['android'];
      final v = android is Map
          ? android['version']?.toString()
          : results['version']?.toString();
      if (v != null && v.trim().isNotEmpty) _version = v.trim();
    } catch (_) {
      // 静默
    }
  }

  // ── 体检 ────────────────────────────────────────────────────────

  /// 逐条线路探测首页 / 推荐 / 详情三个端点，返回可直接展示的文本行，
  /// 用来在真机上定位「到底哪条线路、哪个接口有问题」。
  Future<List<String>> diagnose({String pathWord = ''}) async {
    final lines = <String>[];
    final probes = <String, String>{
      '首頁': '/api/v3/h5/homeIndex2?platform=3',
      '推薦': '/api/v3/recs?pos=3200102&limit=3&offset=0&platform=3',
      if (pathWord.isNotEmpty)
        '詳情': '/api/v3/comic2/$pathWord?platform=3',
      if (pathWord.isNotEmpty)
        '章節':
            '/api/v3/comic/$pathWord/group/default/chapters?limit=20&offset=0',
    };
    for (final host in _pool) {
      for (final entry in probes.entries) {
        final sw = Stopwatch()..start();
        String verdict;
        try {
          final resp = await _dio
              .get(
                'https://$host${entry.value}',
                options: Options(headers: _headers),
              )
              .timeout(const Duration(seconds: 8));
          sw.stop();
          final data = _decode(resp.data);
          if (data is! Map) {
            verdict = 'HTTP ${resp.statusCode} 非 JSON';
          } else {
            final results = data['results'];
            final size = results is Map
                ? results.values
                    .whereType<List>()
                    .fold<int>(0, (a, v) => a + v.length)
                : 0;
            verdict = results == null
                ? '空殼（code ${data['code']}）'
                : 'OK 陣列$size';
          }
        } catch (e) {
          sw.stop();
          verdict = '失敗 ${e.runtimeType}';
        }
        lines.add('$host · ${entry.key} · ${sw.elapsedMilliseconds}ms · $verdict');
      }
    }
    return lines;
  }

  // ── 业务接口（与 kira 的 MangaApi 一一对应） ─────────────────────

  /// 首页
  Future<CopyHome> home() async {
    final data = await _get(
      '/api/v3/h5/homeIndex2',
      params: {'platform': 3},
      prefer: _preferAnyNonEmptyKey(['banners', 'recComics', 'rankDay', 'topics']),
    );
    return CopyHome.fromJson(data);
  }

  /// 推荐（发现页）
  Future<({List<Comic> list, int total})> recommendations({
    int pos = 3200102,
    int limit = 21,
    int offset = 0,
  }) async {
    final data = await _get(
      '/api/v3/recs',
      params: {'pos': pos, 'limit': limit, 'offset': offset, 'platform': 3},
      prefer: _preferNonEmptyList,
    );
    return _nestedList(data);
  }

  /// 全新上架
  Future<({List<Comic> list, int total})> newest({
    int limit = 21,
    int offset = 0,
  }) async {
    final data = await _get(
      '/api/v3/update/newest',
      params: {'date': '', 'limit': limit, 'offset': offset, 'platform': 3},
      prefer: _preferNonEmptyList,
    );
    return _nestedList(data);
  }

  /// 排行榜
  Future<({List<Comic> list, int total})> ranks({
    String dateType = 'day',
    String audienceType = 'male',
    int limit = 21,
    int offset = 0,
  }) async {
    final data = await _get(
      '/api/v3/ranks',
      params: {
        'type': 1,
        'date_type': dateType,
        'audience_type': audienceType,
        'limit': limit,
        'offset': offset,
        'platform': 3,
      },
      prefer: _preferNonEmptyList,
    );
    return _nestedList(data);
  }

  /// 漫画列表（分类 / 已完结）
  Future<({List<Comic> list, int total})> comics({
    String ordering = '-popular',
    int limit = 21,
    int offset = 0,
    String? theme,
  }) async {
    final data = await _get(
      '/api/v3/comics',
      params: {
        'free_type': 1,
        'limit': limit,
        'offset': offset,
        'ordering': ordering,
        'platform': 3,
        'theme': ?theme,
      },
      prefer: _preferNonEmptyList,
    );
    return _directList(data);
  }

  /// 漫画详情
  Future<Comic> comicDetail(String pathWord) async {
    final data = await _get(
      '/api/v3/comic2/$pathWord',
      params: {'platform': 3},
      // 有线路会返回 code=200 但 comic 为空，必须判内容
      prefer: (r) {
        final comic = r['comic'];
        return comic is Map &&
            (comic['name']?.toString().isNotEmpty ?? false);
      },
    );
    return Comic.fromDetailJson(data);
  }

  /// 章节列表
  Future<({List<Chapter> list, int total})> chapters(
    String pathWord, {
    String group = 'default',
    int limit = 100,
    int offset = 0,
  }) async {
    Map<String, dynamic>? data;
    // 空章节列表在真机上出现过：说明这条线路只有索引没有内容，多试两轮再罢休
    for (var i = 0; i < 3; i++) {
      data = await _get(
        '/api/v3/comic/$pathWord/group/$group/chapters',
        params: {'limit': limit, 'offset': offset},
        prefer: (r) => r['list'] is List && (r['list'] as List).isNotEmpty,
      );
      if ((data['list'] as List?)?.isNotEmpty ?? false) break;
      await Future<void>.delayed(const Duration(milliseconds: 300));
    }
    final resolved = data ?? const <String, dynamic>{};
    final list = resolved['list'];
    final chapters = list is List
        ? list
              .whereType<Map>()
              .map((e) => Chapter.fromJson(Map<String, dynamic>.from(e)))
              .toList()
        : <Chapter>[];
    return (list: chapters, total: _total(resolved, chapters.length));
  }

  /// 章节正文
  Future<ChapterDetail> chapter(String pathWord, String chapterUuid) async {
    final data = await _get(
      '/api/v3/comic/$pathWord/chapter/$chapterUuid',
      params: {'platform': 3},
      prefer: (r) {
        final chapter = r['chapter'];
        final contents = chapter is Map ? chapter['contents'] : null;
        return contents is List && contents.isNotEmpty;
      },
    );
    return ChapterDetail.fromJson(data);
  }

  /// 搜索
  Future<({List<Comic> list, int total})> search(
    String query, {
    int limit = 20,
    int offset = 0,
  }) async {
    final data = await _get(
      '/api/v3/search/comic',
      params: {
        'platform': 3,
        'q': query,
        'limit': limit,
        'offset': offset,
        'free_type': 1,
      },
      prefer: _preferNonEmptyList,
    );
    return _directList(data);
  }

  /// 标签（分类）
  Future<List<ComicTheme>> tags() async {
    final data = await _get(
      '/api/v3/theme/comic/count',
      params: {'free_type': 1, 'limit': 500, 'offset': 0},
    );
    final list = data['list'];
    if (list is! List) return const [];
    return list
        .whereType<Map>()
        .map((e) => ComicTheme.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  /// 评论接口用的浏览器风味请求头，官方 App 走同一套。
  static const _commentHeaders = <String, String>{
    'accept': 'application/json, text/plain, */*',
    'origin': 'https://copy3000.com',
    'referer': 'https://copy3000.com/',
    'sec-fetch-site': 'same-site',
  };

  /// 章节评论（吐槽）
  Future<({List<CopyComment> list, int total})> chapterComments(
    String chapterUuid, {
    int limit = 20,
    int offset = 0,
  }) async {
    final data = await _get(
      '/api/v3/roasts',
      params: {
        'chapter_id': chapterUuid,
        'limit': limit,
        'offset': offset,
        '_update': true,
      },
      headers: _commentHeaders,
    );
    return _commentList(data);
  }

  /// 漫画评论
  Future<({List<CopyComment> list, int total})> comicComments(
    String comicUuid, {
    int limit = 20,
    int offset = 0,
  }) async {
    final data = await _get(
      '/api/v3/comments',
      params: {
        'comic_id': comicUuid,
        'reply_id': '',
        'limit': limit,
        'offset': offset,
        'platform': 3,
      },
      headers: _commentHeaders,
    );
    return _commentList(data);
  }

  ({List<CopyComment> list, int total}) _commentList(Map<String, dynamic> data) {
    final raw = data['list'];
    final list = raw is List
        ? raw
              .whereType<Map>()
              .map((e) => CopyComment.fromJson(Map<String, dynamic>.from(e)))
              .toList()
        : <CopyComment>[];
    return (list: list, total: _total(data, list.length));
  }

  // ── 内容合格判定 ──────────────────────────────────────────────────

  static bool _preferNonEmptyList(Map<String, dynamic> r) {
    final list = r['list'];
    if (list is List) return list.isNotEmpty;
    // homeIndex2 之类的结构里没有顶层 list，退化为「任意数组非空」
    return r.values.any((v) => v is List && v.isNotEmpty);
  }

  static bool Function(Map<String, dynamic>) _preferAnyNonEmptyKey(
    List<String> keys,
  ) => (r) => keys.any((k) {
    final v = r[k];
    return v is List && v.isNotEmpty;
  });

  // ── 列表解析 ──────────────────────────────────────────────────────

  ({List<Comic> list, int total}) _nestedList(Map<String, dynamic> data) {
    final raw = data['list'];
    final list = raw is List
        ? raw
              .whereType<Map>()
              .where((e) => e['comic'] is Map)
              .map(
                (e) => Comic.fromJson(
                  Map<String, dynamic>.from(e['comic'] as Map),
                ),
              )
              .toList()
        : <Comic>[];
    return (list: list, total: _total(data, list.length));
  }

  ({List<Comic> list, int total}) _directList(Map<String, dynamic> data) {
    final raw = data['list'];
    final list = raw is List
        ? raw
              .whereType<Map>()
              .map((e) => Comic.fromJson(Map<String, dynamic>.from(e)))
              .toList()
        : <Comic>[];
    return (list: list, total: _total(data, list.length));
  }

  int _total(Map<String, dynamic> data, int fallback) {
    final total = data['total'];
    if (total is int) return total;
    return int.tryParse(total?.toString() ?? '') ?? fallback;
  }
}
