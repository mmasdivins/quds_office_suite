import 'package:crispoffice_doc/crispoffice_doc.dart';
import 'package:quds_office_engine/quds_office_automation.dart';
import 'package:test/test.dart';

void main() {
  test('every operation has a schema whose properties match the engine', () {
    for (final format in OfficeMacroFormat.values) {
      final catalog = OfficeOperationCatalog.fields(format);
      final listed =
          docOperations(format: format.name).result[format.name]!
              as Map<String, Object?>;
      expect(listed.keys.toSet(), catalog.keys.toSet(), reason: format.name);
      for (final MapEntry(key: operation, value: fields) in catalog.entries) {
        final entry = listed[operation]! as Map<String, Object?>;
        expect(entry['description'], isA<String>());
        expect(
          entry['description'],
          isNot(contains('no detailed schema')),
          reason: '$format.$operation has no schema',
        );
        final params = entry['params']! as Map<String, Object?>;
        expect(params['type'], 'object');
        final properties = params['properties']! as Map<String, Object?>;
        expect(
          properties.keys.toSet(),
          fields.where((f) => f != 'op').toSet(),
          reason: '$format.$operation',
        );
        for (final required in params['required']! as List<Object?>) {
          expect(properties, contains(required));
        }
        for (final property in properties.values) {
          expect((property! as Map)['type'], isNotNull);
        }
      }
    }
  });

  test('names only and unknown formats', () {
    final names = docOperations(namesOnly: true).result;
    expect(names.keys, ['docx', 'xlsx', 'pptx']);
    expect(names['xlsx'], contains('cellValue'));
    expect(
      () => docOperations(format: 'odt'),
      throwsA(
        isA<DocException>().having((e) => e.code, 'code', DocErrorCode.usage),
      ),
    );
  });
}
