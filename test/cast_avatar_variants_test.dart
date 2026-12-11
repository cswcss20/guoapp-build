import 'dart:convert';

import 'package:duanju_app/cast_avatar.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // rootBundle（setUpAll 載入 bundle 嘅 actor_alias.json 用）要
  // 先有 binding，否則 "Binding has not yet been initialized"。
  TestWidgetsFlutterBinding.ensureInitialized();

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

    test('bracket content is itself a variant', () {
      // MissAV 女優名係「中文名（日文名）」格式：括號入面嗰個
      // 日文名先係 gfriends 用嘅 key，淨係剝走括號會搵唔到。
      final variants =
          CastAvatarResolver.nameVariants('瀬户环奈 (瀬戸環奈)').toList();
      expect(variants, contains('瀬戸環奈'));
    });

    test('mixed simplified/japanese form reaches the gfriends key', () {
      // 模組剝走括號後畀 app 嘅名係混合形「瀬户环奈」：
      // 簡→繁（瀬戶環奈）再繁→日（戶→戸）先搵到 瀬戸環奈。
      final variants = CastAvatarResolver.nameVariants('瀬户环奈').toList();
      expect(variants, contains('瀬戸環奈'));
    });

    test('kanji conversion covers 戶 and 穗', () {
      // 小澤菜穗：澤→沢＋穗→穂，唔使對照表都搵到 小沢菜穂。
      expect(
        CastAvatarResolver.nameVariants('小澤菜穗'),
        contains('小沢菜穂'),
      );
    });

    test('traditional name is unchanged, no duplicate variants', () {
      final variants = CastAvatarResolver.nameVariants('今井美優').toList();
      expect(variants, contains('今井美優'));
      expect(variants.toSet().length, variants.length);
    });
  });

  group('CastAvatarResolver.nameVariants with AVDB alias map', () {
    // Bundle 嘅 compact JSON（assets/actor_alias.json）由
    // li-peifeng/Jav-Actors-Mapping actor-mapping.xml 精簡而成：
    // 只保留日文名喺 gfriends 索引入面搵到、而且有中文名 key
    // 唔同日文名嘅條目（7,362 條，19,837 個 key）。中文名
    // 只喺 keyword 入面嘅 entry 都保留（例：小澤菜穗）。
    late Map<String, String> aliases;

    setUpAll(() async {
      final body = await rootBundle.loadString('assets/actor_alias.json');
      final json = jsonDecode(body) as Map<String, dynamic>;
      aliases = json.map((key, value) => MapEntry(key, value as String));
    });

    test('bundled alias map loads and has the known keys', () {
      expect(aliases['椎名由奈'], '椎名ゆな');
      expect(aliases['明里紬'], '明里つむぎ');
      expect(aliases['小澤菜穗'], '小沢菜穂');
      expect(aliases['小泽菜穗'], '小沢菜穂');
      expect(aliases.containsKey('圓城瞳'), isFalse);
    });

    test('chinese name yields the japanese gfriends key', () {
      final variants =
          CastAvatarResolver.nameVariants('椎名由奈', aliases: aliases)
              .toList();
      expect(variants, contains('椎名由奈'));
      expect(variants, contains('椎名ゆな'));
    });

    test('keyword-only alias still resolves (variant char in zh fields)', () {
      // 映射表嗰條嘅 zh 欄用變體字 明里䌷，中文名 明里紬 只喺
      // keyword 入面；唔行 keyword 就查唔到。
      expect(
        CastAvatarResolver.nameVariants('明里紬', aliases: aliases),
        contains('明里つむぎ'),
      );
    });

    test('alias lookup also runs on the canonical form', () {
      // 簡體輸入先經簡→繁（川上优 → 川上優），再查對照
      // 先攞到日文名 川上ゆう。
      expect(
        CastAvatarResolver.nameVariants('川上优', aliases: aliases),
        contains('川上ゆう'),
      );
    });

    test('keyword-only entry still resolves (zh fields polluted)', () {
      // 小澤菜穗：映射表嗰條嘅 zh 欄全部填咗日文名 小沢菜穂，
      // 中文名只喺 keyword 入面；舊生成器成個 entry 抌咗。
      expect(
        CastAvatarResolver.nameVariants('小澤菜穗', aliases: aliases),
        contains('小沢菜穂'),
      );
      expect(
        CastAvatarResolver.nameVariants('小泽菜穗', aliases: aliases),
        contains('小沢菜穂'),
      );
    });

    test('name with no alias gains no extra variants', () {
      // 圓城瞳喺映射表入面無對照（円城ひとみ 只掛喺新垣里子
      // 名下），唔可以估一個出嚟。
      final variants =
          CastAvatarResolver.nameVariants('圓城瞳', aliases: aliases)
              .toList();
      expect(variants, contains('圓城瞳'));
      expect(variants, isNot(contains('円城ひとみ')));
    });
  });
}
