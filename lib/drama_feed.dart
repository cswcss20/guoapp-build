import 'package:flutter/foundation.dart';

import 'models.dart';

typedef PageLoader = Future<CatalogPage> Function(int page, bool force);

class DramaFeed extends ChangeNotifier {
  DramaFeed({required this.load, this.cached, this.cumulative = false});
  final PageLoader load;
  final Future<CatalogPage> Function()? cached;
  final bool cumulative;

  List<Drama> _items = const [];
  bool _loading = false;
  bool _loadingMore = false;
  bool _hasMore = false;
  String _error = '';
  int _next = 1;
  int _generation = 0;
  bool _disposed = false;

  List<Drama> get items => _items;
  bool get loading => _loading;
  bool get loadingMore => _loadingMore;
  bool get hasMore => _hasMore;
  String get error => _error;
  bool get canLoadMore =>
      _hasMore && !_loading && !_loadingMore && _error.isEmpty;

  Future<void> reload({bool force = false}) async {
    final generation = ++_generation;
    _loading = true;
    _loadingMore = false;
    _error = '';
    _notify();
    if (!force && cached != null) {
      try {
        final page = await cached!();
        if (generation != _generation) return;
        if (page.items.isNotEmpty) {
          _accept(page, more: false, requested: page.page);
          if (page.fresh && page.warning.isEmpty) {
            _loading = false;
            _notify();
            return;
          }
          _notify();
        }
      } catch (_) {}
    }
    await _fetch(generation, page: 1, force: force, more: false);
  }

  Future<void> loadMore() async {
    if (_loading || _loadingMore || !_hasMore) return;
    final generation = ++_generation;
    _loadingMore = true;
    _error = '';
    _notify();
    await _fetch(generation, page: _next, force: false, more: true);
  }

  /// 預取下一頁：碌到離底仲有約一屏半就預先 loadMore，等用戶碌到
  /// 底嗰陣下一頁已經返緊／返咗。loadMore 本身有 _loadingMore
  /// 守衛，唔會重複發請求。
  Future<void> prefetchMore() => loadMore();

  void update(Drama drama) {
    if (!_items.any((item) => item.id == drama.id)) return;
    _items = [
      for (final item in _items) item.id == drama.id ? item.merge(drama) : item,
    ];
    _notify();
  }

  /// 換分類/換源時內核會取消在途讀取，取消是內部競態的產物，
  /// 不該變成用戶可見的「context canceled」錯誤頁腳。
  static bool _cancelled(Object error) {
    final text = '$error'.toLowerCase();
    return text.contains('context canceled') ||
        text.contains('cancelled') ||
        text.contains('canceled') ||
        text.contains('取消');
  }

  Future<void> _fetch(
    int generation, {
    required int page,
    required bool force,
    required bool more,
  }) async {
    try {
      CatalogPage result;
      try {
        result = await load(page, force);
      } catch (error) {
        if (!_cancelled(error) || generation != _generation) rethrow;
        // 被取消：稍等自動重取一次（同 recommend_feed 的做法）。
        await Future<void>.delayed(const Duration(milliseconds: 300));
        if (generation != _generation) return;
        result = await load(page, force);
      }
      if (generation != _generation) return;
      _accept(result, more: more, requested: page);
    } catch (error) {
      if (generation != _generation) return;
      // 重取仍被取消：靜默收起（保留已有項目與 hasMore，捲動可再觸發），
      // 不出錯誤頁腳。
      _error = _cancelled(error) ? '' : error.toString();
    }
    _loading = _loadingMore = false;
    _notify();
  }

  void _accept(CatalogPage page, {required bool more, required int requested}) {
    if (cumulative || !more) {
      _items = page.items;
    } else {
      final known = {for (final item in _items) item.id};
      _items = [
        ..._items,
        for (final item in page.items)
          if (known.add(item.id)) item,
      ];
    }
    // warning 是取消措辭時同樣靜默：當成功頁處理，不出錯誤頁腳。
    final warning = _cancelled(page.warning) ? '' : page.warning;
    final failed = warning.isNotEmpty;
    _next = failed ? requested : page.page + 1;
    _hasMore = page.hasMore || failed;
    _error = warning;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    super.dispose();
  }
}
