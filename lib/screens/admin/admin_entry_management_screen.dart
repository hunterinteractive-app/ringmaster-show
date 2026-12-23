import '../../services/entry_section_service.dart';
import '../../widgets/entry_section_selection_dialog.dart';
// lib/screens/admin/admin_entry_management_screen.dart

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:ringmaster_show/theme/app_theme.dart';
import 'package:flutter/services.dart';
import 'package:ringmaster_show/widgets/ringmaster_page_shell.dart';
import 'package:ringmaster_show/services/ringmaster_backend.dart';
import 'package:ringmaster_show/services/show_lock_service.dart';
import 'package:ringmaster_show/services/catalog/recognition_catalog_labels.dart';
import 'package:ringmaster_show/services/catalog/recognition_timeline.dart';
import 'package:ringmaster_show/services/app_session.dart';
import 'package:ringmaster_show/policies/manual_exhibitor_information_policy.dart';
import 'package:ringmaster_show/screens/admin/entry_management_search.dart';
import 'package:ringmaster_show/utils/section_breed_scope.dart';
import 'package:ringmaster_show/utils/species_sex.dart';
import 'package:ringmaster_show/utils/entry_class_options.dart';
import 'package:ringmaster_show/services/entry_refund_service.dart';
import 'entry_refund_dialog.dart';
import 'entry_management_loader.dart';
import 'no_email_exhibitor_option.dart';
import 'closeout/data/report_data_reader.dart';
import '../../widgets/exhibitor_school_information.dart';
import '../../widgets/meat_pen_tattoos.dart';
import '../enter_show_screen.dart' show showMeatPenDialog;

SupabaseClient get supabase => ringMasterClient;

String _entryLookupKey(String value) {
  return value.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();
}

String? _canonicalNameFromOptions(
  Iterable<Map<String, dynamic>> options,
  String rawName,
) {
  final key = _entryLookupKey(rawName);
  if (key.isEmpty) return null;

  for (final option in options) {
    final name = (option['name'] ?? '').toString().trim();
    if (name.isNotEmpty && _entryLookupKey(name) == key) {
      return name;
    }
  }

  return null;
}

Future<String> _canonicalEntryVarietyName({
  required String species,
  required String breedName,
  required String varietyName,
  required List<Map<String, dynamic>> breedOptions,
  required List<Map<String, dynamic>> varietyOptions,
  String? showId,
  String? breedId,
}) async {
  final trimmedVariety = varietyName.trim();
  if (trimmedVariety.isEmpty) return trimmedVariety;

  final loadedMatch = _canonicalNameFromOptions(varietyOptions, trimmedVariety);
  if (loadedMatch != null) return loadedMatch;

  final trimmedBreed = breedName.trim();
  if (trimmedBreed.isEmpty) return trimmedVariety;

  try {
    final normalizedSpecies = species.trim().toLowerCase();

    if (normalizedSpecies == 'cavy') {
      final cavyRows = await supabase
          .from('cavy_sop_variety_order')
          .select('variety_name')
          .eq('breed_name', trimmedBreed);

      final cavyOptions = (cavyRows as List).cast<Map<String, dynamic>>().map(
        (row) => {'name': (row['variety_name'] ?? '').toString()},
      );

      return _canonicalNameFromOptions(cavyOptions, trimmedVariety) ??
          trimmedVariety;
    }

    var resolvedBreedId = breedId?.trim() ?? '';
    if (resolvedBreedId.isEmpty) {
      final breedMatch = breedOptions.firstWhere(
        (breed) =>
            _entryLookupKey((breed['name'] ?? '').toString()) ==
            _entryLookupKey(trimmedBreed),
        orElse: () => <String, dynamic>{},
      );
      resolvedBreedId = (breedMatch['id'] ?? '').toString().trim();
    }

    if (resolvedBreedId.isEmpty) {
      final breedRows = await supabase
          .from('breeds')
          .select('id,name')
          .eq('species', normalizedSpecies)
          .eq('is_active', true);

      for (final row in (breedRows as List).cast<Map<String, dynamic>>()) {
        if (_entryLookupKey((row['name'] ?? '').toString()) ==
            _entryLookupKey(trimmedBreed)) {
          resolvedBreedId = (row['id'] ?? '').toString().trim();
          break;
        }
      }
    }

    if (resolvedBreedId.isEmpty) return trimmedVariety;

    final globalRows = await supabase
        .from('varieties')
        .select('id,name')
        .eq('breed_id', resolvedBreedId)
        .eq('is_active', true);

    final effective = (globalRows as List)
        .cast<Map<String, dynamic>>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList();

    final trimmedShowId = showId?.trim();
    if (trimmedShowId != null && trimmedShowId.isNotEmpty) {
      final showRows = await supabase
          .from('show_varieties')
          .select('id,variety_id,custom_name,is_enabled')
          .eq('show_id', trimmedShowId)
          .eq('breed_id', resolvedBreedId);

      final disabledGlobalIds = <String>{};
      for (final row in (showRows as List).cast<Map<String, dynamic>>()) {
        final varietyId = (row['variety_id'] ?? '').toString().trim();
        if (varietyId.isNotEmpty && row['is_enabled'] == false) {
          disabledGlobalIds.add(varietyId);
        }

        final customName = (row['custom_name'] ?? '').toString().trim();
        if (customName.isNotEmpty && row['is_enabled'] == true) {
          effective.add({
            'id': (row['id'] ?? customName).toString(),
            'name': customName,
          });
        }
      }

      effective.removeWhere(
        (row) => disabledGlobalIds.contains((row['id'] ?? '').toString()),
      );
    }

    return _canonicalNameFromOptions(effective, trimmedVariety) ??
        trimmedVariety;
  } catch (e) {
    debugPrint('Variety canonicalization failed: $e');
    return trimmedVariety;
  }
}

class AdminEntryManagementScreen extends StatefulWidget {
  final String showId;
  final String showName;

  const AdminEntryManagementScreen({
    super.key,
    required this.showId,
    required this.showName,
  });

  @override
  State<AdminEntryManagementScreen> createState() =>
      _AdminEntryManagementScreenState();
}

class _AdminEntryManagementScreenState
    extends State<AdminEntryManagementScreen> {
  bool _loading = true;
  bool _canRefund = false;
  DateTime? _penTattooCutoff;
  DateTime? _showStartDate;
  bool _showLocked = false;
  bool get _penTattooDeadlinePassed =>
      _penTattooCutoff != null && !DateTime.now().isBefore(_penTattooCutoff!);
  bool _sortExhibitorsByLastName = false;
  String? _msg;

  List<Map<String, dynamic>> _sections = [];
  String? _selectedSectionId;

  List<Map<String, dynamic>> _entries = [];

  final _search = TextEditingController();

  final Set<String> _expandedExhibitorIds = <String>{};

  @override
  void initState() {
    super.initState();
    _loadAll();
    _search.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _loadAll() async {
    setState(() {
      _loading = true;
      _msg = null;
    });

    try {
      // A missing permission RPC must not stop ordinary Entry Management
      // during a rolling deployment. Refund access fails closed.
      _canRefund = await EntryRefundService()
          .canRefund(widget.showId)
          .catchError((_) => false);
      await _loadSections();
      await _loadEntries();
      if (!mounted) return;
      setState(() => _loading = false);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _msg = 'Load failed: $e';
      });
    }
  }

  Future<void> _loadSections() async {
    final rows = await supabase
        .from('show_sections')
        .select(
          'id,letter,display_name,kind,is_enabled,sort_order,judging_date,breed_scope,allowed_breed_ids,allow_meat_classes',
        )
        .eq('show_id', widget.showId)
        .eq('is_enabled', true)
        .order('sort_order', ascending: true);

    _sections = (rows as List).cast<Map<String, dynamic>>();
    await attachAllowedBreedNames(
      sections: _sections,
      loadBreeds: () async =>
          ((await supabase.from('breeds').select('id,name')) as List)
              .cast<Map<String, dynamic>>(),
    );

    if (_selectedSectionId == null && _sections.isNotEmpty) {
      _selectedSectionId = _sections.first['id']?.toString();
    }
  }

  Future<void> _openAddEntry() async {
    final savedSectionIds = await showModalBottomSheet<List<String>>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: Colors.transparent,
      builder: (_) => buildAdminAddEntrySheet(
        context,
        showId: widget.showId,
        sections: _sections,
        initialSectionId: _selectedSectionId,
      ),
    );

    if (savedSectionIds != null) {
      if (savedSectionIds.isNotEmpty &&
          (_selectedSectionId == null ||
              !savedSectionIds.contains(_selectedSectionId))) {
        _selectedSectionId = savedSectionIds.first;
      }

      await _loadEntries();
      if (!mounted) return;
      setState(() => _msg = 'Entry added.');
    }
  }

  Future<void> _openRefund(
    Map<String, dynamic> entry, {
    bool selectEntry = false,
  }) async {
    if (!_canRefund || AppSession.supportReadOnly) return;
    final exhibitorId = entry['exhibitor_id']?.toString();
    if (exhibitorId == null || exhibitorId.isEmpty) return;
    await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => EntryRefundDialog(
        showId: widget.showId,
        exhibitorId: exhibitorId,
        exhibitorName: _exhibitorDisplayName(entry),
        initialEntryId: selectEntry ? entry['id']?.toString() : null,
      ),
    );
    await _loadEntries();
    if (mounted) setState(() {});
  }

  Future<void> _openEditExhibitor(Map<String, dynamic> entry) async {
    final exhibitorRaw = entry['exhibitors'];
    if (exhibitorRaw is! Map) {
      setState(() => _msg = 'Could not load exhibitor details for editing.');
      return;
    }

    final exhibitor = Map<String, dynamic>.from(exhibitorRaw);
    final ownerUserId = (exhibitor['owner_user_id'] ?? '').toString().trim();
    final readOnly = ownerUserId.isNotEmpty;

    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: Colors.transparent,
      builder: (_) => buildAdminExhibitorSheet(
        context,
        exhibitor: exhibitor,
        showId: widget.showId,
        readOnly: readOnly,
      ),
    );

    if (saved == true) {
      await _loadEntries();
      if (!mounted) return;
      setState(() => _msg = 'Exhibitor updated.');
    } else if (readOnly && mounted) {
      setState(() => _msg = null);
    }
  }

  Future<void> _loadEntries() async {
    final show = await supabase
        .from('shows')
        .select(
          'coop_numbering_mode,entry_close_at,entry_change_cutoffs,is_locked,start_date',
        )
        .eq('id', widget.showId)
        .single();
    _showStartDate = DateTime.tryParse((show['start_date'] ?? '').toString());
    final cutoffs = show['entry_change_cutoffs'] as Map?;
    _penTattooCutoff = DateTime.tryParse(
      (cutoffs?['tattoo'] ?? show['entry_close_at'] ?? '').toString(),
    );
    _showLocked = show['is_locked'] == true;
    final coopNumberingMode = (show['coop_numbering_mode'] ?? 'separate')
        .toString()
        .trim()
        .toLowerCase();

    final loadedEntries = await loadManagedEntries(
      supabase,
      showId: widget.showId,
      sectionId: _selectedSectionId,
    );

    final animalIds = loadedEntries
        .map((entry) => (entry['animal_id'] ?? '').toString().trim())
        .where((animalId) => animalId.isNotEmpty)
        .toSet()
        .toList();
    final coopNumberByAnimalAndScope = <String, String>{};
    const coopPageSize = 200;
    for (var start = 0; start < animalIds.length; start += coopPageSize) {
      final end = start + coopPageSize < animalIds.length
          ? start + coopPageSize
          : animalIds.length;
      final coopRows = await readAllReportPages(
        (from, to) => supabase
            .from('show_animal_coop_numbers')
            .select('animal_id,scope,coop_number')
            .eq('show_id', widget.showId)
            .inFilter('animal_id', animalIds.sublist(start, end))
            .order('animal_id')
            .order('scope')
            .range(from, to),
      );
      for (final raw in coopRows as List) {
        final row = Map<String, dynamic>.from(raw as Map);
        final animalId = (row['animal_id'] ?? '').toString().trim();
        final scope = (row['scope'] ?? '').toString().trim().toLowerCase();
        final coopNumber = (row['coop_number'] ?? '').toString().trim();
        if (animalId.isEmpty || scope.isEmpty || coopNumber.isEmpty) continue;
        coopNumberByAnimalAndScope['$animalId|$scope'] = coopNumber;
      }
    }

    for (final entry in loadedEntries) {
      final animalId = (entry['animal_id'] ?? '').toString().trim();
      final section = entry['show_sections'];
      final sectionKind = section is Map
          ? (section['kind'] ?? 'open').toString().trim().toLowerCase()
          : 'open';
      final scope = coopNumberingMode == 'combined' ? 'all' : sectionKind;
      entry['coop_number'] = animalId.isEmpty
          ? ''
          : (coopNumberByAnimalAndScope['$animalId|$scope'] ?? '');
    }
    await attachMeatPenCoopNumbers(
      supabase,
      showId: widget.showId,
      rows: loadedEntries,
    );
    _entries = loadedEntries;
  }

  String _sectionLabel(Map<String, dynamic> s) {
    final letter = (s['letter'] ?? '').toString();
    final dn = (s['display_name'] ?? '').toString();
    if (dn.isEmpty) return 'Show $letter';
    return '$dn ($letter)';
  }

  String _dateOnly(String? ts) {
    if (ts == null || ts.trim().isEmpty) return '';
    final dt = DateTime.tryParse(ts);
    if (dt == null) return '';
    final local = dt.toLocal();
    final y = local.year.toString().padLeft(4, '0');
    final m = local.month.toString().padLeft(2, '0');
    final d = local.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  String _exhibitorId(Map<String, dynamic> e) {
    final id = e['exhibitor_id'];
    return (id ?? '').toString();
  }

  String _exhibitorDisplayName(Map<String, dynamic> e) {
    final ex = e['exhibitors'];
    if (ex is Map<String, dynamic>) {
      final dn = (ex['display_name'] ?? '').toString().trim();
      if (dn.isNotEmpty) return dn;

      final first = (ex['first_name'] ?? '').toString().trim();
      final last = (ex['last_name'] ?? '').toString().trim();
      final combined = '$first $last'.trim();
      if (combined.isNotEmpty) return combined;
    }

    return '(Unknown exhibitor)';
  }

  String _normalizeSortText(String value) {
    return value.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  bool _hasMultiNameSeparator(String label) {
    return RegExp(r'[/&+,]|\band\b', caseSensitive: false).hasMatch(label);
  }

  String _displayNameSortKey(String label, {required bool byLastName}) {
    final normalizedLabel = _normalizeSortText(label);
    if (!byLastName) return normalizedLabel;

    final trimmedLabel = label.replaceAll(RegExp(r'\s+'), ' ').trim();
    final commaParts = trimmedLabel
        .split(',')
        .map((part) => part.trim())
        .where((part) => part.isNotEmpty)
        .toList();
    final firstCommaTokens = commaParts.isEmpty
        ? const <String>[]
        : commaParts.first
              .split(RegExp(r'\s+'))
              .where((part) => part.isNotEmpty)
              .toList();

    if (commaParts.length == 2 && firstCommaTokens.length == 1) {
      return _normalizeSortText('${commaParts.first} ${commaParts.last}');
    }

    final separatorPattern = RegExp(
      r'\s*(?:/|&|\+|\band\b)\s*',
      caseSensitive: false,
    );
    final names = (commaParts.length > 1 ? commaParts : <String>[trimmedLabel])
        .expand((part) => part.split(separatorPattern))
        .map((part) => part.trim())
        .where((part) => part.isNotEmpty)
        .toList();

    if (names.isEmpty) return normalizedLabel;

    String? sharedLastNameFor(int index) {
      for (var i = index + 1; i < names.length; i++) {
        final tokens = names[i]
            .split(RegExp(r'\s+'))
            .where((part) => part.isNotEmpty)
            .toList();
        if (tokens.length >= 2) return tokens.last;
      }
      for (var i = index - 1; i >= 0; i--) {
        final tokens = names[i]
            .split(RegExp(r'\s+'))
            .where((part) => part.isNotEmpty)
            .toList();
        if (tokens.length >= 2) return tokens.last;
      }
      return null;
    }

    final nameKeys = names.asMap().entries.map((entry) {
      final name = entry.value;
      final normalizedName = name.replaceAll(RegExp(r'\s+'), ' ').trim();
      final tokens = normalizedName
          .split(RegExp(r'\s+'))
          .where((part) => part.isNotEmpty)
          .toList();
      if (tokens.length < 2) {
        final sharedLastName = sharedLastNameFor(entry.key);
        return _normalizeSortText(
          sharedLastName == null
              ? normalizedName
              : '$sharedLastName $normalizedName',
        );
      }

      final lastName = tokens.last;
      final firstNames = tokens.take(tokens.length - 1).join(' ');
      return _normalizeSortText('$lastName $firstNames');
    });

    return nameKeys.join(' ');
  }

  String _exhibitorFirstName(Map<String, dynamic> e) {
    final ex = e['exhibitors'];
    if (ex is Map<String, dynamic>) {
      return (ex['first_name'] ?? '').toString().trim();
    }
    return '';
  }

  String _exhibitorLastName(Map<String, dynamic> e) {
    final ex = e['exhibitors'];
    if (ex is Map<String, dynamic>) {
      return (ex['last_name'] ?? '').toString().trim();
    }
    return '';
  }

  String _exhibitorSortKey(Map<String, dynamic> e) {
    final label = _exhibitorDisplayName(e);
    final firstName = _exhibitorFirstName(e);
    final lastName = _exhibitorLastName(e);

    if (_sortExhibitorsByLastName && _hasMultiNameSeparator(label)) {
      return _displayNameSortKey(label, byLastName: true);
    }

    if (_sortExhibitorsByLastName && lastName.isNotEmpty) {
      return _normalizeSortText(
        [lastName, firstName, label].where((part) => part.isNotEmpty).join(' '),
      );
    }

    if (!_sortExhibitorsByLastName &&
        (firstName.isNotEmpty || lastName.isNotEmpty)) {
      return _normalizeSortText(
        [firstName, lastName, label].where((part) => part.isNotEmpty).join(' '),
      );
    }

    return _displayNameSortKey(label, byLastName: _sortExhibitorsByLastName);
  }

  int _compareExhibitorGroups(
    List<Map<String, dynamic>> a,
    List<Map<String, dynamic>> b,
  ) {
    if (a.isEmpty && b.isEmpty) return 0;
    if (a.isEmpty) return -1;
    if (b.isEmpty) return 1;

    final keyCmp = _exhibitorSortKey(
      a.first,
    ).compareTo(_exhibitorSortKey(b.first));
    if (keyCmp != 0) return keyCmp;

    final labelCmp = _normalizeSortText(
      _exhibitorDisplayName(a.first),
    ).compareTo(_normalizeSortText(_exhibitorDisplayName(b.first)));
    if (labelCmp != 0) return labelCmp;

    return _exhibitorId(a.first).compareTo(_exhibitorId(b.first));
  }

  bool _matchesSearch(Map<String, dynamic> e, String query) {
    return entryManagementSearchMatches(
      entry: e,
      exhibitorName: _exhibitorDisplayName(e),
      query: query,
    );
  }

  Future<void> _toggleScratch(Map<String, dynamic> entry) async {
    final scratchedAt = entry['scratched_at']?.toString();
    final status = (entry['status'] ?? '').toString().trim().toLowerCase();
    final isScratched =
        (scratchedAt != null && scratchedAt.isNotEmpty) ||
        status == 'scratched';
    final willScratch = !isScratched;

    try {
      await ShowLockService.assertShowUnlocked(widget.showId);

      if (!mounted) return;
      final sections = await chooseEntrySections(
        context,
        entry: entry,
        action: willScratch ? 'Scratch' : 'Restore',
      );
      if (sections == null) return;
      await EntrySectionService.apply(entry, sections, scratched: willScratch);

      await _loadEntries();
      if (!mounted) return;
      setState(() => _msg = willScratch ? 'Scratched.' : 'Unscratched.');
    } catch (e) {
      if (!mounted) return;
      setState(() => _msg = 'Scratch update failed: $e');
    }
  }

  Future<void> _deleteEntry(Map<String, dynamic> entry) async {
    final id = entry['id']?.toString();
    if (id == null || id.isEmpty) return;

    final animalName = (entry['animal_name'] ?? '').toString().trim();
    final tattoo = (entry['tattoo'] ?? '').toString().trim().toUpperCase();
    final label = animalName.isNotEmpty && tattoo.isNotEmpty
        ? '$animalName • $tattoo'
        : animalName.isNotEmpty
        ? animalName
        : tattoo.isNotEmpty
        ? tattoo
        : 'this entry';

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => Theme(
        data: AppTheme.surfaceDialogTheme(Theme.of(dialogContext)),
        child: AlertDialog(
          title: const Text('Remove Entry?'),
          content: Text(
            'Remove $label from this show? Its unpaid entry charge will be removed when no payment has been recorded. '
            'To change sections and keep the entry, choose Move to another section.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Remove'),
            ),
          ],
        ),
      ),
    );

    if (confirmed != true) return;

    try {
      await ShowLockService.assertShowUnlocked(widget.showId);

      final deletedRows = await supabase
          .from('entries')
          .delete()
          .eq('id', id)
          .eq('show_id', widget.showId)
          .select('id');

      if ((deletedRows as List).isEmpty) {
        throw Exception(
          'No entry row was removed. It may already be gone or blocked by permissions.',
        );
      }

      await _loadEntries();
      if (!mounted) return;
      setState(() => _msg = 'Entry removed.');
    } catch (e) {
      if (!mounted) return;
      setState(() => _msg = 'Remove failed: $e');
    }
  }

  Future<void> _updatePenTattoos(Map<String, dynamic> entry) async {
    if (AppSession.supportReadOnly || _showLocked) return;
    if (_penTattooDeadlinePassed) {
      setState(() => _msg = 'The ear number change deadline has passed.');
      return;
    }
    if (await showMeatPenTattooUpdate(context, entry)) await _loadEntries();
  }

  Future<void> _openEdit(Map<String, dynamic> entry) async {
    // Entry Management should edit the show entry snapshot, not the saved
    // animal master profile. Saved animal profiles may belong to an exhibitor
    // account, and RLS correctly prevents show staff from editing those rows.
    // Updating the entries row keeps the current show entry correct without
    // changing the exhibitor's saved animal profile.
    final section = entry['show_sections'] as Map?;
    final judgingDate = DateTime.tryParse(
      (section?['judging_date'] ?? '').toString(),
    );
    final saved = await showAdminEntryEditSheet(
      context,
      entry: entry,
      judgingDate: judgingDate ?? _showStartDate,
    );

    if (saved == true) {
      await _loadEntries();
      if (!mounted) return;
      setState(() => _msg = 'Entry updated.');
    }
  }

  Future<void> _openMove(Map<String, dynamic> entry) async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _themedBottomSheetShell(
        context,
        child: _MoveEntrySheet(entry: entry, sections: _sections),
      ),
    );

    if (saved == true) {
      await _loadEntries();
      if (!mounted) return;
      setState(() => _msg = 'Animal moved.');
    }
  }

  Future<void> _onChangeSection(String? v) async {
    setState(() {
      _selectedSectionId = v;
      _loading = true;
      _msg = null;
      _expandedExhibitorIds.clear();
    });

    try {
      await _loadEntries();
      if (!mounted) return;
      setState(() => _loading = false);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _msg = 'Load failed: $e';
      });
    }
  }

  Map<String, List<Map<String, dynamic>>> _groupByExhibitor(
    List<Map<String, dynamic>> items,
  ) {
    final map = <String, List<Map<String, dynamic>>>{};
    for (final e in items) {
      final exId = _exhibitorId(e);
      final key = exId.isEmpty ? '_unknown' : exId;
      map.putIfAbsent(key, () => <Map<String, dynamic>>[]);
      map[key]!.add(e);
    }
    return map;
  }

  Widget _messageBanner() {
    if (AppSession.supportReadOnly) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Colors.amber.shade100,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: Colors.amber.shade300),
          ),
          child: const Text(
            'Support Mode — You are managing entries as an admin while viewing another user.',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
        ),
      );
    }

    if (_msg == null) return const SizedBox.shrink();

    final successMessages = {
      'Entry updated.',
      'Animal updated.',
      'Exhibitor updated.',
      'Scratched.',
      'Unscratched.',
      'Animal moved.',
      'Entry added.',
      'Entry removed.',
    };

    final isSuccess = successMessages.contains(_msg);

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      child: Semantics(
        liveRegion: true,
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: isSuccess ? AppColors.successBg : AppColors.dangerBg,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: isSuccess ? AppColors.success : AppColors.danger,
            ),
          ),
          child: Text(
            _msg!,
            style: TextStyle(
              color: isSuccess ? AppColors.success : AppColors.danger,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }

  Widget _summaryCard({required String title, required Widget child}) {
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        boxShadow: [
          BoxShadow(color: Colors.black.withValues(alpha: .05), blurRadius: 12),
        ],
      ),
      child: _surfaceTextScope(
        context,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: const TextStyle(
                color: AppColors.text,
                fontSize: 17,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 14),
            child,
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final searchText = _search.text.trim();

    final filtered = _entries
        .where((e) => _matchesSearch(e, searchText))
        .toList();

    final grouped = _groupByExhibitor(filtered);
    final exhibitorKeys = grouped.keys.toList()
      ..sort((a, b) {
        return _compareExhibitorGroups(grouped[a]!, grouped[b]!);
      });

    final sectionTitle = () {
      if (_selectedSectionId == null) return '';
      final s = _sections.firstWhere(
        (x) => x['id']?.toString() == _selectedSectionId,
        orElse: () => const <String, dynamic>{},
      );
      if (s.isEmpty) return '';
      return _sectionLabel(s);
    }();

    return RingMasterPageShell(
      showId: widget.showId,
      title: 'RingMaster Show',
      subtitle: 'Entry Mgmt — ${widget.showName}',
      showBackButton: true,
      showHomeButton: true,
      useScrollView: false,
      bodyPadding: EdgeInsets.zero,
      actions: [
        if (_canRefund && !AppSession.supportReadOnly)
          IconButton(
            tooltip: 'Refund History',
            icon: const Icon(Icons.history),
            onPressed: () async {
              await showDialog<void>(
                context: context,
                builder: (_) => EntryRefundHistoryDialog(showId: widget.showId),
              );
              await _loadEntries();
              if (mounted) setState(() {});
            },
          ),
        IconButton(
          tooltip: AppSession.supportReadOnly
              ? 'Add entry while viewing as another user'
              : 'Add Entry',
          icon: const Icon(Icons.add),
          onPressed: (_loading || _sections.isEmpty) ? null : _openAddEntry,
        ),
        IconButton(
          tooltip: 'Reload',
          icon: const Icon(Icons.refresh),
          onPressed: _loading ? null : _loadAll,
        ),
      ],
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.only(bottom: 16),
              children: [
                _messageBanner(),
                _summaryCard(
                  title: 'Filters',
                  child: Column(
                    children: [
                      DropdownButtonFormField<String>(
                        initialValue: _selectedSectionId,
                        decoration: const InputDecoration(
                          labelText: 'Show Letter / Section',
                          border: OutlineInputBorder(),
                        ),
                        items: _sections
                            .map(
                              (s) => DropdownMenuItem<String>(
                                value: s['id']?.toString(),
                                child: Text(_sectionLabel(s)),
                              ),
                            )
                            .toList(),
                        onChanged: _sections.isEmpty ? null : _onChangeSection,
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _search,
                        decoration: const InputDecoration(
                          labelText: 'Search entries (includes exhibitor name)',
                          hintText:
                              'Exhibitor, coop number, tattoo, breed, variety, sex, class, notes…',
                          prefixIcon: Icon(Icons.search),
                          border: OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          const Text(
                            'Sort:',
                            style: TextStyle(fontWeight: FontWeight.w700),
                          ),
                          SegmentedButton<bool>(
                            showSelectedIcon: false,
                            style: const ButtonStyle(
                              visualDensity: VisualDensity.compact,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              minimumSize: WidgetStatePropertyAll(Size(0, 32)),
                              padding: WidgetStatePropertyAll(
                                EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 4,
                                ),
                              ),
                              textStyle: WidgetStatePropertyAll(
                                TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            segments: const [
                              ButtonSegment<bool>(
                                value: false,
                                label: Text('First'),
                                icon: Icon(Icons.sort_by_alpha, size: 16),
                              ),
                              ButtonSegment<bool>(
                                value: true,
                                label: Text('Last'),
                                icon: Icon(Icons.badge_outlined, size: 16),
                              ),
                            ],
                            selected: {_sortExhibitorsByLastName},
                            onSelectionChanged: (values) {
                              setState(() {
                                _sortExhibitorsByLastName = values.first;
                              });
                            },
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          sectionTitle.isEmpty
                              ? 'Showing: ${filtered.length} entries • ${grouped.length} exhibitors'
                              : 'Showing: ${filtered.length} entries • ${grouped.length} exhibitors • $sectionTitle',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                if (filtered.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 80),
                    child: Center(
                      child: Text(
                        'No entries found for this filter.',
                        style: TextStyle(color: AppColors.headerForeground),
                      ),
                    ),
                  )
                else
                  ...exhibitorKeys.map((exKey) {
                    final exEntries = grouped[exKey] ?? [];
                    if (exEntries.isEmpty) {
                      return const SizedBox.shrink();
                    }

                    final exhibitorName = _exhibitorDisplayName(
                      exEntries.first,
                    );
                    final firstExhibitor = exEntries.first['exhibitors'];
                    final hasExhibitor = firstExhibitor is Map;
                    final exhibitorHasAccount =
                        hasExhibitor &&
                        ((firstExhibitor['owner_user_id'] ?? '')
                            .toString()
                            .trim()
                            .isNotEmpty);
                    final isExpanded = _expandedExhibitorIds.contains(exKey);

                    return Container(
                      margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(18),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: .05),
                            blurRadius: 12,
                          ),
                        ],
                      ),
                      child: _surfaceTextScope(
                        context,
                        child: ExpansionTile(
                          initiallyExpanded: isExpanded,
                          onExpansionChanged: (v) {
                            setState(() {
                              if (v) {
                                _expandedExhibitorIds.add(exKey);
                              } else {
                                _expandedExhibitorIds.remove(exKey);
                              }
                            });
                          },
                          title: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  exhibitorName,
                                  style: const TextStyle(
                                    color: AppColors.text,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              if (hasExhibitor)
                                TextButton.icon(
                                  onPressed: () =>
                                      _openEditExhibitor(exEntries.first),
                                  icon: Icon(
                                    exhibitorHasAccount
                                        ? Icons.visibility
                                        : Icons.edit,
                                    size: 18,
                                  ),
                                  label: Text(
                                    exhibitorHasAccount
                                        ? 'View Exhibitor'
                                        : 'Edit Exhibitor',
                                  ),
                                ),
                              if (hasExhibitor &&
                                  _canRefund &&
                                  !AppSession.supportReadOnly)
                                IconButton(
                                  tooltip: 'Refund & Remove Entries',
                                  icon: const Icon(Icons.currency_exchange),
                                  onPressed: () => _openRefund(exEntries.first),
                                ),
                            ],
                          ),
                          subtitle: Text(
                            '${exEntries.length} entr${exEntries.length == 1 ? 'y' : 'ies'}',
                          ),
                          children: [
                            const Divider(height: 1),
                            ...exEntries.map((e) {
                              final tattoo = (e['tattoo'] ?? '')
                                  .toString()
                                  .trim()
                                  .toUpperCase();
                              final animalName = (e['animal_name'] ?? '')
                                  .toString()
                                  .trim();
                              final breed = resultsBreedDisplayName(
                                (e['breed'] ?? '').toString(),
                                e,
                              );
                              final variety = resultsRecognitionDisplayName(
                                (e['variety'] ?? '').toString(),
                                e,
                              );
                              final furVariety = (e['fur_variety'] ?? '')
                                  .toString();
                              final className = displayClassNameForSpecies(
                                species: e['species'],
                                className: e['class_name'],
                              );
                              final sex = displaySexForSpecies(
                                species: e['species'],
                                sex: e['sex'],
                                className: e['class_name'],
                              );
                              final coopNumber = (e['coop_number'] ?? '')
                                  .toString()
                                  .trim();
                              final notes = (e['notes'] ?? '').toString();
                              final scratchedAt = e['scratched_at']?.toString();
                              final status = (e['status'] ?? '')
                                  .toString()
                                  .trim()
                                  .toLowerCase();
                              final isScratched =
                                  (scratchedAt != null &&
                                      scratchedAt.isNotEmpty) ||
                                  status == 'scratched';

                              final titleLeft = hasMeatPenId(e)
                                  ? 'Pen ID: ${e['meat_pen_id']} • ${meatPenTattooSummary(e)}'
                                  : animalName.isNotEmpty && tattoo.isNotEmpty
                                  ? '$animalName • $tattoo'
                                  : animalName.isNotEmpty
                                  ? animalName
                                  : tattoo.isEmpty
                                  ? '(no tattoo)'
                                  : tattoo;

                              final isFur = e['is_fur'] == true;

                              final subtitle = [
                                if (breed.isNotEmpty) 'Breed: $breed',
                                if (variety.isNotEmpty) 'Variety: $variety',
                                if (className.isNotEmpty) 'Class: $className',
                                if (sex.isNotEmpty) 'Sex: $sex',
                                if (coopNumber.isNotEmpty) 'Coop: $coopNumber',
                                if (isFur)
                                  furVariety.isNotEmpty
                                      ? 'Fur/Wool: $furVariety'
                                      : 'Fur/Wool',
                                if (isScratched)
                                  scratchedAt != null && scratchedAt.isNotEmpty
                                      ? 'SCRATCHED: ${_dateOnly(scratchedAt)}'
                                      : 'SCRATCHED',
                                if (notes.isNotEmpty) 'Notes: $notes',
                              ].join(' | ');

                              return ListTile(
                                title: Text(
                                  titleLeft,
                                  style: TextStyle(
                                    decoration: isScratched
                                        ? TextDecoration.lineThrough
                                        : null,
                                  ),
                                ),
                                subtitle: subtitle.isEmpty
                                    ? null
                                    : Text(subtitle),
                                isThreeLine: subtitle.length > 80,
                                trailing: PopupMenuButton<String>(
                                  tooltip: AppSession.supportReadOnly
                                      ? 'Actions while viewing as another user'
                                      : 'Actions',
                                  onSelected: (v) {
                                    if (v == 'edit') _openEdit(e);
                                    if (v == 'move') _openMove(e);
                                    if (v == 'tattoos') _updatePenTattoos(e);
                                    if (v == 'scratch') {
                                      _toggleScratch(e);
                                    }
                                    if (v == 'delete') _deleteEntry(e);
                                    if (v == 'refund') {
                                      _openRefund(e, selectEntry: true);
                                    }
                                  },
                                  itemBuilder: (_) => [
                                    if (hasMeatPenId(e) &&
                                        !AppSession.supportReadOnly &&
                                        !_showLocked &&
                                        !isScratched)
                                      PopupMenuItem(
                                        value: 'tattoos',
                                        enabled: !_penTattooDeadlinePassed,
                                        child: Text(
                                          _penTattooDeadlinePassed
                                              ? 'Tattoos — change deadline passed'
                                              : meatPenTattooAction(e),
                                        ),
                                      ),
                                    const PopupMenuItem(
                                      value: 'edit',
                                      child: Text('Edit'),
                                    ),
                                    const PopupMenuItem(
                                      value: 'move',
                                      child: Text('Move Animal'),
                                    ),
                                    PopupMenuItem(
                                      value: 'scratch',
                                      child: Text(
                                        isScratched ? 'Un-scratch' : 'Scratch',
                                      ),
                                    ),
                                    const PopupMenuItem(
                                      value: 'delete',
                                      child: Text('Remove Entry'),
                                    ),
                                    if (_canRefund &&
                                        !AppSession.supportReadOnly)
                                      const PopupMenuItem(
                                        value: 'refund',
                                        child: Text('Refund & Remove Entries'),
                                      ),
                                  ],
                                ),
                                onTap: () => _openEdit(e),
                              );
                            }),
                          ],
                        ),
                      ),
                    );
                  }),
              ],
            ),
    );
  }
}

/// Opens the standard staff entry editor used throughout RingMaster Show.
///
/// This keeps check-in corrections on the same direct-edit workflow as Entry
/// Management, without navigating staff away from the check-in process.
Future<bool?> showAdminEntryEditSheet(
  BuildContext context, {
  required Map<String, dynamic> entry,
  DateTime? judgingDate,
  Future<void> Function({
    required Map<String, dynamic> originalEntry,
    required Map<String, dynamic> updatedEntry,
  })?
  onSavedAudit,
}) {
  return showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _themedBottomSheetShell(
      context,
      child: _EditEntrySheet(
        entry: entry,
        judgingDate: judgingDate,
        onSavedAudit: onSavedAudit,
      ),
    ),
  );
}

Widget _themedBottomSheetShell(BuildContext context, {required Widget child}) {
  final gradientTheme = AppTheme.onGradientTheme(Theme.of(context));

  return Container(
    decoration: const BoxDecoration(
      gradient: AppGradients.page,
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    child: SafeArea(
      top: false,
      child: Container(
        margin: const EdgeInsets.only(top: 8),
        decoration: const BoxDecoration(
          color: Colors.transparent,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: Theme(
          data: gradientTheme,
          child: DefaultTextStyle.merge(
            style: const TextStyle(color: AppColors.headerForeground),
            child: IconTheme(
              data: const IconThemeData(color: AppColors.headerForeground),
              child: child,
            ),
          ),
        ),
      ),
    ),
  );
}

Widget _surfaceTextScope(BuildContext context, {required Widget child}) {
  return Theme(
    data: AppTheme.surfaceTheme(Theme.of(context)).copyWith(
      disabledColor: AppColors.muted,
      inputDecorationTheme: Theme.of(context).inputDecorationTheme.copyWith(
        labelStyle: const TextStyle(color: AppColors.muted),
        floatingLabelStyle: const TextStyle(
          color: AppColors.text,
          backgroundColor: AppColors.surface,
        ),
        helperStyle: const TextStyle(color: AppColors.muted),
        errorStyle: const TextStyle(color: AppColors.danger),
      ),
    ),
    child: DefaultTextStyle.merge(
      style: const TextStyle(color: AppColors.text),
      child: IconTheme(
        data: const IconThemeData(color: AppColors.text),
        child: child,
      ),
    ),
  );
}

const _entrySheetDropdownTextStyle = TextStyle(color: AppColors.text);
const _entrySheetDropdownSubtitleStyle = TextStyle(color: AppColors.muted);
const _entrySheetInputLabelStyle = TextStyle(color: AppColors.muted);

const _entrySheetFocusedInputLabelStyle = TextStyle(
  color: AppColors.text,
  fontWeight: FontWeight.w600,
);

class _EditEntrySheet extends StatefulWidget {
  final Map<String, dynamic> entry;
  final DateTime? judgingDate;
  final Future<void> Function({
    required Map<String, dynamic> originalEntry,
    required Map<String, dynamic> updatedEntry,
  })?
  onSavedAudit;

  const _EditEntrySheet({
    required this.entry,
    this.judgingDate,
    this.onSavedAudit,
  });

  @override
  State<_EditEntrySheet> createState() => _EditEntrySheetState();
}

class _EditEntrySheetState extends State<_EditEntrySheet> {
  bool _saving = false;
  bool _applyChangesToAllShowEntries = false;
  String? _msg;

  late final TextEditingController _animalName;
  late final TextEditingController _tattoo;
  late final TextEditingController _breed;
  late final TextEditingController _variety;
  late final TextEditingController _sex;
  late final TextEditingController _className;
  late final TextEditingController _notes;
  bool _isFur = false;
  late final TextEditingController _furNotes;
  late final TextEditingController _furVariety;

  String _species = 'rabbit';
  String? _breedId;
  String? _sexValue;
  String? _classValue;
  String? _furVarietyValue;

  List<Map<String, dynamic>> _breedOptions = [];
  List<Map<String, dynamic>> _varietyOptions = [];
  RecognitionCatalogLabels? _recognitionLabels;
  bool _loadingBreeds = false;
  bool _loadingVarieties = false;
  bool _isLopBreedName(String breedName) {
    return breedName.trim().toLowerCase().endsWith('lop');
  }

  List<String> get _sexOptions =>
      _species == 'rabbit' ? const ['Buck', 'Doe'] : const ['Boar', 'Sow'];

  List<String> get _classOptions {
    if (_breedOptions.isEmpty || _breedId == null) {
      return _species == 'cavy'
          ? const ['Junior', 'Intermediate', 'Senior']
          : const ['Pre-Junior', 'Junior', 'Intermediate', 'Senior'];
    }
    final breed = _breedOptions.firstWhere(
      (row) => (row['id'] ?? '').toString() == _breedId,
      orElse: () => const <String, dynamic>{},
    );
    return allowedEntryClassOptions(
      species: _species,
      classSystem: breed['class_system'],
      hasPreJunior: breed['has_prejunior'],
    );
  }

  void _clearInvalidClassSelection() {
    if (_classValue == null || _classOptions.contains(_classValue)) return;
    _classValue = null;
    _className.clear();
  }

  Future<void> _loadRecognitionLabels() async {
    final judgingDate =
        widget.judgingDate ??
        DateTime.tryParse(
          (widget.entry['recognition_judging_date'] ?? '').toString(),
        );
    if (judgingDate == null) return;

    try {
      final labels = await RecognitionCatalogLabels.load(
        supabase,
        date: judgingDate,
      );
      if (mounted) setState(() => _recognitionLabels = labels);
    } catch (_) {
      // The original entry still has its server-resolved recognition context.
    }
  }

  Future<void> _loadBreedsForSpecies({String? initialBreedName}) async {
    if (!mounted) return;
    setState(() => _loadingBreeds = true);

    try {
      final showId = (widget.entry['show_id'] ?? '').toString();
      final globalBreedsRes = await supabase
          .from('breeds')
          .select(
            'id,name,species,class_system,has_prejunior,is_active,prejunior_age_max_months,prejunior_buck_age_max_months,prejunior_doe_age_max_months',
          )
          .eq('species', _species)
          .eq('is_active', true)
          .or('local_show_id.is.null,local_show_id.eq.$showId')
          .order('name');

      final globalBreeds = (globalBreedsRes as List)
          .cast<Map<String, dynamic>>();

      final showBreedRes = await supabase
          .from('show_breeds')
          .select('breed_id,is_enabled,class_system_override')
          .eq('show_id', showId);

      final showBreedRows = (showBreedRes as List).cast<Map<String, dynamic>>();

      final showBreedMap = <String, Map<String, dynamic>>{};
      for (final row in showBreedRows) {
        final breedId = (row['breed_id'] ?? '').toString();
        if (breedId.isEmpty) continue;
        showBreedMap[breedId] = row;
      }

      final effective =
          globalBreeds
              .where((b) {
                final override = showBreedMap[(b['id'] ?? '').toString()];
                return override == null || override['is_enabled'] == true;
              })
              .map((b) {
                final override = showBreedMap[(b['id'] ?? '').toString()];
                final classSystemOverride =
                    (override?['class_system_override'] ?? '')
                        .toString()
                        .trim();
                return {
                  ...b,
                  if (classSystemOverride.isNotEmpty)
                    'class_system': classSystemOverride,
                };
              })
              .toList()
            ..sort(
              (a, b) => (a['name'] ?? '').toString().toLowerCase().compareTo(
                (b['name'] ?? '').toString().toLowerCase(),
              ),
            );

      final currentBreedName = (initialBreedName ?? _breed.text)
          .trim()
          .toLowerCase();
      final matchedBreed = effective.firstWhere(
        (b) =>
            (b['name'] ?? '').toString().trim().toLowerCase() ==
            currentBreedName,
        orElse: () => <String, dynamic>{},
      );

      if (!mounted) return;
      setState(() {
        _breedOptions = effective;
        _loadingBreeds = false;
        _breedId = matchedBreed.isEmpty ? null : matchedBreed['id']?.toString();
        _clearInvalidClassSelection();
      });

      if (_breedId != null && _breedId!.isNotEmpty) {
        await _loadVarietiesForBreed(
          _breedId!,
          initialVarietyName: _variety.text,
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingBreeds = false;
        _msg = 'Failed to load breeds: $e';
      });
    }
  }

  Future<void> _loadVarietiesForBreed(
    String breedId, {
    String? initialVarietyName,
  }) async {
    if (!mounted) return;
    setState(() {
      _loadingVarieties = true;
      _varietyOptions = [];
    });

    try {
      final matchedBreed = _breedOptions.firstWhere(
        (b) => (b['id'] ?? '').toString() == breedId,
        orElse: () => <String, dynamic>{},
      );

      final breedName = (matchedBreed['name'] ?? '').toString().trim();

      if (_species == 'cavy') {
        final cavyRowsRes = await supabase
            .from('cavy_sop_variety_order')
            .select('variety_name,variety_sort_order')
            .eq('breed_name', breedName)
            .order('variety_sort_order', ascending: true)
            .order('variety_name', ascending: true);

        final cavyRows = (cavyRowsRes as List).cast<Map<String, dynamic>>();

        final effective = <Map<String, dynamic>>[];
        final seen = <String>{};

        for (final row in cavyRows) {
          final varietyName = (row['variety_name'] ?? '').toString().trim();
          if (varietyName.isEmpty) continue;

          final key = varietyName.toLowerCase();
          if (seen.contains(key)) continue;
          seen.add(key);

          effective.add({'id': 'cavy_$key', 'name': varietyName});
        }

        final currentVariety = (initialVarietyName ?? _variety.text)
            .trim()
            .toLowerCase();
        final matchedVariety = effective.firstWhere(
          (v) =>
              (v['name'] ?? '').toString().trim().toLowerCase() ==
              currentVariety,
          orElse: () => <String, dynamic>{},
        );

        if (!mounted) return;
        setState(() {
          _varietyOptions = effective;
          _loadingVarieties = false;

          if (matchedVariety.isNotEmpty) {
            _variety.text = (matchedVariety['name'] ?? '').toString();
          } else if (effective.length == 1) {
            _variety.text = (effective.first['name'] ?? '').toString();
          } else {
            _variety.clear();
          }
        });
        return;
      }

      if (_isLopBreedName(breedName)) {
        const lopOptions = [
          {'id': 'lop_broken', 'name': 'Broken'},
          {'id': 'lop_solid', 'name': 'Solid'},
        ];

        final currentVariety = (initialVarietyName ?? _variety.text)
            .trim()
            .toLowerCase();
        final matchedVariety = lopOptions.firstWhere(
          (v) =>
              (v['name'] ?? '').toString().trim().toLowerCase() ==
              currentVariety,
          orElse: () => <String, String>{},
        );

        if (!mounted) return;
        setState(() {
          _loadingVarieties = false;
          _varietyOptions = lopOptions;
          if (matchedVariety.isNotEmpty) {
            _variety.text = (matchedVariety['name'] ?? '').toString();
          } else if (lopOptions.length == 1) {
            _variety.text = (lopOptions.first['name'] ?? '').toString();
          } else {
            _variety.clear();
          }
        });
        return;
      }

      final globalVarietiesRes = await supabase
          .from('varieties')
          .select('id,name,breed_id,is_active')
          .eq('breed_id', breedId)
          .eq('is_active', true)
          .order('name');

      final globalVarieties = (globalVarietiesRes as List)
          .cast<Map<String, dynamic>>();

      final showId = (widget.entry['show_id'] ?? '').toString();
      final showVarietiesRes = await supabase
          .from('show_varieties')
          .select('id,variety_id,custom_name,is_enabled')
          .eq('show_id', showId)
          .eq('breed_id', breedId);

      final showVarietyRows = (showVarietiesRes as List)
          .cast<Map<String, dynamic>>();

      final showVarietyByGlobalId = <String, Map<String, dynamic>>{};
      final customRows = <Map<String, dynamic>>[];

      for (final row in showVarietyRows) {
        final varietyId = row['variety_id']?.toString();
        final customName = (row['custom_name'] ?? '').toString().trim();

        if (varietyId != null && varietyId.isNotEmpty) {
          showVarietyByGlobalId[varietyId] = row;
        } else if (customName.isNotEmpty) {
          customRows.add(row);
        }
      }

      final effective = <Map<String, dynamic>>[];

      for (final global in globalVarieties) {
        final globalId = (global['id'] ?? '').toString();
        if (globalId.isEmpty) continue;

        final override = showVarietyByGlobalId[globalId];

        if (override != null) {
          if (override['is_enabled'] == true) {
            effective.add({
              'id': globalId,
              'name': (global['name'] ?? '').toString(),
            });
          }
        } else {
          effective.add({
            'id': globalId,
            'name': (global['name'] ?? '').toString(),
          });
        }
      }

      for (final row in customRows) {
        if (row['is_enabled'] == true) {
          final customName = (row['custom_name'] ?? '').toString().trim();
          if (customName.isNotEmpty) {
            effective.add({'id': 'custom_$customName', 'name': customName});
          }
        }
      }

      effective.sort(
        (a, b) => (a['name'] ?? '').toString().toLowerCase().compareTo(
          (b['name'] ?? '').toString().toLowerCase(),
        ),
      );

      final currentVariety = (initialVarietyName ?? _variety.text)
          .trim()
          .toLowerCase();
      final matchedVariety = effective.firstWhere(
        (v) =>
            (v['name'] ?? '').toString().trim().toLowerCase() == currentVariety,
        orElse: () => <String, dynamic>{},
      );

      if (!mounted) return;
      setState(() {
        _varietyOptions = effective;
        _loadingVarieties = false;

        if (matchedVariety.isNotEmpty) {
          _variety.text = (matchedVariety['name'] ?? '').toString();
        } else if (effective.length == 1) {
          _variety.text = (effective.first['name'] ?? '').toString();
        } else {
          _variety.clear();
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingVarieties = false;
        _msg = 'Failed to load varieties: $e';
      });
    }
  }

  @override
  void initState() {
    super.initState();
    _animalName = TextEditingController(
      text: (widget.entry['animal_name'] ?? '').toString().trim(),
    );
    _tattoo = TextEditingController(
      text: (widget.entry['tattoo'] ?? '').toString().trim().toUpperCase(),
    );
    _breed = TextEditingController(
      text: (widget.entry['breed'] ?? '').toString(),
    );
    _variety = TextEditingController(
      text: (widget.entry['variety'] ?? '').toString(),
    );
    _sex = TextEditingController(text: (widget.entry['sex'] ?? '').toString());
    _className = TextEditingController(
      text: (widget.entry['class_name'] ?? '').toString(),
    );
    _notes = TextEditingController(
      text: (widget.entry['notes'] ?? '').toString(),
    );
    _isFur = widget.entry['is_fur'] == true;
    _furNotes = TextEditingController(
      text: (widget.entry['fur_notes'] ?? '').toString(),
    );
    _furVariety = TextEditingController(
      text: (widget.entry['fur_variety'] ?? '').toString(),
    );

    _species = (widget.entry['species'] ?? 'rabbit')
        .toString()
        .trim()
        .toLowerCase();
    if (_species != 'cavy') _species = 'rabbit';

    final initialSex = displaySexForSpecies(
      species: _species,
      sex: _sex.text,
      className: _className.text,
    );
    _sexValue = _sexOptions.contains(initialSex)
        ? initialSex
        : _sexOptions.first;
    _sex.text = _sexValue ?? '';

    final initialClass = _className.text.trim();
    const classOptions = ['Pre-Junior', 'Junior', 'Intermediate', 'Senior'];
    _classValue = classOptions.contains(initialClass) ? initialClass : null;

    final initialFurVariety = _furVariety.text.trim();
    _furVarietyValue = ['White', 'Colored'].contains(initialFurVariety)
        ? initialFurVariety
        : null;

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      unawaited(_loadRecognitionLabels());
      await _loadBreedsForSpecies(initialBreedName: _breed.text);
    });
  }

  @override
  void dispose() {
    _animalName.dispose();
    _tattoo.dispose();
    _breed.dispose();
    _variety.dispose();
    _sex.dispose();
    _className.dispose();
    _notes.dispose();
    _furNotes.dispose();
    _furVariety.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _msg = null;
    });

    try {
      final id = widget.entry['id'].toString();

      await ShowLockService.assertShowUnlocked(
        (widget.entry['show_id'] ?? '').toString(),
      );

      final wasFurEntry = widget.entry['is_fur'] == true;
      final showId = (widget.entry['show_id'] ?? '').toString();
      final sectionId = (widget.entry['section_id'] ?? '').toString();
      final animalId = (widget.entry['animal_id'] ?? '').toString();
      final exhibitorId = (widget.entry['exhibitor_id'] ?? '').toString();
      final exhibitorUserId = (widget.entry['exhibitor_user_id'] ?? '')
          .toString()
          .trim();
      final now = DateTime.now().toUtc().toIso8601String();
      final furVariety = _furVarietyValue?.trim().isNotEmpty == true
          ? _furVarietyValue!.trim()
          : null;
      if (_classValue == null || !_classOptions.contains(_classValue)) {
        throw Exception('Select a class allowed for ${_breed.text.trim()}.');
      }
      final canonicalVariety = await _canonicalEntryVarietyName(
        species: _species,
        breedName: _breed.text,
        varietyName: _variety.text,
        breedOptions: _breedOptions,
        varietyOptions: _varietyOptions,
        showId: showId,
        breedId: _breedId,
      );

      final basePayload = <String, dynamic>{
        'animal_name': _animalName.text.trim().isEmpty
            ? null
            : _animalName.text.trim(),
        if (!hasMeatPenId(widget.entry))
          'tattoo': _tattoo.text.trim().isEmpty
              ? null
              : _tattoo.text.trim().toUpperCase(),
        'breed': _breed.text.trim().isEmpty ? null : _breed.text.trim(),
        'variety': canonicalVariety.isEmpty ? null : canonicalVariety,
        'sex': _sexValue == null || _sexValue!.trim().isEmpty
            ? null
            : _sexValue!.trim(),
        'class_name': _classValue == null || _classValue!.trim().isEmpty
            ? null
            : _classValue!.trim(),
        'notes': _notes.text.trim().isEmpty ? null : _notes.text.trim(),
        'updated_at': now,
      };

      final updatePayload = <String, dynamic>{
        ...basePayload,
        'is_fur': wasFurEntry ? _isFur : false,
        'fur_variety': wasFurEntry && _isFur ? furVariety : null,
        'fur_notes': wasFurEntry && _isFur && _furNotes.text.trim().isNotEmpty
            ? _furNotes.text.trim()
            : null,
      };

      final bulk = _applyChangesToAllShowEntries && animalId.isNotEmpty;
      if (bulk &&
          (_isFur != wasFurEntry ||
              (wasFurEntry &&
                  (furVariety != widget.entry['fur_variety'] ||
                      _furNotes.text.trim() !=
                          (widget.entry['fur_notes'] ?? '')
                              .toString()
                              .trim())))) {
        throw Exception(
          'Save Fur/Wool changes separately before editing across sections.',
        );
      }
      if (bulk) {
        if (!mounted) return;
        final sections = await chooseEntrySections(
          context,
          entry: widget.entry,
          action: 'Apply edits',
        );
        if (sections == null) {
          if (mounted) setState(() => _saving = false);
          return;
        }
        final changes = Map<String, dynamic>.from(basePayload)
          ..remove('updated_at')
          ..removeWhere((key, value) => value == widget.entry[key]);
        await EntrySectionService.apply(
          widget.entry,
          sections,
          changes: changes,
        );
      }

      debugPrint('Updating entry $id with: $updatePayload');

      final updatedRows = bulk
          ? await supabase.from('entries').select().eq('id', id)
          : await supabase
                .from('entries')
                .update(updatePayload)
                .eq('id', id)
                .select(
                  'id, animal_name, tattoo, breed, variety, sex, class_name, notes, is_fur, fur_variety, fur_notes, updated_at',
                );

      final updatedList = (updatedRows as List).cast<Map<String, dynamic>>();
      if (updatedList.isEmpty) {
        throw Exception(
          'No entry row was updated. This usually means RLS blocked the update or the entry ID was not visible to this user.',
        );
      }

      if (!wasFurEntry && _isFur) {
        await _upsertFurCompanionEntry(
          currentEntryId: id,
          showId: showId,
          sectionId: sectionId,
          animalId: animalId,
          exhibitorId: exhibitorId,
          exhibitorUserId: exhibitorUserId,
          basePayload: basePayload,
          furVariety: furVariety,
          furNotes: _furNotes.text.trim(),
        );
      }

      await widget.onSavedAudit?.call(
        originalEntry: Map<String, dynamic>.from(widget.entry),
        updatedEntry: Map<String, dynamic>.from(updatedList.first),
      );

      debugPrint('Entry update succeeded: ${updatedList.first}');

      if (!mounted) return;
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _msg = 'Save failed: $e';
      });
    }
  }

  Future<void> _upsertFurCompanionEntry({
    required String currentEntryId,
    required String showId,
    required String sectionId,
    required String animalId,
    required String exhibitorId,
    required String exhibitorUserId,
    required Map<String, dynamic> basePayload,
    required String? furVariety,
    required String furNotes,
  }) async {
    if (showId.isEmpty || sectionId.isEmpty || animalId.isEmpty) {
      throw Exception(
        'Cannot create Fur/Wool companion entry because the entry context is incomplete.',
      );
    }

    final existingRows = await supabase
        .from('entries')
        .select('id')
        .eq('show_id', showId)
        .eq('section_id', sectionId)
        .eq('animal_id', animalId)
        .eq('is_fur', true);

    final existingFurRows = (existingRows as List)
        .cast<Map<String, dynamic>>()
        .where((row) => (row['id'] ?? '').toString() != currentEntryId)
        .toList();

    final furPayload = <String, dynamic>{
      ...basePayload,
      'show_id': showId,
      'section_id': sectionId,
      'exhibitor_id': exhibitorId.isEmpty ? null : exhibitorId,
      'exhibitor_user_id': exhibitorUserId.isEmpty ? null : exhibitorUserId,
      'animal_id': animalId,
      'species': _species,
      'variety': furVariety ?? basePayload['variety'],
      'is_fur': true,
      'fur_variety': furVariety,
      'fur_notes': furNotes.isEmpty ? null : furNotes,
    };

    if (existingFurRows.isNotEmpty) {
      final furEntryId = (existingFurRows.first['id'] ?? '').toString();
      await supabase.from('entries').update(furPayload).eq('id', furEntryId);
      return;
    }

    await supabase.from('entries').insert({
      ...furPayload,
      'status': 'entered',
      'created_at': DateTime.now().toUtc().toIso8601String(),
    });
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return AppTheme.surfaceTextScope(
      context,
      child: Material(
        color: AppColors.surface,
        child: Padding(
          padding: EdgeInsets.only(
            left: 16,
            right: 16,
            top: 10,
            bottom: bottomInset + 16,
          ),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Edit Entry',
                  style: Theme.of(
                    context,
                  ).textTheme.titleLarge?.copyWith(color: AppColors.text),
                ),
                const SizedBox(height: 8),
                if (_msg != null)
                  Container(
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.red.withValues(alpha: .08),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: Colors.red.withValues(alpha: .25),
                      ),
                    ),
                    child: Semantics(
                      liveRegion: true,
                      child: Text(
                        _msg!,
                        style: const TextStyle(
                          color: AppColors.danger,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                TextField(
                  controller: _animalName,
                  enabled: !_saving,
                  style: _entrySheetDropdownTextStyle,
                  decoration: const InputDecoration(
                    labelText: 'Animal Name',
                    labelStyle: _entrySheetInputLabelStyle,
                    floatingLabelStyle: _entrySheetFocusedInputLabelStyle,
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _tattoo,
                  enabled: !_saving && !hasMeatPenId(widget.entry),
                  textCapitalization: TextCapitalization.characters,
                  inputFormatters: [UpperCaseTextFormatter()],
                  style: _entrySheetDropdownTextStyle,
                  decoration: const InputDecoration(
                    labelText: 'Tattoo / Ear #',
                    labelStyle: _entrySheetInputLabelStyle,
                    floatingLabelStyle: _entrySheetFocusedInputLabelStyle,
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                if (_loadingBreeds) const LinearProgressIndicator(),
                DropdownButtonFormField<String>(
                  initialValue: _breedId,
                  style: _entrySheetDropdownTextStyle,
                  dropdownColor: AppColors.surface,
                  iconEnabledColor: AppColors.muted,
                  iconDisabledColor: AppColors.muted,
                  decoration: const InputDecoration(
                    labelText: 'Breed',
                    border: OutlineInputBorder(),
                  ),
                  items: _breedOptions.map((b) {
                    final name = (b['name'] ?? '').toString();
                    return DropdownMenuItem<String>(
                      value: (b['id'] ?? '').toString(),
                      child: Text(
                        _recognitionLabels?.label(_species, name) ??
                            resultsBreedDisplayName(
                              name,
                              name == widget.entry['breed']
                                  ? widget.entry
                                  : null,
                            ),
                        style: _entrySheetDropdownTextStyle,
                      ),
                    );
                  }).toList(),
                  onChanged: _saving
                      ? null
                      : (value) async {
                          final selected = _breedOptions.firstWhere(
                            (b) => (b['id'] ?? '').toString() == value,
                            orElse: () => <String, dynamic>{},
                          );

                          setState(() {
                            _breedId = value;
                            _breed.text = (selected['name'] ?? '').toString();
                            _variety.clear();
                            _varietyOptions = [];
                            _clearInvalidClassSelection();
                            _msg = null;
                          });

                          if (value != null && value.isNotEmpty) {
                            await _loadVarietiesForBreed(value);
                          }
                        },
                ),
                const SizedBox(height: 10),
                if (_breedId != null && _loadingVarieties)
                  const LinearProgressIndicator(),
                DropdownButtonFormField<String>(
                  initialValue: _variety.text.trim().isEmpty
                      ? null
                      : _variety.text.trim(),
                  style: _entrySheetDropdownTextStyle,
                  dropdownColor: AppColors.surface,
                  iconEnabledColor: AppColors.muted,
                  iconDisabledColor: AppColors.muted,
                  decoration: const InputDecoration(
                    labelText: 'Variety',
                    border: OutlineInputBorder(),
                  ),
                  items: _varietyOptions.map((v) {
                    final name = (v['name'] ?? '').toString();
                    final isEntryVariety =
                        name == widget.entry['variety'] &&
                        _breed.text == widget.entry['breed'];
                    return DropdownMenuItem<String>(
                      value: name,
                      child: Text(
                        _recognitionLabels?.label(
                              _species,
                              _breed.text,
                              name,
                            ) ??
                            (isEntryVariety
                                ? resultsRecognitionDisplayName(
                                    name,
                                    widget.entry,
                                  )
                                : name),
                        style: _entrySheetDropdownTextStyle,
                      ),
                    );
                  }).toList(),
                  onChanged: (_saving || _breedId == null)
                      ? null
                      : (value) {
                          setState(() {
                            _variety.text = value ?? '';
                            _msg = null;
                          });
                        },
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  key: ValueKey('entry-class-${_breedId ?? 'none'}'),
                  initialValue: _classValue,
                  style: _entrySheetDropdownTextStyle,
                  dropdownColor: AppColors.surface,
                  iconEnabledColor: AppColors.muted,
                  iconDisabledColor: AppColors.muted,
                  decoration: const InputDecoration(
                    labelText: 'Class',
                    border: OutlineInputBorder(),
                  ),
                  items: _classOptions
                      .map(
                        (value) => DropdownMenuItem(
                          value: value,
                          child: Text(
                            value,
                            style: _entrySheetDropdownTextStyle,
                          ),
                        ),
                      )
                      .toList(),
                  onChanged: _saving
                      ? null
                      : (value) {
                          setState(() {
                            _classValue = value ?? '';
                            _className.text = _classValue ?? '';
                            _msg = null;
                          });
                        },
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: _sexValue,
                  style: _entrySheetDropdownTextStyle,
                  dropdownColor: AppColors.surface,
                  iconEnabledColor: AppColors.muted,
                  iconDisabledColor: AppColors.muted,
                  decoration: const InputDecoration(
                    labelText: 'Sex',
                    border: OutlineInputBorder(),
                  ),
                  items: _sexOptions
                      .map(
                        (sex) => DropdownMenuItem<String>(
                          value: sex,
                          child: Text(sex, style: _entrySheetDropdownTextStyle),
                        ),
                      )
                      .toList(),
                  onChanged: _saving
                      ? null
                      : (value) {
                          setState(() {
                            _sexValue = value;
                            _sex.text = value ?? '';
                            _msg = null;
                          });
                        },
                ),
                const SizedBox(height: 10),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Fur / Wool Entry'),
                  value: _isFur,
                  onChanged: _saving
                      ? null
                      : (v) => setState(() {
                          _isFur = v;
                          if (!v) {
                            _furVarietyValue = null;
                            _furVariety.clear();
                            _furNotes.clear();
                          }
                          _msg = null;
                        }),
                ),
                if ((widget.entry['animal_id'] ?? '')
                    .toString()
                    .trim()
                    .isNotEmpty)
                  buildAdminEntrySectionChoice(
                    context,
                    value: _applyChangesToAllShowEntries,
                    onChanged: _saving
                        ? null
                        : (value) => setState(
                            () =>
                                _applyChangesToAllShowEntries = value ?? false,
                          ),
                  ),
                if (_isFur) ...[
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    initialValue: _furVarietyValue,
                    style: _entrySheetDropdownTextStyle,
                    dropdownColor: AppColors.surface,
                    iconEnabledColor: AppColors.muted,
                    iconDisabledColor: AppColors.muted,
                    decoration: const InputDecoration(
                      labelText: 'Fur / Wool Class',
                      border: OutlineInputBorder(),
                    ),
                    items: const [
                      DropdownMenuItem(
                        value: 'White',
                        child: Text(
                          'White',
                          style: _entrySheetDropdownTextStyle,
                        ),
                      ),
                      DropdownMenuItem(
                        value: 'Colored',
                        child: Text(
                          'Colored',
                          style: _entrySheetDropdownTextStyle,
                        ),
                      ),
                    ],
                    onChanged: _saving
                        ? null
                        : (value) {
                            setState(() {
                              _furVarietyValue = value;
                              _furVariety.text = value ?? '';
                              _msg = null;
                            });
                          },
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _furNotes,
                    enabled: !_saving,
                    minLines: 2,
                    maxLines: 4,
                    style: _entrySheetDropdownTextStyle,
                    decoration: const InputDecoration(
                      labelText: 'Fur / Wool Notes',
                      labelStyle: _entrySheetInputLabelStyle,
                      floatingLabelStyle: _entrySheetFocusedInputLabelStyle,
                      border: OutlineInputBorder(),
                    ),
                  ),
                ],
                const SizedBox(height: 10),
                TextField(
                  controller: _notes,
                  enabled: !_saving,
                  minLines: 2,
                  maxLines: 5,
                  style: _entrySheetDropdownTextStyle,
                  decoration: const InputDecoration(
                    labelText: 'Notes',
                    labelStyle: _entrySheetInputLabelStyle,
                    floatingLabelStyle: _entrySheetFocusedInputLabelStyle,
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 14),
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.primaryButton,
                    foregroundColor: AppColors.primaryButtonText,
                    padding: const EdgeInsets.symmetric(vertical: 16),
                  ),
                  onPressed: _saving ? null : _save,
                  child: Text(_saving ? 'Saving…' : 'Save Changes'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Uses the same sheet and theme for entry management and visual review.
Widget buildAdminExhibitorSheet(
  BuildContext context, {
  required Map<String, dynamic> exhibitor,
  required String showId,
  bool readOnly = true,
  Future<Map<String, dynamic>> Function()? schoolInformationLoader,
}) => _themedBottomSheetShell(
  context,
  child: _EditExhibitorSheet(
    exhibitor: exhibitor,
    showId: showId,
    readOnly: readOnly,
    schoolInformationLoader: schoolInformationLoader,
  ),
);

class _EditExhibitorSheet extends StatefulWidget {
  final Map<String, dynamic> exhibitor;
  final String showId;
  final bool readOnly;
  final Future<Map<String, dynamic>> Function()? schoolInformationLoader;

  const _EditExhibitorSheet({
    required this.exhibitor,
    required this.showId,
    this.readOnly = false,
    this.schoolInformationLoader,
  });

  @override
  State<_EditExhibitorSheet> createState() => _EditExhibitorSheetState();
}

class _EditExhibitorSheetState extends State<_EditExhibitorSheet> {
  bool _saving = false;
  String? _msg;
  String? _exhibitorType;

  late final TextEditingController _showingName;
  late final TextEditingController _firstName;
  late final TextEditingController _lastName;
  late final TextEditingController _email;
  late final TextEditingController _phone;
  late final TextEditingController _addressLine1;
  late final TextEditingController _addressLine2;
  late final TextEditingController _city;
  late final TextEditingController _state;
  late final TextEditingController _zip;
  late final TextEditingController _arbaNumber;

  @override
  void initState() {
    super.initState();

    final type = widget.exhibitor['type']?.toString().trim().toLowerCase();
    if (type == 'adult' || type == 'youth') _exhibitorType = type;
    _showingName = TextEditingController(
      text:
          (widget.exhibitor['showing_name'] ??
                  widget.exhibitor['display_name'] ??
                  '')
              .toString()
              .trim(),
    );
    _firstName = TextEditingController(
      text: (widget.exhibitor['first_name'] ?? '').toString().trim(),
    );
    _lastName = TextEditingController(
      text: (widget.exhibitor['last_name'] ?? '').toString().trim(),
    );
    _email = TextEditingController(
      text: (widget.exhibitor['email'] ?? '').toString().trim(),
    );
    _phone = TextEditingController(
      text: (widget.exhibitor['phone'] ?? '').toString().trim(),
    );
    _addressLine1 = TextEditingController(
      text: (widget.exhibitor['address_line1'] ?? '').toString().trim(),
    );
    _addressLine2 = TextEditingController(
      text: (widget.exhibitor['address_line2'] ?? '').toString().trim(),
    );
    _city = TextEditingController(
      text: (widget.exhibitor['city'] ?? '').toString().trim(),
    );
    _state = TextEditingController(
      text: (widget.exhibitor['state'] ?? '').toString().trim().toUpperCase(),
    );
    _zip = TextEditingController(
      text: (widget.exhibitor['zip'] ?? '').toString().trim(),
    );
    _arbaNumber = TextEditingController(
      text: (widget.exhibitor['arba_number'] ?? '').toString().trim(),
    );
  }

  @override
  void dispose() {
    _showingName.dispose();
    _firstName.dispose();
    _lastName.dispose();
    _email.dispose();
    _phone.dispose();
    _addressLine1.dispose();
    _addressLine2.dispose();
    _city.dispose();
    _state.dispose();
    _zip.dispose();
    _arbaNumber.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final ownerUserId = (widget.exhibitor['owner_user_id'] ?? '')
        .toString()
        .trim();
    if (ownerUserId.isNotEmpty) {
      setState(
        () => _msg =
            'This exhibitor already has an account and cannot be edited here.',
      );
      return;
    }

    final exhibitorId = (widget.exhibitor['id'] ?? '').toString().trim();
    if (exhibitorId.isEmpty) {
      setState(() => _msg = 'Missing exhibitor ID.');
      return;
    }

    final showing = _showingName.text.trim();
    final first = _firstName.text.trim();
    final last = _lastName.text.trim();
    final email = _email.text.trim();
    final phone = _phone.text.trim();
    final addressLine1 = _addressLine1.text.trim();
    final addressLine2 = _addressLine2.text.trim();
    final city = _city.text.trim();
    final state = _state.text.trim().toUpperCase();
    final zip = _zip.text.trim();
    final arbaNumber = _arbaNumber.text.trim();

    if (showing.isEmpty && first.isEmpty && last.isEmpty) {
      setState(
        () => _msg = 'Enter at least a showing name or first/last name.',
      );
      return;
    }
    if (addressLine1.isEmpty) {
      setState(() => _msg = 'Enter address line 1.');
      return;
    }
    if (city.isEmpty) {
      setState(() => _msg = 'Enter city.');
      return;
    }
    if (state.isEmpty) {
      setState(() => _msg = 'Enter state.');
      return;
    }
    if (zip.isEmpty) {
      setState(() => _msg = 'Enter ZIP code.');
      return;
    }

    setState(() {
      _saving = true;
      _msg = null;
    });

    try {
      await ShowLockService.assertShowUnlocked(widget.showId);

      await supabase
          .from('exhibitors')
          .update({
            'showing_name': showing.isEmpty ? null : showing,
            'display_name': showing.isEmpty ? null : showing,
            'first_name': first.isEmpty ? null : first,
            'last_name': last.isEmpty ? null : last,
            'email': email.isEmpty ? null : email.toLowerCase(),
            'phone': phone.isEmpty ? null : phone,
            'address_line1': addressLine1,
            'address_line2': addressLine2.isEmpty ? null : addressLine2,
            'city': city,
            'state': state,
            'zip': zip,
            'arba_number': arbaNumber.isEmpty ? null : arbaNumber,
            if (_exhibitorType != null &&
                _exhibitorType != widget.exhibitor['type'])
              'type': _exhibitorType,
          })
          .eq('id', exhibitorId)
          .filter('owner_user_id', 'is', 'null');

      await supabase
          .from('entries')
          .update({'updated_at': DateTime.now().toUtc().toIso8601String()})
          .eq('show_id', widget.showId)
          .eq('exhibitor_id', exhibitorId)
          .limit(1);

      if (!mounted) return;
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _msg = 'Save failed: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return Padding(
      padding: EdgeInsets.only(
        left: 16,
        right: 16,
        top: 10,
        bottom: bottomInset + 16,
      ),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              widget.readOnly ? 'View Exhibitor' : 'Edit Exhibitor',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            if (widget.readOnly) ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.blue.withValues(alpha: .08),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.blue.withValues(alpha: .25)),
                ),
                child: const Text(
                  'This exhibitor has an account. Show secretaries can view the contact information here, but profile changes must be made by the exhibitor from their account.',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
            ],
            const SizedBox(height: 8),
            if (_msg != null)
              Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.red.withValues(alpha: .08),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.red.withValues(alpha: .25)),
                ),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    _msg!,
                    style: const TextStyle(
                      color: AppColors.danger,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            _surfaceTextScope(
              context,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_exhibitorType != null) ...[
                    DropdownButtonFormField<String>(
                      initialValue: _exhibitorType,
                      dropdownColor: AppColors.surface,
                      decoration: const InputDecoration(
                        labelText: 'Exhibitor Type',
                        border: OutlineInputBorder(),
                      ),
                      items: const [
                        DropdownMenuItem(value: 'adult', child: Text('Open')),
                        DropdownMenuItem(value: 'youth', child: Text('Youth')),
                      ],
                      onChanged: _saving || widget.readOnly
                          ? null
                          : (value) => setState(() => _exhibitorType = value),
                    ),
                    const SizedBox(height: 10),
                  ],
                  TextField(
                    controller: _showingName,
                    enabled: !_saving && !widget.readOnly,
                    textCapitalization: TextCapitalization.words,
                    decoration: const InputDecoration(
                      labelText: 'Showing Name',
                      helperText:
                          'Use exhibitor or group member names only. Do not enter a rabbitry name; ARBA rules do not permit it.',
                      helperMaxLines: 6,
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _firstName,
                          enabled: !_saving && !widget.readOnly,
                          textCapitalization: TextCapitalization.words,
                          decoration: const InputDecoration(
                            labelText: 'First Name',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextField(
                          controller: _lastName,
                          enabled: !_saving && !widget.readOnly,
                          textCapitalization: TextCapitalization.words,
                          decoration: const InputDecoration(
                            labelText: 'Last Name',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  if ((widget.exhibitor['id'] ?? '').toString().isNotEmpty)
                    ExhibitorSchoolInformation(
                      showId: widget.showId,
                      exhibitorId: widget.exhibitor['id'].toString(),
                      loader: widget.schoolInformationLoader,
                    ),
                  TextField(
                    controller: _email,
                    enabled: !_saving && !widget.readOnly,
                    keyboardType: TextInputType.emailAddress,
                    decoration: const InputDecoration(
                      labelText: 'Email',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _phone,
                    enabled: !_saving && !widget.readOnly,
                    keyboardType: TextInputType.phone,
                    decoration: const InputDecoration(
                      labelText: 'Phone',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _arbaNumber,
                    enabled: !_saving && !widget.readOnly,
                    decoration: const InputDecoration(
                      labelText: 'ARBA Number',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _addressLine1,
                    enabled: !_saving && !widget.readOnly,
                    textCapitalization: TextCapitalization.words,
                    decoration: const InputDecoration(
                      labelText: 'Address Line 1 *',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _addressLine2,
                    enabled: !_saving && !widget.readOnly,
                    textCapitalization: TextCapitalization.words,
                    decoration: const InputDecoration(
                      labelText: 'Address Line 2',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _city,
                    enabled: !_saving && !widget.readOnly,
                    textCapitalization: TextCapitalization.words,
                    decoration: const InputDecoration(
                      labelText: 'City *',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        flex: 2,
                        child: TextField(
                          controller: _state,
                          enabled: !_saving && !widget.readOnly,
                          textCapitalization: TextCapitalization.characters,
                          inputFormatters: [UpperCaseTextFormatter()],
                          decoration: const InputDecoration(
                            labelText: 'State *',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        flex: 3,
                        child: TextField(
                          controller: _zip,
                          enabled: !_saving && !widget.readOnly,
                          decoration: const InputDecoration(
                            labelText: 'ZIP Code *',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            if (widget.readOnly)
              OutlinedButton(
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                ),
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Close'),
              )
            else
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.primaryButton,
                  foregroundColor: AppColors.primaryButtonText,
                  padding: const EdgeInsets.symmetric(vertical: 16),
                ),
                onPressed: _saving ? null : _save,
                child: Text(_saving ? 'Saving…' : 'Save Exhibitor'),
              ),
          ],
        ),
      ),
    );
  }
}

class _MoveEntrySheet extends StatefulWidget {
  final Map<String, dynamic> entry;
  final List<Map<String, dynamic>> sections;

  const _MoveEntrySheet({required this.entry, required this.sections});

  @override
  State<_MoveEntrySheet> createState() => _MoveEntrySheetState();
}

class _MoveEntrySheetState extends State<_MoveEntrySheet> {
  bool _saving = false;
  String? _msg;

  String? _sectionId;

  @override
  void initState() {
    super.initState();
    final currentId = widget.entry['section_id']?.toString();
    final breed = widget.entry['breed'];
    final current = widget.sections.where(
      (section) => section['id']?.toString() == currentId,
    );
    _sectionId = current.isNotEmpty && sectionAllowsBreed(current.first, breed)
        ? currentId
        : null;
  }

  String _sectionLabel(Map<String, dynamic> s) {
    final dn = (s['display_name'] ?? '').toString().trim();
    if (dn.isNotEmpty) return dn;

    final letter = (s['letter'] ?? '').toString().toUpperCase();
    return letter.isEmpty ? 'Section' : 'Show $letter';
  }

  Future<void> _save() async {
    final entryId = widget.entry['id']?.toString() ?? '';
    if (entryId.isEmpty) return;

    if (_sectionId == null || _sectionId!.isEmpty) {
      setState(() => _msg = 'Select a section.');
      return;
    }

    setState(() {
      _saving = true;
      _msg = null;
    });

    try {
      await ShowLockService.assertShowUnlocked(
        (widget.entry['show_id'] ?? '').toString(),
      );
      await supabase
          .from('entries')
          .update({
            'section_id': _sectionId,
            'updated_at': DateTime.now().toUtc().toIso8601String(),
          })
          .eq('id', entryId);

      if (!mounted) return;
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _msg = 'Move failed: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return Padding(
      padding: EdgeInsets.only(
        left: 16,
        right: 16,
        top: 10,
        bottom: bottomInset + 16,
      ),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Move Animal', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 8),
            if (_msg != null)
              Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.red.withValues(alpha: .08),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.red.withValues(alpha: .25)),
                ),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    _msg!,
                    style: const TextStyle(
                      color: AppColors.danger,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            AppTheme.surfaceTextScope(
              context,
              child: DropdownButtonFormField<String>(
                initialValue: _sectionId,
                decoration: const InputDecoration(
                  labelText: 'Move to section',
                  border: OutlineInputBorder(),
                ),
                items: widget.sections
                    .where(
                      (section) =>
                          sectionAllowsBreed(section, widget.entry['breed']),
                    )
                    .map(
                      (s) => DropdownMenuItem<String>(
                        value: s['id']?.toString(),
                        child: Text(_sectionLabel(s)),
                      ),
                    )
                    .toList(),
                onChanged: _saving
                    ? null
                    : (v) => setState(() => _sectionId = v),
              ),
            ),
            const SizedBox(height: 12),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.primaryButton,
                foregroundColor: AppColors.primaryButtonText,
                padding: const EdgeInsets.symmetric(vertical: 16),
              ),
              onPressed: _saving ? null : _save,
              child: Text(_saving ? 'Moving…' : 'Save Move'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Shared entry point keeps the complete form testable with its real theme.
Widget buildAdminAddEntrySheet(
  BuildContext context, {
  required String showId,
  required List<Map<String, dynamic>> sections,
  String? initialSectionId,
}) => _themedBottomSheetShell(
  context,
  child: Theme(
    data: AppTheme.onGradientTheme(Theme.of(context)).copyWith(
      disabledColor: AppColors.headerForeground.withValues(alpha: .82),
      inputDecorationTheme: Theme.of(context).inputDecorationTheme.copyWith(
        labelStyle: const TextStyle(color: AppColors.muted),
        hintStyle: const TextStyle(color: AppColors.muted),
        floatingLabelStyle: const TextStyle(
          color: AppColors.text,
          backgroundColor: AppColors.surface,
        ),
        helperStyle: const TextStyle(color: AppColors.headerForeground),
        errorStyle: const TextStyle(color: AppColors.headerForeground),
      ),
    ),
    child: _AdminAddEntrySheet(
      showId: showId,
      sections: sections,
      initialSectionId: initialSectionId,
    ),
  ),
);

class _AdminAddEntrySheet extends StatefulWidget {
  final String showId;
  final List<Map<String, dynamic>> sections;
  final String? initialSectionId;

  const _AdminAddEntrySheet({
    required this.showId,
    required this.sections,
    required this.initialSectionId,
  });

  @override
  State<_AdminAddEntrySheet> createState() => _AdminAddEntrySheetState();
}

class _AdminAddEntrySheetState extends State<_AdminAddEntrySheet> {
  DateTime? _showDate;
  bool _loading = true;
  bool _saving = false;
  bool get _allowNameOnlyManualExhibitors =>
      allowsNameOnlyManualExhibitors(widget.showId);
  String? _msg;

  List<Map<String, dynamic>> _exhibitors = [];
  List<Map<String, dynamic>> _directoryExhibitors = [];
  List<Map<String, dynamic>> _animals = [];
  final Set<String> _savedSectionIdsDuringSession = <String>{};

  String? _exhibitorId;
  // Directory search results are intentionally transient. Keep the selected
  // record separately so an async refresh cannot turn a visibly selected
  // exhibitor back into an unselected one.
  Map<String, dynamic>? _selectedExhibitorRecord;
  String? _sectionId;
  final Set<String> _selectedSectionIds = <String>{};
  Map<String, dynamic>? _animal;

  bool _addNewExhibitor = false;
  bool _useLocalAnimal = false;

  final _showingName = TextEditingController();
  bool _showingNameWasManuallyEdited = false;
  final _firstName = TextEditingController();
  final _lastName = TextEditingController();
  final _email = TextEditingController();
  bool _noEmail = false;
  final _phone = TextEditingController();
  final _arbaNumber = TextEditingController();
  final _exhibitorSearch = TextEditingController();
  final _exhibitorSearchFocus = FocusNode();
  Timer? _directorySearchDebounce;
  int _directorySearchRequest = 0;
  bool _refreshingExhibitorAutocomplete = false;
  final _addressLine1 = TextEditingController();
  final _addressLine2 = TextEditingController();
  final _city = TextEditingController();
  final _state = TextEditingController();
  final _zip = TextEditingController();

  String _exhibitorType = 'adult';
  String _species = 'rabbit';

  final _animalName = TextEditingController();
  final _tattoo = TextEditingController();
  final _breed = TextEditingController();
  final _breedSearchFocus = FocusNode();
  final _variety = TextEditingController();
  final _varietySearchFocus = FocusNode();
  final _sex = TextEditingController();
  final _sexFocus = FocusNode();
  final _classFocus = FocusNode();

  String? _breedId;
  String? _sexValue;
  String? _classValue;
  String? _furVarietyValue;

  List<Map<String, dynamic>> _breedOptions = [];
  List<Map<String, dynamic>> _varietyOptions = [];
  final Map<String, Map<String, dynamic>> _commercialByCode = {};

  static const List<Map<String, String>> _commercialDefaults = [
    {'class_code': 'single_fryer', 'display_name': 'Single Fryers'},
    {'class_code': 'roaster', 'display_name': 'Roasters'},
    {'class_code': 'stewer', 'display_name': 'Stewers'},
    {'class_code': 'meat_pen', 'display_name': 'Meat Pens'},
  ];

  bool _loadingBreeds = false;
  bool _loadingVarieties = false;

  final _className = TextEditingController();
  final _furNotes = TextEditingController();

  bool _isFur = false;

  Map<String, dynamic> _sectionById(String id) {
    return widget.sections.firstWhere(
      (x) => x['id']?.toString() == id,
      orElse: () => <String, dynamic>{},
    );
  }

  String _sectionKindById(String id) {
    final s = _sectionById(id);
    return (s['kind'] ?? '').toString().toLowerCase();
  }

  String _sectionDisplayLabelById(String id) {
    final s = _sectionById(id);
    final dn = (s['display_name'] ?? '').toString().trim();
    final letter = (s['letter'] ?? '').toString().trim();
    if (dn.isNotEmpty && letter.isNotEmpty) return '$dn ($letter)';
    if (dn.isNotEmpty) return dn;
    if (letter.isNotEmpty) return 'Show $letter';
    return 'Section';
  }

  @override
  void initState() {
    super.initState();
    _sectionId = widget.initialSectionId;
    if (_sectionId != null && _sectionId!.isNotEmpty) {
      _selectedSectionIds.add(_sectionId!);
    }
    _sexValue = null;
    _sex.clear();
    _className.text = _classValue ?? '';
    _loadExhibitors();
    _firstName.addListener(_autoFillShowingName);
    _lastName.addListener(_autoFillShowingName);
    _exhibitorSearch.addListener(() {
      if (!_refreshingExhibitorAutocomplete) {
        _scheduleDirectoryExhibitorSearch(_exhibitorSearch.text);
      }
      if (mounted) setState(() {});
    });

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await Future.wait([_loadBreedsForSpecies(), _loadCommercialClasses()]);
    });
  }

  Future<void> _loadCommercialClasses() async {
    try {
      final rows = await supabase
          .from('show_commercial_classes')
          .select('class_code,display_name,is_enabled,sort_order')
          .eq('show_id', widget.showId)
          .eq('is_enabled', true)
          .order('sort_order');

      if (!mounted) return;
      setState(() {
        _commercialByCode
          ..clear()
          ..addEntries(
            (rows as List)
                .whereType<Map>()
                .map((raw) {
                  final row = Map<String, dynamic>.from(raw);
                  return MapEntry((row['class_code'] ?? '').toString(), row);
                })
                .where((entry) => entry.key.isNotEmpty),
          );
      });
    } catch (_) {
      // A show without commercial classes should retain the regular manual
      // entry workflow instead of failing to open this sheet.
    }
  }

  String _commercialLabel(String classCode) {
    final configured = (_commercialByCode[classCode]?['display_name'] ?? '')
        .toString()
        .trim();
    if (configured.isNotEmpty) return configured;
    return _commercialDefaults.firstWhere(
          (row) => row['class_code'] == classCode,
          orElse: () => const {},
        )['display_name'] ??
        classCode;
  }

  bool _sectionAllowsMeatClasses(String sectionId) {
    final section = _sectionById(sectionId);
    return section['breed_scope']?.toString().toLowerCase() == 'meat_only' ||
        section['allow_meat_classes'] == true;
  }

  bool get _hasSelectedMeatSection =>
      _selectedSectionIds.isNotEmpty &&
      _selectedSectionIds.any(_sectionAllowsMeatClasses);

  Future<void> _selectRabbitForCommercialEntry(String classCode) async {
    final rabbits = _animals
        .where(
          (animal) =>
              (animal['species'] ?? '').toString().trim().toLowerCase() ==
              'rabbit',
        )
        .toList();

    final selected = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Select Rabbit for ${_commercialLabel(classCode)}'),
        content: SizedBox(
          width: 440,
          child: rabbits.isEmpty
              ? const Text(
                  'No saved rabbits were found for this exhibitor. '
                  'Add one below to enter this commercial class.',
                )
              : ListView.builder(
                  shrinkWrap: true,
                  itemCount: rabbits.length,
                  itemBuilder: (_, index) {
                    final rabbit = rabbits[index];
                    return ListTile(
                      leading: const Icon(Icons.pets),
                      title: Text(_animalLabel(rabbit)),
                      onTap: () => Navigator.pop(dialogContext, rabbit),
                    );
                  },
                ),
        ),
        actions: [
          OutlinedButton.icon(
            onPressed: () => Navigator.pop(dialogContext, <String, dynamic>{
              '_add_new_rabbit': true,
            }),
            icon: const Icon(Icons.add),
            label: const Text('Add New Rabbit'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
        ],
      ),
    );

    if (selected == null || !mounted) return;
    if (selected['_add_new_rabbit'] == true) {
      setState(() {
        _useLocalAnimal = true;
        _animal = null;
        _species = 'rabbit';
        _animalName.clear();
        _tattoo.clear();
        _breed.clear();
        _variety.clear();
        _breedId = null;
        _sexValue = null;
        _sex.clear();
        _classValue = 'commercial:$classCode';
        _className.clear();
        _isFur = false;
        _msg =
            'Enter the rabbit details below, then save the commercial entry.';
      });
      await _loadBreedsForSpecies();
      return;
    }
    setState(() {
      _useLocalAnimal = false;
      _animal = selected;
      final savedSex = (selected['sex'] ?? '').toString().trim();
      if (savedSex.isNotEmpty) {
        _sexValue = savedSex;
        _sex.text = savedSex;
      }
      _classValue = 'commercial:$classCode';
      _className.clear();
      _isFur = false;
      _msg = null;
    });
  }

  Widget _buildCommercialEntriesCard() {
    if (!_hasSelectedMeatSection || _commercialByCode.isEmpty) {
      return const SizedBox.shrink();
    }

    final hasExhibitor = _exhibitorId?.isNotEmpty == true;
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(top: 14),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Commercial Entries',
            style: const TextStyle(
              color: AppColors.text,
              fontSize: 20,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            hasExhibitor
                ? 'Choose a class to enter a rabbit in this commercial section.'
                : 'Select an exhibitor first.',
            style: const TextStyle(color: AppColors.muted),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final code in _commercialByCode.keys.where(
                (code) => code != 'meat_pen',
              ))
                OutlinedButton.icon(
                  onPressed:
                      (_saving || AppSession.supportReadOnly || !hasExhibitor)
                      ? null
                      : () => _selectRabbitForCommercialEntry(code),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.text,
                    disabledForegroundColor: AppColors.muted,
                  ),
                  icon: const Icon(Icons.add, size: 18),
                  label: Text('Add ${_commercialLabel(code)}'),
                ),
              if (_commercialByCode.containsKey('meat_pen'))
                OutlinedButton.icon(
                  onPressed:
                      (_saving ||
                          AppSession.supportReadOnly ||
                          _exhibitorId == null ||
                          !_hasSelectedMeatSection)
                      ? null
                      : _openSecretaryMeatPenDialog,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.text,
                    disabledForegroundColor: AppColors.muted,
                  ),
                  icon: const Icon(Icons.set_meal, size: 18),
                  label: Text('Add ${_commercialLabel('meat_pen')}'),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _openSecretaryMeatPenDialog() async {
    final input = await showMeatPenDialog(context, showId: widget.showId);
    if (input == null) return;
    try {
      await _saveSecretaryMeatPen(
        breed: input.breed,
        variety: input.variety,
        tattoos: input.tattoos,
        usesPenId: input.usesPenId,
      );
    } catch (e) {
      if (mounted) setState(() => _msg = 'Meat Pen entry failed: $e');
    }
  }

  Future<void> _saveSecretaryMeatPen({
    required String breed,
    required String variety,
    required List<String> tattoos,
    required bool usesPenId,
  }) async {
    final exhibitorId = _exhibitorId;
    if (exhibitorId == null || exhibitorId.isEmpty) {
      throw Exception('Select an exhibitor first.');
    }
    final sections = _selectedSectionIds
        .where(_sectionAllowsMeatClasses)
        .toList();
    if (sections.isEmpty || sections.length != _selectedSectionIds.length) {
      throw Exception('Select only sections that allow Meat Classes.');
    }
    final exhibitor = _selectedExhibitor();
    final ownerUserId = (exhibitor?['owner_user_id'] ?? '').toString().trim();
    final now = DateTime.now().toUtc().toIso8601String();
    await supabase.from('entries').insert([
      for (final sectionId in sections)
        {
          'show_id': widget.showId,
          'section_id': sectionId,
          'exhibitor_id': exhibitorId,
          'exhibitor_user_id': ownerUserId.isEmpty ? null : ownerUserId,
          'animal_id': null,
          'species': 'rabbit',
          if (usesPenId)
            'meat_pen_tattoos': tattoos
          else
            'tattoo': tattoos.join(' / '),
          'breed': breed,
          'variety': variety,
          'sex': null,
          'class_name': 'Meat Pen',
          'is_fur': false,
          'status': 'entered',
          'created_at': now,
          'updated_at': now,
        },
    ]);
    if (!mounted) return;
    setState(() {
      _savedSectionIdsDuringSession.addAll(sections);
      _msg = 'Meat Pen added.';
    });
  }

  @override
  void dispose() {
    _showingName.dispose();
    _firstName.dispose();
    _lastName.dispose();
    _email.dispose();
    _phone.dispose();
    _arbaNumber.dispose();
    _exhibitorSearch.dispose();
    _exhibitorSearchFocus.dispose();
    _directorySearchDebounce?.cancel();
    _addressLine1.dispose();
    _addressLine2.dispose();
    _city.dispose();
    _state.dispose();
    _zip.dispose();
    _animalName.dispose();
    _tattoo.dispose();
    _breed.dispose();
    _breedSearchFocus.dispose();
    _variety.dispose();
    _varietySearchFocus.dispose();
    _sex.dispose();
    _sexFocus.dispose();
    _classFocus.dispose();
    _className.dispose();
    _furNotes.dispose();
    super.dispose();
  }

  List<Map<String, dynamic>> _filteredExhibitors([String? searchText]) {
    final query = (searchText ?? _exhibitorSearch.text).trim().toLowerCase();
    final exhibitorsById = <String, Map<String, dynamic>>{
      for (final exhibitor in _exhibitors)
        (exhibitor['id'] ?? '').toString(): exhibitor,
      for (final exhibitor in _directoryExhibitors)
        (exhibitor['id'] ?? '').toString(): exhibitor,
    }..remove('');
    final candidates = exhibitorsById.values;
    if (query.isEmpty) return candidates.toList();

    final matches =
        candidates.where((e) {
          final haystack =
              [
                    _exhibitorName(e),
                    _exhibitorLabel(e),
                    e['first_name'],
                    e['last_name'],
                    e['showing_name'],
                    e['display_name'],
                    e['email'],
                    e['phone'],
                    e['arba_number'],
                    e['city'],
                    e['state'],
                    e['zip'],
                  ]
                  .where((v) => v != null)
                  .map((v) => v.toString().toLowerCase())
                  .join(' ');

          return haystack.contains(query);
        }).toList()..sort(
          (a, b) => _exhibitorName(
            a,
          ).toLowerCase().compareTo(_exhibitorName(b).toLowerCase()),
        );
    return matches;
  }

  void _scheduleDirectoryExhibitorSearch(String rawQuery) {
    _directorySearchDebounce?.cancel();
    final query = rawQuery.trim();
    if (query.length < 2) {
      if (_directoryExhibitors.isNotEmpty && mounted) {
        setState(() => _directoryExhibitors = []);
      }
      return;
    }

    _directorySearchDebounce = Timer(
      const Duration(milliseconds: 250),
      () => _searchRegisteredExhibitors(query),
    );
  }

  Future<void> _searchRegisteredExhibitors(String query) async {
    final request = ++_directorySearchRequest;
    try {
      final rows = await supabase.rpc(
        'search_registered_exhibitors_for_show',
        params: {'p_show_id': widget.showId, 'p_search': query},
      );
      if (!mounted || request != _directorySearchRequest) return;
      setState(() {
        _directoryExhibitors = (rows as List)
            .whereType<Map>()
            .map((row) => Map<String, dynamic>.from(row))
            .toList();
      });

      // RawAutocomplete recomputes its option overlay when its text controller
      // notifies listeners. Trigger that refresh after the directory response,
      // without replacing the widget (which would discard keyboard focus).
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _exhibitorSearch.text.trim() != query) return;
        _refreshingExhibitorAutocomplete = true;
        final currentValue = _exhibitorSearch.value;
        final nextComposing = currentValue.composing == TextRange.empty
            ? const TextRange(start: 0, end: 0)
            : TextRange.empty;
        _exhibitorSearch.value = currentValue.copyWith(
          composing: nextComposing,
        );
        _refreshingExhibitorAutocomplete = false;
      });
    } catch (_) {
      // Keep current-show and local exhibitors available if the optional
      // directory search cannot be loaded.
    }
  }

  void _selectExhibitor(Map<String, dynamic> exhibitor) {
    final id = (exhibitor['id'] ?? '').toString();
    if (id.isEmpty) return;

    setState(() {
      _exhibitorId = id;
      _selectedExhibitorRecord = Map<String, dynamic>.from(exhibitor);
      _exhibitorSearch.text = _exhibitorLabel(exhibitor);
      _animal = null;
      _animals = [];
      _msg = null;
    });

    _loadAnimalsForSelectedExhibitor();
  }

  void _autoFillShowingName() {
    if (_showingNameWasManuallyEdited) return;

    final first = _firstName.text.trim();
    final last = _lastName.text.trim();

    final combined = [first, last].where((value) => value.isNotEmpty).join(' ');

    if (_showingName.text != combined) {
      _showingName.value = TextEditingValue(
        text: combined,
        selection: TextSelection.collapsed(offset: combined.length),
      );
    }
  }

  Future<void> _openSharedAnimalEditorForAdd() async {
    final exhibitor = _selectedExhibitor();
    if (exhibitor == null) {
      setState(() => _msg = 'Select an exhibitor before adding an animal.');
      return;
    }

    // Do not open the shared animal editor here. That editor runs as the
    // logged-in show secretary, so it saves the animal under the secretary's
    // account. This admin flow needs to collect the animal details inline and
    // let _save() attach the animal to the selected exhibitor account.
    setState(() {
      _useLocalAnimal = true;
      _animal = null;
      _msg = 'Enter the animal details below, then save the entry.';
    });
    // Breed settings may have changed while this entry sheet was open.
    // Refresh before offering the manual animal breed picker.
    await _loadBreedsForSpecies();
  }

  Future<Map<String, dynamic>?> _findExistingShowExhibitor() async {
    final showing = _showingName.text.trim();
    final first = _firstName.text.trim();
    final last = _lastName.text.trim();
    final email = _noEmail ? '' : _email.text.trim().toLowerCase();
    final phone = _phone.text.trim();
    final phoneDigits = _digitsOnly(phone);
    final arbaNumber = _arbaNumber.text.trim();
    final addressLine1 = _addressLine1.text.trim();
    final zip = _zip.text.trim();

    if (showing.isEmpty &&
        first.isEmpty &&
        last.isEmpty &&
        email.isEmpty &&
        phoneDigits.isEmpty &&
        arbaNumber.isEmpty &&
        addressLine1.isEmpty &&
        zip.isEmpty) {
      return null;
    }

    const selectColumns =
        'id,showing_name,display_name,first_name,last_name,email,phone,address_line1,address_line2,city,state,zip,arba_number,type,owner_user_id,is_active,is_local_only,created_for_show_id,is_merged,merged_into_exhibitor_id';
    final candidatesById = <String, Map<String, dynamic>>{};

    void addCandidateRows(dynamic rows) {
      if (rows is! List) return;
      for (final raw in rows) {
        if (raw is! Map) continue;
        final candidate = Map<String, dynamic>.from(raw);
        final id = (candidate['id'] ?? '').toString().trim();
        if (id.isEmpty) continue;
        candidatesById[id] = candidate;
      }
    }

    if (showing.isNotEmpty) {
      final rows = await supabase
          .from('exhibitors')
          .select(selectColumns)
          .or('is_active.is.null,is_active.eq.true')
          .or('is_merged.is.null,is_merged.eq.false')
          .eq('showing_name', showing)
          .limit(25);
      addCandidateRows(rows);

      final displayNameRows = await supabase
          .from('exhibitors')
          .select(selectColumns)
          .or('is_active.is.null,is_active.eq.true')
          .or('is_merged.is.null,is_merged.eq.false')
          .eq('display_name', showing)
          .limit(25);
      addCandidateRows(displayNameRows);
    }

    if (first.isNotEmpty && last.isNotEmpty) {
      final rows = await supabase
          .from('exhibitors')
          .select(selectColumns)
          .or('is_active.is.null,is_active.eq.true')
          .or('is_merged.is.null,is_merged.eq.false')
          .eq('first_name', first)
          .eq('last_name', last)
          .limit(25);
      addCandidateRows(rows);
    }

    if (email.isNotEmpty) {
      final rows = await supabase
          .from('exhibitors')
          .select(selectColumns)
          .or('is_active.is.null,is_active.eq.true')
          .or('is_merged.is.null,is_merged.eq.false')
          .eq('email', email)
          .limit(25);
      addCandidateRows(rows);
    }

    if (phone.isNotEmpty) {
      final rows = await supabase
          .from('exhibitors')
          .select(selectColumns)
          .or('is_active.is.null,is_active.eq.true')
          .or('is_merged.is.null,is_merged.eq.false')
          .eq('phone', phone)
          .limit(25);
      addCandidateRows(rows);
    }

    if (phoneDigits.isNotEmpty && phoneDigits != phone) {
      final rows = await supabase
          .from('exhibitors')
          .select(selectColumns)
          .or('is_active.is.null,is_active.eq.true')
          .or('is_merged.is.null,is_merged.eq.false')
          .eq('phone', phoneDigits)
          .limit(25);
      addCandidateRows(rows);
    }

    if (arbaNumber.isNotEmpty) {
      final rows = await supabase
          .from('exhibitors')
          .select(selectColumns)
          .or('is_active.is.null,is_active.eq.true')
          .or('is_merged.is.null,is_merged.eq.false')
          .eq('arba_number', arbaNumber)
          .limit(25);
      addCandidateRows(rows);
    }

    final candidates = candidatesById.values.toList();
    if (candidates.isEmpty) return null;

    final sameShowMatches = candidates
        .where(
          (candidate) =>
              (candidate['created_for_show_id'] ?? '').toString() ==
                  widget.showId &&
              _existingExhibitorMatchesEnteredIdentity(candidate),
        )
        .toList();
    if (sameShowMatches.isNotEmpty) {
      return await _confirmExistingExhibitor(
        _bestExistingExhibitorCandidate(sameShowMatches),
      );
    }

    final identityMatches = candidates
        .where(_existingExhibitorMatchesEnteredIdentity)
        .toList();
    if (identityMatches.isNotEmpty) {
      return await _confirmExistingExhibitor(
        _bestExistingExhibitorCandidate(identityMatches),
      );
    }

    return null;
  }

  Future<Map<String, dynamic>?> _confirmExistingExhibitor(
    Map<String, dynamic> candidate,
  ) async {
    if (!mounted) return null;
    final useExisting = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => Theme(
        data: AppTheme.surfaceDialogTheme(Theme.of(dialogContext)),
        child: AlertDialog(
          title: const Text('Possible existing exhibitor'),
          content: Text(
            '${_exhibitorName(candidate)}\n${candidate['address_line1'] ?? ''}\n${candidate['city'] ?? ''}, ${candidate['state'] ?? ''} ${candidate['zip'] ?? ''}\nPhone: ${candidate['phone'] ?? ''}\nARBA: ${candidate['arba_number'] ?? ''}\n\nUse this exhibitor for the entry? This does not transfer account ownership.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Different exhibitor'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Use existing exhibitor'),
            ),
          ],
        ),
      ),
    );
    if (useExisting == null) {
      throw Exception('Entry was not saved. Review the exhibitor details.');
    }
    return useExisting ? candidate : null;
  }

  Map<String, dynamic> _bestExistingExhibitorCandidate(
    List<Map<String, dynamic>> candidates,
  ) {
    final wantedType = _exhibitorType.trim().toLowerCase();
    for (final candidate in candidates) {
      final type = (candidate['type'] ?? '').toString().trim().toLowerCase();
      if (wantedType.isNotEmpty && type == wantedType) {
        return candidate;
      }
    }
    return candidates.first;
  }

  bool _existingExhibitorMatchesEnteredIdentity(
    Map<String, dynamic> candidate,
  ) {
    if (_candidateNameMatchesEnteredName(candidate)) return true;

    // ARBA numbers identify the exhibitor. Family contact/address fields do
    // not: siblings often share phone, email, and address.
    final arbaNumber = _arbaNumber.text.trim().toLowerCase();
    final candidateArba = (candidate['arba_number'] ?? '')
        .toString()
        .trim()
        .toLowerCase();
    if (arbaNumber.isNotEmpty && candidateArba == arbaNumber) return true;

    return false;
  }

  bool _candidateNameMatchesEnteredName(Map<String, dynamic> candidate) {
    String normalize(String value) =>
        value.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();

    final showing = normalize(_showingName.text);
    final first = normalize(_firstName.text);
    final last = normalize(_lastName.text);

    final candidateShowing = normalize(
      (candidate['showing_name'] ?? '').toString(),
    );
    final candidateDisplay = normalize(
      (candidate['display_name'] ?? '').toString(),
    );
    final candidateFirst = normalize(
      (candidate['first_name'] ?? '').toString(),
    );
    final candidateLast = normalize((candidate['last_name'] ?? '').toString());

    final nameMatches =
        (showing.isNotEmpty &&
            (candidateShowing == showing || candidateDisplay == showing)) ||
        (first.isNotEmpty &&
            last.isNotEmpty &&
            candidateFirst == first &&
            candidateLast == last);
    return manualExhibitorIdentityMatches(
      nameMatches: nameMatches,
      email: _noEmail ? '' : _email.text,
      phone: _phone.text,
      address: _addressLine1.text,
      zip: _zip.text,
      arbaNumber: _arbaNumber.text,
      candidate: candidate,
    );
  }

  String _digitsOnly(String value) => value.replaceAll(RegExp(r'\D'), '');

  Future<void> _loadExhibitors() async {
    try {
      final exhibitorsById = <String, Map<String, dynamic>>{};

      // Always load exhibitors already entered in this show through the entries
      // relationship. Show staff can see these entry-linked exhibitor snapshots
      // even when RLS does not allow a broad select from public.exhibitors.
      final entryRows = await supabase
          .from('entries')
          .select(
            'exhibitor_id,exhibitors!entries_exhibitor_id_fkey(id,showing_name,display_name,first_name,last_name,email,phone,address_line1,address_line2,city,state,zip,arba_number,type,owner_user_id,is_active,is_local_only,created_for_show_id,is_merged,merged_into_exhibitor_id)',
          )
          .eq('show_id', widget.showId)
          .not('exhibitor_id', 'is', null);

      for (final rawRow in (entryRows as List)) {
        if (rawRow is! Map) continue;
        final row = Map<String, dynamic>.from(rawRow);
        final rawExhibitor = row['exhibitors'];
        if (rawExhibitor is! Map) continue;

        final exhibitor = Map<String, dynamic>.from(rawExhibitor);
        final id = (exhibitor['id'] ?? row['exhibitor_id'] ?? '')
            .toString()
            .trim();
        if (id.isEmpty) continue;

        final isMerged = exhibitor['is_merged'] == true;
        final isActive = exhibitor['is_active'];
        if (isMerged || isActive == false) continue;

        exhibitorsById[id] = exhibitor;
      }

      // Include show-local/manual exhibitors even before they have entries.
      // These rows are created with created_for_show_id and owner_user_id null,
      // so they will not appear through the entries relationship yet.
      try {
        final showLocalRows = await supabase
            .from('exhibitors')
            .select(
              'id,showing_name,display_name,first_name,last_name,email,phone,address_line1,address_line2,city,state,zip,arba_number,type,owner_user_id,is_active,is_local_only,created_for_show_id,is_merged,merged_into_exhibitor_id',
            )
            .eq('created_for_show_id', widget.showId)
            .or('is_active.is.null,is_active.eq.true')
            .or('is_merged.is.null,is_merged.eq.false')
            .order('display_name', ascending: true);

        for (final rawExhibitor in (showLocalRows as List)) {
          if (rawExhibitor is! Map) continue;
          final exhibitor = Map<String, dynamic>.from(rawExhibitor);
          final id = (exhibitor['id'] ?? '').toString().trim();
          if (id.isEmpty) continue;
          exhibitorsById[id] = exhibitor;
        }
      } catch (_) {
        // Some RLS paths only expose exhibitors through entries. Keep loading
        // whatever is available rather than failing the whole sheet.
      }

      // Also include any additional exhibitor rows the current user's RLS
      // permissions allow, without losing the entry-linked exhibitors above.
      try {
        final directRows = await supabase
            .from('exhibitors')
            .select(
              'id,showing_name,display_name,first_name,last_name,email,phone,address_line1,address_line2,city,state,zip,arba_number,type,owner_user_id,is_active,is_local_only,created_for_show_id,is_merged,merged_into_exhibitor_id',
            )
            .or('is_active.is.null,is_active.eq.true')
            .or('is_merged.is.null,is_merged.eq.false')
            .order('display_name', ascending: true);

        for (final rawExhibitor in (directRows as List)) {
          if (rawExhibitor is! Map) continue;
          final exhibitor = Map<String, dynamic>.from(rawExhibitor);
          final id = (exhibitor['id'] ?? '').toString().trim();
          if (id.isEmpty) continue;
          exhibitorsById[id] = exhibitor;
        }
      } catch (_) {
        // Entry-linked exhibitors are enough for this admin workflow when the
        // broad exhibitors query is restricted by RLS.
      }

      _exhibitors = exhibitorsById.values.toList()
        ..sort(
          (a, b) => _exhibitorName(
            a,
          ).toLowerCase().compareTo(_exhibitorName(b).toLowerCase()),
        );

      if (!mounted) return;
      setState(() => _loading = false);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _msg = 'Failed to load exhibitors: $e';
      });
    }
  }

  String _exhibitorName(Map<String, dynamic> e) {
    final showing = (e['showing_name'] ?? '').toString().trim();
    if (showing.isNotEmpty) return showing;

    final display = (e['display_name'] ?? '').toString().trim();
    if (display.isNotEmpty) return display;

    final first = (e['first_name'] ?? '').toString().trim();
    final last = (e['last_name'] ?? '').toString().trim();
    final combined = '$first $last'.trim();
    if (combined.isNotEmpty) return combined;

    return '(Unnamed Exhibitor)';
  }

  String _exhibitorLabel(Map<String, dynamic> e) {
    final name = _exhibitorName(e);
    final city = (e['city'] ?? '').toString().trim();
    final state = (e['state'] ?? '').toString().trim().toUpperCase();
    final location = [city, state].where((s) => s.isNotEmpty).join(', ');

    final type = (e['type'] ?? '').toString().trim().toLowerCase();
    final typeLabel = switch (type) {
      'youth' => 'Youth',
      'adult' => 'Open',
      'group' => 'Group',
      _ => '',
    };
    final details = [
      location,
      typeLabel,
    ].where((s) => s.isNotEmpty).join(' • ');
    if (details.isEmpty) return name;
    return '$name — $details';
  }

  Map<String, dynamic>? _selectedExhibitor() {
    final id = _exhibitorId;
    if (id == null || id.isEmpty) return null;

    final selected = _selectedExhibitorRecord;
    if (selected != null && (selected['id'] ?? '').toString() == id) {
      return selected;
    }

    for (final exhibitor in _exhibitors) {
      if ((exhibitor['id'] ?? '').toString() == id) {
        return exhibitor;
      }
    }

    for (final exhibitor in _directoryExhibitors) {
      if ((exhibitor['id'] ?? '').toString() == id) {
        return exhibitor;
      }
    }

    return null;
  }

  Widget _selectedExhibitorContactCard() {
    final exhibitor = _selectedExhibitor();
    if (exhibitor == null) return const SizedBox.shrink();

    final name = _exhibitorName(exhibitor);
    final email = (exhibitor['email'] ?? '').toString().trim();
    final phone = (exhibitor['phone'] ?? '').toString().trim();
    final addressLine1 = (exhibitor['address_line1'] ?? '').toString().trim();
    final addressLine2 = (exhibitor['address_line2'] ?? '').toString().trim();
    final city = (exhibitor['city'] ?? '').toString().trim();
    final state = (exhibitor['state'] ?? '').toString().trim().toUpperCase();
    final zip = (exhibitor['zip'] ?? '').toString().trim();
    final arbaNumber = (exhibitor['arba_number'] ?? '').toString().trim();
    final type = (exhibitor['type'] ?? '').toString().trim();

    final cityStateZip = [
      [city, state].where((s) => s.isNotEmpty).join(', '),
      zip,
    ].where((s) => s.isNotEmpty).join(' ');

    final rows = <Widget>[
      _contactLine('Name', name),
      if (type.isNotEmpty) _contactLine('Type', type),
      if (email.isNotEmpty) _contactLine('Email', email),
      if (phone.isNotEmpty) _contactLine('Phone', phone),
      if (arbaNumber.isNotEmpty) _contactLine('ARBA #', arbaNumber),
      if (addressLine1.isNotEmpty) _contactLine('Address', addressLine1),
      if (addressLine2.isNotEmpty) _contactLine('Address 2', addressLine2),
      if (cityStateZip.isNotEmpty) _contactLine('City/State/ZIP', cityStateZip),
    ];

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.black.withValues(alpha: .08)),
      ),
      child: _surfaceTextScope(
        context,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Selected Exhibitor Contact',
              style: TextStyle(
                color: AppColors.text,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            ...rows,
          ],
        ),
      ),
    );
  }

  Widget _contactLine(String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: RichText(
        text: TextSpan(
          style: const TextStyle(color: Colors.black87, fontSize: 13),
          children: [
            TextSpan(
              text: '$label: ',
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            TextSpan(text: value),
          ],
        ),
      ),
    );
  }

  String _animalLabel(Map<String, dynamic> a) {
    final tattoo = (a['tattoo'] ?? '').toString().trim().toUpperCase();
    final breed = (a['breed'] ?? '').toString().trim();
    final variety = (a['variety'] ?? '').toString().trim();
    final sex = displaySexForSpecies(species: a['species'], sex: a['sex']);
    final name = (a['name'] ?? '').toString().trim();

    final parts = <String>[];
    if (tattoo.isNotEmpty) parts.add(tattoo);
    if (breed.isNotEmpty) parts.add(breed);
    if (variety.isNotEmpty) parts.add(variety);
    if (sex.isNotEmpty) parts.add(sex);

    if (parts.isNotEmpty) return parts.join(' • ');
    if (name.isNotEmpty) return name;
    return '(Unnamed Animal)';
  }

  Widget _selectedAnimalSummaryCard() {
    final animal = _animal;
    if (animal == null) return const SizedBox.shrink();

    final name = (animal['name'] ?? '').toString().trim();
    final tattoo = (animal['tattoo'] ?? '').toString().trim().toUpperCase();
    final breed = (animal['breed'] ?? '').toString().trim();
    final variety = (animal['variety'] ?? '').toString().trim();
    final sex = displaySexForSpecies(
      species: animal['species'],
      sex: animal['sex'],
    );
    final birthDate = (animal['birth_date'] ?? '').toString().trim();
    final dobUnknown = animal['is_dob_unknown'] == true;
    final selectedClass = (_classValue ?? _className.text).trim();

    final rows = <Widget>[
      if (name.isNotEmpty) _contactLine('Name', name),
      if (tattoo.isNotEmpty) _contactLine('Tattoo', tattoo),
      if (breed.isNotEmpty) _contactLine('Breed', breed),
      if (variety.isNotEmpty) _contactLine('Variety', variety),
      if (sex.isNotEmpty) _contactLine('Saved Sex', sex),
      if (birthDate.isNotEmpty) _contactLine('DOB', birthDate),
      if (dobUnknown) _contactLine('DOB', 'Unknown'),
      _contactLine(
        'Entry Class',
        selectedClass.isEmpty ? 'Select class below' : selectedClass,
      ),
    ];

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.black.withValues(alpha: .08)),
      ),
      child: _surfaceTextScope(
        context,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Selected Animal Details',
              style: TextStyle(
                color: AppColors.text,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            ...rows,
          ],
        ),
      ),
    );
  }

  bool _isLopBreedName(String breedName) {
    return breedName.trim().toLowerCase().endsWith('lop');
  }

  List<String> get _sexOptions =>
      _species == 'rabbit' ? const ['Buck', 'Doe'] : const ['Boar', 'Sow'];

  List<String> get _regularClassOptions {
    final animalSpecies = _useLocalAnimal
        ? _species
        : (_animal?['species'] ?? _species).toString().trim().toLowerCase();
    final breedName = _useLocalAnimal
        ? _breed.text.trim()
        : (_animal?['breed'] ?? '').toString().trim();
    final breed = _breedOptions.firstWhere((row) {
      if (_useLocalAnimal && _breedId != null) {
        return (row['id'] ?? '').toString() == _breedId;
      }
      return (row['name'] ?? '').toString().trim().toLowerCase() ==
          breedName.toLowerCase();
    }, orElse: () => const <String, dynamic>{});
    return allowedEntryClassOptions(
      species: animalSpecies,
      classSystem: breed['class_system'],
      hasPreJunior: breed['has_prejunior'],
    );
  }

  void _suggestSavedAnimalClass() {
    if (_useLocalAnimal || _animal == null) return;
    final animal = _animal!;
    final breed = _breedOptions.firstWhere(
      (b) =>
          b['name'].toString().toLowerCase() ==
          (animal['breed'] ?? '').toString().toLowerCase(),
      orElse: () => <String, dynamic>{},
    );
    final dates = _selectedSectionIds
        .map(
          (id) =>
              DateTime.tryParse(
                (_sectionById(id)['judging_date'] ?? '').toString(),
              ) ??
              _showDate,
        )
        .toList();
    final suggestions = dates
        .map(
          (date) => suggestEntryClassFromDob(
            animal: animal,
            breed: breed,
            showDate: date,
          ),
        )
        .toSet();
    final suggestion = suggestions.length == 1 ? suggestions.single : null;
    _classValue = suggestion;
    _className.text = suggestion ?? '';
  }

  void _clearInvalidRegularClassSelection() {
    final value = _classValue;
    if (value == null || value.startsWith('commercial:')) return;
    if (_regularClassOptions.contains(value)) return;
    _classValue = null;
    _className.clear();
  }

  Future<void> _loadBreedsForSpecies() async {
    setState(() => _loadingBreeds = true);

    try {
      final show = await supabase
          .from('shows')
          .select('start_date')
          .eq('id', widget.showId)
          .single();
      _showDate = DateTime.tryParse((show['start_date'] ?? '').toString());
      final globalBreedsRes = await supabase
          .from('breeds')
          .select(
            'id,name,species,class_system,has_prejunior,is_active,prejunior_age_max_months,prejunior_buck_age_max_months,prejunior_doe_age_max_months',
          )
          .eq('species', _species)
          .eq('is_active', true)
          .or('local_show_id.is.null,local_show_id.eq.${widget.showId}')
          .order('name');

      final globalBreeds = (globalBreedsRes as List)
          .cast<Map<String, dynamic>>();

      final showBreedRes = await supabase
          .from('show_breeds')
          .select('breed_id,is_enabled,class_system_override')
          .eq('show_id', widget.showId);

      final showBreedRows = (showBreedRes as List).cast<Map<String, dynamic>>();

      final showBreedMap = <String, Map<String, dynamic>>{};
      for (final row in showBreedRows) {
        final breedId = (row['breed_id'] ?? '').toString();
        if (breedId.isEmpty) continue;
        showBreedMap[breedId] = row;
      }

      final effective =
          globalBreeds
              .where((b) {
                final override = showBreedMap[(b['id'] ?? '').toString()];
                return override == null || override['is_enabled'] == true;
              })
              .map((b) {
                final override = showBreedMap[(b['id'] ?? '').toString()];
                final classSystemOverride =
                    (override?['class_system_override'] ?? '')
                        .toString()
                        .trim();
                return {
                  ...b,
                  if (classSystemOverride.isNotEmpty)
                    'class_system': classSystemOverride,
                };
              })
              .toList()
            ..sort(
              (a, b) => (a['name'] ?? '').toString().toLowerCase().compareTo(
                (b['name'] ?? '').toString().toLowerCase(),
              ),
            );

      if (!mounted) return;
      setState(() {
        _breedOptions = effective;
        _loadingBreeds = false;

        final stillValidBreed =
            _breedId != null &&
            _breedOptions.any((b) => (b['id'] ?? '').toString() == _breedId);

        if (!stillValidBreed) {
          _breedId = null;
          _breed.clear();
          _variety.clear();
          _varietyOptions = [];
        }
        _clearInvalidRegularClassSelection();
        if (_className.text.trim().isEmpty) _suggestSavedAnimalClass();
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingBreeds = false;
        _msg = 'Failed to load breeds: $e';
      });
    }
  }

  Iterable<Map<String, dynamic>> _filteredBreedOptions(String query) {
    final normalizedQuery = query.trim().toLowerCase();
    if (normalizedQuery.isEmpty) return _breedOptions;

    final prefixMatches = _breedOptions.where((breed) {
      final name = (breed['name'] ?? '').toString().trim().toLowerCase();
      return name.startsWith(normalizedQuery);
    });
    if (prefixMatches.isNotEmpty) return prefixMatches;

    return _breedOptions.where((breed) {
      final name = (breed['name'] ?? '').toString().trim().toLowerCase();
      return name.contains(normalizedQuery);
    });
  }

  Iterable<Map<String, dynamic>> _filteredVarietyOptions(String query) {
    final normalizedQuery = query.trim().toLowerCase();
    if (normalizedQuery.isEmpty) return _varietyOptions;

    final prefixMatches = _varietyOptions.where((variety) {
      final name = (variety['name'] ?? '').toString().trim().toLowerCase();
      return name.startsWith(normalizedQuery);
    });
    if (prefixMatches.isNotEmpty) return prefixMatches;

    return _varietyOptions.where((variety) {
      final name = (variety['name'] ?? '').toString().trim().toLowerCase();
      return name.contains(normalizedQuery);
    });
  }

  Iterable<String> _filteredTextOptions(
    String query,
    Iterable<String> options,
  ) {
    final normalizedQuery = query.trim().toLowerCase();
    if (normalizedQuery.isEmpty) return options;

    final prefixMatches = options.where(
      (option) => option.toLowerCase().startsWith(normalizedQuery),
    );
    return prefixMatches.isNotEmpty
        ? prefixMatches
        : options.where(
            (option) => option.toLowerCase().contains(normalizedQuery),
          );
  }

  Future<void> _selectBreed(Map<String, dynamic> selected) async {
    final breedId = (selected['id'] ?? '').toString().trim();
    if (breedId.isEmpty) return;

    setState(() {
      _breedId = breedId;
      _breed.text = (selected['name'] ?? '').toString();
      _variety.clear();
      _varietyOptions = [];
      _clearInvalidRegularClassSelection();
      _msg = null;
    });
    await _loadVarietiesForBreed(breedId);
    if (mounted) _varietySearchFocus.requestFocus();
  }

  void _selectVariety(Map<String, dynamic> selected) {
    setState(() {
      _variety.text = (selected['name'] ?? '').toString();
      _msg = null;
    });
    _sexFocus.requestFocus();
  }

  void _selectSex(String sex) {
    setState(() {
      _sexValue = sex;
      _sex.text = sex;
      _msg = null;
    });
    _classFocus.requestFocus();
  }

  void _selectClass(String className) {
    setState(() {
      _classValue = className;
      _className.text = className;
      _msg = null;
    });
  }

  Widget _entryAutocompleteOptions<T>({
    required BuildContext context,
    required Iterable<T> options,
    required void Function(T) onSelected,
    required String Function(T) labelForOption,
  }) {
    final optionList = options.toList();
    return Align(
      alignment: Alignment.topLeft,
      child: Material(
        color: AppColors.surface,
        elevation: 6,
        borderRadius: BorderRadius.circular(12),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 280, maxWidth: 620),
          child: ListView.builder(
            padding: EdgeInsets.zero,
            shrinkWrap: true,
            itemCount: optionList.length,
            itemBuilder: (context, index) {
              final option = optionList[index];
              return Builder(
                builder: (context) {
                  final isHighlighted =
                      AutocompleteHighlightedOption.of(context) == index;
                  return ListTile(
                    dense: true,
                    tileColor: isHighlighted
                        ? AppColors.primaryButton.withValues(alpha: .24)
                        : null,
                    title: Text(
                      labelForOption(option),
                      style: _entrySheetDropdownTextStyle,
                    ),
                    onTap: () => onSelected(option),
                  );
                },
              );
            },
          ),
        ),
      ),
    );
  }

  Future<void> _loadVarietiesForBreed(String breedId) async {
    setState(() {
      _loadingVarieties = true;
      _varietyOptions = [];
    });

    try {
      final matchedBreed = _breedOptions.firstWhere(
        (b) => (b['id'] ?? '').toString() == breedId,
        orElse: () => <String, dynamic>{},
      );

      final breedName = (matchedBreed['name'] ?? '').toString().trim();

      if (_isLopBreedName(breedName)) {
        const lopOptions = [
          {'id': 'lop_broken', 'name': 'Broken'},
          {'id': 'lop_solid', 'name': 'Solid'},
        ];

        if (!mounted) return;
        setState(() {
          _loadingVarieties = false;
          _varietyOptions = lopOptions;

          final currentVariety = _variety.text.trim().toLowerCase();
          final stillValidVariety =
              currentVariety.isNotEmpty &&
              _varietyOptions.any(
                (v) =>
                    (v['name'] ?? '').toString().trim().toLowerCase() ==
                    currentVariety,
              );

          if (!stillValidVariety) {
            _variety.clear();
          }
        });
        return;
      }

      // Cavy-specific loader
      if (_species == 'cavy') {
        final cavyRowsRes = await supabase
            .from('cavy_sop_variety_order')
            .select('variety_name,variety_sort_order')
            .eq('breed_name', breedName)
            .order('variety_sort_order')
            .order('variety_name');

        final cavyRows = (cavyRowsRes as List).cast<Map<String, dynamic>>();

        final effective = <Map<String, dynamic>>[];
        final seenNames = <String>{};

        for (final row in cavyRows) {
          final name = (row['variety_name'] ?? '').toString().trim();
          if (name.isEmpty) continue;

          final key = name.toLowerCase();
          if (seenNames.contains(key)) continue;
          seenNames.add(key);

          effective.add({'id': 'cavy_$key', 'name': name});
        }

        if (!mounted) return;
        setState(() {
          _varietyOptions = effective;
          _loadingVarieties = false;

          if (effective.length == 1) {
            _variety.text = (effective.first['name'] ?? '').toString();
          } else {
            final currentVariety = _variety.text.trim().toLowerCase();
            final stillValidVariety =
                currentVariety.isNotEmpty &&
                _varietyOptions.any(
                  (v) =>
                      (v['name'] ?? '').toString().trim().toLowerCase() ==
                      currentVariety,
                );

            if (!stillValidVariety) {
              _variety.clear();
            }
          }
        });
        return;
      }

      final globalVarietiesRes = await supabase
          .from('varieties')
          .select('id,name,breed_id,is_active')
          .eq('breed_id', breedId)
          .eq('is_active', true)
          .order('name');

      final globalVarieties = (globalVarietiesRes as List)
          .cast<Map<String, dynamic>>();

      final showVarietiesRes = await supabase
          .from('show_varieties')
          .select('id,variety_id,custom_name,is_enabled')
          .eq('show_id', widget.showId)
          .eq('breed_id', breedId);

      final showVarietyRows = (showVarietiesRes as List)
          .cast<Map<String, dynamic>>();

      final showVarietyByGlobalId = <String, Map<String, dynamic>>{};
      final customRows = <Map<String, dynamic>>[];

      for (final row in showVarietyRows) {
        final varietyId = row['variety_id']?.toString();
        final customName = (row['custom_name'] ?? '').toString().trim();

        if (varietyId != null && varietyId.isNotEmpty) {
          showVarietyByGlobalId[varietyId] = row;
        } else if (customName.isNotEmpty) {
          customRows.add(row);
        }
      }

      final effective = <Map<String, dynamic>>[];

      for (final global in globalVarieties) {
        final globalId = (global['id'] ?? '').toString();
        if (globalId.isEmpty) continue;

        final override = showVarietyByGlobalId[globalId];

        if (override != null) {
          if (override['is_enabled'] == true) {
            effective.add({
              'id': globalId,
              'name': (global['name'] ?? '').toString(),
            });
          }
        } else {
          effective.add({
            'id': globalId,
            'name': (global['name'] ?? '').toString(),
          });
        }
      }

      for (final row in customRows) {
        if (row['is_enabled'] == true) {
          final customName = (row['custom_name'] ?? '').toString().trim();
          if (customName.isNotEmpty) {
            effective.add({'id': 'custom_$customName', 'name': customName});
          }
        }
      }

      effective.sort(
        (a, b) => (a['name'] ?? '').toString().toLowerCase().compareTo(
          (b['name'] ?? '').toString().toLowerCase(),
        ),
      );

      if (!mounted) return;
      setState(() {
        _varietyOptions = effective;
        _loadingVarieties = false;

        if (effective.length == 1) {
          _variety.text = (effective.first['name'] ?? '').toString();
        } else {
          final currentVariety = _variety.text.trim().toLowerCase();
          final stillValidVariety =
              currentVariety.isNotEmpty &&
              _varietyOptions.any(
                (v) =>
                    (v['name'] ?? '').toString().trim().toLowerCase() ==
                    currentVariety,
              );

          if (!stillValidVariety) {
            _variety.clear();
          }
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingVarieties = false;
        _msg = 'Failed to load varieties: $e';
      });
    }
  }

  Future<void> _loadAnimalsForSelectedExhibitor() async {
    _animals = [];
    _animal = null;

    if (_exhibitorId == null || _exhibitorId!.isEmpty) {
      if (mounted) setState(() {});
      return;
    }

    final exhibitor = _selectedExhibitor() ?? <String, dynamic>{};

    final ownerUserId = (exhibitor['owner_user_id'] ?? '').toString().trim();
    final exhibitorId = (exhibitor['id'] ?? '').toString().trim();

    if (ownerUserId.isEmpty && exhibitorId.isEmpty) {
      if (mounted) {
        setState(() {
          _animals = [];
          _animal = null;
        });
      }
      return;
    }

    try {
      var query = supabase
          .from('animals')
          .select(
            'id,owner_user_id,exhibitor_id,name,tattoo,breed,variety,sex,species,birth_date,is_dob_unknown',
          )
          .isFilter('deleted_at', null);

      if (ownerUserId.isNotEmpty) {
        query = query.eq('owner_user_id', ownerUserId);
      } else {
        query = query.eq('exhibitor_id', exhibitorId);
      }

      final res = await query.order('created_at', ascending: false);

      if (!mounted) return;
      setState(() {
        _animals = (res as List).cast<Map<String, dynamic>>();
        _animal = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _animals = [];
        _animal = null;
        _msg = 'Failed to load animals: $e';
      });
    }
  }

  Future<String> _createNewExhibitor() async {
    if (AppSession.supportReadOnly) {
      throw Exception(
        'Creating exhibitors is disabled while viewing in support mode.',
      );
    }
    final showing = _showingName.text.trim();
    final display = showing;
    final first = _firstName.text.trim();
    final last = _lastName.text.trim();
    final email = _noEmail ? '' : _email.text.trim();
    final phone = _phone.text.trim();
    final arbaNumber = _arbaNumber.text.trim();
    final addressLine1 = _addressLine1.text.trim();
    final addressLine2 = _addressLine2.text.trim();
    final city = _city.text.trim();
    final state = _state.text.trim().toUpperCase();
    final zip = _zip.text.trim();

    if (showing.isEmpty && display.isEmpty && first.isEmpty && last.isEmpty) {
      throw Exception(
        'Enter at least a showing name, display name, or first/last name.',
      );
    }

    if (!_allowNameOnlyManualExhibitors && !_noEmail && email.isEmpty) {
      throw Exception('Enter an email or select No email address.');
    }

    if (!_allowNameOnlyManualExhibitors && addressLine1.isEmpty) {
      throw Exception('Enter address line 1.');
    }
    if (!_allowNameOnlyManualExhibitors && city.isEmpty) {
      throw Exception('Enter city.');
    }
    if (!_allowNameOnlyManualExhibitors && state.isEmpty) {
      throw Exception('Enter state.');
    }
    if (!_allowNameOnlyManualExhibitors && zip.isEmpty) {
      throw Exception('Enter ZIP code.');
    }

    final inserted = await supabase
        .from('exhibitors')
        .insert({
          'showing_name': showing.isEmpty ? null : showing,
          'display_name': showing.isEmpty ? null : showing,
          'first_name': first.isEmpty ? null : first,
          'last_name': last.isEmpty ? null : last,
          'phone': phone.isEmpty ? null : phone,
          'arba_number': arbaNumber.isEmpty ? null : arbaNumber,
          'address_line1': addressLine1.isEmpty ? null : addressLine1,
          'address_line2': addressLine2.isEmpty ? null : addressLine2,
          'city': city.isEmpty ? null : city,
          'state': state.isEmpty ? null : state,
          'zip': zip.isEmpty ? null : zip,
          'type': _exhibitorType,
          'is_active': true,
          'is_local_only': true,
          'created_for_show_id': widget.showId,
          'owner_user_id': null,
          'email': email.isEmpty ? null : email.toLowerCase(),
        })
        .select(
          'id,showing_name,display_name,first_name,last_name,email,phone,address_line1,address_line2,city,state,zip,arba_number,type,owner_user_id,is_active,is_local_only,created_for_show_id',
        )
        .single();

    final row = Map<String, dynamic>.from(inserted);
    _exhibitors.add(row);

    return row['id'].toString();
  }

  Future<void> _save({bool reset = false}) async {
    if (AppSession.supportReadOnly) {
      setState(
        () =>
            _msg = 'Adding entries is disabled while viewing in support mode.',
      );
      return;
    }
    if (_selectedSectionIds.isEmpty) {
      setState(() => _msg = 'Select at least one section.');
      return;
    }

    setState(() {
      _saving = true;
      _msg = null;
    });

    try {
      await ShowLockService.assertShowUnlocked(widget.showId);

      String resolvedExhibitorId;

      if (_addNewExhibitor) {
        final existing = await _findExistingShowExhibitor();

        if (existing != null) {
          final existingId = (existing['id'] ?? '').toString();
          final existingType = (existing['type'] ?? '')
              .toString()
              .trim()
              .toLowerCase();

          final hasYouthSection = _selectedSectionIds.any(
            (sectionId) => _sectionKindById(sectionId) == 'youth',
          );

          if (hasYouthSection && existingType != 'youth') {
            setState(() {
              _saving = false;
              _msg =
                  'This exhibitor already exists as an open exhibitor. Select that exhibitor or create a separate youth exhibitor record.';
            });
            return;
          }

          final alreadyLoaded = _exhibitors.any(
            (e) => (e['id'] ?? '').toString() == existingId,
          );
          if (!alreadyLoaded) {
            _exhibitors.add(existing);
          }

          final existingLabel = _exhibitorLabel(existing);
          setState(() {
            _addNewExhibitor = false;
            _useLocalAnimal = true;
            _animal = null;
            _animals = [];
            _exhibitorId = existingId;
            _exhibitorSearch.text = existingLabel;
            _msg =
                'Existing exhibitor found. Saving this new animal under their exhibitor record.';
          });

          resolvedExhibitorId = existingId;
        } else {
          resolvedExhibitorId = await _createNewExhibitor();

          // A walk-in exhibitor has just been created. Retain that exhibitor
          // as the form's selection before a possible "Save & Add Another"
          // reset, just as we do when the exhibitor already existed.
          final createdExhibitor = _exhibitors.firstWhere(
            (e) => (e['id'] ?? '').toString() == resolvedExhibitorId,
            orElse: () => <String, dynamic>{},
          );
          setState(() {
            _addNewExhibitor = false;
            _useLocalAnimal = true;
            _animal = null;
            _animals = [];
            _exhibitorId = resolvedExhibitorId;
            _exhibitorSearch.text = _exhibitorLabel(createdExhibitor);
          });
        }
      } else {
        if (_exhibitorId == null || _exhibitorId!.isEmpty) {
          throw Exception('Select exhibitor');
        }
        resolvedExhibitorId = _exhibitorId!;
      }

      final exhibitor = _selectedExhibitor() ?? <String, dynamic>{};

      final exhibitorOwnerUserId = (exhibitor['owner_user_id'] ?? '')
          .toString()
          .trim();
      final type = (exhibitor['type'] ?? '').toString().toLowerCase();

      final hasYouthSection = _selectedSectionIds.any(
        (sectionId) => _sectionKindById(sectionId) == 'youth',
      );

      if (hasYouthSection && type != 'youth') {
        setState(() {
          _saving = false;
          _msg =
              'Only youth exhibitors can be used when any youth section is selected.';
        });
        return;
      }

      if (!_useLocalAnimal && _animal == null) {
        throw Exception('Select an animal');
      }

      if (_useLocalAnimal) {
        if (_tattoo.text.trim().isEmpty) {
          throw Exception('Enter tattoo');
        }
        if (_breedId == null || _breed.text.trim().isEmpty) {
          throw Exception('Select breed');
        }
        if (_variety.text.trim().isEmpty) {
          throw Exception('Select variety');
        }
        if (!_varietyOptions.any(
          (variety) =>
              (variety['name'] ?? '').toString().trim().toLowerCase() ==
              _variety.text.trim().toLowerCase(),
        )) {
          throw Exception('Select a variety from the list.');
        }
        if (_sexValue == null || _sexValue!.trim().isEmpty) {
          throw Exception('Select sex');
        }
      }

      final selectedClassValue = (_classValue ?? _className.text).trim();
      if (selectedClassValue.isEmpty) {
        if (!mounted) return;
        setState(() => _saving = false);
        await showDialog<void>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Class required'),
            content: const Text(
              'Please select a class for this animal before saving.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('OK'),
              ),
            ],
          ),
        );
        return;
      }
      final commercialClassCode = selectedClassValue.startsWith('commercial:')
          ? selectedClassValue.substring('commercial:'.length)
          : null;
      final isCommercialEntry =
          commercialClassCode != null && commercialClassCode.isNotEmpty;
      final selectedClass = isCommercialEntry
          ? _commercialLabel(commercialClassCode)
          : selectedClassValue;
      if (!isCommercialEntry &&
          !_regularClassOptions.contains(selectedClassValue)) {
        throw Exception('Select a class from the list.');
      }
      // Mirror the exhibitor entry flow: Commercial classes are entered only
      // in the selected sections that have Meat Classes enabled. This permits
      // a secretary to select a qualifying Youth section without rejecting a
      // separate selected regular section.
      final entrySectionIds = isCommercialEntry
          ? _selectedSectionIds.where(_sectionAllowsMeatClasses).toList()
          : _selectedSectionIds.toList();
      if (entrySectionIds.isEmpty) {
        throw Exception(
          '$selectedClass requires a selected section with Meat Classes enabled.',
        );
      }

      final entrySpecies = _useLocalAnimal
          ? _species
          : (_animal!['species'] ?? '').toString().trim();
      final animalBreed = _useLocalAnimal
          ? _breed.text.trim()
          : (_animal!['breed'] ?? '').toString().trim();
      final entryBreed = isCommercialEntry ? 'Commercial' : animalBreed;
      for (final sectionId in entrySectionIds) {
        final section = _sectionById(sectionId);
        if (!isCommercialEntry && !sectionAllowsBreed(section, entryBreed)) {
          throw Exception(
            '$entryBreed cannot be entered in ${_sectionDisplayLabelById(sectionId)}. '
            'That section only accepts ${sectionBreedScopeDescription(section)}.',
          );
        }
      }
      final animalVariety = await _canonicalEntryVarietyName(
        species: entrySpecies,
        breedName: animalBreed,
        varietyName: _useLocalAnimal
            ? _variety.text
            : (_animal!['variety'] ?? '').toString(),
        breedOptions: _breedOptions,
        varietyOptions: _useLocalAnimal ? _varietyOptions : const [],
        showId: widget.showId,
        breedId: _useLocalAnimal ? _breedId : null,
      );
      final entryVariety = isCommercialEntry
          ? _commercialLabel(commercialClassCode)
          : animalVariety;

      String? animalId;

      if (_useLocalAnimal) {
        final normalizedTattoo = _tattoo.text.trim().toUpperCase();
        final now = DateTime.now().toUtc().toIso8601String();

        // Match exhibitor Add Animal: an explicit new animal gets its own ID.
        // Tattoos (even with matching breed/variety/sex) are not unique IDs.
        // Reuse happens only when the secretary selects a Saved Animal.
        final insertedAnimal = await supabase
            .from('animals')
            .insert({
              'owner_user_id': exhibitorOwnerUserId.isEmpty
                  ? null
                  : exhibitorOwnerUserId,
              'exhibitor_id': resolvedExhibitorId,
              'species': entrySpecies,
              'name': _animalName.text.trim().isEmpty
                  ? null
                  : _animalName.text.trim(),
              'tattoo': normalizedTattoo,
              'breed': animalBreed,
              'variety': animalVariety.isEmpty ? null : animalVariety,
              'sex': _sexValue,
              'created_at': now,
              'updated_at': now,
            })
            .select('id')
            .single();

        animalId = (insertedAnimal['id'] ?? '').toString();
      } else {
        animalId = (_animal!['id'] ?? '').toString();
      }

      final existingEntryFlagsBySection =
          <String, ({bool regular, bool fur})>{};

      for (final sectionId in entrySectionIds) {
        final duplicateRows = await supabase
            .from('entries')
            .select('id,is_fur,breed,class_name')
            .eq('show_id', widget.showId)
            .eq('section_id', sectionId)
            .eq('animal_id', animalId);

        final duplicateList = duplicateRows as List;
        final hasMatchingCommercialEntry =
            isCommercialEntry &&
            duplicateList.any((raw) {
              final row = Map<String, dynamic>.from(raw as Map);
              return (row['breed'] ?? '').toString().trim().toLowerCase() ==
                      'commercial' &&
                  (row['class_name'] ?? '').toString().trim().toLowerCase() ==
                      selectedClass.toLowerCase();
            });
        final hasRegular = duplicateList.any((raw) {
          final row = Map<String, dynamic>.from(raw as Map);
          return row['is_fur'] != true &&
              (row['breed'] ?? '').toString().trim().toLowerCase() !=
                  'commercial';
        });
        final hasFur = duplicateList.any((raw) {
          final row = Map<String, dynamic>.from(raw as Map);
          return row['is_fur'] == true &&
              (row['breed'] ?? '').toString().trim().toLowerCase() !=
                  'commercial';
        });

        existingEntryFlagsBySection[sectionId] = (
          regular: hasRegular,
          fur: hasFur,
        );

        if (hasMatchingCommercialEntry) {
          throw Exception(
            'Animal already entered in $selectedClass in ${_sectionDisplayLabelById(sectionId)}',
          );
        }

        if (!isCommercialEntry &&
            ((!_isFur && hasRegular) || (_isFur && hasRegular && hasFur))) {
          throw Exception(
            'Animal already entered in ${_sectionDisplayLabelById(sectionId)}',
          );
        }
      }

      final rows = <Map<String, dynamic>>[];

      for (final sectionId in entrySectionIds) {
        final existingFlags =
            existingEntryFlagsBySection[sectionId] ??
            (regular: false, fur: false);
        final baseRow = {
          'show_id': widget.showId,
          'section_id': sectionId,
          'exhibitor_id': resolvedExhibitorId,
          'exhibitor_user_id': exhibitorOwnerUserId.isEmpty
              ? null
              : exhibitorOwnerUserId,
          'animal_id': animalId,
          'species': _useLocalAnimal ? _species : _animal!['species'],
          'tattoo': _useLocalAnimal
              ? _tattoo.text.trim().toUpperCase()
              : (_animal!['tattoo'] ?? '').toString().trim().toUpperCase(),
          'animal_name': _useLocalAnimal
              ? (_animalName.text.trim().isEmpty
                    ? null
                    : _animalName.text.trim())
              : ((_animal!['name'] ?? '').toString().trim().isEmpty
                    ? null
                    : (_animal!['name'] ?? '').toString().trim()),
          'breed': entryBreed,
          'variety': entryVariety.isEmpty ? null : entryVariety,
          'sex': displaySexForSpecies(
            species: _useLocalAnimal ? _species : _animal!['species'],
            sex: _useLocalAnimal ? _sexValue : _animal!['sex'],
            className: selectedClass,
          ),
          'class_name': selectedClass,
          'status': 'entered',
          'created_at': DateTime.now().toUtc().toIso8601String(),
          'updated_at': DateTime.now().toUtc().toIso8601String(),
        };

        // A commercial class is a separate entry from the rabbit's regular
        // class entry. The duplicate check above permits one entry per
        // commercial class, so an existing regular entry must not suppress it.
        if (isCommercialEntry || !existingFlags.regular) {
          rows.add({
            ...baseRow,
            'is_fur': false,
            'fur_variety': null,
            'fur_notes': null,
          });
        }

        // Separate fur/wool entry
        if (_isFur && !existingFlags.fur) {
          final furVariety = _furVarietyValue?.trim().isNotEmpty == true
              ? _furVarietyValue!.trim()
              : null;
          rows.add({
            ...baseRow,
            'variety': furVariety ?? baseRow['variety'],
            'is_fur': true,
            'fur_variety': furVariety,
            'fur_notes': _furNotes.text.trim().isNotEmpty
                ? _furNotes.text.trim()
                : null,
          });
        }
      }

      if (rows.isEmpty) {
        throw Exception('Animal already entered in the selected section.');
      }

      final insertedRows = await supabase
          .from('entries')
          .insert(rows)
          .select('id,section_id,animal_id,is_fur');

      final inserted = (insertedRows as List).cast<Map<String, dynamic>>();
      _savedSectionIdsDuringSession.addAll(entrySectionIds);

      for (final sectionId in entrySectionIds) {
        final existingFlags =
            existingEntryFlagsBySection[sectionId] ??
            (regular: false, fur: false);
        final sectionRows = inserted.where(
          (row) => (row['section_id'] ?? '').toString() == sectionId,
        );

        final regularCount = sectionRows
            .where((row) => row['is_fur'] != true)
            .length;
        final furCount = sectionRows
            .where((row) => row['is_fur'] == true)
            .length;

        final expectedRegularCount = isCommercialEntry
            ? 1
            : (existingFlags.regular ? 0 : 1);
        final expectedFurCount = _isFur && !existingFlags.fur ? 1 : 0;

        if (regularCount != expectedRegularCount ||
            furCount != expectedFurCount) {
          throw Exception(
            'Entry save verification failed for '
            '${_sectionDisplayLabelById(sectionId)}. '
            'Expected one regular entry${_isFur ? ' and one fur/wool entry' : ''}.',
          );
        }
      }

      if (!mounted) return;

      if (!reset) {
        Navigator.pop(context, _savedSectionIdsDuringSession.toList());
        return;
      }

      setState(() {
        _animal = null;
        if (!_addNewExhibitor && _exhibitorId != null) {
          _loadAnimalsForSelectedExhibitor();
        } else {
          _animals = _addNewExhibitor ? [] : _animals;
        }
        _species = 'rabbit';
        _breedId = null;
        _breedOptions = [];
        _varietyOptions = [];
        _sexValue = null;
        _sex.clear();
        _classValue = null;
        _furVarietyValue = null;
        _className.clear();
        _animalName.clear();
        _tattoo.clear();
        _breed.clear();
        _variety.clear();
        _furNotes.clear();
        if (_addNewExhibitor) {
          _showingName.clear();
          _showingNameWasManuallyEdited = false;
          _firstName.clear();
          _lastName.clear();
          _email.clear();
          _noEmail = false;
          _phone.clear();
          _arbaNumber.clear();
          _addressLine1.clear();
          _addressLine2.clear();
          _city.clear();
          _state.clear();
          _zip.clear();
        }
        _isFur = false;
        _saving = false;
        _msg = 'Saved. Add another.';
      });

      await _loadBreedsForSpecies();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _msg = 'Save failed: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final inset = MediaQuery.of(context).viewInsets.bottom;
    final isSuccess = _msg == 'Saved. Add another.';

    return Padding(
      padding: EdgeInsets.only(
        bottom: inset + 16,
        left: 16,
        right: 16,
        top: 10,
      ),
      child: _loading
          ? const Center(child: CircularProgressIndicator())
          : SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Add Entry',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 10),
                  if (_msg != null)
                    Container(
                      margin: const EdgeInsets.only(bottom: 10),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: isSuccess
                            ? AppColors.successBg
                            : AppColors.dangerBg,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: isSuccess
                              ? Colors.green.withValues(alpha: .25)
                              : Colors.red.withValues(alpha: .25),
                        ),
                      ),
                      child: Semantics(
                        liveRegion: true,
                        child: Text(
                          _msg!,
                          style: TextStyle(
                            color: isSuccess
                                ? AppColors.success
                                : AppColors.danger,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  Text(
                    'Show Letters / Sections',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: Colors.black12),
                    ),
                    child: _surfaceTextScope(
                      context,
                      child: Column(
                        children: [
                          ...widget.sections.map((s) {
                            final id = s['id'].toString();
                            final checked = _selectedSectionIds.contains(id);

                            return CheckboxListTile(
                              contentPadding: EdgeInsets.zero,
                              dense: true,
                              value: checked,
                              title: Text(
                                (s['display_name'] ?? s['letter']).toString(),
                              ),
                              onChanged: (_saving || AppSession.supportReadOnly)
                                  ? null
                                  : (v) {
                                      setState(() {
                                        if (v == true) {
                                          _selectedSectionIds.add(id);
                                          _sectionId = id;
                                        } else {
                                          _selectedSectionIds.remove(id);
                                          if (_sectionId == id) {
                                            _sectionId =
                                                _selectedSectionIds.isEmpty
                                                ? null
                                                : _selectedSectionIds.first;
                                          }
                                        }
                                        _suggestSavedAnimalClass();
                                        _msg = null;
                                      });
                                    },
                            );
                          }),
                          if (_selectedSectionIds.isEmpty)
                            const Align(
                              alignment: Alignment.centerLeft,
                              child: Padding(
                                padding: EdgeInsets.only(top: 6),
                                child: Text(
                                  'Select at least one section.',
                                  style: TextStyle(color: AppColors.danger),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Add New Exhibitor'),
                    subtitle: const Text(
                      'Create a show/local exhibitor with contact info',
                    ),
                    value: _addNewExhibitor,
                    onChanged: (_saving || AppSession.supportReadOnly)
                        ? null
                        : (v) {
                            setState(() {
                              _addNewExhibitor = v;
                              _useLocalAnimal = v;
                              _exhibitorId = null;
                              _selectedExhibitorRecord = null;
                              _animal = null;
                              _animals = [];
                              _exhibitorSearch.clear();
                              _msg = null;
                            });
                          },
                  ),
                  if (_addNewExhibitor) ...[
                    _surfaceTextScope(
                      context,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          TextField(
                            controller: _showingName,
                            decoration: const InputDecoration(
                              labelText: 'Showing Name',
                              helperText:
                                  'Use exhibitor or group member names only. Do not enter a rabbitry name; ARBA rules do not permit it.',
                              helperMaxLines: 6,
                              border: OutlineInputBorder(),
                            ),
                            onChanged: (value) {
                              _showingNameWasManuallyEdited = value
                                  .trim()
                                  .isNotEmpty;

                              if (!_showingNameWasManuallyEdited) {
                                _autoFillShowingName();
                              }
                            },
                          ),
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  controller: _firstName,
                                  enabled:
                                      !_saving && !AppSession.supportReadOnly,
                                  decoration: const InputDecoration(
                                    labelText: 'First Name',
                                    border: OutlineInputBorder(),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: TextField(
                                  controller: _lastName,
                                  enabled:
                                      !_saving && !AppSession.supportReadOnly,
                                  decoration: const InputDecoration(
                                    labelText: 'Last Name',
                                    border: OutlineInputBorder(),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          NoEmailExhibitorOption(
                            value: _noEmail,
                            onChanged: _saving || AppSession.supportReadOnly
                                ? null
                                : (value) =>
                                      setState(() => _noEmail = value ?? false),
                          ),
                          if (!_noEmail)
                            TextField(
                              controller: _email,
                              enabled: !_saving && !AppSession.supportReadOnly,
                              keyboardType: TextInputType.emailAddress,
                              decoration: const InputDecoration(
                                labelText: 'Email',
                                border: OutlineInputBorder(),
                              ),
                            ),
                          const SizedBox(height: 10),
                          TextField(
                            controller: _phone,
                            enabled: !_saving && !AppSession.supportReadOnly,
                            decoration: const InputDecoration(
                              labelText: 'Phone',
                              border: OutlineInputBorder(),
                            ),
                          ),
                          const SizedBox(height: 10),
                          TextField(
                            controller: _arbaNumber,
                            enabled: !_saving && !AppSession.supportReadOnly,
                            decoration: const InputDecoration(
                              labelText: 'ARBA Number',
                              border: OutlineInputBorder(),
                            ),
                          ),
                          const SizedBox(height: 10),
                          TextField(
                            controller: _addressLine1,
                            enabled: !_saving && !AppSession.supportReadOnly,
                            textCapitalization: TextCapitalization.words,
                            decoration: InputDecoration(
                              labelText: _allowNameOnlyManualExhibitors
                                  ? 'Address Line 1'
                                  : 'Address Line 1 *',
                              border: OutlineInputBorder(),
                            ),
                          ),
                          const SizedBox(height: 10),
                          TextField(
                            controller: _addressLine2,
                            enabled: !_saving && !AppSession.supportReadOnly,
                            textCapitalization: TextCapitalization.words,
                            decoration: const InputDecoration(
                              labelText: 'Address Line 2',
                              border: OutlineInputBorder(),
                            ),
                          ),
                          const SizedBox(height: 10),
                          TextField(
                            controller: _city,
                            enabled: !_saving && !AppSession.supportReadOnly,
                            textCapitalization: TextCapitalization.words,
                            decoration: InputDecoration(
                              labelText: _allowNameOnlyManualExhibitors
                                  ? 'City'
                                  : 'City *',
                              border: OutlineInputBorder(),
                            ),
                          ),
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              Expanded(
                                flex: 2,
                                child: TextField(
                                  controller: _state,
                                  enabled:
                                      !_saving && !AppSession.supportReadOnly,
                                  textCapitalization:
                                      TextCapitalization.characters,
                                  inputFormatters: [UpperCaseTextFormatter()],
                                  decoration: InputDecoration(
                                    labelText: _allowNameOnlyManualExhibitors
                                        ? 'State'
                                        : 'State *',
                                    border: OutlineInputBorder(),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                flex: 3,
                                child: TextField(
                                  controller: _zip,
                                  enabled:
                                      !_saving && !AppSession.supportReadOnly,
                                  decoration: InputDecoration(
                                    labelText: _allowNameOnlyManualExhibitors
                                        ? 'ZIP Code'
                                        : 'ZIP Code *',
                                    border: OutlineInputBorder(),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          DropdownButtonFormField<String>(
                            initialValue: _exhibitorType,
                            style: _entrySheetDropdownTextStyle,
                            dropdownColor: AppColors.surface,
                            iconEnabledColor: AppColors.muted,
                            iconDisabledColor: AppColors.muted,
                            decoration: const InputDecoration(
                              labelText: 'Exhibitor Type',
                              border: OutlineInputBorder(),
                            ),
                            items: const [
                              DropdownMenuItem(
                                value: 'adult',
                                child: Text('Open'),
                              ),
                              DropdownMenuItem(
                                value: 'youth',
                                child: Text('Youth'),
                              ),
                            ],
                            onChanged: (_saving || AppSession.supportReadOnly)
                                ? null
                                : (v) => setState(
                                    () => _exhibitorType = v ?? 'adult',
                                  ),
                          ),
                        ],
                      ),
                    ),
                  ] else ...[
                    RawAutocomplete<Map<String, dynamic>>(
                      textEditingController: _exhibitorSearch,
                      focusNode: _exhibitorSearchFocus,
                      displayStringForOption: _exhibitorLabel,
                      optionsBuilder: (TextEditingValue textEditingValue) {
                        return _filteredExhibitors(textEditingValue.text);
                      },
                      onSelected: _selectExhibitor,
                      fieldViewBuilder:
                          (
                            context,
                            textEditingController,
                            focusNode,
                            onFieldSubmitted,
                          ) {
                            return TextField(
                              controller: textEditingController,
                              focusNode: focusNode,
                              enabled: !_saving && !AppSession.supportReadOnly,
                              style: _entrySheetDropdownTextStyle,
                              decoration: InputDecoration(
                                labelText: 'Exhibitor',
                                labelStyle: _entrySheetInputLabelStyle,
                                floatingLabelStyle:
                                    _entrySheetFocusedInputLabelStyle,
                                hintText:
                                    'Search by name, city, state, email, phone, or ARBA #',
                                hintStyle: _entrySheetInputLabelStyle,
                                prefixIcon: const Icon(Icons.search),
                                suffixIcon:
                                    textEditingController.text.trim().isEmpty
                                    ? null
                                    : IconButton(
                                        tooltip: 'Clear exhibitor',
                                        icon: const Icon(Icons.clear),
                                        onPressed:
                                            (_saving ||
                                                AppSession.supportReadOnly)
                                            ? null
                                            : () {
                                                setState(() {
                                                  textEditingController.clear();
                                                  _exhibitorId = null;
                                                  _selectedExhibitorRecord =
                                                      null;
                                                  _animal = null;
                                                  _animals = [];
                                                  _msg = null;
                                                });
                                              },
                                      ),
                                helperText:
                                    textEditingController.text.trim().isEmpty
                                    ? 'Start typing to search exhibitors'
                                    : '${_filteredExhibitors(textEditingController.text).length} match${_filteredExhibitors(textEditingController.text).length == 1 ? '' : 'es'} found',
                                helperStyle: TextStyle(
                                  color: AppColors.headerForeground.withValues(
                                    alpha: .82,
                                  ),
                                ),
                                border: const OutlineInputBorder(),
                              ),
                              onChanged: (value) {
                                final selected = _selectedExhibitor();
                                if (selected != null &&
                                    value != _exhibitorLabel(selected)) {
                                  setState(() {
                                    _exhibitorId = null;
                                    _selectedExhibitorRecord = null;
                                    _animal = null;
                                    _animals = [];
                                    _msg = null;
                                  });
                                } else {
                                  setState(() {});
                                }
                              },
                              onSubmitted: (_) => onFieldSubmitted(),
                            );
                          },
                      optionsViewBuilder: (context, onSelected, options) {
                        final optionList = options.toList();
                        return Align(
                          alignment: Alignment.topLeft,
                          child: Material(
                            color: AppColors.surface,
                            elevation: 6,
                            borderRadius: BorderRadius.circular(12),
                            child: _surfaceTextScope(
                              context,
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(
                                  maxHeight: 280,
                                  maxWidth: 620,
                                ),
                                child: ListView.separated(
                                  padding: EdgeInsets.zero,
                                  shrinkWrap: true,
                                  itemCount: optionList.length,
                                  separatorBuilder: (_, _) =>
                                      const Divider(height: 1),
                                  itemBuilder: (context, index) {
                                    final option = optionList[index];
                                    final email = (option['email'] ?? '')
                                        .toString()
                                        .trim();
                                    final phone = (option['phone'] ?? '')
                                        .toString()
                                        .trim();
                                    final subtitle = [
                                      email,
                                      phone,
                                    ].where((s) => s.isNotEmpty).join(' • ');

                                    return Builder(
                                      builder: (context) {
                                        final isHighlighted =
                                            AutocompleteHighlightedOption.of(
                                              context,
                                            ) ==
                                            index;
                                        return ListTile(
                                          dense: true,
                                          tileColor: isHighlighted
                                              ? AppColors.primaryButton
                                                    .withValues(alpha: .24)
                                              : null,
                                          title: Text(
                                            _exhibitorLabel(option),
                                            overflow: TextOverflow.ellipsis,
                                            style: _entrySheetDropdownTextStyle,
                                          ),
                                          subtitle: subtitle.isEmpty
                                              ? null
                                              : Text(
                                                  subtitle,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style:
                                                      _entrySheetDropdownSubtitleStyle,
                                                ),
                                          onTap: () => onSelected(option),
                                        );
                                      },
                                    );
                                  },
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                    _selectedExhibitorContactCard(),
                  ],
                  const SizedBox(height: 14),
                  if (!_addNewExhibitor && !_useLocalAnimal) ...[
                    if (_exhibitorId == null)
                      const Text(
                        'Select an exhibitor first to load their animals.',
                      )
                    else if (_animals.isEmpty)
                      const Text(
                        'No saved animals found for this exhibitor. Use "Add New Animal" to add one.',
                      )
                    else
                      DropdownButtonFormField<Map<String, dynamic>>(
                        initialValue: _animal,
                        isExpanded: true,
                        style: _entrySheetDropdownTextStyle,
                        dropdownColor: AppColors.surface,
                        iconEnabledColor: AppColors.muted,
                        iconDisabledColor: AppColors.muted,
                        decoration: const InputDecoration(
                          labelText: 'Saved Animal',
                          border: OutlineInputBorder(),
                        ),
                        items: _animals
                            .map(
                              (a) => DropdownMenuItem<Map<String, dynamic>>(
                                value: a,
                                child: Text(
                                  _animalLabel(a),
                                  overflow: TextOverflow.ellipsis,
                                  style: _entrySheetDropdownTextStyle,
                                ),
                              ),
                            )
                            .toList(),
                        onChanged: (_saving || AppSession.supportReadOnly)
                            ? null
                            : (v) => setState(() {
                                _animal = v;
                                _suggestSavedAnimalClass();
                                final savedSex = displaySexForSpecies(
                                  species: v?['species'],
                                  sex: v?['sex'],
                                );
                                if (savedSex.isNotEmpty) {
                                  _sexValue = savedSex;
                                  _sex.text = savedSex;
                                }
                                _clearInvalidRegularClassSelection();
                                _msg = null;
                              }),
                      ),
                    _selectedAnimalSummaryCard(),
                    const SizedBox(height: 14),
                  ],
                  if (!_addNewExhibitor) ...[
                    OutlinedButton.icon(
                      onPressed:
                          (_saving ||
                              AppSession.supportReadOnly ||
                              _exhibitorId == null)
                          ? null
                          : _openSharedAnimalEditorForAdd,
                      icon: const Icon(Icons.add),
                      label: const Text('Add New Animal'),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      _exhibitorId == null
                          ? 'Select an exhibitor before adding an animal.'
                          : 'Use this to add a new animal for the selected exhibitor. Account exhibitors will have it saved to their account.',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                  if (_useLocalAnimal) ...[
                    DropdownButtonFormField<String>(
                      initialValue: _species,
                      style: _entrySheetDropdownTextStyle,
                      dropdownColor: AppColors.surface,
                      iconEnabledColor: AppColors.muted,
                      iconDisabledColor: AppColors.muted,
                      decoration: const InputDecoration(
                        labelText: 'Species',
                        border: OutlineInputBorder(),
                      ),
                      items: const [
                        DropdownMenuItem(
                          value: 'rabbit',
                          child: Text(
                            'Rabbit',
                            style: _entrySheetDropdownTextStyle,
                          ),
                        ),
                        DropdownMenuItem(
                          value: 'cavy',
                          child: Text(
                            'Cavy',
                            style: _entrySheetDropdownTextStyle,
                          ),
                        ),
                      ],
                      onChanged: (_saving || AppSession.supportReadOnly)
                          ? null
                          : (v) async {
                              final newSpecies = v ?? 'rabbit';
                              setState(() {
                                _species = newSpecies;
                                _sexValue = null;
                                _sex.clear();
                                _breedId = null;
                                _breedOptions = [];
                                _varietyOptions = [];
                                _breed.clear();
                                _variety.clear();
                                _clearInvalidRegularClassSelection();
                                _msg = null;
                              });

                              await _loadBreedsForSpecies();
                            },
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _animalName,
                      enabled: !_saving && !AppSession.supportReadOnly,
                      style: _entrySheetDropdownTextStyle,
                      decoration: const InputDecoration(
                        labelText: 'Animal Name (optional)',
                        labelStyle: _entrySheetInputLabelStyle,
                        floatingLabelStyle: _entrySheetFocusedInputLabelStyle,
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _tattoo,
                      enabled: !_saving && !AppSession.supportReadOnly,
                      textCapitalization: TextCapitalization.characters,
                      inputFormatters: [UpperCaseTextFormatter()],
                      style: _entrySheetDropdownTextStyle,
                      decoration: const InputDecoration(
                        labelText: 'Tattoo',
                        labelStyle: _entrySheetInputLabelStyle,
                        floatingLabelStyle: _entrySheetFocusedInputLabelStyle,
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 10),
                    if (_loadingBreeds) const LinearProgressIndicator(),
                    RawAutocomplete<Map<String, dynamic>>(
                      textEditingController: _breed,
                      focusNode: _breedSearchFocus,
                      displayStringForOption: (breed) =>
                          (breed['name'] ?? '').toString(),
                      optionsBuilder: (value) =>
                          _filteredBreedOptions(value.text),
                      onSelected: _selectBreed,
                      fieldViewBuilder:
                          (
                            context,
                            textEditingController,
                            focusNode,
                            onFieldSubmitted,
                          ) => TextField(
                            controller: textEditingController,
                            focusNode: focusNode,
                            enabled: !_saving && !AppSession.supportReadOnly,
                            style: _entrySheetDropdownTextStyle,
                            textInputAction: TextInputAction.next,
                            decoration: const InputDecoration(
                              labelText: 'Breed',
                              hintText: 'Type to search breeds',
                              prefixIcon: Icon(Icons.search),
                              border: OutlineInputBorder(),
                            ),
                            onChanged: (value) {
                              final selectedName = _breedOptions
                                  .where(
                                    (breed) =>
                                        (breed['id'] ?? '').toString() ==
                                        _breedId,
                                  )
                                  .map(
                                    (breed) => (breed['name'] ?? '').toString(),
                                  )
                                  .firstOrNull;
                              if (value.trim() == selectedName) return;
                              setState(() {
                                _breedId = null;
                                _variety.clear();
                                _varietyOptions = [];
                                _clearInvalidRegularClassSelection();
                              });
                            },
                            onSubmitted: (_) {
                              final matches = _filteredBreedOptions(
                                textEditingController.text,
                              ).toList();
                              if (matches.length == 1) {
                                _selectBreed(matches.single);
                                return;
                              }
                              onFieldSubmitted();
                            },
                          ),
                      optionsViewBuilder: (context, onSelected, options) =>
                          _entryAutocompleteOptions(
                            context: context,
                            options: options,
                            onSelected: onSelected,
                            labelForOption: (option) =>
                                (option['name'] ?? '').toString(),
                          ),
                    ),
                    const SizedBox(height: 10),
                    if (_breedId != null && _loadingVarieties)
                      const LinearProgressIndicator(),
                    RawAutocomplete<Map<String, dynamic>>(
                      textEditingController: _variety,
                      focusNode: _varietySearchFocus,
                      displayStringForOption: (variety) =>
                          (variety['name'] ?? '').toString(),
                      optionsBuilder: (value) =>
                          _filteredVarietyOptions(value.text),
                      onSelected: _selectVariety,
                      fieldViewBuilder:
                          (
                            context,
                            textEditingController,
                            focusNode,
                            onFieldSubmitted,
                          ) => TextField(
                            controller: textEditingController,
                            focusNode: focusNode,
                            enabled:
                                !_saving &&
                                !AppSession.supportReadOnly &&
                                _breedId != null,
                            style: _entrySheetDropdownTextStyle,
                            textInputAction: TextInputAction.next,
                            decoration: const InputDecoration(
                              labelText: 'Variety',
                              hintText: 'Type to search varieties',
                              prefixIcon: Icon(Icons.search),
                              border: OutlineInputBorder(),
                            ),
                            onSubmitted: (_) {
                              final matches = _filteredVarietyOptions(
                                textEditingController.text,
                              ).toList();
                              if (matches.length == 1) {
                                _selectVariety(matches.single);
                                return;
                              }
                              onFieldSubmitted();
                            },
                          ),
                      optionsViewBuilder: (context, onSelected, options) =>
                          _entryAutocompleteOptions(
                            context: context,
                            options: options,
                            onSelected: onSelected,
                            labelForOption: (option) =>
                                (option['name'] ?? '').toString(),
                          ),
                    ),
                    const SizedBox(height: 10),
                    const SizedBox(height: 10),
                    RawAutocomplete<String>(
                      textEditingController: _sex,
                      focusNode: _sexFocus,
                      optionsBuilder: (value) =>
                          _filteredTextOptions(value.text, _sexOptions),
                      onSelected: _selectSex,
                      fieldViewBuilder:
                          (
                            context,
                            textEditingController,
                            focusNode,
                            onFieldSubmitted,
                          ) => TextField(
                            controller: textEditingController,
                            focusNode: focusNode,
                            enabled: !_saving && !AppSession.supportReadOnly,
                            style: _entrySheetDropdownTextStyle,
                            textInputAction: TextInputAction.next,
                            decoration: const InputDecoration(
                              labelText: 'Sex',
                              hintText: 'Type to search sex',
                              prefixIcon: Icon(Icons.search),
                              border: OutlineInputBorder(),
                            ),
                            onChanged: (value) {
                              if (_sexOptions.contains(value)) return;
                              setState(() => _sexValue = null);
                            },
                            onSubmitted: (_) {
                              final matches = _filteredTextOptions(
                                textEditingController.text,
                                _sexOptions,
                              ).toList();
                              if (matches.length == 1) {
                                _selectSex(matches.single);
                                return;
                              }
                              onFieldSubmitted();
                            },
                          ),
                      optionsViewBuilder: (context, onSelected, options) =>
                          _entryAutocompleteOptions(
                            context: context,
                            options: options,
                            onSelected: onSelected,
                            labelForOption: (option) => option,
                          ),
                    ),
                  ] else if (_addNewExhibitor) ...[
                    const Text(
                      'Select "Add New Animal" for a new walk-in exhibitor, or switch back to an existing exhibitor to load saved animals.',
                    ),
                  ],

                  const SizedBox(height: 12),
                  RawAutocomplete<String>(
                    textEditingController: _className,
                    focusNode: _classFocus,
                    optionsBuilder: (value) =>
                        _filteredTextOptions(value.text, _regularClassOptions),
                    onSelected: _selectClass,
                    fieldViewBuilder:
                        (
                          context,
                          textEditingController,
                          focusNode,
                          onFieldSubmitted,
                        ) => TextField(
                          controller: textEditingController,
                          focusNode: focusNode,
                          enabled: !_saving && !AppSession.supportReadOnly,
                          style: _entrySheetDropdownTextStyle,
                          textInputAction: TextInputAction.next,
                          decoration: InputDecoration(
                            labelText: _hasSelectedMeatSection
                                ? 'Regular Class'
                                : 'Class',
                            hintText: 'Type to search classes',
                            prefixIcon: const Icon(Icons.search),
                            helperText: _hasSelectedMeatSection
                                ? 'Choose a regular class, or choose a Commercial Entry above.'
                                : 'Select a section that allows Meat Classes to enter Commercial rabbits.',
                            helperStyle: TextStyle(
                              color: AppColors.headerForeground.withValues(
                                alpha: .82,
                              ),
                            ),
                            border: const OutlineInputBorder(),
                          ),
                          onChanged: (value) {
                            if (_regularClassOptions.contains(value)) return;
                            setState(() => _classValue = null);
                          },
                          onSubmitted: (_) {
                            final matches = _filteredTextOptions(
                              textEditingController.text,
                              _regularClassOptions,
                            ).toList();
                            if (matches.length == 1) {
                              _selectClass(matches.single);
                            }
                            onFieldSubmitted();
                          },
                        ),
                    optionsViewBuilder: (context, onSelected, options) =>
                        _entryAutocompleteOptions(
                          context: context,
                          options: options,
                          onSelected: onSelected,
                          labelForOption: (option) => option,
                        ),
                  ),
                  const SizedBox(height: 12),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Fur / Wool Entry'),
                    subtitle: const Text(
                      'Mark this animal as entered in Fur/Wool for this section',
                    ),
                    value: _isFur,
                    onChanged: (_saving || AppSession.supportReadOnly)
                        ? null
                        : (v) => setState(() {
                            _isFur = v;
                            if (!_isFur) _furVarietyValue = null;
                            _msg = null;
                          }),
                  ),
                  if (_isFur) ...[
                    const SizedBox(height: 10),
                    TextField(
                      controller: _furNotes,
                      enabled: !_saving && !AppSession.supportReadOnly,
                      minLines: 2,
                      maxLines: 4,
                      style: _entrySheetDropdownTextStyle,
                      decoration: const InputDecoration(
                        labelText: 'Fur / Wool Notes',
                        labelStyle: _entrySheetInputLabelStyle,
                        floatingLabelStyle: _entrySheetFocusedInputLabelStyle,
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 10),
                    DropdownButtonFormField<String>(
                      initialValue: _furVarietyValue,
                      style: _entrySheetDropdownTextStyle,
                      dropdownColor: AppColors.surface,
                      iconEnabledColor: AppColors.muted,
                      iconDisabledColor: AppColors.muted,
                      decoration: const InputDecoration(
                        labelText: 'Fur / Wool Class',
                        border: OutlineInputBorder(),
                      ),
                      items: const [
                        DropdownMenuItem(
                          value: 'White',
                          child: Text(
                            'White',
                            style: _entrySheetDropdownTextStyle,
                          ),
                        ),
                        DropdownMenuItem(
                          value: 'Colored',
                          child: Text(
                            'Colored',
                            style: _entrySheetDropdownTextStyle,
                          ),
                        ),
                      ],
                      onChanged: (_saving || AppSession.supportReadOnly)
                          ? null
                          : (value) {
                              setState(() {
                                _furVarietyValue = value;
                                _msg = null;
                              });
                            },
                    ),
                  ],

                  _buildCommercialEntriesCard(),
                  const SizedBox(height: 10),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: _saving
                              ? null
                              : () => Navigator.pop(
                                  context,
                                  _savedSectionIdsDuringSession.isEmpty
                                      ? null
                                      : _savedSectionIdsDuringSession.toList(),
                                ),
                          child: const Text('Cancel'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: FilledButton(
                          onPressed: _saving ? null : () => _save(),
                          child: Text(_saving ? 'Saving…' : 'Save'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: OutlinedButton(
                          onPressed: _saving ? null : () => _save(reset: true),
                          child: const Text('Save & Add Another'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
    );
  }
}

class UpperCaseTextFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    return newValue.copyWith(
      text: newValue.text.toUpperCase(),
      selection: newValue.selection,
    );
  }
}
