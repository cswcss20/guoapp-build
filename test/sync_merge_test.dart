import 'package:duanju_app/sync_models.dart';
import 'package:flutter_test/flutter_test.dart';

SyncItem item(
  String collection,
  String id,
  int updatedAt, {
  Object? data,
  bool deleted = false,
}) => SyncItem(
  collection: collection,
  id: id,
  data: data,
  updatedAt: updatedAt,
  deleted: deleted,
);

void main() {
  group('LWW', () {
    test('remote strictly greater wins, equal keeps local', () {
      expect(syncRemoteWins(100, 101), isTrue);
      expect(syncRemoteWins(100, 100), isFalse);
      expect(syncRemoteWins(100, 99), isFalse);
    });

    test('merge picks newer per item, equal keeps local copy', () {
      final local = [item('history', 'a', 100, data: 'local')];
      final remote = [item('history', 'a', 100, data: 'remote')];
      expect(mergeSyncItems(local, remote).single.data, 'local');
      final newer = [item('history', 'a', 101, data: 'remote')];
      expect(mergeSyncItems(local, newer).single.data, 'remote');
    });
  });

  group('tombstone', () {
    test('newer tombstone beats older upsert', () {
      final local = [item('tracking', 'a', 100, data: 'x')];
      final remote = [item('tracking', 'a', 200, deleted: true)];
      final merged = mergeSyncItems(local, remote).single;
      expect(merged.deleted, isTrue);
      expect(merged.updatedAt, 200);
    });

    test('older tombstone does not delete newer upsert', () {
      final local = [item('tracking', 'a', 300, data: 'x')];
      final remote = [item('tracking', 'a', 200, deleted: true)];
      final merged = mergeSyncItems(local, remote).single;
      expect(merged.deleted, isFalse);
      expect(merged.data, 'x');
    });

    test('meta tombstone records deleted item and marks dirty', () {
      final meta = SyncMeta();
      meta.tombstone('tracking', 'a', nowMs: 1000);
      expect(meta.tombstones.single.deleted, isTrue);
      expect(meta.isDirty('tracking', 'a'), isTrue);
      expect(meta.localUpdatedAt('tracking', 'a'), 1000);
    });

    test('touch after tombstone resurrects and clears tombstone', () {
      final meta = SyncMeta();
      meta.tombstone('tracking', 'a', nowMs: 1000);
      meta.touch('tracking', 'a', nowMs: 2000);
      expect(meta.tombstones, isEmpty);
      expect(meta.isDirty('tracking', 'a'), isTrue);
    });
  });

  group('union first-pair', () {
    test('disjoint items from both sides all survive', () {
      final local = [item('tracking', 'a', 100), item('history', 'b', 100)];
      final remote = [item('tracking', 'c', 50), item('favorites', 'd', 50)];
      final merged = mergeSyncItems(local, remote);
      expect(merged.map((e) => e.id).toSet(), {'a', 'b', 'c', 'd'});
    });

    test('same id on both sides resolves by updatedAt only', () {
      final local = [item('settings', 'global:x', 500, data: 1)];
      final remote = [item('settings', 'global:x', 400, data: 2)];
      expect(mergeSyncItems(local, remote).single.data, 1);
    });
  });

  group('echo suppression', () {
    test('applyRemote does not mark dirty and adopts remote ts', () {
      final meta = SyncMeta();
      meta.applyRemote(item('history', 'a', 5000, data: 'x'));
      expect(meta.isDirty('history', 'a'), isFalse);
      expect(meta.hasDirty, isFalse);
      expect(meta.localUpdatedAt('history', 'a'), 5000);
      expect(meta.lastIssuedMs, 5000);
    });

    test('applyRemote clears a pending local dirty for same item', () {
      final meta = SyncMeta();
      meta.touch('history', 'a', nowMs: 100);
      expect(meta.isDirty('history', 'a'), isTrue);
      meta.applyRemote(item('history', 'a', 200, data: 'x'));
      expect(meta.isDirty('history', 'a'), isFalse);
    });

    test('clearPushed keeps items changed again during push', () {
      final meta = SyncMeta();
      meta.touch('history', 'a', nowMs: 100);
      final pushed = [item('history', 'a', 100)];
      meta.touch('history', 'a', nowMs: 150);
      meta.clearPushed(pushed);
      expect(meta.isDirty('history', 'a'), isTrue);
    });

    test('nextUpdatedAt is strictly increasing within same ms', () {
      final meta = SyncMeta();
      expect(meta.nextUpdatedAt(1000), 1000);
      expect(meta.nextUpdatedAt(1000), 1001);
      expect(meta.nextUpdatedAt(999), 1002);
      expect(meta.nextUpdatedAt(2000), 2000);
    });
  });

  group('chunking', () {
    test('respects maxItems', () {
      final items = [for (var i = 0; i < 2500; i++) item('history', '$i', i)];
      final chunks = chunkSyncItems(items, maxItems: 1000);
      expect(chunks.map((c) => c.length), [1000, 1000, 500]);
    });

    test('respects maxBytes estimate', () {
      final items = [
        for (var i = 0; i < 10; i++) item('history', '$i', i, data: 'x' * 100),
      ];
      final chunks = chunkSyncItems(items, maxBytes: 400);
      expect(chunks.length, greaterThan(1));
      for (final chunk in chunks) {
        expect(chunk.length, lessThan(10));
      }
      expect(chunks.expand((c) => c).length, 10);
    });

    test('empty input yields no chunks', () {
      expect(chunkSyncItems(const []), isEmpty);
    });
  });

  group('exclusion lists', () {
    test('device-level keys are excluded from sync', () {
      expect(
        syncExcludedGlobalKeys,
        containsAll(['acceptedTerms', 'ignoredUpdate']),
      );
      expect(syncExcludedUserKeys, containsAll(['source', 'recentSearches']));
    });

    test('collections are exactly the five server collections', () {
      expect(syncCollections, {
        'tracking',
        'favorites',
        'history',
        'settings',
        'modules',
      });
      expect(syncCollections.contains('downloads'), isFalse);
    });
  });

  group('meta persistence', () {
    test('round-trips through JSON', () {
      final meta = SyncMeta();
      meta.touch('history', 'a', nowMs: 100);
      meta.tombstone('tracking', 'b', nowMs: 200);
      final restored = SyncMeta.fromJson(meta.toJson());
      expect(restored.localUpdatedAt('history', 'a'), 100);
      expect(restored.tombstones.single.id, 'b');
      expect(restored.isDirty('history', 'a'), isTrue);
      expect(restored.lastIssuedMs, meta.lastIssuedMs);
    });
  });
}
