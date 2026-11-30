import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../api/copy_models.dart';

/// 本地收藏（不上云），键为 path_word。
class Favorites {
  Favorites._();

  static const _key = 'fav_comics_v1';

  static Future<List<Comic>> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null || raw.isEmpty) return <Comic>[];
    try {
      final list = jsonDecode(raw) as List;
      return list
          .whereType<Map>()
          .map((e) => Comic.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    } catch (_) {
      return <Comic>[];
    }
  }

  static Future<bool> contains(String pathWord) async {
    final list = await load();
    return list.any((c) => c.pathWord == pathWord);
  }

  static Future<bool> toggle(Comic comic) async {
    final list = await load();
    final existed = list.any((c) => c.pathWord == comic.pathWord);
    if (existed) {
      list.removeWhere((c) => c.pathWord == comic.pathWord);
    } else {
      list.insert(0, comic);
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _key,
      jsonEncode(list.take(500).map((c) => c.toJson()).toList()),
    );
    return !existed;
  }
}
