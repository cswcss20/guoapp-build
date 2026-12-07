import 'package:duanju_app/models.dart';
import 'package:duanju_app/source_modules.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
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
