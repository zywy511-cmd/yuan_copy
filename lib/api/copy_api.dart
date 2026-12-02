import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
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

/// 服务端限流（DRF 429）。带上还要等多少秒，界面据此做倒计时。
class CopyApiThrottled extends CopyApiException {
  CopyApiThrottled(this.seconds)
    : super('請求過於頻繁，請 $seconds 秒後再試', code: 429);

  final int seconds;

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

  /// 默认线路：固定用这一条，不再自动挑线。
  static const defaultHost = 'mapi.fgjfghkkcenter.club';

  /// 默认 App 版本，用于请求头。
  static const defaultVersion = '3.0.9';

  /// 登录签名密钥（与官方 App 一致，HMAC-SHA256(时间戳)）。
  static const _authSecretBase64 = 'M2FmMDg1OTAzMTEwMzJlZmUwNjYwNTUwYTA1NjNhNTM=';

  /// 官方 App 固定 umstring。
  static const _umstring = 'b4c89ca4104ea9a97750314d791520ac';

  /// 设备指纹池（对齐官方 App 上报的机型串）。
  static const _devicePool = <(String, String)>[
    ('3371150V-9327', 'EB0O.675141.548'),
    ('4482161V-8412', 'SM-S9180.827361.012'),
    ('5593272V-7523', '23127PN0CC.918234.331'),
    ('6604383V-6634', 'V2309A.547182.194'),
    ('7712265V-3218', 'SM-S9110.332418.905'),
    ('8823374V-2564', '2201123C.681220.114'),
    ('9934483V-7412', 'LIO-AL00.419362.207'),
    ('1045592V-1856', 'PHK110.755014.426'),
  ];

  /// 内置线路池：前半段是从 APK 的 libapp.so 里挖出来的官方域名，
  /// 后半段是实测能返回真实数据的节点。
  ///
  /// 拷贝漫画这套服务分裂成好几个频道：`api.copy202601.com` 那组给的是
  /// 另一套（正版）书库，对本频道的漫画会返回 `code=200` 但空数据；
  /// 真正有书的其实是 `api.manga2026.xyz` 和它下发的 `mapi.*` 集群。
  /// 所以池子里两类都留着，靠内容判定去挑真正有数据的那个。
  static const embeddedHosts = <String>[
    'mapi.fgjfghkkcenter.club',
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

  /// 服务端限流的冷却到期时间：到期前所有请求都本地快速失败，不再打网络。
  DateTime? _throttledUntil;

  /// 距离限流解除还剩多久（<= 0 表示没在限流）
  Duration get throttleRemaining {
    final until = _throttledUntil;
    if (until == null) return Duration.zero;
    final left = until.difference(DateTime.now());
    if (left.isNegative) {
      _throttledUntil = null;
      return Duration.zero;
    }
    return left;
  }

  void _markThrottled(int seconds) {
    final until = DateTime.now().add(Duration(seconds: seconds + 1));
    final current = _throttledUntil;
    if (current == null || until.isAfter(current)) _throttledUntil = until;
  }

  /// 本次会话里出过错（握手失败 / 超时）的线路，手动重试时优先绕开。
  final Set<String> _badHosts = <String>{};

  /// 清掉某个接口的响应缓存（手动重试时用，避免命中旧数据）。
  void dropCache(String path) {
    final prefix = '$path|';
    _cache.removeWhere((k, _) => k.startsWith(prefix));
  }

  /// 可靠重试一章：先清缓存，再串行逐条线路试，绕开本次会话里失败的线路；
  /// 一轮都不行就重新拉一次域名池再试。
  ///
  /// 和普通请求（并发竞速 + 2 轮）不同：这里一次只打一条，避免同时握手被一起掐断，
  /// 也不会去撞刚刚失败过的域名。
  Future<ChapterDetail> chapterRetry(
    String pathWord,
    String chapterUuid,
  ) async {
    final path = '/api/v3/comic/$pathWord/chapter/$chapterUuid';
    final params = <String, dynamic>{'platform': 3};
    dropCache(path);

    var lastError = '';
    for (var round = 0; round < 2; round++) {
      if (round > 0) {
        await refreshDomains();
        await Future<void>.delayed(const Duration(milliseconds: 800));
      }
      final order = <String>[];
      for (final h in [_host, ..._pool]) {
        if (!order.contains(h)) order.add(h);
      }
      final good = order.where((h) => !_badHosts.contains(h)).toList();
      final bad = order.where(_badHosts.contains).toList();
      for (final host in [...good, ...bad]) {
        try {
          final results = await _request(host, path, params, null);
          final chapter = results['chapter'];
          final contents = chapter is Map ? chapter['contents'] : null;
          if (contents is! List || contents.isEmpty) {
            lastError = '$host: 內容為空';
            continue;
          }
          if (host != _host) {
            _host = host;
            _savePool();
          }
          _badHosts.remove(host);
          _cache['$path|${jsonEncode(params)}'] = (
            data: results,
            at: DateTime.now(),
          );
          return ChapterDetail.fromJson(results);
        } catch (e) {
          _badHosts.add(host);
          lastError = '$host: $e';
        }
      }
    }
    lastErrorLog = '$path 換線重試失敗：$lastError';
    throw CopyApiException('所有線路仍不可用（已換線重試）');
  }

  /// 最近一次全线路失败时的诊断信息，页面可直接展示给用户排查。
  String lastErrorLog = '';

  String _host = defaultHost;
  String _version = defaultVersion;

  /// 登录令牌，登录成功后持久化。
  String? token;
  Map<String, dynamic>? _user;

  bool get loggedIn => token != null && token!.isNotEmpty;
  Map<String, dynamic>? get user => _user;
  String get userName =>
      _user?['nickname']?.toString() ??
      _user?['name']?.toString() ??
      _user?['username']?.toString() ??
      '';

  /// 头像地址：官方资料里是 `avatar`，个别渠道会包一层 `profile`。
  /// 有些返回的是相对路径，这里统一补成当前线路的绝对地址。
  String get avatar {
    final u = _user;
    if (u == null) return '';
    var direct = u['avatar']?.toString() ?? '';
    if (direct.isEmpty) {
      final profile = u['profile'];
      if (profile is Map) direct = profile['avatar']?.toString() ?? '';
    }
    if (direct.isEmpty) return '';
    if (direct.startsWith('http')) return direct;
    return 'https://$_host$direct';
  }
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
    if (loggedIn) 'authorization': 'Token $token',
    if (loggedIn) 'Authorization': 'Token $token',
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

    // 限流冷却中：本地直接失败，不再打网络（缓存命中放前面，不受影响）
    final cooling = throttleRemaining;
    if (cooling > Duration.zero) {
      throw CopyApiThrottled(cooling.inSeconds + 1);
    }

    // 线路并发竞速：当前线路先跑并给 1.2 秒领先，慢了就放其余线路一起并发；
    // 只有「内容合格」的响应才算赢，命中的线路会被记住并写回线路池。
    // 整批线路最多再来一轮，用来抵消偶发的 Cloudflare 拦截页。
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
        lastErrorLog = '$path 全部線路失敗：$e';
        // 限流重试没有意义，等冷却结束；其它错误仍按原来再试一轮
        if (e is CopyApiThrottled || attempt == 1) rethrow;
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
    var aborted = false;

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
        if (prefer == null || prefer(results)) {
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
        // 限流是账号/IP 级别的，换线路也没用：立刻停手，省下剩下的请求
        if (e is CopyApiThrottled && !completer.isCompleted) {
          aborted = true;
          completer.completeError(e);
          return;
        }
        if (finished == hosts.length && !completer.isCompleted) {
          lastErrorLog = log.join(' | ');
          if (fallback != null) {
            finish(fallbackHost!, fallback!);
          } else {
            completer.completeError(
              CopyApiException('所有線路均不可用：${log.take(3).join('；')}'),
            );
          }
        }
      });
    }

    // 当前线路先跑，给 1.2 秒领先时间；慢了再把其余线路一起并发。
    launch(hosts.first);
    final starter = Timer(const Duration(milliseconds: 1200), () {
      if (completer.isCompleted) return;
      for (final host in hosts.skip(1)) {
        if (completer.isCompleted || aborted) break;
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
    final messageText =
        (data['message'] ?? data['detail'] ?? '').toString();
    if ('$code' == '429' || messageText.toLowerCase().contains('throttled')) {
      final match = RegExp(r'(\d+)\s*second').firstMatch(messageText);
      final seconds = match == null ? 10 : int.parse(match.group(1)!);
      _markThrottled(seconds);
      throw CopyApiThrottled(seconds);
    }
    // 有的线路把 code 当字符串返回（"200"），按字符串比较才不会误判成失败
    if ('$code' != '200') {
      throw CopyApiException(
        messageText.isEmpty ? '请求失败' : messageText,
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
    await _restoreAuth();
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

  // ── 登录注册（拷贝漫画 App 接口，移植 kira 的拷贝入口） ──────────

  Future<({String deviceinfo, String device, String pseudoid})>
  _deviceFingerprint() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      var deviceinfo = prefs.getString('copy_deviceinfo');
      var device = prefs.getString('copy_device');
      if (deviceinfo == null || device == null) {
        final picked = _devicePool[Random().nextInt(_devicePool.length)];
        deviceinfo = picked.$1;
        device = picked.$2;
        await prefs.setString('copy_deviceinfo', deviceinfo);
        await prefs.setString('copy_device', device);
      }
      var pseudoid = prefs.getString('copy_pseudoid');
      if (pseudoid == null || pseudoid.isEmpty) {
        const chars =
            'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';
        final rnd = Random();
        pseudoid = List.generate(
          16,
          (_) => chars[rnd.nextInt(chars.length)],
        ).join();
        await prefs.setString('copy_pseudoid', pseudoid);
      }
      return (deviceinfo: deviceinfo, device: device, pseudoid: pseudoid);
    } catch (_) {
      final picked = _devicePool[Random().nextInt(_devicePool.length)];
      return (
        deviceinfo: picked.$1,
        device: picked.$2,
        pseudoid: 'abcdefghijklmnop',
      );
    }
  }

  Map<String, String> _authHeaders(String timestamp, String dt, String deviceinfo,
      String device, String pseudoid) {
    final key = base64Decode(_authSecretBase64);
    final sig = Hmac(sha256, key).convert(utf8.encode(timestamp)).toString();
    return {
      'User-Agent': 'COPY/$_version',
      'source': 'copyApp',
      'deviceinfo': deviceinfo,
      'device': device,
      'pseudoid': pseudoid,
      'dt': dt,
      'platform': '3',
      'version': _version,
      'referer': 'com.copymanga.app-$_version',
      'Accept': 'application/json',
      'region': '0',
      'authorization': 'Token',
      'umstring': _umstring,
      'x-auth-timestamp': timestamp,
      'x-auth-signature': sig,
      'Content-Type': 'application/x-www-form-urlencoded;charset=utf-8',
    };
  }

  Future<Map<String, dynamic>> login(String username, String password) async {
    // 与官方一致的节流，避免触发风控
    await Future<void>.delayed(
      Duration(milliseconds: 600 + Random().nextInt(600)),
    );
    final fp = await _deviceFingerprint();
    final now = DateTime.now();
    final ts = (now.millisecondsSinceEpoch ~/ 1000).toString();
    final dt =
        '${now.year}.${now.month.toString().padLeft(2, '0')}.'
        '${now.day.toString().padLeft(2, '0')}';
    final salt = Random().nextInt(9000) + 1000;
    final encoded = base64Encode(utf8.encode('$password-$salt'));

    final resp = await _dio.post(
      'https://$_host/api/v3/login',
      data: 'username=$username&password=$encoded&salt=$salt&'
          'authorization=Token+',
      options: Options(
        headers: _authHeaders(ts, dt, fp.deviceinfo, fp.device, fp.pseudoid),
        contentType: Headers.formUrlEncodedContentType,
      ),
    );
    final data = _decode(resp.data);
    if (data is Map && data['code'] == 200) {
      final results = data['results'];
      if (results is Map) {
        final map = Map<String, dynamic>.from(results);
        final serverToken = map['token']?.toString();
        if (serverToken != null && serverToken.isNotEmpty) {
          token = serverToken;
          _user = map;
          await _saveAuth();
        }
        return map;
      }
    }
    final message = data is Map
        ? (data['message'] ?? data['detail'])?.toString()
        : null;
    throw CopyApiException(message ?? '登錄失敗（HTTP ${resp.statusCode}）');
  }

  Future<void> register(String username, String password) async {
    await Future<void>.delayed(
      Duration(milliseconds: 600 + Random().nextInt(600)),
    );
    final fp = await _deviceFingerprint();
    final now = DateTime.now();
    final ts = (now.millisecondsSinceEpoch ~/ 1000).toString();
    final dt =
        '${now.year}.${now.month.toString().padLeft(2, '0')}.'
        '${now.day.toString().padLeft(2, '0')}';
    final salt = Random().nextInt(9000) + 1000;

    final resp = await _dio.post(
      'https://$_host/api/v3/register',
      // 注册接口要明文密码盐值分开传，与登录的 base64(pwd-salt) 不同
      data: 'username=$username&password=$password&salt=$salt&'
          'authorization=Token+',
      options: Options(
        headers: _authHeaders(ts, dt, fp.deviceinfo, fp.device, fp.pseudoid),
        contentType: Headers.formUrlEncodedContentType,
      ),
    );
    final data = _decode(resp.data);
    if (data is Map && data['code'] == 200) return;
    final message = data is Map
        ? (data['detail'] ?? data['message'])?.toString()
        : null;
    throw CopyApiException(message ?? '註冊失敗（HTTP ${resp.statusCode}）');
  }

  Future<void> logout() async {
    try {
      await _dio.post(
        'https://$_host/api/v3/logout',
        options: Options(
          headers: {..._headers, 'Content-Type': Headers.formUrlEncodedContentType},
        ),
      );
    } catch (_) {
      // 服务端退出失败不影响本地状态
    }
    token = null;
    _user = null;
    _cache.removeWhere((k, _) => k.contains('/member/'));
    await _saveAuth();
  }

  /// 刷新个人信息（登录后拉一次头像/昵称）
  Future<void> refreshProfile() async {
    if (!loggedIn) return;
    try {
      final data = await _get('/api/v3/member/info', params: {'platform': 3});
      // 官方 member/info 直接把 user_id / username / nickname / avatar 放在 results 里，
      // 不再嵌套 profile。两处都兼容一下，否则头像永远是空的。
      final merged = <String, dynamic>{...?_user, ...data};
      final profile = data['profile'];
      if (profile is Map) merged.addAll(Map<String, dynamic>.from(profile));
      _user = merged;
      await _saveAuth();
    } catch (_) {
      // 静默
    }
  }

  static const _prefsKeyToken = 'copytoken_v1';
  static const _prefsKeyUser = 'copy_user_v1';

  Future<void> _saveAuth() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (token == null) {
        await prefs.remove(_prefsKeyToken);
        await prefs.remove(_prefsKeyUser);
      } else {
        await prefs.setString(_prefsKeyToken, token!);
        if (_user != null) {
          await prefs.setString(_prefsKeyUser, jsonEncode(_user));
        }
      }
    } catch (_) {
      // 静默
    }
  }

  Future<void> _restoreAuth() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedToken = prefs.getString(_prefsKeyToken);
      if (savedToken != null && savedToken.isNotEmpty) {
        token = savedToken;
        final raw = prefs.getString(_prefsKeyUser);
        if (raw != null) {
          final decoded = jsonDecode(raw);
          if (decoded is Map) _user = Map<String, dynamic>.from(decoded);
        }
      }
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
  // ── 账号书架（收藏） ─────────────────────────────────────────────

  /// 收藏 / 取消收藏（必须登录，收藏归属账号，换账号就是另一份书架）。
  Future<void> toggleCollect(String comicUuid, {required bool collect}) async {
    if (!loggedIn) throw CopyApiException('請先登錄');
    final resp = await _dio.post(
      'https://$_host/api/v3/member/collect/comic',
      data: 'comic_id=$comicUuid&is_collect=${collect ? 1 : 0}',
      options: Options(
        headers: _headers,
        contentType: Headers.formUrlEncodedContentType,
      ),
    );
    final data = _decode(resp.data);
    final code = data is Map ? data['code'] : null;
    if (code == 200) {
      _cache.removeWhere((k, _) => k.contains('/member/collect/'));
      return;
    }
    final message = data is Map
        ? (data['detail'] ?? data['message'])?.toString()
        : null;
    throw CopyApiException(
      message ?? '收藏失敗（HTTP ${resp.statusCode}）',
      code: code is int ? code : int.tryParse('$code'),
    );
  }

  /// 账号书架列表（服务端收藏）。`ordering` 默认按收藏时间倒序。
  Future<({List<Comic> list, int total})> bookshelf({
    int limit = 20,
    int offset = 0,
    String ordering = '-datetime_modifier',
  }) async {
    if (!loggedIn) return (list: const <Comic>[], total: 0);
    final data = await _get(
      '/api/v3/member/collect/comics',
      params: {
        'free_type': 1,
        'limit': limit,
        'offset': offset,
        'ordering': ordering,
        '_update': true,
      },
    );
    final raw = data['list'];
    final comics = <Comic>[];
    if (raw is List) {
      for (final e in raw) {
        if (e is Map && e['comic'] is Map) {
          comics.add(Comic.fromJson(Map<String, dynamic>.from(e['comic'] as Map)));
        }
      }
    }
    final total = data['total'] is int
        ? data['total'] as int
        : int.tryParse('${data['total']}') ?? comics.length;
    return (list: comics, total: total);
  }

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

  /// 发表漫画评论（需登录，内容 3–200 字）。
  Future<void> postComicComment(
    String comicUuid,
    String content, {
    int? replyId,
  }) async {
    final trimmed = content.trim();
    final len = trimmed.runes.length;
    if (len < 3 || len > 200) throw CopyApiException('評論需 3–200 字');
    if (!loggedIn) throw CopyApiException('請先登錄再發表評論');

    final data = <String, String>{
      'comic_id': comicUuid,
      'comment': trimmed,
      if (replyId != null) 'reply_id': '$replyId',
    };
    await _postForm(
      '/api/v3/member/comment',
      data,
      query: {'platform': '3'},
      extraHeaders: _commentHeaders,
    );
    _cache.removeWhere((k, _) => k.contains('/api/v3/comments'));
  }

  /// 发表章节吐槽（需登录，内容 3–200 字）。
  Future<void> postChapterComment(String chapterUuid, String content) async {
    final trimmed = content.trim();
    final len = trimmed.runes.length;
    if (len < 3 || len > 200) throw CopyApiException('評論需 3–200 字');
    if (!loggedIn) throw CopyApiException('請先登錄再發表評論');

    await _postForm(
      '/api/v3/member/roast',
      {'chapter_id': chapterUuid, 'roast': trimmed, '_update': 'true'},
      extraHeaders: _commentHeaders,
    );
    _cache.removeWhere((k, _) => k.contains('/api/v3/roasts'));
  }

  /// POST 表单（带 Token）。
  ///
  /// 实测：`member/comment` 与 `member/roast` 只在 copy 那一组集群上存在，
  /// 数据集群（api.manga2026.xyz 等）会直接 404。所以这里按「当前线路 → copy 集群 → 线路池」
  /// 依次试，遇到 404/HTML 就换下一个，遇到 401（鉴权问题）立刻停。
  Future<void> _postForm(
    String path,
    Map<String, String> data, {
    Map<String, String>? query,
    Map<String, String>? extraHeaders,
  }) async {
    final body = data.entries
        .map((e) => '${e.key}=${Uri.encodeQueryComponent(e.value)}')
        .join('&');
    final hosts = <String>{
      _host,
      // 已知支持发评论的集群
      'api.copy202601.com',
      'api.copy202602.com',
      'api.copy4000.com',
      ..._pool,
    }.toList();

    Object? last;
    for (final host in hosts) {
      try {
        final resp = await _dio.post(
          'https://$host$path',
          data: body,
          queryParameters: query,
          options: Options(
            headers: {
              ..._headers,
              if (loggedIn) 'Authorization': 'Token $token',
              ...?extraHeaders,
            },
            contentType: Headers.formUrlEncodedContentType,
          ),
        );
        final decoded = _decode(resp.data);
        final code = decoded is Map ? decoded['code'] : null;
        // 404 页面是 HTML，_decode 会给出 null，当作「这个线路没这个接口」
        if (decoded is Map && (code == null || code == 200)) return;
        final message = decoded is Map
            ? (decoded['detail'] ?? decoded['message'])?.toString()
            : null;
        final err = CopyApiException(
          message ?? '發布失敗（HTTP ${resp.statusCode}）',
          code: code is int ? code : int.tryParse('$code'),
        );
        if (err.code == 401 || err.code == 403) {
          throw CopyApiException('登錄已失效，請重新登錄', code: err.code);
        }
        last = err;
      } on CopyApiException catch (e) {
        if (e.code == 401 || e.code == 403) {
          throw CopyApiException('登錄已失效，請重新登錄', code: e.code);
        }
        last = e;
      } catch (e) {
        last = e;
      }
    }
    throw last is CopyApiException
        ? last
        : CopyApiException('發布失敗：$last');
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
