/// 拷贝漫画接口的数据模型。
///
/// 字段命名与接口返回一一对应，解析逻辑沿用 kira 仓库
/// （`lib/models/comic.dart` / `lib/models/chapter.dart`）的处理方式：
/// 缺字段给默认值，嵌套结构就地转换，不引入 codegen。
library;

class Author {
  const Author({required this.name, this.pathWord = ''});

  final String name;
  final String pathWord;

  factory Author.fromJson(Map<String, dynamic> json) => Author(
    name: json['name']?.toString() ?? '',
    pathWord: json['path_word']?.toString() ?? '',
  );
}

class ComicTheme {
  const ComicTheme({
    required this.name,
    this.pathWord = '',
    this.count = 0,
  });

  final String name;
  final String pathWord;
  final int count;

  factory ComicTheme.fromJson(Map<String, dynamic> json) => ComicTheme(
    name: json['name']?.toString() ?? '',
    pathWord: json['path_word']?.toString() ?? '',
    count: _asInt(json['count']),
  );
}

int _asInt(dynamic v, [int fallback = 0]) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  return int.tryParse(v?.toString() ?? '') ?? fallback;
}

/// 详情接口返回的「分組」：默認 / 單行本 / 全彩版…
class ChapterGroup {
  const ChapterGroup({
    required this.pathWord,
    required this.name,
    this.count = 0,
  });

  final String pathWord; // default / tankobon / karapeji
  final String name; // 默認 / 单行本 / 全彩版
  final int count;

  bool get isDefault => pathWord == 'default';

  factory ChapterGroup.fromJson(MapEntry<String, dynamic> entry) {
    final v = entry.value;
    if (v is! Map) {
      return ChapterGroup(pathWord: entry.key, name: entry.key);
    }
    return ChapterGroup(
      pathWord: v['path_word']?.toString() ?? entry.key,
      name: v['name']?.toString() ?? entry.key,
      count: _asInt(v['count']),
    );
  }
}

List<ChapterGroup> _parseGroups(dynamic raw) {
  if (raw is! Map) return const [];
  final list = raw.entries
      .where((e) => e.value is Map || e.value is String)
      .map((e) => ChapterGroup.fromJson(MapEntry<String, dynamic>(
        e.key.toString(),
        e.value,
      )))
      .toList();
  // 默认组排最前
  list.sort((a, b) {
    if (a.isDefault == b.isDefault) return a.count >= b.count ? -1 : 1;
    return a.isDefault ? -1 : 1;
  });
  return list;
}

class Comic {
  const Comic({
    this.uuid,
    required this.name,
    required this.pathWord,
    required this.cover,
    this.popular = 0,
    this.authors = const [],
    this.themes = const [],
    this.brief = '',
    this.statusName = '',
    this.lastChapterName,
    this.datetimeUpdated,
    this.freeTypeDisplay = '',
    this.isCollect = false,
    this.groups = const [],
  });

  final String? uuid;
  final String name;
  final String pathWord;
  final String cover;
  final int popular;
  final List<Author> authors;
  final List<ComicTheme> themes;
  final String brief;
  final String statusName;
  final String? lastChapterName;
  final String? datetimeUpdated;
  final String freeTypeDisplay;
  final bool isCollect;
  /// 只有详情接口才有；列表接口用不到，默认空。
  final List<ChapterGroup> groups;

  String get authorText => authors.map((a) => a.name).join(' / ');

  factory Comic.fromJson(Map<String, dynamic> json) {
    final status = json['status'];
    final freeType = json['free_type'];
    return Comic(
      uuid: json['uuid']?.toString(),
      name: json['name']?.toString() ?? '',
      pathWord: json['path_word']?.toString() ?? '',
      cover: json['cover']?.toString() ?? '',
      popular: _asInt(json['popular']),
      authors: (json['author'] as List?)
              ?.whereType<Map>()
              .map((e) => Author.fromJson(Map<String, dynamic>.from(e)))
              .toList() ??
          const [],
      themes: (json['theme'] as List?)
              ?.whereType<Map>()
              .map((e) => ComicTheme.fromJson(Map<String, dynamic>.from(e)))
              .toList() ??
          const [],
      brief: json['brief']?.toString() ?? '',
      statusName: status is Map ? (status['display']?.toString() ?? '') : '',
      lastChapterName: json['last_chapter_name']?.toString(),
      datetimeUpdated: json['datetime_updated']?.toString(),
      freeTypeDisplay: freeType is Map
          ? (freeType['display']?.toString() ?? '')
          : '',
      isCollect: json['is_collect'] == true,
      groups: _parseGroups(json['groups']),
    );
  }

  /// 详情接口把漫画对象放在 `results.comic` 里，`groups` 挂在 `results` 同级。
  factory Comic.fromDetailJson(Map<String, dynamic> json) {
    final groups = _parseGroups(json['groups']);
    final comic = json['comic'];
    if (comic is! Map) {
      final plain = Comic.fromJson(json);
      return plain;
    }
    final base = Comic.fromJson(Map<String, dynamic>.from(comic));
    return Comic(
      uuid: base.uuid,
      name: base.name,
      pathWord: base.pathWord,
      cover: base.cover,
      popular: base.popular,
      authors: base.authors,
      themes: base.themes,
      brief: base.brief,
      statusName: base.statusName,
      lastChapterName: base.lastChapterName,
      datetimeUpdated: base.datetimeUpdated,
      freeTypeDisplay: base.freeTypeDisplay,
      isCollect: base.isCollect,
      groups: groups.isEmpty ? base.groups : groups,
    );
  }

  Map<String, dynamic> toJson() => {
    'uuid': uuid,
    'name': name,
    'path_word': pathWord,
    'cover': cover,
    'popular': popular,
    'brief': brief,
    'status': statusName.isEmpty ? null : {'display': statusName},
    'last_chapter_name': lastChapterName,
    'datetime_updated': datetimeUpdated,
  };
}

class MangaBanner {
  const MangaBanner({
    required this.cover,
    required this.brief,
    this.type = 0,
    this.comic,
  });

  final String cover;
  final String brief;

  /// 官方的横幅分两种：1 = 漫畫橫幅，其余（0 等）是活動/推廣等與漫畫無關的圖。
  final int type;
  final Comic? comic;

  factory MangaBanner.fromJson(Map<String, dynamic> json) => MangaBanner(
    cover: json['cover']?.toString() ?? '',
    brief: json['brief']?.toString() ?? '',
    type: json['type'] is int
        ? json['type'] as int
        : int.tryParse(json['type']?.toString() ?? '') ?? 0,
    comic: json['comic'] is Map
        ? Comic.fromJson(Map<String, dynamic>.from(json['comic'] as Map))
        : null,
  );
}

class MangaTopic {
  const MangaTopic({
    required this.title,
    required this.cover,
    this.brief = '',
    this.pathWord = '',
  });

  final String title;
  final String cover;
  final String brief;
  final String pathWord;

  factory MangaTopic.fromJson(Map<String, dynamic> json) => MangaTopic(
    title: json['title']?.toString() ?? '',
    cover: json['cover']?.toString() ?? '',
    brief: json['brief']?.toString() ?? '',
    pathWord: json['path_word']?.toString() ?? '',
  );
}

/// 首页数据，结构对齐 `/api/v3/h5/homeIndex2` 的 `results`。
class CopyHome {
  const CopyHome({
    this.banners = const [],
    this.recComics = const [],
    this.rankDayComics = const [],
    this.rankWeekComics = const [],
    this.rankMonthComics = const [],
    this.hotComics = const [],
    this.newComics = const [],
    this.finishComics = const [],
    this.topics = const [],
  });

  final List<MangaBanner> banners;
  final List<Comic> recComics;
  final List<Comic> rankDayComics;
  final List<Comic> rankWeekComics;
  final List<Comic> rankMonthComics;
  final List<Comic> hotComics;
  final List<Comic> newComics;
  final List<Comic> finishComics;
  final List<MangaTopic> topics;

  factory CopyHome.fromJson(Map<String, dynamic> json) => CopyHome(
    banners: _banners(json['banners']),
    recComics: _section(json['recComics']),
    rankDayComics: _section(json['rankDayComics']),
    rankWeekComics: _section(json['rankWeekComics']),
    rankMonthComics: _section(json['rankMonthComics']),
    hotComics: _section(json['hotComics']),
    newComics: _section(json['newComics']),
    finishComics: _section(json['finishComics']),
    topics: (json['topics'] is Map
            ? (json['topics'] as Map)['list']
            : json['topics']) is List
        ? ((json['topics'] is Map
                      ? (json['topics'] as Map)['list'] as List
                      : json['topics'] as List)
                  .whereType<Map>()
                  .map((e) => MangaTopic.fromJson(Map<String, dynamic>.from(e)))
                  .toList())
        : const [],
  );

  /// 官方横幅里混着活動/推廣圖（type != 1），跟 Kira 一样只保留漫畫橫幅；
  /// 只有接口完全没给 type 时才退化为「有封面就算」。
  static List<MangaBanner> _banners(dynamic raw) {
    if (raw is! List) return const [];
    final all = raw
        .whereType<Map>()
        .map((e) => MangaBanner.fromJson(Map<String, dynamic>.from(e)))
        .where((b) => b.cover.isNotEmpty)
        .toList();
    if (all.isEmpty) return const [];
    final hasType = raw.whereType<Map>().any((e) => e['type'] != null);
    if (!hasType) return all;
    return all.where((b) => b.type == 1).toList();
  }

  /// 兼容两种结构：`{list:[{comic:{...}}]}` 与 `[{comic:{...}}]` 裸数组。
  static List<Comic> _section(dynamic section) {
    final raw = section is Map ? section['list'] : section;
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((e) {
          final comic = e['comic'];
          if (comic is Map) {
            return Comic.fromJson(Map<String, dynamic>.from(comic));
          }
          // finishComics 这类列表本身即漫画对象
          return Comic.fromJson(Map<String, dynamic>.from(e));
        })
        .toList();
  }
}

class Chapter {
  const Chapter({
    required this.uuid,
    required this.index,
    required this.name,
    this.size = 0,
    this.datetimeCreated,
    this.prev,
    this.next,
    this.group = 'default',
    this.groupName = '',
  });

  final String uuid;
  final int index;
  final String name;
  final int size;
  final String? datetimeCreated;
  final String? prev;
  final String? next;
  /// 属于哪个分组（default / tankobon / karapeji…）
  final String group;
  /// 分组显示名（默認 / 单行本 / 全彩版）
  final String groupName;

  /// 标上分组信息，缓存命名要用。
  Chapter withGroup(String group, String groupName) => Chapter(
    uuid: uuid,
    index: index,
    name: name,
    size: size,
    datetimeCreated: datetimeCreated,
    prev: prev,
    next: next,
    group: group,
    groupName: groupName,
  );

  factory Chapter.fromJson(Map<String, dynamic> json) => Chapter(
    uuid: json['uuid']?.toString() ?? '',
    index: _asInt(json['index']),
    name: json['name']?.toString() ?? '',
    size: _asInt(json['size']),
    datetimeCreated: json['datetime_created']?.toString(),
    prev: json['prev']?.toString(),
    next: json['next']?.toString(),
  );
}

/// `/api/v3/comic/{path}/chapter/{uuid}` 的 `results`。
class ChapterDetail {
  const ChapterDetail({
    required this.uuid,
    required this.name,
    this.index = 0,
    this.contents = const [],
    this.prev,
    this.next,
    this.comicName = '',
    this.comicPathWord = '',
  });

  final String uuid;
  final String name;
  final int index;
  final List<String> contents;
  final String? prev;
  final String? next;
  final String comicName;
  final String comicPathWord;

  factory ChapterDetail.fromJson(Map<String, dynamic> json) {
    final chapter = json['chapter'];
    final comic = json['comic'];
    final map = chapter is Map ? Map<String, dynamic>.from(chapter) : json;
    final images = map['contents'];
    return ChapterDetail(
      uuid: map['uuid']?.toString() ?? '',
      name: map['name']?.toString() ?? '',
      index: _asInt(map['index']),
      contents: images is List
          ? images
                .whereType<Map>()
                .map((e) => e['url']?.toString() ?? '')
                .where((u) => u.isNotEmpty)
                .toList()
          : const [],
      prev: map['prev']?.toString(),
      next: map['next']?.toString(),
      comicName: comic is Map ? (comic['name']?.toString() ?? '') : '',
      comicPathWord: comic is Map
          ? (comic['path_word']?.toString() ?? '')
          : '',
    );
  }
}

/// 一条评论（章节吐槽 `/api/v3/roasts` 与漫画评论 `/api/v3/comments` 共用）。
class CopyComment {
  const CopyComment({
    required this.id,
    required this.userName,
    this.avatar = '',
    this.content = '',
    this.createdAt = '',
    this.replyCount = 0,
    this.parentUserName,
    this.parentContent,
  });

  final int id;
  final String userName;
  final String avatar;
  final String content;
  final String createdAt;
  final int replyCount;
  final String? parentUserName;
  final String? parentContent;

  factory CopyComment.fromJson(Map<String, dynamic> json) => CopyComment(
    id: _asInt(json['id']),
    userName: json['user_name']?.toString() ?? '匿名',
    avatar: json['user_avatar']?.toString() ?? '',
    content: json['comment']?.toString() ?? '',
    createdAt: json['create_at']?.toString() ?? '',
    replyCount: _asInt(json['count']),
    parentUserName: json['parent_user_name']?.toString(),
    parentContent: json['parent_content']?.toString(),
  );
}
