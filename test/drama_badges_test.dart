import 'package:duanju_app/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Drama badges', () {
    test('fromJson parses badges, dropping empties', () {
      final drama = Drama.fromJson({
        'id': 'missav:abc-123',
        'source': 'missav',
        'title': 'Test',
        'badges': ['中文字幕', '', '无码流出'],
      });
      expect(drama.badges, ['中文字幕', '无码流出']);
    });

    test('missing badges defaults to empty', () {
      final drama = Drama.fromJson({
        'id': 'missav:abc-123',
        'source': 'missav',
        'title': 'Test',
      });
      expect(drama.badges, isEmpty);
    });

    test('toJson round-trips badges only when non-empty', () {
      const withBadges = Drama(
        id: 'missav:abc-123',
        source: 'missav',
        title: 'Test',
        badges: ['中文字幕'],
      );
      expect(withBadges.toJson()['badges'], ['中文字幕']);
      const without = Drama(
        id: 'missav:abc-123',
        source: 'missav',
        title: 'Test',
      );
      expect(without.toJson().containsKey('badges'), isFalse);
    });

    test('merge keeps old badges when fresh has none', () {
      const old = Drama(
        id: 'missav:abc-123',
        source: 'missav',
        title: 'Test',
        badges: ['中文字幕'],
      );
      const fresh = Drama(
        id: 'missav:abc-123',
        source: 'missav',
        title: 'Test',
      );
      expect(old.merge(fresh).badges, ['中文字幕']);
      const freshBadges = Drama(
        id: 'missav:abc-123',
        source: 'missav',
        title: 'Test',
        badges: ['无码流出'],
      );
      expect(old.merge(freshBadges).badges, ['无码流出']);
    });
  });
}
