import 'dart:async';

import 'package:flutter/foundation.dart';

import 'core_bridge.dart';
import 'local_store.dart';
import 'source_modules.dart';
import 'webview_bridge.dart';

/// 背景自動驗證（+210 第 8 項）：冷啟動首頁出咗之後閒置時，背景逐個
/// 靜默驗證未驗證／超過 24 小時嘅模組，唔使人手逐個入 AuthHub 撳。
///
/// - 只驗申報咗 browserFetch 或 verifyUrl 嘅已安裝模組（同 AuthHub
///   一鍵驗證同一批），逐個串行，經 WebViewBridge.verifyHeadless
///  （無頭 WebView，同無頭攞頁共用 _fetchLock，唔會同時開多個）。
/// - 攞到 clearance → 靜靜地登記橋接＋markVerified；探唔到挑戰跡象
///   → 當無需驗證，同樣 markVerified；兩種都唔出聲打擾用戶，只喺
///   AuthHub 顯示「已靜默通過」。
/// - 只有明確有挑戰跡象、限時內攞唔到 clearance 嗰啲，先記入
///   needsInteraction，等 AuthHub／提示去彈返出嚟畀用戶人手撳，
///   而且只彈嗰幾個。絕對唔會用 JS 自動撳驗證框／過人機挑戰。
/// - 載入失敗／探測唔出（timedOut）唔標記、唔彈，下次閒置再試。
/// - 唔 block 首頁、唔喺用戶入咗詳情／播放頁嗰陣跑（AppShell 經
///   canRunNow 注入判斷；跑緊嗰陣用戶入咗其他頁，跑完手頭呢個就停）。
/// - 開關喺設定 › 代理 ›「背景自動驗證」（預設開）；關咗就完全唔跑，
///   回復返而家手動一鍵驗證。手動一鍵驗證保留做後備，唔刪。
class BackgroundVerifier extends ChangeNotifier {
  BackgroundVerifier._(this._repository, this._store);

  static BackgroundVerifier? _instance;
  static BackgroundVerifier? get instance => _instance;

  /// AppShell 冷啟動嗰陣建立唯一實例；未建立前 instance 係 null，
  /// 觸發方（例如 SelfHealGuide）見到 null 就唔做嘢。
  static BackgroundVerifier ensure(
    AppRepository repository,
    LocalStore store,
  ) => _instance ??= BackgroundVerifier._(repository, store);

  final AppRepository _repository;
  final LocalStore _store;

  /// 同 AuthHub 一鍵驗證一樣，超過呢個時間就算過期要重新驗。
  static const staleAfter = Duration(hours: 24);

  /// 冷啟動後等幾耐先開始第一輪（等首頁畫好、等用戶碌兩下）。
  static const _idleDelay = Duration(seconds: 20);

  /// 403 觸發入隊後等幾耐先跑（等緊頁面錯誤狀態穩定，唔好即刻搶）。
  static const _requestDelay = Duration(seconds: 10);

  /// 每次跑唔喺首頁嗰陣，隔幾耐再試。
  static const _deferDelay = Duration(minutes: 2);

  /// 每個模組無頭驗證嘅預算（載入＋poll 計埋）。
  static const _perSourceBudget = Duration(seconds: 30);

  bool _running = false;
  bool _started = false;
  Timer? _timer;
  String? _current;
  String _currentName = '';
  final _pending = <String>{};
  final _needsInteraction = <String>{};
  final _silentVerified = <String, DateTime>{};
  DateTime? _lastRunAt;
  bool _disposed = false;

  bool get running => _running;
  String? get current => _current;
  String get currentName => _currentName;
  Set<String> get needsInteraction => Set.unmodifiable(_needsInteraction);
  Map<String, DateTime> get silentVerified =>
      Map.unmodifiable(_silentVerified);
  DateTime? get lastRunAt => _lastRunAt;

  bool get enabled => _store.backgroundAutoVerify && WebViewBridge.supported;

  /// 用戶而家係咪喺首頁根部（由 AppShell 注入：入咗詳情／播放頁就
  /// 回 false）。null＝無注入，當可以跑。
  bool Function()? canRunNow;

  /// 今輪新加入 needsInteraction 嗰陣叫一次（AppShell 用嚟彈一次
  /// SnackBar 提用戶去 AuthHub 人手驗嗰幾個）。
  VoidCallback? onNeedsInteraction;

  /// 冷啟動後閒置觸發：AppShell 首頁出咗之後叫一次，多次叫只算一次。
  void startIdle() {
    if (_started) return;
    _started = true;
    _schedule(_idleDelay);
  }

  /// 返到前台嗰陣再試一次（例如上一輪因為用戶喺播放頁而延期咗）。
  void requestRun() {
    if (_running || _disposed) return;
    _schedule(const Duration(seconds: 5));
  }

  /// 403／驗證過期嗰陣觸發（SelfHealGuide 偵測到挑戰錯誤嗰陣叫）：
  /// 只入隊，唔即刻開 WebView；實際跑嗰陣先再檢查開關同首頁狀態。
  void requestVerify(String source) {
    if (source.isEmpty) return;
    _pending.add(source);
    if (!_running) _schedule(_requestDelay);
  }

  /// 用戶喺 AuthHub 手動驗證完某個模組之後，唔再將佢列為需人手驗。
  void clearNeedsInteraction(String source) {
    if (_needsInteraction.remove(source)) notifyListeners();
  }

  void _schedule(Duration delay) {
    _timer?.cancel();
    _timer = Timer(delay, () => unawaited(_run()));
  }

  Future<void> _run() async {
    if (_running || _disposed) return;
    if (!enabled) return;
    if (canRunNow != null && !canRunNow!()) {
      _schedule(_deferDelay);
      return;
    }
    _running = true;
    _lastRunAt = DateTime.now();
    notifyListeners();
    final addedNeedsInteraction = <String>{};
    try {
      final queue = await _staleQueue();
      for (final module in queue) {
        if (_disposed || !enabled) break;
        // 用戶入咗其他頁：跑完手頭呢個就停，剩低嘅下次再跑。
        if (canRunNow != null && !canRunNow!()) break;
        _current = module.id;
        _currentName = module.displayName;
        notifyListeners();
        HeadlessVerifyOutcome outcome;
        try {
          outcome = await WebViewBridge.verifyHeadless(
            _repository,
            module.id,
            budget: _perSourceBudget,
          );
        } catch (_) {
          outcome = HeadlessVerifyOutcome.timedOut;
        }
        if (_disposed) break;
        switch (outcome) {
          case HeadlessVerifyOutcome.success:
          case HeadlessVerifyOutcome.noChallenge:
            // 靜默通過：記低已驗證，24 小時內唔再排佢。
            await _store.markVerified(module.id);
            _silentVerified[module.id] = DateTime.now();
            _needsInteraction.remove(module.id);
          case HeadlessVerifyOutcome.needsInteraction:
            if (_needsInteraction.add(module.id)) {
              addedNeedsInteraction.add(module.id);
            }
          case HeadlessVerifyOutcome.timedOut:
          case HeadlessVerifyOutcome.unavailable:
            break;
        }
        _current = null;
        _currentName = '';
        notifyListeners();
      }
    } catch (_) {
      // 攞模組清單失敗：今輪靜靜地收起，下次觸發再試。
    } finally {
      _current = null;
      _currentName = '';
      _running = false;
      notifyListeners();
    }
    if (addedNeedsInteraction.isNotEmpty) onNeedsInteraction?.call();
  }

  /// 待驗隊列：已安裝＋申報咗 browserFetch／verifyUrl＋超過 24 小時
  /// 未驗（同 AuthHub 一鍵驗證同一準則）；403 入隊嘅排先。
  Future<List<SourceModule>> _staleQueue() async {
    final now = DateTime.now();
    List<SourceModule> modules;
    try {
      modules = await _repository.modules();
    } catch (_) {
      return const [];
    }
    bool stale(SourceModule module) {
      final at = _store.verifiedAt(module.id);
      return at == null || now.difference(at) > staleAfter;
    }

    final queue = modules
        .where(
          (module) =>
              module.installed &&
              (module.browserFetch || module.verifyUrl.isNotEmpty) &&
              stale(module),
        )
        .toList();
    queue.sort((a, b) {
      final ap = _pending.contains(a.id) ? 0 : 1;
      final bp = _pending.contains(b.id) ? 0 : 1;
      return ap.compareTo(bp);
    });
    _pending.clear();
    return queue;
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    super.dispose();
  }
}
