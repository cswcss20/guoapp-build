import 'core_bridge.dart';

/// 站源帳號登入狀態查詢（sourceAccount status，command 為空字串，
/// 回 {loggedIn}）。結果以 Future 形式按站源 cache 住，避免詳情頁
/// 「收藏」掣同追劇頁空清單提示重複查詢；查唔到（模組未支援
/// account、未登入、核心未就緒）一律當未登入。
///
/// 瀏覽器登入保存/清除 Cookie 後（browser_auth_view）會呼叫
/// [invalidate] 清走該站源的 cache，下次查詢重新攞。
class LibraryLogin {
  static final _cache = <String, Future<bool>>{};
  static final _nullableCache = <String, Future<bool?>>{};

  static Future<bool> loggedIn(AppRepository repository, String source) =>
      _cache.putIfAbsent(source, () async {
        try {
          final result = await repository.sourceAccount(source, '', const {});
          return result['loggedIn'] == true;
        } catch (_) {
          return false;
        }
      });

  /// 同 [loggedIn] 一樣查狀態，但分得清「模組明確回未登入」同
  /// 「查唔到」：查詢出錯、或者回覆冇 loggedIn 欄位（模組未實作
  /// 狀態查詢）回 null，唔當未登入。登入與驗證中心用嚟誠實顯示
  /// 「登入狀態未知」/「已保存登入狀態」，唔好誤報未登入。
  static Future<bool?> loggedInOrNull(
    AppRepository repository,
    String source,
  ) => _nullableCache.putIfAbsent(source, () async {
    try {
      final result = await repository.sourceAccount(source, '', const {});
      final value = result['loggedIn'];
      return value is bool ? value : null;
    } catch (_) {
      return null;
    }
  });

  static void invalidate(String source) {
    _cache.remove(source);
    _nullableCache.remove(source);
  }
}
