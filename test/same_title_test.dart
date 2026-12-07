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

    Future<CatalogPage> searchFake(String sourceId, String query) async {
      if (sourceId == 'mod-a') {
        return CatalogPage([
          const Drama(
            id: 'mod-a:1',
            source: 'mod-a',
            title: '总裁的替身娇妻',
          ),
          const Drama(
            id: 'mod-a:2',
            source: 'mod-a',
            title: '总裁的替身娇妻第二季',
          ),
        ]);
      }
      throw StateError('boom');
    }

    test('names first, counts filled progressively, errors ignored',
        () async {
      var searches = 0;
      var details = 0;
      Future<CatalogPage> search(String sourceId, String query) async {
        searches++;
        return searchFake(sourceId, query);
      }

      Future<DramaDetail> detail(Drama drama) async {
        details++;
        return DramaDetail(drama, [
          for (var i = 0; i < 128; i++) Episode({}, i + 1),
        ]);
      }

      final seen = <SameTitleSnapshot>[];
      final first = await SameTitleFinder().find(
        title: '总裁的替身娇妻',
        sources: [sourceA, sourceB],
        search: search,
        detail: detail,
        onProgress: seen.add,
      );
      expect(searches, 2);
      expect(details, 1);
      expect(first.fromCache, isFalse);
      expect(first.matches, hasLength(1));
      expect(first.matches.single.source.id, 'mod-a');
      expect(first.matches.single.confidence, 1.0);
      // 漸進式：第一個進度只有劇名未有集數，最後先有 128 集。
      expect(seen.length, 2);
      expect(seen.first.matches.single.knownEpisodes, isNull);
      expect(seen.last.matches.single.knownEpisodes, 128);
      expect(first.matches.single.knownEpisodes, 128);

      // 快取齊集數：唔再問搜尋同詳情。
      final cached = await SameTitleFinder().find(
        title: '总裁的替身娇妻',
        sources: [sourceA, sourceB],
        search: search,
        detail: detail,
        onProgress: seen.add,
      );
      expect(searches, 2);
      expect(details, 1);
      expect(cached.fromCache, isTrue);
      expect(cached.matches.single.knownEpisodes, 128);

      // 強制重查：搜尋＋詳情各再跑一次。
      await SameTitleFinder().find(
        title: '总裁的替身娇妻',
        sources: [sourceA, sourceB],
        search: search,
        detail: detail,
        force: true,
      );
      expect(searches, 4);
      expect(details, 2);
    });

    test('detail falls back to drama episodes', () async {
      Future<DramaDetail> detail(Drama drama) async {
        return DramaDetail(
          const Drama(
            id: 'mod-a:1',
            source: 'mod-a',
            title: '总裁的替身娇妻',
            episodes: 77,
          ),
          const [],
        );
      }

      final result = await SameTitleFinder().find(
        title: '总裁的替身娇妻',
        sources: [sourceA],
        search: searchFake,
        detail: detail,
      );
      expect(result.matches.single.knownEpisodes, 77);
    });

    test('detail failure leaves the name with unknown count', () async {
      Future<DramaDetail> detail(Drama drama) async {
        throw StateError('boom');
      }

      final result = await SameTitleFinder().find(
        title: '总裁的替身娇妻',
        sources: [sourceA],
        search: searchFake,
        detail: detail,
      );
      expect(result.matches, hasLength(1));
      expect(result.matches.single.hasEpisodeCount, isFalse);
    });
  });
}
