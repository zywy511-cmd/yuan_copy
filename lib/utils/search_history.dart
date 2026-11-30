import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// 搜索记录：只存关键词，最近搜的排前面，最多 20 条。
class SearchHistory {
  SearchHistory._();

  static const _key = 'search_history_v1';
  static const _limit = 20;

  static Future<List<String>> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw == null || raw.isEmpty) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return [
        for (final e in decoded)
          if (e is String && e.trim().isNotEmpty) e.trim(),
      ];
    } catch (_) {
      return const [];
    }
  }

  static Future<List<String>> add(String keyword) async {
    final k = keyword.trim();
    if (k.isEmpty) return load();
    final items = await load();
    final list = [k, ...items.where((e) => e != k)].take(_limit).toList();
    await _save(list);
    return list;
  }

  static Future<List<String>> remove(String keyword) async {
    final items = await load();
    final list = items.where((e) => e != keyword).toList();
    await _save(list);
    return list;
  }

  static Future<List<String>> clear() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_key);
    } catch (_) {
      // 静默
    }
    return const [];
  }

  static Future<void> _save(List<String> items) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_key, jsonEncode(items));
    } catch (_) {
      // 静默
    }
  }
}
