import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/copy_api.dart';
import '../offline/offline_page.dart';
import '../offline/offline_store.dart';
import '../theme/copy_theme.dart';
import '../state/auth.dart';
import '../state/offline_gate.dart';
import '../utils/last_viewed.dart';
import 'login_page.dart';
import 'history_page.dart';

/// 我的：线路状态、版本、清除缓存。
class ProfilePage extends StatefulWidget {
  const ProfilePage({super.key});

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  int _unlockTaps = 0;
  Timer? _unlockTimer;

  /// 右上角连点三下（每次间隔 900ms 内）开关缓存按钮
  void _onUnlockTap() {
    _unlockTimer?.cancel();
    _unlockTaps += 1;
    _unlockTimer = Timer(const Duration(milliseconds: 900), () {
      _unlockTaps = 0;
    });
    if (_unlockTaps >= 3) {
      _unlockTaps = 0;
      _unlockTimer?.cancel();
      _openOfflineCacheEntry();
    }
  }

  Future<void> _openOfflineCacheEntry() async {
    final on = await OfflineGate.toggle();
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(on ? '已打開本地緩存' : '已關閉本地緩存'),
        content: Text(
          on
              ? '漫畫詳情頁會顯示「下載」按鈕。無需重啟 App，返回到詳情頁即可看到。'
              : '漫畫詳情頁的「下載」按鈕已隱藏。已緩存的漫畫仍然可以在「離線漫畫」裡閱讀。',
          style: const TextStyle(fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
  }

  bool _busy = false;

  @override
  void initState() {
    super.initState();
    OfflineStore.instance.init().then((_) {
      if (mounted) setState(() {});
    });
    OfflineStore.instance.addListener(_offlineChanged);
  }

  @override
  void dispose() {
    _unlockTimer?.cancel();
    OfflineStore.instance.removeListener(_offlineChanged);
    super.dispose();
  }

  void _offlineChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _diagnose() async {
    setState(() => _busy = true);
    final lines = await CopyApi.instance.diagnose(
      pathWord: LastViewed.lastPathWord,
    );
    if (!mounted) return;
    setState(() => _busy = false);
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('接口體檢'),
        content: SizedBox(
          width: 320,
          child: ListView(
            shrinkWrap: true,
            children: [
              for (final l in lines)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Text(l, style: const TextStyle(fontSize: 11)),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('關閉'),
          ),
        ],
      ),
    );
  }

  Future<void> _pickHost() async {
    final api = CopyApi.instance;
    final host = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('選擇線路'),
        children: [
          for (final h in api.pool)
            SimpleDialogOption(
              onPressed: () => Navigator.of(ctx).pop(h),
              child: Text(
                h == api.host ? '$h（當前）' : h,
                style: const TextStyle(fontSize: 12),
              ),
            ),
        ],
      ),
    );
    if (host == null || !mounted) return;
    api.pinHost(host);
    setState(() {});
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已切換到 $host')),
    );
  }

  Future<void> _clearCache() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('history_v1');
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('已清除本地收藏数据')),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: CopyStyle.pageBg(context),
      appBar: AppBar(
        title: const Text('我的'),
        actions: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _onUnlockTap,
            child: const SizedBox(
              width: 48,
              height: kToolbarHeight,
              child: Center(
                child: Icon(Icons.more_horiz, size: 18, color: Colors.white70),
              ),
            ),
          ),
        ],
      ),
      body: ListView(
        children: [
          AnimatedBuilder(
            animation: Auth.instance,
            builder: (context, _) {
              final auth = Auth.instance;
              return Container(
                margin: const EdgeInsets.all(CopyStyle.hPad),
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: CopyStyle.sectionBg(context),
                  borderRadius: BorderRadius.circular(CopyStyle.cardRadius),
                ),
                child: Row(
                  children: [
                    _avatar(auth),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            auth.loggedIn
                                ? (auth.userName.isNotEmpty ? auth.userName : '已登錄')
                                : '未登錄',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: CopyStyle.titleColor(context),
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            auth.loggedIn ? '已同步書架收藏' : '登錄後才能收藏漫畫',
                            style: TextStyle(
                              fontSize: 12,
                              color: CopyStyle.subColor(context),
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (auth.loggedIn)
                      TextButton(
                        onPressed: () async {
                          await Auth.instance.logout();
                          if (!mounted) return;
                          setState(() {});
                        },
                        child: const Text('退出', style: TextStyle(fontSize: 12)),
                      )
                    else
                      FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: CopyStyle.brand,
                          visualDensity: VisualDensity.compact,
                        ),
                        onPressed: () async {
                          await Navigator.of(context).push(
                            MaterialPageRoute(builder: (_) => const LoginPage()),
                          );
                          if (!mounted) return;
                          setState(() {});
                        },
                        child: const Text('登錄 / 註冊'),
                      ),
                  ],
                ),
              );
            },
          ),
          if (kOfflineCacheEnabled)
            _tile(
              context,
              icon: Icons.cloud_download_outlined,
              title: '離線漫畫',
              subtitle: _offlineSubtitle(),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const OfflinePage()),
              ),
            ),
          _tile(
            context,
            icon: Icons.history,
            title: '浏覽記錄',
            subtitle: '看過的漫畫與讀到哪一話',
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const HistoryPage()),
            ),
          ),
          _tile(
            context,
            icon: Icons.wifi_tethering,
            title: '線路診斷',
            subtitle: CopyApi.instance.host,
            onTap: _diagnose,
            trailing: _busy
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : null,
          ),
          _tile(
            context,
            icon: Icons.dns_outlined,
            title: '固定線路',
            subtitle: '自動競速選線，也可手動指定（當前 ${CopyApi.instance.host}）',
            onTap: _pickHost,
          ),
          _tile(
            context,
            icon: Icons.info_outline,
            title: '接口版本',
            subtitle: 'COPY ${CopyApi.instance.version} / platform 3',
          ),
          _tile(
            context,
            icon: Icons.cleaning_services_outlined,
            title: '清除瀏覽記錄',
            subtitle: '只清本地記錄，不影響賬號收藏',
            onTap: _clearCache,
          ),
          Padding(
            padding: const EdgeInsets.all(CopyStyle.hPad),
            child: Text(
              '本应用仅作为第三方阅读客户端，漫画内容均来自拷贝漫画官方接口，'
              '版权归原作者与平台所有。',
              style: TextStyle(
                fontSize: 11,
                height: 1.6,
                color: CopyStyle.subColor(context),
              ),
            ),
          ),
        ],
      ),
    );
  }

  String _offlineSubtitle() {
    final store = OfflineStore.instance;
    if (!store.ready || store.comics.isEmpty) return '還沒有緩存漫畫';
    return '${store.comics.length} 本 · ${copyFormatBytes(store.totalBytes)}';
  }

  /// 头像：走 CachedNetworkImage（带 referer，防盗链也能过），失败就回落到默认图标。
  Widget _avatar(Auth auth) {
    final url = auth.loggedIn ? auth.avatar : '';
    return ClipOval(
      child: Container(
        width: 52,
        height: 52,
        color: CopyStyle.brand,
        child: url.isEmpty
            ? const Icon(Icons.person, color: Colors.white, size: 28)
            : CachedNetworkImage(
                imageUrl: url,
                fit: BoxFit.cover,
                fadeInDuration: const Duration(milliseconds: 180),
                httpHeaders: const {
                  'Referer': 'https://copy3000.com/',
                  'User-Agent': 'COPY/3.1.1',
                },
                errorWidget: (_, _, _) => const Icon(
                  Icons.person,
                  color: Colors.white,
                  size: 28,
                ),
                placeholder: (_, _) => const SizedBox.shrink(),
              ),
      ),
    );
  }

  Widget _tile(
    BuildContext context, {
    required IconData icon,
    required String title,
    String? subtitle,
    VoidCallback? onTap,
    Widget? trailing,
  }) {
    return Container(
      color: CopyStyle.sectionBg(context),
      margin: const EdgeInsets.only(bottom: 1),
      child: ListTile(
        onTap: onTap,
        leading: Icon(icon, color: CopyStyle.brand),
        title: Text(
          title,
          style: TextStyle(fontSize: 14, color: CopyStyle.titleColor(context)),
        ),
        subtitle: subtitle == null
            ? null
            : Text(
                subtitle,
                style: TextStyle(
                  fontSize: 11,
                  color: CopyStyle.subColor(context),
                ),
              ),
        trailing: trailing ??
            (onTap == null
                ? null
                : Icon(
                    Icons.chevron_right,
                    size: 18,
                    color: CopyStyle.subColor(context),
                  )),
      ),
    );
  }
}
