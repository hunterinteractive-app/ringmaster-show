// lib/screens/admin/closeout/data/loaders/coop_cards_report_loader.dart

import 'package:ringmaster_show/services/ringmaster_backend.dart';
import 'package:ringmaster_show/utils/species_sex.dart';

import '../../models/coop_cards/coop_cards_report_data.dart';
import '../../../print_packs/print_pack_ear_numbers.dart';
import '../../../print_packs/print_pack_wave.dart';
import '../report_data_reader.dart';

class CoopCardsReportLoader {
  final SupabaseClient supabase;

  CoopCardsReportLoader({SupabaseClient? supabase})
    : supabase = supabase ?? ringMasterClient;

  static const int _rpcPageSize = 1000;

  Future<CoopCardsReportData> load({
    required String showId,
    String? scope,
    CoopCardOrder order = CoopCardOrder.coopNumber,
    PrintPackWave? printWave,
  }) async {
    final normalizedShowId = showId.trim();
    if (normalizedShowId.isEmpty) {
      throw ArgumentError.value(showId, 'showId', 'Show ID is required.');
    }

    final show = await supabase
        .from('shows')
        .select('id,name,start_date,end_date,location_name,coop_numbering_mode')
        .eq('id', normalizedShowId)
        .maybeSingle();

    if (show == null) {
      throw StateError('The selected show could not be found.');
    }

    final numberingMode = (show['coop_numbering_mode'] ?? 'separate')
        .toString()
        .trim()
        .toLowerCase();
    final requestedScope = scope?.trim().toLowerCase() ?? '';
    final assignmentScopeFilter =
        numberingMode == 'combined' &&
            (requestedScope == 'open' || requestedScope == 'youth')
        ? 'all'
        : requestedScope;

    final sections = await _loadSections(normalizedShowId);
    final sectionById = <String, Map<String, dynamic>>{
      for (final section in sections) _safe(section, 'id'): section,
    };

    final reportRows = await _loadCheckInRows(normalizedShowId);
    if (printWave != null) reportRows.retainWhere(printWave.includes);
    await _attachAnimalIds(reportRows);
    await _attachExhibitorDetails(reportRows);
    final coopByPenEntry = await attachMeatPenCoopNumbers(
      supabase,
      showId: normalizedShowId,
      rows: reportRows,
    );

    final assignments = await _loadAssignments(
      normalizedShowId,
      scope: assignmentScopeFilter,
    );

    final activeRows = <Map<String, dynamic>>[];

    final rowsByAnimalId = <String, List<Map<String, dynamic>>>{};
    final pensByEntryId = <String, Map<String, dynamic>>{};
    for (final row in reportRows) {
      final entryId = reportEntryId(row);
      if (coopByPenEntry[entryId] case final number?) {
        final section = sectionById[_safe(row, 'section_id')];
        final kind =
            (section == null
                    ? _safe(row, 'section_kind')
                    : _safe(section, 'kind'))
                .toLowerCase();
        if (kind != 'open' && kind != 'youth') continue;
        final scope = numberingMode == 'combined' ? 'all' : kind;
        if (assignmentScopeFilter.isNotEmpty &&
            scope != assignmentScopeFilter) {
          continue;
        }
        activeRows.add(row);
        pensByEntryId[entryId] = row;
        assignments.add({
          'entry_id': entryId,
          'scope': scope,
          'coop_number': number,
        });
      } else {
        final animalId = _safe(row, 'animal_id');
        if (animalId.isEmpty) continue;
        activeRows.add(row);
        rowsByAnimalId.putIfAbsent(animalId, () => []).add(row);
      }
    }

    final classStats = _buildClassStats(
      activeRows,
      sectionById,
      numberingMode,
      requestedScope,
    );

    final cards = <CoopCardRow>[];

    for (final assignment in assignments) {
      final animalId = _safe(assignment, 'animal_id');
      final pen = pensByEntryId[_safe(assignment, 'entry_id')];
      final assignmentScope = _safe(assignment, 'scope').toLowerCase();
      final coopNumber = _safe(assignment, 'coop_number');

      if ((animalId.isEmpty && pen == null) || coopNumber.isEmpty) continue;

      final animalRows = pen == null
          ? rowsByAnimalId[animalId] ?? const []
          : [pen];
      final scopedRows = animalRows.where((row) {
        final sectionId = _safe(row, 'section_id');
        final section = sectionById[sectionId];
        final sectionKind = section == null
            ? _safe(row, 'section_kind').toLowerCase()
            : _safe(section, 'kind').toLowerCase();

        if (assignmentScope == 'all') {
          if (requestedScope == 'open' || requestedScope == 'youth') {
            return sectionKind == requestedScope;
          }
          return true;
        }

        return sectionKind == assignmentScope;
      }).toList();

      if (scopedRows.isEmpty) continue;

      scopedRows.sort((a, b) {
        final aSection = sectionById[_safe(a, 'section_id')];
        final bSection = sectionById[_safe(b, 'section_id')];

        final sortCmp = _asInt(
          aSection?['sort_order'],
        ).compareTo(_asInt(bSection?['sort_order']));
        if (sortCmp != 0) return sortCmp;

        return _safe(
          aSection ?? const {},
          'letter',
        ).compareTo(_safe(bSection ?? const {}, 'letter'));
      });

      final first = _representativeRow(scopedRows);
      final showLetters = <String>[];
      final sectionLabels = <String>[];

      for (final row in scopedRows) {
        final section = sectionById[_safe(row, 'section_id')];
        if (section == null) continue;

        final letter = _safe(section, 'letter').toUpperCase();
        if (letter.isNotEmpty && !showLetters.contains(letter)) {
          showLetters.add(letter);
        }

        final displayName = _safe(section, 'display_name');
        final kind = _safe(section, 'kind');
        final fallbackLabel = [
          if (kind.isNotEmpty) _titleCase(kind),
          if (letter.isNotEmpty) letter,
        ].join(' ');
        final label = displayName.isNotEmpty ? displayName : fallbackLabel;

        if (label.isNotEmpty && !sectionLabels.contains(label)) {
          sectionLabels.add(label);
        }
      }

      final statKey = _classKeyForRow(
        first,
        assignmentScope,
        sectionById,
        numberingMode,
      );
      final stats = classStats[statKey] ?? _ClassStats();

      cards.add(
        CoopCardRow(
          coopNumber: coopNumber,
          entryNumber: _entryNumberForRow(first),
          scope: requestedScope == 'open' || requestedScope == 'youth'
              ? requestedScope
              : assignmentScope,
          species: _safe(first, 'species'),
          animalId: animalId,
          animalName: _safe(first, 'animal_name'),
          tattoo: _safe(first, 'tattoo'),
          leaveEarNumberBlank: printPackLeavesEarNumbersBlank(first),
          breed: _safe(first, 'breed').isNotEmpty
              ? _safe(first, 'breed')
              : _safe(first, 'breed_name'),
          variety: _safe(first, 'variety').isNotEmpty
              ? _safe(first, 'variety')
              : _safe(first, 'variety_name'),
          groupName: _safe(first, 'group_name'),
          className: _displayAgeClassOnly(_safe(first, 'class_name')),
          sex: displaySexForSpecies(
            species: first['species'],
            sex: first['sex'],
            className: first['class_name'],
          ),
          exhibitorId: _safe(first, 'exhibitor_id'),
          exhibitorName: _safe(first, 'exhibitor_label'),
          exhibitorCity: _safe(first, 'city'),
          exhibitorState: _safe(first, 'state'),
          exhibitorNumber: _safe(first, 'exhibitor_number'),
          showLetters: showLetters,
          sectionLabels: sectionLabels,
          classEntryCount: stats.animalIds.length,
          classExhibitorCount: stats.exhibitorIds.length,
        ),
      );
    }

    cards.sort((a, b) {
      final scopeCmp = _scopeRank(a.scope).compareTo(_scopeRank(b.scope));
      if (scopeCmp != 0) return scopeCmp;

      final prefixCmp = a.coopPrefix.compareTo(b.coopPrefix);
      if (prefixCmp != 0) return prefixCmp;

      final sequenceCmp = a.coopSequenceValue.compareTo(b.coopSequenceValue);
      if (sequenceCmp != 0) return sequenceCmp;

      return a.coopNumber.compareTo(b.coopNumber);
    });

    final showName = _safe(show, 'name').isEmpty
        ? 'RingMaster Show'
        : _safe(show, 'name');
    return CoopCardsReportData(
      showId: normalizedShowId,
      showName: printWave?.labelFor(showName) ?? showName,
      showDateLabel: _dateRangeLabel(show['start_date'], show['end_date']),
      showLocationLabel: _safe(show, 'location_name'),
      coopNumberingMode: numberingMode,
      generatedAt: DateTime.now(),
      cards: switch (order) {
        CoopCardOrder.coopNumber => cards,
        CoopCardOrder.breed => _groupCards(
          cards,
          keyFor: (card) => '${card.speciesLabel}:${_sortText(card.breed)}',
          labelFor: (card) => card.breed,
        ),
        CoopCardOrder.exhibitor => _groupCards(
          cards,
          keyFor: _exhibitorGroupKey,
          labelFor: (card) => card.exhibitorName,
        ),
      },
    );
  }

  static List<CoopCardRow> _groupCards(
    List<CoopCardRow> cards, {
    required String Function(CoopCardRow) keyFor,
    required String Function(CoopCardRow) labelFor,
  }) {
    final byKey = <String, List<CoopCardRow>>{};
    for (final card in cards) {
      byKey.putIfAbsent(keyFor(card), () => []).add(card);
    }

    final groups =
        [
          for (final entry in byKey.entries)
            (
              key: entry.key,
              label: entry.value
                  .map(labelFor)
                  .map(_sortText)
                  .firstWhere(
                    (label) => label.isNotEmpty,
                    orElse: () => '\uffff',
                  ),
              cards: entry.value,
            ),
        ]..sort((a, b) {
          final labelOrder = a.label.compareTo(b.label);
          return labelOrder != 0 ? labelOrder : a.key.compareTo(b.key);
        });
    return [for (final group in groups) ...group.cards];
  }

  static String _exhibitorGroupKey(CoopCardRow card) {
    if (card.exhibitorId.isNotEmpty) return 'id:${card.exhibitorId}';
    if (card.exhibitorNumber.isNotEmpty) {
      return 'number:${card.exhibitorNumber}';
    }
    return 'name:${_sortText(card.exhibitorName)}';
  }

  static String _sortText(String value) => value.trim().toLowerCase();

  Future<List<Map<String, dynamic>>> _loadSections(String showId) async {
    final rows = await supabase
        .from('show_sections')
        .select('id,kind,letter,display_name,sort_order')
        .eq('show_id', showId)
        .order('sort_order')
        .order('letter');

    return List<Map<String, dynamic>>.from(rows);
  }

  Future<List<Map<String, dynamic>>> _loadCheckInRows(String showId) async {
    final rows = <Map<String, dynamic>>[];

    for (var from = 0; ; from = rows.length) {
      final to = from + _rpcPageSize - 1;
      final result = await supabase
          .rpc(
            'report_checkin_entries',
            params: {
              'p_show_id': showId,
              'p_section_id': null,
              'p_include_scratched': false,
            },
          )
          .range(from, to);

      final page = List<Map<String, dynamic>>.from(result as List);
      rows.addAll(page);

      if (page.isEmpty) break;
    }

    return rows;
  }

  Future<void> _attachAnimalIds(List<Map<String, dynamic>> rows) async {
    final entryIds = rows
        .map((row) {
          final entryId = _safe(row, 'entry_id');
          return entryId.isNotEmpty ? entryId : _safe(row, 'id');
        })
        .where((id) => id.isNotEmpty)
        .toSet()
        .toList();

    final animalIdByEntryId = <String, String>{};

    final result = await loadReportRowsByIds(
      supabase,
      table: 'entries',
      columns: 'id,animal_id',
      ids: entryIds,
    );
    for (final row in result) {
      final entryId = _safe(row, 'id');
      final animalId = _safe(row, 'animal_id');
      if (entryId.isNotEmpty && animalId.isNotEmpty) {
        animalIdByEntryId[entryId] = animalId;
      }
    }

    for (final row in rows) {
      final entryId = _safe(row, 'entry_id').isNotEmpty
          ? _safe(row, 'entry_id')
          : _safe(row, 'id');
      row['animal_id'] = animalIdByEntryId[entryId] ?? '';
    }
  }

  Future<void> _attachExhibitorDetails(List<Map<String, dynamic>> rows) async {
    final exhibitorIds = rows
        .map((row) => _safe(row, 'exhibitor_id'))
        .where((id) => id.isNotEmpty)
        .toSet()
        .toList();

    final exhibitorById = <String, Map<String, dynamic>>{};

    final result = await loadReportRowsByIds(
      supabase,
      table: 'exhibitors',
      columns: 'id,exhibitor_number,city,state',
      ids: exhibitorIds,
    );
    for (final row in result) {
      final id = _safe(row, 'id');
      if (id.isNotEmpty) exhibitorById[id] = row;
    }

    for (final row in rows) {
      final exhibitor = exhibitorById[_safe(row, 'exhibitor_id')];
      if (exhibitor == null) continue;

      final exhibitorNumber = _safe(exhibitor, 'exhibitor_number');
      final city = _safe(exhibitor, 'city');
      final state = _safe(exhibitor, 'state');

      if (exhibitorNumber.isNotEmpty) {
        row['exhibitor_number'] = exhibitorNumber;
      }
      if (_safe(row, 'city').isEmpty && city.isNotEmpty) {
        row['city'] = city;
      }
      if (_safe(row, 'state').isEmpty && state.isNotEmpty) {
        row['state'] = state;
      }
    }
  }

  Future<List<Map<String, dynamic>>> _loadAssignments(
    String showId, {
    String? scope,
  }) async {
    final rows = <Map<String, dynamic>>[];
    final normalizedScope = scope?.trim().toLowerCase() ?? '';
    String? afterAnimal;
    String? afterScope;
    final uuid = RegExp(
      r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
    );
    while (true) {
      var query = supabase
          .from('show_animal_coop_numbers')
          .select('animal_id,scope,coop_number')
          .eq('show_id', showId);

      if (normalizedScope.isNotEmpty) {
        query = query.eq('scope', normalizedScope);
      }
      if (afterAnimal != null) {
        // The same animal can have both Open and Youth assignments. Retain
        // scope in the cursor so a page boundary cannot omit its second card.
        query = query.or(
          'animal_id.gt.$afterAnimal,and(animal_id.eq.$afterAnimal,scope.gt.$afterScope)',
        );
      }

      final result = await query
          .order('animal_id', ascending: true)
          .order('scope', ascending: true)
          .limit(_rpcPageSize);
      final page = List<Map<String, dynamic>>.from(result);
      if (page.isEmpty) break;
      for (final row in page) {
        final animal = _safe(row, 'animal_id');
        final assignmentScope = _safe(row, 'scope');
        if (!uuid.hasMatch(animal) ||
            !const {'all', 'open', 'youth'}.contains(assignmentScope)) {
          throw StateError(
            'Invalid coop assignment cursor. Reload the report.',
          );
        }
        if (afterAnimal != null &&
            (animal.compareTo(afterAnimal) < 0 ||
                (animal == afterAnimal &&
                    assignmentScope.compareTo(afterScope!) <= 0))) {
          throw StateError(
            'Coop assignment pages did not advance. Reload the report.',
          );
        }
        afterAnimal = animal;
        afterScope = assignmentScope;
      }
      rows.addAll(page);
    }

    return rows;
  }

  Map<String, _ClassStats> _buildClassStats(
    List<Map<String, dynamic>> rows,
    Map<String, Map<String, dynamic>> sectionById,
    String numberingMode,
    String requestedScope,
  ) {
    final stats = <String, _ClassStats>{};

    for (final row in rows) {
      final sectionId = _safe(row, 'section_id');
      final section = sectionById[sectionId];
      final sectionKind = section == null
          ? _safe(row, 'section_kind').toLowerCase()
          : _safe(section, 'kind').toLowerCase();
      if ((requestedScope == 'open' || requestedScope == 'youth') &&
          sectionKind != requestedScope) {
        continue;
      }

      final scope = numberingMode == 'combined'
          ? (requestedScope == 'open' || requestedScope == 'youth'
                ? requestedScope
                : 'all')
          : sectionKind;
      final key = _classKeyForRow(row, scope, sectionById, numberingMode);

      final stat = stats.putIfAbsent(key, _ClassStats.new);
      final animalId = _safe(row, 'animal_id');
      final exhibitorId = _safe(row, 'exhibitor_id');

      stat.animalIds.add(
        animalId.isEmpty || printPackLeavesEarNumbersBlank(row)
            ? reportEntryId(row)
            : animalId,
      );
      if (exhibitorId.isNotEmpty) stat.exhibitorIds.add(exhibitorId);
    }

    return stats;
  }

  String _classKeyForRow(
    Map<String, dynamic> row,
    String requestedScope,
    Map<String, Map<String, dynamic>> sectionById,
    String numberingMode,
  ) {
    final sectionId = _safe(row, 'section_id');
    final section = sectionById[sectionId];
    final sectionKind = section == null
        ? _safe(row, 'section_kind').toLowerCase()
        : _safe(section, 'kind').toLowerCase();
    final scope = numberingMode == 'combined'
        ? (requestedScope == 'open' || requestedScope == 'youth'
              ? requestedScope
              : 'all')
        : requestedScope.isNotEmpty
        ? requestedScope
        : sectionKind;

    final breed = _safe(row, 'breed').isNotEmpty
        ? _safe(row, 'breed')
        : _safe(row, 'breed_name');
    final variety = _safe(row, 'variety').isNotEmpty
        ? _safe(row, 'variety')
        : _safe(row, 'variety_name');

    return [
      scope,
      breed,
      _safe(row, 'group_name'),
      variety,
      _displayAgeClassOnly(_safe(row, 'class_name')),
      _safe(row, 'sex'),
    ].map((value) => value.trim().toLowerCase()).join('|');
  }

  static String _safe(Map<String, dynamic> row, String key) {
    return (row[key] ?? '').toString().trim();
  }

  static String _entryNumberForRow(Map<String, dynamic> row) {
    for (final key in const [
      'entry_number',
      'entry_no',
      'catalog_number',
      'show_entry_number',
      'entry_index',
      'exhibitor_number',
    ]) {
      final value = _safe(row, key);
      if (value.isNotEmpty) return value;
    }
    return '';
  }

  static int _asInt(dynamic value, [int fallback = 999999]) {
    if (value is int) return value;
    return int.tryParse(value?.toString() ?? '') ?? fallback;
  }

  static Map<String, dynamic> _representativeRow(
    List<Map<String, dynamic>> rows,
  ) {
    for (final row in rows) {
      if (!_isFurOrWoolRow(row)) return row;
    }
    return rows.first;
  }

  static bool _isFurOrWoolRow(Map<String, dynamic> row) {
    if (_bool(row['is_fur'])) return true;

    final className = _safe(row, 'class_name').toLowerCase();
    return className.contains('fur') || className.contains('wool');
  }

  static bool _bool(dynamic value, {bool fallback = false}) {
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

  static int _scopeRank(String scope) {
    switch (scope.trim().toLowerCase()) {
      case 'open':
        return 0;
      case 'youth':
        return 1;
      case 'all':
        return 2;
      default:
        return 3;
    }
  }

  static String _displayAgeClassOnly(String raw) {
    final lower = raw.toLowerCase();
    if (lower.contains('meat')) return 'Meat Pen';
    if (lower.contains('fryer')) return 'Fryer';
    if (lower.contains('pre junior') ||
        lower.contains('pre-junior') ||
        lower.contains('prejunior')) {
      return 'Pre-Junior';
    }
    if (lower.contains('senior')) return 'Senior';
    if (lower.contains('intermediate')) return 'Intermediate';
    if (lower.contains('junior')) return 'Junior';
    return raw.trim();
  }

  static String _titleCase(String value) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) return '';
    return '${trimmed[0].toUpperCase()}${trimmed.substring(1).toLowerCase()}';
  }

  static String _dateRangeLabel(dynamic startValue, dynamic endValue) {
    final start = DateTime.tryParse(startValue?.toString() ?? '');
    final end = DateTime.tryParse(endValue?.toString() ?? '');

    if (start == null && end == null) return '';
    if (start != null && end == null) return _formatDate(start);
    if (start == null && end != null) return _formatDate(end);

    final startDate = start!;
    final endDate = end!;

    if (startDate.year == endDate.year &&
        startDate.month == endDate.month &&
        startDate.day == endDate.day) {
      return _formatDate(startDate);
    }

    return '${_formatDate(startDate)} – ${_formatDate(endDate)}';
  }

  static String _formatDate(DateTime value) {
    const months = <String>[
      'January',
      'February',
      'March',
      'April',
      'May',
      'June',
      'July',
      'August',
      'September',
      'October',
      'November',
      'December',
    ];

    return '${months[value.month - 1]} ${value.day}, ${value.year}';
  }
}

class _ClassStats {
  final Set<String> animalIds = <String>{};
  final Set<String> exhibitorIds = <String>{};

  _ClassStats();
}
