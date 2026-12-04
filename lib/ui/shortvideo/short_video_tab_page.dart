import 'dart:async';

import 'package:flutter/material.dart';

import '../../core_bridge.dart';
import '../../drama_feed.dart';
import '../../local_store.dart';
import '../../models.dart';
import '../../source_catalog.dart';
import '../../zh_script.dart';
import '../app_scope.dart';
import '../modules/modules_page.dart';
import '../shell/app_shell.dart';
import '../widgets/focus_ring.dart';
import '../widgets/scroll_arrows.dart';
import '../widgets/status_view.dart';
import 'short_video_feed_page.dart';

/// 短視頻主標籤頁：取代舊「推薦」標籤，開豎屏 feed。
///
/// 來源純跟模組申報：已裝模組入面申報咗 shortVideo 嘅先會出現；
/// 18+ 開關關閉時成人短視頻源隱藏（同搜尋頁同一規則）。多個源
/// 時頂部有源切換 chips；冇任何短視頻模組時顯示空狀態引導去
/// 模組商店。每個源用自己第一個申報分類開 feed（冇分類就用
/// 內部空分類請求），feed 按源緩存，切源唔會由頭嚟過。
class ShortVideoTabPage extends StatefulWidget {
  const ShortVideoTabPage({super.key, required this.store});
  final LocalStore store;

  @override
  State<ShortVideoTabPage> createState() => _ShortVideoTabPageState();
}

class _ShortVideoTabPageState extends State<ShortVideoTabPage> {
  AppRepository? _repository;
  String _sourceId = '';

  /// 按源緩存嘅 feed（連同分類名），頁面 dispose 時一齊釋放。
  final _feeds = <String, ({DramaFeed feed, String categoryName})>{};
  final _loading = <String>{};
  final _failed = <String, String>{};

  List<SourceSite> get _sources => [
    for (final site in widget.store.exploreSources)
      if (site.shortVideo && (widget.store.showAdultContent || !site.adult))
        site,
  ];

  @override
  void initState() {
    super.initState();
    widget.store.addListener(_storeChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _repository ??= AppScope.of(context).repository;
    _ensureFeed();
  }

  @override
  void dispose() {
    widget.store.removeListener(_storeChanged);
    for (final entry in _feeds.values) {
      entry.feed.dispose();
    }
    _feeds.clear();
    super.dispose();
  }

  void _storeChanged() {
    if (!mounted) return;
    // 模組裝卸 / 18+ 開關變化都可能令當前源消失，重新對齊。
    _ensureFeed();
    setState(() {});
  }

  SourceSite? get _selected {
    final sources = _sources;
    if (sources.isEmpty) return null;
    return sources.where((site) => site.id == _sourceId).firstOrNull ??
        sources.first;
  }

  void _ensureFeed() {
    final repository = _repository;
    final source = _selected;
    if (repository == null || source == null) return;
    if (_feeds.containsKey(source.id) || _loading.contains(source.id)) {
      return;
    }
    _loading.add(source.id);
    unawaited(() async {
      try {
        final catalog = SourceCatalog(repository, source);
        await catalog.loadCategories();
        final category = catalog.categories.firstOrNull ?? CatalogCategory.all;
        final feed = DramaFeed(
          cached: () => catalog.cached(category),
          load: (page, force) =>
              catalog.fetch(category, page: page, force: force),
        );
        if (!mounted) {
          feed.dispose();
          return;
        }
        setState(() {
          _feeds[source.id] = (
            feed: feed,
            categoryName: category.id.isEmpty ? '' : category.name,
          );
          _failed.remove(source.id);
        });
      } catch (error) {
        if (mounted) setState(() => _failed[source.id] = '$error');
      } finally {
        _loading.remove(source.id);
      }
    }());
  }

  void _selectSource(SourceSite source) {
    if (source.id == _selected?.id) return;
    setState(() => _sourceId = source.id);
    _ensureFeed();
  }

  @override
  Widget build(BuildContext context) {
    final sources = _sources;
    if (sources.isEmpty) {
      return Scaffold(
        body: StatusView(
          title: zh('还没有短视频源'),
          message: zh('安装申報了短视频的模組后，就可以在这里刷竖屏短视频。'),
          icon: Icons.slow_motion_video_outlined,
          action: zh('去模組商店'),
          onAction: () =>
              openPage<void>(context, (_) => ModulesPage(store: widget.store)),
        ),
      );
    }
    final source = _selected!;
    final entry = _feeds[source.id];
    final error = _failed[source.id] ?? '';
    return Scaffold(
      backgroundColor: Colors.black,
      body: Column(
        children: [
          if (sources.length > 1) _sourceBar(sources, source),
          Expanded(
            child: entry != null
                ? ShortVideoFeedPage(
                    key: ValueKey('sv-tab|${source.id}'),
                    store: widget.store,
                    source: source,
                    feed: entry.feed,
                    categoryName: entry.categoryName,
                  )
                : error.isNotEmpty
                ? StatusView(
                    title: zh('短视频源暂时不可用'),
                    message: error,
                    icon: Icons.cloud_off_rounded,
                    action: zh('重试'),
                    onAction: () {
                      setState(() => _failed.remove(source.id));
                      _ensureFeed();
                    },
                  )
                : StatusView.loading(title: zh('正在加载短视频')),
          ),
        ],
      ),
    );
  }

  Widget _sourceBar(List<SourceSite> sources, SourceSite selected) {
    return SafeArea(
      bottom: false,
      child: SizedBox(
        height: 48,
        child: HorizontalScrollArrows(
          iconColor: Colors.white,
          builder: (context, controller) => ListView.separated(
          controller: controller,
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
          itemCount: sources.length,
          separatorBuilder: (_, _) => const SizedBox(width: 8),
          itemBuilder: (context, index) {
            final source = sources[index];
            final active = source.id == selected.id;
            return FocusRing(
              radius: 999,
              child: Material(
                color: active
                    ? Colors.white
                    : Colors.white.withValues(alpha: .14),
                shape: const StadiumBorder(),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => _selectSource(source),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Center(
                      child: Text(
                        zh(source.name),
                        style: TextStyle(
                          color: active ? Colors.black : Colors.white,
                          fontWeight:
                              active ? FontWeight.w700 : FontWeight.w500,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
          ),
        ),
      ),
    );
  }
}
