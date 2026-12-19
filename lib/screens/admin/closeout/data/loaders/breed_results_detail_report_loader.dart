import 'club_report_shown_entries.dart';
import '../../utils/report_entry_order.dart';
// lib/screens/admin/closeout/data/loaders/breed_results_detail_report_loader.dart

import 'package:ringmaster_show/utils/cavy/cavy_awards.dart';
import 'package:ringmaster_show/utils/species_sex.dart';

import '../report_data_reader.dart';
import '../../../../../services/results/class_population.dart';
import '../../../../../services/results/cod_eligibility.dart';
import '../../../../../services/results/results_rules.dart';
import '../../models/base/report_request.dart';
import '../../models/clubs/breed_results_detail_report_data.dart';
import '../../utils/club_report_grouping.dart';
import '../../utils/breed_results_detail_order.dart';
import '../closeout_repository.dart';

/// Keeps a species-scoped breed detail report from counting the other species
/// when an older RPC result omits its explicit species column.
bool breedResultsDetailRowMatchesSpecies(
  Map<String, dynamic> row,
  String species,
) {
  if (species.isEmpty) return true;

  final rowSpecies = normalizeClubReportSpecies(
    (row['species'] ?? row['animal_species'] ?? row['entry_species'] ?? '')
        .toString(),
  );
  if (rowSpecies.isNotEmpty) return rowSpecies == species;

  final breedName = (row['breed_name'] ?? row['breed'] ?? '').toString();
  if (breedName.trim().toLowerCase() == 'american') {
    throw StateError(
      'American breed results require an explicit entry species.',
    );
  }
  if (species == 'cavy') return isKnownCavyBreed(breedName);
  if (species == 'rabbit') return !isKnownCavyBreed(breedName);

  return false;
}

class BreedResultsDetailReportLoader {
  BreedResultsDetailReportLoader(this.repo);

  final CloseoutRepository repo;
  static const _czechFrostyBreed = 'czech frosty';
  static const _czechFrostyJudgedCount = 'BREED::czech frosty';

  Future<BreedResultsDetailReportData> load(ReportRequest request) async {
    final showId = request.showId;
    final requestedBreedName = (request.breedName ?? '').trim();
    final species = normalizeClubReportSpecies(request.species);
    final breedName = species == 'cavy' ? '' : requestedBreedName;
    final clubName = (request.clubName ?? '').trim();
    final scope = (request.scope ?? '').trim().toUpperCase();
    final showLetter = (request.showLetter ?? '').trim().toUpperCase();
    final showHeader = await _loadShowHeader(showId);
    final sanctionBreedName = species == 'cavy'
        ? cavyClubReportBreedName
        : breedName;
    final breedSanctionNumber = sanctionBreedName.isEmpty
        ? ''
        : await _loadBreedSanctionNumber(
            showId: showId,
            breedName: sanctionBreedName,
            clubName: clubName,
            scope: scope,
            showLetter: showLetter,
          );
    final arbaSanctionNumber = await _loadArbaSanctionNumber(
      showId: showId,
      scope: scope,
      showLetter: showLetter,
    );
    final reportBreedLabel = species == 'cavy'
        ? cavyClubReportBreedName
        : (breedName.isEmpty ? 'All Breeds' : breedName);
    if (scope.isEmpty) {
      throw Exception('Breed Results Detail Report requires scope.');
    }
    if (showLetter.isEmpty) {
      throw Exception('Breed Results Detail Report requires showLetter.');
    }

    if (breedName.isNotEmpty) {
      await _recalculateSweepstakes(
        showId: showId,
        breedName: breedName,
        scope: scope,
        showLetter: showLetter,
      );
    } else if (species == 'cavy') {
      await repo.supabase.rpc(
        'calculate_cavy_sweepstakes_for_section',
        params: {
          'p_show_id': showId,
          'p_scope': scope,
          'p_show_letter': showLetter,
        },
      );
    }

    if (showLetter == 'ALL') {
      final lettersResponse = await repo.supabase
          .from('show_sections')
          .select('letter')
          .eq('show_id', showId)
          .eq('is_enabled', true)
          .eq('kind', scope.toLowerCase())
          .order('letter');

      final letters =
          (lettersResponse as List)
              .map((e) => (e['letter'] ?? '').toString().trim().toUpperCase())
              .where((e) => e.isNotEmpty)
              .toSet()
              .toList()
            ..sort();

      final sections = <BreedResultsDetailSection>[];

      for (final letter in letters) {
        final built = await _loadSection(
          showId: showId,
          breedName: breedName,
          scope: scope,
          showLetter: letter,
          species: species,
        );
        sections.add(built);
      }

      return BreedResultsDetailReportData(
        showId: showId,
        breedName: reportBreedLabel,
        species: species,
        scope: scope,
        showLetter: 'ALL',
        judgeName: sections.isNotEmpty ? sections.first.judgeName : '',
        arbaSanction: arbaSanctionNumber,
        nationalClubSanction: '',
        breedSanctionNumber: breedSanctionNumber,
        breedClubName: clubName,
        hostClubName: showHeader.hostClubName,
        showLocation: showHeader.showLocation,
        secretaryName: showHeader.secretaryName,
        secretaryEmail: showHeader.secretaryEmail,
        breedAwards: const [],
        varieties: const [],
        sections: sections,
        noResultsFound: sections.every((s) => s.noResultsFound),
        secretaryPhone: showHeader.secretaryPhone,
      );
    }

    final section = await _loadSection(
      showId: showId,
      breedName: breedName,
      scope: scope,
      showLetter: showLetter,
      species: species,
    );

    return BreedResultsDetailReportData(
      showId: showId,
      breedName: reportBreedLabel,
      species: species,
      scope: scope,
      showLetter: showLetter,
      judgeName: section.judgeName,
      arbaSanction: arbaSanctionNumber,
      nationalClubSanction: '',
      breedSanctionNumber: breedSanctionNumber,
      breedClubName: clubName,
      hostClubName: showHeader.hostClubName,
      showLocation: showHeader.showLocation,
      secretaryName: showHeader.secretaryName,
      secretaryEmail: showHeader.secretaryEmail,
      breedAwards: section.breedAwards,
      varieties: section.varieties,
      sections: [section],
      noResultsFound: section.noResultsFound,
      secretaryPhone: showHeader.secretaryPhone,
    );
  }

  Future<void> _recalculateSweepstakes({
    required String showId,
    required String breedName,
    required String scope,
    required String showLetter,
  }) async {
    if (showLetter == 'ALL') {
      final lettersResponse = await repo.supabase
          .from('show_sections')
          .select('letter')
          .eq('show_id', showId)
          .eq('is_enabled', true)
          .eq('kind', scope.toLowerCase())
          .order('letter');

      final letters =
          (lettersResponse as List)
              .map((e) => (e['letter'] ?? '').toString().trim().toUpperCase())
              .where((e) => e.isNotEmpty)
              .toSet()
              .toList()
            ..sort();

      for (final letter in letters) {
        await repo.supabase.rpc(
          'calculate_sweepstakes_for_breed',
          params: {
            'p_show_id': showId,
            'p_breed_name': breedName,
            'p_scope': scope,
            'p_show_letter': letter,
          },
        );
      }

      return;
    }

    await repo.supabase.rpc(
      'calculate_sweepstakes_for_breed',
      params: {
        'p_show_id': showId,
        'p_breed_name': breedName,
        'p_scope': scope,
        'p_show_letter': showLetter,
      },
    );
  }

  Future<BreedResultsDetailSection> _loadSection({
    required String showId,
    required String breedName,
    required String scope,
    required String showLetter,
    required String species,
  }) async {
    final sectionRows = breedName.isEmpty
        ? await _loadOverallResultRows(
            showId: showId,
            scope: scope,
            showLetter: showLetter,
          )
        : await loadReportRpcRows(
            repo.supabase,
            'report_results_entry_rows_for_breed_detail',
            params: {
              'p_show_id': showId,
              'p_breed_name': breedName,
              'p_scope': scope,
              'p_show_letter': showLetter,
            },
          );

    var rows = (sectionRows as List)
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    rows = await _withEntryJudgingState(showId, rows);
    rows = _filterRowsBySpecies(rows, species);

    final overallRows = breedName.isEmpty
        ? rows
        : _filterRowsBySpecies(
            await _withEntryJudgingState(
              showId,
              await _loadOverallResultRows(
                showId: showId,
                scope: scope,
                showLetter: showLetter,
              ),
            ),
            species,
          );

    var reportRows = breedName.isEmpty
        ? rows
        : _mergeBreedRowsWithRelatedPointsRows(
            breedRows: rows,
            overallRows: overallRows,
            breedName: breedName,
          );

    for (final row in reportRows) {
      normalizeSpeciesSexPresentation(row, speciesOverride: species);
      if (species.isNotEmpty) row['species'] = species;
    }
    for (final row in overallRows) {
      normalizeSpeciesSexPresentation(row, speciesOverride: species);
      if (species.isNotEmpty) row['species'] = species;
    }

    if (species == 'rabbit' && breedName.isNotEmpty) {
      reportRows = await _withRabbitCatalogJudgingOrder(
        showId: showId,
        breedName: breedName,
        rows: reportRows,
      );
    }

    if (!reportRows.any(breedResultsDetailIsShownEntry)) {
      return BreedResultsDetailSection(
        showLetter: showLetter,
        judgeName: '',
        totalAnimalsShown: await loadShownClubReportEntryCount(
          repo: repo,
          showId: showId,
          scope: scope,
          showLetter: showLetter,
          species: species,
          breedName: breedName,
        ),
        breedAwards: const [],
        varieties: const [],
        noResultsFound: true,
      );
    }

    final awardsResponse = breedName.isEmpty
        ? await _loadOverallAwardRows(
            showId: showId,
            scope: scope,
            showLetter: showLetter,
          )
        : await loadReportRpcRows(
            repo.supabase,
            'report_results_awards_for_breed_detail',
            params: {
              'p_show_id': showId,
              'p_breed_name': breedName,
              'p_scope': scope,
              'p_show_letter': showLetter,
            },
          );

    var awardRows =
        (await _withEntryJudgingState(
              showId,
              (awardsResponse as List)
                  .map((e) => Map<String, dynamic>.from(e as Map))
                  .toList(),
            ))
            .where((row) => breedResultsDetailRowMatchesSpecies(row, species))
            .toList();

    // The JSON export relies on this same data as the PDF.  Older deployed
    // databases can have a stale breed-awards RPC even though entry_awards
    // contains the finalized winners.  Recover from that safely instead of
    // producing an apparently successful export with empty award arrays.
    if (awardRows.isEmpty && breedName.isNotEmpty) {
      final directAwards = await _loadOverallAwardRows(
        showId: showId,
        scope: scope,
        showLetter: showLetter,
      );
      final requestedBreedKey = breedName.toLowerCase();
      awardRows = directAwards
          .where(
            (row) =>
                _firstNonEmpty([
                  _safe(row['breed_name']),
                  _safe(row['breed']),
                ]).toLowerCase() ==
                requestedBreedKey,
          )
          .where((row) => breedResultsDetailRowMatchesSpecies(row, species))
          .toList();
    }
    final usesBreedAgeAwards =
        species != 'cavy' && rabbitUsesBreedAgeAwards(breedName);
    if (usesBreedAgeAwards) {
      awardRows.addAll(
        await _loadMissingBreedAgeAwards(
          showId: showId,
          reportRows: reportRows,
          awardRows: awardRows,
        ),
      );
    }
    final groupByBreed = species == 'cavy' && breedName.isEmpty;

    final judgeName = _deriveJudgeName(reportRows);
    final counts = _buildAwardCounts(reportRows, overallRows: overallRows);
    final totalAnimalsShown = reportRows
        .where((row) => !_isFurOrWoolRow(row))
        .where((row) => !isRecognitionRestricted(row))
        .where(_countsTowardReportedClass)
        .length;
    final resultRowsForAwardLookup = _mergeResultRows(reportRows, overallRows);
    final sweepstakesPoints = await _loadSweepstakesPointsLookup(
      showId,
      resultRowsForAwardLookup
          .map((row) => _safe(row['entry_id']))
          .where((id) => id.isNotEmpty)
          .toSet()
          .toList(),
    );
    final shownRows = reportRows.where(_hasRecordedAttendance).toList();
    final recognizedAgeEntries = <String, Set<String>>{};
    final exhibitorsWhoShowed = <String, String>{};
    final exhibitorsWithPoints = <String>{};
    final entriesWithPoints = sweepstakesPoints.entriesWithPoints;
    for (final row in awardRows) {
      final entryId = _safe(row['entry_id']);
      if (_inlinePoints(row) != 0 && entryId.isNotEmpty) {
        entriesWithPoints.add(entryId);
      }
    }
    for (final row in shownRows) {
      final isDisqualified = _isAttendanceDisqualification(row);
      final isFurOrWool = _isFurOrWoolRow(row);
      final entryId = _safe(row['entry_id']);
      if (usesBreedAgeAwards &&
          !isFurOrWool &&
          !isDisqualified &&
          breedResultsDetailIsSweepstakesCountable(row)) {
        final age = _breedAgeKey(_safe(row['class_name']));
        recognizedAgeEntries.putIfAbsent(age, () => {}).add(entryId);
      }
      final name = _safe(row['exhibitor_label']);
      final exhibitorKey = _exhibitorKey(row);
      if (name.isNotEmpty) exhibitorsWhoShowed[exhibitorKey] = name;
      if (_inlinePoints(row) != 0 || entriesWithPoints.contains(entryId)) {
        exhibitorsWithPoints.add(exhibitorKey);
      }
    }
    final zeroPointExhibitors =
        exhibitorsWhoShowed.entries
            .where((entry) => !exhibitorsWithPoints.contains(entry.key))
            .map((entry) => entry.value)
            .toList()
          ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));

    final breedAwards = awardRows
        .where((a) => _isBreedAward(a['award_code']))
        .map(
          (r) => _mapAwardRow(
            r,
            counts,
            resultRowsForAwardLookup,
            sweepstakesPoints,
          ),
        )
        .toList();

    final varietyAwardMap = <String, List<BreedAward>>{};
    for (final row in awardRows.where(
      (a) => _isVarietyAward(a['award_code']),
    )) {
      final award = _mapAwardRow(
        row,
        counts,
        resultRowsForAwardLookup,
        sweepstakesPoints,
      );
      final sectionName = breedResultsDetailTopSectionName({
        'breed_name': award.breedName,
        'variety_name': award.variety,
      }, groupByBreed: groupByBreed);
      varietyAwardMap.putIfAbsent(sectionName, () => []).add(award);
    }

    return BreedResultsDetailSection(
      showLetter: showLetter,
      judgeName: judgeName,
      totalAnimalsShown: totalAnimalsShown,
      breedAwards: breedAwards,
      breedAgeHeadcounts: usesBreedAgeAwards
          ? (
              juniors: recognizedAgeEntries['junior']?.length ?? 0,
              seniors: recognizedAgeEntries['senior']?.length ?? 0,
            )
          : null,
      zeroPointExhibitors: zeroPointExhibitors,
      varieties: _buildVarieties(
        rows: reportRows,
        varietyAwardMap: varietyAwardMap,
        sweepstakesPoints: sweepstakesPoints,
        groupByBreed: groupByBreed,
      ),
      noResultsFound: false,
    );
  }

  String _exhibitorKey(Map<String, dynamic> row) => _safe(
    row['exhibitor_id'],
    fallback: _safe(row['exhibitor_label']).toLowerCase(),
  );

  bool _hasRecordedAttendance(Map<String, dynamic> row) {
    if (!breedResultsDetailIsShownEntry(row)) return false;
    if (_isFurOrWoolRow(row)) {
      final placement = _furPlacementNumber(row);
      return (placement > 0 && placement != 999) ||
          _isAttendanceDisqualification(row) ||
          _detailNormalizedStatus(row['fur_result_status']) == 'shown';
    }
    final status = _detailNormalizedStatus(row['entry_result_status']);
    if (const {'noshow', 'notshown', 'scratch', 'scratched'}.contains(status)) {
      return false;
    }
    return _isAttendanceDisqualification(row) ||
        (int.tryParse(_safe(row['placement'])) ?? 0) > 0 ||
        status == 'shown';
  }

  bool _usesSeparateFurOutcome(Map<String, dynamic> row) =>
      _isFurOrWoolRow(row) &&
      (_safe(row['fur_result_status']).isNotEmpty ||
          _safe(row['fur_disqualified_reason']).isNotEmpty ||
          !(_bool(row['is_fur']) || _bool(row['entry_is_fur'])));

  List<Object?> _disqualificationStatuses(Map<String, dynamic> row) =>
      _usesSeparateFurOutcome(row)
      ? [row['fur_result_status']]
      : [
          row['entry_result_status'],
          row['result_status'],
          row['entry_status'],
          row['status'],
        ];

  bool _isAttendanceDisqualification(Map<String, dynamic> row) {
    final hasDisqualificationFlag = _usesSeparateFurOutcome(row)
        ? _safe(row['fur_disqualified_reason']).isNotEmpty
        : _bool(row['entry_is_disqualified']) || _bool(row['is_disqualified']);
    return hasDisqualificationFlag ||
        _disqualificationStatuses(row)
            .map(_detailNormalizedStatus)
            .any(
              (status) =>
                  status.startsWith('disqual') || status.startsWith('dq'),
            );
  }

  String _disqualificationReason(Map<String, dynamic> row) {
    final reason = _usesSeparateFurOutcome(row)
        ? _safe(row['fur_disqualified_reason'])
        : _firstNonEmpty([
            _safe(row['entry_disqualified_reason']),
            _safe(row['disqualified_reason']),
          ]);
    if (reason.isNotEmpty) return reason;

    final reasonPattern = RegExp(
      r'^(?:Disqualified|DQ)\s*[-:]\s*(.+)$',
      caseSensitive: false,
    );
    for (final status in _disqualificationStatuses(row)) {
      final match = reasonPattern.firstMatch(_safe(status));
      if (match != null) return match[1]!.trim();
    }
    return 'Reason not recorded';
  }

  bool _countsTowardReportedClass(Map<String, dynamic> row) {
    if (!_isAttendanceDisqualification(row)) {
      return breedResultsDetailIsCountableJudgedEntry(row);
    }
    return _hasRecordedAttendance(row) &&
        countsTowardClassPopulation({
          'result_status': _disqualificationStatuses(row).join(' '),
          'disqualified_reason': _disqualificationReason(row),
        });
  }

  List<ClassDisqualification> _classDisqualifications(
    List<Map<String, dynamic>> rows,
  ) {
    final seen = <String>{};
    return [
      for (final row in rows)
        if (_isAttendanceDisqualification(row) &&
            _hasRecordedAttendance(row) &&
            seen.add(_resultRowKey(row)))
          ClassDisqualification(
            animal: _animalLabel(row),
            exhibitorName: _safe(row['exhibitor_label']),
            breedName: _firstNonEmpty([
              _safe(row['breed_name']),
              _safe(row['breed']),
            ]),
            reason: _disqualificationReason(row),
            isFurOrWool: _isFurOrWoolRow(row),
          ),
    ];
  }

  Future<List<Map<String, dynamic>>> _loadMissingBreedAgeAwards({
    required String showId,
    required List<Map<String, dynamic>> reportRows,
    required List<Map<String, dynamic>> awardRows,
  }) async {
    final candidates = {
      for (final row in reportRows)
        if (!_isFurOrWoolRow(row) &&
            breedResultsDetailIsSweepstakesCountable(row) &&
            _safe(row['entry_id']).isNotEmpty)
          _safe(row['entry_id']): row,
    };
    final seen = {
      for (final row in awardRows)
        (_safe(row['entry_id']), _awardCodeKey(_safe(row['award_code']))),
    };
    final missing = <Map<String, dynamic>>[];

    void addAward(String entryId, Object? rawCode) {
      final code = switch (_awardCodeKey(_safe(rawCode))) {
        'BEST JUNIOR' || 'BJB' => 'BJB',
        'BEST SENIOR' || 'BSB' => 'BSB',
        _ => '',
      };
      final entry = candidates[entryId];
      if (entry == null || code.isEmpty || !seen.add((entryId, code))) return;
      missing.add({
        for (final field in const [
          'animal_label',
          'tattoo',
          'breed_name',
          'variety_name',
          'group_name',
          'class_name',
          'sex',
          'exhibitor_id',
          'exhibitor_label',
        ])
          field: entry[field],
        'entry_id': entryId,
        'award_code': code,
      });
    }

    final ids = candidates.keys.toList();
    for (var i = 0; i < ids.length; i += 100) {
      final chunk = ids.skip(i).take(100).toList();
      final rows = await readAllReportPages(
        (from, to) => repo.supabase
            .from('entry_awards')
            .select('entry_id,award_code')
            .eq('show_id', showId)
            .inFilter('entry_id', chunk)
            .order('id', ascending: true)
            .range(from, to),
      );
      for (final row in rows as List) {
        addAward(_safe(row['entry_id']), row['award_code']);
      }
    }
    for (final entry in candidates.entries) {
      addAward(entry.key, entry.value['award']);
    }
    return missing;
  }

  Future<List<Map<String, dynamic>>> _withEntryJudgingState(
    String showId,
    List<Map<String, dynamic>> rows,
  ) async {
    final entryIds = rows
        .map(
          (row) => _firstNonEmpty([_safe(row['entry_id']), _safe(row['id'])]),
        )
        .where((id) => id.isNotEmpty)
        .toSet()
        .toList();

    if (entryIds.isEmpty) return rows;

    final entriesById = <String, Map<String, dynamic>>{};
    const chunkSize = 100;

    for (var start = 0; start < entryIds.length; start += chunkSize) {
      final end = start + chunkSize > entryIds.length
          ? entryIds.length
          : start + chunkSize;
      final chunk = entryIds.sublist(start, end);

      final entryRows = await readAllReportPages(
        (from, to) => repo.supabase
            .from('entries')
            .select(
              'id, species, scratched_at, status, result_status, is_shown, is_disqualified, disqualified_reason, is_fur, fur_variety, fur_placement',
            )
            .eq('show_id', showId)
            .inFilter('id', chunk)
            .order('id', ascending: true)
            .range(from, to),
      );

      for (final raw in entryRows as List) {
        final entry = Map<String, dynamic>.from(raw as Map);
        final id = _safe(entry['id']);
        if (id.isNotEmpty) entriesById[id] = entry;
      }
    }

    return rows.map((row) {
      final entryId = _firstNonEmpty([
        _safe(row['entry_id']),
        _safe(row['id']),
      ]);
      final entry = entriesById[entryId];
      if (entry == null) {
        throw StateError('A report entry could not be loaded: $entryId');
      }

      return {
        ...row,
        'species': entry['species'],
        'entry_scratched_at': entry['scratched_at'],
        'entry_status': entry['status'],
        'entry_result_status': entry['result_status'],
        'entry_is_shown': entry['is_shown'],
        'entry_is_disqualified': entry['is_disqualified'],
        'entry_disqualified_reason': entry['disqualified_reason'],
        'entry_is_fur': entry['is_fur'],
        'entry_fur_variety': entry['fur_variety'],
        'entry_fur_placement': entry['fur_placement'],
      };
    }).toList();
  }

  Future<List<Map<String, dynamic>>> _withRabbitCatalogJudgingOrder({
    required String showId,
    required String breedName,
    required List<Map<String, dynamic>> rows,
  }) async {
    final breed = await repo.supabase
        .from('breeds')
        .select('id')
        .ilike('name', breedName.trim())
        .eq('species', 'rabbit')
        .or('local_show_id.is.null,local_show_id.eq.$showId')
        .maybeSingle();
    final breedId = (breed?['id'] ?? '').toString().trim();
    if (breedId.isEmpty) return rows;

    final responses = await Future.wait([
      repo.supabase
          .from('variety_groups')
          .select('id,sort_order')
          .eq('breed_id', breedId),
      repo.supabase
          .from('varieties')
          .select('name,sort_order,group_id')
          .eq('breed_id', breedId)
          .eq('is_active', true),
    ]);

    final groupOrders = <String, int>{};
    for (final raw in responses[0] as List) {
      final group = Map<String, dynamic>.from(raw as Map);
      final id = _safe(group['id']);
      if (id.isNotEmpty) {
        groupOrders[id] = _sortMetadataValue(group['sort_order']);
      }
    }

    final orderByVariety = <String, ({int group, int variety})>{};
    for (final raw in responses[1] as List) {
      final variety = Map<String, dynamic>.from(raw as Map);
      final name = _safe(variety['name']).toLowerCase();
      if (name.isEmpty) continue;
      orderByVariety[name] = (
        group: groupOrders[_safe(variety['group_id'])] ?? 9999,
        variety: _sortMetadataValue(variety['sort_order']),
      );
    }

    return rows
        .map((row) {
          final varietyName = _firstNonEmpty([
            _safe(row['variety_name']),
            _safe(row['variety']),
          ]).toLowerCase();
          final order = orderByVariety[varietyName];
          if (order == null) return row;
          return {
            ...row,
            'group_sort_order': order.group,
            'variety_sort_order': order.variety,
          };
        })
        .toList(growable: false);
  }

  int _sortMetadataValue(Object? value) {
    if (value is int) return value;
    return int.tryParse((value ?? '').toString().trim()) ?? 9999;
  }

  List<VarietySection> _buildVarieties({
    required List<Map<String, dynamic>> rows,
    required Map<String, List<BreedAward>> varietyAwardMap,
    required _SweepstakesPointsLookup sweepstakesPoints,
    required bool groupByBreed,
  }) {
    final regularByVariety = <String, List<Map<String, dynamic>>>{};
    final furByCategory = <String, List<Map<String, dynamic>>>{};

    final orderedRows = [...rows]..sort(compareReportAnimalRows);
    for (final row in orderedRows) {
      final isFurOrWool = _isFurOrWoolRow(row);
      if (isFurOrWool) {
        final category = _furWoolCategoryLabel(row).isEmpty
            ? 'Uncategorized'
            : _furWoolCategoryLabel(row);
        furByCategory.putIfAbsent(category, () => []);
        furByCategory[category]!.add(row);
      }

      // A row marked Fur/Wool represents the dedicated Fur/Wool result. Its
      // placement must not be repeated in the regular variety classes.
      if (!isFurOrWool) {
        final sectionName = breedResultsDetailTopSectionName(
          row,
          groupByBreed: groupByBreed,
        );
        regularByVariety.putIfAbsent(sectionName, () => []);
        regularByVariety[sectionName]!.add(row);
      }
    }

    final sections = <VarietySection>[];

    final regularVarietyNames = regularByVariety.keys.toList();
    for (final varietyName in regularVarietyNames) {
      sections.add(
        VarietySection(
          varietyName: varietyName,
          recognitionEligible: regularByVariety[varietyName]!.any(
            (row) => !isRecognitionRestricted(row),
          ),
          awards: varietyAwardMap[varietyName] ?? const [],
          sexSections: _buildSexSections(
            regularByVariety[varietyName]!,
            sweepstakesPoints,
            awardOnlyPoints: groupByBreed,
          ),
        ),
      );
    }

    final furCategories = furByCategory.keys.toList()
      ..sort(compareBreedResultsDetailSectionNames);

    for (final category in furCategories) {
      sections.add(
        VarietySection(
          varietyName: category,
          awards: const [],
          sexSections: _buildSexSections(
            furByCategory[category]!,
            sweepstakesPoints,
            awardOnlyPoints: groupByBreed,
          ),
        ),
      );
    }

    return sections;
  }

  List<SexSection> _buildSexSections(
    List<Map<String, dynamic>> rows,
    _SweepstakesPointsLookup sweepstakesPoints, {
    required bool awardOnlyPoints,
  }) {
    final furRows = rows.where(_isFurOrWoolRow).toList();
    final regularRows = rows.where((row) => !_isFurOrWoolRow(row)).toList();
    final sections = <SexSection>[];

    if (regularRows.isNotEmpty) {
      final bySex = <String, List<Map<String, dynamic>>>{};

      for (final row in regularRows) {
        final sexLabel = _deriveSexLabel(row);
        bySex.putIfAbsent(sexLabel, () => []);
        bySex[sexLabel]!.add(row);
      }

      final sexLabels = bySex.keys.toList()
        ..sort((a, b) {
          final cmp = _sexSort(a).compareTo(_sexSort(b));
          return cmp != 0 ? cmp : a.compareTo(b);
        });

      sections.addAll(
        sexLabels.map((sexLabel) {
          return SexSection(
            sexLabel: sexLabel,
            classes: _buildClasses(
              bySex[sexLabel]!,
              sweepstakesPoints,
              awardOnlyPoints: awardOnlyPoints,
            ),
          );
        }),
      );
    }

    if (furRows.isNotEmpty) {
      sections.add(
        SexSection(
          sexLabel: '',
          classes: [
            _buildFlatFurClass(
              furRows,
              sweepstakesPoints,
              awardOnlyPoints: awardOnlyPoints,
            ),
          ],
        ),
      );
    }

    return sections;
  }

  ClassSection _buildFlatFurClass(
    List<Map<String, dynamic>> rows,
    _SweepstakesPointsLookup sweepstakesPoints, {
    required bool awardOnlyPoints,
  }) {
    final sortedRows = [...rows]
      ..sort((a, b) {
        final aPlace = _furPlacementNumber(a);
        final bPlace = _furPlacementNumber(b);
        final cmp = aPlace.compareTo(bPlace);
        if (cmp != 0) return cmp;
        return _safe(
          a['exhibitor_label'],
        ).compareTo(_safe(b['exhibitor_label']));
      });

    final rowsOut = sortedRows
        .where((row) {
          final placeNum = _furPlacementNumber(row);
          return placeNum >= 1 &&
              placeNum <= 5 &&
              !_isAttendanceDisqualification(row);
        })
        .map((row) {
          final placeNum = _furPlacementNumber(row);
          return ClassEntry(
            place: placeNum.toString(),
            animal: _animalLabel(row),
            exhibitorName: _safe(row['exhibitor_label']),
            sex: '',
            variety: _furWoolCategoryLabel(row),
            pointsCategory: _furWoolCategoryLabel(row),
            isFurOrWool: true,
            pointsEarned: awardOnlyPoints
                ? 0
                : _pointsForRow(
                    row,
                    sweepstakesPoints,
                    placement: placeNum.toString(),
                  ),
          );
        })
        .toList();

    final judgedRows = rows.where(_countsTowardReportedClass).toList();

    return ClassSection(
      className: '',
      entryCount: rows.length,
      placedCount: rowsOut.length,
      animalsJudged: judgedRows.length,
      exhibitorsJudged: judgedRows
          .map((row) => _safe(row['exhibitor_id']))
          .where((id) => id.isNotEmpty)
          .toSet()
          .length,
      rows: rowsOut,
      disqualifications: _classDisqualifications(sortedRows),
    );
  }

  List<ClassSection> _buildClasses(
    List<Map<String, dynamic>> rows,
    _SweepstakesPointsLookup sweepstakesPoints, {
    required bool awardOnlyPoints,
  }) {
    final byClass = <String, List<Map<String, dynamic>>>{};

    for (final row in rows) {
      final className = _normalizeClassName(
        _safe(row['class_name'], fallback: 'Unspecified Class'),
      );
      byClass.putIfAbsent(className, () => []);
      byClass[className]!.add(row);
    }

    final classNames = byClass.keys.toList()
      ..sort((a, b) {
        final aSort = _classSort(a);
        final bSort = _classSort(b);
        final cmp = aSort.compareTo(bSort);
        return cmp != 0 ? cmp : a.compareTo(b);
      });

    return classNames.map((className) {
      final classRows = byClass[className]!;
      final sortedRows = [...classRows]
        ..sort((a, b) {
          final aPlace = _placementNumber(a['placement']);
          final bPlace = _placementNumber(b['placement']);
          final cmp = aPlace.compareTo(bPlace);
          if (cmp != 0) return cmp;
          return _safe(
            a['exhibitor_label'],
          ).compareTo(_safe(b['exhibitor_label']));
        });

      final rowsOut = sortedRows
          .where((r) {
            final placeNum = _placementNumber(r['placement']);
            return placeNum >= 1 &&
                placeNum <= 5 &&
                !_isAttendanceDisqualification(r);
          })
          .map((r) {
            final placeNum = _placementNumber(r['placement']);

            return ClassEntry(
              place: placeNum.toString(),
              animal: _animalLabel(r),
              exhibitorName: _safe(r['exhibitor_label']),
              sex: _safe(r['sex']),
              variety: _displayVarietyName(r),
              pointsCategory: _isFurOrWoolRow(r)
                  ? _furWoolCategoryLabel(r)
                  : '',
              isFurOrWool: _isFurOrWoolRow(r),
              pointsEarned: awardOnlyPoints
                  ? 0
                  : _pointsForRow(
                      r,
                      sweepstakesPoints,
                      placement: placeNum.toString(),
                    ),
            );
          })
          .toList();

      final judgedRows = classRows.where(_countsTowardReportedClass).toList();
      final animalsJudged = judgedRows.length;
      final exhibitorsJudged = judgedRows
          .map((r) => _safe(r['exhibitor_id']))
          .where((e) => e.isNotEmpty)
          .toSet()
          .length;

      return ClassSection(
        className: className,
        entryCount: classRows.length,
        placedCount: rowsOut.length,
        animalsJudged: animalsJudged,
        exhibitorsJudged: exhibitorsJudged,
        rows: rowsOut,
        disqualifications: _classDisqualifications(sortedRows),
      );
    }).toList();
  }

  BreedAward _mapAwardRow(
    Map<String, dynamic> row,
    Map<String, _JudgedCount> counts,
    List<Map<String, dynamic>> resultRows,
    _SweepstakesPointsLookup sweepstakesPoints,
  ) {
    final rawAwardCode = _safe(row['award_code']);
    final award = _normalizeAwardLabel(rawAwardCode);
    final winnerRow = _findWinnerResultRow(row, resultRows);

    final variety = _firstNonEmpty([
      _safe(row['variety_name']),
      _safe(row['variety']),
      _safe(winnerRow?['variety_name']),
      _safe(winnerRow?['variety']),
    ]);

    final groupName = _firstNonEmpty([
      _safe(row['group_name']),
      _safe(row['group']),
      _safe(winnerRow?['group_name']),
      _safe(winnerRow?['group']),
    ]);

    final className = _firstNonEmpty([
      _safe(row['class_name']),
      _safe(winnerRow?['class_name']),
    ]);

    final breedName = _firstNonEmpty([
      _safe(row['breed_name']),
      _safe(row['breed']),
      _safe(winnerRow?['breed_name']),
      _safe(winnerRow?['breed']),
    ]);

    final sex = _firstNonEmpty([_safe(row['sex']), _safe(winnerRow?['sex'])]);

    final isFurOrWool =
        _isFurOrWoolRow(row) ||
        (winnerRow != null && _isFurOrWoolRow(winnerRow));
    final pointsCategory = isFurOrWool
        ? _firstNonEmpty([
            _furWoolCategoryLabel(row),
            if (winnerRow != null) _furWoolCategoryLabel(winnerRow),
          ])
        : '';

    final animalLabel = _firstNonEmpty([
      _animalLabel(row),
      if (winnerRow != null) _animalLabel(winnerRow),
    ]);

    final count = _countForAward(
      rawAwardCode,
      breedName,
      variety,
      groupName,
      className,
      sex,
      counts,
    );

    return BreedAward(
      groupSortOrder: _sortMetadataValue(winnerRow?['group_sort_order']),
      varietySortOrder: _sortMetadataValue(winnerRow?['variety_sort_order']),
      award: award,
      animal: animalLabel,
      breedName: breedName,
      groupName: groupName,
      className: className,
      exhibitorName: _safe(row['exhibitor_label']),
      sex: sex,
      variety: variety,
      pointsCategory: pointsCategory,
      isFurOrWool: isFurOrWool,
      animalsJudged: count.animals,
      exhibitorsJudged: count.exhibitors,
      pointsEarned: _pointsForRow(
        row,
        sweepstakesPoints,
        fallback: winnerRow,
        awardCode: rawAwardCode,
      ),
    );
  }

  Map<String, _JudgedCount> _buildAwardCounts(
    List<Map<String, dynamic>> rows, {
    List<Map<String, dynamic>> overallRows = const [],
  }) {
    _JudgedCount countFor(Iterable<Map<String, dynamic>> source) {
      final judged = source
          .where(breedResultsDetailIsCountableJudgedEntry)
          .toList();
      return _JudgedCount(
        animals: judged.length,
        exhibitors: judged
            .map((r) => _safe(r['exhibitor_id']))
            .where((e) => e.isNotEmpty)
            .toSet()
            .length,
      );
    }

    final regularRows = rows.where((row) => !_isFurOrWoolRow(row)).toList();
    final regularOverallRows = overallRows
        .where((row) => !_isFurOrWoolRow(row))
        .toList();
    final counts = <String, _JudgedCount>{};
    final recognizedRows = regularRows.where(
      breedResultsDetailIsSweepstakesCountable,
    );
    counts['BREED'] = countFor(recognizedRows);
    counts[_czechFrostyJudgedCount] = countFor(
      recognizedRows.where(
        (row) =>
            _firstNonEmpty([
              _safe(row['breed_name']),
              _safe(row['breed']),
            ]).toLowerCase() ==
            _czechFrostyBreed,
      ),
    );
    for (final age in const ['junior', 'intermediate', 'senior']) {
      counts['BREED_AGE::$age'] = countFor(
        recognizedRows.where(
          (row) => _breedAgeKey(_safe(row['class_name'])) == age,
        ),
      );
    }
    if (regularOverallRows.isNotEmpty) {
      counts['OVERALL'] = countFor(
        regularOverallRows.where(breedResultsDetailIsSweepstakesCountable),
      );
    } else {
      counts['OVERALL'] = counts['BREED'] ?? const _JudgedCount();
    }

    final sexes = regularRows
        .map((r) => _sexKey(_safe(r['sex'])))
        .where((s) => s.isNotEmpty)
        .toSet();

    for (final sex in sexes) {
      final sexRows = recognizedRows.where(
        (r) => _sexKey(_safe(r['sex'])) == sex,
      );
      counts['BREED_SEX::$sex'] = countFor(sexRows);
    }

    final varieties = regularRows
        .map((r) => _safe(r['variety_name']))
        .where((v) => v.isNotEmpty)
        .toSet();

    for (final variety in varieties) {
      final varietyRows = regularRows.where(
        (r) => _safe(r['variety_name']) == variety,
      );
      counts['VARIETY::$variety'] = countFor(varietyRows);

      final varietySexes = varietyRows
          .map((r) => _sexKey(_safe(r['sex'])))
          .where((s) => s.isNotEmpty)
          .toSet();

      for (final sex in varietySexes) {
        final varietySexRows = varietyRows.where(
          (r) => _sexKey(_safe(r['sex'])) == sex,
        );
        counts['VARIETY_SEX::$variety::$sex'] = countFor(varietySexRows);
      }
    }

    final groups = regularRows
        .map((r) => _safe(r['group_name']))
        .where((g) => g.isNotEmpty)
        .toSet();

    for (final group in groups) {
      final groupRows = regularRows.where(
        (r) => _safe(r['group_name']) == group,
      );
      counts['GROUP::$group'] = countFor(groupRows);

      final groupSexes = groupRows
          .map((r) => _sexKey(_safe(r['sex'])))
          .where((s) => s.isNotEmpty)
          .toSet();

      for (final sex in groupSexes) {
        final groupSexRows = groupRows.where(
          (r) => _sexKey(_safe(r['sex'])) == sex,
        );
        counts['GROUP_SEX::$group::$sex'] = countFor(groupSexRows);
      }
    }

    return counts;
  }

  _JudgedCount _countForAward(
    String award,
    String breedName,
    String variety,
    String groupName,
    String className,
    String sex,
    Map<String, _JudgedCount> counts,
  ) {
    final upper = _awardCodeKey(award);
    final sexKey = _sexKey(sex);

    if (breedName.trim().toLowerCase() == _czechFrostyBreed &&
        const {'BOB', 'BOSB', 'BOS'}.contains(upper)) {
      return counts[_czechFrostyJudgedCount] ?? const _JudgedCount();
    }

    if (upper == 'BIS' ||
        upper == 'RIS' ||
        upper == 'RBIS' ||
        upper == 'B4C' ||
        upper == 'B6C') {
      return counts['OVERALL'] ?? counts['BREED'] ?? const _JudgedCount();
    }

    if (upper == 'BOSB' || upper == 'BOS') {
      if (sexKey.isNotEmpty) {
        return counts['BREED_SEX::$sexKey'] ?? const _JudgedCount();
      }
      return counts['BREED'] ?? const _JudgedCount();
    }

    if (upper == 'BOB') {
      return counts['BREED'] ?? const _JudgedCount();
    }

    if (upper == 'BJB') {
      return counts['BREED_AGE::junior'] ?? const _JudgedCount();
    }

    if (upper == 'BIB') {
      return counts['BREED_AGE::intermediate'] ?? const _JudgedCount();
    }

    if (upper == 'BSB') {
      return counts['BREED_AGE::senior'] ?? const _JudgedCount();
    }

    if (upper == 'BOSG') {
      if (groupName.isNotEmpty && sexKey.isNotEmpty) {
        return counts['GROUP_SEX::$groupName::$sexKey'] ?? const _JudgedCount();
      }
      if (variety.isNotEmpty && sexKey.isNotEmpty) {
        return counts['VARIETY_SEX::$variety::$sexKey'] ?? const _JudgedCount();
      }
      if (groupName.isNotEmpty) {
        return counts['GROUP::$groupName'] ?? const _JudgedCount();
      }
      if (variety.isNotEmpty) {
        return counts['VARIETY::$variety'] ?? const _JudgedCount();
      }
      return counts['BREED'] ?? const _JudgedCount();
    }

    if (upper == 'BOG') {
      if (groupName.isNotEmpty) {
        return counts['GROUP::$groupName'] ?? const _JudgedCount();
      }
      if (variety.isNotEmpty) {
        return counts['VARIETY::$variety'] ?? const _JudgedCount();
      }
      return counts['BREED'] ?? const _JudgedCount();
    }

    if (upper == 'BOSV') {
      if (sexKey.isNotEmpty) {
        return counts['VARIETY_SEX::$variety::$sexKey'] ?? const _JudgedCount();
      }
      return counts['VARIETY::$variety'] ?? const _JudgedCount();
    }

    if (upper == 'BOV') {
      return counts['VARIETY::$variety'] ?? const _JudgedCount();
    }

    return counts['BREED'] ?? const _JudgedCount();
  }

  Future<String> _loadArbaSanctionNumber({
    required String showId,
    required String scope,
    required String showLetter,
  }) async {
    final sectionQuery = repo.supabase
        .from('show_sections')
        .select('id')
        .eq('show_id', showId)
        .eq('kind', scope.toLowerCase());

    final sectionResponse = showLetter == 'ALL'
        ? await sectionQuery.limit(1).maybeSingle()
        : await sectionQuery.eq('letter', showLetter).maybeSingle();

    final sectionId = sectionResponse == null
        ? ''
        : (Map<String, dynamic>.from(sectionResponse)['id'] ?? '').toString();

    var query = repo.supabase
        .from('show_sanctions')
        .select('sanction_number')
        .eq('show_id', showId)
        .eq('sanctioning_body', 'ARBA');

    if (sectionId.isNotEmpty) {
      query = query.eq('section_id', sectionId);
    }

    final response = await query.limit(1).maybeSingle();
    if (response == null) return '';

    return (Map<String, dynamic>.from(response)['sanction_number'] ?? '')
        .toString()
        .trim();
  }

  Future<String> _loadBreedSanctionNumber({
    required String showId,
    required String breedName,
    required String clubName,
    required String scope,
    required String showLetter,
  }) async {
    final sectionQuery = repo.supabase
        .from('show_sections')
        .select('id')
        .eq('show_id', showId)
        .eq('kind', scope.toLowerCase());

    final sectionResponse = showLetter == 'ALL'
        ? await sectionQuery.limit(1).maybeSingle()
        : await sectionQuery.eq('letter', showLetter).maybeSingle();

    final sectionId = sectionResponse == null
        ? ''
        : (Map<String, dynamic>.from(sectionResponse)['id'] ?? '').toString();

    var query = repo.supabase
        .from('show_sanctions')
        .select('sanction_number')
        .eq('show_id', showId)
        .ilike('breed_name', breedName)
        .neq('sanctioning_body', 'ARBA');

    if (clubName.isNotEmpty) {
      query = query.ilike('club_name', clubName);
    }

    if (sectionId.isNotEmpty) {
      query = query.eq('section_id', sectionId);
    }

    final response = await query.limit(1).maybeSingle();
    if (response == null) return '';

    return (Map<String, dynamic>.from(response)['sanction_number'] ?? '')
        .toString()
        .trim();
  }

  Future<_ShowHeader> _loadShowHeader(String showId) async {
    final showResponse = await repo.supabase
        .from('shows')
        .select('club_id, location_name')
        .eq('id', showId)
        .maybeSingle();

    if (showResponse == null) return const _ShowHeader();

    final show = Map<String, dynamic>.from(showResponse);
    final clubId = _safe(show['club_id']);
    String hostClubName = '';

    if (clubId.isNotEmpty) {
      final clubResponse = await repo.supabase
          .from('clubs')
          .select('name')
          .eq('id', clubId)
          .maybeSingle();

      if (clubResponse != null) {
        hostClubName = _safe(Map<String, dynamic>.from(clubResponse)['name']);
      }
    }

    final arbaDetailsResponse = await repo.supabase
        .from('show_arba_report_details')
        .select('secretary_name, secretary_email, secretary_phone')
        .eq('show_id', showId)
        .maybeSingle();

    final arbaDetails = arbaDetailsResponse == null
        ? <String, dynamic>{}
        : Map<String, dynamic>.from(arbaDetailsResponse);

    return _ShowHeader(
      hostClubName: hostClubName,
      showLocation: _safe(show['location_name']),
      secretaryName: _safe(arbaDetails['secretary_name']),
      secretaryEmail: _safe(arbaDetails['secretary_email']),
      secretaryPhone: _safe(arbaDetails['secretary_phone']),
    );
  }

  String _deriveJudgeName(List<Map<String, dynamic>> rows) {
    for (final row in rows) {
      final judge = _safe(row['judge_name']);
      if (judge.isNotEmpty) return judge;
    }
    return '';
  }

  bool _isBreedAward(Object? code) {
    final c = _awardCodeKey(_safe(code));
    return const {
      'BIS',
      'RIS',
      'RBIS',
      'HM',
      'B4C',
      'B6C',
      'BOB',
      'BOSB',
      'BOS',
      'BOG',
      'BOSG',
      'BOV',
      'BOSV',
      'BJB',
      'BIB',
      'BSB',
    }.contains(c);
  }

  bool _isVarietyAward(Object? code) {
    final c = _awardCodeKey(_safe(code));
    return const {'BOV', 'BOSV', 'BJV', 'BIV', 'BSV'}.contains(c);
  }

  String _normalizeAwardLabel(String code) {
    final c = _awardCodeKey(code);

    switch (c) {
      case 'BOS':
        return 'BOSB';
      case 'RBIS':
        return 'RIS';
      default:
        return cavyAwardLabels[c] ?? c;
    }
  }

  String _deriveSexLabel(Map<String, dynamic> row) {
    return breedResultsDetailSexLabel(row);
  }

  int _sexSort(String sexLabel) {
    switch (sexLabel) {
      case 'Bucks':
        return 10;
      case 'Does':
        return 20;
      case 'Boars':
        return 10;
      case 'Sows':
        return 20;
      default:
        return 99;
    }
  }

  String _normalizeClassName(String raw) {
    return normalizeBreedResultsDetailClassName(raw);
  }

  int _classSort(String className) {
    switch (className) {
      case 'Sr Bucks':
        return 10;
      case 'Sr Does':
        return 20;
      case 'Int Bucks':
        return 30;
      case 'Int Does':
        return 40;
      case 'Jr Bucks':
        return 50;
      case 'Jr Does':
        return 60;
      case 'Sr Boars':
        return 10;
      case 'Sr Sows':
        return 20;
      case 'Int Boars':
        return 30;
      case 'Int Sows':
        return 40;
      case 'Jr Boars':
        return 50;
      case 'Jr Sows':
        return 60;
      default:
        return 999;
    }
  }

  int _furPlacementNumber(Map<String, dynamic> row) {
    final furPlacement = _placementNumber(row['fur_placement']);
    if (furPlacement != 999) return furPlacement;
    final entryFurPlacement = _placementNumber(row['entry_fur_placement']);
    if (entryFurPlacement != 999) return entryFurPlacement;
    return _placementNumber(row['placement']);
  }

  int _placementNumber(Object? value) {
    final text = _safe(value);
    return int.tryParse(text) ?? 999;
  }

  String _animalLabel(Map<String, dynamic> row) {
    final tattoo = _safe(row['tattoo']);
    final animal = _safe(row['animal_label']).isNotEmpty
        ? _safe(row['animal_label'])
        : _safe(row['tattoo']);
    if (animal.isNotEmpty) return animal;
    if (tattoo.isNotEmpty) return tattoo;
    return 'Animal';
  }

  String _sexKey(String sex) {
    final s = sex.toLowerCase().trim();
    if (s.contains('buck') || s == 'b') return 'buck';
    if (s.contains('doe') || s == 'd') return 'doe';
    if (s.contains('boar') || s == 'male' || s == 'm') return 'boar';
    if (s.contains('sow') || s == 'female' || s == 'f') return 'sow';
    return s;
  }

  Map<String, dynamic>? _findWinnerResultRow(
    Map<String, dynamic> awardRow,
    List<Map<String, dynamic>> resultRows,
  ) {
    final awardEntryId = _safe(awardRow['entry_id']);
    if (awardEntryId.isNotEmpty) {
      for (final row in resultRows) {
        if (_safe(row['entry_id']) == awardEntryId) return row;
      }
    }

    final awardAnimalId = _safe(awardRow['animal_id']);
    if (awardAnimalId.isNotEmpty) {
      for (final row in resultRows) {
        if (_safe(row['animal_id']) == awardAnimalId) return row;
      }
    }

    final awardTattoo = _safe(awardRow['tattoo']).toLowerCase();
    if (awardTattoo.isNotEmpty) {
      for (final row in resultRows) {
        if (_safe(row['tattoo']).toLowerCase() == awardTattoo) return row;
      }
    }

    final awardAnimalLabel = _safe(awardRow['animal_label']).toLowerCase();
    if (awardAnimalLabel.isNotEmpty) {
      for (final row in resultRows) {
        if (_animalLabel(row).toLowerCase() == awardAnimalLabel) return row;
      }
    }

    return null;
  }

  String _firstNonEmpty(List<String> values) {
    for (final value in values) {
      final trimmed = value.trim();
      if (trimmed.isNotEmpty) return trimmed;
    }
    return '';
  }

  String _awardCodeKey(String award) {
    final c = award.toUpperCase().trim();

    if (c == 'BEST IN SHOW') return 'BIS';

    if (c == 'RESERVE IN SHOW') return 'RIS';

    if (c == '1RIS') return 'RIS';
    if (c == '1ST RIS') return 'RIS';
    if (c == 'FIRST RIS') return 'RIS';
    if (c == '1ST RESERVE IN SHOW') return 'RIS';
    if (c == 'FIRST RESERVE IN SHOW') return 'RIS';

    if (c == '2RIS') return '2RIS';
    if (c == '2ND RIS') return '2RIS';
    if (c == 'SECOND RIS') return '2RIS';
    if (c == '2ND RESERVE IN SHOW') return '2RIS';
    if (c == 'SECOND RESERVE IN SHOW') return '2RIS';

    if (c == 'RESERVE BEST IN SHOW') return 'RBIS';
    if (c == 'RESERVE OF SHOW') return 'RIS';
    if (c == 'BEST 4 CLASS') return 'B4C';
    if (c == 'BEST 4-CLASS') return 'B4C';
    if (c == 'BEST FOUR CLASS') return 'B4C';
    if (c == 'BEST 6 CLASS') return 'B6C';
    if (c == 'BEST 6-CLASS') return 'B6C';
    if (c == 'BEST SIX CLASS') return 'B6C';
    if (c == 'HONORABLE MENTION') return 'HM';
    if (c == 'BEST OF BREED') return 'BOB';
    if (c == 'BEST OPPOSITE SEX OF BREED') return 'BOSB';
    if (c == 'BEST OPPOSITE OF BREED') return 'BOSB';
    if (c == 'BEST OF GROUP') return 'BOG';
    if (c == 'BEST OPPOSITE SEX OF GROUP') return 'BOSG';
    if (c == 'BEST OPPOSITE OF GROUP') return 'BOSG';
    if (c == 'BEST OF VARIETY') return 'BOV';
    if (c == 'BEST OPPOSITE SEX OF VARIETY') return 'BOSV';
    if (c == 'BEST OPPOSITE OF VARIETY') return 'BOSV';
    if (c == 'BEST JUNIOR BREED' || c == 'BEST JUNIOR OF BREED') {
      return 'BJB';
    }
    if (c == 'BEST INTERMEDIATE BREED' || c == 'BEST INTERMEDIATE OF BREED') {
      return 'BIB';
    }
    if (c == 'BEST SENIOR BREED' || c == 'BEST SENIOR OF BREED') {
      return 'BSB';
    }

    return c;
  }

  Future<List<Map<String, dynamic>>> _loadOverallAwardRows({
    required String showId,
    required String scope,
    required String showLetter,
  }) async {
    final sectionQuery = repo.supabase
        .from('show_sections')
        .select('id')
        .eq('show_id', showId)
        .eq('is_enabled', true)
        .eq('kind', scope.toLowerCase());

    final sectionResponse = showLetter == 'ALL'
        ? await sectionQuery
        : await sectionQuery.eq('letter', showLetter);

    final sectionRows = (sectionResponse as List)
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();

    final allAwards = <Map<String, dynamic>>[];

    for (final section in sectionRows) {
      final sectionId = _safe(section['id']);
      if (sectionId.isEmpty) continue;

      final response = await readAllReportPages(
        (from, to) => repo.supabase
            .from('entry_awards')
            .select('''
            award_code,
            entry_id,
            entries!entry_awards_entry_id_fkey!inner(
              id,
              animal_id,
              species,
              section_id,
              tattoo,
              breed,
              variety,
              fur_variety,
              is_fur,
              class_name,
              sex,
              exhibitor_id,
              exhibitors!entries_exhibitor_id_fkey(first_name, last_name)
            )
          ''')
            .eq('show_id', showId)
            .eq('entries.section_id', sectionId)
            .order('id', ascending: true)
            .range(from, to),
      );

      for (final raw in response as List) {
        final award = Map<String, dynamic>.from(raw as Map);
        final entryRaw = award['entries'];
        final entry = entryRaw is Map
            ? Map<String, dynamic>.from(entryRaw)
            : <String, dynamic>{};
        final exhibitorRaw = entry['exhibitors'];
        final exhibitor = exhibitorRaw is Map
            ? Map<String, dynamic>.from(exhibitorRaw)
            : <String, dynamic>{};
        final exhibitorName = [
          _safe(exhibitor['first_name']),
          _safe(exhibitor['last_name']),
        ].where((x) => x.isNotEmpty).join(' ');

        allAwards.add({
          ...award,
          'entry_id': _safe(award['entry_id']),
          'animal_id': _safe(entry['animal_id']),
          'species': _safe(entry['species']),
          'tattoo': _safe(entry['tattoo']),
          'animal_label': _safe(entry['tattoo']),
          'breed_name': _safe(entry['breed']),
          'breed': _safe(entry['breed']),
          'variety_name': _safe(entry['variety']),
          'variety': _safe(entry['variety']),
          'fur_variety': _safe(entry['fur_variety']),
          'is_fur': entry['is_fur'],
          'class_name': _safe(entry['class_name']),
          'sex': _safe(entry['sex']),
          'exhibitor_id': _safe(entry['exhibitor_id']),
          'exhibitor_label': exhibitorName,
        });
      }
    }

    return allAwards;
  }

  List<Map<String, dynamic>> _mergeBreedRowsWithRelatedPointsRows({
    required List<Map<String, dynamic>> breedRows,
    required List<Map<String, dynamic>> overallRows,
    required String breedName,
  }) {
    final targetBreed = breedName.toLowerCase().trim();
    final merged = <Map<String, dynamic>>[];
    final seen = <String>{};

    void addRow(Map<String, dynamic> row) {
      final key = _resultRowKey(row);
      if (seen.add(key)) merged.add(row);
    }

    for (final row in breedRows) {
      addRow(row);
    }

    for (final row in overallRows) {
      final rowBreed = _firstNonEmpty([
        _safe(row['breed_name']),
        _safe(row['breed']),
      ]).toLowerCase().trim();
      if (rowBreed != targetBreed) continue;
      if (!_isPointsCategoryPlacementRow(row)) continue;
      addRow(row);
    }

    return merged;
  }

  bool _isFurOrWoolRow(Map<String, dynamic> row) {
    return breedResultsDetailIsFurOrWoolRow(row);
  }

  bool _isPointsCategoryPlacementRow(Map<String, dynamic> row) {
    if (_pointsCategoryLabel(row).isNotEmpty) return true;
    if (_isFurOrWoolRow(row)) return true;

    final rowType = _firstNonEmpty([
      _safe(row['row_type']),
      _safe(row['result_row_type']),
      _safe(row['line_type']),
    ]).toLowerCase();

    return rowType.contains('fur') || rowType.contains('wool');
  }

  Future<List<Map<String, dynamic>>> _loadOverallResultRows({
    required String showId,
    required String scope,
    required String showLetter,
  }) async {
    final sectionQuery = repo.supabase
        .from('show_sections')
        .select('id')
        .eq('show_id', showId)
        .eq('is_enabled', true)
        .eq('kind', scope.toLowerCase());

    final sectionResponse = showLetter == 'ALL'
        ? await sectionQuery
        : await sectionQuery.eq('letter', showLetter);

    final sectionRows = (sectionResponse as List)
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();

    final allRows = <Map<String, dynamic>>[];
    for (final section in sectionRows) {
      final sectionId = _safe(section['id']);
      if (sectionId.isEmpty) continue;

      final response = await loadReportRpcRows(
        repo.supabase,
        'report_results_entry_rows',
        params: {
          'p_show_id': showId,
          'p_section_id': sectionId,
          'p_show_letter': showLetter,
        },
      );

      allRows.addAll(
        (response as List).map((e) => Map<String, dynamic>.from(e as Map)),
      );
    }

    return allRows;
  }

  List<Map<String, dynamic>> _filterRowsBySpecies(
    List<Map<String, dynamic>> rows,
    String species,
  ) {
    if (species.isEmpty) return rows;
    return rows
        .where((row) => breedResultsDetailRowMatchesSpecies(row, species))
        .toList();
  }

  List<Map<String, dynamic>> _mergeResultRows(
    List<Map<String, dynamic>> breedRows,
    List<Map<String, dynamic>> overallRows,
  ) {
    final merged = <Map<String, dynamic>>[];
    final seen = <String>{};

    void addRows(List<Map<String, dynamic>> source) {
      for (final row in source) {
        final key = _resultRowKey(row);
        if (seen.add(key)) merged.add(row);
      }
    }

    addRows(breedRows);
    addRows(overallRows);
    return merged;
  }

  Future<_SweepstakesPointsLookup> _loadSweepstakesPointsLookup(
    String showId,
    List<String> entryIds,
  ) async {
    final uniqueEntryIds = entryIds
        .map((id) => id.trim())
        .where((id) => id.isNotEmpty)
        .toSet()
        .toList();

    if (uniqueEntryIds.isEmpty) return const _SweepstakesPointsLookup();

    final rowsOut = <Map<String, dynamic>>[];

    for (var i = 0; i < uniqueEntryIds.length; i += 100) {
      final chunk = uniqueEntryIds.skip(i).take(100).toList();
      final rows = await readAllReportPages(
        (from, to) => repo.supabase
            .from('sweepstakes_entry_results')
            .select()
            .eq('show_id', showId)
            .inFilter('entry_id', chunk)
            .order('id', ascending: true)
            .range(from, to),
      );

      rowsOut.addAll(
        (rows as List).map((e) => Map<String, dynamic>.from(e as Map)),
      );
    }

    return _SweepstakesPointsLookup(rowsOut);
  }

  double _pointsForRow(
    Map<String, dynamic> row,
    _SweepstakesPointsLookup sweepstakesPoints, {
    Map<String, dynamic>? fallback,
    String awardCode = '',
    String placement = '',
    String? preferredAwardCode,
  }) {
    final directPoints = _inlinePoints(row);
    if (directPoints != 0) return directPoints;

    final preferredPoints =
        preferredAwardCode == null || preferredAwardCode.trim().isEmpty
        ? null
        : sweepstakesPoints.pointsFor(row, awardCode: preferredAwardCode);
    if (preferredPoints != null) return preferredPoints;

    final points = sweepstakesPoints.pointsFor(
      row,
      awardCode: awardCode,
      placement: placement,
    );
    if (points != null) return points;

    if (fallback != null) {
      final fallbackPoints = sweepstakesPoints.pointsFor(
        fallback,
        awardCode: awardCode,
        placement: placement,
      );
      if (fallbackPoints != null) return fallbackPoints;
    }

    return 0;
  }

  double _inlinePoints(Map<String, dynamic> row) => _toDouble(
    _firstNonEmpty([
      _safe(row['points']),
      _safe(row['sweepstakes_points']),
      _safe(row['points_earned']),
      _safe(row['total_points']),
    ]),
  );

  double _toDouble(dynamic value) {
    if (value is num) return value.toDouble();
    return double.tryParse((value ?? '').toString().trim()) ?? 0;
  }

  String _resultRowKey(Map<String, dynamic> row) {
    final entryId = _safe(row['entry_id']);
    final lineType = _firstNonEmpty([
      _safe(row['row_type']),
      _safe(row['result_row_type']),
      _safe(row['line_type']),
      if (_bool(row['is_fur']) || _bool(row['entry_is_fur'])) 'fur',
      _safe(row['fur_variety']),
      _safe(row['entry_fur_variety']),
      _pointsCategoryLabel(row),
    ]).toLowerCase();

    if (entryId.isNotEmpty) {
      return 'entry::$entryId::$lineType';
    }

    return [
      'fallback',
      _safe(row['animal_id']).toLowerCase(),
      _safe(row['tattoo']).toLowerCase(),
      _firstNonEmpty([
        _safe(row['breed_name']),
        _safe(row['breed']),
      ]).toLowerCase(),
      _displayVarietyName(row).toLowerCase(),
      _safe(row['class_name']).toLowerCase(),
      _safe(row['sex']).toLowerCase(),
      lineType,
    ].join('::');
  }

  String _displayVarietyName(Map<String, dynamic> row) {
    final furVariety = _firstNonEmpty([
      _safe(row['fur_variety']),
      _safe(row['entry_fur_variety']),
    ]);
    if (furVariety.isNotEmpty) return furVariety;

    return _firstNonEmpty([_safe(row['variety_name']), _safe(row['variety'])]);
  }

  String _pointsCategoryLabel(Map<String, dynamic> row) {
    final explicit = _firstNonEmpty([
      _safe(row['points_category']),
      _safe(row['pointsCategory']),
      _safe(row['points_category_name']),
      _safe(row['sweepstakes_category']),
    ]);
    if (explicit.isNotEmpty) return _normalizePointsCategory(explicit);

    final furVariety = _firstNonEmpty([
      _safe(row['fur_variety']),
      _safe(row['entry_fur_variety']),
    ]);
    if (furVariety.isNotEmpty) return _normalizePointsCategory(furVariety);

    final variety = _firstNonEmpty([
      _safe(row['variety_name']),
      _safe(row['variety']),
    ]);
    return _normalizePointsCategory(variety);
  }

  /// Fur/Wool entries are always classified as White or Colored. Older entries
  /// may not have saved that selection; in that case, derive it from the
  /// rabbit's actual variety. A White variety belongs in White and every other
  /// color (Black, Brown, Blue, etc.) belongs in Colored.
  String _furWoolCategoryLabel(Map<String, dynamic> row) {
    final breed = _firstNonEmpty([
      _safe(row['breed_name']),
      _safe(row['breed']),
    ]).toLowerCase();
    // Himalayan fur is a white-fur competition regardless of the rabbit's
    // coat variety or any legacy entry category saved on the record.
    if (breed == 'himalayan') return 'White';

    final raw = _firstNonEmpty([
      _safe(row['points_category']),
      _safe(row['pointsCategory']),
      _safe(row['points_category_name']),
      _safe(row['sweepstakes_category']),
      _safe(row['fur_variety']),
      _safe(row['entry_fur_variety']),
      _safe(row['variety_name']),
      _safe(row['variety']),
    ]);
    if (raw.isEmpty) return '';

    final normalized = _normalizePointsCategory(raw);
    return normalized.isEmpty ? 'Colored' : normalized;
  }

  String _normalizePointsCategory(String raw) {
    final value = raw.trim();
    if (value.isEmpty) return '';

    final normalized = value
        .toLowerCase()
        .replaceAll('-', ' ')
        .replaceAll('_', ' ')
        .trim();

    if (normalized.contains('white')) return 'White';
    if (normalized.contains('colored') || normalized.contains('colour')) {
      return 'Colored';
    }
    if (normalized.contains('color') && !normalized.contains('white')) {
      return 'Colored';
    }

    return '';
  }

  String _breedAgeKey(String className) {
    final normalized = className.trim().toLowerCase();
    if (normalized.contains('senior')) return 'senior';
    if (normalized.contains('intermediate')) return 'intermediate';
    if (normalized.contains('junior') && !normalized.contains('pre')) {
      return 'junior';
    }
    return '';
  }

  String _safe(Object? value, {String fallback = ''}) {
    final text = (value ?? '').toString().trim();
    return text.isEmpty ? fallback : text;
  }

  bool _bool(Object? value, {bool fallback = false}) {
    return _detailBool(value, fallback: fallback);
  }
}

class _SweepstakesPointsLookup {
  final List<Map<String, dynamic>> rows;

  const _SweepstakesPointsLookup([this.rows = const []]);

  Set<String> get entriesWithPoints => {
    for (final row in rows)
      if (_points(row) != 0 && _safeStatic(row['entry_id']).isNotEmpty)
        _safeStatic(row['entry_id']),
  };

  double? pointsFor(
    Map<String, dynamic> resultRow, {
    String awardCode = '',
    String placement = '',
  }) {
    final entryId = _safeStatic(resultRow['entry_id']);
    if (entryId.isEmpty) return null;

    final candidates = rows.where((row) {
      return _safeStatic(row['entry_id']) == entryId;
    }).toList();

    if (candidates.isEmpty) return null;

    final normalizedAwardCode = _awardCodeKeyStatic(awardCode);
    final normalizedPlacement = _safeStatic(placement);

    final exact = candidates.where((row) {
      if (normalizedAwardCode.isNotEmpty) {
        return _rowAwardCode(row) == normalizedAwardCode;
      }

      if (normalizedPlacement.isNotEmpty) {
        return _rowPlacement(row) == normalizedPlacement &&
            _rowAwardCode(row).isEmpty &&
            _sameClassContext(row, resultRow) &&
            _samePointsCategory(row, resultRow);
      }

      return false;
    }).toList();

    if (exact.isNotEmpty) return _sumPoints(exact);

    if (normalizedAwardCode.isNotEmpty) {
      final awardMatches = candidates.where((row) {
        return _rowAwardCode(row) == normalizedAwardCode;
      }).toList();
      if (awardMatches.isNotEmpty) return _sumPoints(awardMatches);

      final inferredAwardMatches = candidates.where((row) {
        return _awardTextLooksLike(row, normalizedAwardCode);
      }).toList();
      if (inferredAwardMatches.isNotEmpty) {
        return _sumPoints(inferredAwardMatches);
      }

      return null;
    }

    if (normalizedPlacement.isNotEmpty) {
      final placementMatches = candidates.where((row) {
        return _rowPlacement(row) == normalizedPlacement &&
            _sameClassContext(row, resultRow) &&
            _samePointsCategory(row, resultRow);
      }).toList();
      if (placementMatches.isNotEmpty) return _sumPoints(placementMatches);

      final noAwardPlacementMatches = candidates.where((row) {
        return _rowPlacement(row) == normalizedPlacement &&
            _rowAwardCode(row).isEmpty &&
            !_hasAwardLikeText(row);
      }).toList();
      if (noAwardPlacementMatches.isNotEmpty) {
        return _sumPoints(noAwardPlacementMatches);
      }
    }

    if (candidates.length == 1) return _points(candidates.first);

    final noAwardRows = candidates.where((row) => _rowAwardCode(row).isEmpty);
    if (noAwardRows.length == 1) return _points(noAwardRows.first);

    return null;
  }

  static bool _awardTextLooksLike(Map<String, dynamic> row, String awardCode) {
    final combined = [
      _safeStatic(row['award_code']),
      _safeStatic(row['points_source']),
      _safeStatic(row['award']),
      _safeStatic(row['award_type']),
      _safeStatic(row['result_award_code']),
      _safeStatic(row['sweepstakes_award_code']),
      _safeStatic(row['sweepstakes_code']),
      _safeStatic(row['points_code']),
      _safeStatic(row['points_type']),
      _safeStatic(row['category_code']),
      _safeStatic(row['award_name']),
      _safeStatic(row['points_reason']),
      _safeStatic(row['reason']),
      _safeStatic(row['description']),
      _safeStatic(row['notes']),
    ].join(' ').toUpperCase();

    if (combined.isEmpty) return false;

    switch (awardCode) {
      case 'BOB':
        return combined.contains('BOB') || combined.contains('BEST OF BREED');
      case 'BOSB':
      case 'BOS':
        return combined.contains('BOSB') ||
            combined.contains('BEST OPPOSITE SEX OF BREED') ||
            combined.contains('BEST OPPOSITE OF BREED');
      case 'BOV':
        return combined.contains('BOV') || combined.contains('BEST OF VARIETY');
      case 'BOSV':
        return combined.contains('BOSV') ||
            combined.contains('BEST OPPOSITE SEX OF VARIETY') ||
            combined.contains('BEST OPPOSITE OF VARIETY');
      case 'BIS':
        return combined.contains('BIS') || combined.contains('BEST IN SHOW');
      case 'RIS':
      case 'RBIS':
        return combined.contains('RIS') ||
            combined.contains('RESERVE IN SHOW') ||
            combined.contains('RESERVE BEST IN SHOW');
      default:
        return combined.contains(awardCode);
    }
  }

  static bool _hasAwardLikeText(Map<String, dynamic> row) {
    return _awardTextLooksLike(row, 'BOB') ||
        _awardTextLooksLike(row, 'BOSB') ||
        _awardTextLooksLike(row, 'BOV') ||
        _awardTextLooksLike(row, 'BOSV') ||
        _awardTextLooksLike(row, 'BIS') ||
        _awardTextLooksLike(row, 'RIS');
  }

  static double _sumPoints(List<Map<String, dynamic>> rows) {
    return rows.fold<double>(0, (sum, row) => sum + _points(row));
  }

  static double _points(Map<String, dynamic> row) {
    return _toDoubleStatic(
      _firstNonEmptyStatic([
        _safeStatic(row['points']),
        _safeStatic(row['sweepstakes_points']),
        _safeStatic(row['points_earned']),
        _safeStatic(row['total_points']),
      ]),
    );
  }

  static bool _sameClassContext(
    Map<String, dynamic> sweepstakesRow,
    Map<String, dynamic> resultRow,
  ) {
    final rowClass = _normalizeClassNameStatic(
      _firstNonEmptyStatic([
        _safeStatic(sweepstakesRow['class_name']),
        _safeStatic(sweepstakesRow['class']),
        _safeStatic(sweepstakesRow['class_label']),
      ]),
    );
    final resultClass = _normalizeClassNameStatic(
      _safeStatic(resultRow['class_name']),
    );

    if (rowClass.isNotEmpty &&
        resultClass.isNotEmpty &&
        rowClass != resultClass) {
      return false;
    }

    final rowSex = _sexKeyStatic(
      _firstNonEmptyStatic([
        _safeStatic(sweepstakesRow['sex']),
        _safeStatic(sweepstakesRow['sex_label']),
      ]),
    );
    final resultSex = _sexKeyStatic(_safeStatic(resultRow['sex']));

    if (rowSex.isNotEmpty && resultSex.isNotEmpty && rowSex != resultSex) {
      return false;
    }

    return true;
  }

  static bool _samePointsCategory(
    Map<String, dynamic> sweepstakesRow,
    Map<String, dynamic> resultRow,
  ) {
    final rowCategory = _normalizePointsCategoryStatic(
      _firstNonEmptyStatic([
        _safeStatic(sweepstakesRow['points_category']),
        _safeStatic(sweepstakesRow['pointsCategory']),
        _safeStatic(sweepstakesRow['points_category_name']),
        _safeStatic(sweepstakesRow['sweepstakes_category']),
        _safeStatic(sweepstakesRow['variety_name']),
        _safeStatic(sweepstakesRow['variety']),
        _safeStatic(sweepstakesRow['fur_variety']),
      ]),
    );
    final resultCategory = _normalizePointsCategoryStatic(
      _firstNonEmptyStatic([
        _safeStatic(resultRow['points_category']),
        _safeStatic(resultRow['pointsCategory']),
        _safeStatic(resultRow['points_category_name']),
        _safeStatic(resultRow['sweepstakes_category']),
        _safeStatic(resultRow['fur_variety']),
        _safeStatic(resultRow['variety_name']),
        _safeStatic(resultRow['variety']),
      ]),
    );

    if (rowCategory.isNotEmpty &&
        resultCategory.isNotEmpty &&
        rowCategory != resultCategory) {
      return false;
    }

    return true;
  }

  static String _rowAwardCode(Map<String, dynamic> row) {
    return _awardCodeKeyStatic(
      _firstNonEmptyStatic([
        _safeStatic(row['award_code']),
        _safeStatic(row['points_source']),
        _safeStatic(row['award']),
        _safeStatic(row['award_type']),
        _safeStatic(row['result_award_code']),
        _safeStatic(row['sweepstakes_award_code']),
        _safeStatic(row['sweepstakes_code']),
        _safeStatic(row['points_code']),
        _safeStatic(row['points_type']),
        _safeStatic(row['category_code']),
        _safeStatic(row['award_name']),
        _safeStatic(row['points_reason']),
        _safeStatic(row['reason']),
      ]),
    );
  }

  static String _rowPlacement(Map<String, dynamic> row) {
    final explicitPlacement = _firstNonEmptyStatic([
      _safeStatic(row['placement']),
      _safeStatic(row['place']),
      _safeStatic(row['class_placement']),
      _safeStatic(row['fur_placement']),
    ]);
    if (explicitPlacement.isNotEmpty) return explicitPlacement;

    final source = _safeStatic(row['points_source']).toUpperCase();
    if (source == 'CLASS') return '1';

    return '';
  }

  static String _normalizeClassNameStatic(String raw) {
    return normalizeBreedResultsDetailClassName(raw);
  }

  static String _sexKeyStatic(String sex) {
    final s = sex.toLowerCase().trim();
    if (s.contains('buck') || s == 'b') return 'buck';
    if (s.contains('doe') || s == 'd') return 'doe';
    if (s.contains('boar') || s == 'male' || s == 'm') return 'boar';
    if (s.contains('sow') || s == 'female' || s == 'f') return 'sow';
    return s;
  }

  static String _normalizePointsCategoryStatic(String raw) {
    final value = raw.trim();
    if (value.isEmpty) return '';

    final normalized = value
        .toLowerCase()
        .replaceAll('-', ' ')
        .replaceAll('_', ' ')
        .trim();

    if (normalized.contains('white')) return 'White';
    if (normalized.contains('colored') || normalized.contains('colour')) {
      return 'Colored';
    }
    if (normalized.contains('color') && !normalized.contains('white')) {
      return 'Colored';
    }

    return value;
  }

  static String _awardCodeKeyStatic(String award) {
    final c = award.toUpperCase().trim();

    if (c == 'BEST IN SHOW') return 'BIS';
    if (c == 'RESERVE IN SHOW') return 'RIS';
    if (c == '1RIS') return 'RIS';
    if (c == '1ST RIS') return 'RIS';
    if (c == 'FIRST RIS') return 'RIS';
    if (c == '1ST RESERVE IN SHOW') return 'RIS';
    if (c == 'FIRST RESERVE IN SHOW') return 'RIS';
    if (c == '2RIS') return '2RIS';
    if (c == '2ND RIS') return '2RIS';
    if (c == 'SECOND RIS') return '2RIS';
    if (c == '2ND RESERVE IN SHOW') return '2RIS';
    if (c == 'SECOND RESERVE IN SHOW') return '2RIS';
    if (c == 'RESERVE BEST IN SHOW') return 'RBIS';
    if (c == 'RESERVE OF SHOW') return 'RIS';
    if (c == 'BEST 4 CLASS') return 'B4C';
    if (c == 'BEST 4-CLASS') return 'B4C';
    if (c == 'BEST FOUR CLASS') return 'B4C';
    if (c == 'BEST 6 CLASS') return 'B6C';
    if (c == 'BEST 6-CLASS') return 'B6C';
    if (c == 'BEST SIX CLASS') return 'B6C';
    if (c == 'HONORABLE MENTION') return 'HM';
    if (c == 'BEST OF BREED') return 'BOB';
    if (c == 'BEST OPPOSITE SEX OF BREED') return 'BOSB';
    if (c == 'BEST OPPOSITE OF BREED') return 'BOSB';
    if (c == 'BEST OF GROUP') return 'BOG';
    if (c == 'BEST OPPOSITE SEX OF GROUP') return 'BOSG';
    if (c == 'BEST OPPOSITE OF GROUP') return 'BOSG';
    if (c == 'BEST OF VARIETY') return 'BOV';
    if (c == 'BEST OPPOSITE SEX OF VARIETY') return 'BOSV';
    if (c == 'BEST OPPOSITE OF VARIETY') return 'BOSV';
    if (c == 'BEST JUNIOR BREED' || c == 'BEST JUNIOR OF BREED') {
      return 'BJB';
    }
    if (c == 'BEST INTERMEDIATE BREED' || c == 'BEST INTERMEDIATE OF BREED') {
      return 'BIB';
    }
    if (c == 'BEST SENIOR BREED' || c == 'BEST SENIOR OF BREED') {
      return 'BSB';
    }

    return c;
  }

  static String _firstNonEmptyStatic(List<String> values) {
    for (final value in values) {
      final trimmed = value.trim();
      if (trimmed.isNotEmpty) return trimmed;
    }
    return '';
  }

  static String _safeStatic(Object? value, {String fallback = ''}) {
    final text = (value ?? '').toString().trim();
    return text.isEmpty ? fallback : text;
  }

  static double _toDoubleStatic(dynamic value) {
    if (value is num) return value.toDouble();
    return double.tryParse((value ?? '').toString().trim()) ?? 0;
  }
}

String breedResultsDetailTopSectionName(
  Map<String, dynamic> row, {
  required bool groupByBreed,
}) {
  if (groupByBreed) {
    final breedName = _detailFirstNonEmpty([
      _detailSafe(row['breed_name']),
      _detailSafe(row['breed']),
    ]);
    final varietyName = _detailFirstNonEmpty([
      _detailSafe(row['variety_name']),
      _detailSafe(row['variety']),
    ]);
    return [
      breedName.isEmpty ? 'Unspecified Breed' : breedName,
      if (varietyName.isNotEmpty) varietyName,
    ].join(' — ');
  }

  return _detailSafe(row['variety_name'], fallback: 'Unspecified Variety');
}

String breedResultsDetailSexLabel(Map<String, dynamic> row) {
  final species = normalizeClubReportSpecies(
    (row['species'] ?? row['animal_species'] ?? row['entry_species'] ?? '')
        .toString(),
  );
  if (species == 'cavy') {
    final cavySex = displaySexForSpecies(
      species: species,
      sex: row['sex'],
      className: row['class_name'],
    );
    if (cavySex == 'Boar') return 'Boars';
    if (cavySex == 'Sow') return 'Sows';
  }

  final sex = _detailSafe(row['sex']).toLowerCase();
  final className = _detailSafe(row['class_name']).toLowerCase();

  if (sex.contains('buck') || sex == 'b' || className.contains('buck')) {
    return 'Bucks';
  }

  if (sex.contains('doe') || sex == 'd' || className.contains('doe')) {
    return 'Does';
  }

  if (sex.contains('boar') ||
      sex == 'm' ||
      sex == 'male' ||
      className.contains('boar')) {
    return 'Boars';
  }

  if (sex.contains('sow') ||
      sex == 'f' ||
      sex == 'female' ||
      className.contains('sow')) {
    return 'Sows';
  }

  return 'Unspecified Sex';
}

String normalizeBreedResultsDetailClassName(String raw) {
  final r = raw.toLowerCase();
  final isPreJunior =
      r.contains('pre-junior') ||
      r.contains('pre junior') ||
      r.contains('prejunior') ||
      r.startsWith('pre jr') ||
      r.startsWith('pre-jr');
  if (isPreJunior && r.contains('buck')) return 'Pre-Jr Bucks';
  if (isPreJunior && r.contains('doe')) return 'Pre-Jr Does';
  if (r.contains('senior') && r.contains('buck')) return 'Sr Bucks';
  if (r.contains('senior') && r.contains('doe')) return 'Sr Does';
  if (r.contains('intermediate') && r.contains('buck')) return 'Int Bucks';
  if (r.contains('intermediate') && r.contains('doe')) return 'Int Does';
  if (r.contains('junior') && r.contains('buck')) return 'Jr Bucks';
  if (r.contains('junior') && r.contains('doe')) return 'Jr Does';
  if (r.contains('senior') && r.contains('boar')) return 'Sr Boars';
  if (r.contains('senior') && r.contains('sow')) return 'Sr Sows';
  if (r.contains('intermediate') && r.contains('boar')) return 'Int Boars';
  if (r.contains('intermediate') && r.contains('sow')) return 'Int Sows';
  if (r.contains('junior') && r.contains('boar')) return 'Jr Boars';
  if (r.contains('junior') && r.contains('sow')) return 'Jr Sows';
  return raw.trim();
}

bool breedResultsDetailIsFurOrWoolRow(Map<String, dynamic> row) {
  if (_detailBool(row['is_fur']) || _detailBool(row['entry_is_fur'])) {
    return true;
  }

  if (_detailSafe(row['fur_variety']).isNotEmpty ||
      _detailSafe(row['entry_fur_variety']).isNotEmpty) {
    return true;
  }

  final rowType = _detailFirstNonEmpty([
    _detailSafe(row['row_type']),
    _detailSafe(row['result_row_type']),
    _detailSafe(row['line_type']),
  ]).toLowerCase();

  return rowType.contains('fur') || rowType.contains('wool');
}

bool breedResultsDetailIsDedicatedFurOrWoolRow(Map<String, dynamic> row) {
  final rowType = _detailFirstNonEmpty([
    _detailSafe(row['row_type']),
    _detailSafe(row['result_row_type']),
    _detailSafe(row['line_type']),
  ]).toLowerCase();

  return rowType.contains('fur') || rowType.contains('wool');
}

Map<String, dynamic> breedResultsDetailWithoutFurOrWoolFields(
  Map<String, dynamic> row,
) {
  return {
    ...row,
    'is_fur': false,
    'entry_is_fur': false,
    'fur_variety': '',
    'entry_fur_variety': '',
    'fur_placement': null,
    'entry_fur_placement': null,
  };
}

// COD placements remain visible in their own classes, but do not increase
// recognized breed/show sweepstakes totals or breed award populations.
bool breedResultsDetailIsSweepstakesCountable(Map<String, dynamic> row) =>
    !isRecognitionRestricted(row) &&
    breedResultsDetailIsCountableJudgedEntry(row);

bool breedResultsDetailIsCountableJudgedEntry(Map<String, dynamic> row) {
  if (!breedResultsDetailIsShownEntry(row) ||
      _detailBool(row['is_disqualified']) ||
      _detailBool(row['entry_is_disqualified'])) {
    return false;
  }
  return ![
        row['fur_result_status'],
        row['result_status'],
        row['status'],
        row['entry_status'],
      ]
      .map(_detailNormalizedStatus)
      .any((status) => status.startsWith('disqual') || status == 'dq');
}

bool breedResultsDetailIsShownEntry(Map<String, dynamic> row) {
  if (_detailSafe(row['scratched_at']).isNotEmpty ||
      _detailSafe(row['entry_scratched_at']).isNotEmpty) {
    return false;
  }
  // Fur/Wool results are eligible when they have a Fur/Wool placement. The
  // entry's normal `is_shown` field belongs to its regular class result and
  // may be false for a separately judged Fur/Wool result, particularly in
  // legacy imports. The canonical report row already derives `is_shown` from
  // its Fur/Wool placement, so do not override it with that normal field.
  final isFurOrWool =
      _detailBool(row['is_fur']) || _detailBool(row['entry_is_fur']);
  if (_detailIsExplicitFalse(row['is_shown']) ||
      (!isFurOrWool && _detailIsExplicitFalse(row['entry_is_shown']))) {
    return false;
  }

  final statuses = [
    row['fur_result_status'],
    row['result_status'],
    row['status'],
    row['entry_status'],
  ].map(_detailNormalizedStatus);

  return !statuses.any(
    (status) =>
        status == 'noshow' ||
        status == 'notshown' ||
        status == 'scratched' ||
        status == 'scratch',
  );
}

bool _detailIsExplicitFalse(Object? value) {
  if (value == false) return true;
  if (value is! String) return false;
  final normalized = value.trim().toLowerCase();
  return normalized == 'false' ||
      normalized == 'f' ||
      normalized == '0' ||
      normalized == 'no';
}

String _detailNormalizedStatus(Object? value) =>
    _detailSafe(value).toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '');

String _detailFirstNonEmpty(List<String> values) {
  for (final value in values) {
    final trimmed = value.trim();
    if (trimmed.isNotEmpty) return trimmed;
  }
  return '';
}

String _detailSafe(Object? value, {String fallback = ''}) {
  final text = (value ?? '').toString().trim();
  return text.isEmpty ? fallback : text;
}

bool _detailBool(Object? value, {bool fallback = false}) {
  if (value is bool) return value;
  final text = (value ?? '').toString().trim().toLowerCase();
  if (text == 'true' || text == 't' || text == '1' || text == 'yes') {
    return true;
  }
  if (text == 'false' || text == 'f' || text == '0' || text == 'no') {
    return false;
  }
  return fallback;
}

class _JudgedCount {
  final int animals;
  final int exhibitors;

  const _JudgedCount({this.animals = 0, this.exhibitors = 0});
}

class _ShowHeader {
  final String hostClubName;
  final String showLocation;
  final String secretaryName;
  final String secretaryEmail;
  final String secretaryPhone;

  const _ShowHeader({
    this.hostClubName = '',
    this.showLocation = '',
    this.secretaryName = '',
    this.secretaryEmail = '',
    this.secretaryPhone = '',
  });
}
