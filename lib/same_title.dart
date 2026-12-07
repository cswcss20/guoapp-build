import 'dart:async';

import 'models.dart';
import 'zh_script.dart';

/// 跨模組同名劇集：用當前詳情頁劇名去問其他已安裝短劇模組嘅搜尋，
/// 正規化比對後列出同名劇。泛用邏輯，唔寫死任何模組 id。
///
/// 配對門檻：正規化後完全相同先算同名（可信度 1.0）；只差一個通用
/// 後綴（例如「（全集）」「（短剧）」）算 0.85。低過 0.85 唔列，
/// 同名唔同劇／改編版／第 X 季唔會誤列（季數後綴唔係通用後綴）。
///
/// 快取：同一套劇 30 分鐘內唔重查（[sameTitleCacheTtl]），過期自動
/// 重查；快取只放記憶體，app 重開即失效，唔會顯示隔夜舊集數。

const sameTitleCacheTtl = Duration(minutes: 30);

/// 單一模組搜尋逾時：個別模組慢／出錯唔阻住其他模組同詳情頁本身。
const _perSourceTimeout = Duration(seconds: 8);

/// 列出嘅最低可信度。
const _minConfidence = 0.85;

/// 括號通用後綴：剝走呢啲字眼後相同先算次級配對。季數／部數／
/// 「重制版」等後綴唔喺度，唔會誤當同名。
const _genericSuffixWords = [
  '短劇',
  '全集',
  '合集',
  '完整版',
  '免費版',
  '高清',
  '獨播',
  '熱播',
  '大結局',
];

/// 劇名正規化：繁簡統一轉繁體、全形轉半形、去標點去空格、英文轉小寫。
/// 只用嚟做比對 key，唔用嚟顯示。
String normalizeDramaTitle(String title) {
  var text = zhCanonical(title);
  final buffer = StringBuffer();
  for (var i = 0; i < text.length; i++) {
    var code = text.codeUnitAt(i);
    if (code == 0x3000) {
      code = 0x20; // 全形空格
    } else if (code >= 0xFF01 && code <= 0xFF5E) {
      code -= 0xFEE0; // 全形 ASCII
    }
    buffer.writeCharCode(code);
  }
  text = buffer.toString().toLowerCase();
  // 只留字母、數字同 CJK：標點（包括《》「」等）、空格、符號全部去掉。
  return text.replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), '');
}

/// 剝走尾部括號通用後綴後嘅正規化 key；冇通用後綴回 null。
String? _genericStrippedKey(String title) {
  var text = title.trim();
  var stripped = false;
  while (true) {
    final match = RegExp(
      r'[（(【\[][^（）()【】\[\]]*[）)】\]]\s*$',
    ).firstMatch(text);
    if (match == null) break;
    final inner = zhCanonical(match.group(0)!);
    if (!_genericSuffixWords.any(inner.contains)) break;
    text = text.substring(0, match.start).trim();
    stripped = true;
  }
  if (!stripped) return null;
  final key = normalizeDramaTitle(text);
  return key.isEmpty ? null : key;
}

/// 兩劇名係咪同名：1.0 完全相同；0.85 只差通用括號後綴；否則 0。
/// 過短標題（少於 2 字）唔配對，免單位字撞名。
double matchConfidence(String queryTitle, String candidateTitle) {
  final query = normalizeDramaTitle(queryTitle);
  final candidate = normalizeDramaTitle(candidateTitle);
  if (query.length < 2 || candidate.length < 2) return 0;
  if (query == candidate) return 1.0;
  final queryStripped = _genericStrippedKey(queryTitle);
  final candidateStripped = _genericStrippedKey(candidateTitle);
  if (queryStripped != null &&
      (queryStripped == candidate || queryStripped == candidateStripped)) {
    return 0.85;
  }
  if (candidateStripped != null && candidateStripped == query) return 0.85;
  return 0;
}

class SameTitleMatch {
  const SameTitleMatch({
    required this.source,
    required this.drama,
    required this.confidence,
  });
  final SourceSite source;
  final Drama drama;
  final double confidence;
}

/// 一輪同名查詢結果連檢查時間：[fetchedAt] 係搜到呢批結果嘅時間，
/// 介面用佢顯示「更新於 X 分鐘前」；[isStale] 過咗 TTL 就要重查。
class SameTitleSnapshot {
  const SameTitleSnapshot({
    required this.matches,
    required this.fetchedAt,
    this.fromCache = false,
  });
  final List<SameTitleMatch> matches;
  final DateTime fetchedAt;
  final bool fromCache;
  bool get isStale =>
      DateTime.now().difference(fetchedAt) >= sameTitleCacheTtl;
  Duration get age => DateTime.now().difference(fetchedAt);
}

/// 「X 分鐘前更新」之類嘅新鮮度文字（簡體原文，呼叫方用 zh() 跟繁簡）。
String sameTitleAgeText(DateTime fetchedAt) {
  final age = DateTime.now().difference(fetchedAt);
  if (age < const Duration(minutes: 1)) return '刚刚更新';
  if (age < const Duration(hours: 1)) return '更新于 ${age.inMinutes} 分钟前';
  if (age < const Duration(days: 1)) return '更新于 ${age.inHours} 小时前';
  return '更新于 ${age.inDays} 天前';
}

/// 單一模組搜尋：回該模組搜尋劇名嘅第一頁。
typedef SameTitleSearch = Future<CatalogPage> Function(
  String sourceId,
  String query,
);

class SameTitleFinder {
  static final _cache = <String, SameTitleSnapshot>{};

  static void clearCache() => _cache.clear();

  static String cacheKey(String title, List<SourceSite> sources) {
    final ids = sources.map((site) => site.id).toList()..sort();
    return '${normalizeDramaTitle(title)}|${ids.join(',')}';
  }

  /// 查同名劇：新鮮快取直接用；過期／冇快取就並行問各模組；
  /// [force] 跳過快取即查。個別模組出錯／逾時只跳過該模組。
  Future<SameTitleSnapshot> find({
    required String title,
    required List<SourceSite> sources,
    required SameTitleSearch search,
    bool force = false,
  }) async {
    final key = cacheKey(title, sources);
    if (!force) {
      final hit = _cache[key];
      if (hit != null && !hit.isStale) {
        return SameTitleSnapshot(
          matches: hit.matches,
          fetchedAt: hit.fetchedAt,
          fromCache: true,
        );
      }
    }
    final fresh = await _fetch(
      title: title,
      sources: sources,
      search: search,
    );
    _cache[key] = fresh;
    return fresh;
  }

  Future<SameTitleSnapshot> _fetch({
    required String title,
    required List<SourceSite> sources,
    required SameTitleSearch search,
  }) async {
    final query = title.trim();
    if (query.isEmpty || sources.isEmpty) {
      return SameTitleSnapshot(matches: const [], fetchedAt: DateTime.now());
    }
    final results = await Future.wait(
      sources.map((source) async {
        try {
          final page = await search(
            source.id,
            query,
          ).timeout(_perSourceTimeout);
          SameTitleMatch? best;
          for (final item in page.items) {
            if (item.source != source.id) continue;
            final confidence = matchConfidence(query, item.title);
            if (confidence < _minConfidence) continue;
            if (best == null ||
                confidence > best.confidence ||
                (confidence == best.confidence &&
                    item.episodes > best.drama.episodes)) {
              best = SameTitleMatch(
                source: source,
                drama: item,
                confidence: confidence,
              );
            }
          }
          return best;
        } catch (_) {
          return null;
        }
      }),
    );
    return SameTitleSnapshot(
      matches: [for (final match in results) if (match != null) match],
      fetchedAt: DateTime.now(),
    );
  }
}
