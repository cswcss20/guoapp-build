import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'core_bridge.dart';
import 'diary_service.dart';
import 'local_store.dart';
import 'source_modules.dart';
import 'store_gate.dart';
import 'sync_models.dart';
import 'ui/modules/module_install.dart';

/// 帳號同步引擎：pull→套用→push 循環。失敗一律靜默重試
/// （寫診斷日誌 + lastError），唔阻 UI。下載檔案唔同步。
class SyncEngine extends ChangeNotifier {
  SyncEngine(this.store, this.repository);

  final LocalStore store;
  final AppRepository repository;

  bool _busy = false;
  bool _authFailed = false;
  bool _disposed = false;
  Timer? _debounce;
  Timer? _periodic;

  bool get busy => _busy;
  bool get authFailed => _authFailed;
  SyncState get state => store.syncState;
  bool get paired => state.paired;

  StoreGate get _gate => StoreGate(store, repository);

  /// 刷新商店權益快取（限制級解鎖狀態）：登入/配對/同步成功後
  /// 背景行，失敗靜默保留舊快取。
  void _refreshEntitlements() {
    if (_disposed) return;
    unawaited(_gate.refreshEntitlements());
  }

  void start() {
    store.onSyncDirty = _schedulePush;
    _periodic ??= Timer.periodic(const Duration(minutes: 15), (_) {
      if (paired && state.autoSync) unawaited(syncNow());
    });
  }

  @override
  void dispose() {
    _disposed = true;
    _debounce?.cancel();
    _periodic?.cancel();
    if (store.onSyncDirty == _schedulePush) store.onSyncDirty = null;
    super.dispose();
  }

  void _schedulePush() {
    if (_disposed || !paired || !state.autoSync || _authFailed) return;
    _debounce?.cancel();
    _debounce = Timer(const Duration(seconds: 30), () => unawaited(syncNow()));
  }

  void onResume() {
    if (paired && state.autoSync && !_authFailed) {
      _debounce?.cancel();
      _debounce = Timer(
        const Duration(seconds: 3),
        () => unawaited(syncNow()),
      );
    }
  }

  /// App 入背景前盡力推送（唔等結果）。
  void flush() {
    if (paired && !_busy) unawaited(syncNow());
  }

  // ---- 帳號操作（UI 呼叫，錯誤以 StateError 拋出）----

  Future<String> createAccount() async {
    final result = await _request('POST', '/account', auth: false);
    final token = result['token'] as String? ?? '';
    final code = result['pairingCode'] as String? ?? '';
    if (token.isEmpty) throw StateError('服务器没有返回配对凭证');
    await store.saveSyncState(
      SyncState(
        token: token,
        serverUrl: state.serverUrl,
        deviceId: state.deviceId,
        autoSync: state.autoSync,
        adultUnlocked: state.adultUnlocked,
      ),
    );
    _authFailed = false;
    _refreshEntitlements();
    unawaited(syncNow());
    return code;
  }

  Future<void> pairWithCode(String code) async {
    final clean = code.trim().toUpperCase();
    if (clean.length != 8) throw StateError('配对码需要 8 个字符');
    final result = await _request(
      'POST',
      '/pair',
      auth: false,
      body: {'pairingCode': clean},
    );
    final token = result['token'] as String? ?? '';
    if (token.isEmpty) throw StateError('配对失败，请检查配对码');
    await store.saveSyncState(
      SyncState(
        token: token,
        serverUrl: state.serverUrl,
        deviceId: state.deviceId,
        autoSync: state.autoSync,
        adultUnlocked: state.adultUnlocked,
      ),
    );
    _authFailed = false;
    _refreshEntitlements();
    unawaited(syncNow());
  }

  Future<String> freshPairingCode() async {
    final result = await _request('POST', '/pairing-code');
    final code = result['pairingCode'] as String? ?? '';
    if (code.isEmpty) throw StateError('服务器没有返回配对码');
    return code;
  }

  /// 用帳號密碼登入（伺服器回 per-device token，之後照常 pull）。
  Future<void> login(String username, String password) async {
    final result = await _request(
      'POST',
      '/login',
      auth: false,
      body: {'username': username.trim(), 'pass' 'word': password},
    );
    final token = result['token'] as String? ?? '';
    if (token.isEmpty) throw StateError('登入失败，请检查账号密码');
    await store.saveSyncState(
      SyncState(
        token: token,
        serverUrl: state.serverUrl,
        deviceId: state.deviceId,
        autoSync: state.autoSync,
        adultUnlocked: state.adultUnlocked,
      ),
    );
    _authFailed = false;
    _refreshEntitlements();
    unawaited(syncNow());
  }

  /// 已配對裝置設定/更改登入帳號密碼。
  Future<void> setCredentials(String username, String password) async {
    await _request(
      'POST',
      '/set-credentials',
      body: {'username': username.trim(), 'pass' 'word': password},
    );
  }

  Future<String> freshSetupCode() async {
    final result = await _request('POST', '/setup-code');
    final code = result['setupCode'] as String? ?? '';
    if (code.isEmpty) throw StateError('服务器没有返回設定碼');
    return code;
  }

  /// 用設定碼為現有帳號建立登入（伺服器回 token，之後照常 pull）。
  Future<void> setupCredentials(
    String setupCode,
    String username,
    String password,
  ) async {
    final clean = setupCode.trim().toUpperCase();
    if (clean.length != 8) throw StateError('設定碼需要 8 个字符');
    final result = await _request(
      'POST',
      '/setup-credentials',
      auth: false,
      body: {
        'setupCode': clean,
        'username': username.trim(),
        'pass' 'word': password,
      },
    );
    final token = result['token'] as String? ?? '';
    if (token.isEmpty) throw StateError('建立登入失败，请检查設定碼');
    await store.saveSyncState(
      SyncState(
        token: token,
        serverUrl: state.serverUrl,
        deviceId: state.deviceId,
        autoSync: state.autoSync,
        adultUnlocked: state.adultUnlocked,
      ),
    );
    _authFailed = false;
    _refreshEntitlements();
    unawaited(syncNow());
  }

  Future<void> unlink() async {
    await store.saveSyncState(
      SyncState(
        serverUrl: state.serverUrl,
        deviceId: state.deviceId,
        autoSync: state.autoSync,
      ),
    );
    _authFailed = false;
    notifyListeners();
  }

  Future<void> setServerUrl(String url) async {
    final clean = url.trim();
    if (clean.isEmpty ||
        !(clean.startsWith('http://') || clean.startsWith('https://'))) {
      throw StateError('服务器地址需要以 http:// 或 https:// 开头');
    }
    await store.saveSyncState(
      SyncState(
        token: state.token,
        serverUrl: clean,
        lastPullTs: state.lastPullTs,
        lastSyncAt: state.lastSyncAt,
        deviceId: state.deviceId,
        autoSync: state.autoSync,
        adultUnlocked: state.adultUnlocked,
        lastError: state.lastError,
      ),
    );
    notifyListeners();
  }

  Future<void> setAutoSync(bool value) async {
    await store.saveSyncState(
      SyncState(
        token: state.token,
        serverUrl: state.serverUrl,
        lastPullTs: state.lastPullTs,
        lastSyncAt: state.lastSyncAt,
        deviceId: state.deviceId,
        autoSync: value,
        adultUnlocked: state.adultUnlocked,
        lastError: state.lastError,
      ),
    );
    notifyListeners();
  }

  // ---- 同步循環 ----

  Future<void> syncNow({bool manual = false}) async {
    if (_busy || _disposed || !paired || store.locked) return;
    if (_authFailed && !manual) return;
    _busy = true;
    notifyListeners();
    final epoch = store.profileEpoch;
    try {
      // 1) Pull + 套用（遠端 LWW 勝出項）。
      final pulled = await _request(
        'GET',
        '/sync?since=${state.lastPullTs}',
      );
      final remote = [
        for (final row in pulled['items'] as List? ?? const [])
          if (row is Map)
            SyncItem.fromJson(Map<String, dynamic>.from(row)),
      ].where((item) => item.valid).toList();
      final serverTime =
          (pulled['serverTime'] as num?)?.toInt() ?? state.lastPullTs;
      final plan = await store.applySyncItems(remote, epoch: epoch);
      await _applyModulePlan(plan, epoch);
      // 2) 本地模組清單 diff（有變先標 dirty）。
      await _refreshModulePayloads();
      // 3) Push dirty（分批）。
      final snapshot = store.syncSnapshot();
      for (final chunk in chunkSyncItems(snapshot)) {
        await _request(
          'POST',
          '/sync',
          body: {'items': [for (final item in chunk) item.toJson()]},
        );
        await store.syncClearPushed(chunk);
      }
      await store.saveSyncState(
        SyncState(
          token: state.token,
          serverUrl: state.serverUrl,
          lastPullTs: serverTime,
          lastSyncAt: DateTime.now().millisecondsSinceEpoch,
          deviceId: state.deviceId,
          autoSync: state.autoSync,
          adultUnlocked: state.adultUnlocked,
        ),
      );
      _authFailed = false;
      _refreshEntitlements();
    } on _SyncAuthFailure {
      _authFailed = true;
      await _recordError('配对已失效，请重新配对');
    } catch (error) {
      await _recordError('同步失败：$error');
    } finally {
      _busy = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> _recordError(String message) async {
    DiaryService.add('[同步] $message');
    try {
      await store.saveSyncState(
        SyncState(
          token: state.token,
          serverUrl: state.serverUrl,
          lastPullTs: state.lastPullTs,
          lastSyncAt: state.lastSyncAt,
          deviceId: state.deviceId,
          autoSync: state.autoSync,
          adultUnlocked: state.adultUnlocked,
          lastError: message,
        ),
      );
    } catch (_) {}
  }

  Future<void> _refreshModulePayloads() async {
    try {
      final modules = await repository.modules();
      // 防呆：空清單唔好行 diff，瞬時空讀取唔可以 mass-tombstone。
      if (modules.isEmpty) return;
      final order = store.sourceOrder;
      final payloads = <String, String>{};
      for (final module in modules) {
        if (!module.installed || module.id.isEmpty) continue;
        payloads[module.id] = jsonEncode({
          'version': module.version,
          'enabled': store.sourceEnabled(module.id),
          'order': order.indexOf(module.id),
        });
      }
      await store.syncTouchModules(payloads);
    } catch (_) {}
  }

  Future<void> _applyModulePlan(
    ({List<SyncItem> install, List<String> uninstall}) plan,
    int epoch,
  ) async {
    if (plan.install.isEmpty && plan.uninstall.isEmpty) return;
    try {
      final installed = {
        for (final module in await repository.modules()) module.id,
      };
      for (final id in plan.uninstall) {
        if (!installed.contains(id)) continue;
        try {
          await repository.uninstallModule(id);
        } catch (error) {
          DiaryService.add('[同步] 卸载模块 $id 失败：$error');
        }
      }
      // 同步自動安裝行商店閘門（伺服器優先）：鎖定模組會失敗入
      // 日誌，唔會繞過權益；索引攞唔到就逐個退回核心公開路徑。
      Map<String, ModuleIndexEntry> gated = const {};
      try {
        gated = {
          for (final entry in (await _gate.fetchIndex()).entries)
            entry.id: entry,
        };
      } catch (_) {}
      for (final item in plan.install) {
        if (store.profileEpoch != epoch || store.locked) return;
        if (installed.contains(item.id)) continue;
        try {
          final entry = gated[item.id];
          final prepared = entry != null
              ? await _gate.prepareIndexed(entry)
              : await repository.prepareModule(indexed: item.id);
          final payload = item.data is Map
              ? Map<String, dynamic>.from(item.data as Map)
              : const <String, dynamic>{};
          await applyModuleInstall(
            repository,
            store,
            prepared,
            enable: payload['enabled'] != false,
          );
        } catch (error) {
          DiaryService.add('[同步] 安装模块 ${item.id} 失败：$error');
        }
      }
    } catch (_) {}
  }

  // ---- HTTP ----

  Future<Map<String, dynamic>> _request(
    String method,
    String path, {
    Map<String, Object?>? body,
    bool auth = true,
  }) async {
    final client = HttpClient();
    try {
      final uri = Uri.parse('${state.serverUrl}$path');
      final request = await (method == 'GET'
              ? client.getUrl(uri)
              : client.postUrl(uri))
          .timeout(const Duration(seconds: 15));
      if (auth) {
        request.headers.set(
          HttpHeaders.authorizationHeader,
          'Bearer ${state.token}',
        );
      }
      if (body != null) {
        // Explicit Content-Length: some servers (incl. Python
        // BaseHTTPRequestHandler) do not decode chunked request bodies.
        final bytes = utf8.encode(jsonEncode(body));
        request.headers.contentType = ContentType.json;
        request.contentLength = bytes.length;
        request.add(bytes);
      }
      final response = await request.close().timeout(
        const Duration(seconds: 15),
      );
      final text = await response.transform(utf8.decoder).join();
      if (response.statusCode < 200 || response.statusCode >= 300) {
        if (auth &&
            (response.statusCode == 401 || response.statusCode == 403)) {
          throw const _SyncAuthFailure();
        }
        var detail = '';
        try {
          final decodedError = jsonDecode(text);
          if (decodedError is Map && decodedError['error'] is String) {
            detail = decodedError['error'] as String;
          }
        } catch (_) {}
        throw StateError(
          detail.isEmpty
              ? '服务器返回 ${response.statusCode}'
              : '服务器返回 ${response.statusCode}：$detail',
        );
      }
      final decoded = jsonDecode(text);
      return decoded is Map
          ? Map<String, dynamic>.from(decoded)
          : <String, dynamic>{};
    } finally {
      client.close(force: true);
    }
  }
}

class _SyncAuthFailure implements Exception {
  const _SyncAuthFailure();
}
