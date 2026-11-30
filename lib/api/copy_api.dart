import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';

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

  static final CopyApi instance = CopyApi._();

  /// 默认线路（与 kira 的 `defaultCopyApiHost` 一致）
  static const defaultHost = 'api.copy202601.com';

  /// 默认 App 版本，用于请求头（与 kira 的 `defaultCopyAppVersion` 一致）
  static const defaultVersion = '3.0.9';

  /// 已知可用线路，按经验排优先级；`system/network2` 返回后会被覆盖。
  static const fallbackHosts = <String>[
    'api.copy202601.com',
    'api.manga2026.xyz',
    'mapi.mangacopy.com',
    'api.copy4000.com',
    'api.copy2000.online',
    'api.copy3000.com',
    'api.2026copy.com',
  ];

  final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 12),
      receiveTimeout: const Duration(seconds: 20),
      validateStatus: (_) => true,
      responseType: ResponseType.json,
    ),
  );

  String _host = defaultHost;
  String _version = defaultVersion;
  List<String> _pool = [...fallbackHosts];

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

  /// 依次尝试线路，直到拿到 `code == 200` 的 `results`。
  Future<Map<String, dynamic>> _get(
    String path, {
    Map<String, dynamic>? params,
  }) async {
    final hosts = <String>[_host, ..._pool.where((h) => h != _host)];
    Object? lastError;
    for (final host in hosts) {
      try {
        final resp = await _dio.get(
          'https://$host$path',
          queryParameters: params,
          options: Options(headers: _headers),
        );
        final data = _decode(resp.data);
        if (data is Map) {
          final code = data['code'];
          if (code == 200) {
            final results = data['results'];
            // 某些线路会返回 code=200 但 results 为 null（空壳响应），
            // 这种要当成失败继续换线路，否则页面会拿到一片空白。
            if (results is Map) {
              if (host != _host) _host = host;
              return Map<String, dynamic>.from(results);
            }
            if (results is List) return {'list': results};
            lastError = CopyApiException('线路返回空结果，已切换线路');
            continue;
          }
          lastError = CopyApiException(
            data['message']?.toString() ?? '请求失败',
            code: code is int ? code : int.tryParse('$code'),
          );
        } else {
          lastError = CopyApiException('无法解析返回内容（HTTP ${resp.statusCode}）');
        }
      } catch (e) {
        lastError = e;
      }
    }
    throw lastError is CopyApiException
        ? lastError
        : CopyApiException('所有线路均不可用：$lastError');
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

  /// 拉取官方线路列表（`/api/v3/system/network2`），失败时静默保留原池。
  Future<void> refreshDomains() async {
    try {
      final results = await _get(
        '/api/v3/system/network2',
        params: {'platform': 3},
      );
      final api = results['api'];
      final hosts = <String>[];
      if (api is List) {
        for (final route in api) {
          if (route is List) {
            for (final h in route) {
              final s = h?.toString().trim() ?? '';
              if (s.isNotEmpty) hosts.add(s);
            }
          }
        }
      }
      if (hosts.isNotEmpty) {
        _pool = hosts;
        if (!_pool.contains(_host)) _host = hosts.first;
      }
    } catch (_) {
      // 静默：线路刷新失败不影响主流程
    }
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

  // ── 业务接口（与 kira 的 MangaApi 一一对应） ─────────────────────

  /// 首页
  Future<CopyHome> home() async {
    final data = await _get(
      '/api/v3/h5/homeIndex2',
      params: {'platform': 3},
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
    );
    return _directList(data);
  }

  /// 漫画详情
  Future<Comic> comicDetail(String pathWord) async {
    final data = await _get(
      '/api/v3/comic2/$pathWord',
      params: {'platform': 3},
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
    final data = await _get(
      '/api/v3/comic/$pathWord/group/$group/chapters',
      params: {'limit': limit, 'offset': offset},
    );
    final list = data['list'];
    final chapters = list is List
        ? list
              .whereType<Map>()
              .map((e) => Chapter.fromJson(Map<String, dynamic>.from(e)))
              .toList()
        : <Chapter>[];
    return (list: chapters, total: _total(data, chapters.length));
  }

  /// 章节正文
  Future<ChapterDetail> chapter(String pathWord, String chapterUuid) async {
    final data = await _get(
      '/api/v3/comic/$pathWord/chapter/$chapterUuid',
      params: {'platform': 3},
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
