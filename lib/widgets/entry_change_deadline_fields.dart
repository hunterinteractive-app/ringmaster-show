import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../utils/entry_change_deadlines.dart';

class EntryChangeDeadlineFields extends StatelessWidget {
  const EntryChangeDeadlineFields({
    super.key,
    required this.deadlines,
    required this.initialDate,
    required this.onChanged,
  });

  final Map<EntryChangeField, EntryChangeDeadline> deadlines;
  final DateTime initialDate;
  final ValueChanged<Map<EntryChangeField, EntryChangeDeadline>>? onChanged;

  Widget _pickerTheme(BuildContext context, Widget? child) {
    final theme = AppTheme.surfaceDialogTheme(Theme.of(context));
    return Theme(
      data: theme.copyWith(
        colorScheme: theme.colorScheme.copyWith(
          primary: AppColors.secondaryButton,
          onPrimary: AppColors.surface,
        ),
        datePickerTheme: const DatePickerThemeData(
          backgroundColor: AppColors.surface,
          headerForegroundColor: AppColors.text,
          headerBackgroundColor: AppColors.surface,
        ),
        timePickerTheme: TimePickerThemeData(
          backgroundColor: AppColors.surface,
          dialBackgroundColor: AppColors.infoBg,
          dialHandColor: AppColors.secondaryButton,
          dialTextColor: WidgetStateColor.resolveWith(
            (states) => states.contains(WidgetState.selected)
                ? AppColors.surface
                : AppColors.text,
          ),
          hourMinuteTextColor: AppColors.text,
          dayPeriodTextColor: AppColors.text,
          entryModeIconColor: AppColors.secondaryButton,
        ),
      ),
      child: child!,
    );
  }

  Future<void> _pick(BuildContext context, EntryChangeField field) async {
    final current = deadlines[field];
    final date = await showDatePicker(
      context: context,
      initialDate: current?.date ?? initialDate,
      firstDate: DateTime(1900),
      lastDate: DateTime(2200),
      helpText: '${field.label} deadline date',
      builder: _pickerTheme,
    );
    if (date == null || !context.mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: current?.time ?? const TimeOfDay(hour: 23, minute: 59),
      helpText: '${field.label} cutoff time',
      builder: _pickerTheme,
    );
    if (time == null || !context.mounted) return;
    onChanged?.call({
      ...deadlines,
      for (final next in EntryChangeField.values.skip(field.index))
        next: (date: date, time: time),
    });
  }

  @override
  Widget build(BuildContext context) {
    final localizations = MaterialLocalizations.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final field in EntryChangeField.values)
          _deadlineRow(context, localizations, field),
      ],
    );
  }

  Widget _deadlineRow(
    BuildContext context,
    MaterialLocalizations localizations,
    EntryChangeField field,
  ) {
    final deadline = deadlines[field];
    final text = deadline == null
        ? 'Entry close'
        : '${localizations.formatCompactDate(deadline.date)} · '
              '${deadline.time?.format(context) ?? 'End of day'}';
    return Row(
      children: [
        Expanded(child: Text(field.label)),
        Expanded(
          child: TextButton(
            key: ValueKey(field),
            onPressed: onChanged == null ? null : () => _pick(context, field),
            child: Text(text, textAlign: TextAlign.center),
          ),
        ),
        IconButton(
          tooltip: 'Clear ${field.label} deadline',
          onPressed: deadline == null || onChanged == null
              ? null
              : () => onChanged!({...deadlines}..remove(field)),
          icon: const Icon(Icons.clear),
        ),
      ],
    );
  }
}
