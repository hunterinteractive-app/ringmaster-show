enum EntryChangeField {
  breed('Breed', 'breed'),
  variety('Variety', 'variety'),
  entryClass('Class', 'class_name'),
  sex('Sex', 'sex'),
  earNumber('Ear Number', 'tattoo');

  const EntryChangeField(this.label, this.key);

  final String label;
  final String key;

  String get dateColumn => 'entry_change_${key}_through';
}

Set<EntryChangeField> openEntryChangeFields(
  Map<String, dynamic>? show,
  Map<String, dynamic> entry,
  DateTime now,
) {
  final cutoffs = show?['entry_change_cutoffs'] as Map?;
  return {
    for (final field in EntryChangeField.values)
      if ((entry['meat_pen_id'] == null ||
              field == EntryChangeField.earNumber) &&
          (entry['is_fur'] != true ||
              {
                EntryChangeField.breed,
                EntryChangeField.entryClass,
                EntryChangeField.earNumber,
              }.contains(field)) &&
          (DateTime.tryParse(
                '${cutoffs?[field.key] ?? show?['entry_close_at'] ?? ''}',
              )?.isAfter(now) ??
              true))
        field,
  };
}
