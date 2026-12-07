import 'package:duanju_app/models.dart';
import 'package:duanju_app/source_modules.dart';
import 'package:duanju_app/ui/detail/detail_page.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('relatedVersionLabel', () {
    test('single badge shows the badge only, never the full title', () {
      const version = Drama(
        id: 'missav:ALDN-632',
        source: 'missav',
        title: 'ALDN-632 女CEO的性欲：森文…',
        badges: ['中文字幕'],
      );
      expect(relatedVersionLabel(version), '中文字幕');
    });

    test('multiple badges joined with 、', () {
      const version = Drama(
        id: 'missav:ALDN-632',
        source: 'missav',
        title: 'ALDN-632 女CEO的性欲：森文…',
        badges: ['中文字幕', '无码流出'],
      );
      expect(relatedVersionLabel(version), '中文字幕、无码流出');
    });

    test('no badges shows 原版', () {
      const version = Drama(
        id: 'missav:ALDN-632',
        source: 'missav',
        title: 'ALDN-632 女CEO的性欲：森文…',
      );
      expect(relatedVersionLabel(version), '原版');
    });

    test('blank badges are dropped, all-blank falls back to 原版', () {
      const version = Drama(
        id: 'missav:ALDN-632',
        source: 'missav',
        title: 'ALDN-632',
        badges: ['  ', '中文字幕', ''],
      );
      expect(relatedVersionLabel(version), '中文字幕');
      const blankOnly = Drama(
        id: 'missav:ALDN-632',
        source: 'missav',
        title: 'ALDN-632',
        badges: ['  '],
      );
      expect(relatedVersionLabel(blankOnly), '原版');
    });
  });

  group('sameCodeVersions declaration', () {
    test('SourceSite parses sameCodeVersions, defaults to false', () {
      final declared = SourceSite.fromJson({
        'id': 'test',
        'name': 'Test',
        'description': '',
        'sameCodeVersions': true,
      });
      expect(declared.sameCodeVersions, isTrue);
      final plain = SourceSite.fromJson({
        'id': 'test',
        'name': 'Test',
        'description': '',
      });
      expect(plain.sameCodeVersions, isFalse);
    });

    test('SourceModule and ModuleIndexEntry mirror the declaration', () {
      final module = SourceModule.fromJson({
        'id': 'test',
        'name': 'Test',
        'sameCodeVersions': true,
      });
      expect(module.sameCodeVersions, isTrue);
      final entry = ModuleIndexEntry.fromJson({
        'id': 'test',
        'name': 'Test',
        'version': '1.0.0',
        'sameCodeVersions': true,
      });
      expect(entry.sameCodeVersions, isTrue);
      expect(entry.copyWith().sameCodeVersions, isTrue);
    });
  });
}
