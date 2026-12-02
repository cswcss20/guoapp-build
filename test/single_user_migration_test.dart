import 'dart:convert';
import 'dart:io';

import 'package:duanju_app/local_files.dart';
import 'package:duanju_app/local_store.dart';
import 'package:duanju_app/models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> dramaJson(String id, String title) => {
  'id': id,
  'source': 'hongguo',
  'title': title,
  'episodes': 10,
};

Map<String, dynamic> watchJson(
  String id,
  String title,
  int episode,
  String updatedAt,
) => {
  'drama': dramaJson(id, title),
  'episode': episode,
  'position': 12.0,
  'duration': 60.0,
  'updatedAt': updatedAt,
};

Future<void> writeJson(Directory root, String name, Object? value) async {
  final file = File(path.join(root.path, name));
  await file.parent.create(recursive: true);
  await file.writeAsString(jsonEncode(value));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    SourceSite.install([const SourceSite('hongguo', '红果', '')]);
    root = await Directory.systemTemp.createTemp('hopeapp-migration-');
    // 舊多用戶佈局：default（admin，當前）+ kid 兩個 profile。
    await writeJson(root, 'users.json', {
      'version': 1,
      'active': 'default',
      'profiles': [
        {'id': 'default', 'admin': true, 'name': '主用户'},
        {'id': 'kid', 'admin': false, 'name': '小朋友'},
      ],
    });
    await writeJson(root, 'users/default/history.json', [
      watchJson('hongguo:a', '剧A', 3, '2026-11-01T10:00:00.000'),
      watchJson('hongguo:shared', '共同剧', 2, '2026-11-01T10:00:00.000'),
    ]);
    await writeJson(root, 'users/default/favorites.json', [
      dramaJson('hongguo:a', '剧A'),
    ]);
    await writeJson(root, 'users/kid/history.json', [
      watchJson('hongguo:b', '剧B', 5, '2026-11-02T10:00:00.000'),
      // 同一齣劇 kid 較新，合併後應以 kid 的進度為準。
      watchJson('hongguo:shared', '共同剧', 7, '2026-11-03T10:00:00.000'),
    ]);
    await writeJson(root, 'users/kid/favorites.json', [
      dramaJson('hongguo:b', '剧B'),
    ]);
  });

  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  Future<LocalStore> open() async =>
      LocalStore.open(await SharedPreferences.getInstance(), LocalFiles(root));

  test('migrates legacy profiles into single store with data intact', () async {
    final store = await open();
    expect(store.locked, isFalse);
    // 追劇 union：兩個 profile 的收藏都在。
    expect(store.favorites.map((d) => d.id).toSet(), {
      'hongguo:a',
      'hongguo:b',
    });
    // 歷史 union + 較新者勝。
    expect(store.watched('hongguo:a')?.episode, 3);
    expect(store.watched('hongguo:b')?.episode, 5);
    expect(store.watched('hongguo:shared')?.episode, 7);
    // 單用戶佈局檔案已寫入根目錄，marker 已升級。
    expect(await File(path.join(root.path, 'history.json')).exists(), isTrue);
    final marker =
        jsonDecode(
              await File(path.join(root.path, 'users.json')).readAsString(),
            )
            as Map;
    expect(marker['version'], 2);
    expect(marker['singleUser'], isTrue);
    // 舊 profile 目錄原地保留。
    expect(
      await File(path.join(root.path, 'users/kid/history.json')).exists(),
      isTrue,
    );
    store.dispose();
  });

  test('migration is idempotent on reopen', () async {
    final first = await open();
    final firstFavorites = first.favorites.map((d) => d.id).toSet();
    first.dispose();
    final second = await open();
    expect(second.locked, isFalse);
    expect(second.favorites.map((d) => d.id).toSet(), firstFavorites);
    expect(second.watched('hongguo:shared')?.episode, 7);
    second.dispose();
  });
}
