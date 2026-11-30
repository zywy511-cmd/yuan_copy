import 'package:material_ui/material_ui.dart';

import '../api/copy_api.dart';
import '../utils/favorites.dart';

/// 登录状态的单一真相源：页面监听它来决定显示「未登錄」还是用户信息。
class Auth extends ChangeNotifier {
  Auth._();

  static final Auth instance = Auth._();

  CopyApi get _api => CopyApi.instance;

  bool get loggedIn => _api.loggedIn;
  String get userName => _api.userName;
  String get avatar {
    final u = _api.user;
    final profile = u?['profile'];
    if (profile is Map) {
      return profile['avatar']?.toString() ?? '';
    }
    return u?['avatar']?.toString() ?? '';
  }

  Future<void> login(String username, String password) async {
    await _api.login(username, password);
    Favorites.invalidate();
    notifyListeners();
    // 顺手补一次头像昵称，失败不影响登录结果
    await _api.refreshProfile();
    notifyListeners();
  }

  Future<void> register(String username, String password) async {
    await _api.register(username, password);
    // 注册接口不返回 token，直接接着登录
    await login(username, password);
  }

  Future<void> logout() async {
    await _api.logout();
    // 收藏属于账号，退出后本地缓存必须失效，否则会串到下一个账号
    Favorites.invalidate();
    notifyListeners();
  }
}
