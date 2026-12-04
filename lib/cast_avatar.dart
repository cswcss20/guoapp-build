import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'local_store.dart';

/// 演員頭像外部補完：模組 detail() 冇畀 avatar 時，app 按演員名
/// 向外部資料源查詢頭像，結果（連查唔到嘅負結果）存入
/// LocalStore 本機快取（castAvatarCache，唔同步）。
///
/// 查詢次序：
/// 1. TMDB person search（要設定入面有 TMDB API Key 先行）
/// 2. DMM/FANZA 女優搜尋頁（免 key，只對日文/漢字名嘗試）
/// 3. ThePornDB performers（要設定入面有 token 先行）
/// 4. Wikipedia（zh → en，免 key）
///
/// 只會將演員名送去以上服務。查詢經單一佇列逐個行，避免
/// 一頁 30 位演員同時爆出 30 個請求；同名查詢合併。
class CastAvatarResolver {
  CastAvatarResolver(this.store);

  final LocalStore store;
  final Map<String, Future<String?>> _inFlight = {};
  Future<void> _queue = Future<void>.value();

  /// 回傳頭像 URL；查唔到回 null。快取命中即時回（負快取回 null）。
  Future<String?> resolve(String rawName) {
    final name = rawName.trim();
    if (name.isEmpty) return Future<String?>.value(null);
    final cached = store.castAvatarCached(name);
    if (cached != null) {
      return Future<String?>.value(cached.isEmpty ? null : cached);
    }
    return _inFlight.putIfAbsent(name, () {
      final task = _queue.then((_) => _resolve(name));
      _queue = task.then(
        (_) => Future<void>.delayed(const Duration(milliseconds: 120)),
        onError: (_) {},
      );
      return task.whenComplete(() => _inFlight.remove(name));
    });
  }

  Future<String?> _resolve(String name) async {
    String? url;
    final tmdbKey = store.tmdbApiKey;
    if (tmdbKey.isNotEmpty) url = await _tmdb(name, tmdbKey);
    url ??= await _dmm(name);
    final tpdbToken = store.theporndbToken;
    if (url == null && tpdbToken.isNotEmpty) {
      url = await _theporndb(name, tpdbToken);
    }
    url ??= await _wikipedia(name);
    await store.cacheCastAvatar(name, url ?? '');
    return url;
  }

  Future<String?> _get(Uri uri, {Map<String, String>? headers}) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 8);
    try {
      final request = await client.getUrl(uri);
      request.headers.set(
        HttpHeaders.userAgentHeader,
        'Hopeapp/1.1 (cast avatar lookup)',
      );
      headers?.forEach(request.headers.set);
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

  // ---- TMDB ----

  Future<String?> _tmdb(String name, String key) async {
    final uri = Uri.https('api.themoviedb.org', '/3/search/person', {
      'api_key': key,
      'query': name,
      'language': 'zh-CN',
      'include_adult': 'false',
    });
    final body = await _get(uri);
    if (body == null) return null;
    try {
      final json = jsonDecode(body);
      if (json is! Map) return null;
      final results = json['results'];
      if (results is! List) return null;
      Map? exact;
      Map? firstWithPhoto;
      for (final row in results) {
        if (row is! Map) continue;
        final path = row['profile_path'];
        if (path is! String || path.isEmpty) continue;
        firstWithPhoto ??= row;
        if (row['name'] == name || row['original_name'] == name) {
          exact = row;
          break;
        }
      }
      final pick = exact ?? firstWithPhoto;
      final path = pick?['profile_path'];
      if (path is String && path.isNotEmpty) {
        return 'https://image.tmdb.org/t/p/w185$path';
      }
    } catch (_) {}
    return null;
  }

  // ---- DMM / FANZA ----

  static final _cjkName = RegExp(r'[\u3040-\u30FF\u4E00-\u9FFF]');
  static final _actjpg = RegExp(
    r'https?://pics\.dmm\.co\.jp/mono/actjpgs/[A-Za-z0-9_]+\.jpg',
  );

  /// DMM 女優搜尋頁（actress.dmm.co.jp 公開列表頁，免 key）：
  /// 搜尋結果 HTML 入面每位女優有 pics.dmm.co.jp/mono/actjpgs/
  /// 頭像（同 7mmtv/chaoliu 模組詳情頁攞到嘅係同一批圖）。
  /// 官方 ActressSearch API 要 affiliate 憑證，唔用。
  Future<String?> _dmm(String name) async {
    if (!_cjkName.hasMatch(name)) return null;
    final uri = Uri.parse(
      'https://actress.dmm.co.jp/-/list/=/keyword=${Uri.encodeComponent(name)}/',
    );
    final html = await _get(
      uri,
      headers: const {'Cookie': 'age_check_done=1'},
    );
    if (html == null) return null;
    final matches = _actjpg.allMatches(html).toList();
    if (matches.isEmpty) return null;
    String? only;
    for (final match in matches) {
      final url = match.group(0)!;
      if (url.contains('nowprinting')) continue;
      only ??= url;
      // 名出現喺相鄰近位置先算對應到呢位女優。
      final start = match.start - 400 < 0 ? 0 : match.start - 400;
      final end = match.end + 400 > html.length
          ? html.length
          : match.end + 400;
      if (html.substring(start, end).contains(name)) {
        return url.replaceFirst('http://', 'https://');
      }
    }
    // 搜尋結果得一位（或得一張相）就直接用。
    if (matches.length == 1 && only != null) {
      return only.replaceFirst('http://', 'https://');
    }
    return null;
  }

  // ---- ThePornDB ----

  Future<String?> _theporndb(String name, String token) async {
    final uri = Uri.https('api.theporndb.net', '/performers', {'q': name});
    final body = await _get(
      uri,
      headers: {HttpHeaders.authorizationHeader: 'Bearer $token'},
    );
    if (body == null) return null;
    try {
      final json = jsonDecode(body);
      if (json is! Map) return null;
      final data = json['data'];
      if (data is! List) return null;
      Map? exact;
      Map? first;
      for (final row in data) {
        if (row is! Map) continue;
        first ??= row;
        final rowName = row['name'];
        if (rowName is String &&
            rowName.toLowerCase() == name.toLowerCase()) {
          exact = row;
          break;
        }
      }
      final pick = exact ?? first;
      if (pick == null) return null;
      for (final key in const ['face', 'image']) {
        final value = pick[key];
        if (value is String && value.isNotEmpty) return value;
      }
      final posters = pick['posters'];
      if (posters is List) {
        for (final poster in posters) {
          if (poster is Map) {
            final url = poster['url'];
            if (url is String && url.isNotEmpty) return url;
          } else if (poster is String && poster.isNotEmpty) {
            return poster;
          }
        }
      }
    } catch (_) {}
    return null;
  }

  // ---- Wikipedia ----

  Future<String?> _wikipedia(String name) async {
    for (final lang in const ['zh', 'en']) {
      final direct = await _wikiSummary(lang, name);
      if (direct != null) return direct;
      final searched = await _wikiSearch(lang, name);
      if (searched != null) return searched;
    }
    return null;
  }

  Future<String?> _wikiSummary(String lang, String title) async {
    final uri = Uri.https(
      '$lang.wikipedia.org',
      '/api/rest_v1/page/summary/${Uri.encodeComponent(title)}',
    );
    final body = await _get(uri);
    if (body == null) return null;
    try {
      final json = jsonDecode(body);
      if (json is! Map) return null;
      if (json['type'] == 'disambiguation') return null;
      final thumbnail = json['thumbnail'];
      if (thumbnail is Map) {
        final source = thumbnail['source'];
        if (source is String && source.isNotEmpty) return source;
      }
      final original = json['originalimage'];
      if (original is Map) {
        final source = original['source'];
        if (source is String && source.isNotEmpty) return source;
      }
    } catch (_) {}
    return null;
  }

  Future<String?> _wikiSearch(String lang, String name) async {
    final uri = Uri.https('$lang.wikipedia.org', '/w/api.php', {
      'action': 'query',
      'list': 'search',
      'srsearch': name,
      'srlimit': '3',
      'format': 'json',
    });
    final body = await _get(uri);
    if (body == null) return null;
    try {
      final json = jsonDecode(body);
      if (json is! Map) return null;
      final query = json['query'];
      if (query is! Map) return null;
      final search = query['search'];
      if (search is! List) return null;
      for (final row in search) {
        if (row is! Map) continue;
        final title = row['title'];
        if (title is! String || title.isEmpty) continue;
        final url = await _wikiSummary(lang, title);
        if (url != null) return url;
      }
    } catch (_) {}
    return null;
  }
}

CastAvatarResolver? _sharedResolver;

/// 全 app 共用一個 resolver（單一 LocalStore）。
CastAvatarResolver castAvatarResolver(LocalStore store) {
  final current = _sharedResolver;
  if (current != null && identical(current.store, store)) return current;
  return _sharedResolver = CastAvatarResolver(store);
}
