import 'package:flutter/material.dart';

import '../../reporting_core/network/transient_retry.dart';
import '../../services/ringmaster_backend.dart';
import '../../services/show_comparison_service.dart';
import '../../services/show_finances_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/rm_widgets.dart';

typedef _Count = ({String label, int count});

class ShowOverviewEntryData {
  ShowOverviewEntryData._(Map<String, dynamic> data)
    : activeEntries = (data['active_entries'] as num).toInt(),
      exhibitors = (data['exhibitors'] as num).toInt(),
      _sections = _counts(data['sections'] as List),
      _breeds = _counts(data['breeds'] as List);

  final int activeEntries;
  final int exhibitors;
  final List<_Count> _sections;
  final List<_Count> _breeds;

  static List<_Count> _counts(List rows) => [
    for (final row in rows)
      (label: row['label'] as String, count: (row['count'] as num).toInt()),
  ];

  static Future<ShowOverviewEntryData> load(String showId) async {
    final result = await retryTransient(
      () => ringMasterClient.rpc(
        'secretary_show_overview',
        params: {'p_show_id': showId},
      ),
    );
    return ShowOverviewEntryData._(Map<String, dynamic>.from(result as Map));
  }
}

enum _ComparisonMetric { entries, exhibitors, finances }

class ShowOverviewComparison extends StatefulWidget {
  const ShowOverviewComparison({
    super.key,
    required this.snapshot,
    required this.current,
    required this.currentDate,
    required this.entriesOpen,
    required this.onRetry,
    this.currentFinances,
    this.onRetryFinances,
    this.onConfigure,
  });

  final AsyncSnapshot<ShowComparison> snapshot;
  final ShowOverviewEntryData current;
  final DateTime currentDate;
  final bool entriesOpen;
  final VoidCallback onRetry;
  final Future<List<Map<String, dynamic>>>? currentFinances;
  final VoidCallback? onRetryFinances;
  final ValueChanged<ShowComparison>? onConfigure;

  @override
  State<ShowOverviewComparison> createState() => _ShowOverviewComparisonState();
}

class _ShowOverviewComparisonState extends State<ShowOverviewComparison> {
  _ComparisonMetric _metric = _ComparisonMetric.entries;
  final _pastFinances = <String, Future<List<Map<String, dynamic>>>>{};

  @override
  void didUpdateWidget(ShowOverviewComparison oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.currentFinances != widget.currentFinances ||
        oldWidget.snapshot.data != widget.snapshot.data) {
      _pastFinances.clear();
    }
    if (_metric == _ComparisonMetric.finances &&
        widget.currentFinances == null) {
      _metric = _ComparisonMetric.entries;
    }
  }

  Future<List<Map<String, dynamic>>> _loadPastFinances(String showId) =>
      _pastFinances.putIfAbsent(
        showId,
        () => ShowFinancesService(ringMasterClient).loadSummary(showId),
      );

  @override
  Widget build(BuildContext context) {
    final comparison = widget.snapshot.data;
    final configure = widget.onConfigure;
    const title = 'Year-over-year comparison';
    if (widget.snapshot.connectionState == ConnectionState.waiting ||
        comparison == null) {
      return _OverviewCard(
        title: title,
        child: _OverviewLoadState(
          snapshot: widget.snapshot,
          unavailable: 'Show history is unavailable.',
          onRetry: widget.onRetry,
        ),
      );
    }
    final gear = configure == null
        ? null
        : IconButton(
            tooltip: 'Choose comparison shows',
            icon: const Icon(
              Icons.settings_outlined,
              color: AppColors.secondaryButton,
            ),
            onPressed: () => configure(comparison),
          );
    if (comparison.editions.isEmpty) {
      return _OverviewCard(
        title: title,
        trailing: gear,
        child: Text(
          comparison.automatic
              ? 'No matching past shows with entry data.'
              : 'No past shows selected.',
        ),
      );
    }

    final dates = MaterialLocalizations.of(context);
    final showingEntries = _metric == _ComparisonMetric.entries;
    final currentFinances = widget.currentFinances;
    final rows = [
      (
        showId: null,
        label: '${widget.currentDate.year} · Current show',
        count: showingEntries
            ? widget.current.activeEntries
            : widget.current.exhibitors,
        note: widget.entriesOpen ? 'Entries are still open' : null,
      ),
      for (final edition in comparison.editions)
        (
          showId: edition.show.id,
          label: edition.show.name,
          count: showingEntries ? edition.activeEntries : edition.exhibitors,
          note:
              '${dates.formatShortDate(edition.show.date)} · ${switch (edition.matchType) {
                'name' => 'Show name and weekend match',
                'similar_name' => 'Similar show name and weekend',
                'manual' => 'Selected for comparison',
                _ => 'Hosting club and weekend match',
              }}',
        ),
    ];
    final maximum = rows.fold<int>(
      0,
      (max, row) => max < row.count ? row.count : max,
    );
    return _OverviewCard(
      title: title,
      trailing: gear,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SegmentedButton<_ComparisonMetric>(
            showSelectedIcon: false,
            style: ButtonStyle(
              foregroundColor: const WidgetStatePropertyAll(AppColors.text),
              backgroundColor: WidgetStateProperty.resolveWith(
                (states) => states.contains(WidgetState.selected)
                    ? AppColors.infoBg
                    : null,
              ),
            ),
            segments: [
              const ButtonSegment(
                value: _ComparisonMetric.entries,
                label: Text('Entries'),
              ),
              const ButtonSegment(
                value: _ComparisonMetric.exhibitors,
                label: Text('Exhibitors'),
              ),
              if (currentFinances != null)
                const ButtonSegment(
                  value: _ComparisonMetric.finances,
                  label: Text('Finances'),
                ),
            ],
            selected: {_metric},
            onSelectionChanged: (selection) =>
                setState(() => _metric = selection.single),
          ),
          const SizedBox(height: AppSpacing.lg),
          if (_metric == _ComparisonMetric.finances && currentFinances != null)
            LayoutBuilder(
              builder: (context, constraints) {
                final wide = constraints.maxWidth >= 600;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (wide) ...[
                      _financeEditionLine(
                        wide: true,
                        heading: const Text(
                          'Show',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                        amounts: _financeColumns([
                          for (final label in _financeMetrics.keys)
                            Text(
                              label,
                              textAlign: TextAlign.end,
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                        ]),
                      ),
                      const Divider(),
                    ],
                    for (final (index, row) in rows.indexed) ...[
                      if (index > 0) const Divider(height: AppSpacing.xxl),
                      _financeEdition(
                        label: row.label,
                        note: row.note,
                        future: row.showId == null
                            ? currentFinances
                            : _loadPastFinances(row.showId!),
                        onRetry: row.showId == null
                            ? widget.onRetryFinances
                            : () => setState(() {
                                _pastFinances.remove(row.showId);
                              }),
                        wide: wide,
                      ),
                    ],
                  ],
                );
              },
            )
          else
            for (final (index, row) in rows.indexed)
              _OverviewBar(
                label: row.label,
                count: row.count,
                maximum: maximum,
                color: index == 0
                    ? AppColors.secondaryButton
                    : AppColors.headerDark,
                note: row.note,
              ),
        ],
      ),
    );
  }

  Widget _financeEdition({
    required String label,
    required String? note,
    required Future<List<Map<String, dynamic>>> future,
    required VoidCallback? onRetry,
    required bool wide,
  }) => _financeEditionLine(
    wide: wide,
    heading: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(fontWeight: FontWeight.w700)),
        if (note != null)
          Text(
            note,
            style: const TextStyle(color: AppColors.muted, fontSize: 12),
          ),
      ],
    ),
    amounts: FutureBuilder<List<Map<String, dynamic>>>(
      future: future,
      builder: (context, snapshot) {
        final summaries = snapshot.data;
        if (snapshot.connectionState == ConnectionState.waiting ||
            summaries == null) {
          return _OverviewLoadState(
            snapshot: snapshot,
            unavailable: 'Finance totals are unavailable.',
            onRetry: onRetry,
          );
        }
        return _FinanceAmounts(summaries: summaries, columns: wide);
      },
    ),
  );
}

class ShowOverviewEntries extends StatelessWidget {
  const ShowOverviewEntries({
    super.key,
    required this.snapshot,
    required this.onRetry,
    required this.onOpenEntries,
  });

  final AsyncSnapshot<ShowOverviewEntryData> snapshot;
  final VoidCallback onRetry;
  final VoidCallback? onOpenEntries;

  @override
  Widget build(BuildContext context) {
    final data = snapshot.data;
    if (snapshot.connectionState == ConnectionState.waiting || data == null) {
      return _OverviewCard(
        title: 'Entry activity',
        child: _OverviewLoadState(
          snapshot: snapshot,
          unavailable: 'Entry counts are unavailable.',
          onRetry: onRetry,
        ),
      );
    }
    final sectionsWithEntries = data._sections
        .where((section) => section.count > 0)
        .length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _OverviewMetrics(
          items: [
            (
              label: 'Active entries',
              value: data.activeEntries,
              icon: Icons.list_alt,
            ),
            (
              label: 'Exhibitors',
              value: data.exhibitors,
              icon: Icons.groups_outlined,
            ),
            (
              label: 'Sections with entries',
              value: sectionsWithEntries,
              icon: Icons.view_module_outlined,
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.lg),
        ShowOverviewCardPair(
          first: _OverviewCard(
            title: 'Entries by section',
            action: 'Entry Management',
            onAction: onOpenEntries,
            child: _HorizontalBars(
              rows: data._sections,
              color: AppColors.secondaryButton,
              empty: 'No enabled sections.',
            ),
          ),
          second: _OverviewCard(
            title: 'Most-entered breeds',
            child: _HorizontalBars(
              rows: data._breeds,
              color: AppColors.headerDark,
              empty: 'No active entries yet.',
            ),
          ),
        ),
      ],
    );
  }
}

class ShowOverviewCardPair extends StatelessWidget {
  const ShowOverviewCardPair({super.key, required this.first, this.second});

  final Widget first;
  final Widget? second;

  @override
  Widget build(BuildContext context) {
    final other = second;
    if (other == null) return first;
    return LayoutBuilder(
      builder: (context, constraints) => constraints.maxWidth >= 640
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: first),
                const SizedBox(width: AppSpacing.lg),
                Expanded(child: other),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                first,
                const SizedBox(height: AppSpacing.lg),
                other,
              ],
            ),
    );
  }
}

class ShowOverviewFinances extends StatelessWidget {
  const ShowOverviewFinances({
    super.key,
    required this.snapshot,
    required this.onRetry,
    required this.onOpenFinances,
  });

  final AsyncSnapshot<List<Map<String, dynamic>>> snapshot;
  final VoidCallback onRetry;
  final VoidCallback? onOpenFinances;

  @override
  Widget build(BuildContext context) {
    final summaries = snapshot.data;
    return _OverviewCard(
      title: 'Finance summary',
      action: 'Open Show Finances',
      onAction: onOpenFinances,
      child:
          snapshot.connectionState == ConnectionState.waiting ||
              summaries == null
          ? _OverviewLoadState(
              snapshot: snapshot,
              unavailable: 'Finance totals are unavailable.',
              onRetry: onRetry,
            )
          : _FinanceAmounts(summaries: summaries),
    );
  }
}

const _financeMetrics = {
  'Charged for show': 'charges_cents',
  'Outstanding': 'due_cents',
  'Club earned (estimate)': 'club_earned_cents',
};

Widget _financeEditionLine({
  required bool wide,
  required Widget heading,
  required Widget amounts,
}) => wide
    ? Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(flex: 2, child: heading),
          const SizedBox(width: AppSpacing.md),
          Expanded(flex: 3, child: amounts),
        ],
      )
    : Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          heading,
          const SizedBox(height: AppSpacing.sm),
          amounts,
        ],
      );

Widget _financeColumns(List<Widget> cells) => Row(
  crossAxisAlignment: CrossAxisAlignment.start,
  children: [
    for (final (index, cell) in cells.indexed) ...[
      if (index > 0) const SizedBox(width: AppSpacing.sm),
      Expanded(child: cell),
    ],
  ],
);

class _FinanceAmounts extends StatelessWidget {
  const _FinanceAmounts({required this.summaries, this.columns = false});

  final List<Map<String, dynamic>> summaries;
  final bool columns;

  Widget _amount(Map<String, dynamic> summary, String metric, {String? label}) {
    final cents = summary[metric];
    final amount = cents == null
        ? 'Unavailable'
        : financeMoney(financeCents(cents), summary['currency'] as String);
    final text = Text(
      amount,
      textAlign: TextAlign.end,
      style: const TextStyle(fontWeight: FontWeight.w700),
    );
    return label == null
        ? text
        : Semantics(
            label: '$label: $amount',
            excludeSemantics: true,
            child: text,
          );
  }

  @override
  Widget build(BuildContext context) {
    if (summaries.isEmpty) return const Text('No finance activity recorded.');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (index, summary) in summaries.indexed) ...[
          if (index > 0) const Divider(height: AppSpacing.xxl),
          if (columns)
            _financeColumns([
              for (final metric in _financeMetrics.entries)
                _amount(summary, metric.value, label: metric.key),
            ])
          else
            for (final metric in _financeMetrics.entries)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: Text(metric.key)),
                    const SizedBox(width: AppSpacing.sm),
                    Flexible(child: _amount(summary, metric.value)),
                  ],
                ),
              ),
        ],
      ],
    );
  }
}

class ShowOverviewCheckin extends StatelessWidget {
  const ShowOverviewCheckin({
    super.key,
    required this.snapshot,
    required this.onRetry,
    required this.onOpenCheckin,
  });

  final AsyncSnapshot<Map<String, dynamic>> snapshot;
  final VoidCallback onRetry;
  final VoidCallback? onOpenCheckin;

  @override
  Widget build(BuildContext context) {
    final data = snapshot.data;
    final wave = data?['wave_name'] as String?;
    final records = data?['records'] as Map?;
    int count(String status) => (records?[status] as num?)?.toInt() ?? 0;

    final statuses = [
      (
        label: 'Checked in',
        count: count('completed') + count('reviewed') + count('locked'),
        color: AppColors.success,
      ),
      (
        label: 'In progress',
        count: count('in_progress'),
        color: AppColors.headerDark,
      ),
      (
        label: 'Not started',
        count: count('not_started'),
        color: AppColors.muted,
      ),
    ];
    final pending = (data?['pending_change_requests'] as num?)?.toInt() ?? 0;
    final unpaid = (data?['unpaid_exhibitors'] as num?)?.toInt() ?? 0;
    final formatted = MaterialLocalizations.of(context).formatDecimal;

    return _OverviewCard(
      title: wave == null ? 'Check-in progress' : '$wave check-in progress',
      action: 'Check-In Dashboard',
      onAction: onOpenCheckin,
      child: snapshot.connectionState == ConnectionState.waiting || data == null
          ? _OverviewLoadState(
              snapshot: snapshot,
              unavailable: 'Check-in status is unavailable.',
              onRetry: onRetry,
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (statuses.any((status) => status.count > 0)) ...[
                  const Text('Recorded check-ins'),
                  const SizedBox(height: AppSpacing.sm),
                  ExcludeSemantics(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(AppRadius.pill),
                      child: SizedBox(
                        height: AppSpacing.md,
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (final status in statuses)
                              if (status.count > 0)
                                Expanded(
                                  flex: status.count,
                                  child: ColoredBox(color: status.color),
                                ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  Wrap(
                    spacing: AppSpacing.lg,
                    runSpacing: AppSpacing.sm,
                    children: [
                      for (final status in statuses)
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.circle, color: status.color, size: 10),
                            const SizedBox(width: AppSpacing.xs),
                            Text('${status.label} ${formatted(status.count)}'),
                          ],
                        ),
                    ],
                  ),
                ] else
                  const Text('No check-in activity yet.'),
                const SizedBox(height: AppSpacing.lg),
                Wrap(
                  spacing: AppSpacing.sm,
                  runSpacing: AppSpacing.sm,
                  children: [
                    RMBadge(
                      icon: Icons.playlist_add_check,
                      text:
                          '${formatted(pending)} pending change request${pending == 1 ? '' : 's'}',
                    ),
                    RMBadge(
                      icon: Icons.payments_outlined,
                      text:
                          '${formatted(unpaid)} exhibitor${unpaid == 1 ? '' : 's'} with balances due',
                    ),
                  ],
                ),
              ],
            ),
    );
  }
}

class _OverviewMetrics extends StatelessWidget {
  const _OverviewMetrics({required this.items});

  final List<({String label, int value, IconData icon})> items;

  @override
  Widget build(BuildContext context) {
    final formatted = MaterialLocalizations.of(context).formatDecimal;
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.maxWidth >= 348 ? 3 : 2;
        final width =
            (constraints.maxWidth - (columns - 1) * AppSpacing.sm) / columns;
        return Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.sm,
          children: [
            for (final item in items)
              SizedBox(
                width: width,
                child: RMCard(
                  padding: const EdgeInsets.all(AppSpacing.md),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        item.icon,
                        size: 21,
                        color: AppColors.secondaryButton,
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      Text(
                        formatted(item.value),
                        style: Theme.of(context).textTheme.headlineSmall
                            ?.copyWith(
                              color: AppColors.text,
                              fontWeight: FontWeight.w800,
                            ),
                      ),
                      Text(
                        item.label,
                        style: const TextStyle(color: AppColors.muted),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _HorizontalBars extends StatelessWidget {
  const _HorizontalBars({
    required this.rows,
    required this.color,
    required this.empty,
  });

  final List<_Count> rows;
  final Color color;
  final String empty;

  @override
  Widget build(BuildContext context) {
    if (rows.isEmpty) return Text(empty);
    final maximum = rows.fold<int>(
      0,
      (max, bar) => max < bar.count ? bar.count : max,
    );
    return Column(
      children: [
        for (final row in rows)
          _OverviewBar(
            label: row.label,
            count: row.count,
            maximum: maximum,
            color: color,
          ),
      ],
    );
  }
}

class _OverviewBar extends StatelessWidget {
  const _OverviewBar({
    required this.label,
    required this.count,
    required this.maximum,
    required this.color,
    this.note,
  });

  final String label;
  final int count;
  final int maximum;
  final Color color;
  final String? note;

  @override
  Widget build(BuildContext context) {
    final formatted = MaterialLocalizations.of(context).formatDecimal;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: Text(label)),
              const SizedBox(width: AppSpacing.md),
              Text(
                formatted(count),
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          ExcludeSemantics(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(AppRadius.pill),
              child: LinearProgressIndicator(
                value: maximum == 0 ? 0 : count / maximum,
                minHeight: 7,
                color: color,
                backgroundColor: color.withValues(alpha: .15),
              ),
            ),
          ),
          if (note case final text?) ...[
            const SizedBox(height: AppSpacing.xs),
            Text(
              text,
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: AppColors.muted),
            ),
          ],
        ],
      ),
    );
  }
}

class _OverviewCard extends StatelessWidget {
  const _OverviewCard({
    required this.title,
    required this.child,
    this.action,
    this.onAction,
    this.trailing,
  });

  final String title;
  final Widget child;
  final String? action;
  final VoidCallback? onAction;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return RMCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          RMSectionHeader(title: title, trailing: trailing),
          const SizedBox(height: AppSpacing.md),
          child,
          if (action != null && onAction != null) ...[
            const SizedBox(height: AppSpacing.xs),
            TextButton.icon(
              onPressed: onAction,
              icon: const Icon(Icons.arrow_forward, size: 18),
              label: Text(action!),
              iconAlignment: IconAlignment.end,
            ),
          ],
        ],
      ),
    );
  }
}

class _OverviewLoadState extends StatelessWidget {
  const _OverviewLoadState({
    required this.snapshot,
    required this.unavailable,
    required this.onRetry,
  });

  final AsyncSnapshot<Object?> snapshot;
  final String unavailable;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    if (snapshot.connectionState == ConnectionState.waiting) {
      return const LinearProgressIndicator(
        semanticsLabel: 'Loading overview data',
      );
    }
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(unavailable),
        if (onRetry != null)
          TextButton(onPressed: onRetry, child: const Text('Retry')),
      ],
    );
  }
}
