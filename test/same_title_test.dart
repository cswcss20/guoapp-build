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

  group('searchQueryForTitle', () {
    test('strips generic bracketed suffixes, keeps spaces', () {
      expect(
        searchQueryForTitle('总裁的替身娇妻（全集）'),
        '总裁的替身娇妻',
      );
      expect(
        searchQueryForTitle('总裁 的 替身娇妻 [短剧]'),
        '总裁 的 替身娇妻',
      );
    });

    test('simplified and traditional spellings give one query', () {
      expect(
        searchQueryForTitle('總裁的替身嬌妻（短剧）'),
        searchQueryForTitle('总裁的替身娇妻'),
      );
      expect(searchQueryForTitle('總裁的替身嬌妻'), '总裁的替身娇妻');
    });

    test('strips outer book-title brackets and nested suffixes', () {
      expect(searchQueryForTitle('《总裁的替身娇妻》'), '总裁的替身娇妻');
      expect(
        searchQueryForTitle('《总裁的替身娇妻（全集）》'),
        '总裁的替身娇妻',
      );
    });

    test('does not strip season suffixes', () {
      expect(
        searchQueryForTitle('总裁的替身娇妻第二季'),
        '总裁的替身娇妻第二季',
      );
      expect(
        searchQueryForTitle('总裁的替身娇妻（重制版）'),
        '总裁的替身娇妻（重制版）',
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

    test('detail with no chapters leaves count unknown', () async {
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
      // 章節清單為空就係未知：唔用搜尋／詳情 drama 自帶嘅 episodes
      // 頂替，嗰啲數唔可靠（有啲模組預設填 1）。
      expect(result.matches.single.hasEpisodeCount, isFalse);
      expect(result.matches.single.knownEpisodes, isNull);
    });

    test('search episodes never stand in when detail fails', () async {
      Future<CatalogPage> search(String sourceId, String query) async {
        return CatalogPage([
          const Drama(
            id: 'mod-a:1',
            source: 'mod-a',
            title: '总裁的替身娇妻',
            episodes: 1,
          ),
        ]);
      }

      Future<DramaDetail> detail(Drama drama) async {
        throw StateError('boom');
      }

      final result = await SameTitleFinder().find(
        title: '总裁的替身娇妻',
        sources: [sourceA],
        search: search,
        detail: detail,
      );
      expect(result.matches, hasLength(1));
      // 劇名照列，集數未知，唔顯示搜尋嗰個預設 1 集。
      expect(result.matches.single.hasEpisodeCount, isFalse);
      expect(result.matches.single.knownEpisodes, isNull);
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

    test('cache is shared across entry modules, current excluded',
        () async {
      const sourceC = SourceSite(
        'mod-c',
        'C 站',
        '',
        shortDrama: true,
        pagedSearch: true,
      );
      var searches = 0;
      final seenQueries = <String>{};
      Future<CatalogPage> search(String sourceId, String query) async {
        searches++;
        seenQueries.add(query);
        return CatalogPage([
          Drama(id: '$sourceId:1', source: sourceId, title: '总裁的替身娇妻'),
        ]);
      }

      // 由 A 模組入去：唔列 A，見到 B、C，只查一次。
      final fromA = await SameTitleFinder().find(
        title: '总裁的替身娇妻（全集）',
        sources: [sourceA, sourceB, sourceC],
        search: search,
        excludeSourceId: 'mod-a',
      );
      expect(searches, 3);
      expect(
        fromA.matches.map((match) => match.source.id),
        ['mod-b', 'mod-c'],
      );
      expect(fromA.fromCache, isFalse);

      // 由 B 模組入去同一套劇：命中同一個快取，唔再查；唔列 B，
      // 其餘同 A 頁一致（A、C）。
      final fromB = await SameTitleFinder().find(
        title: '总裁的替身娇妻（短剧）',
        sources: [sourceA, sourceB, sourceC],
        search: search,
        excludeSourceId: 'mod-b',
      );
      expect(searches, 3);
      expect(fromB.fromCache, isTrue);
      expect(
        fromB.matches.map((match) => match.source.id),
        ['mod-a', 'mod-c'],
      );
      // 兩次查詢字串相同：唔同寫法嘅原始標題唔會查出唔同結果。
      expect(seenQueries, {'总裁的替身娇妻'});
    });

    test('newly installed source triggers a refetch', () async {
      var searches = 0;
      Future<CatalogPage> search(String sourceId, String query) async {
        searches++;
        return CatalogPage([
          Drama(id: '$sourceId:1', source: sourceId, title: '总裁的替身娇妻'),
        ]);
      }

      final first = await SameTitleFinder().find(
        title: '总裁的替身娇妻',
        sources: [sourceA],
        search: search,
      );
      expect(searches, 1);
      expect(first.matches, hasLength(1));

      final second = await SameTitleFinder().find(
        title: '总裁的替身娇妻',
        sources: [sourceA, sourceB],
        search: search,
      );
      expect(searches, 3);
      expect(
        second.matches.map((match) => match.source.id),
        ['mod-a', 'mod-b'],
      );
    });

    test('removed source is filtered out of a cached result', () async {
      var searches = 0;
      Future<CatalogPage> search(String sourceId, String query) async {
        searches++;
        return CatalogPage([
          Drama(id: '$sourceId:1', source: sourceId, title: '总裁的替身娇妻'),
        ]);
      }

      await SameTitleFinder().find(
        title: '总裁的替身娇妻',
        sources: [sourceA, sourceB],
        search: search,
      );
      expect(searches, 2);

      final afterRemoval = await SameTitleFinder().find(
        title: '总裁的替身娇妻',
        sources: [sourceA],
        search: search,
      );
      expect(searches, 2);
      expect(afterRemoval.fromCache, isTrue);
      expect(
        afterRemoval.matches.map((match) => match.source.id),
        ['mod-a'],
      );
    });
  });
}
