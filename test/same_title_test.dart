import 'package:duanju_app/models.dart';
import 'package:duanju_app/same_title.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('normalizeDramaTitle', () {
    test('strips punctuation, spaces and full-width forms', () {
      expect(
        normalizeDramaTitle('总裁的替身娇妻'),
        normalizeDramaTitle('《总裁的替身娇妻》'),
      );
      expect(
        normalizeDramaTitle('总裁的替身娇妻'),
        normalizeDramaTitle('总裁 的 替身 娇妻'),
      );
      expect(
        normalizeDramaTitle('总裁的替身娇妻'),
        normalizeDramaTitle('總裁的替身嬌妻'),
      );
      expect(
        normalizeDramaTitle('ABC 123'),
        normalizeDramaTitle('ＡＢＣ１２３'),
      );
    });

    test('simplified and traditional spellings share one key', () {
      expect(
        normalizeDramaTitle('霸总的替身娇妻'),
        normalizeDramaTitle('霸總的替身嬌妻'),
      );
    });
  });

  group('matchConfidence', () {
    test('exact normalized match is 1.0', () {
      expect(
        matchConfidence('总裁的替身娇妻', '總裁的替身嬌妻'),
        1.0,
      );
    });

    test('generic bracketed suffix still matches at 0.85', () {
      expect(
        matchConfidence('总裁的替身娇妻', '总裁的替身娇妻（全集）'),
        0.85,
      );
      expect(
        matchConfidence('总裁的替身娇妻（短剧）', '总裁的替身娇妻'),
        0.85,
      );
    });

    test('season suffix does not match', () {
      expect(
        matchConfidence('总裁的替身娇妻', '总裁的替身娇妻第二季'),
        0,
      );
    });

    test('non-generic bracketed suffix does not match', () {
      expect(
        matchConfidence('总裁的替身娇妻', '总裁的替身娇妻（重制版）'),
        0,
      );
    });

    test('different drama does not match', () {
      expect(matchConfidence('总裁的替身娇妻', '重生之我在霸总手下当保姆'), 0);
    });

    test('single-character titles never match', () {
      expect(matchConfidence('爱', '爱'), 0);
    });
  });

  group('SameTitleSnapshot', () {
    test('isStale follows the 30 minute TTL', () {
      final fresh = SameTitleSnapshot(
        matches: const [],
        fetchedAt: DateTime.now().subtract(const Duration(minutes: 29)),
      );
      final stale = SameTitleSnapshot(
        matches: const [],
        fetchedAt: DateTime.now().subtract(const Duration(minutes: 31)),
      );
      expect(fresh.isStale, isFalse);
      expect(stale.isStale, isTrue);
    });

    test('age text counts minutes', () {
      expect(
        sameTitleAgeText(
          DateTime.now().subtract(const Duration(minutes: 5)),
        ),
        '更新于 5 分钟前',
      );
    });
  });

  group('SameTitleFinder', () {
    const sourceA = SourceSite(
      'mod-a',
      'A 站',
      '',
      shortDrama: true,
      pagedSearch: true,
    );
    const sourceB = SourceSite(
      'mod-b',
      'B 站',
      '',
      shortDrama: true,
      pagedSearch: true,
    );

    setUp(SameTitleFinder.clearCache);

    test('best match per source, errors ignored, cache reused', () async {
      var calls = 0;
      Future<CatalogPage> fake(String sourceId, String query) async {
        calls++;
        if (sourceId == 'mod-a') {
          return CatalogPage([
            const Drama(
              id: 'mod-a:1',
              source: 'mod-a',
              title: '总裁的替身娇妻',
              episodes: 100,
            ),
            const Drama(
              id: 'mod-a:2',
              source: 'mod-a',
              title: '总裁的替身娇妻第二季',
              episodes: 50,
            ),
          ]);
        }
        throw StateError('boom');
      }

      final finder = SameTitleFinder();
      final first = await finder.find(
        title: '总裁的替身娇妻',
        sources: [sourceA, sourceB],
        search: fake,
      );
      expect(calls, 2);
      expect(first.fromCache, isFalse);
      expect(first.matches, hasLength(1));
      expect(first.matches.single.source.id, 'mod-a');
      expect(first.matches.single.drama.episodes, 100);
      expect(first.matches.single.confidence, 1.0);

      final cached = await finder.find(
        title: '总裁的替身娇妻',
        sources: [sourceA, sourceB],
        search: fake,
      );
      expect(calls, 2);
      expect(cached.fromCache, isTrue);
      expect(cached.matches, hasLength(1));

      await finder.find(
        title: '总裁的替身娇妻',
        sources: [sourceA, sourceB],
        search: fake,
        force: true,
      );
      expect(calls, 4);
    });
  });
}
