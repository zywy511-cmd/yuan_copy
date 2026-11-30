import 'package:copymanga/api/copy_api.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('线路竞速延迟', () async {
    final api = CopyApi.instance;
    final sw = Stopwatch()..start();
    final home = await api.home();
    sw.stop();
    // ignore: avoid_print
    print('首页 ${sw.elapsedMilliseconds}ms 当前线路=${api.host}');
    sw.reset();
    final rec = await api.recommendations(limit: 6);
    final comic = rec.list.first;
    sw.start();
    final detail = await api.comicDetail(comic.pathWord);
    sw.stop();
    // ignore: avoid_print
    print('详情 ${sw.elapsedMilliseconds}ms ${detail.name} 线路=${api.host}');
    sw.reset();
    sw.start();
    final ch = await api.chapters(comic.pathWord);
    sw.stop();
    // ignore: avoid_print
    print('章节 ${sw.elapsedMilliseconds}ms ${ch.list.length} 话');
    expect(detail.name, isNotEmpty);
    expect(ch.list, isNotEmpty);
    expect(home.banners.length + home.recComics.length, greaterThan(0));
  }, timeout: const Timeout(Duration(minutes: 2)));
}
