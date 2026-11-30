import 'package:flutter_test/flutter_test.dart';
import 'package:copymanga/api/copy_api.dart';

void main() {
  final api = CopyApi.instance;

  test('首页 + 推荐 + 排行 + 搜索 + 详情 + 章节 + 正文 全链路', () async {
    final home = await api.home();
    expect(home.banners.length + home.recComics.length, greaterThan(0),
        reason: '首页应有横幅或推荐');
    // ignore: avoid_print
    print('首页: 横幅${home.banners.length} 推荐${home.recComics.length} '
        '排行${home.rankDayComics.length} 专题${home.topics.length}');

    final rec = await api.recommendations(limit: 6);
    expect(rec.list, isNotEmpty);
    // ignore: avoid_print
    print('推荐: ${rec.list.length} 条, 首个=${rec.list.first.name}');

    final ranks = await api.ranks(limit: 5);
    expect(ranks.list, isNotEmpty);

    final search = await api.search('魔', limit: 3);
    expect(search.list, isNotEmpty);

    final comic = rec.list.first;
    final detail = await api.comicDetail(comic.pathWord);
    // ignore: avoid_print
    print('详情: ${detail.name} / 作者 ${detail.authorText} / ${detail.statusName}');

    final chapters = await api.chapters(comic.pathWord);
    expect(chapters.list, isNotEmpty);
    // ignore: avoid_print
    print('章节: ${chapters.total} 话, 第一话=${chapters.list.first.name}');

    final first = chapters.list.first;
    final content = await api.chapter(comic.pathWord, first.uuid);
    expect(content.contents, isNotEmpty);
    // ignore: avoid_print
    print('正文: ${content.contents.length} 张图, 首图=${content.contents.first}');

    final chapterComments = await api.chapterComments(first.uuid, limit: 5);
    expect(chapterComments.list, isNotEmpty);
    // ignore: avoid_print
    print('章节评论: ${chapterComments.list.length}/${chapterComments.total} 条');

    final comicComments = await api.comicComments(detail.uuid ?? '', limit: 5);
    expect(comicComments.list, isNotEmpty);
    // ignore: avoid_print
    print('漫画评论: ${comicComments.list.length}/${comicComments.total} 条, '
        '首条=${comicComments.list.first.userName}: ${comicComments.list.first.content}');
  }, timeout: const Timeout(Duration(minutes: 3)));
}
