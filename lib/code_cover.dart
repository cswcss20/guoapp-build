import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'app_http.dart';
import 'local_store.dart';
import 'models.dart';

/// 番號查封面：目錄項目冇封面時，按標題入面嘅番號向 MissAV 查封面，
/// 查到先顯示。結果（連查唔到嘅負結果）存入 LocalStore 本機快取
/// （codeCoverCache，唔同步），有快取先拎快取、冇先查。
///
/// 來源鏈（2026-12-09 定案）：MissAV 優先——MissAV 模組 1.0.401
/// 已證實 App 內靜態抓到 missav01.com（/cn/search/<番號> 直接
/// 搜番號，結果卡片取封面）。FANZA 做後備，今次唔做（有機械人
/// 防護＋年齡門，App 內未驗證）。FC2-PPV 覆蓋未驗證，查唔到就
/// 留空，唔好當搵到。
///
/// 只會將番號送去 MissAV。查詢經單一佇列逐個行，避免一頁 30 個
/// 冇封面項目同時爆出 30 個請求；同番號查詢合併。
class CodeCoverResolver {
  CodeCoverResolver(this.store);

  final LocalStore store;
  final Map<String, Future<String?>> _inFlight = {};
  Future<void> _queue = Future<void>.value();

  /// 由標題抽番號：剝水印前綴（xxx.com@）、剝副檔名，FC2-PPV 先
  /// （通用 regex 會將佢截斷做 PPV-xxxxx），再用
  /// [A-Z]{2,10}-\d{2,5} 拎第一個。-C／-U／-UNCENSORED-LEAK
  /// 等後綴唔入。抽唔到回 null。
  ///
  /// 例：`489155.com@MFYD-210-C.mp4` → `MFYD-210`；
  /// `Melody Marks FJIN-148.mp4` → `FJIN-148`；
  /// `FC2-PPV-897808.mp4` → `FC2-PPV-897808`。
  static String? extractCode(String title) {
    var text = title.trim();
    if (text.isEmpty) return null;
    text = text.replaceFirst(
      RegExp(r'^[A-Za-z0-9][A-Za-z0-9-]*\.[A-Za-z]{2,}@'),
      '',
    );
    final dot = text.lastIndexOf('.');
    if (dot > 0) text = text.substring(0, dot);
    final upper = text.toUpperCase();
    final fc2 = RegExp(r'FC2-PPV-\d+').firstMatch(upper);
    if (fc2 != null) return fc2.group(0);
    final match = RegExp(r'[A-Z]{2,10}-\d{2,5}').firstMatch(upper);
    return match?.group(0);
  }

  /// 分享／詳情封面快取嘅 key：項目 sourceId，冇就用 id。
  /// 詳情頁由第一集標題查到封面後按呢個 key 記住，等下次喺
  /// 目錄見到呢個項目都有封面。
  static String dramaCoverKey(Drama drama) =>
      drama.sourceId.isNotEmpty ? drama.sourceId : drama.id;

  /// 按標題查封面（標題入面冇番號回 null）。正快取命中即時回；
  /// 負快取（7 日 TTL）命中即時回 null。
  Future<String?> resolveFromTitle(String title) {
    final code = extractCode(title);
    if (code == null) return Future<String?>.value(null);
    return resolve(code);
  }

  /// 按番號查封面。正快取命中即時回；負快取命中即時回 null。
  Future<String?> resolve(String code) {
    final key = code.trim().toUpperCase();
    if (key.isEmpty) return Future<String?>.value(null);
    final cached = store.codeCoverCached(key);
    if (cached != null && cached.isNotEmpty) {
      return Future<String?>.value(cached);
    }
    if (cached != null && cached.isEmpty) {
      return Future<String?>.value(null);
    }
    return _inFlight.putIfAbsent(key, () {
      final task = _queue.then((_) => _resolve(key));
      _queue = task.then(
        (_) => Future<void>.delayed(const Duration(milliseconds: 120)),
        onError: (_) {},
      );
      // whenComplete 嘅 callback 唔可以 return Future（見
      // cast_avatar.dart：remove 回傳嘅正正係呢個 future 本身，
      // 結果 future 自己等自己、永遠唔完成）。用 block body。
      return task.whenComplete(() {
        _inFlight.remove(key);
      });
    });
  }

  Future<String?> _resolve(String code) async {
    final url = await _missav(code);
    // 快取寫入失敗唔好丟失已經查到嘅相（亦唔好令成個 task 出錯）。
    try {
      await store.cacheCodeCover(code, url ?? '');
    } catch (_) {}
    return url;
  }

  /// MissAV 番號搜尋頁：/cn/search/<番號> 直接搜，結果卡片
  /// （div.thumbnail.group）入面第一個番號相符嘅連結，取佢
  /// 後面第一張圖（data-src 優先，否則 src）。番號要完全相符
  /// （SSIS-959 唔可以撈到 SSIS-9590 嗰張）。
  Future<String?> _missav(String code) async {
    final uri = Uri.parse(
      'https://missav01.com/cn/search/${Uri.encodeComponent(code.toLowerCase())}',
    );
    final html = await _get(uri);
    if (html == null || html.isEmpty) return null;
    final wanted = code.toUpperCase();
    final anchorPattern = RegExp(
      r'<a\b[^>]*href="([^"]+)"',
      caseSensitive: false,
    );
    final imgPattern = RegExp(
      r'''<img\b[^>]*?(?:data-src|src)="([^"]+)"''',
      caseSensitive: false,
    );
    final anchors = anchorPattern.allMatches(html).toList();
    for (var i = 0; i < anchors.length; i++) {
      final anchor = anchors[i];
      final href = anchor.group(1) ?? '';
      final parts =
          href.split('/').where((s) => s.isNotEmpty).toList();
      final slug = parts.isEmpty ? '' : parts.last;
      final found = extractCode(slug);
      if (found == null || found.toUpperCase() != wanted) continue;
      // 只喺呢個連結之後、下一條連結之前搵圖，唔好撈到隔籬卡。
      var windowEnd = i + 1 < anchors.length
          ? anchors[i + 1].start
          : html.length;
      final windowStart = anchor.end;
      if (windowEnd > html.length) windowEnd = html.length;
      if (windowEnd < windowStart) windowEnd = windowStart;
      final window = html.substring(windowStart, windowEnd);
      final img = imgPattern.firstMatch(window);
      if (img == null) continue;
      final raw = (img.group(1) ?? '').trim();
      if (raw.isEmpty || raw.startsWith('data:')) continue;
      return _resolveUrl(raw);
    }
    return null;
  }

  String _resolveUrl(String raw) {
    if (raw.startsWith('http://') || raw.startsWith('https://')) {
      return raw;
    }
    if (raw.startsWith('//')) return 'https:$raw';
    if (raw.startsWith('/')) return 'https://missav01.com$raw';
    return 'https://missav01.com/$raw';
  }

  Future<String?> _get(Uri uri) async {
    final client = HttpClient(context: appSecurityContext)
      ..connectionTimeout = const Duration(seconds: 8);
    try {
      final request = await client.getUrl(uri);
      request.headers.set(
        HttpHeaders.userAgentHeader,
        'Hopeapp/1.1 (code cover lookup)',
      );
      final response = await request.close().timeout(
        const Duration(seconds: 10),
      );
      if (response.statusCode != 200) {
        await response.drain<void>().catchError((_) {});
        return null;
      }
      return await response.transform(utf8.decoder).join();
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }
}

CodeCoverResolver? _sharedResolver;

/// 全 app 共用一個 resolver（單一 LocalStore）。
CodeCoverResolver codeCoverResolver(LocalStore store) {
  final current = _sharedResolver;
  if (current != null && identical(current.store, store)) return current;
  return _sharedResolver = CodeCoverResolver(store);
}
