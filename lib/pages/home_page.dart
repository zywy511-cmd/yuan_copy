import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../api/copy_api.dart';
import '../api/copy_models.dart';
import '../theme/copy_theme.dart';
import '../widgets/copy_route.dart';
import '../widgets/copy_widgets.dart';
import '../widgets/load_more_listener.dart';
import 'comic_detail_page.dart';
import 'comic_list_page.dart';
import 'search_page.dart';

/// 官方「拷貝漫畫」风格首页。
///
/// 蓝色顶栏（logo + 搜索框 + 书架图标）→ 四分栏（首頁 / 全新上架 / 發現 / 排行榜）
/// → 轮播横幅 → 漫畫推薦（三列网格 + 更多/換一批）→ 專題系列 → 熱門排行榜。
class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  static const _tabTitles = ['首頁', '全新上架', '發現', '排行榜'];

  /// 「發現」页不展示的主题：
  /// * C95/C102 这类是 Comiket 场次标签，不是真正的题材；
  /// * 下面这些是官方列表尾部的一批杂项，展示在分类里没什么意义。
  static final _hiddenThemeNames = <String>{
    '战争', '戰爭', '都市', '重生', '恐怖', '生存', '武侠', '武俠',
    '宅系', '转生', '轉生', 'FATE', '無修正', '无修正', '仙俠', '仙侠',
    'LoveLive', '雜誌附贈寫真集', '杂志附赠写真集',
    '玄幻', '異能', '异能', '遊戲', '游戏', '真人',
  };

  /// Comiket 场次标签（C95、C102、C108…）一律隐藏
  static final _comiketTag = RegExp(r'^C\s*\d{2,3}$', caseSensitive: false);

  List<ComicTheme> get _visibleTags => _tags
      .where((t) => !_hiddenThemeNames.contains(t.name))
      .where((t) => !_comiketTag.hasMatch(t.name))
      .toList();

  final _api = CopyApi.instance;

  final _pageController = PageController();

  CopyHome? _home;
  bool _loading = true;
  Object? _error;
  int _tab = 0;

  List<Comic> _newest = const [];
  int _newestTotal = 0;
  bool _newestLoading = false;

  List<Comic> _discover = const []; // 发现页：连载中最近更新的漫画
  int _discoverTotal = 0;
  List<ComicTheme> _tags = const [];
  bool _discoverLoading = false;

  List<Comic> _ranks = const [];
  String _rankDate = 'day';
  bool _rankLoading = false;

  @override
  void initState() {
    super.initState();
    _loadHome();
  }

  Future<void> _loadHome({bool force = false}) async {
    if (!force) setState(() => _loading = true);
    try {
      final home = await _api.home();
      if (!mounted) return;
      setState(() {
        _home = home;
        _loading = false;
        _error = null;
      });
      // 首頁先回来，再并行预取另外三页，切 Tab 时基本不用等。
      // 发现页带着 72 条题材标签、最重，往后挪 250ms 发，避免和刚出来的首頁抢带宽。
      _preloadOtherTabs();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e;
      });
    }
  }

  /// 首頁落地后的后台预取：上架 / 排行先发，发现页（含题材标签）稍后。
  /// 已经加载过的页不再重复请求，失败时静默，用户切过去会因列表为空再拉一次。
  void _preloadOtherTabs() {
    if (_newest.isEmpty) _loadNewest();
    if (_ranks.isEmpty) _loadRanks();
    if (_discover.isEmpty) {
      Future<void>.delayed(const Duration(milliseconds: 250), () {
        if (mounted && _discover.isEmpty) _loadDiscover();
      });
    }
  }

  Future<void> _loadNewest({bool more = false}) async {
    if (_newestLoading) return;
    setState(() => _newestLoading = true);
    try {
      final res = await _api.newest(offset: more ? _newest.length : 0);
      if (!mounted) return;
      setState(() {
        _newest = more ? [..._newest, ...res.list] : res.list;
        _newestTotal = res.total;
        _newestLoading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _newestLoading = false);
    }
  }

  Future<void> _loadDiscover({bool more = false}) async {
    if (_discoverLoading) return;
    if (more && _discoverTotal > 0 && _discover.length >= _discoverTotal) return;
    setState(() => _discoverLoading = true);
    try {
      // 官方「發現」用的是最近更新的连载，不是固定推荐位，所以内容会一直变
      final res = await _api.comics(
        ordering: '-datetime_updated',
        limit: 21,
        offset: more ? _discover.length : 0,
      );
      final tags = _tags.isEmpty ? await _api.tags() : null;
      if (!mounted) return;
      setState(() {
        _discover = more ? [..._discover, ...res.list] : res.list;
        _discoverTotal = res.total;
        if (tags != null) _tags = tags;
        _discoverLoading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _discoverLoading = false);
    }
  }

  Future<void> _loadRanks({String? date}) async {
    final target = date ?? _rankDate;
    setState(() {
      _rankDate = target;
      _rankLoading = true;
    });
    try {
      final res = await _api.ranks(dateType: target);
      if (!mounted) return;
      setState(() {
        _ranks = res.list;
        _rankLoading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _rankLoading = false);
    }
  }

  /// 点顶部标签：切页 + 动画滑过去 + 缺数据就拉。
  void _onTabChanged(int index) {
    if (_tab == index) return;
    setState(() => _tab = index);
    _ensureLoaded(index);
    if (_pageController.hasClients) {
      _pageController.animateToPage(
        index,
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
      );
    }
  }

  /// 左右滑动切换：只更新状态，不反过来驱动 PageView（否则会抖动）。
  void _onPageSwiped(int index) {
    if (_tab == index) return;
    setState(() => _tab = index);
    _ensureLoaded(index);
  }

  void _ensureLoaded(int index) {
    if (index == 1 && _newest.isEmpty) _loadNewest();
    if (index == 2 && _discover.isEmpty) _loadDiscover();
    if (index == 3 && _ranks.isEmpty) _loadRanks();
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  void _openComic(Comic comic) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ComicDetailPage(
          pathWord: comic.pathWord,
          initialComic: comic,
        ),
      ),
    );
  }

  Future<void> _refreshCurrent() async {
    switch (_tab) {
      case 1:
        await _loadNewest();
      case 2:
        await _loadDiscover();
      case 3:
        await _loadRanks();
      default:
        await _loadHome(force: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: CopyStyle.pageBg(context),
      body: Column(
        children: [
          _CopyHeader(
            tabIndex: _tab,
            tabTitles: _tabTitles,
            onTabChanged: _onTabChanged,
            // 搜索页用淡入过渡，别硬推一整页
            onSearchTap: () => Navigator.of(context).push(
              copyFadeRoute(const SearchPage()),
            ),
            onRankTap: () => _onTabChanged(3),
          ),
          Expanded(
            child: PageView(
              controller: _pageController,
              // 左右滑动切换四栏；iOS 惯性手感
              physics: const BouncingScrollPhysics(
                parent: AlwaysScrollableScrollPhysics(),
              ),
              onPageChanged: _onPageSwiped,
              children: [
                _page(0, _buildHome()),
                _page(1, _buildNewest()),
                _page(2, _buildDiscover()),
                _page(3, _buildRanking()),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// 每一栏各自带下拉刷新。
  Widget _page(int index, Widget child) {
    return RefreshIndicator(
      color: CopyStyle.brand,
      backgroundColor: CopyStyle.sectionBg(context),
      onRefresh: () async {
        if (index != _tab) return;
        await _refreshCurrent();
      },
      child: child,
    );
  }

  Widget _buildHome() {
    if (_loading) return const _CopyLoadingView();
    final home = _home;
    if (home == null) {
      return ListView(
        children: [
          CopyErrorHint(
            message: '首頁加載失敗：$_error\n如果一直失敗，請到 我的 → 固定線路 換一條線路',
            onRetry: () => _loadHome(force: true),
          ),
        ],
      );
    }

    return CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        if (home.banners.isNotEmpty)
          SliverToBoxAdapter(
            child: _CopyBannerCarousel(
              // 首页横幅只露出最后 10 条
              items: home.banners.length > 10
                  ? home.banners.sublist(home.banners.length - 10)
                  : home.banners,
              onTap: (comic) {
                if (comic != null) _openComic(comic);
              },
            ),
          ),
        if (home.recComics.isNotEmpty) ...[
          SliverToBoxAdapter(child: _sectionHeader('漫畫推薦')),
          _grid(home.recComics, 'home-rec'),
          SliverToBoxAdapter(
            child: Container(
              color: CopyStyle.sectionBg(context),
              padding: const EdgeInsets.fromLTRB(
                CopyStyle.hPad,
                10,
                CopyStyle.hPad,
                6,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: CopyOutlineButton(
                      icon: Icons.menu,
                      label: '更多',
                      onTap: () => _openList(ComicListKind.recommend),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: CopyOutlineButton(
                      icon: Icons.refresh,
                      label: '換一批',
                      onTap: () => _loadHome(force: true),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
        if (home.topics.isNotEmpty) ...[
          SliverToBoxAdapter(child: _sectionHeader('專題系列')),
          SliverToBoxAdapter(child: _CopyTopicStrip(items: home.topics)),
        ],
        if (home.rankDayComics.isNotEmpty) ...[
          SliverToBoxAdapter(child: _sectionHeader('熱門排行榜')),
          _grid(home.rankDayComics, 'home-rank'),
        ],
        if (_newest.isNotEmpty) ...[
          SliverToBoxAdapter(child: _sectionHeader('新上架')),
          _grid(_newest.take(9).toList(), 'home-newest'),
        ],
        SliverToBoxAdapter(
          child: SizedBox(
            height: 16 + MediaQuery.of(context).padding.bottom,
          ),
        ),
      ],
    );
  }

  void _openList(ComicListKind kind) {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => ComicListPage(kind: kind)),
    );
  }

  Widget _buildNewest() {
    if (_newest.isEmpty && _newestLoading) return const _CopyLoadingView();
    if (_newest.isEmpty) {
      return ListView(
        children: const [CopyEmptyHint(text: '暂无新上架数据')],
      );
    }
    return LoadMoreListener(
      // 滑到底再往上带一下 = 点一次「載入更多」
      enabled: !_newestLoading && _newest.length < _newestTotal,
      onLoadMore: () => _loadNewest(more: true),
      child: CustomScrollView(
        physics: const BouncingScrollPhysics(
          parent: AlwaysScrollableScrollPhysics(),
        ),
        slivers: [
        SliverToBoxAdapter(child: _sectionHeader('全新上架', showMore: false)),
        _grid(_newest, 'newest'),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 14),
            child: Center(
              child: _newest.length < _newestTotal
                  ? TextButton(
                      onPressed: _newestLoading
                          ? null
                          : () => _loadNewest(more: true),
                      child: Text(_newestLoading ? '载入中…' : '載入更多'),
                    )
                  : Text(
                      '已经到底了',
                      style: TextStyle(
                        fontSize: 12,
                        color: CopyStyle.subColor(context),
                      ),
                    ),
            ),
          ),
        ),
        const SliverToBoxAdapter(child: SizedBox(height: 24)),
        ],
      ),
    );
  }

  Widget _buildDiscover() {
    if (_discover.isEmpty && _discoverLoading) return const _CopyLoadingView();
    if (_discover.isEmpty) {
      return ListView(children: const [CopyEmptyHint(text: '暂无更新的漫画')]);
    }
    return LoadMoreListener(
      enabled: !_discoverLoading && _discover.length < _discoverTotal,
      onLoadMore: () => _loadDiscover(more: true),
      child: CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        if (_tags.isNotEmpty)
          SliverToBoxAdapter(
            child: Container(
              color: CopyStyle.sectionBg(context),
              padding: const EdgeInsets.fromLTRB(
                CopyStyle.hPad,
                10,
                CopyStyle.hPad,
                6,
              ),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final tag in _visibleTags)
                    GestureDetector(
                      onTap: () => _openThemeList(tag),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: CopyStyle.chipBg(context),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Text(
                          tag.name,
                          style: TextStyle(
                            fontSize: 12,
                            color: CopyStyle.titleColor(context),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        SliverToBoxAdapter(
          child: _sectionHeader('連載中更新', showMore: false),
        ),
        _grid(_discover, 'discover'),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 14),
            child: Center(
              child: _discover.length < _discoverTotal
                  ? TextButton(
                      onPressed: _discoverLoading
                          ? null
                          : () => _loadDiscover(more: true),
                      child: Text(_discoverLoading ? '載入中…' : '載入更多'),
                    )
                  : Text(
                      '已经到底了',
                      style: TextStyle(
                        fontSize: 12,
                        color: CopyStyle.subColor(context),
                      ),
                    ),
            ),
          ),
        ),
        const SliverToBoxAdapter(child: SizedBox(height: 24)),
        ],
      ),
    );
  }

  void _openThemeList(ComicTheme theme) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ComicListPage(
          kind: ComicListKind.theme,
          theme: theme.pathWord,
          title: theme.name,
        ),
      ),
    );
  }

  Widget _buildRanking() {
    return CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        SliverToBoxAdapter(
          child: Container(
            color: CopyStyle.sectionBg(context),
            padding: const EdgeInsets.symmetric(horizontal: CopyStyle.hPad),
            child: Row(
              children: [
                for (final entry in const [
                  ('day', '日榜'),
                  ('week', '週榜'),
                  ('month', '月榜'),
                ])
                  Padding(
                    padding: const EdgeInsets.only(right: 20),
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => _loadRanks(date: entry.$1),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              entry.$2,
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: _rankDate == entry.$1
                                    ? FontWeight.w700
                                    : FontWeight.w400,
                                color: _rankDate == entry.$1
                                    ? CopyStyle.brandDeep
                                    : CopyStyle.subColor(context),
                              ),
                            ),
                            const SizedBox(height: 4),
                            Container(
                              width: 20,
                              height: 2,
                              color: _rankDate == entry.$1
                                  ? CopyStyle.brand
                                  : Colors.transparent,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (_rankLoading && _ranks.isEmpty)
          const SliverToBoxAdapter(child: _CopyLoadingView())
        else if (_ranks.isEmpty)
          const SliverToBoxAdapter(child: CopyEmptyHint(text: '榜单暂无数据'))
        else
          SliverList(
            delegate: SliverChildBuilderDelegate(
              (_, i) => _RankRow(
                index: i,
                comic: _ranks[i],
                onTap: () => _openComic(_ranks[i]),
              ),
              childCount: _ranks.length,
            ),
          ),
        const SliverToBoxAdapter(child: SizedBox(height: 24)),
      ],
    );
  }

  Widget _sectionHeader(String title, {bool showMore = true}) {
    return Container(
      color: CopyStyle.sectionBg(context),
      child: CopySectionHeader(
        title: title,
        onMore: showMore ? () => _openList(ComicListKind.recommend) : null,
      ),
    );
  }

  Widget _grid(List<Comic> items, String scope) {
    return SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: CopyStyle.hPad),
      sliver: SliverGrid(
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 3,
          mainAxisSpacing: CopyStyle.gridGap,
          crossAxisSpacing: CopyStyle.gridGap,
          childAspectRatio: 0.56,
        ),
        delegate: SliverChildBuilderDelegate(
          (_, i) => CopyComicTile(
            key: ValueKey('$scope-${items[i].pathWord}'),
            comic: items[i],
            onTap: () => _openComic(items[i]),
          ),
          childCount: items.length,
        ),
      ),
    );
  }
}

// ────────────────────────────────────────────────────────────────────
// 顶栏
// ────────────────────────────────────────────────────────────────────

class _CopyHeader extends StatelessWidget {
  const _CopyHeader({
    required this.tabIndex,
    required this.tabTitles,
    required this.onTabChanged,
    required this.onSearchTap,
    required this.onRankTap,
  });

  final int tabIndex;
  final List<String> tabTitles;
  final ValueChanged<int> onTabChanged;
  final VoidCallback onSearchTap;
  final VoidCallback onRankTap;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(gradient: CopyStyle.headerGradient),
      padding: EdgeInsets.only(top: MediaQuery.of(context).padding.top),
      child: Column(
        children: [
          SizedBox(
            height: 50,
            child: Row(
              children: [
                const SizedBox(width: CopyStyle.hPad),
                const _CopyLogo(),
                const SizedBox(width: 10),
                Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: onSearchTap,
                    child: Container(
                      height: 32,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.92),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.search,
                            size: 17,
                            color: CopyStyle.brandDeep.withValues(alpha: 0.8),
                          ),
                          const SizedBox(width: 5),
                          Text(
                            '搜索漫畫、作者',
                            style: TextStyle(
                              fontSize: 12,
                              color: Colors.black.withValues(alpha: 0.32),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                IconButton(
                  tooltip: '排行',
                  onPressed: onRankTap,
                  icon: const Icon(
                    Icons.leaderboard_outlined,
                    size: 21,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(width: 2),
              ],
            ),
          ),
          SizedBox(
            height: 38,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final tabWidth = constraints.maxWidth / tabTitles.length;
                const barWidth = 22.0;
                return Stack(
                  children: [
                    Row(
                      children: [
                        for (var i = 0; i < tabTitles.length; i++)
                          _HeaderTab(
                            title: tabTitles[i],
                            selected: i == tabIndex,
                            onTap: () => onTabChanged(i),
                          ),
                      ],
                    ),
                    // 跟手的小白条：切 Tab 时横向滑动过去，而不是直接跳
                    AnimatedPositioned(
                      duration: const Duration(milliseconds: 240),
                      curve: Curves.easeOutCubic,
                      bottom: 4,
                      left:
                          tabWidth * tabIndex + (tabWidth - barWidth) / 2,
                      child: Container(
                        width: barWidth,
                        height: 2.5,
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _CopyLogo extends StatelessWidget {
  const _CopyLogo();

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        const Text(
          '拷貝漫畫',
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w800,
            color: Colors.white,
            letterSpacing: 0.5,
          ),
        ),
        const SizedBox(width: 4),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 1),
          decoration: BoxDecoration(
            color: CopyStyle.redTag,
            borderRadius: BorderRadius.circular(2),
          ),
          child: const Text(
            'NEW',
            style: TextStyle(
              fontSize: 8,
              fontWeight: FontWeight.w700,
              color: Colors.white,
              height: 1.3,
            ),
          ),
        ),
      ],
    );
  }
}

class _HeaderTab extends StatelessWidget {
  const _HeaderTab({
    required this.title,
    required this.selected,
    required this.onTap,
  });

  final String title;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            Text(
              title,
              style: TextStyle(
                fontSize: 15,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w400,
                color: selected
                    ? Colors.white
                    : Colors.white.withValues(alpha: 0.82),
              ),
            ),
            const SizedBox(height: 6),
            // 指示条统一由顶栏的滑动指示器绘制，这里只占位
            const SizedBox(width: 22, height: 2.5),
            const SizedBox(height: 4),
          ],
        ),
      ),
    );
  }
}

// ────────────────────────────────────────────────────────────────────
// 轮播横幅
// ────────────────────────────────────────────────────────────────────

class _CopyBannerCarousel extends StatefulWidget {
  const _CopyBannerCarousel({required this.items, required this.onTap});

  final List<MangaBanner> items;
  final void Function(Comic?) onTap;

  @override
  State<_CopyBannerCarousel> createState() => _CopyBannerCarouselState();
}

class _CopyBannerCarouselState extends State<_CopyBannerCarousel> {
  final _controller = PageController();
  Timer? _timer;
  int _index = 0;

  @override
  void initState() {
    super.initState();
    if (widget.items.length > 1) {
      _timer = Timer.periodic(const Duration(seconds: 5), (_) {
        if (!mounted || !_controller.hasClients) return;
        _controller.animateToPage(
          (_index + 1) % widget.items.length,
          duration: const Duration(milliseconds: 400),
          curve: Curves.easeOut,
        );
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.of(context).size.width;
    final height = math.min(width * 0.52, 200.0);
    return SizedBox(
      height: height,
      child: Stack(
        children: [
          PageView.builder(
            controller: _controller,
            itemCount: widget.items.length,
            onPageChanged: (i) => setState(() => _index = i),
            itemBuilder: (_, i) {
              final banner = widget.items[i];
              return GestureDetector(
                onTap: () => widget.onTap(banner.comic),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    CopyCover(url: banner.cover, radius: 0),
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: Container(
                        padding: const EdgeInsets.fromLTRB(12, 24, 12, 22),
                        decoration: const BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [Colors.transparent, Colors.black54],
                          ),
                        ),
                        child: Text(
                          banner.brief,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 13,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
          if (widget.items.length > 1)
            Positioned(
              bottom: 7,
              left: 0,
              right: 0,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (var i = 0; i < widget.items.length; i++)
                    Container(
                      width: i == _index ? 12 : 5,
                      height: 4,
                      margin: const EdgeInsets.symmetric(horizontal: 2),
                      decoration: BoxDecoration(
                        color: i == _index
                            ? Colors.white
                            : Colors.white.withValues(alpha: 0.55),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

// ────────────────────────────────────────────────────────────────────
// 专题 / 榜单 / 加载态
// ────────────────────────────────────────────────────────────────────

class _CopyTopicStrip extends StatelessWidget {
  const _CopyTopicStrip({required this.items});

  final List<MangaTopic> items;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: CopyStyle.sectionBg(context),
      height: 96,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(
          CopyStyle.hPad,
          0,
          CopyStyle.hPad,
          10,
        ),
        itemCount: items.length,
        separatorBuilder: (_, _) => const SizedBox(width: 10),
        itemBuilder: (_, i) {
          final topic = items[i];
          return SizedBox(
            width: 210,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: CopyCover(url: topic.cover, radius: 3)),
                const SizedBox(height: 4),
                Text(
                  topic.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: CopyStyle.titleColor(context),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _RankRow extends StatelessWidget {
  const _RankRow({
    required this.index,
    required this.comic,
    required this.onTap,
  });

  final int index;
  final Comic comic;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final rankColor = switch (index) {
      0 => CopyStyle.rankGold,
      1 => const Color(0xFFFF7043),
      2 => const Color(0xFF42A5F5),
      _ => CopyStyle.subColor(context),
    };
    return InkWell(
      onTap: onTap,
      child: Container(
        color: CopyStyle.sectionBg(context),
        padding: const EdgeInsets.symmetric(
          horizontal: CopyStyle.hPad,
          vertical: 8,
        ),
        child: Row(
          children: [
            SizedBox(
              width: 26,
              child: Text(
                '${index + 1}',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                  fontStyle: FontStyle.italic,
                  color: rankColor,
                ),
              ),
            ),
            SizedBox(
              width: 58,
              height: 58 / CopyStyle.coverAspect,
              child: CopyCover(url: comic.cover),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    comic.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: CopyStyle.titleColor(context),
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    comic.authorText,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: CopyStyle.subColor(context),
                    ),
                  ),
                  const SizedBox(height: 3),
                  Row(
                    children: [
                      const Icon(
                        Icons.local_fire_department,
                        size: 12,
                        color: CopyStyle.fire,
                      ),
                      const SizedBox(width: 2),
                      Text(
                        copyFormatPopular(comic.popular),
                        style: const TextStyle(
                          fontSize: 11,
                          color: CopyStyle.fire,
                        ),
                      ),
                      if (comic.lastChapterName != null) ...[
                        const SizedBox(width: 10),
                        Flexible(
                          child: Text(
                            comic.lastChapterName!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              color: CopyStyle.subColor(context),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CopyLoadingView extends StatelessWidget {
  const _CopyLoadingView();

  @override
  Widget build(BuildContext context) {
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(CopyStyle.hPad),
      children: [
        const CopyShimmerBox(height: 160),
        const SizedBox(height: 16),
        Row(
          children: [
            for (var i = 0; i < 3; i++) ...[
              if (i > 0) const SizedBox(width: CopyStyle.gridGap),
              const Expanded(child: CopyShimmerBox(height: 150)),
            ],
          ],
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            for (var i = 0; i < 3; i++) ...[
              if (i > 0) const SizedBox(width: CopyStyle.gridGap),
              const Expanded(child: CopyShimmerBox(height: 150)),
            ],
          ],
        ),
      ],
    );
  }
}
