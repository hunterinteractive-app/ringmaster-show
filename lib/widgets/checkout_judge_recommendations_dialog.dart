import 'package:flutter/material.dart';

import '../services/ringmaster_backend.dart';
import '../theme/app_theme.dart';

Future<bool> collectCheckoutJudgeRecommendations(
  BuildContext context,
  String cartId,
  Map<String, dynamic> survey,
) async {
  final year = (survey['year'] as num).toInt();
  final judges = (survey['judges'] as List).cast<Map<String, dynamic>>();
  return await showDialog<bool>(
        context: context,
        builder: (dialogContext) => Theme(
          data: AppTheme.surfaceDialogTheme(Theme.of(dialogContext)),
          child: _CheckoutJudgeRecommendationsDialog(
            year: year,
            prompt: survey['prompt'] as String,
            judges: judges,
            save: (judgeIds, writeIns) async {
              await ringMasterClient.rpc(
                'save_cart_judge_recommendations',
                params: {
                  'p_cart_id': cartId,
                  'p_year': year,
                  'p_judge_ids': judgeIds,
                  'p_write_ins': writeIns,
                },
              );
            },
          ),
        ),
      ) ??
      false;
}

class _CheckoutJudgeRecommendationsDialog extends StatefulWidget {
  const _CheckoutJudgeRecommendationsDialog({
    required this.year,
    required this.prompt,
    required this.judges,
    required this.save,
  });

  final int year;
  final String prompt;
  final List<Map<String, dynamic>> judges;
  final Future<void> Function(List<String> judgeIds, List<String> writeIns)
  save;

  @override
  State<_CheckoutJudgeRecommendationsDialog> createState() =>
      _CheckoutJudgeRecommendationsDialogState();
}

class _CheckoutJudgeRecommendationsDialogState
    extends State<_CheckoutJudgeRecommendationsDialog> {
  final _writeIns = TextEditingController();
  final _selected = <String>{};
  String _search = '';
  String? _error;
  bool _saving = false;

  List<String> get _otherNames => _writeIns.text
      .split(RegExp(r'[\r\n]+'))
      .map((name) => name.trim())
      .where((name) => name.isNotEmpty)
      .toList();

  Future<void> _continue() async {
    final otherNames = _otherNames;
    if (_saving || (_selected.isEmpty && otherNames.isEmpty)) return;
    if (otherNames.any((name) => name.length > 160)) {
      setState(
        () => _error = 'Use one name per line, up to 160 characters per name.',
      );
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.save(_selected.toList(), otherNames);
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (mounted) {
        setState(
          () => _error =
              'Recommendations could not be saved. Try again or skip to continue.',
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  void dispose() {
    _writeIns.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final matches = widget.judges
        .where(
          (judge) =>
              _search.isEmpty ||
              '${judge['name']} ${judge['judge_number'] ?? ''}'
                  .toLowerCase()
                  .contains(_search),
        )
        .toList();
    return PopScope(
      canPop: !_saving,
      child: AlertDialog(
        title: Text('${widget.year} Judge Recommendations'),
        scrollable: true,
        content: SizedBox(
          width: 480,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(widget.prompt),
              const SizedBox(height: 4),
              const Text(
                'Select as many judges as you like or add names below.',
              ),
              if (widget.judges.isNotEmpty) ...[
                const SizedBox(height: 12),
                TextField(
                  enabled: !_saving,
                  decoration: const InputDecoration(
                    labelText: 'Search judges',
                    prefixIcon: Icon(Icons.search),
                  ),
                  onChanged: (value) =>
                      setState(() => _search = value.trim().toLowerCase()),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text('${_selected.length} selected'),
                ),
                if (matches.isEmpty)
                  const Text(
                    'No matching judges. You can write in a name below.',
                  )
                else
                  SizedBox(
                    height: 176,
                    child: ListView.builder(
                      primary: false,
                      itemCount: matches.length,
                      itemBuilder: (context, index) {
                        final judge = matches[index];
                        final id = judge['id'] as String;
                        final number = judge['judge_number']?.toString() ?? '';
                        return CheckboxListTile(
                          key: ValueKey(id),
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          controlAffinity: ListTileControlAffinity.leading,
                          title: Text(judge['name'] as String),
                          subtitle: number.isEmpty
                              ? null
                              : Text('ARBA #$number'),
                          value: _selected.contains(id),
                          onChanged: _saving
                              ? null
                              : (selected) => setState(() {
                                  if (selected == true) {
                                    _selected.add(id);
                                  } else {
                                    _selected.remove(id);
                                  }
                                }),
                        );
                      },
                    ),
                  ),
              ],
              const SizedBox(height: 12),
              TextField(
                controller: _writeIns,
                enabled: !_saving,
                keyboardType: TextInputType.multiline,
                textCapitalization: TextCapitalization.words,
                minLines: 2,
                maxLines: 4,
                decoration: const InputDecoration(
                  labelText: 'Other judge names',
                  helperText: 'Enter one name per line.',
                  alignLabelWithHint: true,
                ),
                onChanged: (_) => setState(() {}),
              ),
              if (_error case final error?)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    error,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.pop(context, false),
            child: const Text('Back to cart'),
          ),
          TextButton(
            onPressed: _saving ? null : () => Navigator.pop(context, true),
            child: const Text('Skip'),
          ),
          FilledButton(
            onPressed: _saving || (_selected.isEmpty && _otherNames.isEmpty)
                ? null
                : _continue,
            child: Text(_saving ? 'Saving…' : 'Save and continue'),
          ),
        ],
      ),
    );
  }
}
