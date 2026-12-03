import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 详情页「缓存」按钮的显示开关。
///
/// 默认隐藏，在「我的」页右上角连点三下可开启/关闭。
/// 用 [ValueNotifier] 做运行时状态，改完不需要重启 App 就会生效。
class OfflineGate {
  OfflineGate._();

  static const _key = 'offline_entry_visible_v1';

  /// 当前是否显示缓存按钮
  static final ValueNotifier<bool> visible = ValueNotifier<bool>(false);

  /// 启动时读一次持久化状态
  static Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      visible.value = prefs.getBool(_key) ?? false;
    } catch (_) {
      // 读不到就用默认隐藏
    }
  }

  static Future<void> setVisible(bool value) async {
    visible.value = value;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_key, value);
    } catch (_) {
      // 持久化失败不影响本次会话
    }
  }

  /// 连点三下用：开→关、关→开，返回切换后的值
  static Future<bool> toggle() async {
    final next = !visible.value;
    await setVisible(next);
    return next;
  }
}
