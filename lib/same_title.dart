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
///
/// 漸進式顯示：搜尋結果只帶劇名，集數要逐個命中結果開詳情頁先數到，
/// 所以先出劇名、集數背景逐個補，補到邊顯示邊，唔等齊先出。

const sameTitleCacheTtl = Duration(minutes: 30);

/// 單一模組搜尋逾時：個別模組慢／出錯唔阻住其他模組同詳情頁本身。
const _perSourceTimeout = Duration(seconds: 8);

/// 單一命中結果開詳情頁數集數嘅逾時（背景補集數用）。
const _perDetailTimeout = Duration(seconds: 15);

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
    this.episodeCount,
  });
  final SourceSite source;
  final Drama drama;
  final double confidence;

  /// 經詳情頁數出嚟嘅集數（背景逐個補）；null 表示未查到。
  final int? episodeCount;

  /// 已知集數：詳情數出嚟嘅優先，否則用搜尋結果自帶嘅（有啲模組有）。
  int? get knownEpisodes {
    if (episodeCount != null && episodeCount! > 0) return episodeCount;
    return drama.episodes > 0 ? drama.episodes : null;
  }

  bool get hasEpisodeCount => knownEpisodes != null;

  SameTitleMatch copyWith({int? episodeCount}) => SameTitleMatch(
    source: source,
    drama: drama,
    confidence: confidence,
    episodeCount: episodeCount ?? this.episodeCount,
  );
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

/// 單一命中結果開詳情頁攞集數：回詳情，集清單長度即最新集數
///（清單為空時用詳情 drama.episodes 頂替）。
typedef SameTitleDetail = Future<DramaDetail> Function(Drama drama);

class SameTitleFinder {
  static final _cache = <String, SameTitleSnapshot>{};

  static void clearCache() => _cache.clear();

  static String cacheKey(String title, List<SourceSite> sources) {
    final ids = sources.map((site) => site.id).toList()..sort();
    return '${normalizeDramaTitle(title)}|${ids.join(',')}';
  }

  /// 查同名劇：新鮮快取直接用；過期／冇快取就並行問各模組；
  /// [force] 跳過快取即查。個別模組出錯／逾時只跳過該模組。
  ///
  /// 漸進式：[onProgress] 喺搜尋階段完成時先回一次（只有劇名），
  /// 之後每補到一個集數再回一次；[find] 本身等齊晒先 return。
  /// 有 [detail] 先補集數；冇就只出劇名。
  Future<SameTitleSnapshot> find({
    required String title,
    required List<SourceSite> sources,
    required SameTitleSearch search,
    SameTitleDetail? detail,
    void Function(SameTitleSnapshot snapshot)? onProgress,
    bool force = false,
  }) async {
    final key = cacheKey(title, sources);
    if (!force) {
      final hit = _cache[key];
      if (hit != null && !hit.isStale) {
        final cached = SameTitleSnapshot(
          matches: hit.matches,
          fetchedAt: hit.fetchedAt,
          fromCache: true,
        );
        if (detail == null ||
            hit.matches.every((match) => match.hasEpisodeCount)) {
          return cached;
        }
        // 快取有劇名但未有集數：即刻回舊結果，背景補集數。
        onProgress?.call(cached);
        return _fillCounts(key, cached, detail, onProgress);
      }
    }
    final searched = await _fetch(
      title: title,
      sources: sources,
      search: search,
    );
    _cache[key] = searched;
    onProgress?.call(searched);
    if (detail == null) return searched;
    return _fillCounts(key, searched, detail, onProgress);
  }

  /// 背景逐個補集數：每個命中結果開一次詳情頁數集數，補到一個
  /// 就更新快取並經 [onProgress] 回一次，等介面逐項顯示。
  /// 個別詳情出錯／逾時只留低該項「集數未知」，唔阻其他項。
  Future<SameTitleSnapshot> _fillCounts(
    String key,
    SameTitleSnapshot snapshot,
    SameTitleDetail detail,
    void Function(SameTitleSnapshot snapshot)? onProgress,
  ) async {
    var current = snapshot;
    final pending = [
      for (var i = 0; i < current.matches.length; i++)
        if (!current.matches[i].hasEpisodeCount) i,
    ];
    if (pending.isEmpty) return current;
    await Future.wait(
      pending.map((index) async {
        try {
          final detailResult = await detail(
            current.matches[index].drama,
          ).timeout(_perDetailTimeout);
          final count = detailResult.episodes.isNotEmpty
              ? detailResult.episodes.length
              : detailResult.drama.episodes > 0
              ? detailResult.drama.episodes
              : null;
          if (count == null || count <= 0) return;
          final next = [...current.matches]
            ..[index] = current.matches[index].copyWith(
              episodeCount: count,
            );
          current = SameTitleSnapshot(
            matches: next,
            fetchedAt: current.fetchedAt,
          );
          _cache[key] = current;
          onProgress?.call(current);
        } catch (_) {}
      }),
    );
    return current;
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
