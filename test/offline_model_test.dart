import 'package:copymanga/offline/offline_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('manifest 的漫画/章节元信息能往返序列化', () {
    final comic = OfflineComic(
      pathWord: 'pw',
      name: '測测',
      cover: 'https://example.invalid/c.jpg',
      author: '作者',
      chapters: {
        'c1': OfflineChapter(
          uuid: 'c1',
          name: '第01話',
          index: 0,
          pageCount: 12,
          bytes: 1024 * 1024 * 3,
          savedAt: DateTime(2026, 12, 1),
        ),
      },
    );
    final back = OfflineComic.fromJson('pw', comic.toJson());
    expect(back.name, '測测');
    expect(back.chapterCount, 1);
    expect(back.chapters['c1']!.pageCount, 12);
    expect(back.bytes, 1024 * 1024 * 3);
  });

  test('容量格式化', () {
    expect(copyFormatBytes(0), '0 B');
    expect(copyFormatBytes(1024), '1.0 KB');
    expect(copyFormatBytes(1024 * 1024 * 200), '200 MB');
  });
}
