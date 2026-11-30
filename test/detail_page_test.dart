import 'package:copymanga/api/copy_api.dart';
import 'package:copymanga/api/copy_models.dart';
import 'package:copymanga/pages/comic_detail_page.dart';
import 'package:copymanga/theme/copy_theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class FakeApi extends CopyApi {
  FakeApi() : super.forTest();

  @override
  Future<Comic> comicDetail(String pathWord) async => Comic.fromJson(const {
        'name': '社長與酒與星',
        'path_word': 'shezhangyujiuyuxing',
        'author': [
          {'name': 'ずり騎士@zurikishi', 'path_word': 'zuri'}
        ],
        'status': {'display': '連載中'},
        'popular': 1234,
        'brief': '測試簡介',
        'cover': 'https://ss.mangafunb.fun/s/shezhangyujiuyuxing/cover/1795835933.png.328x422.jpg',
        'theme': [
          {'name': '戀愛', 'path_word': 'lianai'}
        ],
        'groups': <String, dynamic>{},
      });

  @override
  Future<({List<Chapter> list, int total})> chapters(
    String pathWord, {
    String group = 'default',
    int limit = 100,
    int offset = 0,
  }) async => (
        list: const [
          Chapter(uuid: 'u1', name: '第01話', index: 1),
          Chapter(uuid: 'u2', name: '第02話', index: 2),
        ],
        total: 2,
      );

  @override
  Future<({List<CopyComment> list, int total})> comicComments(
    String comicUuid, {
    int limit = 20,
    int offset = 0,
  }) async => (list: const <CopyComment>[], total: 0);
}

void main() {
  testWidgets('详情页能渲染漫画信息与章节', (tester) async {
    CopyApi.instance = FakeApi();
    await tester.pumpWidget(
      MaterialApp(
        theme: buildCopyTheme(Brightness.light),
        home: const ComicDetailPage(pathWord: 'shezhangyujiuyuxing'),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(tester.takeException(), isNull);
    expect(find.textContaining('社長與酒與星'), findsWidgets);
    expect(find.textContaining('章節列表'), findsOneWidget);
    expect(find.textContaining('第01話'), findsWidgets);
    expect(find.textContaining('加载失败'), findsNothing);
  });
}
