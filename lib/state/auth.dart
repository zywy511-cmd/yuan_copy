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
  String get avatar => _api.avatar;

  /// 启动时恢复登录态：token 是从 SharedPreferences 异步读出来的，
  /// 读完必须通知一次，否则比它先构建的页面（书架）会一直停在「未登錄」。
  Future<void> restoreSession() async {
    await _api.restore();
    Favorites.invalidate();
    notifyListeners();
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
