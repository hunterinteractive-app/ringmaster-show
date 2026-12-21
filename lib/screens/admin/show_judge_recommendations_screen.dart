import 'package:flutter/material.dart';

import '../../services/app_session.dart';
import '../../services/ringmaster_backend.dart';
import '../../theme/app_theme.dart';
import '../../utils/csv_exporter.dart';
import '../../widgets/ringmaster_page_shell.dart';
import 'closeout/csv/report_csv.dart';

class ShowJudgeRecommendationsScreen extends StatefulWidget {
  const ShowJudgeRecommendationsScreen({
    super.key,
    required this.showId,
    required this.showName,
    required this.defaultYear,
    this.readOnly = false,
  });

  final String showId, showName;
  final int defaultYear;
  final bool readOnly;

  @override
  State<ShowJudgeRecommendationsScreen> createState() =>
      _ShowJudgeRecommendationsScreenState();
}

class _ShowJudgeRecommendationsScreenState
    extends State<ShowJudgeRecommendationsScreen> {
  final _form = GlobalKey<FormState>();
  final _year = TextEditingController();
  final _prompt = TextEditingController();
  List<Map<String, dynamic>>? _responses;
  bool _loading = true, _enabled = false, _saving = false;
  String? _error;

  bool get _canEdit => !widget.readOnly && !AppSession.supportReadOnly;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _year.dispose();
    _prompt.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final report =
          await ringMasterClient.rpc(
                'get_show_judge_recommendations',
                params: {'p_show_id': widget.showId},
              )
              as Map;
      if (!mounted) return;
      setState(() {
        _year.text = '${report['year'] ?? widget.defaultYear}';
        _prompt.text =
            (report['prompt'] as String?) ??
            'Who would you recommend to judge the convention?';
        _enabled = report['enabled'] == true;
        _responses = (report['responses'] as List).cast<Map<String, dynamic>>();
      });
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = 'Could not load judge recommendations. Try reloading.',
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _save() async {
    if (!_canEdit || _saving || !_form.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ringMasterClient.rpc(
        'set_show_judge_recommendations',
        params: {
          'p_show_id': widget.showId,
          'p_year': int.parse(_year.text.trim()),
          'p_enabled': _enabled,
          'p_prompt': _prompt.text.trim(),
        },
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Judge recommendation settings saved.')),
      );
      await _load();
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = 'Could not save judge recommendation settings. $error',
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _download() async {
    final file = ReportCsvTable(
      const [
        'Convention year',
        'Respondent',
        'Judge',
        'ARBA judge number',
        'Source',
      ],
      [
        for (final response in _responses!)
          for (final judge in (response['suggestions'] as List).cast<Map>())
            [
              response['recommendation_year'],
              response['respondent_name'],
              judge['name'],
              judge['judge_number'],
              judge['id'] == null ? 'Write-in' : 'Directory',
            ],
      ],
    ).toFile(title: 'Judge Recommendations', showName: widget.showName);
    try {
      await exportCsvBytes(bytes: file.bytes, suggestedName: file.fileName);
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = 'Could not download recommendations. Try again.',
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) => RingMasterPageShell(
    title: 'Judge Recommendations',
    subtitle: widget.showName,
    showId: widget.showId,
    useScrollView: true,
    actions: [
      IconButton(
        tooltip: 'Reload recommendations',
        onPressed: _saving || _loading ? null : _load,
        icon: const Icon(Icons.refresh),
      ),
    ],
    body: _loading
        ? const Center(child: CircularProgressIndicator())
        : AppTheme.surfaceTextScope(
            context,
            child: Card(
              color: AppColors.surface,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_error case final error?)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Text(
                          error,
                          style: const TextStyle(color: AppColors.danger),
                        ),
                      ),
                    if (_responses != null) ...[
                      Form(
                        key: _form,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SwitchListTile(
                              contentPadding: EdgeInsets.zero,
                              title: const Text(
                                'Ask for judge recommendations at checkout',
                              ),
                              value: _enabled,
                              onChanged: !_canEdit || _saving
                                  ? null
                                  : (value) => setState(() => _enabled = value),
                            ),
                            const SizedBox(height: 8),
                            TextFormField(
                              controller: _year,
                              enabled: _canEdit && !_saving,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(
                                labelText: 'Convention year',
                              ),
                              validator: (value) {
                                final year = int.tryParse(value?.trim() ?? '');
                                return year == null ||
                                        year < 1900 ||
                                        year > 9999
                                    ? 'Enter a four-digit convention year.'
                                    : null;
                              },
                            ),
                            const SizedBox(height: 12),
                            TextFormField(
                              controller: _prompt,
                              enabled: _canEdit && !_saving,
                              minLines: 2,
                              maxLines: 5,
                              maxLength: 500,
                              decoration: const InputDecoration(
                                labelText: 'Checkout question',
                                alignLabelWithHint: true,
                              ),
                              validator: (value) => (value ?? '').trim().isEmpty
                                  ? 'Enter a checkout question.'
                                  : null,
                            ),
                            if (_canEdit)
                              Padding(
                                padding: const EdgeInsets.only(top: 12),
                                child: FilledButton(
                                  onPressed: _saving ? null : _save,
                                  child: const Text('Save settings'),
                                ),
                              ),
                          ],
                        ),
                      ),
                      const Divider(height: 32),
                      _judgeResults(context),
                    ],
                  ],
                ),
              ),
            ),
          ),
  );

  Widget _judgeResults(BuildContext context) {
    final byYear =
        <int, Map<String, ({String name, String source, int votes})>>{};
    final respondents = <int, int>{};
    for (final response in _responses!) {
      final year = response['recommendation_year'] as int;
      respondents.update(year, (count) => count + 1, ifAbsent: () => 1);
      final tally = byYear.putIfAbsent(year, () => {});
      for (final judge in (response['suggestions'] as List).cast<Map>()) {
        final name = judge['name'] as String;
        final number = judge['judge_number']?.toString();
        final id = judge['id'];
        final key = id?.toString() ?? name.toLowerCase();
        final votes = (tally[key]?.votes ?? 0) + 1;
        tally[key] = (
          name: name,
          source: id == null
              ? 'Write-in'
              : number == null || number.isEmpty
              ? 'Directory'
              : 'ARBA #$number',
          votes: votes,
        );
      }
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (byYear.isEmpty)
          const Text('No recommendations from completed checkouts yet.')
        else ...[
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              onPressed: _download,
              icon: const Icon(Icons.download),
              label: const Text('Download recommendations CSV'),
            ),
          ),
          for (final year
              in byYear.keys.toList()..sort((a, b) => b.compareTo(a))) ...[
            const SizedBox(height: 16),
            Text(
              '$year recommendations',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            Text('${respondents[year]} checkout responses'),
            for (final judge
                in byYear[year]!.values.toList()..sort((a, b) {
                  final byVotes = b.votes.compareTo(a.votes);
                  return byVotes == 0
                      ? a.name.toLowerCase().compareTo(b.name.toLowerCase())
                      : byVotes;
                }))
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text(judge.name),
                subtitle: Text(judge.source),
                trailing: Text(
                  '${judge.votes} ${judge.votes == 1 ? 'vote' : 'votes'}',
                ),
              ),
          ],
        ],
      ],
    );
  }
}
