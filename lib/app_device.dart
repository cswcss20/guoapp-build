import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'core_bridge.dart';
import 'zh_script.dart';

class AppDevice {
  const AppDevice({this.television = false, this.version = ''});
  final bool television;
  final String version;
  static const channel = MethodChannel('duanju/device');
  static var _televisionMode = false;
  static var _phoneMode = false;
  static var _orientation = PlayerOrientation.auto;
  static PlayerOrientation? _heldOrientation;
  static Future<String?>? _stableDeviceIdFuture;

  /// 平台穩定裝置 ID：Android 用 ANDROID_ID（Settings.Secure），
  /// iOS 用 identifierForVendor。兩者重裝後不變（Android 恢復出廠
  /// 設定、iOS 刪晒同一供應商嘅 app 先會變），用嚟做 3 日試用
  /// 防濫用嘅裝置鍵，唔似現有 deviceId 咁重裝就再生。
  /// Windows/macOS 冇對等平台 ID，回 null，呼叫方用現有
  /// deviceId 頂住。結果喺今次啟動內快取；攞唔到回 null，唔拋錯。
  static Future<String?> stableDeviceId() {
    if (defaultTargetPlatform != TargetPlatform.android &&
        defaultTargetPlatform != TargetPlatform.iOS) {
      return Future<String?>.value();
    }
    return _stableDeviceIdFuture ??= _fetchStableDeviceId();
  }

  static Future<String?> _fetchStableDeviceId() async {
    try {
      final id = await channel
          .invokeMethod<String>('stableDeviceId')
          .timeout(const Duration(seconds: 2));
      if (id == null || id.isEmpty) return null;
      return id;
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    } on TimeoutException {
      return null;
    }
  }

  static Future<AppDevice> detect({
    AppDevice fallback = const AppDevice(),
  }) async {
    if (defaultTargetPlatform != TargetPlatform.android) {
      try {
        final info = await PackageInfo.fromPlatform();
        return AppDevice(version: info.version);
      } catch (_) {
        return fallback;
      }
    }
    try {
      final data = await channel
          .invokeMapMethod<String, dynamic>('deviceInfo')
          .timeout(const Duration(seconds: 2));
      final television = data?['television'];
      if (television is! bool) return fallback;
      final version = data?['version'];
      return AppDevice(
        television: television,
        version: version is String && version.isNotEmpty
            ? version
            : fallback.version,
      );
    } on PlatformException {
      return fallback;
    } on MissingPluginException {
      return fallback;
    } on TimeoutException {
      return fallback;
    }
  }

  static Future<bool> compatibleRendering() async {
    if (defaultTargetPlatform != TargetPlatform.android) return false;
    try {
      return await channel.invokeMethod<bool>('compatibleRendering') ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> setCompatibleRendering(bool enabled) async {
    if (defaultTargetPlatform != TargetPlatform.android) return false;
    try {
      await channel.invokeMethod('setCompatibleRendering', {
        'enabled': enabled,
      });
      return true;
    } catch (_) {
      return false;
    }
  }

  static Future<void> setTelevisionMode(bool enabled) async {
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      _televisionMode = enabled;
      return setPlayerOrientation(PlayerOrientation.auto);
    }
    if (defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await channel.invokeMethod<void>('setTelevisionMode', {
        'enabled': enabled,
      });
    } catch (_) {}
  }

  static Future<void> setPhoneMode(bool enabled) {
    _phoneMode = enabled;
    return releaseOrientation();
  }

  static Future<void> releaseOrientation() => setPlayerOrientation(
    _phoneMode ? PlayerOrientation.lockedPortrait : PlayerOrientation.auto,
  );

  static Future<void> setPlayerOrientation(PlayerOrientation orientation) {
    _orientation = orientation;
    _heldOrientation = null;
    return defaultTargetPlatform == TargetPlatform.android
        ? _sendOrientation(orientation.name)
        : _preferOrientation(orientation);
  }

  static Future<void> holdOrientation({required bool landscape}) {
    _heldOrientation ??= _orientation;
    return defaultTargetPlatform == TargetPlatform.android
        ? _sendOrientation('hold')
        : _preferOrientation(
            landscape
                ? PlayerOrientation.lockedLandscape
                : PlayerOrientation.lockedPortrait,
          );
  }

  static Future<void> releaseHeldOrientation() async {
    final held = _heldOrientation;
    if (held == null) return;
    _heldOrientation = null;
    return defaultTargetPlatform == TargetPlatform.android
        ? _sendOrientation('release')
        : _preferOrientation(held);
  }

  static Future<void> _sendOrientation(String mode) async {
    try {
      await channel.invokeMethod<void>('setPlayerOrientation', {'mode': mode});
    } catch (_) {}
  }

  static Future<void> _preferOrientation(PlayerOrientation orientation) async {
    try {
      await SystemChrome.setPreferredOrientations(switch (_televisionMode
          ? PlayerOrientation.landscape
          : orientation) {
        PlayerOrientation.landscape ||
        PlayerOrientation.lockedLandscape => const [
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ],
        PlayerOrientation.portrait || PlayerOrientation.lockedPortrait =>
          const [DeviceOrientation.portraitUp],
        PlayerOrientation.auto => const [],
      });
    } catch (_) {}
  }

  /// Android 由 MainActivity 提供窗口级亮度覆盖，iOS 由 AppDelegate 调
  /// UIScreen.brightness（退出播放页会恢复原值）；桌面端没有等价能力，
  /// 手势里必须据此关掉亮度分支，避免出现「有条无效果」的假调节。
  static bool get brightnessSupported =>
      defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS;

  static Future<double?> brightness() async {
    try {
      return await channel.invokeMethod<double>('getBrightness');
    } catch (_) {
      return null;
    }
  }

  static Future<void> setBrightness(double value) async {
    try {
      await channel.invokeMethod<void>('setBrightness', {'brightness': value});
    } catch (_) {}
  }

  static Future<void> resetBrightness() async {
    try {
      await channel.invokeMethod<void>('resetBrightness');
    } catch (_) {}
  }

  static Future<double?> volume() async {
    try {
      return await channel.invokeMethod<double>('volume');
    } catch (_) {
      return null;
    }
  }

  static Future<void> setVolume(double value) async {
    try {
      await channel.invokeMethod<void>('setVolume', {'volume': value});
    } catch (_) {}
  }

  static Future<String?> createDocument(String name, String mimeType) async {
    try {
      return await channel.invokeMethod<String>('createDocument', {
        'name': name,
        'mimeType': mimeType,
      });
    } on PlatformException catch (error) {
      throw AppFailure(error.message ?? zh('无法创建文件'));
    }
  }

  static Future<bool> requestVideoExport() async {
    try {
      return await channel.invokeMethod<bool>('requestVideoExport') ?? false;
    } on PlatformException catch (error) {
      throw AppFailure(error.message ?? zh('无法申请存储权限'));
    }
  }

  static Future<void> exportVideo(
    String source,
    String folder,
    String name,
  ) async {
    try {
      await channel.invokeMethod<void>('exportVideo', {
        'source': source,
        'folder': folder,
        'name': name,
      });
    } on PlatformException catch (error) {
      throw AppFailure(error.message ?? zh('导出失败'));
    }
  }

  /// 將檔案匯出到使用者可見位置（Android：Downloads 目錄下對應劇名資料夾）。
  /// 其他平台檔案已在下載目錄 exports 之下，視為完成。
  static Future<void> exportFile(
    String source,
    String folder,
    String name,
  ) async {
    try {
      await channel.invokeMethod<void>('exportFile', {
        'source': source,
        'folder': folder,
        'name': name,
      });
    } on MissingPluginException {
      // Windows/iOS：CBZ 已寫入下載目錄 exports，使用者可直接取用。
    } on PlatformException catch (error) {
      throw AppFailure(error.message ?? zh('导出失败'));
    }
  }

  static Future<void> deleteDocument(String uri) async {
    try {
      await channel.invokeMethod<bool>('deleteDocument', {'uri': uri});
    } catch (_) {}
  }

  static Future<({int level, bool charging})?> battery() async {
    try {
      final data = await channel.invokeMapMethod<String, dynamic>('battery');
      final level = data?['level'];
      if (level is! int) return null;
      return (level: level, charging: data?['charging'] == true);
    } catch (_) {
      return null;
    }
  }
}

enum PlayerOrientation {
  landscape,
  lockedLandscape,
  portrait,
  lockedPortrait,
  auto,
}
