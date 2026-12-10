import 'package:duanju_app/cast_avatar.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('CastAvatarResolver.nameVariants', () {
    test('simplified MissAV name also yields the traditional form', () {
      // MissAV /cn/ 詳情頁返簡體名（彩月七绪），gfriends 索引
      // key 係繁體（彩月七緒）；查唔到就係因為無呢個變體。
      final variants = CastAvatarResolver.nameVariants('彩月七绪').toList();
      expect(variants, contains('彩月七绪'));
      expect(variants, contains('彩月七緒'));
    });

    test('bracketed long form yields the bare traditional name', () {
      // MissAV anchor 原文係「彩月七绪 (彩月七緒)」：去括號
      // 之後再簡轉繁先搵到 gfriends 嗰個 key。
      final variants =
          CastAvatarResolver.nameVariants('彩月七绪 (彩月七緒)').toList();
      expect(variants, contains('彩月七緒'));
    });

    test('other simplified names convert too', () {
      expect(
        CastAvatarResolver.nameVariants('川上优'),
        contains('川上優'),
      );
      expect(
        CastAvatarResolver.nameVariants('织田真子'),
        contains('織田真子'),
      );
    });

    test('traditional name is unchanged, no duplicate variants', () {
      final variants = CastAvatarResolver.nameVariants('今井美優').toList();
      expect(variants, contains('今井美優'));
      expect(variants.toSet().length, variants.length);
    });
  });
}
