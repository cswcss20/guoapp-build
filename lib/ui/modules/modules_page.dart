import 'dart:async';
import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

import '../../core_bridge.dart';
import '../../library_sync.dart';
import '../../local_store.dart';
import '../../models.dart';
import '../../module_updates.dart';
import '../../source_modules.dart';
import '../../store_gate.dart';
import '../../webview_bridge.dart';
import '../app_scope.dart';
import '../redeem_dialog.dart';
import '../settings/captcha_account_view.dart';
import '../settings/settings_rows.dart';
import 'module_install.dart';
import '../../zh_script.dart';
import '../shell/app_shell.dart' show openPage;
import 'auth_hub_page.dart';
import 'browser_auth_view.dart';
import 'module_form_login_view.dart';
import 'module_settings_view.dart';
import '../widgets/bar_button.dart';
import '../widgets/focus_ring.dart';
import '../widgets/form_text_field.dart';
import '../widgets/group_card.dart';
import '../widgets/scroll_arrows.dart';
import '../widgets/search_field.dart';
import '../widgets/skeleton.dart';

class ModulesPage extends StatefulWidget {
  const ModulesPage({super.key, required this.store});
  final LocalStore store;

  @override
  State<ModulesPage> createState() => _ModulesPageState();
}

ModuleIndexEntry? _updateFor(SourceModule module, ModuleIndexEntry? entry) =>
    entry != null && isNewerModuleVersion(entry.version, module.version)
    ? entry
    : null;

Map<String, String> _missingSources(
  LocalStore store,
  AppRepository repository,
) {
  final records = store.missingSourceRecords();
  final downloads = repository.missingSourceDownloads();
  final sources = {
    ...records.follows.keys,
    ...records.history.keys,
    ...downloads.keys,
  }.toList()..sort();
  String describe(String source) => [
    if (records.follows[source] case final count?) '追剧 $count 部',
    if (records.history[source] case final count?) '观看记录 $count 条',
    if (downloads[source] case final count?) '下载 $count 集',
  ].join('，');
  return {for (final source in sources) source: describe(source)};
}

List<SourceModule> _arranged(List<SourceModule> modules, List<String> order) {
  final byId = {for (final module in modules) module.id: module};
  return [for (final id in order) ?byId.remove(id), ...byId.values];
}

/// 模組分組（同探索頁來源選擇器一致）：小說優先，其次圖片，
/// 其次漫畫，其次限制級，其餘正常影視。回傳 0/1/2/3/4 對應
/// [_groupTitles] 次序。adult 仍控制權益把關，只係分組唔入
/// 限制級組。
int _moduleGroup({
  required bool adult,
  required bool comic,
  required bool image,
  required bool novel,
}) => novel
    ? 4
    : image
    ? 3
    : comic
    ? 2
    : adult
    ? 1
    : 0;

const _groupTitles = ['正常影视', '限制级', '漫画', '图片', '小说'];

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({
    required this.title,
    required this.count,
    this.onSelectAll,
  });
  final String title;
  final int count;

  /// 批量模式時右邊的「全选本组」掣；null 唔顯示。
  final VoidCallback? onSelectAll;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 2),
      child: Row(
        spacing: 8,
        children: [
          Text(
            zh(title),
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w700,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          Text(
            '$count',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          if (onSelectAll case final onSelectAll?) ...[
            const Spacer(),
            TextButton(
              onPressed: onSelectAll,
              child: Text(zh('全选本组')),
            ),
          ],
        ],
      ),
    );
  }
}

/// 已安裝 tab 篩選：全部／已啟用／已停用／需登入／18+。
enum _ModuleFilter { all, enabled, disabled, needsLogin, adult }

const _tabLabels = ['已安装', '在线仓库', '内置', '手动'];

class _ModulesPageState extends State<ModulesPage>
    with SingleTickerProviderStateMixin {
  late final _tabs = TabController(length: _tabLabels.length, vsync: this)
    ..addListener(_tabChanged);
  List<SourceModule>? _modules;

  /// 健康檢查結果：模組 id → (成功, 延遲毫秒)；未檢查唔喺入面。
  final _health = <String, (bool, int)>{};
  bool _checkingHealth = false;

  Future<void> _checkHealth() async {
    final modules = _modules;
    if (modules == null || _checkingHealth) return;
    setState(() => _checkingHealth = true);
    final installed = modules.where((m) => m.installed).toList();
    final latency = {..._store.sourceLatency};
    for (final module in installed) {
      if (!mounted) return;
      final watch = Stopwatch()..start();
      var ok = false;
      try {
        final categories = await _repository
            .categories(module.id, force: true)
            .timeout(const Duration(seconds: 15));
        ok = categories.isNotEmpty;
      } catch (_) {
        ok = false;
      }
      watch.stop();
      final ms = watch.elapsedMilliseconds;
      if (ok) latency[module.id] = ms;
      if (mounted) setState(() => _health[module.id] = (ok, ms));
    }
    await saveSetting(context, () => _store.setSourceLatency(latency));
    if (mounted) setState(() => _checkingHealth = false);
  }
  List<String>? _moving;
  String? _error;
  ModuleStore? _index;
  String? _indexError;
  bool _busy = false;
  final _groupsScope = FocusScopeNode(
    debugLabel: 'modules-groups',
    traversalEdgeBehavior: TraversalEdgeBehavior.parentScope,
  );
  final _detailScope = FocusScopeNode(
    debugLabel: 'modules-detail',
    traversalEdgeBehavior: TraversalEdgeBehavior.parentScope,
  );
  final _groupFocus = [for (final _ in _tabLabels) FocusNode()];
  var _detailFocused = false;
  final _searchController = TextEditingController();
  var _query = '';

  /// 已安裝 tab 篩選同批量管理狀態。
  var _filter = _ModuleFilter.all;
  var _batchMode = false;
  final _selected = <String>{};

  LocalStore get _store => widget.store;

  AppRepository get _repository => AppScope.of(context).repository;

  StoreGate get _gate => StoreGate(_store, _repository);

  bool _lastPaired = false;
  bool _lastAdult = false;

  /// 登入狀態或權益變咗（例如喺帳號頁登入/兌換完返嚟）就刷新
  /// 索引，鎖定標記先跟得上。
  void _onStoreChanged() {
    final state = _store.syncState;
    if (state.paired == _lastPaired && state.adultUnlocked == _lastAdult) {
      return;
    }
    _lastPaired = state.paired;
    _lastAdult = state.adultUnlocked;
    if (mounted) unawaited(_loadIndex());
  }

  /// 瀏覽器登入保存成功後即刻同步一次站方收藏入追劇（模組冇 library
  /// 能力時 LibrarySync 會自行略過）。失敗靜默，追劇頁有手動同步掣。
  void _syncLibrary(String source) {
    if (!mounted) return;
    unawaited(
      LibrarySync(
        _repository,
        _store,
      ).run(source).catchError((Object _) => const LibrarySyncResult()),
    );
  }

  bool get _canInstall => !_store.locked && !_busy;

  @override
  void initState() {
    super.initState();
    _lastPaired = _store.syncState.paired;
    _lastAdult = _store.syncState.adultUnlocked;
    _store.addListener(_onStoreChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _refresh();
      _loadIndex();
    });
  }

  @override
  void dispose() {
    _store.removeListener(_onStoreChanged);
    _tabs.dispose();
    _groupsScope.dispose();
    _detailScope.dispose();
    for (final node in _groupFocus) {
      node.dispose();
    }
    _searchController.dispose();
    super.dispose();
  }

  void _tabChanged() {
    if (!_tabs.indexIsChanging) {
      setState(() {
        // 離開已安裝 tab 就退出批量模式，唔好帶住選取狀態去第二頁。
        if (_tabs.index != 0 && _batchMode) {
          _batchMode = false;
          _selected.clear();
        }
      });
    }
  }

  Future<void> _refresh() async {
    try {
      final modules = await _repository.modules();
      if (mounted) {
        setState(() {
          _modules = modules;
          _error = null;
        });
      }
    } catch (failure) {
      if (mounted) setState(() => _error = '$failure');
    }
  }

  Future<void> _loadIndex() async {
    setState(() {
      _index = null;
      _indexError = null;
    });
    try {
      final index = await _gate.fetchIndex();
      if (mounted) setState(() => _index = index);
    } catch (failure) {
      if (mounted) setState(() => _indexError = '$failure');
    }
  }

  void _show(String message) {
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Future<void> _run(Future<void> Function() work) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await work();
    } catch (failure) {
      _show('$failure');
    } finally {
      if (mounted) setState(() => _busy = false);
      await _refresh();
    }
  }

  ModuleIndexEntry? _freshEntry(ModuleIndexEntry entry) {
    for (final candidate in _index?.entries ?? const <ModuleIndexEntry>[]) {
      if (candidate.id == entry.id && candidate.bundled == entry.bundled) {
        return candidate;
      }
    }
    return null;
  }

  /// 線上安裝先過商店閘門：未登入出登入提示，鎖定出贊助碼
  /// 對話框（兌換成功刷新索引後繼續下載）。內置模組唔使下載，
  /// 直行。真正下載經 StoreGate（伺服器優先）。
  Future<void> _installIndexed(ModuleIndexEntry entry) async {
    if (!entry.bundled) {
      final gate = _gate;
      if (!gate.loggedIn) {
        await showLoginPromptDialog(context, _store);
        return;
      }
      if (gate.needsRedeem(entry)) {
        final unlocked = await showRedeemDialog(context, _store);
        if (!unlocked || !mounted) return;
        await _loadIndex();
        if (!mounted) return;
        entry = _freshEntry(entry) ?? entry.copyWith(locked: false);
        _show(zh('已解鎖，正在下載 ${entry.name}'));
      }
    }
    await _run(
      () async => _install(
        await _gate.prepareIndexed(entry),
        origin: entry.bundled ? 'builtin' : 'store',
      ),
    );
  }

  Future<void> _install(SourceModule module, {String origin = ''}) async {
    if (!mounted) return;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (_) => _ModuleDialog(module: module, install: true),
    );
    if (accepted != true) return;
    _show(
      await _applyInstall(module, origin: origin) ??
          zh('${module.name} 已安装'),
    );
  }

  Future<String?> _applyInstall(SourceModule module, {String origin = ''}) =>
      applyModuleInstall(_repository, _store, module, origin: origin);

  Future<void> _installAll(List<ModuleIndexEntry> entries) async {
    final gate = _gate;
    if (!gate.loggedIn && entries.any((entry) => !entry.bundled)) {
      await showLoginPromptDialog(context, _store);
      return;
    }
    final downloadable = [
      for (final entry in entries)
        if (gate.canDownload(entry)) entry,
    ];
    final lockedCount = entries.length - downloadable.length;
    if (downloadable.isEmpty) {
      _show(zh('未安裝的站源都需要贊助碼解鎖，撳個別站源的「解鎖」兌換'));
      return;
    }
    final accepted = await showDialog<bool>(
      context: context,
      builder: (_) => BatchInstallDialog(
        entries: downloadable,
        title: '安装 ${downloadable.length} 个站源？',
        message: lockedCount > 0
            ? '这些站源会逐个安装并启用。另有 $lockedCount 个需要贊助碼解鎖，今次會跳過。'
            : '这些站源会逐个安装并启用。',
      ),
    );
    if (accepted != true) return;
    final epoch = _store.profileEpoch;
    await _run(
      () async => _show(
        (await installIndexedModules(
          _repository,
          _store,
          downloadable,
          canContinue: () => !_store.locked && _store.profileEpoch == epoch,
        )).message,
      ),
    );
  }

  /// 一鍵更新全部：跟單個更新同一閘門——未登入出登入提示唔
  /// 開始；需要贊助碼解鎖的跳過（總結提示）；其餘逐個經
  /// BatchUpdateDialog 顯示進度更新，保留啟用狀態同設定。
  Future<void> _updateAll(List<ModuleUpdate> updates) async {
    final gate = _gate;
    if (!gate.loggedIn && updates.any((update) => !update.latest.bundled)) {
      await showLoginPromptDialog(context, _store);
      return;
    }
    final downloadable = [
      for (final update in updates)
        if (gate.canDownload(update.latest)) update,
    ];
    final lockedCount = updates.length - downloadable.length;
    if (downloadable.isEmpty) {
      _show(zh('可更新的站源都需要贊助碼解鎖，撳個別站源的「更新」兌換'));
      return;
    }
    final epoch = _store.profileEpoch;
    await _run(() async {
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => BatchUpdateDialog(
          updates: downloadable,
          repository: _repository,
          store: _store,
          skippedLocked: lockedCount,
          canContinue: () => !_store.locked && _store.profileEpoch == epoch,
        ),
      );
    });
  }

  Future<void> _installFile() => _run(() async {
    final file = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: ['zip'],
    );
    if (file == null) return;
    var location = file.path;
    if (location == null) {
      final size = await file.length();
      if (size == null || size > 8 * 1024 * 1024) {
        throw AppFailure(zh('安装包过大或无法读取'));
      }
      location = path.join(
        (await getApplicationCacheDirectory()).path,
        'module-picked.zip',
      );
      await File(location).writeAsBytes(await file.readAsBytes());
    }
    await _install(
      await _repository.prepareModule(file: location),
      origin: 'local',
    );
  });

  /// 桌面拖拽導入：將模組 zip 拖入模組頁即安裝（Windows/macOS/Linux）。
  Future<void> _installDropped(List<String> paths) async {
    for (final dropped in paths) {
      if (!dropped.toLowerCase().endsWith('.zip')) continue;
      await _run(() async {
        await _install(
          await _repository.prepareModule(file: dropped),
          origin: 'local',
        );
      });
    }
  }

  Future<void> _installAddress() async {
    final address = await showDialog<String>(
      context: context,
      builder: (_) => const _AddressDialog(),
    );
    if (address == null || address.isEmpty) return;
    await _run(
      () async => _install(
        await _repository.prepareModule(url: address),
        origin: 'local',
      ),
    );
  }

  Future<void> _uninstall(SourceModule module) async {
    // 內置模組隨安裝包派送，唔可以卸載，只可以停用（核心亦會拒絕）。
    if (module.bundled) return;
    if (await _confirmUninstall(module)) await _remove(module);
  }

  Future<bool> _confirmUninstall(SourceModule module) async {
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(zh('卸载 ${module.name}？')),
        content: Text(zh('该站源的追剧、观看记录和已下载视频会保留，但在重新安装前不再显示，正在下载的集会暂停。')),
        actions: [
          FocusRing(
            radius: 20,
            child: TextButton(
              autofocus: true,
              onPressed: () => Navigator.pop(context, false),
              child: Text(zh('取消')),
            ),
          ),
          FocusRing(
            radius: 20,
            child: FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(zh('卸载')),
            ),
          ),
        ],
      ),
    );
    return accepted == true;
  }

  Future<void> _remove(SourceModule module) => _run(() async {
    if (module.bundled) return; // 內置模組唔可以卸載，只可以停用。
    if (_repository.supportsDownloads && SourceSite.isAvailable(module.id)) {
      await _repository.controlDownloads('pauseSource', id: module.id);
    }
    await _repository.uninstallModule(module.id);
    _show(zh('${module.name} 已卸载'));
  });

  Future<void> _toggle(SourceModule module, bool value) {
    final repository = _repository;
    return saveSetting(context, () async {
      await _store.setSourceEnabled(module.id, value);
      if (!value && repository.supportsDownloads) {
        await repository.controlDownloads('pauseSource', id: module.id);
      }
    });
  }

  ValueChanged<bool>? _toggleFor(SourceModule module) =>
      module.error.isEmpty && SourceSite.isAvailable(module.id)
      ? (value) => _toggle(module, value)
      : null;

  Future<void> _details(SourceModule module) => showDialog<void>(
    context: context,
    builder: (_) => _ModuleDialog(module: module, install: false),
  );

  Future<void> _menu(SourceModule module, ModuleIndexEntry? update) =>
      showDialog<void>(
        context: context,
        builder: (menu) => ListenableBuilder(
          listenable: _store,
          builder: (menu, _) {
            final enabled = _canInstall;
            return _ModuleMenu(
              module: module,
              update: update,
              enabled: _store.sourceEnabled(module.id),
              onToggle: _toggleFor(module),
              store: _store,
              onLibrarySync: () => _syncLibrary(module.id),
              onUpdate: update != null && enabled
                  ? () {
                      Navigator.pop(menu);
                      _installIndexed(update);
                    }
                  : null,
              onUninstall: enabled
                  ? () async {
                      if (!await _confirmUninstall(module) || !menu.mounted) {
                        return;
                      }
                      Navigator.pop(menu);
                      await _remove(module);
                    }
                  : null,
            );
          },
        ),
      );

  Widget _list(List<Widget> children) => ListView.separated(
    padding: AppScope.of(context).television
        ? const EdgeInsets.fromLTRB(24, 8, televisionInset, 27)
        : const EdgeInsets.fromLTRB(16, 8, 16, 24),
    itemCount: children.length,
    itemBuilder: (_, index) => children[index],
    separatorBuilder: (_, _) => const SizedBox(height: 12),
  );

  /// 搜尋過濾：名稱或標識包含關鍵字（唔分大小寫）。
  bool _matches(String name, String id) {
    final query = _query.trim().toLowerCase();
    return query.isEmpty ||
        name.toLowerCase().contains(query) ||
        id.toLowerCase().contains(query);
  }

  /// 已安裝/線上倉庫 tab 頂部搜尋框，輸入即時過濾。
  Widget _searchBar() => Padding(
    padding: AppScope.of(context).television
        ? const EdgeInsets.fromLTRB(24, 8, televisionInset, 4)
        : const EdgeInsets.fromLTRB(16, 8, 16, 4),
    child: SearchField(
      hint: '搜索模块名称或标识',
      controller: _searchController,
      onChanged: (value) => setState(() => _query = value),
      onSubmitted: (_) {},
    ),
  );

  bool get _searchableTab => _tabs.index == 0 || _tabs.index == 1;

  /// 「需登入」判定同登入與驗證專頁一致：manifest 有 auth 申報
  /// （含 authUrl fallback）而且有 account 能力。
  bool _needsLogin(SourceModule module) =>
      module.effectiveAuth != null &&
      module.capabilities.contains('account');

  bool _matchesFilter(_ModuleFilter filter, SourceModule module) =>
      switch (filter) {
        _ModuleFilter.all => true,
        _ModuleFilter.enabled => _store.sourceEnabled(module.id),
        _ModuleFilter.disabled => !_store.sourceEnabled(module.id),
        _ModuleFilter.needsLogin => _needsLogin(module),
        _ModuleFilter.adult => module.adult,
      };

  List<SourceModule> _selectedModules(List<SourceModule> modules) => [
    for (final module in modules)
      if (_selected.contains(module.id)) module,
  ];

  void _toggleSelected(String id) => setState(() {
    if (!_selected.remove(id)) _selected.add(id);
  });

  /// 全選／取消全選一組模組（本組或當前可見清單共用）。
  void _toggleSelectAll(List<SourceModule> group) => setState(() {
    final ids = group.map((module) => module.id);
    if (group.isNotEmpty && ids.every(_selected.contains)) {
      _selected.removeAll(ids);
    } else {
      _selected.addAll(ids);
    }
  });

  /// 批量啟用／停用：逐個行返單個開關嘅邏輯（停用時暫停該源下載）。
  Future<void> _batchSetEnabled(
    List<SourceModule> modules,
    bool value,
  ) async {
    final targets = _selectedModules(modules)
        .where(
          (module) =>
              _toggleFor(module) != null &&
              _store.sourceEnabled(module.id) != value,
        )
        .toList();
    if (targets.isEmpty) {
      _show(zh(value ? '所选模块已全部启用' : '所选模块已全部停用'));
      return;
    }
    await _run(() async {
      for (final module in targets) {
        await _store.setSourceEnabled(module.id, value);
        if (!value && _repository.supportsDownloads) {
          await _repository.controlDownloads('pauseSource', id: module.id);
        }
      }
      _show(zh(value ? '已启用 ${targets.length} 个模块' : '已停用 ${targets.length} 个模块'));
    });
  }

  /// 批量卸載：先確認（列明數目），再逐個行返單個卸載嘅邏輯
  /// （暫停下載→uninstallModule，同步 tombstone 照舊）；內置模組
  /// 自動跳過，唔會卸載。
  Future<void> _batchUninstall(List<SourceModule> modules) async {
    // 內置模組唔可以卸載：批量卸載自動跳過，只可以停用。
    final selected = _selectedModules(modules);
    final targets = [
      for (final module in selected)
        if (!module.bundled) module,
    ];
    final skipped = selected.length - targets.length;
    if (targets.isEmpty) {
      if (skipped > 0) _show(zh('所选均为内置模块，只能停用不能卸载'));
      return;
    }
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(zh('卸载 ${targets.length} 个模块？')),
        content: Text(
          zh(
            '这些站源的追剧、观看记录和已下载视频会保留，但在重新安装前不再显示，正在下载的集会暂停。'
            '${skipped > 0 ? '另有 $skipped 个内置模块只能停用，今次会跳过。' : ''}',
          ),
        ),
        actions: [
          FocusRing(
            radius: 20,
            child: TextButton(
              autofocus: true,
              onPressed: () => Navigator.pop(context, false),
              child: Text(zh('取消')),
            ),
          ),
          FocusRing(
            radius: 20,
            child: FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(zh('卸载')),
            ),
          ),
        ],
      ),
    );
    if (accepted != true) return;
    await _run(() async {
      for (final module in targets) {
        if (_repository.supportsDownloads &&
            SourceSite.isAvailable(module.id)) {
          await _repository.controlDownloads('pauseSource', id: module.id);
        }
        await _repository.uninstallModule(module.id);
      }
      _selected.removeAll(targets.map((module) => module.id));
      _show(zh('已卸载 ${targets.length} 个模块'));
    });
  }

  /// 已安裝 tab 頂部篩選列：chips（跟搜尋框一齊過濾）＋批量管理入口。
  Widget _filterBar(List<SourceModule> modules) {
    int count(_ModuleFilter filter) => modules
        .where(
          (module) =>
              _matches(module.name, module.id) &&
              _matchesFilter(filter, module),
        )
        .length;
    Widget chip(_ModuleFilter filter, String label) => ChoiceChip(
      label: Text(zh('$label ${count(filter)}')),
      selected: _filter == filter,
      onSelected: (_) => setState(() => _filter = filter),
    );
    return Row(
      children: [
        Expanded(
          child: HorizontalScrollArrows(
            builder: (context, controller) => SingleChildScrollView(
              controller: controller,
              scrollDirection: Axis.horizontal,
              child: Row(
                spacing: 8,
                children: [
                  chip(_ModuleFilter.all, '全部'),
                  chip(_ModuleFilter.enabled, '已启用'),
                  chip(_ModuleFilter.disabled, '已停用'),
                  chip(_ModuleFilter.needsLogin, '需登录'),
                  chip(_ModuleFilter.adult, '18+'),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        if (_batchMode)
          FilledButton.tonalIcon(
            onPressed: () => setState(() {
              _batchMode = false;
              _selected.clear();
            }),
            icon: const Icon(Icons.check_rounded),
            label: Text(zh('完成批量')),
          )
        else
          OutlinedButton.icon(
            onPressed: modules.isEmpty
                ? null
                : () => setState(() => _batchMode = true),
            icon: const Icon(Icons.checklist_rounded),
            label: Text(zh('批量管理')),
          ),
      ],
    );
  }

  /// 批量模式底部浮動操作列：已選數、全選當前、批量啟用／停用／卸載。
  Widget _batchBar(List<SourceModule> modules, List<SourceModule> visible) {
    final theme = Theme.of(context);
    final enabled = !_busy && _selected.isNotEmpty;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
        child: Material(
          elevation: 3,
          borderRadius: BorderRadius.circular(24),
          color: theme.colorScheme.surfaceContainerHigh,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  zh('已选 ${_selected.length} 个'),
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                TextButton(
                  onPressed: visible.isEmpty
                      ? null
                      : () => _toggleSelectAll(visible),
                  child: Text(zh('全选当前')),
                ),
                FilledButton.tonal(
                  onPressed: enabled
                      ? () => _batchSetEnabled(modules, true)
                      : null,
                  child: Text(zh('批量启用')),
                ),
                FilledButton.tonal(
                  onPressed: enabled
                      ? () => _batchSetEnabled(modules, false)
                      : null,
                  child: Text(zh('批量停用')),
                ),
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: theme.colorScheme.errorContainer,
                    foregroundColor: theme.colorScheme.onErrorContainer,
                  ),
                  onPressed: enabled ? () => _batchUninstall(modules) : null,
                  child: Text(zh('批量卸载')),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _reorder(List<SourceModule> modules, int from, int to) async {
    final ids = [for (final module in modules) module.id];
    ids.insert(to, ids.removeAt(from));
    setState(() => _moving = ids);
    await saveSetting(context, () => _store.setSourceOrder(ids));
    if (mounted) setState(() => _moving = null);
  }

  /// 分組顯示次序：組內跟 [modules] 原次序，組間按正常影視→
  /// 限制級→漫畫→圖片。拖動排序以此顯示次序為準寫回 sourceOrder。
  List<SourceModule> _grouped(List<SourceModule> modules) => [
    for (var group = 0; group < _groupTitles.length; group++)
      for (final module in modules)
        if (_moduleGroup(adult: module.adult, comic: module.comic, image: module.image, novel: module.novel) == group)
          module,
  ];

  Widget _reorderable(
    List<SourceModule> modules,
    List<Widget> header,
    Widget Function(SourceModule) card,
  ) {
    final display = _grouped(modules);
    // children 混入分組標題（不可拖）；拖動索引要換算回模組索引。
    final children = <Widget>[];
    final isModuleChild = <bool>[];
    var childIndex = 0;
    for (var group = 0; group < _groupTitles.length; group++) {
      final members = [
        for (final module in display)
          if (_moduleGroup(adult: module.adult, comic: module.comic, image: module.image, novel: module.novel) == group)
            module,
      ];
      if (members.isEmpty) continue;
      children.add(
        Padding(
          key: ValueKey('group-$group'),
          padding: const EdgeInsets.only(bottom: 12),
          child: _SectionHeader(
            title: _groupTitles[group],
            count: members.length,
          ),
        ),
      );
      isModuleChild.add(false);
      childIndex++;
      for (final module in members) {
        children.add(
          ReorderableDelayedDragStartListener(
            key: ValueKey(module.id),
            index: childIndex,
            child: Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: card(module),
            ),
          ),
        );
        isModuleChild.add(true);
        childIndex++;
      }
    }
    int moduleIndexOf(int child) =>
        isModuleChild.take(child).where((value) => value).length;
    return ReorderableListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      buildDefaultDragHandles: false,
      header: header.isEmpty
          ? null
          : Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Column(spacing: 12, children: header),
            ),
      onReorderItem: (from, to) {
        final fromModule = moduleIndexOf(from);
        var toModule = moduleIndexOf(to);
        if (from < to && isModuleChild[from]) toModule--;
        if (fromModule == toModule) return;
        _reorder(display, fromModule, toModule);
      },
      proxyDecorator: (child, _, animation) => ScaleTransition(
        scale: Tween(begin: 1.0, end: 1.03).animate(animation),
        child: Material(type: MaterialType.transparency, child: child),
      ),
      children: children,
    );
  }

  Widget _installedTab() {
    final modules = switch (_modules) {
      final loaded? => _arranged(
        loaded,
        _moving ?? [for (final site in SourceSite.allValues) site.id],
      ),
      null => null,
    };
    final enabled = _canInstall;
    final latest = <String, ModuleIndexEntry>{};
    for (final entry in _index?.entries ?? const <ModuleIndexEntry>[]) {
      final current = latest[entry.id];
      if (current == null ||
          isNewerModuleVersion(entry.version, current.version)) {
        latest[entry.id] = entry;
      }
    }
    Widget card(SourceModule module) => _InstalledCard(
      module: module,
      health: _health[module.id],
      update: _updateFor(module, latest[module.id]),
      enabled: _store.sourceEnabled(module.id),
      onToggle: _toggleFor(module),
      store: _store,
      onLibrarySync: () => _syncLibrary(module.id),
      onDetails: AppScope.of(context).television
          ? () => _menu(module, _updateFor(module, latest[module.id]))
          : () => _details(module),
      onUpdate: enabled ? () => _installIndexed(latest[module.id]!) : null,
      onUninstall: enabled ? () => _uninstall(module) : null,
      batchMode: _batchMode,
      selected: _selected.contains(module.id),
      onSelectToggle: () => _toggleSelected(module.id),
    );
    // 一鍵更新全部的數目跟啟動提示同一偵測（availableModuleUpdates，
    // 尊重「此版本不再提醒」）；冇可更新就唔出掣。
    final updates = availableModuleUpdates(
      modules ?? const [],
      _index?.entries ?? const [],
      ModuleUpdatePreferences(_store.preferences).ignored,
    );
    final header = [
      if (_error case final error?) _Note(error),
      if (updates.isNotEmpty)
        Align(
          alignment: Alignment.centerLeft,
          child: FocusRing(
            radius: 20,
            child: FilledButton.icon(
              onPressed: enabled ? () => _updateAll(updates) : null,
              icon: const Icon(Icons.cloud_upload_outlined),
              label: Text(zh('更新全部（${updates.length}）')),
            ),
          ),
        ),
      if (modules != null) _filterBar(modules),
    ];
    // 搜尋中唔俾拖動排序：過濾後嘅子集寫回 sourceOrder 會亂序。
    final visible = modules == null
        ? null
        : [
            for (final module in modules)
              if (_matches(module.name, module.id) &&
                  _matchesFilter(_filter, module))
                module,
          ];
    // 篩選中／批量模式唔俾拖動排序（同搜尋中一樣，子集寫回會亂序；
    // 批量模式撳行係選取，唔係拖動）。
    if (visible != null &&
        _query.trim().isEmpty &&
        _filter == _ModuleFilter.all &&
        !_batchMode &&
        visible.length > 1 &&
        !_store.locked &&
        !AppScope.of(context).television) {
      return _reorderable(visible, header, card);
    }
    final list = _list([
      ...header,
      if (visible == null && _error == null)
        const _Loading()
      else if (visible != null && visible.isEmpty && modules!.isEmpty)
        _Note(zh('还没有安装模块。站源以模块的形式提供，可以从在线仓库、内置或手动安装。'))
      else if (visible != null && visible.isEmpty)
        _Note(zh('没有符合的模块'))
      else if (visible != null)
        for (var group = 0; group < _groupTitles.length; group++)
          if (visible.any(
            (module) =>
                _moduleGroup(adult: module.adult, comic: module.comic, image: module.image, novel: module.novel) == group,
          )) ...[
            _SectionHeader(
              title: _groupTitles[group],
              count: visible
                  .where(
                    (module) =>
                        _moduleGroup(
                          adult: module.adult,
                          comic: module.comic,
                          image: module.image,
                          novel: module.novel,
                        ) ==
                        group,
                  )
                  .length,
              onSelectAll: _batchMode
                  ? () => _toggleSelectAll([
                      for (final module in visible)
                        if (_moduleGroup(
                              adult: module.adult,
                              comic: module.comic,
                              image: module.image,
                              novel: module.novel,
                            ) ==
                            group)
                          module,
                    ])
                  : null,
            ),
            for (final module in visible)
              if (_moduleGroup(adult: module.adult, comic: module.comic, image: module.image, novel: module.novel) ==
                  group)
                card(module),
          ],
    ]);
    if (!_batchMode || modules == null) return list;
    return Column(
      children: [
        Expanded(child: list),
        _batchBar(modules, visible ?? const []),
      ],
    );
  }

  Widget _catalogTab({required bool bundled}) {
    final enabled = _canInstall;
    final installed = {for (final module in _modules ?? const []) module.id};
    final installedVersions = {
      for (final module in _modules ?? const []) module.id: module.version,
    };
    final missing = _missingSources(_store, _repository);
    final warning = bundled ? '' : _index?.warning ?? '';
    final listed = [
      for (final entry in _index?.entries ?? const <ModuleIndexEntry>[])
        if (entry.bundled == bundled) entry,
    ];
    // 內置 tab 連已安裝嘅內置模組都列出（標示已安裝），等用戶
    // 知道邊啲係內置；線上倉庫照舊只列未安裝。
    final unordered = [
      for (final entry in listed)
        if (bundled || !installed.contains(entry.id)) entry,
    ];
    // 組內排序：有待恢復記錄的排前，其餘跟索引原次序（Dart sort
    // 唔穩定，加原索引做 tiebreak）。
    final entries = [
      for (var group = 0; group < _groupTitles.length; group++)
        ...([
              for (final (index, entry) in unordered.indexed)
                if (_moduleGroup(adult: entry.adult, comic: entry.comic, image: entry.image, novel: entry.novel) ==
                    group)
                  (index, entry),
            ]..sort((a, b) {
              final byMissing = (missing.containsKey(a.$2.id) ? 0 : 1)
                  .compareTo(missing.containsKey(b.$2.id) ? 0 : 1);
              return byMissing != 0 ? byMissing : a.$1.compareTo(b.$1);
            }))
            .map((pair) => pair.$2),
    ];
    // 線上倉庫跟搜尋框過濾顯示；「安裝全部」仍以全部未安裝為準。
    final visible = bundled
        ? entries
        : [
            for (final entry in entries)
              if (_matches(entry.name, entry.id)) entry,
          ];
    return _list([
      if (warning.isNotEmpty) _Note(warning),
      if (!bundled && entries.isNotEmpty)
        SettingsCard(
          children: [
            SettingsTile(
              icon: Icons.download_rounded,
              title: '安装全部站源',
              subtitle: '在线仓库里还有 ${entries.length} 个未安装',
              enabled: enabled,
              onTap: enabled ? () => _installAll(entries) : null,
            ),
          ],
        ),
      if (_indexError ?? _error case final error?)
        _Note(error)
      else if (_index == null || _modules == null)
        const _Loading()
      else if (listed.isEmpty && warning.isEmpty)
        _Note(zh(bundled ? '这个安装包没有内置模块。' : '仓库里还没有模块。'))
      else if (entries.isEmpty && listed.isNotEmpty)
        _Note(zh(bundled ? '内置模块都已安装。' : '仓库里的模块都已安装。'))
      else if (visible.isEmpty && entries.isNotEmpty)
        _Note(zh('没有符合的模块'))
      else
        for (var group = 0; group < _groupTitles.length; group++)
          if (visible.any(
            (entry) =>
                _moduleGroup(adult: entry.adult, comic: entry.comic, image: entry.image, novel: entry.novel) == group,
          )) ...[
            _SectionHeader(
              title: _groupTitles[group],
              count: visible
                  .where(
                    (entry) =>
                        _moduleGroup(adult: entry.adult, comic: entry.comic, image: entry.image, novel: entry.novel) ==
                        group,
                  )
                  .length,
            ),
            for (final entry in visible)
              if (_moduleGroup(adult: entry.adult, comic: entry.comic, image: entry.image, novel: entry.novel) == group)
                _IndexCard(
                  entry: entry,
                  records: missing[entry.id],
                  installedVersion: bundled
                      ? installedVersions[entry.id]
                      : null,
                  onInstall: enabled && !installed.contains(entry.id)
                      ? () => _installIndexed(entry)
                      : null,
                ),
          ],
    ]);
  }

  Widget _manualTab() {
    final enabled = _canInstall;
    return _list([
      GroupCard(
        children: [
          SettingsTile(
            title: '选择本地文件',
            enabled: enabled,
            onTap: enabled ? _installFile : null,
          ),
        ],
      ),
      GroupCard(
        children: [
          SettingsTile(
            title: '输入下载地址',
            enabled: enabled,
            onTap: enabled ? _installAddress : null,
          ),
        ],
      ),
    ]);
  }

  Widget? _refreshButton() => _tabs.index == 1
      ? BarButton(
          icon: Icons.refresh_rounded,
          tooltip: zh('刷新'),
          onPressed: _index == null && _indexError == null ? null : _loadIndex,
        )
      : null;

  Widget _tabBar() => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 4),
    child: TabBar(
      controller: _tabs,
      isScrollable: true,
      tabAlignment: TabAlignment.start,
      labelStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
      unselectedLabelStyle: const TextStyle(
        fontSize: 15,
        fontWeight: FontWeight.w500,
      ),
      tabs: [for (final label in _tabLabels) Tab(text: zh(label))],
    ),
  );

  Widget _body() => Column(
    children: [
      if (_busy) const LinearProgressIndicator(),
      if (_searchableTab) _searchBar(),
      Expanded(
        child: TabBarView(
          controller: _tabs,
          children: [
            _installedTab(),
            _catalogTab(bundled: false),
            _catalogTab(bundled: true),
            _manualTab(),
          ],
        ),
      ),
    ],
  );

  Widget _content() => switch (_tabs.index) {
    0 => _installedTab(),
    1 => _catalogTab(bundled: false),
    2 => _catalogTab(bundled: true),
    _ => _manualTab(),
  };

  void _select(int index) => _tabs.index = index;

  FocusNode? _detailTarget({required bool resume}) {
    final last = _detailScope.focusedChild;
    if (resume && last != null && last.canRequestFocus) return last;
    final first = FocusTraversalGroup.of(
      context,
    ).findFirstFocus(_detailScope, ignoreCurrentFocus: true);
    return first == _detailScope ? null : first;
  }

  KeyEventResult _onGroupsKey(KeyEvent event) {
    if (event is KeyUpEvent ||
        event.logicalKey != LogicalKeyboardKey.arrowRight) {
      return KeyEventResult.ignored;
    }
    final target = _detailTarget(resume: true);
    if (target == null) return KeyEventResult.ignored;
    revealFocus(target);
    return KeyEventResult.handled;
  }

  KeyEventResult _onDetailKey(KeyEvent event) {
    if (event is KeyUpEvent ||
        event.logicalKey != LogicalKeyboardKey.arrowLeft) {
      return KeyEventResult.ignored;
    }
    final focus = FocusManager.instance.primaryFocus;
    if (focus != null && focus.focusInDirection(TraversalDirection.left)) {
      return KeyEventResult.handled;
    }
    revealFocus(_groupFocus[_tabs.index]);
    return KeyEventResult.handled;
  }

  Widget _groupList() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(televisionInset, 27, 12, 0),
        child: SizedBox(
          height: 48,
          child: Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: const EdgeInsets.only(left: 8),
              child: Text(
                zh('模块'),
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ),
        ),
      ),
      Expanded(
        child: ScrollConfiguration(
          behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(televisionInset, 4, 16, 27),
            children: [
              for (final (index, label) in _tabLabels.indexed)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: SettingsGroupItem(
                    label: label,
                    selected: index == _tabs.index,
                    focusNode: _groupFocus[index],
                    autofocus: index == _tabs.index,
                    onTap: () => _select(index),
                    onFocus: () => _select(index),
                  ),
                ),
            ],
          ),
        ),
      ),
    ],
  );

  Widget _detail() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(24, 27, televisionInset, 0),
        child: SizedBox(
          height: 48,
          child: Row(
            children: [
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(
                    zh(_tabLabels[_tabs.index]),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
              ?_refreshButton(),
            ],
          ),
        ),
      ),
      if (_busy) const LinearProgressIndicator(),
      if (_searchableTab) _searchBar(),
      Expanded(
        child: KeyedSubtree(key: ValueKey(_tabs.index), child: _content()),
      ),
    ],
  );

  Widget _television() => PopScope(
    canPop: !_detailFocused,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) revealFocus(_groupFocus[_tabs.index]);
    },
    child: Scaffold(
      body: SafeArea(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: 280,
              child: Focus(
                canRequestFocus: false,
                skipTraversal: true,
                onKeyEvent: (_, event) => _onGroupsKey(event),
                child: FocusScope(node: _groupsScope, child: _groupList()),
              ),
            ),
            Expanded(
              child: Focus(
                canRequestFocus: false,
                skipTraversal: true,
                onFocusChange: (focused) =>
                    setState(() => _detailFocused = focused),
                onKeyEvent: (_, event) => _onDetailKey(event),
                child: FocusScope(node: _detailScope, child: _detail()),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _store,
    builder: (context, _) => AppScope.of(context).television
        ? _television()
        : Scaffold(
            appBar: AppBar(
              title: Text(zh('模块')),
              actions: [
                IconButton(
                  icon: _checkingHealth
                      ? const SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.monitor_heart_outlined),
                  tooltip: zh('健康检查'),
                  onPressed: _checkingHealth ? null : _checkHealth,
                ),
                IconButton(
                  icon: Icon(
                    _store.sortSourcesByLatency
                        ? Icons.sort_rounded
                        : Icons.sort_outlined,
                  ),
                  tooltip: zh('按延迟排序站源'),
                  onPressed: () => saveSetting(
                    context,
                    () => _store.setSortSourcesByLatency(
                      !_store.sortSourcesByLatency,
                    ),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.key_outlined),
                  tooltip: zh('登入與驗證'),
                  onPressed: () => openPage<void>(
                    context,
                    (_) => AuthHubPage(store: _store),
                  ),
                ),
                ?_refreshButton(),
                const SizedBox(width: 8),
              ],
              bottom: PreferredSize(
                preferredSize: const Size.fromHeight(48),
                child: _tabBar(),
              ),
            ),
            body: DropTarget(
              onDragDone: (details) => unawaited(
                _installDropped([
                  for (final file in details.files) file.path,
                ]),
              ),
              child: _body(),
            ),
          ),
  );
}

class _ModuleCard extends StatelessWidget {
  const _ModuleCard({
    required this.name,
    required this.adult,
    required this.version,
    required this.id,
    required this.body,
    this.locked = false,
    this.bundled = false,
    this.trailing,
    this.leading = const [],
    this.actions = const [],
    this.onTap,
  });
  final String name;
  final bool adult;
  final bool locked;
  final bool bundled;
  final String version;
  final String id;
  final List<Widget> body;
  final Widget? trailing;
  final List<Widget> leading;
  final List<Widget> actions;
  final VoidCallback? onTap;

  void _reveal(BuildContext context) {
    final box = context.findRenderObject();
    if (box is RenderBox && box.hasSize) {
      box.showOnScreen(rect: (Offset.zero & box.size).inflate(16));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final television = AppScope.of(context).television;
    final meta = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
      height: 1.35,
    );
    final footer = leading.isNotEmpty || actions.isNotEmpty;
    final bottom = footer ? 10.0 : 14.0;
    final details = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DefaultTextStyle.merge(
          style: theme.textTheme.titleMedium?.copyWith(fontSize: 18),
          child: _ModuleTitle(
            zh(name),
            adult: adult,
            locked: locked,
            bundled: bundled,
          ),
        ),
        const SizedBox(height: 2),
        Text(zh('版本：${version.isEmpty ? '未标注' : version}'), style: meta),
        Text(zh('标识：$id'), style: meta),
        if (body.isNotEmpty) ...[const SizedBox(height: 6), ...body],
      ],
    );
    final header = television
        ? Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: _televisionDetails(details, bottom)),
              if (trailing case final trailing?)
                Padding(
                  padding: const EdgeInsets.fromLTRB(0, 14, 12, 0),
                  child: trailing,
                ),
            ],
          )
        : Padding(
            padding: EdgeInsets.fromLTRB(18, 14, 12, bottom),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: details),
                ?trailing,
              ],
            ),
          );
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: (focused) {
        if (focused && television) _reveal(context);
      },
      child: GroupCard(
        children: [
          InkWell(
            onTap: television ? null : onTap,
            child: Column(
              children: [
                header,
                if (footer) ...[
                  Divider(
                    height: 1,
                    indent: 18,
                    endIndent: 18,
                    color: theme.colorScheme.outlineVariant.withValues(
                      alpha: 0.6,
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
                    child: Row(
                      spacing: 8,
                      children: [...leading, const Spacer(), ...actions],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _televisionDetails(Widget details, double bottom) {
    final padded = Padding(
      padding: EdgeInsets.fromLTRB(18, 14, 12, bottom),
      child: details,
    );
    final tap = onTap;
    if (tap == null) return padded;
    return TileFocus(
      builder: (focusNode) =>
          InkWell(focusNode: focusNode, onTap: tap, child: padded),
    );
  }
}

ButtonStyle _cardButton(ColorScheme colors, {bool primary = false}) =>
    FilledButton.styleFrom(
      visualDensity: VisualDensity.compact,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      backgroundColor: primary ? colors.primaryContainer : null,
      foregroundColor: primary ? colors.onPrimaryContainer : null,
    );

/// 按模組 manifest auth 申報決定登入入口：browser/form/captcha
/// 各出對應掣；冇申報行舊模組 fallback（見 effectiveAuth）。
/// 冇 account 能力或冇登入方式時回 null（唔出入口）。
Widget? _loginEntry(
  SourceModule module, {
  ButtonStyle? style,
  VoidCallback? onSaved,
}) {
  final auth = module.effectiveAuth;
  if (auth == null || !module.capabilities.contains('account')) return null;
  if (auth.isCaptcha) {
    return captchaAccountAvailable(module.id)
        ? CaptchaAccountButton(
            source: module.id,
            style: style,
            label: auth.entryLabel,
          )
        : null;
  }
  if (auth.isForm) {
    return ModuleFormLoginButton(
      source: module.id,
      style: style,
      label: auth.entryLabel,
      onSaved: onSaved,
    );
  }
  if (auth.isBrowser && WebViewBridge.supported) {
    return BrowserAuthButton(
      source: module.id,
      style: style,
      label: auth.entryLabel,
      onSaved: onSaved,
    );
  }
  return null;
}

/// 模組申報 browserFetch 時的「瀏覽器驗證」入口：主動行一次
/// verifySource 自愈流程，唔使等攞頁錯誤先觸發。
class _BrowserVerifyButton extends StatelessWidget {
  const _BrowserVerifyButton({required this.source, this.style});

  final String source;
  final ButtonStyle? style;

  @override
  Widget build(BuildContext context) {
    return FocusRing(
      radius: 20,
      child: FilledButton.tonalIcon(
        style: style,
        onPressed: () async {
          final repository = AppScope.of(context).repository;
          try {
            final ok = await repository.verifySource(source);
            if (ok) AppScope.of(context).store?.markVerified(source);
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text(zh(ok ? '浏览器验证完成' : '验证未完成'))),
              );
            }
          } catch (failure) {
            if (context.mounted) {
              ScaffoldMessenger.of(
                context,
              ).showSnackBar(SnackBar(content: Text('$failure')));
            }
          }
        },
        icon: const Icon(Icons.public_rounded),
        label: Text(zh('浏览器验证')),
      ),
    );
  }
}

class _InstalledCard extends StatelessWidget {
  const _InstalledCard({
    required this.module,
    this.health,
    required this.update,
    required this.enabled,
    required this.onToggle,
    required this.store,
    required this.onDetails,
    required this.onUpdate,
    required this.onUninstall,
    this.onLibrarySync,
    this.batchMode = false,
    this.selected = false,
    this.onSelectToggle,
  });
  final SourceModule module;
  final (bool, int)? health;
  final LocalStore store;
  final ModuleIndexEntry? update;
  final bool enabled;
  final ValueChanged<bool>? onToggle;
  final VoidCallback onDetails;
  final VoidCallback? onUpdate;
  final VoidCallback? onUninstall;
  final VoidCallback? onLibrarySync;

  /// 批量模式：開關掣換做 checkbox，撳行切換選取，唔出單個操作掣。
  final bool batchMode;
  final bool selected;
  final VoidCallback? onSelectToggle;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final television = AppScope.of(context).television;
    final card = _ModuleCard(
      name: module.name,
      adult: module.adult,
      bundled: module.bundled,
      version: module.version,
      id: module.id,
      body: [
        if (health != null)
          Text(
            zh(health!.$1 ? '健康 · ${health!.$2}ms' : '无响应 · ${health!.$2}ms'),
            style: TextStyle(
              color: health!.$1 ? colors.primary : colors.error,
              fontWeight: FontWeight.w600,
            ),
          ),
        if (module.error.isNotEmpty)
          Text(module.error, style: TextStyle(color: colors.error))
        else ...[
          if (module.description.isNotEmpty) Text(zh(module.description)),
          if (update case final update?)
            Text(
              zh('可更新到 ${update.version}'),
              style: TextStyle(color: colors.primary),
            ),
        ],
      ],
      trailing: batchMode
          ? Checkbox(
              value: selected,
              onChanged: (_) => onSelectToggle?.call(),
            )
          : television
          ? null
          : FocusRing(
              radius: 20,
              child: Switch(value: enabled, onChanged: onToggle),
            ),
      onTap: batchMode ? onSelectToggle : onDetails,
      leading: [
        if (!batchMode && !television)
          ?_loginEntry(
            module,
            style: _cardButton(colors),
            onSaved: onLibrarySync,
          ),
        if (!batchMode && !television && module.browserFetch && WebViewBridge.supported)
          _BrowserVerifyButton(source: module.id, style: _cardButton(colors)),
        if (!batchMode && !television && module.settings.isNotEmpty)
          ModuleSettingsButton(
            source: module.id,
            store: store,
            style: _cardButton(colors),
          ),
      ],
      actions: batchMode || television
          ? const []
          : [
              FocusRing(
                radius: 20,
                child: IconButton.filledTonal(
                  visualDensity: VisualDensity.compact,
                  tooltip: zh(
                    store.pinnedSources.contains(module.id)
                        ? '取消置顶'
                        : '置顶到源栏最前',
                  ),
                  onPressed: () async {
                    final pinned = [...store.pinnedSources];
                    if (pinned.contains(module.id)) {
                      pinned.remove(module.id);
                    } else {
                      pinned.insert(0, module.id);
                    }
                    await saveSetting(
                      context,
                      () => store.setPinnedSources(pinned),
                    );
                  },
                  icon: Icon(
                    store.pinnedSources.contains(module.id)
                        ? Icons.push_pin_rounded
                        : Icons.push_pin_outlined,
                  ),
                ),
              ),
              FocusRing(
                radius: 20,
                child: IconButton.filledTonal(
                  visualDensity: VisualDensity.compact,
                  tooltip: zh(
                    store.collapsedSources.contains(module.id)
                        ? '取消收起'
                        : '收起（探索不显示，搜索仍可选）',
                  ),
                  onPressed: () async {
                    final collapsed = [...store.collapsedSources];
                    if (collapsed.contains(module.id)) {
                      collapsed.remove(module.id);
                    } else {
                      collapsed.add(module.id);
                    }
                    await saveSetting(
                      context,
                      () => store.setCollapsedSources(collapsed),
                    );
                  },
                  icon: Icon(
                    store.collapsedSources.contains(module.id)
                        ? Icons.visibility_off_rounded
                        : Icons.visibility_outlined,
                  ),
                ),
              ),
              if (update != null) ...[
                FocusRing(
                  radius: 20,
                  child: FilledButton.tonalIcon(
                    style: _cardButton(colors, primary: true),
                    onPressed: onUpdate,
                    icon: const Icon(Icons.cloud_upload_outlined),
                    label: Text(zh('更新')),
                  ),
                ),
                // 內置模組唔出卸載掣，只可以停用（開關掣）。
                if (!module.bundled)
                  FocusRing(
                    radius: 20,
                    child: IconButton.filledTonal(
                      visualDensity: VisualDensity.compact,
                      tooltip: zh('卸载'),
                      onPressed: onUninstall,
                      icon: const Icon(Icons.delete_outline_rounded),
                    ),
                  ),
              ] else if (!module.bundled)
                FocusRing(
                  radius: 20,
                  child: FilledButton.tonalIcon(
                    style: _cardButton(colors),
                    onPressed: onUninstall,
                    icon: const Icon(Icons.delete_outline_rounded),
                    label: Text(zh('卸载')),
                  ),
                ),
            ],
    );
    return television && !enabled ? Opacity(opacity: 0.4, child: card) : card;
  }
}

class _IndexCard extends StatelessWidget {
  const _IndexCard({
    required this.entry,
    required this.records,
    required this.onInstall,
    this.installedVersion,
  });
  final ModuleIndexEntry entry;
  final String? records;
  final VoidCallback? onInstall;

  /// 內置 tab 專用：呢個內置模組已安裝時嘅實際版本（可能經商店
  /// 更新過，高過內置版本）；null 表示未安裝。
  final String? installedVersion;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final locked = entry.locked;
    final installed = installedVersion;
    return _ModuleCard(
      name: entry.name,
      adult: entry.adult,
      bundled: entry.bundled,
      locked: locked,
      version: installed ?? entry.version,
      id: entry.id,
      body: [
        if (entry.description.isNotEmpty) Text(zh(entry.description)),
        if (installed != null)
          Text(
            zh('已安装（内置模块，可在已安装页停用）'),
            style: TextStyle(color: colors.primary),
          ),
        if (locked)
          Text(
            zh('需要贊助碼解鎖先下載得'),
            style: TextStyle(color: colors.error),
          ),
        if (records != null)
          Text(zh('待恢复：$records'), style: TextStyle(color: colors.primary)),
      ],
      onTap: locked && installed == null ? onInstall : null,
      trailing: installed != null
          ? FocusRing(
              radius: 20,
              child: FilledButton.tonalIcon(
                style: _cardButton(colors),
                onPressed: null,
                icon: const Icon(Icons.check_rounded),
                label: Text(zh('已安装')),
              ),
            )
          : FocusRing(
              radius: 20,
              child: FilledButton.tonalIcon(
                style: _cardButton(colors, primary: true),
                onPressed: onInstall,
                icon: Icon(
                  locked ? Icons.lock_rounded : Icons.download_rounded,
                ),
                label: Text(zh(locked ? '解鎖' : '安装')),
              ),
            ),
    );
  }
}

class _ModuleTitle extends StatelessWidget {
  const _ModuleTitle(
    this.text, {
    required this.adult,
    this.locked = false,
    this.bundled = false,
  });
  final String text;
  final bool adult;
  final bool locked;
  final bool bundled;

  @override
  Widget build(BuildContext context) {
    if (!adult && !locked && !bundled) return Text(text);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Row(
      spacing: 8,
      children: [
        Flexible(child: Text(text)),
        if (bundled)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: colors.secondaryContainer,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              zh('内置'),
              style: theme.textTheme.labelSmall?.copyWith(
                color: colors.onSecondaryContainer,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        if (adult)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: colors.errorContainer,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              zh('限制级'),
              style: theme.textTheme.labelSmall?.copyWith(
                color: colors.onErrorContainer,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        if (locked)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: colors.secondaryContainer,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 2,
              children: [
                Icon(
                  Icons.lock_rounded,
                  size: 12,
                  color: colors.onSecondaryContainer,
                ),
                Text(
                  zh('未解鎖'),
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: colors.onSecondaryContainer,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

List<(String, String, int)> _moduleFacts(
  SourceModule module, {
  required bool install,
}) {
  final version = module.version.isEmpty ? '未标注' : module.version;
  return [
    (
      zh('版本'),
      install && module.installed
          ? zh(
              '${module.previous.isEmpty ? '未标注' : module.previous} → $version',
            )
          : zh(version),
      1,
    ),
    (zh('标识'), module.id, 1),
    (zh('内容分级'), zh(module.adult ? '限制级' : '非限制级'), 1),
    (zh('可访问的域名'), module.hosts.isEmpty ? zh('无') : module.hosts.join('\n'), 1),
    (
      zh('提供的功能'),
      zh(
        [
          '目录、详情和播放',
          for (final name in module.capabilities)
            moduleCapabilityNames[name] ?? name,
        ].join('、'),
      ),
      2,
    ),
  ];
}

class _ModuleFact extends StatelessWidget {
  const _ModuleFact(this.title, this.body);
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 4,
      children: [
        Text(title, style: Theme.of(context).textTheme.labelLarge),
        Text(body),
      ],
    ),
  );
}

class _ModuleDetails extends StatelessWidget {
  const _ModuleDetails({
    required this.module,
    required this.install,
    this.notes = const [],
  });
  final SourceModule module;
  final bool install;
  final List<Widget> notes;

  @override
  Widget build(BuildContext context) {
    final television = AppScope.of(context).television;
    final label = Theme.of(context).textTheme.labelLarge;
    final facts = _moduleFacts(module, install: install);
    final content = SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: television ? 4 : 0,
        children: [
          ...notes,
          if (module.description.isNotEmpty)
            television
                ? _FoldedText(zh(module.description), maxLines: 3)
                : Text(zh(module.description)),
          if (television)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Table(
                columnWidths: const {0: IntrinsicColumnWidth()},
                defaultVerticalAlignment: TableCellVerticalAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  for (final (title, body, lines) in facts)
                    TableRow(
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(right: 24, bottom: 12),
                          child: Text(title, style: label),
                        ),
                        Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: _FoldedText(
                            body,
                            maxLines: lines,
                            list: body.contains('\n'),
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            )
          else
            for (final (title, body, _) in facts) _ModuleFact(title, body),
        ],
      ),
    );
    return television ? SizedBox(width: 600, child: content) : content;
  }
}

class _FoldedText extends StatelessWidget {
  const _FoldedText(this.text, {required this.maxLines, this.list = false});
  final String text;
  final int maxLines;
  final bool list;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final items = list ? text.split('\n') : [text];
      final shown = items.first;
      final suffix = items.length > 1 ? ' +${items.length - 1}' : null;
      final painter = TextPainter(
        text: TextSpan(text: shown, style: DefaultTextStyle.of(context).style),
        maxLines: maxLines,
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
      )..layout(maxWidth: constraints.maxWidth);
      final folded = suffix != null || painter.didExceedMaxLines;
      painter.dispose();
      final label = Text(
        shown,
        maxLines: maxLines,
        overflow: TextOverflow.ellipsis,
      );
      final content = suffix == null
          ? label
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(child: label),
                Text(suffix),
              ],
            );
      if (!folded) return content;
      return FocusRing(
        radius: 8,
        scale: 1,
        child: InkWell(
          focusColor: Colors.transparent,
          borderRadius: BorderRadius.circular(8),
          onTap: () => showDialog<void>(
            context: context,
            builder: (_) => _FullTextDialog(text),
          ),
          child: content,
        ),
      );
    },
  );
}

class _FullTextDialog extends StatefulWidget {
  const _FullTextDialog(this.text);
  final String text;

  @override
  State<_FullTextDialog> createState() => _FullTextDialogState();
}

class _FullTextDialogState extends State<_FullTextDialog> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  KeyEventResult _onKey(KeyEvent event) {
    final step = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowUp => -120.0,
      LogicalKeyboardKey.arrowDown => 120.0,
      _ => null,
    };
    if (event is KeyUpEvent || step == null || !_scroll.hasClients) {
      return KeyEventResult.ignored;
    }
    final position = _scroll.position;
    _scroll.animateTo(
      (position.pixels + step).clamp(0, position.maxScrollExtent),
      duration: const Duration(milliseconds: 150),
      curve: Curves.easeOut,
    );
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    content: SizedBox(
      width: 600,
      child: Focus(
        autofocus: true,
        onKeyEvent: (_, event) => _onKey(event),
        child: SingleChildScrollView(
          controller: _scroll,
          child: Text(widget.text),
        ),
      ),
    ),
  );
}

class _ModuleDialog extends StatelessWidget {
  const _ModuleDialog({required this.module, required this.install});
  final SourceModule module;
  final bool install;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      zh(
        !install
            ? module.name
            : module.installed
            ? '更新 ${module.name}？'
            : '安装 ${module.name}？',
      ),
    ),
    content: _ModuleDetails(module: module, install: install),
    actions: [
      if (install) ...[
        FocusRing(
          radius: 20,
          child: TextButton(
            autofocus: true,
            onPressed: () => Navigator.pop(context, false),
            child: Text(zh('取消')),
          ),
        ),
        FocusRing(
          radius: 20,
          child: FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(zh(module.installed ? '更新' : '安装')),
          ),
        ),
      ] else
        FocusRing(
          radius: 20,
          child: TextButton(
            autofocus: true,
            onPressed: () => Navigator.pop(context),
            child: Text(zh('关闭')),
          ),
        ),
    ],
  );
}

class _ModuleMenu extends StatelessWidget {
  const _ModuleMenu({
    required this.module,
    required this.update,
    required this.enabled,
    required this.onToggle,
    required this.store,
    required this.onUpdate,
    required this.onUninstall,
    this.onLibrarySync,
  });
  final SourceModule module;
  final LocalStore store;
  final ModuleIndexEntry? update;
  final bool enabled;
  final ValueChanged<bool>? onToggle;
  final VoidCallback? onUpdate;
  final VoidCallback? onUninstall;
  final VoidCallback? onLibrarySync;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final toggle = onToggle;
    return AlertDialog(
      title: Text(zh(module.name)),
      content: _ModuleDetails(
        module: module,
        install: false,
        notes: [
          if (module.error.isNotEmpty)
            Text(module.error, style: TextStyle(color: colors.error)),
          if (update case final update?)
            Text(
              zh('可更新到 ${update.version}'),
              style: TextStyle(color: colors.primary),
            ),
        ],
      ),
      actions: [
        ?_loginEntry(module, onSaved: onLibrarySync),
        if (module.browserFetch && WebViewBridge.supported)
          _BrowserVerifyButton(source: module.id),
        if (module.settings.isNotEmpty)
          ModuleSettingsButton(source: module.id, store: store),
        if (update != null)
          FocusRing(
            radius: 20,
            child: FilledButton.tonalIcon(
              onPressed: onUpdate,
              icon: const Icon(Icons.cloud_upload_outlined),
              label: Text(zh('更新')),
            ),
          ),
        // 內置模組唔出卸載掣，只可以停用。
        if (!module.bundled)
          FocusRing(
            radius: 20,
            child: FilledButton.tonalIcon(
              autofocus: toggle == null,
              onPressed: onUninstall,
              icon: const Icon(Icons.delete_outline_rounded),
              label: Text(zh('卸载')),
            ),
          ),
        FocusRing(
          radius: 20,
          child: FilledButton.tonalIcon(
            autofocus: true,
            onPressed: toggle == null ? null : () => toggle(!enabled),
            icon: Icon(
              enabled
                  ? Icons.block_rounded
                  : Icons.check_circle_outline_rounded,
            ),
            label: Text(zh(enabled ? '禁用' : '启用')),
          ),
        ),
      ],
    );
  }
}

class _AddressDialog extends StatefulWidget {
  const _AddressDialog();

  @override
  State<_AddressDialog> createState() => _AddressDialogState();
}

class _AddressDialogState extends State<_AddressDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() => Navigator.pop(context, _controller.text.trim());

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(zh('从地址安装')),
    content: FormTextField(
      controller: _controller,
      autofocus: true,
      url: true,
      decoration: const InputDecoration(hintText: 'https://…/module.zip'),
      onSubmitted: (_) => _submit(),
    ),
    actions: [
      FocusRing(
        radius: 20,
        child: TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(zh('取消')),
        ),
      ),
      FocusRing(
        radius: 20,
        child: FilledButton(onPressed: _submit, child: Text(zh('下一步'))),
      ),
    ],
  );
}

class _Loading extends StatelessWidget {
  const _Loading();

  @override
  Widget build(BuildContext context) => const SkeletonList();
}

class _Note extends StatelessWidget {
  const _Note(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16),
    child: Text(
      text,
      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
        color: Theme.of(context).colorScheme.onSurfaceVariant,
        height: 1.6,
      ),
    ),
  );
}
