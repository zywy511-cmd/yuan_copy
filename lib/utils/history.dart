import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// 一条浏览记录：打开过哪本漫画、读到哪一话。
class HistoryItem {
  const HistoryItem({
    required this.pathWord,
    required this.name,
    this.cover = '',
    this.chapterName = '',
    this.chapterUuid = '',
    this.chapterGroup = '',
    required this.updatedAt,
  });

  final String pathWord;
  final String name;
  final String cover;
  final String chapterName;
  final String chapterUuid;
  /// 这一话所属分组（default / tankobon / karapeji…）
  final String chapterGroup;
  final DateTime updatedAt;

  Map<String, dynamic> toJson() => {
    'path_word': pathWord,
    'name': name,
    'cover': cover,
    'chapter_name': chapterName,
    'chapter_uuid': chapterUuid,
    'chapter_group': chapterGroup,
    'updated_at': updatedAt.toIso8601String(),
  };

  factory HistoryItem.fromJson(Map<String, dynamic> json) => HistoryItem(
    pathWord: json['path_word']?.toString() ?? '',
    name: json['name']?.toString() ?? '',
    cover: json['cover']?.toString() ?? '',
    chapterName: json['chapter_name']?.toString() ?? '',
    chapterUuid: json['chapter_uuid']?.toString() ?? '',
    chapterGroup: json['chapter_group']?.toString() ?? '',
    updatedAt:
        DateTime.tryParse(json['updated_at']?.toString() ?? '') ??
        DateTime.now(),
  );
}

/// 本地浏览记录（最多保留 200 条，最近的排前面）。
class HistoryStore {
  HistoryStore._();

  static const _key = 'history_v1';
  static const _limit = 200;

  static Future<List<HistoryItem>> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw == null || raw.isEmpty) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map>()
          .map((e) => HistoryItem.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  /// 打开详情页时记一条（同一本漫画只保留最新一条）
  static Future<void> touch({
    required String pathWord,
    required String name,
    String cover = '',
  }) async {
    if (pathWord.isEmpty) return;
    final items = await load();
    final existing = items.where((e) => e.pathWord == pathWord).firstOrNull;
    final merged = HistoryItem(
      pathWord: pathWord,
      name: name,
      cover: cover.isNotEmpty ? cover : (existing?.cover ?? ''),
      chapterName: existing?.chapterName ?? '',
      chapterUuid: existing?.chapterUuid ?? '',
      updatedAt: DateTime.now(),
    );
    final list = [
      merged,
      ...items.where((e) => e.pathWord != pathWord),
    ].take(_limit).toList();
    await _save(list);
  }

  /// 进入阅读时更新「读到哪一话」
  static Future<void> updateChapter({
    required String pathWord,
    required String comicName,
    required String chapterName,
    String chapterUuid = '',
    String chapterGroup = '',
    String cover = '',
  }) async {
    if (pathWord.isEmpty) return;
    final items = await load();
    final existing = items.where((e) => e.pathWord == pathWord).firstOrNull;
    final merged = HistoryItem(
      pathWord: pathWord,
      name: comicName.isNotEmpty ? comicName : (existing?.name ?? ''),
      cover: cover.isNotEmpty ? cover : (existing?.cover ?? ''),
      chapterName: chapterName,
      chapterUuid: chapterUuid.isNotEmpty ? chapterUuid : (existing?.chapterUuid ?? ''),
      chapterGroup:
          chapterGroup.isNotEmpty ? chapterGroup : (existing?.chapterGroup ?? ''),
      updatedAt: DateTime.now(),
    );
    final list = [
      merged,
      ...items.where((e) => e.pathWord != pathWord),
    ].take(_limit).toList();
    await _save(list);
  }

  static Future<void> clear() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_key);
    } catch (_) {
      // 静默
    }
  }

  static Future<void> _save(List<HistoryItem> items) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _key,
        jsonEncode(items.map((e) => e.toJson()).toList()),
      );
    } catch (_) {
      // 静默
    }
  }
}
