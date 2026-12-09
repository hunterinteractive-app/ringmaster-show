class NationalShowDesignation {
  const NationalShowDesignation({
    this.isNational = false,
    this.legacySectionId,
    this.storedSectionIds,
  });

  static const columns =
      'is_national_show,national_show_section_id,national_show_section_ids';

  factory NationalShowDesignation.fromRow(Map<String, dynamic> row) =>
      NationalShowDesignation(
        isNational: row['is_national_show'] == true,
        legacySectionId: row['national_show_section_id'] as String?,
        storedSectionIds: (row['national_show_section_ids'] as List?)
            ?.cast<String>(),
      );

  factory NationalShowDesignation.selected(List<String> sectionIds) =>
      NationalShowDesignation(
        isNational: sectionIds.isNotEmpty,
        legacySectionId: sectionIds.firstOrNull,
        storedSectionIds: sectionIds,
      );

  final bool isNational;
  final String? legacySectionId;
  final List<String>? storedSectionIds;

  // A legacy national show with neither selection applies to every section.
  List<String>? get sectionIds =>
      storedSectionIds ?? (legacySectionId == null ? null : [legacySectionId!]);

  bool matchesScope({
    String? sectionId,
    Iterable<String> sectionIds = const [],
  }) {
    if (!isNational) return false;
    final selected = this.sectionIds;
    return selected == null ||
        selected.contains(sectionId?.trim()) ||
        sectionIds.any((id) => selected.contains(id.trim()));
  }

  Map<String, dynamic> toUpdate() => {
    'is_national_show': isNational,
    'national_show_section_id': legacySectionId,
    'national_show_section_ids': storedSectionIds,
  };
}
