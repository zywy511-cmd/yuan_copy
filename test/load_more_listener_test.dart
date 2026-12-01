import 'package:flutter_test/flutter_test.dart';
import 'package:copymanga/widgets/load_more_listener.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('滑到底再往上带一下会触发加载更多', (tester) async {
    var calls = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LoadMoreListener(
            onLoadMore: () => calls++,
            child: ListView(
              physics: const BouncingScrollPhysics(
                parent: AlwaysScrollableScrollPhysics(),
              ),
              children: [
                for (var i = 0; i < 20; i++)
                  SizedBox(height: 100, child: Text('item $i')),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 先拖到列表底部（只拖不算加载）
    await tester.drag(find.byType(ListView), const Offset(0, -2000));
    await tester.pumpAndSettle();

    // 到底后再往上带一下
    await tester.drag(find.byType(ListView), const Offset(0, -120));
    await tester.pumpAndSettle();

    expect(calls, greaterThanOrEqualTo(1));
  });
}
