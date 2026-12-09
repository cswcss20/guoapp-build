import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:window_manager/window_manager.dart';

import 'app_device.dart';
import 'app_http.dart';
import 'boss_key.dart';
import 'core_bridge.dart';
import 'diary_service.dart';
import 'local_files.dart';
import 'local_store.dart';
import 'sync_engine.dart';
import 'mini_edge_snap.dart';
import 'picture_in_picture.dart';
import 'portable_data.dart';
import 'ui/app.dart';
import 'ui/theme/app_theme.dart';
import 'window_frame.dart';
import 'window_on_top.dart';
import 'windows_data_migration.dart';
import 'zh_script.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initAppHttp();
  if (Platform.isAndroid) {
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setSystemUIOverlayStyle(AppTheme.systemBars(Brightness.dark));
  }
  if (Platform.isWindows) {
    enablePortableData();
    if (portableDataPath == null) await migrateWindowsData();
    await windowManager.ensureInitialized();
    // 自訂標題列（lib/ui/shell/window_title_bar.dart）接管，窗框行
    // window_manager 標準做法（同 iDuanJu 一樣）：TitleBarStyle.hidden
    // 令 plugin 做 DwmExtendFrameIntoClientArea + 自己答 WM_NCCALCSIZE
    // （client area 覆蓋 caption 區、留 8px 縮放邊框）+ 吞 WM_NCACTIVATE
    // 防止 DWM 重繪 caption。+168/+169 試過 runner 自己移除 WS_CAPTION
    // + subclass 攔截，實測頂部仍留灰帶，改返呢套。
    // backgroundColor 經 plugin 嘅 SetWindowCompositionAttribute 同步
    // DWM accent 色，frame 未被 Flutter 覆蓋嘅位置跟主題走。
    try {
      await windowManager.waitUntilReadyToShow(
        const WindowOptions(
          minimumSize: desktopMinimumSize,
          titleBarStyle: TitleBarStyle.hidden,
          backgroundColor: Colors.transparent,
        ),
        () async {
          await rememberWindowFrame();
          await windowManager.show();
          await windowManager.focus();
        },
      );
    } catch (_) {
      await rememberWindowFrame();
    }
  }
  if (Platform.isMacOS) {
    await windowManager.ensureInitialized();
    try {
      await windowManager.waitUntilReadyToShow(
        const WindowOptions(
          size: Size(1280, 800),
          minimumSize: desktopMinimumSize,
          center: true,
        ),
        () async {
          await rememberWindowFrame();
          await windowManager.show();
        },
      );
    } catch (_) {}
  }
  if (Platform.isWindows || Platform.isMacOS) {
    await restoreWindowOnTop();
    await restoreBossKey();
    if (Platform.isWindows) await restoreMiniEdgeSnap();
  }
  MediaKit.ensureInitialized();
  final device = await AppDevice.detect();
  final rendering = Platform.isAndroid
      ? ', 渲染: ${await AppDevice.compatibleRendering() ? 'skia' : 'impeller'}'
      : '';
  DiaryService.add(
    zh('[App] 应用启动，版本: ${device.version}, '
    '平台: ${Platform.operatingSystem}$rendering'),
  );
  runApp(AppBootstrap(device: device));
}

class AppBootstrap extends StatefulWidget {
  const AppBootstrap({super.key, this.device = const AppDevice()});
  final AppDevice device;
  @override
  State<AppBootstrap> createState() => _AppBootstrapState();
}

class _AppBootstrapState extends State<AppBootstrap>
    with WidgetsBindingObserver {
  final repository = NativeRepository();
  LocalStore? store;
  SyncEngine? syncEngine;
  Object? error;
  late AppDevice device = widget.device;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initialize();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    syncEngine?.dispose();
    store?.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    DiaryService.add(zh('[App] 生命周期：${state.name}'));
    if (state == AppLifecycleState.resumed) syncEngine?.onResume();
    if (state == AppLifecycleState.paused) syncEngine?.flush();
    if (state == AppLifecycleState.resumed && Platform.isAndroid) {
      unawaited(_refreshDevice());
    }
    if (!Platform.isIOS) return;
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      unawaited(
        NativeRepository(
          background: true,
        ).controlDownloads('pauseAll').catchError((Object _) {}),
      );
    }
  }

  Future<void> _refreshDevice() async {
    final detected = await AppDevice.detect(fallback: device);
    if (!mounted ||
        (device.television == detected.television &&
            device.version == detected.version)) {
      return;
    }
    setState(() => device = detected);
  }

  Future<void> _initialize() async {
    setState(() => error = null);
    try {
      final preferences = await SharedPreferences.getInstance();
      await _refreshDevice();
      await repository.initialize();
      final support = await getApplicationSupportDirectory();
      final local = await LocalStore.open(
        preferences,
        LocalFiles(Directory(path.join(support.path, 'store'))),
      );
      if (!mounted) return;
      setState(() {
        store = local;
        repository.access = local;
        syncEngine = SyncEngine(local, repository);
      });
      // 模組設定值同步入核心（host.settings() 讀取）；失敗唔阻
      // 啟動，核心有 module-settings.json 後備。
      unawaited(
        repository.syncModuleSettings(local.moduleSettingsMap).catchError((
          _,
        ) {}),
      );
    } catch (failure) {
      if (mounted) setState(() => error = failure);
    }
  }

  @override
  Widget build(BuildContext context) => DuanjuApp(
    repository: repository,
    store: store,
    syncEngine: syncEngine,
    bootstrapError: error?.toString(),
    onRetry: _initialize,
    television: device.television,
    version: device.version,
  );
}
