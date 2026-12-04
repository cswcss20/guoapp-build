import 'dart:io';

import 'package:flutter/services.dart';

/// 舊裝置（例如 Android 7 平板）系統 CA 根憑證庫太舊，驗唔到
/// GitHub／同步伺服器而家用嘅憑證鏈，更新檢查同同步會出
/// CERTIFICATE_VERIFY_FAILED。App 內置一份 Mozilla CA 根憑證包
/// （assets/certs/cacert.pem，來源 curl.se），Dart 側所有 HTTP
/// 統一用呢個 SecurityContext，唔再依賴裝置系統根庫。
/// 載入失敗時退回系統根庫（context 為 null）。

SecurityContext? _bundledContext;

/// 內置根憑證 SecurityContext；未初始化或載入失敗時為 null，
/// HttpClient(context: null) 即用系統預設。
SecurityContext? get appSecurityContext => _bundledContext;

/// main() 啟動時呼叫一次（runApp 之前）。同時設定 HttpOverrides，
/// 令框架內部建立嘅 HttpClient（例如網絡圖片）都用同一根庫。
Future<void> initAppHttp() async {
  try {
    final data = await rootBundle.load('assets/certs/cacert.pem');
    final context = SecurityContext(withTrustedRoots: false)
      ..setTrustedCertificatesBytes(data.buffer.asUint8List());
    _bundledContext = context;
    HttpOverrides.global = _BundledRootsHttpOverrides(context);
  } catch (_) {
    _bundledContext = null;
  }
}

class _BundledRootsHttpOverrides extends HttpOverrides {
  _BundledRootsHttpOverrides(this._context);

  final SecurityContext _context;

  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context ?? _context);
}
