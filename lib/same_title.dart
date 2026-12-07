import 'dart:async';

import 'models.dart';
import 'zh_script.dart';

/// 跨模組同名劇集：用正規化後嘅標準劇名去問其他已安裝短劇模組嘅搜尋，
/// 正規化比對後列出同名劇。泛用邏輯，唔寫死任何模組 id。
///
/// 一致性（各模組入去見到同一批結果）靠兩點：
/// 1. 查詢字串統一：唔用當前詳情頁嘅原始劇名（各模組寫法唔同，
///    例如「（全集）」「（短剧）」後綴、繁簡唔同，查出嚟唔同），
///    改用 [searchQueryForTitle] 產出嘅標準搜尋名——剝走通用後綴、
///    統一轉簡體、保留空格標點先至送得去各站搜尋。正規化 key
///    （[normalizeDramaTitle]）去晒標點空格，只用嚟做比對，唔做查詢。
/// 2. 快取全域共用：key 只用正規化劇名，唔混入來源清單，唔同模組
///    入去命中同一個快取。快取存齊全部模組嘅結果（唔預先排除目前
///    模組），顯示嗰陣先按 [SameTitleFinder.find] 嘅 excludeSourceId
///    濾走目前模組，所以 A 頁見 {B..K}、B 頁見 {A,C..K}，其餘一致。
///    新裝模組會令快取視為未覆蓋而重查；停用／卸載咗嘅模組會由
///    顯示嗰陣濾走。
///
/// 配對門檻：正規化後完全相同先算同名（可信度 1.0）；只差一個通用
/// 後綴（例如「（全集）」「（短剧）」）算 0.85。低過 0.85 唔列，
/// 同名唔同劇／改編版／第 X 季唔會誤列（季數後綴唔係通用後綴）。
///
/// 快取：同一套劇 30 分鐘內唔重查（[sameTitleCacheTtl]），過期自動
/// 重查；快取只放記憶體，app 重開即失效，唔會顯示隔夜舊集數。
///
/// 集數只信詳情頁數出嚟嘅數：搜尋結果自帶嘅 episodes 係站方列表
/// 數字，有啲模組搵唔到就填 1（例如黃瓜短劇），唔可以頂替；
/// 詳情攞唔到就顯示「集數未知」，唔好用搜尋數字冒充。
///
/// 漸進式顯示：搜尋結果只帶劇名，集數要逐個命中結果開詳情頁先數到，
/// 所以先出劇名、集數背景逐個補，補到邊顯示邊，唔等齊先出。

const sameTitleCacheTtl = Duration(minutes: 30);

/// 單一模組搜尋逾時：個別模組慢／出錯唔阻住其他模組同詳情頁本身。
const _perSourceTimeout = Duration(seconds: 8);

/// 單一命中結果開詳情頁數集數嘅逾時（背景補集數用）。要長過模組
/// 嘅重試預算先至數到：例如黃瓜短劇詳情拉頁 3 次重試 × 22 秒，
/// 15 秒一定斬；Go 側模組呼叫上限 60 秒、Dart _call 詳情上限
/// 70 秒，呢度取 60 秒，等背景補集數同點入詳情頁嗰次睇齊。
const _perDetailTimeout = Duration(seconds: 60);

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

/// 剝走尾部通用後綴後嘅顯示用標題：尾部括號通用後綴（「（全集）」
/// 「[短剧]」等）、成對書名號包住成個標題（《XXX》）、尾部裸通用詞
/// （「XXX全集」冇括號嗰種寫法）都會剝走，循環剝到穩定為止。
/// 空格同標點保留——呢個係搜尋用嘅字串，唔係正規化 key。
/// 季數／部數／「重制版」等後綴唔喺通用詞表，唔會誤剝。
String _stripTrailingGenericSuffixes(String title) {
  var text = title.trim();
  while (true) {
    final before = text;
    final bracket = RegExp(
      r'[（(【\[][^（）()【】\[\]]*[）)】\]]\s*$',
    ).firstMatch(text);
    if (bracket != null) {
      final inner = zhCanonical(bracket.group(0)!);
      if (_genericSuffixWords.any(inner.contains)) {
        text = text.substring(0, bracket.start).trim();
      }
    }
    if (text.length >= 2) {
      const wrappers = {'《': '》', '「': '」', '『': '』', '“': '”'};
      final close = wrappers[text[0]];
      if (close != null && text.endsWith(close)) {
        text = text.substring(1, text.length - 1).trim();
      }
    }
    // 裸通用詞要按繁簡統一後比對（簡體「短剧」對傳統詞表「短劇」），
    // 兩種寫法字數相同，直接由尾部剝走同等字數就得。
    final canonicalTail = zhCanonical(text);
    for (final word in _genericSuffixWords) {
      if (canonicalTail.endsWith(word) &&
          normalizeDramaTitle(
                text.substring(0, text.length - word.length),
              ).length >=
              2) {
        text = text.substring(0, text.length - word.length).trim();
        break;
      }
    }
    if (text == before) break;
  }
  return text.replaceAll(RegExp(r'\s+'), ' ').trim();
}

/// 標準搜尋名：各模組入去查同一套劇都用同一個查詢字串。
/// 剝走通用後綴、統一轉簡體（短劇站絕大多數用簡體索引）、保留
/// 空格標點。唔好直接將 [normalizeDramaTitle] 嘅去標點 key 當
/// 查詢送出——各站搜尋認唔到冇空格標點嘅字串。剝完剩低唔夠
/// 兩個字時退回原始標題，免查個空字串／單位字。
String searchQueryForTitle(String title) {
  final stripped = _stripTrailingGenericSuffixes(title);
  final query = zhSimplified(stripped);
  if (query.isEmpty || normalizeDramaTitle(query).length < 2) {
    return title.trim();
  }
  return query;
}

/// 剝走尾部通用後綴後嘅正規化 key；冇通用後綴回 null。
String? _genericStrippedKey(String title) {
  final stripped = _stripTrailingGenericSuffixes(title.trim());
  if (stripped == title.trim()) return null;
  final key = normalizeDramaTitle(stripped);
  return key.isEmpty ? null : key;
}

/// 兩劇名係咪同名：1.0 完全相同；0.85 只差通用後綴；否則 0。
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

  /// 已知集數：只信開詳情頁數出嚟嘅 [episodeCount]。搜尋結果自帶嘅
  /// [Drama.episodes] 係站方列表數字，有啲模組搵唔到就填 1，唔可以
  /// 頂替——否則詳情攞唔到嗰陣會將錯數當真數顯示。null 即係未知。
  int? get knownEpisodes => episodeCount;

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
/// [sourceIds] 係查呢批結果嗰陣問過嘅模組 id：快取命中時用嚟判斷
/// 有冇新裝模組未覆蓋（有就重查）；為空表示未知，視為已覆蓋。
class SameTitleSnapshot {
  const SameTitleSnapshot({
    required this.matches,
    required this.fetchedAt,
    this.fromCache = false,
    this.sourceIds = const [],
  });
  final List<SameTitleMatch> matches;
  final DateTime fetchedAt;
  final bool fromCache;
  final List<String> sourceIds;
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

/// 單一命中結果開詳情頁攞集數：回詳情，集清單長度即最新集數；
/// 清單為空即係集數未知，唔用任何自帶 episodes 數字頂替。
typedef SameTitleDetail = Future<DramaDetail> Function(Drama drama);

class SameTitleFinder {
  static final _cache = <String, SameTitleSnapshot>{};

  static void clearCache() => _cache.clear();

  /// 全域快取 key：只用正規化劇名。唔混入來源清單，等唔同模組
  /// 入去命中同一個快取、見到同一批結果。注意 key 唔可以直接由
  /// 原始標題正規化——「（全集）」「（短剧）」等後綴會令唔同模組
  /// 嘅同一套劇得出唔同 key；要先經 [searchQueryForTitle] 攞到
  /// 標準搜尋名再正規化，等各寫法對應同一個 key。
  static String cacheKey(String title) =>
      normalizeDramaTitle(searchQueryForTitle(title));

  /// 顯示用視圖：由完整快取結果濾走目前模組（[excludeSourceId]）
  /// 同埋而家已經唔喺 [sources] 入面嘅模組（停用／卸載咗）。
  /// 快取本身永遠存完整結果，唔好喺度改寫佢。
  SameTitleSnapshot _visible(
    SameTitleSnapshot snapshot,
    String? excludeSourceId,
    List<SourceSite> sources,
  ) {
    final currentIds = sources.map((site) => site.id).toSet();
    return SameTitleSnapshot(
      matches: [
        for (final match in snapshot.matches)
          if (match.source.id != excludeSourceId &&
              currentIds.contains(match.source.id))
            match,
      ],
      fetchedAt: snapshot.fetchedAt,
      fromCache: snapshot.fromCache,
      sourceIds: snapshot.sourceIds,
    );
  }

  bool _hasNewSource(SameTitleSnapshot hit, List<SourceSite> sources) {
    if (hit.sourceIds.isEmpty) return false;
    final covered = hit.sourceIds.toSet();
    return sources.any((site) => !covered.contains(site.id));
  }

  /// 查同名劇：新鮮快取直接用；過期／冇快取／有新裝模組未覆蓋就
  /// 並行問各模組；[force] 跳過快取即查。個別模組出錯／逾時只跳過
  /// 該模組。
  ///
  /// [sources] 係全部候選模組（包括目前模組，等快取一次過覆蓋晒）；
  /// [excludeSourceId] 係目前模組，只影響顯示，唔影響查詢同快取。
  ///
  /// 漸進式：[onProgress] 喺搜尋階段完成時先回一次（只有劇名），
  /// 之後每補到一個集數再回一次；[find] 本身等齊晒先 return。
  /// 有 [detail] 先補集數；冇就只出劇名。
  Future<SameTitleSnapshot> find({
    required String title,
    required List<SourceSite> sources,
    required SameTitleSearch search,
    SameTitleDetail? detail,
    String? excludeSourceId,
    void Function(SameTitleSnapshot snapshot)? onProgress,
    bool force = false,
  }) async {
    final key = cacheKey(title);
    final query = searchQueryForTitle(title);
    if (!force) {
      final hit = _cache[key];
      if (hit != null && !hit.isStale && !_hasNewSource(hit, sources)) {
        final cached = SameTitleSnapshot(
          matches: hit.matches,
          fetchedAt: hit.fetchedAt,
          fromCache: true,
          sourceIds: hit.sourceIds,
        );
        final visible = _visible(cached, excludeSourceId, sources);
        if (detail == null ||
            visible.matches.every((match) => match.hasEpisodeCount)) {
          return visible;
        }
        // 快取有劇名但未有集數：即刻回舊結果，背景補集數。
        // 補集數喺完整快取結果上面做，顯示嗰陣先再濾走目前模組，
        // 等快取唔會因為由邊個模組入去而蝕咗一項。
        onProgress?.call(visible);
        final filled = await _fillCounts(
          key,
          cached,
          detail,
          (full) => onProgress?.call(
            _visible(full, excludeSourceId, sources),
          ),
        );
        return _visible(filled, excludeSourceId, sources);
      }
    }
    final searched = await _fetch(
      query: query,
      sources: sources,
      search: search,
    );
    _cache[key] = searched;
    onProgress?.call(_visible(searched, excludeSourceId, sources));
    if (detail == null) {
      return _visible(searched, excludeSourceId, sources);
    }
    final filled = await _fillCounts(
      key,
      searched,
      detail,
      (full) =>
          onProgress?.call(_visible(full, excludeSourceId, sources)),
    );
    return _visible(filled, excludeSourceId, sources);
  }

  /// 背景逐個補集數：每個命中結果開一次詳情頁數集數，補到一個
  /// 就更新快取並經 [onProgress] 回一次，等介面逐項顯示。
  /// 個別詳情出錯／逾時只留低該項「集數未知」，唔阻其他項。
  /// 集數只數詳情回嚟嘅章節清單長度，唔用搜尋／詳情 drama 自帶
  /// 嘅 episodes 數字頂替（嗰啲數唔可靠）。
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
              : null;
          if (count == null || count <= 0) return;
          final next = [...current.matches]
            ..[index] = current.matches[index].copyWith(
              episodeCount: count,
            );
          current = SameTitleSnapshot(
            matches: next,
            fetchedAt: current.fetchedAt,
            fromCache: current.fromCache,
            sourceIds: current.sourceIds,
          );
          _cache[key] = current;
          onProgress?.call(current);
        } catch (_) {}
      }),
    );
    return current;
  }

  Future<SameTitleSnapshot> _fetch({
    required String query,
    required List<SourceSite> sources,
    required SameTitleSearch search,
  }) async {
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
            // 用標準搜尋名做比對，唔用各模組唔同寫法嘅原始標題。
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
      sourceIds: sources.map((site) => site.id).toList(),
    );
  }
}
