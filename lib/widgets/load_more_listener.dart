import 'package:material_ui/material_ui.dart';

/// 「滑到底再往上带一下 = 加载更多」的探测器。
///
/// 之前用 `NotificationListener<OverscrollNotification>` 直接监听不在部分
/// 场景生效（页面套在 PageView / RefreshIndicator 里时，位移被别的手势吃掉，
/// 只靠 overscroll 很容易漏）。这里改成同时看三种信号：
/// * 用户正在拖动（`dragDetails != null`）；
/// * 列表已经到底（`extentAfter <= 1`）；
/// * 或者出现了正向 `overscroll`。
/// 满足任意一条就触发，并且做 800ms 节流 + `enabled` 兜底，避免连续打请求。
class LoadMoreListener extends StatefulWidget {
  const LoadMoreListener({
    super.key,
    required this.onLoadMore,
    required this.child,
    this.enabled = true,
  });

  final VoidCallback onLoadMore;
  final Widget child;
  final bool enabled;

  @override
  State<LoadMoreListener> createState() => _LoadMoreListenerState();
}

class _LoadMoreListenerState extends State<LoadMoreListener> {
  static const _throttle = Duration(milliseconds: 800);

  bool _dragging = false;
  DateTime _lastTrigger = DateTime.fromMillisecondsSinceEpoch(0);

  void _trigger() {
    if (!widget.enabled) return;
    final now = DateTime.now();
    if (now.difference(_lastTrigger) < _throttle) return;
    _lastTrigger = now;
    widget.onLoadMore();
  }

  bool _onNotification(ScrollNotification n) {
    if (n is ScrollStartNotification) {
      _dragging = n.dragDetails != null;
    } else if (n is ScrollUpdateNotification) {
      if (n.dragDetails != null) _dragging = true;
      if (_dragging && n.metrics.extentAfter <= 1) _trigger();
    } else if (n is OverscrollNotification) {
      if (n.overscroll > 0) _trigger();
    } else if (n is ScrollEndNotification) {
      _dragging = false;
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    return NotificationListener<ScrollNotification>(
      onNotification: _onNotification,
      child: widget.child,
    );
  }
}
