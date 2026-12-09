import 'final_award_lineup.dart';
import 'lineup_timing.dart';
import 'lineup_judge_eligibility.dart';
import 'specialty_lineup_dialog.dart';
// lib/superintendent/superintendent_lineup_screen.dart
// ignore_for_file: use_build_context_synchronously

import 'dart:typed_data';
import 'linked_workspace_data.dart';

import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:ringmaster_show/services/ringmaster_backend.dart';

import 'package:ringmaster_show/theme/app_theme.dart';
import 'package:ringmaster_show/widgets/ringmaster_page_shell.dart';

SupabaseClient get supabase => ringMasterClient;

bool _isCommercialBreed(String breed) =>
    breed.trim().toLowerCase() == 'commercial';

/// Commercial entries use `breed = Commercial` and their actual class
/// (Roasters, Stewers, Single Fryers, or Meat Pens) in `variety`.  Keep that
/// class in lineup identity so the superintendent can order it separately.
String _lineupBreedIdentity(Map<String, dynamic> row) {
  final breed = (row['breed_id'] ?? row['breed'] ?? '')
      .toString()
      .trim()
      .toLowerCase();
  final species = (row['species'] ?? '').toString().trim().toLowerCase();
  final variety = _isCommercialBreed(breed)
      ? (row['variety_key'] ?? row['variety'] ?? '')
            .toString()
            .trim()
            .toLowerCase()
      : '';
  return '$species|$breed|$variety';
}

String _lineupBreedLabel(String breed, String? variety, [Object? species]) {
  if (breed.trim().toLowerCase() == 'american') {
    final label = switch (species?.toString().trim().toLowerCase()) {
      'rabbit' => 'Rabbit',
      'cavy' => 'Cavy',
      _ => 'Species unassigned',
    };
    return '$breed ($label)';
  }
  final commercialClass = (variety ?? '').trim();
  if (_isCommercialBreed(breed) && commercialClass.isNotEmpty) {
    return 'Commercial — $commercialClass';
  }
  return breed;
}

class SuperintendentLineupScreen extends StatefulWidget {
  const SuperintendentLineupScreen({
    super.key,
    required this.showId,
    required this.showName,
    this.readOnly = false,
    this.workspaceId,
    this.linkedShows = const {},
  });

  final String showId;
  final String showName;
  final bool readOnly;
  final String? workspaceId;
  final Map<String, String> linkedShows;

  @override
  State<SuperintendentLineupScreen> createState() =>
      _SuperintendentLineupScreenState();
}

class _SuperintendentLineupScreenState
    extends State<SuperintendentLineupScreen> {
  late Future<_LineupData> _future;
  int _extraTableCount = 0;
  bool _isAutoFilling = false;
  bool _isSyncingEntries = false;
  bool _isSavingPublishedState = false;
  bool _isExportingPdf = false;
  String _addBreedSortMode = 'letter';
  String? _addBreedShowLetter;

  List<Map<String, dynamic>> _workspaceVersions = [];
  List<Map<String, dynamic>> _awardOptions = [];
  List<Map<String, dynamic>>? _autoFillRows;
  String? _singleWorkspaceId;
  String? get _workspaceId => widget.workspaceId ?? _singleWorkspaceId;
  bool get _usesWorkspace => _workspaceId != null;
  Map<String, String> get _workspaceShows => widget.linkedShows.isEmpty
      ? {widget.showId: widget.showName}
      : widget.linkedShows;
  Future<void> _mutateWorkspace(
    String action,
    Map<String, dynamic> payload,
  ) async {
    final result = await supabase.rpc(
      'mutate_workspace_lineup',
      params: {
        'p_workspace_id': _workspaceId,
        'p_expected': _workspaceVersions,
        'p_action': action,
        'p_payload': payload,
      },
    );
    _workspaceVersions = List<Map<String, dynamic>>.from(result as List);
  }

  Future<bool> _tryWorkspaceChange(
    String action,
    Map<String, dynamic> payload,
  ) async {
    try {
      await _mutateWorkspace(action, payload);
      return true;
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Line-up was not changed: $error')),
        );
        await _refresh();
      }
      return false;
    }
  }

  Future<void> _writeAssignment(Map<String, dynamic> params) async {
    if (_autoFillRows != null) {
      _autoFillRows!.add(params);
      return;
    }
    if (_usesWorkspace) {
      await _mutateWorkspace(
        params['p_award_code'] == null ? 'add' : 'award_add',
        params,
      );
      return;
    }
    await supabase.rpc(
      params.containsKey('p_species')
          ? 'add_species_show_judging_breed'
          : 'upsert_show_judging_assignment',
      params: params,
    );
  }

  @override
  void initState() {
    super.initState();
    _future = _loadData();
  }

  Future<void> _refresh() async {
    setState(() {
      _future = _loadData();
    });
    await _future;
  }

  Future<bool> _syncLineupToEntries() async {
    if (widget.readOnly) return false;
    try {
      if (_usesWorkspace) {
        await _mutateWorkspace('sync', {});
        return true;
      }
      await supabase.rpc(
        'apply_lineup_to_entries',
        params: {'p_show_id': widget.showId},
      );
      return true;
    } catch (error) {
      if (!mounted) return false;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Line-up saved, but entry judge sync failed: $error'),
        ),
      );
      return false;
    }
  }

  Future<void> _manualSyncLineupToEntries() async {
    if (widget.readOnly) return;
    if (_isSyncingEntries) return;

    setState(() => _isSyncingEntries = true);
    final synced = await _syncLineupToEntries();

    if (!mounted) return;
    await _refresh();

    if (!mounted) return;
    setState(() => _isSyncingEntries = false);

    if (synced) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Judges synced to entries.')),
      );
    }
  }

  bool _isJudgeAssignment(Map<String, dynamic> row) {
    return row['is_judge_change'] == true ||
        (row['breed_id'] ?? '').toString() == '__judge_change__';
  }

  String _lineupPdfScope(Map<String, dynamic> row) {
    final scope = (row['scope'] ?? row['section_kind'] ?? row['kind'] ?? '')
        .toString()
        .trim()
        .toLowerCase();
    return switch (scope) {
      'open' => 'Open',
      'youth' => 'Youth',
      _ => '',
    };
  }

  String _lineupPdfItem(Map<String, dynamic> row) {
    if (_isJudgeAssignment(row)) {
      return (row['judge_name'] ?? 'Judge not set').toString().trim();
    }

    final letter =
        (row['show_letter'] ?? row['letter'] ?? row['section_letter'] ?? '')
            .toString()
            .trim();
    final breed = _lineupBreedLabel(
      (row['breed_id'] ?? 'Breed not set').toString(),
      row['variety_key']?.toString(),
      row['species'],
    );
    return letter.isEmpty ? breed : '$letter - $breed';
  }

  int _lineupPdfHeadCount(Map<String, dynamic> row) {
    return (row['entry_count_actual'] as num?)?.toInt() ??
        (row['entry_count_estimated'] as num?)?.toInt() ??
        (row['entry_count'] as num?)?.toInt() ??
        0;
  }

  String _safePdfFilename(String value) {
    final cleaned = value
        .trim()
        .replaceAll(RegExp(r'[^A-Za-z0-9]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    return cleaned.isEmpty ? 'show' : cleaned;
  }

  Future<void> _exportLineupPdf(_LineupData data) async {
    if (_isExportingPdf || data.assignments.isEmpty) return;

    setState(() => _isExportingPdf = true);
    try {
      final grouped = _groupByTable(data.assignments);
      final tableNumbers = _tableNumbersForData(data, grouped);
      final generated = DateTime.now();
      final generatedLabel =
          '${generated.month}/${generated.day}/${generated.year} '
          '${generated.hour == 0
              ? 12
              : generated.hour > 12
              ? generated.hour - 12
              : generated.hour}:${generated.minute.toString().padLeft(2, '0')} '
          '${generated.hour >= 12 ? 'PM' : 'AM'}';
      final document = pw.Document();

      document.addPage(
        pw.MultiPage(
          pageFormat: PdfPageFormat.letter.landscape,
          margin: const pw.EdgeInsets.all(28),
          header: (_) => pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Text(
                'Judge Lineup',
                style: pw.TextStyle(
                  fontSize: 18,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
              pw.SizedBox(height: 3),
              pw.Text(widget.showName, style: const pw.TextStyle(fontSize: 11)),
              pw.SizedBox(height: 3),
              pw.Text(
                'Generated $generatedLabel',
                style: const pw.TextStyle(
                  fontSize: 8,
                  color: PdfColors.grey700,
                ),
              ),
              pw.Divider(color: PdfColors.grey500),
            ],
          ),
          footer: (context) => pw.Align(
            alignment: pw.Alignment.centerRight,
            child: pw.Text(
              'Page ${context.pageNumber} of ${context.pagesCount}',
              style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey700),
            ),
          ),
          build: (_) => [
            for (final tableNumber in tableNumbers) ...[
              pw.Text(
                'Table $tableNumber',
                style: pw.TextStyle(
                  fontSize: 13,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
              pw.SizedBox(height: 5),
              pw.TableHelper.fromTextArray(
                headers: const ['Type', 'Assignment', 'Division', 'Head Count'],
                data: (grouped[tableNumber] ?? const <Map<String, dynamic>>[])
                    .map(
                      (row) => [
                        _isJudgeAssignment(row)
                            ? 'Judge'
                            : row['is_award_plan'] == true
                            ? 'Award plan'
                            : 'Breed',
                        _lineupPdfItem(row),
                        _isJudgeAssignment(row) ? '' : _lineupPdfScope(row),
                        (_isJudgeAssignment(row) ||
                                row['is_award_plan'] == true)
                            ? ''
                            : _lineupPdfHeadCount(row).toString(),
                      ],
                    )
                    .toList(),
                headerStyle: pw.TextStyle(
                  fontSize: 8,
                  fontWeight: pw.FontWeight.bold,
                ),
                cellStyle: const pw.TextStyle(fontSize: 8),
                headerDecoration: const pw.BoxDecoration(
                  color: PdfColors.grey300,
                ),
                oddRowDecoration: const pw.BoxDecoration(
                  color: PdfColors.grey100,
                ),
                border: pw.TableBorder.all(color: PdfColors.grey400, width: .4),
                cellPadding: const pw.EdgeInsets.all(4),
                columnWidths: const {
                  0: pw.FixedColumnWidth(56),
                  1: pw.FlexColumnWidth(4),
                  2: pw.FixedColumnWidth(70),
                  3: pw.FixedColumnWidth(62),
                },
              ),
              pw.SizedBox(height: 14),
            ],
          ],
        ),
      );

      await Printing.sharePdf(
        bytes: Uint8List.fromList(await document.save()),
        filename: '${_safePdfFilename(widget.showName)}_judge_lineup.pdf',
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Judge lineup PDF failed: $error')),
      );
    } finally {
      if (mounted) setState(() => _isExportingPdf = false);
    }
  }

  Future<bool> _confirmPublishWithIssues(_LineupData data) async {
    final conflictCount = _lineupConflictCount(data.assignments);
    if (conflictCount <= 0) return true;

    final result = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Publish judge order?'),
        content: Text(
          'This line-up still has $conflictCount item${conflictCount == 1 ? '' : 's'} needing attention. Exhibitors will be able to see the published judge order.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Publish Anyway'),
          ),
        ],
      ),
    );

    return result == true;
  }

  int _lineupConflictCount(List<Map<String, dynamic>> assignments) {
    var count = 0;
    for (final row in assignments) {
      final isJudgeChange =
          row['is_judge_change'] == true ||
          (row['breed_id'] ?? '').toString() == '__judge_change__';
      if (isJudgeChange) continue;

      final hasDuplicate = row['duplicate_judge_breed'] == true;
      final hasOverride = (row['override_reason'] ?? row['notes'] ?? '')
          .toString()
          .trim()
          .isNotEmpty;

      if ((hasDuplicate && !hasOverride) ||
          (row['entry_conflicts'] as List?)?.isNotEmpty == true ||
          row['timing_overlap'] == true) {
        count += 1;
      }
    }
    return count;
  }

  Future<void> _setJudgeOrderPublished(_LineupData data, bool value) async {
    if (widget.readOnly) return;
    if (_isSavingPublishedState) return;

    if (value) {
      try {
        _entryConflicts = await _fetchEntryConflicts();
        _groupByTable(data.assignments);
      } catch (_) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Unable to check judge entry conflicts. Please retry before publishing.',
              ),
            ),
          );
        }
        return;
      }
      if (!mounted) return;
      final confirmed = await _confirmPublishWithIssues(data);
      if (!confirmed) return;
    }

    setState(() => _isSavingPublishedState = true);

    try {
      if (_usesWorkspace) {
        await _mutateWorkspace('publish', {'published': value});
      } else {
        await supabase
            .from('shows')
            .update({
              'superintendent_judge_order_published': value,
              'superintendent_judge_order_published_at': value
                  ? DateTime.now().toUtc().toIso8601String()
                  : null,
              'superintendent_judge_order_published_by': value
                  ? supabase.auth.currentUser?.id
                  : null,
            })
            .eq('id', widget.showId);
      }

      if (!mounted) return;

      setState(() {
        _isSavingPublishedState = false;
        _future = _loadData();
      });
      await _future;

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            value
                ? 'Judge order published for exhibitors.'
                : 'Judge order hidden from exhibitors.',
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      setState(() => _isSavingPublishedState = false);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Publish update failed: $error')));
    }
  }

  Future<void> _manageSpecialties() async {
    final data = await _future;
    if (!mounted) return;
    final rows = data.assignments
        .where(
          (r) => r['is_external_specialty'] == true && r['award_code'] == null,
        )
        .toList();
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Outside specialties'),
        content: SizedBox(
          width: 440,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Keep outside clubs in your table order. Counts are entered manually and stay separate from host-show totals.',
                ),
                for (final row in rows)
                  ListTile(
                    title: Text('${row['name']} • ${row['breed']}'),
                    subtitle: Text(
                      '${row['scope'] == 'youth'
                          ? 'Youth'
                          : row['scope'] == 'open'
                          ? 'Open'
                          : 'Open/Youth not set'} • ${row['entry_count']} entries • Table ${row['table_number']} • ${specialtyStatus(row['status'].toString())}',
                    ),
                    trailing: const Icon(Icons.edit),
                    onTap: () async {
                      final saved = await editSpecialtyLineup(
                        context,
                        row: row,
                        save: (payload) =>
                            _mutateWorkspace('specialty_save', payload),
                      );
                      if (saved == true && dialogContext.mounted) {
                        Navigator.pop(dialogContext);
                      }
                    },
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Close'),
          ),
          FilledButton(
            onPressed: () async {
              final saved = await editSpecialtyLineup(
                context,
                save: (payload) => _mutateWorkspace('specialty_save', payload),
              );
              if (saved == true && dialogContext.mounted) {
                Navigator.pop(dialogContext);
              }
            },
            child: const Text('Add specialty'),
          ),
        ],
      ),
    );
    if (mounted) await _refresh();
  }

  List<Map<String, dynamic>> _entryConflicts = [];
  String? _conflictCheckError;

  Future<List<Map<String, dynamic>>> _fetchEntryConflicts() async {
    final results = await Future.wait(
      _workspaceShows.keys.map((id) async {
        final result = await supabase.rpc(
          'get_show_lineup_entry_conflicts',
          params: {'p_show_id': id},
        );
        if (result is! List) {
          throw StateError('Invalid conflict check response');
        }
        return List<Map<String, dynamic>>.from(result);
      }),
    );
    return results.expand((rows) => rows).toList();
  }

  List<String> _conflictsFor(Map<String, dynamic> row, String? judgeId) {
    if (judgeId == null) return [];
    final breed = (row['breed_id'] ?? row['breed'] ?? '')
        .toString()
        .trim()
        .toLowerCase();
    return _entryConflicts
        .where(
          (c) =>
              c['judge_id'] == judgeId &&
              c['section_id'] == row['section_id'] &&
              (row['is_award_plan'] == true ||
                  (c['breed'] ?? '').toString().trim().toLowerCase() == breed),
        )
        .map((c) => '${c['exhibitor_name']} • ${c['relationship']}')
        .toSet()
        .toList();
  }

  Future<_LineupData> _loadData() async {
    final data = await _loadLineupData();
    try {
      _entryConflicts = await _fetchEntryConflicts();
      _conflictCheckError = null;
    } catch (_) {
      _entryConflicts = [];
      _conflictCheckError =
          'Judge entry conflicts could not be checked. Auto Fill is blocked until the check succeeds.';
    }
    refreshLineupCounts(data.assignments, data.breedCounts);
    final grouped = _groupByTable(data.assignments);
    final timing = LineupTiming();
    for (final table in grouped.entries) {
      for (final row in table.value) {
        if (row['is_judge_change'] == true ||
            row['breed_id'] == '__judge_change__') {
          timing.startAt(table.key, plannedStartMinutes(row));
          continue;
        }
        final judge = data.judges
            .where((j) => j['judge_id'] == row['effective_judge_id'])
            .firstOrNull;
        timing.add(
          table.key,
          timingBreedKey(row),
          row['is_award_plan'] == true
              ? 0
              : ((row['entry_count_actual'] ?? row['entry_count_estimated'])
                            as num?)
                        ?.toInt() ??
                    0,
          judgingRate(judge),
          row: row,
        );
      }
    }
    return data;
  }

  Future<_LineupData> _loadLineupData() async {
    if (!_usesWorkspace && !widget.readOnly) {
      _singleWorkspaceId =
          await supabase.rpc(
                'ensure_show_lineup_workspace',
                params: {'p_show_id': widget.showId},
              )
              as String;
      if (mounted) setState(() {});
    }
    if (!_usesWorkspace) return _loadShowData(widget.showId);
    await supabase
        .from('superintendent_workspaces')
        .select('id')
        .eq('id', _workspaceId!)
        .single();
    final versions = List<Map<String, dynamic>>.from(
      await supabase.rpc(
            'workspace_lineup_versions',
            params: {'p_workspace_id': _workspaceId},
          )
          as List,
    );
    final ids = _workspaceShows.keys.toList();
    final data = await Future.wait(ids.map(_loadShowData));
    final specialties = await supabase
        .from('workspace_specialties')
        .select()
        .eq('workspace_id', _workspaceId!);
    final sections = await supabase
        .from('show_sections')
        .select(
          'id,show_id,kind,letter,is_enabled,shows!show_sections_show_id_fkey(name,final_award_mode,use_cavy_final_awards,is_locked,finalized_at)',
        )
        .inFilter('show_id', ids);
    final speciesBySection = <Object?, Set<String>>{};
    for (final show in data) {
      for (final row in show.breedCounts) {
        (speciesBySection[row['section_id']] ??= {}).add(
          (row['species'] ?? '').toString().trim().toLowerCase(),
        );
      }
    }
    final cavySections = {
      for (final section in sections)
        if ((section['shows'] as Map?)?['use_cavy_final_awards'] == true &&
            (section['shows'] as Map?)?['is_locked'] != true &&
            (section['shows'] as Map?)?['finalized_at'] == null &&
            speciesBySection[section['id']]?.contains('cavy') == true)
          section['id'],
    };
    // Allocate consecutive letters in workspace order, retaining source IDs.
    final displayLetters = <String, String>{};
    var nextLetter = 0;
    for (var i = 0; i < ids.length; i++) {
      final letters = <String>{
        for (final section in sections)
          if (section['show_id'] == ids[i]) section['letter'].toString(),
        for (final row in data[i].breedCounts)
          if (row['show_letter'] != null) row['show_letter'].toString(),
      }.toList()..sort();
      for (final letter in letters) {
        displayLetters['${ids[i]}/$letter'] = String.fromCharCode(
          65 + nextLetter++,
        );
      }
    }
    Map<String, dynamic> labelRow(Map<String, dynamic> row, String showId) =>
        labelWorkspaceRow(
          row,
          _workspaceShows[showId] ?? '',
          displayLetter: (_workspaceShows.length > 1)
              ? displayLetters['$showId/${row['show_letter'] ?? row['letter']}']
              : null,
        );
    _awardOptions = [
      for (final section in sections)
        if (section['is_enabled'] != false)
          for (final award in {
            if (!cavySections.contains(section['id']) ||
                speciesBySection[section['id']]?.contains('rabbit') == true)
              ...finalAwardPlanningOptions(
                ((section['shows'] as Map?)?['final_award_mode'] ??
                        'four_six_bis')
                    .toString(),
              ),
            if (cavySections.contains(section['id']))
              'CAVY_FINALS': 'Cavy BIS / optional RIS',
          }.entries)
            labelRow({
              'show_id': section['show_id'],
              'section_id': section['id'],
              'show_letter': section['letter'],
              'scope': section['kind'],
              'breed': award.value,
              'award_code': award.key,
              'entry_count': 0,
            }, section['show_id'].toString()),
    ];
    for (final row in specialties) {
      if (row['award_code'] == null) continue;
      final section = sections
          .where((s) => s['id'] == row['award_section_id'])
          .firstOrNull;
      if (section != null) {
        row['show_letter'] = labelRow({
          'show_letter': section['letter'],
        }, section['show_id'].toString())['show_letter'];
      }
    }
    _workspaceVersions = versions;
    final assignments = <Map<String, dynamic>>[];
    final breeds = <Map<String, dynamic>>[];
    for (var i = 0; i < data.length; i++) {
      assignments.addAll(data[i].assignments.map((r) => labelRow(r, ids[i])));
      breeds.addAll(
        data[i].breedCounts.map(
          (r) => labelRow({...r, 'show_id': ids[i]}, ids[i]),
        ),
      );
    }
    return _LineupData(
      assignments: [
        ...collapseWorkspaceMarkers(assignments, versions),
        ...specialties.map(specialtyLineupRow),
      ],
      judges: commonWorkspaceJudges(data.map((d) => d.judges).toList()),
      breedCounts: breeds,
      workloads: data.expand((d) => d.workloads).toList(),
      userPreferences: {
        ...data.first.userPreferences,
        if ((_workspaceShows.length > 1)) ...{
          'open_youth_mode': 'together',
          'show_order': 'youth_first',
        },
      },
      judgeOrderPublished: data.every((d) => d.judgeOrderPublished),
      judgeOrderPublishedAt: null,
      judgeOrderPublishedBy: null,
    );
  }

  Future<_LineupData> _loadShowData(String showId) async {
    // Load the RPCs sequentially to avoid type issues
    final assignments = await supabase.rpc(
      'get_species_show_judging_lineup',
      params: {'p_show_id': showId},
    );

    final judges = await supabase.rpc(
      'get_show_lineup_judges',
      params: {'p_show_id': showId},
    );

    final breedCounts = await supabase.rpc(
      'get_show_lineup_breed_counts',
      params: {'p_show_id': showId},
    );

    final workloads = await supabase.rpc(
      'get_show_judge_daily_workload',
      params: {'p_show_id': showId},
    );

    final showRow = await supabase
        .from('shows')
        .select(
          'superintendent_judge_order_published, superintendent_judge_order_published_at, superintendent_judge_order_published_by',
        )
        .eq('id', showId)
        .maybeSingle();

    final currentUserId = supabase.auth.currentUser?.id;
    final preferenceRows = currentUserId == null
        ? const <Map<String, dynamic>>[]
        : List<Map<String, dynamic>>.from(
            await supabase
                    .from('show_superintendent_user_preferences')
                    .select()
                    .eq('user_id', currentUserId)
                    .limit(1)
                as List,
          );

    final sections = await supabase
        .from('show_sections')
        .select('id, kind, letter, display_name')
        .eq('show_id', showId);

    final assignmentRows = List<Map<String, dynamic>>.from(assignments as List);
    final judgeRows = List<Map<String, dynamic>>.from(judges as List);
    if (judgeRows.isNotEmpty) {
      final rates = await supabase
          .from('judges')
          .select('id,judge_type,average_entries_per_hour')
          .inFilter(
            'id',
            judgeRows.map((j) => j['judge_id'].toString()).toList(),
          );
      for (final judge in judgeRows) {
        final rate = rates
            .where((r) => r['id'] == judge['judge_id'])
            .firstOrNull;
        judge['average_entries_per_hour'] = rate?['average_entries_per_hour'];
        judge['judge_type'] = rate?['judge_type'];
      }
    }
    final breedRows = List<Map<String, dynamic>>.from(breedCounts as List);
    final workloadRows = List<Map<String, dynamic>>.from(workloads as List);

    final sectionRows = List<Map<String, dynamic>>.from(sections as List);
    final sectionById = <String, Map<String, dynamic>>{
      for (final section in sectionRows) section['id'].toString(): section,
    };

    String normalizedSectionKind(dynamic value) {
      final raw = (value ?? '').toString().trim().toLowerCase();
      if (raw == 'open') return 'open';
      if (raw == 'youth') return 'youth';
      if (raw.contains('open')) return 'open';
      if (raw.contains('youth')) return 'youth';
      return raw;
    }

    String? inferSectionIdForAssignment(Map<String, dynamic> row) {
      final current = (row['section_id'] ?? '').toString().trim();
      if (current.isNotEmpty) return current;

      final letter =
          (row['show_letter'] ??
                  row['letter'] ??
                  row['section_letter'] ??
                  row['showLetter'] ??
                  '')
              .toString()
              .trim()
              .toLowerCase();

      final kind = normalizedSectionKind(
        row['scope'] ??
            row['section_kind'] ??
            row['kind'] ??
            row['breed_scope'] ??
            row['section_label'] ??
            row['section_name'],
      );

      final matches = sectionRows.where((section) {
        final sectionLetter = (section['letter'] ?? '')
            .toString()
            .trim()
            .toLowerCase();
        final sectionKind = normalizedSectionKind(section['kind']);

        final letterMatches = letter.isEmpty || sectionLetter == letter;
        final kindMatches = kind.isEmpty || sectionKind == kind;

        return letterMatches && kindMatches;
      }).toList();

      if (matches.length == 1) {
        return (matches.first['id'] ?? '').toString().trim();
      }

      return null;
    }

    final sectionBackfills = <Map<String, String>>[];

    for (final assignment in assignmentRows) {
      final assignmentId = (assignment['id'] ?? '').toString().trim();
      final existingSectionId = (assignment['section_id'] ?? '')
          .toString()
          .trim();
      final inferredSectionId = inferSectionIdForAssignment(assignment);

      if (existingSectionId.isEmpty &&
          inferredSectionId != null &&
          inferredSectionId.isNotEmpty) {
        assignment['section_id'] = inferredSectionId;

        if (assignmentId.isNotEmpty &&
            (assignment['breed_id'] ?? '').toString() != '__judge_change__') {
          sectionBackfills.add({
            'id': assignmentId,
            'section_id': inferredSectionId,
          });
        }
      }
    }

    for (final backfill
        in widget.readOnly || _usesWorkspace
            ? <Map<String, String>>[]
            : sectionBackfills) {
      try {
        await supabase
            .from('show_judging_assignments')
            .update({'section_id': backfill['section_id']})
            .eq('id', backfill['id']!);
      } catch (error) {
        debugPrint('Unable to backfill judging assignment section_id: $error');
      }
    }

    void applySectionMetadata(Map<String, dynamic> row) {
      final sectionId = row['section_id']?.toString();
      if (sectionId == null || sectionId.isEmpty) return;

      final section = sectionById[sectionId];
      if (section == null) return;

      row['section_kind'] ??= section['kind'];
      row['kind'] ??= section['kind'];
      row['letter'] ??= section['letter'];
      row['section_letter'] ??= section['letter'];
      row['show_letter'] ??= section['letter'];
      row['section_label'] ??= section['display_name'];
      row['section_name'] ??= section['display_name'];
    }

    for (final row in assignmentRows) {
      applySectionMetadata(row);
    }

    for (final row in breedRows) {
      row['section_id'] ??= inferSectionIdForAssignment(row);
      applySectionMetadata(row);
    }

    for (final assignment in assignmentRows) {
      final breedId = (assignment['breed_id'] ?? '').toString();
      if (breedId == '__judge_change__') {
        assignment['is_judge_change'] = true;
      }

      final judgeId = assignment['judge_id']?.toString();
      final hasJudgeName = (assignment['judge_name'] ?? '')
          .toString()
          .trim()
          .isNotEmpty;

      if (judgeId != null && judgeId.isNotEmpty && !hasJudgeName) {
        final matchingJudge = judgeRows
            .cast<Map<String, dynamic>?>()
            .firstWhere(
              (judge) => judge?['judge_id']?.toString() == judgeId,
              orElse: () => null,
            );

        if (matchingJudge != null) {
          assignment['judge_name'] = matchingJudge['judge_name'];
        }
      }
    }

    for (final assignment in assignmentRows) {
      if (assignment['is_judge_change'] == true) continue;
      if (assignment.containsKey('species')) {
        assignment['species'] ??= '';
        continue;
      }

      final matchingBreed = breedRows.cast<Map<String, dynamic>?>().firstWhere((
        breed,
      ) {
        if (breed == null) return false;

        final sameSection =
            (breed['section_id'] ?? '').toString() ==
            (assignment['section_id'] ?? '').toString();
        final sameBreed =
            (breed['breed'] ?? '').toString().toLowerCase() ==
            (assignment['breed_id'] ?? '').toString().toLowerCase();
        final assignmentVariety = (assignment['variety_key'] ?? '')
            .toString()
            .toLowerCase();
        final breedVariety = (breed['variety'] ?? '').toString().toLowerCase();
        final sameVariety =
            assignmentVariety.isEmpty || breedVariety == assignmentVariety;

        return sameSection && sameBreed && sameVariety;
      }, orElse: () => null);

      if (matchingBreed != null) {
        void fillIfBlank(String key, dynamic value) {
          final current = assignment[key]?.toString().trim() ?? '';
          if (current.isEmpty && value != null) {
            assignment[key] = value;
          }
        }

        fillIfBlank('species', matchingBreed['species']);
        fillIfBlank('show_letter', matchingBreed['show_letter']);
        fillIfBlank('letter', matchingBreed['letter']);
        fillIfBlank('section_letter', matchingBreed['section_letter']);
        fillIfBlank('scope', matchingBreed['scope']);
        fillIfBlank('section_kind', matchingBreed['section_kind']);
        fillIfBlank('kind', matchingBreed['kind']);
      }
    }

    return _LineupData(
      assignments: assignmentRows,
      judges: judgeRows,
      breedCounts: breedRows,
      workloads: workloadRows,
      userPreferences: preferenceRows.isEmpty
          ? const <String, dynamic>{}
          : preferenceRows.first,
      judgeOrderPublished:
          (showRow?['superintendent_judge_order_published'] == true),
      judgeOrderPublishedAt: showRow?['superintendent_judge_order_published_at']
          ?.toString(),
      judgeOrderPublishedBy: showRow?['superintendent_judge_order_published_by']
          ?.toString(),
    );
  }

  Map<String, List<Map<String, dynamic>>> _groupByTable(
    List<Map<String, dynamic>> assignments,
  ) {
    final grouped = <String, List<Map<String, dynamic>>>{};

    for (final row in assignments) {
      final table = (row['table_number'] ?? 'Unassigned').toString();
      grouped.putIfAbsent(table, () => <Map<String, dynamic>>[]).add(row);
    }

    for (final rows in grouped.values) {
      rows.sort((a, b) {
        final aOrder = (a['sort_order'] as num?)?.toInt() ?? 0;
        final bOrder = (b['sort_order'] as num?)?.toInt() ?? 0;
        return aOrder.compareTo(bOrder);
      });

      int? currentJudgeRowIndex;
      String? currentJudgeName;
      String? currentJudgeId;

      for (var i = 0; i < rows.length; i++) {
        final row = rows[i];
        final isJudgeChange =
            row['is_judge_change'] == true ||
            (row['breed_id'] ?? '').toString() == '__judge_change__';

        if (isJudgeChange) {
          currentJudgeRowIndex = i;
          currentJudgeName = (row['judge_name'] ?? 'Judge not set').toString();
          currentJudgeId = row['judge_id']?.toString();
          row['effective_judge_name'] = currentJudgeName;
          row['effective_judge_id'] = currentJudgeId;
          row['block_head_count'] = 0;
          continue;
        }

        row['effective_judge_name'] =
            currentJudgeName ??
            (row['judge_name'] ?? 'Judge not set').toString();
        row['effective_judge_id'] =
            currentJudgeId ?? row['judge_id']?.toString();

        row['entry_conflicts'] = _conflictsFor(
          row,
          row['effective_judge_id']?.toString(),
        );

        if (currentJudgeRowIndex != null) {
          final actual = (row['entry_count_actual'] as num?)?.toInt();
          final estimated = (row['entry_count_estimated'] as num?)?.toInt();
          final count = actual ?? estimated ?? 0;
          rows[currentJudgeRowIndex]['block_head_count'] =
              ((rows[currentJudgeRowIndex]['block_head_count'] as num?)
                      ?.toInt() ??
                  0) +
              count;
        }
      }
    }

    // Replace each judge row's local block count with the judge's running total
    // across the entire line-up. This lets the total follow the judge if they
    // are added to another table.
    final runningHeadByJudgeId = <String, int>{};

    for (final rows in grouped.values) {
      for (final row in rows) {
        final isJudgeChange =
            row['is_judge_change'] == true ||
            (row['breed_id'] ?? '').toString() == '__judge_change__';
        if (isJudgeChange || row['is_award_plan'] == true) continue;

        final judgeId = (row['effective_judge_id'] ?? row['judge_id'] ?? '')
            .toString();
        if (judgeId.isEmpty) continue;

        final actual = (row['entry_count_actual'] as num?)?.toInt();
        final estimated = (row['entry_count_estimated'] as num?)?.toInt();
        final count = actual ?? estimated ?? 0;

        runningHeadByJudgeId[judgeId] =
            (runningHeadByJudgeId[judgeId] ?? 0) + count;
      }
    }

    final activeJudgeRowByJudgeId = <String, Map<String, dynamic>>{};

    for (final rows in grouped.values) {
      for (final row in rows) {
        final isJudgeChange =
            row['is_judge_change'] == true ||
            (row['breed_id'] ?? '').toString() == '__judge_change__';
        if (!isJudgeChange) continue;

        final judgeId = (row['effective_judge_id'] ?? row['judge_id'] ?? '')
            .toString();
        if (judgeId.isEmpty) continue;

        row['block_head_count'] = 0;
        row['is_active_judge_marker'] = false;

        final existing = activeJudgeRowByJudgeId[judgeId];
        if (existing == null) {
          activeJudgeRowByJudgeId[judgeId] = row;
          continue;
        }

        final existingCreated =
            DateTime.tryParse((existing['created_at'] ?? '').toString()) ??
            DateTime.fromMillisecondsSinceEpoch(0);
        final rowCreated =
            DateTime.tryParse((row['created_at'] ?? '').toString()) ??
            DateTime.fromMillisecondsSinceEpoch(0);

        if (rowCreated.isAfter(existingCreated)) {
          activeJudgeRowByJudgeId[judgeId] = row;
        }
      }
    }

    for (final entry in activeJudgeRowByJudgeId.entries) {
      entry.value['block_head_count'] = runningHeadByJudgeId[entry.key] ?? 0;
      entry.value['is_active_judge_marker'] = true;
    }

    // --- BEGIN: Duplicate judge/breed/scope detection across show letters ---
    final judgeBreedLetters = <String, Set<String>>{};

    for (final rows in grouped.values) {
      for (final row in rows) {
        final isJudgeChange =
            row['is_judge_change'] == true ||
            (row['breed_id'] ?? '').toString() == '__judge_change__';
        if (isJudgeChange || row['is_award_plan'] == true) continue;

        final judgeId = (row['effective_judge_id'] ?? row['judge_id'] ?? '')
            .toString();
        final breed = (row['breed_id'] ?? '').toString().trim().toLowerCase();
        final scope = (row['scope'] ?? row['section_kind'] ?? row['kind'] ?? '')
            .toString()
            .trim()
            .toLowerCase();
        final letter =
            (row['show_letter'] ?? row['letter'] ?? row['section_letter'] ?? '')
                .toString()
                .trim()
                .toLowerCase();
        if (judgeId.isEmpty ||
            breed.isEmpty ||
            scope.isEmpty ||
            letter.isEmpty) {
          continue;
        }

        final key = '$judgeId|${_lineupBreedIdentity(row)}|$scope';
        judgeBreedLetters.putIfAbsent(key, () => <String>{}).add(letter);
      }
    }

    for (final rows in grouped.values) {
      for (final row in rows) {
        final isJudgeChange =
            row['is_judge_change'] == true ||
            (row['breed_id'] ?? '').toString() == '__judge_change__';
        if (isJudgeChange || row['is_award_plan'] == true) continue;

        final judgeId = (row['effective_judge_id'] ?? row['judge_id'] ?? '')
            .toString();
        final breed = (row['breed_id'] ?? '').toString().trim().toLowerCase();
        final scope = (row['scope'] ?? row['section_kind'] ?? row['kind'] ?? '')
            .toString()
            .trim()
            .toLowerCase();
        final letter =
            (row['show_letter'] ?? row['letter'] ?? row['section_letter'] ?? '')
                .toString()
                .trim()
                .toLowerCase();
        if (judgeId.isEmpty ||
            breed.isEmpty ||
            scope.isEmpty ||
            letter.isEmpty) {
          continue;
        }

        final key = '$judgeId|${_lineupBreedIdentity(row)}|$scope';
        row['duplicate_judge_breed'] =
            (judgeBreedLetters[key]?.length ?? 0) > 1;
      }
    }
    // --- END: Duplicate judge/breed/scope detection across show letters ---

    return grouped;
  }

  int _nextSortOrderForTable(
    String tableNumber,
    Map<String, List<Map<String, dynamic>>> grouped,
  ) {
    final rows = grouped[tableNumber] ?? const <Map<String, dynamic>>[];
    if (rows.isEmpty) return 0;

    final maxSort = rows
        .map((row) => (row['sort_order'] as num?)?.toInt() ?? 0)
        .fold<int>(0, (max, value) => value > max ? value : max);

    return maxSort + 1;
  }

  Future<void> _openAddJudgeSheet(
    _LineupData data, {
    required String tableNumber,
    required int sortOrder,
  }) async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => Dialog(
        insetPadding: const EdgeInsets.all(24),
        child: Material(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: _AddJudgeChangeSheet(
              showId: widget.showId,
              saveAssignment: _usesWorkspace ? _writeAssignment : null,
              judges: data.judges,
              tableNumber: tableNumber,
              sortOrder: sortOrder,
            ),
          ),
        ),
      ),
    );

    if (saved == true) {
      if (!_usesWorkspace) await _syncLineupToEntries();
      await _refresh();
    }
  }

  List<String> _tableNumbersForData(
    _LineupData data,
    Map<String, List<Map<String, dynamic>>> grouped,
  ) {
    final defaultCount = data.judges.isEmpty ? 1 : data.judges.length;
    final tableNumbers = <String>[
      for (var i = 1; i <= defaultCount + _extraTableCount; i++) '$i',
    ];

    for (final existing in grouped.keys) {
      if (!tableNumbers.contains(existing)) {
        tableNumbers.add(existing);
      }
    }

    tableNumbers.sort((a, b) {
      final aNum = int.tryParse(a);
      final bNum = int.tryParse(b);
      if (aNum != null && bNum != null) return aNum.compareTo(bNum);
      if (aNum != null) return -1;
      if (bNum != null) return 1;
      return a.compareTo(b);
    });

    return tableNumbers;
  }

  void _addTable() {
    if (widget.readOnly) return;
    setState(() {
      _extraTableCount += 1;
    });
  }

  Future<void> _openAddSheet(
    _LineupData data, {
    required String tableNumber,
    required int sortOrder,
  }) async {
    if (widget.readOnly) return;
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => Dialog(
        insetPadding: const EdgeInsets.all(24),
        child: Material(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: _AddAssignmentSheet(
              showId: widget.showId,
              saveAssignment: _usesWorkspace ? _writeAssignment : null,
              judges: data.judges,
              breedCounts: [
                ...data.breedCounts,
                ..._awardOptions.where(
                  (option) => !data.assignments.any(
                    (row) =>
                        row['award_section_id'] == option['section_id'] &&
                        row['award_code'] == option['award_code'],
                  ),
                ),
              ],
              assignedRows: data.assignments,
              userPreferences: data.userPreferences,
              tableNumber: tableNumber,
              sortOrder: sortOrder,
              initialSortMode: _addBreedSortMode,
              initialShowLetter: _addBreedShowLetter,
              onSortModeChanged: (value) {
                _addBreedSortMode = value;
              },
              onShowLetterChanged: (value) {
                _addBreedShowLetter = value;
              },
            ),
          ),
        ),
      ),
    );

    if (saved == true) {
      if (!_usesWorkspace) await _syncLineupToEntries();
      await _refresh();
    }
  }

  Future<void> _deleteAssignment(String assignmentId) async {
    if (widget.readOnly) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Remove from line-up?'),
        content: const Text(
          'This will remove this breed from the judging line-up.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    if (_usesWorkspace) {
      if (!await _tryWorkspaceChange('delete', {'id': assignmentId})) return;
    } else {
      await supabase
          .from('show_judging_assignments')
          .delete()
          .eq('id', assignmentId);
    }

    if (!_usesWorkspace) await _syncLineupToEntries();
    await _refresh();
  }

  Future<void> _reorderAssignments(
    List<Map<String, dynamic>> assignments,
    int oldIndex,
    int newIndex,
  ) async {
    if (widget.readOnly) return;
    if (newIndex > oldIndex) newIndex -= 1;

    final reordered = List<Map<String, dynamic>>.from(assignments);
    final moved = reordered.removeAt(oldIndex);
    reordered.insert(newIndex, moved);

    if (_usesWorkspace) {
      if (!await _tryWorkspaceChange('reorder', {
        'rows': [
          for (var i = 0; i < reordered.length; i++)
            {'id': reordered[i]['id'], 'sort_order': i},
        ],
      })) {
        return;
      }
    } else {
      for (var i = 0; i < reordered.length; i++) {
        final id = reordered[i]['id']?.toString();
        if (id == null || id.isEmpty) continue;

        await supabase
            .from('show_judging_assignments')
            .update({'sort_order': i})
            .eq('id', id);
      }
    }

    if (!_usesWorkspace) await _syncLineupToEntries();
    await _refresh();
  }

  Future<void> _moveAssignmentToTable(
    String assignmentId,
    String tableNumber,
    int sortOrder,
  ) async {
    if (widget.readOnly) return;
    if (assignmentId.isEmpty) return;

    if (_usesWorkspace) {
      if (!await _tryWorkspaceChange('move', {
        'id': assignmentId,
        'table_number': tableNumber,
        'sort_order': sortOrder,
      })) {
        return;
      }
    } else {
      await supabase
          .from('show_judging_assignments')
          .update({'table_number': tableNumber, 'sort_order': sortOrder})
          .eq('id', assignmentId);
    }

    if (!_usesWorkspace) await _syncLineupToEntries();
    await _refresh();
  }

  // --- BEGIN: Auto Fill Helpers ---
  String _scopeLabelForAutoRow(Map<String, dynamic> row) {
    final raw =
        (row['scope'] ??
                row['section_scope'] ??
                row['section_kind'] ??
                row['kind'] ??
                row['breed_scope'] ??
                '')
            .toString()
            .trim()
            .toLowerCase();

    if (raw == 'open') return 'Open';
    if (raw == 'youth') return 'Youth';

    final label = (row['section_label'] ?? row['section_name'] ?? '')
        .toString()
        .trim()
        .toLowerCase();
    if (label.contains('youth')) return 'Youth';
    if (label.contains('open')) return 'Open';

    return '';
  }

  String _showLetterForAutoRow(Map<String, dynamic> row) {
    return (row['show_letter'] ??
            row['letter'] ??
            row['section_letter'] ??
            row['showLetter'] ??
            '')
        .toString()
        .trim();
  }

  List<Map<String, dynamic>> _autoBreedOptions(_LineupData data) {
    final grouped = <String, Map<String, dynamic>>{};

    for (final row in data.breedCounts) {
      final showLetter = _showLetterForAutoRow(row);
      final scope = _scopeLabelForAutoRow(row);
      final breed = (row['breed'] ?? '').toString().trim();
      final variety = (row['variety'] ?? '').toString().trim();
      if (showLetter.isEmpty || scope.isEmpty || breed.isEmpty) continue;

      final identity = _lineupBreedIdentity(row);
      final key = '$showLetter|$scope|$identity'.toLowerCase();
      final count = (row['entry_count'] as num?)?.toInt() ?? 0;

      grouped.putIfAbsent(
        key,
        () => <String, dynamic>{
          'show_id': row['show_id'],
          'section_id': row['section_id'],
          'show_letter': showLetter,
          'scope': scope,
          'breed': breed,
          'variety': _isCommercialBreed(breed) ? variety : null,
          'species': row['species'],
          'required_species': <String>{},
          'entry_count': 0,
        },
      );

      (grouped[key]!['required_species'] as Set<String>).add(
        (row['species'] ?? '').toString().trim().toLowerCase(),
      );
      grouped[key]!['entry_count'] =
          ((grouped[key]!['entry_count'] as num?)?.toInt() ?? 0) + count;
    }

    final rows = grouped.values.toList();
    final openYouthMode =
        (data.userPreferences['open_youth_mode'] ?? 'together').toString();
    final showOrder = (data.userPreferences['show_order'] ?? 'open_first')
        .toString();
    final pairOpenYouth = openYouthMode == 'together';

    int scopeRank(String scope) {
      final normalized = scope.toLowerCase();
      if (showOrder == 'youth_first') {
        if (normalized == 'youth') return 0;
        if (normalized == 'open') return 1;
      } else {
        if (normalized == 'open') return 0;
        if (normalized == 'youth') return 1;
      }
      return 2;
    }

    final breedTotalsByLetter = <String, int>{};
    for (final row in rows) {
      final letter = (row['show_letter'] ?? '').toString();
      final key = '$letter|${_lineupBreedIdentity(row)}'.toLowerCase();
      breedTotalsByLetter[key] =
          (breedTotalsByLetter[key] ?? 0) +
          ((row['entry_count'] as num?)?.toInt() ?? 0);
    }

    rows.sort((a, b) {
      final aLetter = (a['show_letter'] ?? '').toString();
      final bLetter = (b['show_letter'] ?? '').toString();
      final letterCompare = aLetter.compareTo(bLetter);
      if (letterCompare != 0) return letterCompare;

      final aBreed = _lineupBreedLabel(
        (a['breed'] ?? '').toString(),
        a['variety']?.toString(),
        a['species'],
      );
      final bBreed = _lineupBreedLabel(
        (b['breed'] ?? '').toString(),
        b['variety']?.toString(),
        b['species'],
      );
      final aScope = (a['scope'] ?? '').toString();
      final bScope = (b['scope'] ?? '').toString();
      final aCount = (a['entry_count'] as num?)?.toInt() ?? 0;
      final bCount = (b['entry_count'] as num?)?.toInt() ?? 0;

      if (pairOpenYouth) {
        // Keep Open and Youth for the same Show Letter + Breed adjacent.
        // Larger combined breeds still come first within the show letter.
        final aTotal =
            breedTotalsByLetter['$aLetter|${_lineupBreedIdentity(a)}'
                .toLowerCase()] ??
            aCount;
        final bTotal =
            breedTotalsByLetter['$bLetter|${_lineupBreedIdentity(b)}'
                .toLowerCase()] ??
            bCount;
        final totalCompare = bTotal.compareTo(aTotal);
        if (totalCompare != 0) return totalCompare;

        final breedCompare = aBreed.compareTo(bBreed);
        if (breedCompare != 0) return breedCompare;

        return scopeRank(aScope).compareTo(scopeRank(bScope));
      }

      // Separate Open/Youth mode: finish the selected scope order first within
      // each show letter, then use size and breed name.
      final scopeCompare = scopeRank(aScope).compareTo(scopeRank(bScope));
      if (scopeCompare != 0) return scopeCompare;

      final countCompare = bCount.compareTo(aCount);
      if (countCompare != 0) return countCompare;

      return aBreed.compareTo(bBreed);
    });

    return rows;
  }

  Future<void> _autoFillLineup(_LineupData data) async {
    if (widget.readOnly) return;
    setState(() => _isAutoFilling = true);
    if (data.judges.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _usesWorkspace
                ? 'Enable judges in both shows first. Only judges enabled in both are available for shared tables.'
                : 'Add judges to the show first.',
          ),
        ),
      );
      setState(() => _isAutoFilling = false);
      return;
    }

    final existingBreedRows = data.assignments.where((row) {
      final isJudgeChange =
          row['is_judge_change'] == true ||
          (row['breed_id'] ?? '').toString() == '__judge_change__';
      return !isJudgeChange;
    }).toList();

    if (existingBreedRows.isNotEmpty) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Replace current line-up?'),
          content: Text(
            _workspaceShows.length > 1
                ? 'Auto Fill will replace the line-up for the linked shows, using their sections and shared judges. Outside specialties and award plans are preserved.'
                : 'Auto Fill will rebuild the breed line-up from the current counts and selected judges. Outside specialties and award plans are preserved.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Auto Fill'),
            ),
          ],
        ),
      );

      if (confirmed != true) {
        setState(() => _isAutoFilling = false);
        return;
      }
    }

    final breedRows = _autoBreedOptions(data);
    if (breedRows.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No breed counts available to auto fill.'),
        ),
      );
      setState(() => _isAutoFilling = false);
      return;
    }

    try {
      // Verify all candidates before changing or deleting any current assignments.
      _entryConflicts = await _fetchEntryConflicts();
      _conflictCheckError = null;
      final skipped = <String>[];
      bool speciesEligible(
        Map<String, dynamic> judge,
        Map<String, dynamic> row,
      ) => lineupJudgeSupportsSpecies(
        judge,
        row['required_species'] as Set<String>,
      );
      bool canAssign(Map<String, dynamic> judge, Map<String, dynamic> row) =>
          speciesEligible(judge, row) &&
          _conflictsFor(row, judge['judge_id']?.toString()).isEmpty;

      // Preserved specialties/finals keep their judge and table. Their workload
      // must be reserved before distributing the regular breed assignments.
      _groupByTable(data.assignments);
      final reservedLoads = <String, int>{};
      final tableByJudge = <String, String>{};
      final judgeByTable = <String, String>{};
      final nextOrderByTable = <String, int>{};
      final availableJudgeIds = data.judges
          .map((j) => j['judge_id']?.toString())
          .toSet();
      for (final row in data.assignments) {
        if (row['is_external_specialty'] != true &&
            row['is_award_plan'] != true) {
          continue;
        }
        final judgeId = row['effective_judge_id']?.toString();
        final table = row['table_number']?.toString();
        if (judgeId == null ||
            table == null ||
            !availableJudgeIds.contains(judgeId)) {
          throw StateError(
            'Assign an enabled table judge to each specialty or finals plan before Auto Fill.',
          );
        }
        if ((tableByJudge.containsKey(judgeId) &&
                tableByJudge[judgeId] != table) ||
            (judgeByTable.containsKey(table) &&
                judgeByTable[table] != judgeId)) {
          throw StateError(
            'Auto Fill cannot preserve multiple specialty judge blocks at one table or across tables. Review those assignments first.',
          );
        }
        tableByJudge[judgeId] = table;
        judgeByTable[table] = judgeId;
        final count = row['is_award_plan'] == true
            ? 0
            : ((row['entry_count_actual'] ??
                              row['entry_count_estimated'] ??
                              row['entry_count'])
                          as num?)
                      ?.toInt() ??
                  0;
        reservedLoads[judgeId] = (reservedLoads[judgeId] ?? 0) + count;
        final next = ((row['sort_order'] as num?)?.toInt() ?? 0) + 1;
        if (next > (nextOrderByTable[table] ?? 1)) {
          nextOrderByTable[table] = next;
        }
      }
      for (final judge in data.judges) {
        final id = judge['judge_id']?.toString();
        if (id == null || tableByJudge.containsKey(id)) continue;
        var number = 1;
        while (judgeByTable.containsKey('$number')) {
          number++;
        }
        tableByJudge[id] = '$number';
        judgeByTable['$number'] = id;
      }
      if (_usesWorkspace) {
        _autoFillRows = [];
      } else {
        await supabase
            .from('show_judging_assignments')
            .delete()
            .eq('show_id', widget.showId);
      }

      // --- BEGIN: Load judge preferences ---
      // Prefer show-level aggregate superintendent preference weights when the
      // RPC exists. This lets Auto Fill weigh preferences from every assigned
      // superintendent without exposing another user's private rating details
      // in the UI. Fall back to the current user's own preferences if the RPC
      // has not been installed yet.
      final currentUserId = supabase.auth.currentUser?.id;
      List<Map<String, dynamic>> judgePreferenceRows;

      try {
        final aggregatedRows = await supabase.rpc(
          'get_show_superintendent_judge_preference_weights',
          params: {'p_show_id': widget.showId},
        );

        judgePreferenceRows = List<Map<String, dynamic>>.from(
          aggregatedRows as List,
        );
      } catch (_) {
        judgePreferenceRows = currentUserId == null
            ? const <Map<String, dynamic>>[]
            : List<Map<String, dynamic>>.from(
                await supabase
                        .from('show_superintendent_judge_preferences')
                        .select(
                          'judge_id, speed_rating, overall_quality_rating, accuracy_rating, best_class_system, daily_head_limit, allows_overage, overage_rate_per_, average_entries_per_hour',
                        )
                        .eq('user_id', currentUserId)
                    as List,
              );
      }

      final judgePreferencesByJudgeId = <String, Map<String, dynamic>>{
        for (final row in judgePreferenceRows) row['judge_id'].toString(): row,
      };

      double judgePreferenceScore(
        String judgeId,
        Map<String, dynamic> breed,
        int currentLoad,
        int breedCount,
      ) {
        final preference = judgePreferencesByJudgeId[judgeId];
        if (preference == null) {
          return currentLoad + breedCount.toDouble();
        }

        final speed =
            (preference['speed_rating'] ??
                    preference['avg_speed_rating'] ??
                    preference['weighted_speed_rating'] as num?)
                ?.toDouble() ??
            5;
        final quality =
            (preference['overall_quality_rating'] ??
                    preference['avg_overall_quality_rating'] ??
                    preference['weighted_overall_quality_rating'] as num?)
                ?.toDouble() ??
            5;
        final accuracy =
            (preference['accuracy_rating'] ??
                    preference['avg_accuracy_rating'] ??
                    preference['weighted_accuracy_rating'] as num?)
                ?.toDouble() ??
            5;
        final dailyLimit =
            (preference['daily_head_limit'] ??
                    preference['avg_daily_head_limit'] ??
                    preference['weighted_daily_head_limit'] as num?)
                ?.toInt() ??
            250;
        final allowsOverage = preference['allows_overage'] != false;
        final overageRate =
            (preference['overage_rate_per_'] ??
                    preference['avg_overage_rate_per_'] ??
                    preference['weighted_overage_rate_per_'] as num?)
                ?.toDouble() ??
            0;
        final bestClassSystem =
            (preference['best_class_system'] ??
                    preference['preferred_class_system'] ??
                    'unknown')
                .toString();
        final averageEntriesPerHour =
            (preference['average_entries_per_hour'] ??
                    preference['avg_average_entries_per_hour'] ??
                    preference['weighted_average_entries_per_hour'] as num?)
                ?.toDouble() ??
            0;

        final projectedLoad = currentLoad + breedCount;
        final ratingAverage = (speed + quality + accuracy) / 3.0;

        // When average_entries_per_hour is saved, score by projected judging
        // time instead of raw head count. Faster judges can take more head
        // without being unfairly penalized, while slower judges are protected
        // from being overloaded.
        final hasSpeedRate = averageEntriesPerHour > 0;
        final projectedHours = hasSpeedRate
            ? projectedLoad / averageEntriesPerHour
            : projectedLoad.toDouble();
        // Higher ratings reduce the score, making that judge more attractive.
        // The speed rate has the strongest effect through projectedHours.
        var score = projectedHours - (ratingAverage * 0.18);

        // Respect private capacity preferences. If overage is not allowed,
        // strongly avoid going past the judge's daily head limit.
        if (projectedLoad > dailyLimit) {
          final overage = projectedLoad - dailyLimit;
          final overagePenalty = hasSpeedRate
              ? overage / averageEntriesPerHour
              : overage.toDouble();
          score += allowsOverage
              ? overagePenalty * (1.25 + overageRate)
              : overagePenalty * 1000.0;
        }

        // Small preference nudge if the user marked the judge better for a class system.
        final classSystem =
            (breed['class_system'] ?? breed['classSystem'] ?? '')
                .toString()
                .toLowerCase();
        if (classSystem.isNotEmpty) {
          if (bestClassSystem == 'four_class' && classSystem.contains('four')) {
            score -= 15;
          } else if (bestClassSystem == 'six_class' &&
              classSystem.contains('six')) {
            score -= 15;
          } else if (bestClassSystem == 'both') {
            score -= 8;
          }
        }

        // Slightly prefer judges who already have a compatible judging pace,
        // but do not let pace completely override duplicate and capacity rules.
        if (hasSpeedRate) {
          score -= (averageEntriesPerHour.clamp(0, 120) / 120.0) * 0.35;
        }

        return score;
      }
      // --- END: Load judge preferences ---

      final timing = LineupTiming();
      final plannedStarts = <String, int>{};
      for (final row in data.assignments) {
        if (row['is_judge_change'] != true) continue;
        final id = row['judge_id']?.toString();
        if (id == null) continue;
        final minutes = plannedStartMinutes(row);
        if (minutes > (plannedStarts[id] ?? 0)) plannedStarts[id] = minutes;
      }
      for (final entry in plannedStarts.entries) {
        final table = tableByJudge[entry.key];
        if (table != null) timing.startAt(table, entry.value);
      }
      double rateFor(String id) => judgingRate(
        data.judges.where((j) => j['judge_id'] == id).firstOrNull,
      );
      final preservedRows =
          data.assignments
              .where(
                (r) =>
                    r['is_external_specialty'] == true ||
                    r['is_award_plan'] == true,
              )
              .toList()
            ..sort(
              (a, b) => ((a['sort_order'] as num?)?.toInt() ?? 0).compareTo(
                (b['sort_order'] as num?)?.toInt() ?? 0,
              ),
            );
      for (final row in preservedRows) {
        timing.add(
          row['table_number'].toString(),
          timingBreedKey(row),
          row['is_award_plan'] == true
              ? 0
              : ((row['entry_count_actual'] as num?)?.toInt() ?? 0),
          rateFor(row['effective_judge_id'].toString()),
        );
      }
      final judgeLoads = <String, int>{};
      final judgeBreedScopes = <String, Set<String>>{};
      final sortOrderByTable = <String, int>{};
      final pairScopes = data.userPreferences['open_youth_mode'] != 'separate';
      String pairKey(Map<String, dynamic> row) =>
          '${row['show_letter']}|${_lineupBreedIdentity(row)}';
      final pairedJudges = <String, Map<String, dynamic>>{};

      for (var i = 0; i < data.judges.length; i++) {
        final judge = data.judges[i];
        final judgeId = judge['judge_id']?.toString();
        if (judgeId == null || judgeId.isEmpty) continue;

        final tableNumber = tableByJudge[judgeId]!;
        judgeLoads[judgeId] = reservedLoads[judgeId] ?? 0;
        judgeBreedScopes[judgeId] = <String>{};
        sortOrderByTable[tableNumber] = nextOrderByTable[tableNumber] ?? 1;

        await _writeAssignment({
          'p_show_id': widget.showId,
          'p_section_id': null,
          'p_breed_id': '__judge_change__',
          'p_variety_key': null,
          'p_judge_id': judgeId,
          'p_table_number': tableNumber,
          'p_sort_order': 0,
          'p_status': 'draft',
          'p_scope': 'combined',
          'p_is_judge_change': true,
          'p_entry_count_actual': 0,
          'p_notes': (plannedStarts[judgeId] ?? 0) > 0
              ? 'Planned start: ${plannedStarts[judgeId]} minutes after show start.'
              : 'Auto Fill judge start',
        });
      }

      // Process rows in show-letter order. This makes the line-up favor
      // completing Show A before moving to Show B, then C, etc. Judge selection
      // inside each show letter still uses workload, duplicate rules, and saved
      // superintendent judge preferences.
      for (var position = 0; position < breedRows.length; position++) {
        // Keep letter order, but fill another breed first when that avoids
        // calling the same breed at two tables. Never split a Youth/Open pair.
        if (!pairScopes ||
            !pairedJudges.containsKey(pairKey(breedRows[position]))) {
          final letter = breedRows[position]['show_letter'];
          Map<String, dynamic>? nextBreed;
          var leastOverlap = double.infinity;
          final seen = <String>{};
          for (final candidate
              in breedRows
                  .skip(position)
                  .where((r) => r['show_letter'] == letter)) {
            final key = pairScopes
                ? pairKey(candidate)
                : '${pairKey(candidate)}|${candidate['scope']}';
            if (!seen.add(key)) continue;
            final group = pairScopes
                ? breedRows
                      .skip(position)
                      .where((r) => pairKey(r) == pairKey(candidate))
                      .toList()
                : [candidate];
            final count = group.fold<int>(
              0,
              (n, r) => n + ((r['entry_count'] as num?)?.toInt() ?? 0),
            );
            final scopes = group
                .map(
                  (r) =>
                      '${_lineupBreedIdentity(r)}|${r['scope'].toString().toLowerCase()}',
                )
                .toSet();
            final eligible = data.judges
                .where((j) => group.every((r) => canAssign(j, r)))
                .toList();
            final clean = eligible
                .where(
                  (j) => !scopes.any(
                    (judgeBreedScopes[j['judge_id']] ?? {}).contains,
                  ),
                )
                .toList();
            for (final judge in clean.isEmpty ? eligible : clean) {
              final id = judge['judge_id'].toString();
              final overlap = timing.overlap(
                tableByJudge[id]!,
                timingBreedKey(candidate),
                count,
                rateFor(id),
              );
              if (overlap < leastOverlap) {
                leastOverlap = overlap;
                nextBreed = candidate;
              }
            }
            if (leastOverlap == 0) break;
          }
          if (nextBreed != null && !identical(nextBreed, breedRows[position])) {
            final group = pairScopes
                ? breedRows
                      .skip(position)
                      .where((r) => pairKey(r) == pairKey(nextBreed!))
                      .toList()
                : [nextBreed];
            breedRows.removeWhere(group.contains);
            breedRows.insertAll(position, group);
          }
        }
        final breed = breedRows[position];
        final breedName = _lineupBreedIdentity(breed);
        final scope = (breed['scope'] ?? '').toString().toLowerCase();
        final count = (breed['entry_count'] as num?)?.toInt() ?? 0;
        final breedScopeKey = '$breedName|$scope';

        final pair = pairScopes
            ? breedRows.where((r) => pairKey(r) == pairKey(breed)).toList()
            : [breed];
        final pairCount = pair.fold<int>(
          0,
          (sum, r) => sum + ((r['entry_count'] as num?)?.toInt() ?? 0),
        );
        final pairScopeKeys = pair
            .map(
              (r) =>
                  '$breedName|${(r['scope'] ?? '').toString().toLowerCase()}',
            )
            .toSet();
        Map<String, dynamic>? selectedJudge = pairScopes
            ? pairedJudges[pairKey(breed)]
            : null;
        final eligibleJudges = data.judges
            .where((j) => pair.every((r) => canAssign(j, r)))
            .toList();
        if (eligibleJudges.isEmpty) {
          final hasQualifiedJudge = data.judges.any(
            (j) => pair.every((r) => speciesEligible(j, r)),
          );
          final requiredSpecies = pair
              .expand((r) => r['required_species'] as Set<String>)
              .toSet();
          final qualification = requiredSpecies.length > 1
              ? 'dual judge for this combined rabbit/cavy breed'
              : '${requiredSpecies.single} or dual judge';
          final reason = hasQualifiedJudge
              ? 'household entry conflicts'
              : requiredSpecies.any((s) => s != 'rabbit' && s != 'cavy')
              ? 'animal species could not be identified'
              : 'no enabled $qualification';
          skipped.add(
            '${breed['show_letter']} • ${breed['scope']} • ${breed['breed']} — $reason',
          );
          continue;
        }
        var selectedScore = double.infinity;
        var selectedOverlap = double.infinity;
        var selectedLoad = 1 << 30;
        double overlapFor(String id) => timing.overlap(
          tableByJudge[id]!,
          timingBreedKey(breed),
          pairCount,
          rateFor(id),
        );

        for (final judge
            in selectedJudge == null
                ? eligibleJudges
                : <Map<String, dynamic>>[]) {
          final judgeId = judge['judge_id']?.toString();
          if (judgeId == null || judgeId.isEmpty) continue;

          final usedBreedScopes = judgeBreedScopes[judgeId] ?? <String>{};
          if (pairScopeKeys.any(usedBreedScopes.contains)) continue;

          final load = judgeLoads[judgeId] ?? 0;
          final score = judgePreferenceScore(judgeId, breed, load, pairCount);
          final overlap = overlapFor(judgeId);
          if (preferLineupJudge(
            load + pairCount,
            selectedLoad,
            overlap,
            selectedOverlap,
            score,
            selectedScore,
          )) {
            selectedLoad = load + pairCount;
            selectedJudge = judge;
            selectedScore = score;
            selectedOverlap = overlap;
          }
        }

        // If every judge already has this breed/scope somewhere, place it with
        // the lowest scored judge and record an override note.
        selectedJudge ??= eligibleJudges.fold<Map<String, dynamic>?>(null, (
          best,
          judge,
        ) {
          final judgeId = judge['judge_id']?.toString();
          if (judgeId == null || judgeId.isEmpty) return best;
          if (best == null) return judge;

          final bestId = best['judge_id']?.toString();
          final bestScore = bestId == null
              ? double.infinity
              : judgePreferenceScore(
                  bestId,
                  breed,
                  judgeLoads[bestId] ?? 0,
                  pairCount,
                );
          final score = judgePreferenceScore(
            judgeId,
            breed,
            judgeLoads[judgeId] ?? 0,
            pairCount,
          );
          final overlap = overlapFor(judgeId);
          final bestOverlap = bestId == null
              ? double.infinity
              : overlapFor(bestId);
          return preferLineupJudge(
                (judgeLoads[judgeId] ?? 0) + pairCount,
                (judgeLoads[bestId] ?? 0) + pairCount,
                overlap,
                bestOverlap,
                score,
                bestScore,
              )
              ? judge
              : best;
        });

        final firstInPair =
            !pairScopes || !pairedJudges.containsKey(pairKey(breed));
        if (pairScopes && selectedJudge != null) {
          pairedJudges[pairKey(breed)] = selectedJudge;
        }
        final judgeId = selectedJudge?['judge_id']?.toString();
        if (judgeId == null || judgeId.isEmpty) continue;

        final tableNumber = tableByJudge[judgeId]!;
        if (firstInPair) {
          timing.add(
            tableNumber,
            timingBreedKey(breed),
            pairCount,
            rateFor(judgeId),
          );
        }
        final sortOrder = sortOrderByTable[tableNumber] ?? 1;
        final requiresOverride =
            judgeBreedScopes[judgeId]?.contains(breedScopeKey) == true;

        await _writeAssignment({
          'p_show_id': widget.showId,
          'p_section_id': breed['section_id'],
          'p_breed_id': breed['breed'],
          'p_species': (breed['species']?.toString().trim().isNotEmpty ?? false)
              ? breed['species'].toString().trim().toLowerCase()
              : null,
          'p_variety_key': breed['variety'],
          'p_table_number': tableNumber,
          'p_sort_order': sortOrder,
          'p_scope': breed['scope'],
          'p_entry_count_actual': count,
          'p_notes': requiresOverride
              ? 'Auto Fill override: same judge assigned same breed/Open-Youth because no clean judge was available.'
              : judgePreferencesByJudgeId.containsKey(judgeId)
              ? 'Auto Fill used superintendent judge preferences including judging pace when available.'
              : null,
        });

        sortOrderByTable[tableNumber] = sortOrder + 1;
        judgeLoads[judgeId] = (judgeLoads[judgeId] ?? 0) + count;
        judgeBreedScopes
            .putIfAbsent(judgeId, () => <String>{})
            .add(breedScopeKey);
      }

      if (_usesWorkspace) {
        await _mutateWorkspace('replace', {'rows': _autoFillRows});
        _autoFillRows = null;
      }
      if (!_usesWorkspace) await _syncLineupToEntries();

      if (!mounted) return;
      setState(() => _isAutoFilling = false);
      setState(() {
        _future = _loadData();
      });
      await _future;

      if (!mounted) return;
      if (skipped.isNotEmpty) {
        await showDialog<void>(
          context: context,
          builder: (context) => Theme(
            data: AppTheme.surfaceDialogTheme(Theme.of(context)),
            child: AlertDialog(
              title: const Text('Breeds left unassigned'),
              content: SingleChildScrollView(
                child: Text(
                  'No qualified, conflict-free judge was available for these assignments. Check the judge types and enabled judges for the show. Youth/Open pairs stay together.\n\n${skipped.join('\n')}',
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('OK'),
                ),
              ],
            ),
          ),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Auto Fill completed. Review before finalizing.'),
          ),
        );
      }
    } catch (error) {
      _autoFillRows = null;
      if (!mounted) return;
      setState(() => _isAutoFilling = false);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(error.toString())));
      if (!mounted) return;
      setState(() {
        _future = _loadData();
      });
      await _future;
    }
  }
  // --- END: Auto Fill Helpers ---

  @override
  Widget build(BuildContext context) {
    final busy = _isAutoFilling || _isSyncingEntries || _isSavingPublishedState;
    return RingMasterPageShell(
      title: 'Judging Line-Up',
      subtitle: widget.readOnly
          ? '${widget.showName} • View only'
          : widget.showName,
      actions: [
        TextButton.icon(
          onPressed: busy ? null : _refresh,
          icon: const Icon(Icons.refresh),
          label: const Text('Refresh'),
          style: TextButton.styleFrom(
            foregroundColor: AppColors.headerText,
            disabledForegroundColor: AppColors.headerText.withValues(
              alpha: .45,
            ),
          ),
        ),
        if (!widget.readOnly)
          TextButton.icon(
            onPressed: busy ? null : _manualSyncLineupToEntries,
            icon: _isSyncingEntries
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.sync),
            label: Text(_isSyncingEntries ? 'Syncing...' : 'Sync Judges'),
            style: TextButton.styleFrom(
              foregroundColor: AppColors.headerText,
              disabledForegroundColor: AppColors.headerText.withValues(
                alpha: .45,
              ),
            ),
          ),
        if (!widget.readOnly)
          Wrap(
            spacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              TextButton.icon(
                onPressed: busy
                    ? null
                    : () async {
                        final data = await _future;
                        if (!mounted) return;
                        await _autoFillLineup(data);
                      },
                icon: _isAutoFilling
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.auto_fix_high),
                label: Text(_isAutoFilling ? 'Auto Filling...' : 'Auto Fill'),
                style: TextButton.styleFrom(
                  foregroundColor: AppColors.headerText,
                  disabledForegroundColor: AppColors.headerText.withValues(
                    alpha: .45,
                  ),
                ),
              ),
              TextButton.icon(
                onPressed: busy || !_usesWorkspace ? null : _manageSpecialties,
                icon: const Icon(Icons.add_business),
                label: const Text('Specialty'),
                style: TextButton.styleFrom(
                  foregroundColor: AppColors.headerText,
                  disabledForegroundColor: AppColors.headerText.withValues(
                    alpha: .45,
                  ),
                ),
              ),
            ],
          ),
        if (!widget.readOnly)
          TextButton.icon(
            onPressed: busy ? null : _addTable,
            icon: const Icon(Icons.table_chart),
            label: const Text('Add Table'),
            style: TextButton.styleFrom(
              foregroundColor: AppColors.headerText,
              disabledForegroundColor: AppColors.headerText.withValues(
                alpha: .45,
              ),
            ),
          ),
      ],
      body: FutureBuilder<_LineupData>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }

          if (snapshot.hasError) {
            return _ErrorState(
              message: snapshot.error.toString(),
              onRetry: _refresh,
            );
          }

          final data = snapshot.data ?? _LineupData.empty();
          final grouped = _groupByTable(data.assignments);
          final tableNumbers = _tableNumbersForData(data, grouped);

          return Column(
            children: [
              const Padding(
                padding: EdgeInsets.all(12),
                child: Text(
                  'Timing honors planned judge starts; otherwise tables start together, using recorded judge pace or 25 head/hour when unknown. A 10-minute buffer flags close breed calls. Check actual progress before calling the next show.',
                ),
              ),
              if (_conflictCheckError != null)
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(
                    _conflictCheckError!,
                    style: const TextStyle(color: Colors.red),
                  ),
                ),
              if (_isAutoFilling || _isSyncingEntries)
                const LinearProgressIndicator(minHeight: 3),
              Expanded(
                child: RefreshIndicator(
                  onRefresh: () async {
                    if (!busy) await _refresh();
                  },
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
                    children: [
                      if (widget.readOnly)
                        AppTheme.surfaceTextScope(
                          context,
                          child: Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: AppColors.infoBg,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: AppColors.infoBorder),
                            ),
                            child: const Text(
                              'View-only access — only the assigned superintendent can change this line-up.',
                              style: TextStyle(fontWeight: FontWeight.w700),
                            ),
                          ),
                        ),
                      if (widget.readOnly) const SizedBox(height: 16),
                      _SummaryCards(
                        data: data,
                        isSavingPublishedState: _isSavingPublishedState,
                        onPublishChanged: widget.readOnly || busy
                            ? null
                            : (value) => _setJudgeOrderPublished(data, value),
                      ),
                      if (data.assignments.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        SizedBox(
                          width: double.infinity,
                          child: OutlinedButton.icon(
                            onPressed: _isExportingPdf
                                ? null
                                : () => _exportLineupPdf(data),
                            icon: _isExportingPdf
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(Icons.picture_as_pdf_outlined),
                            label: Text(
                              _isExportingPdf
                                  ? 'Preparing Judge Lineup PDF...'
                                  : 'Download Judge Lineup PDF',
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(height: 16),
                      _ResponsiveTableGrid(
                        tableNumbers: tableNumbers,
                        groupedAssignments: grouped,
                        onAddBreed: (tableNumber) => _openAddSheet(
                          data,
                          tableNumber: tableNumber,
                          sortOrder: _nextSortOrderForTable(
                            tableNumber,
                            grouped,
                          ),
                        ),
                        onChangeJudge: (tableNumber) => _openAddJudgeSheet(
                          data,
                          tableNumber: tableNumber,
                          sortOrder: _nextSortOrderForTable(
                            tableNumber,
                            grouped,
                          ),
                        ),
                        onDeleteAssignment: _deleteAssignment,
                        onReorderAssignments: _reorderAssignments,
                        onMoveAssignmentToTable: (assignmentId, tableNumber) =>
                            _moveAssignmentToTable(
                              assignmentId,
                              tableNumber,
                              _nextSortOrderForTable(tableNumber, grouped),
                            ),
                        readOnly: widget.readOnly || busy,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _LineupData {
  const _LineupData({
    required this.assignments,
    required this.judges,
    required this.breedCounts,
    required this.workloads,
    required this.userPreferences,
    required this.judgeOrderPublished,
    required this.judgeOrderPublishedAt,
    required this.judgeOrderPublishedBy,
  });

  factory _LineupData.empty() => const _LineupData(
    assignments: <Map<String, dynamic>>[],
    judges: <Map<String, dynamic>>[],
    breedCounts: <Map<String, dynamic>>[],
    workloads: <Map<String, dynamic>>[],
    userPreferences: <String, dynamic>{},
    judgeOrderPublished: false,
    judgeOrderPublishedAt: null,
    judgeOrderPublishedBy: null,
  );

  final List<Map<String, dynamic>> assignments;
  final List<Map<String, dynamic>> judges;
  final List<Map<String, dynamic>> breedCounts;
  final List<Map<String, dynamic>> workloads;
  final Map<String, dynamic> userPreferences;
  final bool judgeOrderPublished;
  final String? judgeOrderPublishedAt;
  final String? judgeOrderPublishedBy;
}

class _SummaryCards extends StatelessWidget {
  const _SummaryCards({
    required this.data,
    required this.isSavingPublishedState,
    required this.onPublishChanged,
  });

  final _LineupData data;
  final bool isSavingPublishedState;
  final ValueChanged<bool>? onPublishChanged;

  bool _isJudgeRow(Map<String, dynamic> row) {
    return row['is_judge_change'] == true ||
        (row['breed_id'] ?? '').toString() == '__judge_change__';
  }

  String _scopeLabelForRow(Map<String, dynamic> row) {
    final raw = (row['scope'] ?? row['section_kind'] ?? row['kind'] ?? '')
        .toString()
        .trim()
        .toLowerCase();

    if (raw == 'open') return 'Open';
    if (raw == 'youth') return 'Youth';
    return '';
  }

  String _showLetterForRow(Map<String, dynamic> row) {
    return (row['show_letter'] ?? row['letter'] ?? row['section_letter'] ?? '')
        .toString()
        .trim();
  }

  int _headCountForRow(Map<String, dynamic> row) {
    final actual = (row['entry_count_actual'] as num?)?.toInt();
    final estimated = (row['entry_count_estimated'] as num?)?.toInt();
    final count = (row['entry_count'] as num?)?.toInt();
    return actual ?? estimated ?? count ?? 0;
  }

  String _breedKeyFromAssignment(Map<String, dynamic> row) {
    final letter = _showLetterForRow(row).toLowerCase();
    final scope = _scopeLabelForRow(row).toLowerCase();
    final breed = (row['breed_id'] ?? '').toString().trim().toLowerCase();
    if (letter.isEmpty || scope.isEmpty || breed.isEmpty) return '';
    return '$letter|$scope|${_lineupBreedIdentity(row)}';
  }

  String _breedKeyFromCount(Map<String, dynamic> row) {
    final letter = _showLetterForRow(row).toLowerCase();
    final scope = _scopeLabelForRow(row).toLowerCase();
    final breed = (row['breed'] ?? '').toString().trim().toLowerCase();
    if (letter.isEmpty || scope.isEmpty || breed.isEmpty) return '';
    return '$letter|$scope|${_lineupBreedIdentity(row)}';
  }

  @override
  Widget build(BuildContext context) {
    final assignedBreedRows = data.assignments
        .where(
          (row) =>
              !_isJudgeRow(row) &&
              row['is_external_specialty'] != true &&
              row['is_award_plan'] != true,
        )
        .toList();
    final judgeRows = data.assignments.where(_isJudgeRow).toList();

    final assignedBreedKeys = <String>{};
    var assignedHead = 0;
    final conflictCount = data.assignments
        .where(
          (row) =>
              !_isJudgeRow(row) &&
              (row['duplicate_judge_breed'] == true ||
                  (row['entry_conflicts'] as List?)?.isNotEmpty == true ||
                  row['timing_overlap'] == true),
        )
        .length;

    for (final row in assignedBreedRows) {
      final key = _breedKeyFromAssignment(row);
      if (key.isNotEmpty) assignedBreedKeys.add(key);
      assignedHead += _headCountForRow(row);
    }

    final availableBreedKeys = <String>{};
    var availableHead = 0;

    for (final row in data.breedCounts) {
      final key = _breedKeyFromCount(row);
      if (key.isNotEmpty) availableBreedKeys.add(key);
      availableHead += _headCountForRow(row);
    }

    // Outside specialties count toward planning workload, not host entries.
    var specialtyHead = 0;
    for (final row in data.assignments) {
      if (row['is_external_specialty'] != true) continue;
      final count = _headCountForRow(row);
      specialtyHead += count;
      if ((row['effective_judge_id'] ?? '').toString().isNotEmpty) {
        assignedHead += count;
      }
    }
    availableHead += specialtyHead;

    final remainingHead = (availableHead - assignedHead).clamp(
      0,
      availableHead,
    );

    final tableNumbers = data.assignments
        .map((row) => (row['table_number'] ?? '').toString())
        .where((table) => table.isNotEmpty)
        .toSet();

    final assignedJudgeIds = judgeRows
        .map((row) => row['judge_id']?.toString() ?? '')
        .where((id) => id.isNotEmpty)
        .toSet();

    final assignedJudgeLabel =
        '${assignedJudgeIds.length}/${data.judges.length}';
    final assignedHeadLabel = '$assignedHead/$availableHead';

    return Wrap(
      spacing: 12,
      runSpacing: 12,
      children: [
        _MetricCard(
          icon: Icons.gavel,
          label: 'Judges Assigned',
          value: assignedJudgeLabel,
          helper: assignedJudgeIds.length == data.judges.length
              ? '${tableNumbers.length} active table${tableNumbers.length == 1 ? '' : 's'}'
              : '${data.judges.length - assignedJudgeIds.length} judge(s) not used',
          isWarning: assignedJudgeIds.length < data.judges.length,
        ),
        _MetricCard(
          icon: Icons.pets,
          label: 'Head Assigned',
          value: assignedHeadLabel,
          helper: availableHead == 0
              ? 'No entries'
              : '${((assignedHead / availableHead) * 100).toStringAsFixed(0)}% complete • $remainingHead remaining${specialtyHead > 0 ? ' • Includes $specialtyHead outside specialty entries' : ''}',
          isWarning: remainingHead > 0,
        ),
        _MetricCard(
          icon: Icons.warning_amber,
          label: 'Needs Attention',
          value: conflictCount.toString(),
          helper: conflictCount == 0
              ? 'No detected judge conflicts'
              : 'Judge, breed, or estimated timing conflicts',
          isWarning: conflictCount > 0,
        ),
        _PublishJudgeOrderCard(
          published: data.judgeOrderPublished,
          saving: isSavingPublishedState,
          publishedAt: data.judgeOrderPublishedAt,
          onChanged: onPublishChanged,
        ),
      ],
    );
  }
}

class _PublishJudgeOrderCard extends StatelessWidget {
  const _PublishJudgeOrderCard({
    required this.published,
    required this.saving,
    required this.publishedAt,
    required this.onChanged,
  });

  final bool published;
  final bool saving;
  final String? publishedAt;
  final ValueChanged<bool>? onChanged;

  String _publishedHelper() {
    if (!published) return 'Hidden from exhibitors';

    final parsed = DateTime.tryParse((publishedAt ?? '').toString());
    if (parsed == null) return 'Visible to exhibitors';

    final local = parsed.toLocal();
    final date = '${local.month}/${local.day}/${local.year}';
    final minute = local.minute.toString().padLeft(2, '0');
    final hour12 = local.hour == 0
        ? 12
        : local.hour > 12
        ? local.hour - 12
        : local.hour;
    final amPm = local.hour >= 12 ? 'PM' : 'AM';

    return 'Published $date $hour12:$minute $amPm';
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final color = published ? AppColors.success : AppColors.warning;

    return AppTheme.surfaceTextScope(
      context,
      child: Container(
        width: 250,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: colorScheme.surface,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: colorScheme.outlineVariant),
        ),
        child: Row(
          children: [
            Icon(
              published ? Icons.visibility : Icons.visibility_off,
              color: color,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    published ? 'Published' : 'Not Published',
                    style: textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w900,
                      color: color,
                    ),
                  ),
                  Text(
                    'Judge Order',
                    style: textTheme.bodySmall?.copyWith(
                      color: AppColors.muted,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    _publishedHelper(),
                    style: textTheme.bodySmall?.copyWith(
                      color: AppColors.muted,
                    ),
                  ),
                ],
              ),
            ),
            Switch.adaptive(
              value: published,
              onChanged: saving ? null : onChanged,
            ),
          ],
        ),
      ),
    );
  }
}

class _MetricCard extends StatelessWidget {
  const _MetricCard({
    required this.icon,
    required this.label,
    required this.value,
    this.helper,
    this.isWarning = false,
  });

  final IconData icon;
  final String label;
  final String value;
  final String? helper;
  final bool isWarning;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final color = isWarning ? AppColors.danger : AppColors.secondaryButton;

    return AppTheme.surfaceTextScope(
      context,
      child: Container(
        width: 190,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: colorScheme.surface,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: colorScheme.outlineVariant),
        ),
        child: Row(
          children: [
            Icon(icon, color: color),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    value,
                    style: textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w900,
                      color: color,
                    ),
                  ),
                  Text(
                    label,
                    style: textTheme.bodySmall?.copyWith(
                      color: AppColors.muted,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  if (helper != null && helper!.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      helper!,
                      style: textTheme.bodySmall?.copyWith(
                        color: AppColors.muted,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ResponsiveTableGrid extends StatelessWidget {
  const _ResponsiveTableGrid({
    required this.tableNumbers,
    required this.groupedAssignments,
    required this.onAddBreed,
    required this.onChangeJudge,
    required this.onDeleteAssignment,
    required this.onReorderAssignments,
    required this.onMoveAssignmentToTable,
    required this.readOnly,
  });

  final List<String> tableNumbers;
  final Map<String, List<Map<String, dynamic>>> groupedAssignments;
  final void Function(String tableNumber) onAddBreed;
  final void Function(String tableNumber) onChangeJudge;
  final Future<void> Function(String assignmentId) onDeleteAssignment;
  final Future<void> Function(
    List<Map<String, dynamic>> assignments,
    int oldIndex,
    int newIndex,
  )
  onReorderAssignments;
  final Future<void> Function(String assignmentId, String tableNumber)
  onMoveAssignmentToTable;
  final bool readOnly;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxWidth = constraints.maxWidth;
        final columns = maxWidth >= 1200
            ? 4
            : maxWidth >= 900
            ? 3
            : maxWidth >= 620
            ? 2
            : 1;
        final spacing = 12.0;
        final cardWidth = (maxWidth - (spacing * (columns - 1))) / columns;

        return Wrap(
          spacing: spacing,
          runSpacing: spacing,
          children: tableNumbers.map((tableNumber) {
            return SizedBox(
              width: cardWidth,
              child: _TableCard(
                tableNumber: tableNumber,
                tableNumbers: tableNumbers,
                assignments:
                    groupedAssignments[tableNumber] ??
                    const <Map<String, dynamic>>[],
                onAddBreed: () => onAddBreed(tableNumber),
                onChangeJudge: () => onChangeJudge(tableNumber),
                onDeleteAssignment: onDeleteAssignment,
                onReorderAssignments: onReorderAssignments,
                onMoveAssignmentToTable: onMoveAssignmentToTable,
                readOnly: readOnly,
              ),
            );
          }).toList(),
        );
      },
    );
  }
}

class _TableCard extends StatelessWidget {
  const _TableCard({
    required this.tableNumber,
    required this.tableNumbers,
    required this.assignments,
    required this.onAddBreed,
    required this.onChangeJudge,
    required this.onDeleteAssignment,
    required this.onReorderAssignments,
    required this.onMoveAssignmentToTable,
    required this.readOnly,
  });

  final String tableNumber;
  final List<String> tableNumbers;
  final List<Map<String, dynamic>> assignments;
  final VoidCallback onAddBreed;
  final VoidCallback onChangeJudge;
  final Future<void> Function(String assignmentId) onDeleteAssignment;
  final Future<void> Function(
    List<Map<String, dynamic>> assignments,
    int oldIndex,
    int newIndex,
  )
  onReorderAssignments;
  final Future<void> Function(String assignmentId, String tableNumber)
  onMoveAssignmentToTable;
  final bool readOnly;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final hasBreedRows = assignments.any((row) {
      final isJudgeChange =
          row['is_judge_change'] == true ||
          (row['breed_id'] ?? '').toString() == '__judge_change__';
      return !isJudgeChange;
    });
    final hasJudgeRows = assignments.any((row) {
      final isJudgeChange =
          row['is_judge_change'] == true ||
          (row['breed_id'] ?? '').toString() == '__judge_change__';
      return isJudgeChange;
    });
    final hasActiveJudgeRows = assignments.any((row) {
      final isJudgeChange =
          row['is_judge_change'] == true ||
          (row['breed_id'] ?? '').toString() == '__judge_change__';
      if (!isJudgeChange) return false;

      return row['is_active_judge_marker'] == true;
    });

    return DragTarget<String>(
      onWillAcceptWithDetails: readOnly
          ? null
          : (details) => details.data.isNotEmpty,
      onAcceptWithDetails: readOnly
          ? null
          : (details) {
              onMoveAssignmentToTable(details.data, tableNumber);
            },
      builder: (context, candidateData, rejectedData) {
        final isDragTarget = candidateData.isNotEmpty;

        return AppTheme.surfaceTextScope(
          context,
          child: Container(
            decoration: BoxDecoration(
              color: colorScheme.surface,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: isDragTarget
                    ? colorScheme.primary
                    : colorScheme.outlineVariant,
                width: isDragTarget ? 2 : 1,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final veryCompact = constraints.maxWidth < 330;

                      final title = Text(
                        'Table $tableNumber',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.titleMedium?.copyWith(
                          color: AppColors.text,
                          fontWeight: FontWeight.w900,
                        ),
                      );

                      final judgeButton = OutlinedButton.icon(
                        onPressed: readOnly ? null : onChangeJudge,
                        icon: const Icon(Icons.gavel, size: 16),
                        label: const Text('Judge'),
                        style: OutlinedButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 8,
                          ),
                          minimumSize: const Size(0, 36),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                      );

                      final breedButton = FilledButton.icon(
                        onPressed: readOnly ? null : onAddBreed,
                        icon: const Icon(Icons.add, size: 16),
                        label: const Text('Breed'),
                        style: FilledButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 8,
                          ),
                          minimumSize: const Size(0, 36),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                      );

                      if (veryCompact) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            title,
                            const SizedBox(height: 10),
                            Row(
                              children: [
                                judgeButton,
                                const SizedBox(width: 8),
                                breedButton,
                              ],
                            ),
                          ],
                        );
                      }

                      return Row(
                        children: [
                          SizedBox(width: 72, child: title),
                          const SizedBox(width: 8),
                          judgeButton,
                          const SizedBox(width: 8),
                          breedButton,
                        ],
                      );
                    },
                  ),
                ),
                const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: assignments.isEmpty
                      ? Text(
                          'Table empty — fill with judge.',
                          style: textTheme.bodySmall?.copyWith(
                            color: AppColors.muted,
                          ),
                        )
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            ReorderableListView.builder(
                              shrinkWrap: true,
                              physics: const NeverScrollableScrollPhysics(),
                              buildDefaultDragHandles: false,
                              itemCount: assignments.length,
                              onReorder: (oldIndex, newIndex) {
                                if (readOnly) return;
                                onReorderAssignments(
                                  assignments,
                                  oldIndex,
                                  newIndex,
                                );
                              },
                              itemBuilder: (context, index) {
                                final row = assignments[index];
                                final id =
                                    row['id']?.toString() ?? 'row-$index';

                                return _LineupRow(
                                  key: ValueKey(id),
                                  row: row,
                                  index: index,
                                  currentTableNumber: tableNumber,
                                  tableNumbers: tableNumbers,
                                  onMoveToTable: onMoveAssignmentToTable,
                                  onDelete: () {
                                    final assignmentId = row['id']?.toString();
                                    if (assignmentId == null ||
                                        assignmentId.isEmpty) {
                                      return;
                                    }
                                    onDeleteAssignment(assignmentId);
                                  },
                                  readOnly: readOnly,
                                );
                              },
                            ),
                            if (!hasBreedRows) ...[
                              const SizedBox(height: 8),
                              Text(
                                'Table empty — fill with breeds for this judge.',
                                style: textTheme.bodySmall?.copyWith(
                                  color: AppColors.muted,
                                  fontStyle: FontStyle.italic,
                                ),
                              ),
                            ],
                            if (!readOnly &&
                                hasBreedRows &&
                                !hasActiveJudgeRows) ...[
                              const SizedBox(height: 10),
                              Divider(
                                height: 1,
                                color: colorScheme.error.withValues(
                                  alpha: 0.35,
                                ),
                              ),
                              const SizedBox(height: 10),
                              Text(
                                hasJudgeRows
                                    ? 'Judge moved — fill this table with a judge.'
                                    : 'Table has breeds — fill with judge.',
                                style: textTheme.bodyMedium?.copyWith(
                                  color: colorScheme.error,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Align(
                                alignment: Alignment.centerLeft,
                                child: OutlinedButton.icon(
                                  onPressed: onChangeJudge,
                                  icon: const Icon(Icons.gavel, size: 16),
                                  label: const Text('Add Judge'),
                                  style: OutlinedButton.styleFrom(
                                    visualDensity: VisualDensity.compact,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 8,
                                    ),
                                    minimumSize: const Size(0, 36),
                                    tapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _SpeciesIcon extends StatelessWidget {
  const _SpeciesIcon({required this.speciesLabel});

  final String speciesLabel;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final normalized = speciesLabel.toLowerCase();

    final emoji = normalized == 'rabbit'
        ? '🐇'
        : normalized == 'cavy'
        ? '🐹'
        : '•';

    return SizedBox(
      width: 22,
      child: Text(
        emoji,
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: normalized == 'rabbit' || normalized == 'cavy' ? 18 : 22,
          color: colorScheme.onSurfaceVariant,
          height: 1,
        ),
      ),
    );
  }
}

class _LineupRow extends StatelessWidget {
  const _LineupRow({
    super.key,
    required this.row,
    required this.index,
    required this.currentTableNumber,
    required this.tableNumbers,
    required this.onMoveToTable,
    required this.onDelete,
    required this.readOnly,
  });

  final Map<String, dynamic> row;
  final int index;
  final String currentTableNumber;
  final List<String> tableNumbers;
  final Future<void> Function(String assignmentId, String tableNumber)
  onMoveToTable;
  final VoidCallback onDelete;
  final bool readOnly;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isJudgeChange =
        row['is_judge_change'] == true ||
        (row['breed_id'] ?? '').toString() == '__judge_change__';
    final headCount =
        (row['entry_count_actual'] as num?)?.toInt() ??
        (row['entry_count_estimated'] as num?)?.toInt() ??
        0;
    final judgeName = (row['judge_name'] ?? 'Judge not set').toString();
    final showLetter =
        (row['show_letter'] ??
                row['letter'] ??
                row['section_letter'] ??
                row['showLetter'] ??
                '')
            .toString()
            .trim();
    final rawBreedName = (row['breed_id'] ?? 'Breed not set').toString();
    final varietyKey = (row['variety_key'] ?? '').toString();
    final breedName = isJudgeChange
        ? judgeName
        : [
            if (showLetter.isNotEmpty) showLetter,
            _lineupBreedLabel(rawBreedName, varietyKey, row['species']),
          ].join(' | ');
    final speciesRaw = (row['species'] ?? row['species_name'] ?? '')
        .toString()
        .toLowerCase();
    final speciesLabel = speciesRaw == 'cavy'
        ? 'Cavy'
        : speciesRaw == 'rabbit'
        ? 'Rabbit'
        : 'Species not set';
    final scopeRaw = (row['scope'] ?? row['section_kind'] ?? row['kind'] ?? '')
        .toString()
        .trim()
        .toLowerCase();
    final scopeLabel = scopeRaw == 'youth'
        ? 'Youth'
        : scopeRaw == 'open'
        ? 'Open'
        : '';

    // Duplicate judge/breed detection and override
    final isDuplicateJudgeBreed = row['duplicate_judge_breed'] == true;
    final hasOverride = (row['override_reason'] ?? row['notes'] ?? '')
        .toString()
        .trim()
        .isNotEmpty;

    final assignmentId = row['id']?.toString() ?? '';

    final rowContent = Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          if (!readOnly)
            ReorderableDragStartListener(
              index: index,
              child: isJudgeChange
                  ? Icon(
                      Icons.swap_horiz,
                      size: 22,
                      color: colorScheme.onSurfaceVariant,
                    )
                  : _SpeciesIcon(speciesLabel: speciesLabel),
            )
          else if (isJudgeChange)
            Icon(
              Icons.swap_horiz,
              size: 22,
              color: colorScheme.onSurfaceVariant,
            )
          else
            _SpeciesIcon(speciesLabel: speciesLabel),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  breedName,
                  style: textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w900,
                    color:
                        !isJudgeChange && isDuplicateJudgeBreed && !hasOverride
                        ? colorScheme.error
                        : null,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  isJudgeChange
                      ? 'JUDGE'
                      : [
                          speciesLabel.toUpperCase(),
                          if (scopeLabel.isNotEmpty) scopeLabel.toUpperCase(),
                        ].join(' • '),
                  style: textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                    letterSpacing: 0.4,
                  ),
                ),
                if (isJudgeChange && plannedStartMinutes(row) > 0)
                  Text(
                    'Planned start: ${plannedStartMinutes(row)} min after show start',
                    style: textTheme.bodySmall,
                  ),
                if (!isJudgeChange &&
                    row['estimated_start_minutes'] != null &&
                    row['is_award_plan'] != true)
                  Text(
                    'Estimated ${row['estimated_start_minutes']}–${row['estimated_end_minutes']} min after start',
                    style: textTheme.bodySmall,
                  ),
                if (row['timing_overlap'] == true)
                  Text(
                    'Possible breed overlap at another table (10-minute buffer)',
                    style: textTheme.bodySmall?.copyWith(
                      color: colorScheme.error,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                if (row['is_award_plan'] == true)
                  const Text('Planning only • Not published'),
                if (row['is_external_specialty'] == true)
                  Text(
                    'Outside specialty • ${specialtyStatus((row['status'] ?? 'draft').toString())}',
                  ),
                if (!isJudgeChange &&
                    (row['entry_conflicts'] as List?)?.isNotEmpty == true)
                  Text(
                    'Judge / family entry conflict: ${(row['entry_conflicts'] as List).join('; ')}',
                    style: textTheme.bodySmall?.copyWith(
                      color: colorScheme.error,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                if (!isJudgeChange && isDuplicateJudgeBreed) ...[
                  const SizedBox(height: 2),
                  Text(
                    hasOverride
                        ? 'Duplicate judge/breed override recorded'
                        : 'Duplicate judge/breed needs override',
                    style: textTheme.bodySmall?.copyWith(
                      color: hasOverride
                          ? colorScheme.primary
                          : colorScheme.error,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 12),
          if (!readOnly && !isJudgeChange && assignmentId.isNotEmpty)
            PopupMenuButton<String>(
              tooltip: 'Move to table',
              icon: Icon(
                Icons.drive_file_move_outline,
                size: 20,
                color: colorScheme.onSurfaceVariant,
              ),
              onSelected: (targetTable) {
                if (targetTable == currentTableNumber) return;
                onMoveToTable(assignmentId, targetTable);
              },
              itemBuilder: (context) => tableNumbers
                  .where((table) => table != currentTableNumber)
                  .map(
                    (table) => PopupMenuItem<String>(
                      value: table,
                      child: Text('Move to Table $table'),
                    ),
                  )
                  .toList(),
            ),
          if (!readOnly)
            IconButton(
              tooltip: isJudgeChange ? 'Remove judge' : 'Remove breed',
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 32, height: 32),
              icon: Icon(
                Icons.delete_outline,
                size: 20,
                color: colorScheme.onSurfaceVariant,
              ),
              onPressed: onDelete,
            ),
          if (row['is_award_plan'] != true &&
              !(isJudgeChange &&
                  ((row['block_head_count'] as num?)?.toInt() ?? 0) == 0)) ...[
            const SizedBox(width: 4),
            Text(
              isJudgeChange
                  ? (() {
                      final total =
                          (row['block_head_count'] as num?)?.toInt() ?? 0;
                      return total == 0 ? '' : '$total / 250';
                    })()
                  : '$headCount',
              style: textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w900,
              ),
            ),
          ],
        ],
      ),
    );

    if (readOnly || isJudgeChange || assignmentId.isEmpty) {
      return rowContent;
    }

    return Draggable<String>(
      data: assignmentId,
      dragAnchorStrategy: pointerDragAnchorStrategy,
      feedback: Material(
        elevation: 6,
        borderRadius: BorderRadius.circular(12),
        child: AppTheme.surfaceTextScope(
          context,
          child: Container(
            width: 240,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: colorScheme.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: colorScheme.outlineVariant),
            ),
            child: Text(
              breedName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: textTheme.titleSmall?.copyWith(
                color: AppColors.text,
                fontWeight: FontWeight.w900,
              ),
            ),
          ),
        ),
      ),
      childWhenDragging: Opacity(opacity: 0.35, child: rowContent),
      child: rowContent,
    );
  }
}

class _AddJudgeChangeSheet extends StatefulWidget {
  const _AddJudgeChangeSheet({
    required this.showId,
    this.saveAssignment,
    required this.judges,
    required this.tableNumber,
    required this.sortOrder,
  });

  final String showId;
  final Future<void> Function(Map<String, dynamic>)? saveAssignment;
  final List<Map<String, dynamic>> judges;
  final String tableNumber;
  final int sortOrder;

  @override
  State<_AddJudgeChangeSheet> createState() => _AddJudgeChangeSheetState();
}

class _AddJudgeChangeSheetState extends State<_AddJudgeChangeSheet> {
  Future<void> _saveAssignment(Map<String, dynamic> params) async {
    if (widget.saveAssignment != null) {
      await widget.saveAssignment!(params);
      return;
    }
    await supabase.rpc('upsert_show_judging_assignment', params: params);
  }

  String? _judgeId;
  bool _saving = false;

  void _selectJudge(String? value) {
    if (value == null || value.isEmpty || _saving) return;
    setState(() => _judgeId = value);
    _save();
  }

  Future<void> _save() async {
    if (_judgeId == null || _judgeId!.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Select a judge first.')));
      return;
    }

    setState(() => _saving = true);

    try {
      await _saveAssignment({
        'p_show_id': widget.showId,
        'p_section_id': null,
        'p_breed_id': '__judge_change__',
        'p_variety_key': null,
        'p_judge_id': _judgeId,
        'p_table_number': widget.tableNumber,
        'p_sort_order': widget.sortOrder,
        'p_status': 'draft',
        'p_scope': 'combined',
        'p_is_judge_change': true,
        'p_entry_count_actual': 0,
        'p_notes': 'Judge change',
      });

      if (!mounted) return;
      Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(error.toString())));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Add Judge to Table ${widget.tableNumber}',
            style: Theme.of(
              context,
            ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 16),
          DropdownButtonFormField<String>(
            initialValue: _judgeId,
            decoration: const InputDecoration(
              labelText: 'Judge',
              border: OutlineInputBorder(),
            ),
            items: widget.judges.map((judge) {
              final id = judge['judge_id']?.toString();
              final name = (judge['judge_name'] ?? 'Unknown Judge').toString();
              return DropdownMenuItem<String>(value: id, child: Text(name));
            }).toList(),
            onChanged: _selectJudge,
          ),
          if (_saving) ...[
            const SizedBox(height: 16),
            const LinearProgressIndicator(),
          ],
        ],
      ),
    );
  }
}

class _AddAssignmentSheet extends StatefulWidget {
  const _AddAssignmentSheet({
    required this.showId,
    this.saveAssignment,
    required this.judges,
    required this.breedCounts,
    required this.assignedRows,
    required this.userPreferences,
    required this.tableNumber,
    required this.sortOrder,
    required this.initialSortMode,
    required this.initialShowLetter,
    required this.onSortModeChanged,
    required this.onShowLetterChanged,
  });

  final String showId;
  final Future<void> Function(Map<String, dynamic>)? saveAssignment;
  final List<Map<String, dynamic>> judges;
  final List<Map<String, dynamic>> breedCounts;
  final List<Map<String, dynamic>> assignedRows;
  final Map<String, dynamic> userPreferences;
  final String tableNumber;
  final int sortOrder;
  final String initialSortMode;
  final String? initialShowLetter;
  final ValueChanged<String> onSortModeChanged;
  final ValueChanged<String?> onShowLetterChanged;

  @override
  State<_AddAssignmentSheet> createState() => _AddAssignmentSheetState();
}

class _AddAssignmentSheetState extends State<_AddAssignmentSheet> {
  Future<void> _saveAssignment(Map<String, dynamic> params) async {
    if (widget.saveAssignment != null) {
      await widget.saveAssignment!(params);
      return;
    }
    await supabase.rpc(
      params.containsKey('p_species')
          ? 'add_species_show_judging_breed'
          : 'upsert_show_judging_assignment',
      params: params,
    );
  }

  bool _alreadyAssignedExactBreedRow(Map<String, dynamic> breed) {
    final targetBreed = (breed['breed'] ?? '').toString().trim().toLowerCase();
    final targetScope = _scopeLabelForRow(breed).toLowerCase();
    final targetLetter = _showLetterForRow(breed).toLowerCase();

    if (targetBreed.isEmpty || targetScope.isEmpty || targetLetter.isEmpty) {
      return false;
    }

    final assignedKey =
        '$targetLetter|$targetScope|${_lineupBreedIdentity(breed)}'
            .toLowerCase();
    if (_newlyAssignedBreedKeys.contains(assignedKey)) {
      return true;
    }

    for (final row in widget.assignedRows) {
      final isJudgeChange =
          row['is_judge_change'] == true ||
          (row['breed_id'] ?? '').toString() == '__judge_change__';
      if (isJudgeChange || row['is_award_plan'] == true) continue;

      final rowScope = _scopeLabelForRow(row).toLowerCase();
      final rowLetter = _showLetterForRow(row).toLowerCase();

      if (_lineupBreedIdentity(row) == _lineupBreedIdentity(breed) &&
          rowScope == targetScope &&
          rowLetter == targetLetter) {
        return true;
      }
    }

    return false;
  }

  String _scopeLabelForRow(Map<String, dynamic> row) {
    final raw =
        (row['scope'] ??
                row['section_scope'] ??
                row['section_kind'] ??
                row['kind'] ??
                row['breed_scope'] ??
                '')
            .toString()
            .trim()
            .toLowerCase();

    if (raw == 'open') return 'Open';
    if (raw == 'youth') return 'Youth';

    final label = (row['section_label'] ?? row['section_name'] ?? '')
        .toString()
        .trim()
        .toLowerCase();
    if (label.contains('youth')) return 'Youth';
    if (label.contains('open')) return 'Open';

    return '';
  }

  String _showLetterForRow(Map<String, dynamic> row) {
    return (row['show_letter'] ??
            row['letter'] ??
            row['section_letter'] ??
            row['showLetter'] ??
            '')
        .toString()
        .trim();
  }

  bool _saving = false;
  bool _addedAny = false;
  late String _breedSortMode;
  String? _selectedShowLetter;
  final Set<String> _newlyAssignedBreedKeys = <String>{};

  @override
  void initState() {
    super.initState();
    _breedSortMode = widget.initialSortMode;
    _selectedShowLetter = widget.initialShowLetter;
  }

  Set<String> get _assignedBreedKeys {
    final keys = <String>{};

    for (final row in widget.assignedRows) {
      final isJudgeChange =
          row['is_judge_change'] == true ||
          (row['breed_id'] ?? '').toString() == '__judge_change__';
      if (isJudgeChange || row['is_award_plan'] == true) continue;

      final showLetter = _showLetterForRow(row);
      final breed = (row['breed_id'] ?? '').toString();
      final scope = _scopeLabelForRow(row);
      if (showLetter.isEmpty || breed.isEmpty || scope.isEmpty) continue;

      keys.add('$showLetter|$scope|${_lineupBreedIdentity(row)}'.toLowerCase());
    }

    return {...keys, ..._newlyAssignedBreedKeys};
  }

  List<String> get _availableShowLetters {
    final letters = <String>{};
    final assignedBreedKeys = _assignedBreedKeys;

    for (final row in widget.breedCounts) {
      final showLetter = _showLetterForRow(row);
      final scope = _scopeLabelForRow(row);
      final assignedKey = '$showLetter|$scope|${_lineupBreedIdentity(row)}'
          .toLowerCase();
      if (assignedBreedKeys.contains(assignedKey)) continue;

      final letter = showLetter;
      if (letter.isNotEmpty) letters.add(letter);
    }

    final sorted = letters.toList();
    sorted.sort();
    return sorted;
  }

  Map<String, dynamic>? get _currentJudgeRow {
    final tableRows = widget.assignedRows
        .where(
          (row) => (row['table_number'] ?? '').toString() == widget.tableNumber,
        )
        .toList();

    tableRows.sort((a, b) {
      final aOrder = (a['sort_order'] as num?)?.toInt() ?? 0;
      final bOrder = (b['sort_order'] as num?)?.toInt() ?? 0;
      return aOrder.compareTo(bOrder);
    });

    for (final row in tableRows.reversed) {
      final isJudgeChange =
          row['is_judge_change'] == true ||
          (row['breed_id'] ?? '').toString() == '__judge_change__';
      if (isJudgeChange) return row;
    }

    return null;
  }

  String? get _currentJudgeId => _currentJudgeRow?['judge_id']?.toString();

  String get _currentJudgeName {
    final judgeName = (_currentJudgeRow?['judge_name'] ?? '').toString().trim();
    if (judgeName.isNotEmpty) return judgeName;
    return 'No judge selected';
  }

  // Group breed counts by show letter + scope + breed, summing all varieties.
  List<Map<String, dynamic>> get _breedOptions {
    final grouped = <String, Map<String, dynamic>>{};
    final assignedBreedKeys = _assignedBreedKeys;

    for (final row in widget.breedCounts) {
      final showLetter = _showLetterForRow(row);
      final breed = (row['breed'] ?? '').toString();
      final variety = (row['variety'] ?? '').toString();
      final species = row['species'];
      final scope = _scopeLabelForRow(row);
      final identity = _lineupBreedIdentity(row);
      final assignedKey = '$showLetter|$scope|$identity'.toLowerCase();
      if (assignedBreedKeys.contains(assignedKey)) continue;
      if (_selectedShowLetter != null &&
          _selectedShowLetter!.isNotEmpty &&
          showLetter != _selectedShowLetter) {
        continue;
      }
      final key = '$showLetter|$scope|$identity';
      final count = (row['entry_count'] as num?)?.toInt() ?? 0;

      grouped.putIfAbsent(
        key,
        () => <String, dynamic>{
          'dropdown_key': key,
          'assigned_key': assignedKey,
          'show_id': row['show_id'],
          'section_id': row['section_id'],
          'award_code': row['award_code'],
          'section_ids': <String>{row['section_id']?.toString() ?? ''},
          'show_letter': showLetter,
          'breed': breed,
          'variety': _isCommercialBreed(breed) ? variety : null,
          'species': species,
          'entry_count': 0,
          'scope': scope,
        },
      );

      final sectionIds = grouped[key]!['section_ids'];
      if (sectionIds is Set<String>) {
        final sectionId = row['section_id']?.toString() ?? '';
        if (sectionId.isNotEmpty) sectionIds.add(sectionId);
      }

      grouped[key]!['entry_count'] =
          ((grouped[key]!['entry_count'] as num?)?.toInt() ?? 0) + count;
    }

    final options = grouped.values.toList();

    final openYouthMode =
        (widget.userPreferences['open_youth_mode'] ?? 'together').toString();
    final showOrder = (widget.userPreferences['show_order'] ?? 'open_first')
        .toString();
    final pairOpenYouth = openYouthMode == 'together';

    int scopeRank(String scope) {
      final normalized = scope.toLowerCase();
      if (showOrder == 'youth_first') {
        if (normalized == 'youth') return 0;
        if (normalized == 'open') return 1;
      } else {
        if (normalized == 'open') return 0;
        if (normalized == 'youth') return 1;
      }
      return 2;
    }

    final breedTotalsByLetter = <String, int>{};
    for (final row in options) {
      final letter = (row['show_letter'] ?? '').toString();
      final key = '$letter|${_lineupBreedIdentity(row)}'.toLowerCase();
      breedTotalsByLetter[key] =
          (breedTotalsByLetter[key] ?? 0) +
          ((row['entry_count'] as num?)?.toInt() ?? 0);
    }

    options.sort((a, b) {
      final aLetter = (a['show_letter'] ?? '').toString();
      final bLetter = (b['show_letter'] ?? '').toString();
      final aBreed = _lineupBreedLabel(
        (a['breed'] ?? '').toString(),
        a['variety']?.toString(),
        a['species'],
      );
      final bBreed = _lineupBreedLabel(
        (b['breed'] ?? '').toString(),
        b['variety']?.toString(),
        b['species'],
      );
      final aScope = (a['scope'] ?? '').toString();
      final bScope = (b['scope'] ?? '').toString();
      final aCount = (a['entry_count'] as num?)?.toInt() ?? 0;
      final bCount = (b['entry_count'] as num?)?.toInt() ?? 0;

      if (_breedSortMode == 'count') {
        final countCompare = bCount.compareTo(aCount);
        if (countCompare != 0) return countCompare;

        if (pairOpenYouth) {
          final aTotal =
              breedTotalsByLetter['$aLetter|${_lineupBreedIdentity(a)}'
                  .toLowerCase()] ??
              aCount;
          final bTotal =
              breedTotalsByLetter['$bLetter|${_lineupBreedIdentity(b)}'
                  .toLowerCase()] ??
              bCount;
          final totalCompare = bTotal.compareTo(aTotal);
          if (totalCompare != 0) return totalCompare;
        }

        final breedCompare = aBreed.compareTo(bBreed);
        if (breedCompare != 0) return breedCompare;
        return scopeRank(aScope).compareTo(scopeRank(bScope));
      }

      final letterCompare = aLetter.compareTo(bLetter);
      if (letterCompare != 0) return letterCompare;

      if (pairOpenYouth) {
        final aTotal =
            breedTotalsByLetter['$aLetter|$aBreed'.toLowerCase()] ?? aCount;
        final bTotal =
            breedTotalsByLetter['$bLetter|$bBreed'.toLowerCase()] ?? bCount;
        final totalCompare = bTotal.compareTo(aTotal);
        if (totalCompare != 0) return totalCompare;

        final breedCompare = aBreed.compareTo(bBreed);
        if (breedCompare != 0) return breedCompare;

        return scopeRank(aScope).compareTo(scopeRank(bScope));
      }

      final scopeCompare = scopeRank(aScope).compareTo(scopeRank(bScope));
      if (scopeCompare != 0) return scopeCompare;

      final countCompare = bCount.compareTo(aCount);
      if (countCompare != 0) return countCompare;

      return aBreed.compareTo(bBreed);
    });

    return options;
  }

  // --- BEGIN: Open & Youth Pair helpers ---
  List<Map<String, dynamic>> _openYouthPairFor(
    Map<String, dynamic> breed,
    List<Map<String, dynamic>> options,
  ) {
    final showLetter = (breed['show_letter'] ?? '').toString();

    final matches = options.where((option) {
      final optionLetter = (option['show_letter'] ?? '').toString();
      final optionScope = _scopeLabelForRow(option).toLowerCase();

      return optionLetter == showLetter &&
          _lineupBreedIdentity(option) == _lineupBreedIdentity(breed) &&
          (optionScope == 'open' || optionScope == 'youth');
    }).toList();

    final hasOpen = matches.any(
      (option) => _scopeLabelForRow(option).toLowerCase() == 'open',
    );
    final hasYouth = matches.any(
      (option) => _scopeLabelForRow(option).toLowerCase() == 'youth',
    );

    if (!hasOpen || !hasYouth) return const <Map<String, dynamic>>[];

    matches.sort((a, b) {
      final aScope = _scopeLabelForRow(a).toLowerCase();
      final bScope = _scopeLabelForRow(b).toLowerCase();
      if (aScope == bScope) return 0;
      if (aScope == 'open') return -1;
      return 1;
    });

    return matches;
  }

  List<Map<String, dynamic>> _existingSameJudgeBreedRows(
    Map<String, dynamic> breed,
  ) {
    final judgeId = _currentJudgeId;
    if (judgeId == null || judgeId.isEmpty) {
      return const <Map<String, dynamic>>[];
    }

    final targetBreed = (breed['breed'] ?? '').toString().trim().toLowerCase();
    final targetScope = _scopeLabelForRow(breed).toLowerCase();
    final targetLetter = _showLetterForRow(breed).toLowerCase();
    if (targetBreed.isEmpty || targetScope.isEmpty) {
      return const <Map<String, dynamic>>[];
    }

    final rowsByTable = <String, List<Map<String, dynamic>>>{};
    for (final row in widget.assignedRows) {
      final table = (row['table_number'] ?? 'Unassigned').toString();
      rowsByTable.putIfAbsent(table, () => <Map<String, dynamic>>[]).add(row);
    }

    final matches = <Map<String, dynamic>>[];

    for (final rows in rowsByTable.values) {
      rows.sort((a, b) {
        final aOrder = (a['sort_order'] as num?)?.toInt() ?? 0;
        final bOrder = (b['sort_order'] as num?)?.toInt() ?? 0;
        return aOrder.compareTo(bOrder);
      });

      String? activeJudgeId;

      for (final row in rows) {
        final isJudgeChange =
            row['is_judge_change'] == true ||
            (row['breed_id'] ?? '').toString() == '__judge_change__';

        if (isJudgeChange) {
          activeJudgeId = row['judge_id']?.toString();
          continue;
        }

        final rowScope = _scopeLabelForRow(row).toLowerCase();
        final rowLetter = _showLetterForRow(row).toLowerCase();

        if (activeJudgeId == judgeId &&
            _lineupBreedIdentity(row) == _lineupBreedIdentity(breed) &&
            rowScope == targetScope &&
            rowLetter != targetLetter) {
          matches.add(row);
        }
      }
    }

    return matches;
  }

  Future<String?> _requestDuplicateOverride(
    Map<String, dynamic> breed,
    List<Map<String, dynamic>> conflicts,
  ) async {
    final controller = TextEditingController();
    final breedName = (breed['breed'] ?? 'this breed').toString();
    final judgeName = _currentJudgeName;

    final reason = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: const Text('Override required'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '$judgeName already has ${_scopeLabelForRow(breed)} $breedName assigned in another show letter.',
            ),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: 'Override reason',
                hintText:
                    'Example: emergency judge change, superintendent approved, etc.',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              final value = controller.text.trim();
              if (value.isEmpty) return;
              Navigator.pop(context, value);
            },
            child: const Text('Save Override'),
          ),
        ],
      ),
    );

    controller.dispose();
    return reason;
  }

  Future<bool> _addBreedRow(Map<String, dynamic> breed) async {
    if (_alreadyAssignedExactBreedRow(breed)) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'That show letter, breed, and Open/Youth row is already assigned.',
            ),
          ),
        );
      }
      return false;
    }

    if (breed['award_code'] != null) {
      if (_currentJudgeId == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Add a judge to this table before assigning final awards.',
            ),
          ),
        );
        return false;
      }
      await _saveAssignment({
        'p_award_code': breed['award_code'],
        'p_section_id': breed['section_id'],
        'p_table_number': widget.tableNumber,
        'p_sort_order': widget.sortOrder + _newlyAssignedBreedKeys.length,
      });
      if (!mounted) return false;
      setState(() {
        _addedAny = true;
        _newlyAssignedBreedKeys.add((breed['assigned_key'] ?? '').toString());
      });
      return true;
    }
    // --- BEGIN: Determine usable section_id for breed row ---
    String? sectionIdForBreed(Map<String, dynamic> row) {
      final directSectionId = (row['section_id'] ?? '').toString().trim();
      if (directSectionId.isNotEmpty) return directSectionId;

      final sectionIds = row['section_ids'];
      if (sectionIds is Set<String>) {
        final ids = sectionIds.where((id) => id.trim().isNotEmpty).toList();
        if (ids.length == 1) return ids.first;
      }

      if (sectionIds is Iterable) {
        final ids = sectionIds
            .map((id) => id.toString().trim())
            .where((id) => id.isNotEmpty)
            .toList();
        if (ids.length == 1) return ids.first;
      }

      return null;
    }

    final sectionId = sectionIdForBreed(breed);

    if (sectionId == null || sectionId.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Could not determine the show letter for this breed row.',
            ),
          ),
        );
      }
      return false;
    }
    // --- END: Determine usable section_id for breed row ---

    final conflicts = await _loadJudgeBreedConflictsWithSectionId(
      breed,
      sectionId,
    );
    if (!mounted) return false;

    final canAdd = await _confirmConflicts(breed, conflicts);
    if (!mounted || !canAdd) return false;

    String? overrideReason;
    final duplicateRows = _existingSameJudgeBreedRows(breed);
    if (duplicateRows.isNotEmpty) {
      overrideReason = await _requestDuplicateOverride(breed, duplicateRows);
      if (!mounted || overrideReason == null || overrideReason.trim().isEmpty) {
        return false;
      }
    }

    await _saveAssignment({
      'p_show_id': breed['show_id'] ?? widget.showId,
      'p_section_id': sectionId,
      'p_breed_id': breed['breed'],
      'p_species': (breed['species']?.toString().trim().isNotEmpty ?? false)
          ? breed['species'].toString().trim().toLowerCase()
          : null,
      'p_variety_key': breed['variety'],
      'p_table_number': widget.tableNumber,
      'p_sort_order': widget.sortOrder + _newlyAssignedBreedKeys.length,
      'p_scope': (breed['scope'] ?? '').toString().isEmpty
          ? 'combined'
          : breed['scope'],
      'p_entry_count_actual': breed['entry_count'],
      'p_notes': overrideReason == null
          ? null
          : 'Duplicate judge/breed override: $overrideReason',
    });

    if (!mounted) return false;
    setState(() {
      _addedAny = true;
      _newlyAssignedBreedKeys.add((breed['assigned_key'] ?? '').toString());
    });

    return true;
  }

  // Helper to use sectionId in judge conflict check
  Future<List<String>> _loadJudgeBreedConflictsWithSectionId(
    Map<String, dynamic> breed,
    String? sectionId,
  ) async {
    final judgeId = _currentJudgeId;
    if (judgeId == null || judgeId.isEmpty) return const <String>[];

    try {
      final result = await supabase.rpc(
        'validate_show_judge_breed_conflict',
        params: {
          'p_show_id': breed['show_id'] ?? widget.showId,
          'p_section_id': sectionId,
          'p_judge_id': judgeId,
          'p_breed': breed['breed'],
        },
      );

      if (result is! List) throw StateError('Invalid conflict check response');

      return result.map<String>((item) {
        if (item is Map) {
          final exhibitor =
              (item['exhibitor_name'] ??
                      item['display_name'] ??
                      item['exhibitor_display_name'] ??
                      'Unknown exhibitor')
                  .toString();
          final relationship =
              (item['relationship'] ??
                      item['conflict_type'] ??
                      'entry conflict')
                  .toString();
          final scope = (item['scope'] ?? item['section_scope'] ?? '')
              .toString();
          final scopeLabel = scope.isEmpty ? '' : ' • $scope';
          return '$exhibitor • $relationship$scopeLabel';
        }

        return item.toString();
      }).toList();
    } catch (_) {
      return const ['Conflict check unavailable — refresh and try again.'];
    }
  }
  // --- END: Open & Youth Pair helpers ---

  void _close() {
    Navigator.pop(context, _addedAny);
  }

  Future<bool> _confirmConflicts(
    Map<String, dynamic> breed,
    List<String> conflicts,
  ) async {
    if (conflicts.isEmpty) return true;

    final breedName = (breed['breed'] ?? 'this breed').toString();
    final judgeName = _currentJudgeName;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Potential judge conflict'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '$judgeName may have entries or family entries in $breedName.',
            ),
            const SizedBox(height: 12),
            ...conflicts
                .take(6)
                .map(
                  (conflict) => Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text('• $conflict'),
                  ),
                ),
            if (conflicts.length > 6) Text('• +${conflicts.length - 6} more'),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          if (!conflicts.any((c) => c.startsWith('Conflict check unavailable')))
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Add Anyway'),
            ),
        ],
      ),
    );

    return confirmed == true;
  }

  Future<void> _addBreed(Map<String, dynamic> breed) async {
    if (_saving) return;

    setState(() => _saving = true);

    try {
      await _addBreedRow(breed);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(error.toString())));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _addOpenYouthPair(
    Map<String, dynamic> breed,
    List<Map<String, dynamic>> options,
  ) async {
    if (_saving) return;

    final pair = _openYouthPairFor(breed, options);
    if (pair.isEmpty) return;

    setState(() => _saving = true);

    try {
      for (final row in pair) {
        final added = await _addBreedRow(row);
        if (!mounted || !added) break;
      }
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(error.toString())));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final availableLetters = _availableShowLetters;
    final selectedLetterForDropdown =
        availableLetters.contains(_selectedShowLetter)
        ? _selectedShowLetter
        : null;

    if (_selectedShowLetter != selectedLetterForDropdown) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        setState(() {
          _selectedShowLetter = selectedLetterForDropdown;
        });
        widget.onShowLetterChanged(selectedLetterForDropdown);
      });
    }

    final options = _breedOptions;

    return Padding(
      padding: const EdgeInsets.all(20),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Add Breeds to Table ${widget.tableNumber}',
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Done',
                  onPressed: _saving ? null : _close,
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'Current judge: $_currentJudgeName',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 16),
            DropdownButtonFormField<String>(
              initialValue: selectedLetterForDropdown,
              decoration: const InputDecoration(
                labelText: 'Show Letter',
                border: OutlineInputBorder(),
              ),
              items: [
                const DropdownMenuItem<String>(
                  value: null,
                  child: Text('All show letters'),
                ),
                ..._availableShowLetters.map(
                  (letter) => DropdownMenuItem<String>(
                    value: letter,
                    child: Text(letter),
                  ),
                ),
              ],
              onChanged: _saving
                  ? null
                  : (value) {
                      setState(() => _selectedShowLetter = value);
                      widget.onShowLetterChanged(value);
                    },
            ),
            const SizedBox(height: 12),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment<String>(
                  value: 'letter',
                  icon: Icon(Icons.sort_by_alpha),
                  label: Text('Breed'),
                ),
                ButtonSegment<String>(
                  value: 'count',
                  icon: Icon(Icons.format_list_numbered),
                  label: Text('Count'),
                ),
              ],
              selected: {_breedSortMode},
              onSelectionChanged: _saving
                  ? null
                  : (selection) {
                      final value = selection.first;
                      setState(() => _breedSortMode = value);
                      widget.onSortModeChanged(value);
                    },
            ),
            const SizedBox(height: 16),
            if (options.isEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: Text(
                  'All available breeds have already been added to the line-up.',
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              )
            else
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 360),
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: options.length,
                  separatorBuilder: (context, index) =>
                      const Divider(height: 1),
                  itemBuilder: (context, index) {
                    final breed = options[index];
                    final scope = _scopeLabelForRow(breed);
                    final label =
                        [
                              breed['show_letter'],
                              if (scope.isNotEmpty) scope,
                              _lineupBreedLabel(
                                (breed['breed'] ?? '').toString(),
                                breed['variety']?.toString(),
                                breed['species'],
                              ),
                            ]
                            .where(
                              (part) =>
                                  part != null && part.toString().isNotEmpty,
                            )
                            .join(' • ');
                    final count = (breed['entry_count'] as num?)?.toInt() ?? 0;
                    final pair = _openYouthPairFor(breed, options);
                    final canAddPair = pair.length > 1;

                    return ListTile(
                      enabled: !_saving,
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        label,
                        style: const TextStyle(fontWeight: FontWeight.w800),
                      ),
                      subtitle: Text(
                        breed['award_code'] != null
                            ? 'Planning only • Not published'
                            : '$count entered',
                      ),
                      trailing: Wrap(
                        spacing: 4,
                        children: [
                          if (canAddPair)
                            Tooltip(
                              message: 'Add Open & Youth',
                              child: IconButton(
                                visualDensity: VisualDensity.compact,
                                icon: const Icon(
                                  Icons.library_add_check_outlined,
                                ),
                                onPressed: _saving
                                    ? null
                                    : () => _addOpenYouthPair(breed, options),
                              ),
                            ),
                          Tooltip(
                            message: 'Add this row',
                            child: IconButton(
                              visualDensity: VisualDensity.compact,
                              icon: const Icon(Icons.add_circle_outline),
                              onPressed: _saving
                                  ? null
                                  : () => _addBreed(breed),
                            ),
                          ),
                        ],
                      ),
                      onTap: _saving ? null : () => _addBreed(breed),
                    );
                  },
                ),
              ),
            if (_saving) ...[
              const SizedBox(height: 16),
              const LinearProgressIndicator(),
            ],
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: _saving ? null : _close,
                icon: const Icon(Icons.check),
                label: const Text('Done'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ErrorState extends StatelessWidget {
  const _ErrorState({required this.message, required this.onRetry});

  final String message;
  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline, size: 56, color: Colors.redAccent),
            const SizedBox(height: 16),
            Text(
              'Unable to load line-up',
              style: Theme.of(
                context,
              ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              message,
              style: Theme.of(context).textTheme.bodySmall,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            ElevatedButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh),
              label: const Text('Try Again'),
            ),
          ],
        ),
      ),
    );
  }
}
