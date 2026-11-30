import 'package:copymanga/api/copy_api.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('腦洞學生會 详情/章节/评论', () async {
    final api = CopyApi.instance;
    final detail = await api.comicDetail('naoodngxueshenghui');
    // ignore: avoid_print
    print('详情 ${detail.name} 线路=${api.host}');
    final ch = await api.chapters('naoodngxueshenghui');
    // ignore: avoid_print
    print('章节 ${ch.list.length}/${ch.total}');
    final cc = await api.comicComments(detail.uuid ?? '');
    // ignore: avoid_print
    print('漫画评论 ${cc.list.length}/${cc.total}');
    final first = ch.list.first;
    final roasts = await api.chapterComments(first.uuid);
    // ignore: avoid_print
    print('章节评论 ${roasts.list.length}/${roasts.total}');
    expect(detail.name, isNotEmpty);
    expect(ch.list.length, greaterThan(10));
  }, timeout: const Timeout(Duration(minutes: 3)));
}
