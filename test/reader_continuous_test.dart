import 'package:copymanga/api/copy_api.dart';
import 'package:copymanga/api/copy_models.dart';
import 'package:copymanga/pages/reader_page.dart';
import 'package:copymanga/theme/copy_theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// 假接口：两话，第二话的 next 为空，用来验证「自动接下一话」和「最后一話」提示。
class ReaderFakeApi extends CopyApi {
  ReaderFakeApi() : super.forTest();

  int chapterCalls = 0;

  @override
  Future<ChapterDetail> chapter(String pathWord, String chapterUuid) async {
    chapterCalls++;
    if (chapterUuid == 'c1') {
      return const ChapterDetail(
        uuid: 'c1',
        name: '第01話',
        index: 0,
        contents: ['https://example.invalid/1.png'],
        next: 'c2',
      );
    }
    return const ChapterDetail(
      uuid: 'c2',
      name: '第02話',
      index: 1,
      contents: ['https://example.invalid/2.png'],
    );
  }
}

void main() {
  testWidgets('阅读器会自动接上下一话', (tester) async {
    final api = ReaderFakeApi();
    CopyApi.instance = api;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildCopyTheme(Brightness.dark),
        home: const ReaderPage(
          pathWord: 'pw',
          chapterUuid: 'c1',
          comicName: '測試漫畫',
        ),
      ),
    );
    // 首话加载
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(api.chapterCalls, greaterThanOrEqualTo(1));

    // 内容不多时会立刻预接下一话
    await tester.pump(const Duration(milliseconds: 300));
    expect(api.chapterCalls, 2);

    // 预取有 8 秒超时定时器，跑完假时钟再结束，避免 pending timer 报错
    await tester.pump(const Duration(seconds: 9));
  });
}
