import 'package:material_ui/material_ui.dart';

import '../api/copy_api.dart';
import '../api/copy_models.dart';

/// 收藏 = 账号书架（服务端收藏），不再存本地。
///
/// 登录 A 账号看到的是 A 的收藏，登出/换账号后立刻变成对方的收藏；
/// 未登录不缓存任何东西，也不允许收藏（页面会先引导去登录）。
///
/// 本地只保留一份「当前账号收藏的 comic uuid 集合」作为详情页收藏按钮的即时状态，
/// 登录态变化时自动失效并重新拉取。
class Favorites {
  Favorites._();

  static Set<String> _uuids = <String>{};
  static String? _owner; // 这份缓存属于哪个账号
  static bool _synced = false;

  static CopyApi get _api => CopyApi.instance;

  /// 收藏变化通知：详情页收藏/取消后自增，书架页订阅它做静默刷新。
  /// 只在「用户主动改收藏」和「退出登录」时触发；内部同步不触发，避免书架自己刷自己。
  static final ValueNotifier<int> changes = ValueNotifier<int>(0);

  static void invalidate() {
    changes.value += 1;
    _uuids = <String>{};
    _owner = null;
    _synced = false;
  }

  /// 账号身份标记：换账号或退出登录都要重新同步。
  static String _currentOwner() =>
      _api.loggedIn ? (_api.userName.isNotEmpty ? _api.userName : 'token') : '';

  static void _ensureOwner() {
    final owner = _currentOwner();
    if (_owner != owner) {
      _uuids = <String>{};
      _synced = false;
      _owner = owner;
    }
  }

  /// 从服务端把整个书架拉一遍（分页，最多 [max] 本，官方账号上限 999），顺带填 uuid 缓存。
  static Future<List<Comic>> load({int max = 999}) async {
    if (!_api.loggedIn) {
      invalidate();
      return const <Comic>[];
    }
    _ensureOwner();
    final all = <Comic>[];
    const pageSize = 20;
    var offset = 0;
    var total = -1;
    while (all.length < max) {
      final page = await _api.bookshelf(limit: pageSize, offset: offset);
      total = page.total;
      all.addAll(page.list);
      if (page.list.isEmpty) break;
      offset += page.list.length;
      if (offset >= total) break;
    }
    _uuids = {
      for (final c in all)
        if (c.uuid != null && c.uuid!.isNotEmpty) c.uuid!,
    };
    _synced = true;
    return all;
  }

  /// 详情页收藏状态：缓存没同步时先同步一次（失败就当未收藏）。
  static Future<bool> contains(String comicUuid) async {
    if (!_api.loggedIn || comicUuid.isEmpty) return false;
    _ensureOwner();
    if (!_synced) {
      try {
        await load();
      } catch (_) {
        return false;
      }
    }
    return _uuids.contains(comicUuid);
  }

  /// 切换收藏（走服务端），返回切换后的状态。
  static Future<bool> toggle(Comic comic) async {
    if (!_api.loggedIn) throw CopyApiException('請先登錄');
    final uuid = comic.uuid ?? '';
    if (uuid.isEmpty) throw CopyApiException('這本漫畫缺少 uuid，無法收藏');
    _ensureOwner();
    final wasCollected = _uuids.contains(uuid);
    await _api.toggleCollect(uuid, collect: !wasCollected);
    if (wasCollected) {
      _uuids.remove(uuid);
    } else {
      _uuids.add(uuid);
    }
    _synced = true;
    changes.value += 1; // 通知书架：收藏变了，静默刷一次
    return !wasCollected;
  }
}
