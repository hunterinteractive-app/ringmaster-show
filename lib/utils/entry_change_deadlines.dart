import 'package:flutter/material.dart';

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
  String get timeColumn => 'entry_change_${key}_time';
}

typedef EntryChangeDeadline = ({DateTime date, TimeOfDay? time});

TimeOfDay? parseEntryChangeTime(Object? value) {
  final time = DateTime.tryParse('2000-01-01T${value ?? ''}Z');
  return time == null ? null : TimeOfDay.fromDateTime(time);
}

String? serializeEntryChangeTime(TimeOfDay? time) {
  if (time == null) return null;
  final hour = time.hour.toString().padLeft(2, '0');
  final minute = time.minute.toString().padLeft(2, '0');
  return '$hour:$minute:00';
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
