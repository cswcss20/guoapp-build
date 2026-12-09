import 'package:flutter/foundation.dart';

import 'models.dart';

class CatalogUpdates extends ChangeNotifier {
  final _items = <String, Drama>{};
  final _coverRetries = <String, int>{};
  Drama? latest;

  Drama current(Drama drama) =>
      _items[drama.id] == null ? drama : drama.merge(_items[drama.id]!);

  int coverRevision(String id) => _coverRetries[id] ?? 0;

  void publish(Drama drama, {bool retryCover = false}) {
    final previous = _items[drama.id];
    latest = previous?.merge(drama) ?? drama;
    _items[drama.id] = latest!;
    if (retryCover) _coverRetries[drama.id] = coverRevision(drama.id) + 1;
    notifyListeners();
  }

  /// 模組安裝／更新／卸載嗰陣清走該站源嘅合併項目：舊版目錄／詳情
  /// 合併返嚟嘅集數／徽章唔可以留低，否則新目錄攞返嚟嘅 0 會被
  /// Drama.merge 當成「未知，保留舊值」（見 models.dart）。
  /// 封面重試次數唔郁：只影響封面版本號，唔帶集數／徽章。
  void clearSource(String source) {
    _items.removeWhere((_, drama) => drama.source == source);
    if (latest?.source == source) latest = null;
    notifyListeners();
  }
}
