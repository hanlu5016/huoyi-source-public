// 挂载库浏览页（2026-11-29 挂载库批）：分类条＋封面标题
// 卡网格。数据只来自挂载库读取器的四样（分类/标题/封面/
// 播放链接），叠加覆盖层里已修过的字段（标题/封面替换值
// 优先）。点卡进详情页（播放与补全都在详情页）。与女优库
// 严格分开：不进演员库名单/分类/搜索，标题明写「挂载库」。

import 'dart:async';

import 'package:flutter/material.dart';

import '../core_bridge.dart';
import '../local_store.dart';
import 'mounted_library.dart';
import 'mounted_library_detail_page.dart';

typedef MountedReaderOpener =
    Future<MountedOpenResult> Function(String path);

class MountedLibraryPage extends StatefulWidget {
  const MountedLibraryPage({
    super.key,
    required this.entry,
    required this.repository,
    required this.store,
    this.readerOpener,
    this.overlayStore,
    this.openTimeout = const Duration(seconds: 25),
    this.pageTimeout = const Duration(seconds: 25),
    this.categoriesTimeout = const Duration(seconds: 30),
  });

  final MountedLibraryEntry entry;
  final AppRepository repository;
  final LocalStore store;

  // —— 测试注入口 ——
  final MountedReaderOpener? readerOpener;
  final MountedOverlayStore? overlayStore;

  /// 首屏各段的等待上限：大库在慢存储上全表扫可能很久，
  /// 到点就给中文原因＋重试，不许无限转圈（2026-11-30
  /// 真机实报：全球丽影库打开永远转圈）。
  final Duration openTimeout;
  final Duration pageTimeout;
  final Duration categoriesTimeout;

  @override
  State<MountedLibraryPage> createState() => _MountedLibraryPageState();
}

class _MountedLibraryPageState extends State<MountedLibraryPage> {
  static const _pageSize = 60;

  MountedLibraryReader? _reader;
  String? _error;
  bool _loading = true;
  List<({String name, int count})> _categories = const [];
  String? _selectedCategory;
  List<MountedLibraryItem> _items = const [];
  Map<String, MountedRowOverlay> _overlays = const {};
  bool _loadingMore = false;
  bool _hasMore = true;
  final ScrollController _scrollController = ScrollController();

  MountedOverlayStore get _overlayStore =>
      widget.overlayStore ?? MountedOverlayStore.instance;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    unawaited(_open());
  }

  @override
  void dispose() {
    _scrollController.dispose();
    unawaited(_reader?.close() ?? Future<void>.value());
    super.dispose();
  }

  Future<void> _open() async {
    final previous = _reader;
    _reader = null;
    if (previous != null) unawaited(previous.close());
    setState(() {
      _loading = true;
      _error = null;
      _categories = const [];
      _selectedCategory = null;
      _items = const [];
      _hasMore = true;
    });
    final opener = widget.readerOpener ?? MountedLibraryReader.open;
    MountedOpenResult result;
    try {
      result = await opener(widget.entry.path).timeout(widget.openTimeout);
    } on TimeoutException {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '这个数据库比较大，打开超时了。可以重试一次；'
            '如果反复超时，这个库可能太大了，暂时读不了。';
      });
      return;
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '这个数据库打开时出了点问题，可以重试一次。';
      });
      return;
    }
    if (!mounted) {
      // 页面已经退出了：刚打开的库没人用，随手关掉不漏句柄。
      if (result.isOk) unawaited(result.reader!.close());
      return;
    }
    if (!result.isOk) {
      setState(() {
        _loading = false;
        _error = result.error ?? '这个数据库读不出来';
      });
      return;
    }
    _reader = result.reader;
    final overlays = await _overlayStore.forMount(widget.entry.path);
    if (!mounted) return;
    setState(() {
      _overlays = overlays;
      _loading = false;
    });
    // 首屏只等第一页作品：分类统计（全表分组，大库上可能
    // 很久）挪到画出之后异步补，好了自己出现，不挡浏览。
    try {
      await _loadPage(reset: true).timeout(widget.pageTimeout);
    } on TimeoutException {
      if (!mounted) return;
      setState(() {
        _error = '这个数据库比较大，作品列表读取超时了。可以重试一次。';
      });
      return;
    }
    if (!mounted) return;
    unawaited(_loadCategories());
  }

  Future<void> _loadCategories() async {
    final reader = _reader;
    if (reader == null) return;
    try {
      final categories = await reader
          .categories()
          .timeout(widget.categoriesTimeout);
      if (!mounted) return;
      setState(() {
        _categories = categories;
      });
    } catch (_) {
      // 分类统计超时/失败：只留「全部」照常浏览，不报错。
    }
  }

  Future<void> _loadPage({required bool reset}) async {
    final reader = _reader;
    if (reader == null || _loadingMore) return;
    if (!reset && !_hasMore) return;
    _loadingMore = true;
    try {
      final rows = await reader.items(
        category: _selectedCategory,
        offset: reset ? 0 : _items.length,
        limit: _pageSize,
      );
      if (!mounted) return;
      final withOverlay = [
        for (final row in rows) row.withOverlay(_overlays[row.rowKey]),
      ];
      setState(() {
        _items = reset ? withOverlay : [..._items, ...withOverlay];
        _hasMore = rows.length >= _pageSize;
        // 首屏超时后数据姗姗来迟：既然出数了就撤掉超时提示。
        if (reset && withOverlay.isNotEmpty) _error = null;
      });
    } finally {
      _loadingMore = false;
    }
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final position = _scrollController.position;
    if (position.pixels >= position.maxScrollExtent - 480) {
      unawaited(_loadPage(reset: false));
    }
  }

  Future<void> _selectCategory(String? category) async {
    if (category == _selectedCategory) return;
    setState(() {
      _selectedCategory = category;
      _items = const [];
      _hasMore = true;
    });
    await _loadPage(reset: true);
  }

  Future<void> _openDetail(MountedLibraryItem item) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => MountedLibraryDetailPage(
          mountPath: widget.entry.path,
          mountName: widget.entry.name,
          item: item,
          repository: widget.repository,
          store: widget.store,
          overlayStore: widget.overlayStore,
        ),
      ),
    );
    if (!mounted) return;
    // 详情页可能刚修了标题/封面/链接：回页刷新覆盖层叠加。
    final overlays = await _overlayStore.forMount(widget.entry.path);
    if (!mounted) return;
    setState(() {
      _overlays = overlays;
      _items = [
        for (final row in _items) row.withOverlay(overlays[row.rowKey]),
      ];
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('挂载库 · ${widget.entry.name}')),
      body: _buildBody(context),
    );
  }

  Widget _buildBody(BuildContext context) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    final error = _error;
    if (error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(error, textAlign: TextAlign.center),
              const SizedBox(height: 16),
              OutlinedButton(
                onPressed: () => unawaited(_open()),
                child: const Text('重试'),
              ),
            ],
          ),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_categories.isNotEmpty)
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
            child: Row(
              children: [
                _categoryChip('全部', null),
                for (final category in _categories)
                  _categoryChip(
                    '${category.name} ${category.count}',
                    category.name,
                  ),
              ],
            ),
          ),
        Expanded(
          child: _items.isEmpty
              ? const Center(child: Text('这个分类下没有作品'))
              : GridView.builder(
                  controller: _scrollController,
                  padding: const EdgeInsets.all(12),
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 3,
                    mainAxisSpacing: 10,
                    crossAxisSpacing: 10,
                    childAspectRatio: 0.58,
                  ),
                  itemCount: _items.length,
                  itemBuilder: (context, index) {
                    final item = _items[index];
                    return _MountedWorkCard(
                      item: item,
                      onTap: () => unawaited(_openDetail(item)),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _categoryChip(String label, String? value) {
    final selected = _selectedCategory == value;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: ChoiceChip(
        label: Text(label),
        selected: selected,
        onSelected: (_) => unawaited(_selectCategory(value)),
      ),
    );
  }
}

class _MountedWorkCard extends StatelessWidget {
  const _MountedWorkCard({required this.item, required this.onTap});

  final MountedLibraryItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: SizedBox(
                width: double.infinity,
                child: MountedCoverImage(url: item.displayCover),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            item.displayTitle,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12, height: 1.25),
          ),
          if (item.category.isNotEmpty)
            Text(
              item.category,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11,
                color: Theme.of(context).colorScheme.outline,
              ),
            ),
        ],
      ),
    );
  }
}
