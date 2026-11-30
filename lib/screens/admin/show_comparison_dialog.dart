import 'dart:async';

import 'package:flutter/material.dart';

import '../../services/show_comparison_service.dart';
import '../../theme/app_theme.dart';

class ShowComparisonDialog extends StatefulWidget {
  const ShowComparisonDialog({
    super.key,
    required this.service,
    required this.comparison,
  });

  final ShowComparisonService service;
  final ShowComparison comparison;

  static Future<bool?> open(
    BuildContext context, {
    required ShowComparisonService service,
    required ShowComparison comparison,
  }) => showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (context) => Theme(
      data: AppTheme.surfaceDialogTheme(Theme.of(context)),
      child: ShowComparisonDialog(service: service, comparison: comparison),
    ),
  );

  @override
  State<ShowComparisonDialog> createState() => _ShowComparisonDialogState();
}

class _ShowComparisonDialogState extends State<ShowComparisonDialog> {
  final _search = TextEditingController();
  late final Map<String, ShowComparisonOption> _selected;
  late Future<List<ShowComparisonOption>> _options;
  Timer? _searchDelay;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _selected = {
      for (final edition in widget.comparison.editions)
        edition.show.id: edition.show,
    };
    _options = widget.service.findShows('');
  }

  @override
  void dispose() {
    _searchDelay?.cancel();
    _search.dispose();
    super.dispose();
  }

  void _searchShows() {
    _searchDelay?.cancel();
    final options = widget.service.findShows(_search.text);
    setState(() {
      _options = options;
    });
  }

  void _scheduleSearch(String _) {
    _searchDelay?.cancel();
    _searchDelay = Timer(const Duration(milliseconds: 250), _searchShows);
  }

  Future<void> _save(List<String>? ids) async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.service.save(ids);
      if (mounted) Navigator.of(context).pop(true);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = 'Could not save the comparison. Please try again.';
      });
    }
  }

  String _details(BuildContext context, ShowComparisonOption show) => [
    MaterialLocalizations.of(context).formatShortDate(show.date),
    if (show.clubName?.trim().isNotEmpty == true) show.clubName!,
  ].join(' · ');

  @override
  Widget build(BuildContext context) {
    const max = ShowComparison.maxPastShows;
    final atLimit = _selected.length >= max;
    return PopScope(
      canPop: !_saving,
      child: AlertDialog(
        title: const Text('Choose comparison shows'),
        scrollable: true,
        content: SizedBox(
          width: 480,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('${_selected.length} of $max past shows selected'),
              if (atLimit) const Text('Remove a show to add another.'),
              for (final selection in _selected.values)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(selection.name),
                  subtitle: Text(_details(context, selection)),
                  trailing: IconButton(
                    tooltip: 'Remove ${selection.name}',
                    onPressed: _saving
                        ? null
                        : () => setState(() => _selected.remove(selection.id)),
                    icon: const Icon(Icons.remove_circle_outline),
                  ),
                ),
              const SizedBox(height: AppSpacing.md),
              TextField(
                controller: _search,
                enabled: !_saving,
                decoration: const InputDecoration(
                  labelText: 'Search past shows',
                  hintText: 'Show name, club, or year',
                  prefixIcon: Icon(Icons.search),
                ),
                onChanged: _scheduleSearch,
                onSubmitted: (_) => _searchShows(),
              ),
              const SizedBox(height: AppSpacing.sm),
              SizedBox(
                height: 208,
                child: FutureBuilder<List<ShowComparisonOption>>(
                  future: _options,
                  builder: (context, snapshot) {
                    if (snapshot.connectionState != ConnectionState.done) {
                      return const Center(child: CircularProgressIndicator());
                    }
                    if (snapshot.hasError) {
                      return Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Text('Could not load past shows.'),
                          TextButton(
                            onPressed: _saving ? null : _searchShows,
                            child: const Text('Retry'),
                          ),
                        ],
                      );
                    }
                    final available = snapshot.data!
                        .where((show) => !_selected.containsKey(show.id))
                        .toList();
                    if (available.isEmpty) {
                      return const Center(
                        child: Text('No other past shows found.'),
                      );
                    }
                    return ListView.builder(
                      primary: false,
                      padding: EdgeInsets.zero,
                      itemCount: available.length,
                      itemBuilder: (context, index) {
                        final show = available[index];
                        return ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(show.name),
                          subtitle: Text(_details(context, show)),
                          trailing: IconButton(
                            tooltip: 'Add ${show.name}',
                            icon: const Icon(Icons.add_circle_outline),
                            onPressed: _saving || atLimit
                                ? null
                                : () =>
                                      setState(() => _selected[show.id] = show),
                          ),
                        );
                      },
                    );
                  },
                ),
              ),
              if (_error case final error?) ...[
                const SizedBox(height: AppSpacing.sm),
                Text(error, style: const TextStyle(color: AppColors.danger)),
              ],
            ],
          ),
        ),
        actions: [
          if (!widget.comparison.automatic)
            TextButton(
              onPressed: _saving ? null : () => _save(null),
              child: const Text('Use automatic matches'),
            ),
          TextButton(
            onPressed: _saving ? null : () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: _saving ? null : () => _save(_selected.keys.toList()),
            child: Text(_saving ? 'Saving…' : 'Save comparison'),
          ),
        ],
      ),
    );
  }
}
