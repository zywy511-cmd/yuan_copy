import 'package:material_ui/material_ui.dart';

import '../theme/copy_theme.dart';
import 'offline_page.dart';
import 'offline_store.dart';

/// 底部「正在緩存」细浮条：离开详情页后还能看到进度，点它进离线漫画页。
class OfflineProgressBar extends StatefulWidget {
  const OfflineProgressBar({super.key});

  @override
  State<OfflineProgressBar> createState() => _OfflineProgressBarState();
}

class _OfflineProgressBarState extends State<OfflineProgressBar> {
  final _store = OfflineStore.instance;
  bool _hidden = false;

  @override
  void initState() {
    super.initState();
    _store.addListener(_changed);
  }

  @override
  void dispose() {
    _store.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final task = _store.tasks.isEmpty ? null : _store.tasks.first;
    if (!kOfflineCacheEnabled || task == null || _hidden) {
      return const SizedBox.shrink();
    }
    final percent = (task.progress * 100).round();
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => const OfflinePage()),
        );
      },
      child: Container(
        color: CopyStyle.sectionBg(context),
        padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
        child: Row(
          children: [
            Icon(
              Icons.cloud_download_outlined,
              size: 14,
              color: CopyStyle.brand,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                '正在緩存 ${task.comicName} · ${task.chapterName}  $percent%',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  color: CopyStyle.titleColor(context),
                ),
              ),
            ),
            SizedBox(
              width: 60,
              child: LinearProgressIndicator(
                value: task.progress,
                minHeight: 2,
                backgroundColor: CopyStyle.chipBg(context),
                valueColor: AlwaysStoppedAnimation(CopyStyle.brand),
              ),
            ),
            IconButton(
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
              icon: const Icon(Icons.close, size: 14),
              color: CopyStyle.subColor(context),
              onPressed: () => setState(() => _hidden = true),
            ),
          ],
        ),
      ),
    );
  }
}
