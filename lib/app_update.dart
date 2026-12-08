import 'package:package_info_plus/package_info_plus.dart';

class AppUpdateAsset {
  const AppUpdateAsset({
    required this.name,
    required this.url,
    required this.size,
    this.digest = '',
  });

  factory AppUpdateAsset.fromJson(Map<String, dynamic> json) =>
      AppUpdateAsset(
        name: json['name'] as String? ?? '',
        url: json['url'] as String? ?? '',
        size: (json['size'] as num?)?.toInt() ?? 0,
        digest: json['digest'] as String? ?? '',
      );

  final String name;
  final String url;
  final int size;
  final String digest;
}

class AppUpdate {
  const AppUpdate({
    required this.version,
    required this.url,
    this.assets = const [],
  });
  final String version;
  final String url;
  final List<AppUpdateAsset> assets;
}

int baseBuildNumber(String buildNumber) =>
    (int.tryParse(buildNumber) ?? 0) % 1000;

int? _cachedBuildNumber;

/// App build 號（pubspec +197 嗰個數字），同步伺服器逼更新檢查用。
/// 第一次攞要行 platform channel，之後用快取；攞唔到回 0
///（伺服器開咗檢查嗰陣會當成未知版本拒絕）。
Future<int> currentBuildNumber() async {
  final cached = _cachedBuildNumber;
  if (cached != null) return cached;
  try {
    final info = await PackageInfo.fromPlatform();
    return _cachedBuildNumber = baseBuildNumber(info.buildNumber);
  } catch (_) {
    return _cachedBuildNumber = 0;
  }
}

Future<String> currentAppVersion() async {
  final info = await PackageInfo.fromPlatform();
  return '${info.version}+${baseBuildNumber(info.buildNumber)}';
}
