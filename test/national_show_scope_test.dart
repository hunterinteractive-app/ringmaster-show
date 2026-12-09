import 'package:flutter_test/flutter_test.dart';
import 'package:ringmaster_show/reporting_core/national_show_designation.dart';

void main() {
  group('national show report scope', () {
    test('uses the selected national section only', () {
      expect(
        const NationalShowDesignation(
          isNational: true,
          legacySectionId: 'open-b',
        ).matchesScope(sectionId: 'open-a', sectionIds: const ['open-a']),
        isFalse,
      );
      expect(
        const NationalShowDesignation(
          isNational: true,
          legacySectionId: 'open-b',
        ).matchesScope(sectionId: 'open-b'),
        isTrue,
      );
    });

    test('recognizes a selected section inside a combined scope', () {
      expect(
        const NationalShowDesignation(
          isNational: true,
          legacySectionId: 'youth-a',
        ).matchesScope(sectionIds: const ['open-a', 'youth-a']),
        isTrue,
      );
    });

    test('keeps legacy national events working until a section is chosen', () {
      expect(
        const NationalShowDesignation(isNational: true).matchesScope(),
        isTrue,
      );
      expect(
        const NationalShowDesignation(
          legacySectionId: 'open-a',
        ).matchesScope(sectionId: 'open-a'),
        isFalse,
      );
    });
    test('matches each explicit section and keeps companion shows regular', () {
      final designation = NationalShowDesignation.fromRow({
        'is_national_show': true,
        'national_show_section_id': 'open-a',
        'national_show_section_ids': ['open-a', 'youth-a', 'youth-b'],
      });
      expect(designation.matchesScope(sectionId: 'open-a'), isTrue);
      expect(designation.matchesScope(sectionId: 'youth-a'), isTrue);
      expect(designation.matchesScope(sectionId: 'youth-b'), isTrue);
      expect(designation.matchesScope(sectionId: 'open-b'), isFalse);
    });
  });
}
