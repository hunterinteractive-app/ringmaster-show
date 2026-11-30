import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../utils/entry_change_deadlines.dart';

class EntryChangeDeadlineFields extends StatelessWidget {
  const EntryChangeDeadlineFields({
    super.key,
    required this.dates,
    required this.initialDate,
    required this.onChanged,
  });

  final Map<EntryChangeField, DateTime> dates;
  final DateTime initialDate;
  final ValueChanged<Map<EntryChangeField, DateTime>>? onChanged;

  Future<void> _pick(BuildContext context, EntryChangeField field) async {
    final date = await showDatePicker(
      context: context,
      initialDate: dates[field] ?? initialDate,
      firstDate: DateTime(1900),
      lastDate: DateTime(2200),
      helpText: '${field.label} change deadline',
      builder: (context, child) {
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
          ),
          child: child!,
        );
      },
    );
    if (date == null || !context.mounted) return;
    onChanged?.call({
      ...dates,
      for (final next in EntryChangeField.values.skip(field.index)) next: date,
    });
  }

  @override
  Widget build(BuildContext context) {
    final localizations = MaterialLocalizations.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final field in EntryChangeField.values)
          Row(
            children: [
              Expanded(child: Text(field.label)),
              Expanded(
                child: TextButton(
                  key: ValueKey(field),
                  onPressed: onChanged == null
                      ? null
                      : () => _pick(context, field),
                  child: Text(
                    dates[field] == null
                        ? 'Entry close'
                        : localizations.formatCompactDate(dates[field]!),
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Clear ${field.label} deadline',
                onPressed: dates[field] == null || onChanged == null
                    ? null
                    : () => onChanged!({...dates}..remove(field)),
                icon: const Icon(Icons.clear),
              ),
            ],
          ),
      ],
    );
  }
}
