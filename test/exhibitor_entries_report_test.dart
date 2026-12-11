import 'package:flutter_test/flutter_test.dart';
import 'package:ringmaster_show/utils/exhibitor_entries_report.dart';

void main() {
  test('printout labels wool and shows sex from a matching rabbit', () {
    const breedEntry = {
      'section_id': 'A',
      'animal_id': 'animal-1',
      'species': 'rabbit',
      'tattoo': 'EX1',
      'breed': 'English Angora',
      'variety': 'Chestnut',
      'class_name': 'Senior',
      'sex': 'Buck',
      'status': 'submitted',
    };
    final report = buildExhibitorEntriesReport(
      showName: 'Example Show',
      exhibitorBuckets: {
        'exhibitor': [
          breedEntry,
          {
            ...breedEntry,
            'is_fur': true,
            'fur_variety': 'Colored',
            'sex': null,
            'animal': {'sex': 'Doe'},
          },
          {
            ...breedEntry,
            'animal_id': 'animal-2',
            'tattoo': 'EX2',
            'is_fur': true,
            'fur_variety': 'White',
            'sex': null,
            'animal': {'sex': 'Doe'},
          },
          {
            ...breedEntry,
            'section_id': 'B',
            'is_fur': true,
            'class_name': 'Fur / Wool',
            'sex': null,
            'animal': null,
          },
        ],
      },
      exhibitorLabel: (_) => 'Example Exhibitor',
      sectionLabel: (id) => 'Open $id',
      deadlineText: 'Entry deadline not set',
      generatedAt: '2026-12-10 9:25 PM',
    );
    final markup = report
        .replaceAll(RegExp(r'>\s+<'), '><')
        .replaceAll('&#47;', '/');

    expect(markup, contains('4 entries'));
    expect(markup, contains('<td>Chestnut</td><td>Senior</td><td>Buck</td>'));
    expect(
      markup,
      contains('<td>Colored</td><td>Fur / Wool</td><td>Buck</td>'),
    );
    expect(markup, contains('<td>White</td><td>Fur / Wool</td><td>Doe</td>'));
    expect(markup, contains('<td>Chestnut</td><td>Fur / Wool</td><td></td>'));
  });
}
