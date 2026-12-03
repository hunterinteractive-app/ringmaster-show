import 'package:flutter/material.dart';
import 'package:ringmaster_show/theme/app_theme.dart';

class ResultsJudgePicker extends StatefulWidget {
  const ResultsJudgePicker({
    super.key,
    required this.entries,
    required this.judges,
    required this.onApply,
    this.label = 'Judge for this breed',
  });

  final List<Map<String, dynamic>> entries;
  final List<Map<String, dynamic>> judges;
  final Future<void> Function(String? judgeId)? onApply;
  final String label;

  @override
  State<ResultsJudgePicker> createState() => _ResultsJudgePickerState();
}

class _ResultsJudgePickerState extends State<ResultsJudgePicker> {
  bool _saving = false;
  int _completedAttempts = 0;
  String? _message;
  bool _failed = false;

  Future<void> _apply(String? value) async {
    final apply = widget.onApply;
    if (apply == null || value == null || _saving) return;

    setState(() {
      _saving = true;
      _message = null;
    });
    try {
      await apply(value.isEmpty ? null : value);
      _failed = false;
      _message = 'Judge updated.';
    } catch (error) {
      _failed = true;
      _message = 'Judge update failed: $error';
    } finally {
      if (mounted) {
        setState(() {
          _saving = false;
          _completedAttempts++;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final names = <String, String>{};
    final judgeIds = <String, String>{};
    for (final judge in widget.judges) {
      final id = (judge['id'] ?? '').toString().trim();
      if (id.isEmpty) continue;
      names[id] = (judge['name'] ?? id).toString();
      judgeIds[id] = id;
      for (final key in ['judge_id', 'assignment_id']) {
        final alias = (judge[key] ?? '').toString().trim();
        if (alias.isNotEmpty) judgeIds[alias] = id;
      }
    }

    final savedIds = widget.entries.map((entry) {
      final id = (entry['judged_by_show_judge_id'] ?? '').toString().trim();
      return judgeIds[id] ?? id;
    }).toSet();
    final assignedIds = savedIds.where((id) => id.isNotEmpty).toSet();
    final savedId = savedIds.isEmpty
        ? ''
        : savedIds.length == 1
        ? savedIds.single
        : null;
    final value = savedId == '' || names.containsKey(savedId) ? savedId : null;
    final hint = assignedIds.length > 1
        ? 'Multiple judges assigned'
        : savedIds.contains('')
        ? 'Some entries have no judge'
        : 'Saved judge unavailable';
    const textStyle = TextStyle(
      color: AppColors.text,
      fontWeight: FontWeight.w700,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DropdownButtonFormField<String>(
          key: ValueKey((value, hint, _completedAttempts)),
          initialValue: value,
          isExpanded: true,
          style: textStyle,
          dropdownColor: AppColors.surface,
          iconEnabledColor: AppColors.text,
          decoration: InputDecoration(
            labelText: widget.label,
            labelStyle: const TextStyle(color: AppColors.muted),
            floatingLabelStyle: const TextStyle(
              color: AppColors.secondaryButton,
            ),
          ),
          hint: Text(hint, style: textStyle, overflow: TextOverflow.ellipsis),
          items: [
            const DropdownMenuItem(value: '', child: Text('(Not set)')),
            for (final judge in names.entries)
              DropdownMenuItem(
                value: judge.key,
                child: Text(judge.value, overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: _saving || widget.entries.isEmpty || widget.onApply == null
              ? null
              : _apply,
        ),
        if ((_saving ? 'Updating judge…' : _message) case final message?) ...[
          const SizedBox(height: 8),
          Semantics(
            liveRegion: true,
            child: Text(
              message,
              style: TextStyle(
                color: _saving
                    ? AppColors.muted
                    : _failed
                    ? AppColors.danger
                    : AppColors.success,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ],
    );
  }
}
