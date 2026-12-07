import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'source_modules.dart';
import 'zh_script.dart';

class ModuleUpdate {
  const ModuleUpdate(this.module, this.latest);
  final SourceModule module;
  final ModuleIndexEntry latest;
}

List<ModuleUpdate> availableModuleUpdates(
  List<SourceModule> installed,
  List<ModuleIndexEntry> entries,
  Map<String, String> ignored,
) {
  final latest = <String, ModuleIndexEntry>{};
  for (final entry in entries) {
    final previous = latest[entry.id];
    if (previous == null ||
        isNewerModuleVersion(entry.version, previous.version) ||
        entry.version == previous.version &&
            previous.bundled &&
            !entry.bundled) {
      latest[entry.id] = entry;
    }
  }
  return [
    for (final module in installed)
      if (latest[module.id] case final entry?)
        // 版本讀唔到（空）或模組本身有錯誤：版本未知 ≠ 有新版，
        // 唔好當可更新（冷啟動未傳密鑰時加密模組就係咁，會俾
        // 誤判成全部可更新）。
        if (module.version.isNotEmpty &&
            module.error.isEmpty &&
            isNewerModuleVersion(entry.version, module.version) &&
            ignored[module.id] != entry.version)
          ModuleUpdate(module, entry),
  ];
}

class ModuleUpdatePreferences {
  ModuleUpdatePreferences(this.preferences);
  static const storageKey = 'moduleUpdates.ignored.v1';
  static const snoozedKey = 'moduleUpdates.snoozed.v1';
  final SharedPreferences preferences;

  Map<String, String> _read(String key) {
    try {
      final raw = preferences.getString(key);
      if (raw == null) return const {};
      final value = jsonDecode(raw);
      if (value is! Map) return const {};
      return {
        for (final entry in value.entries)
          if (entry.key is String && entry.value is String)
            entry.key as String: entry.value as String,
      };
    } catch (_) {
      return const {};
    }
  }

  Map<String, String> get ignored => _read(storageKey);

  /// 「稍後」略過嘅批次（moduleId → 當時商店版本）：同一批版本
  /// 唔再彈啟動提示，商店出再新版（版本唔同）先再提。
  Map<String, String> get snoozed => _read(snoozedKey);

  Future<void> _save(String key, List<ModuleUpdate> updates) async {
    final next = {
      ..._read(key),
      for (final update in updates) update.module.id: update.latest.version,
    };
    if (!await preferences.setString(key, jsonEncode(next))) {
      throw StateError(zh('站源更新提醒偏好未能保存'));
    }
  }

  Future<void> ignore(List<ModuleUpdate> updates) => _save(storageKey, updates);

  Future<void> snooze(List<ModuleUpdate> updates) => _save(snoozedKey, updates);
}
