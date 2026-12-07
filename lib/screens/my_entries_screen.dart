import 'package:ringmaster_show/services/page_refresh_navigation.dart';
import '../utils/exhibitor_entry_order.dart';
import '../widgets/add_fur_wool_dialog.dart';
import '../services/entry_section_service.dart';
import '../widgets/entry_section_selection_dialog.dart';
// lib/screens/my_entries_screen.dart
// ignore_for_file: avoid_web_libraries_in_flutter, deprecated_member_use

import 'package:flutter/material.dart';
import 'dart:convert';
import 'dart:html' as html;
import 'package:ringmaster_show/services/ringmaster_backend.dart';
import 'package:ringmaster_show/widgets/ringmaster_page_shell.dart';

import 'admin/closeout/data/report_catalog_order.dart';
import 'admin/closeout/utils/report_entry_order.dart';
import 'my_animals_screen.dart';
import 'show_addon_registrations_screen.dart';
import 'account_settings_screen.dart';
import 'cart_screen.dart';
import 'exhibitor_past_reports_screen.dart';
import 'package:ringmaster_show/screens/admin/entries_by_breed_section_table.dart';
import '../services/app_session.dart';
import '../services/show_addon_service.dart';
import '../theme/app_theme.dart';
import '../utils/date_time_utils.dart';
import '../utils/entry_class_name.dart';
import '../widgets/edit_entry_dialog.dart';
import '../utils/entry_change_deadlines.dart';
import '../widgets/exhibitor_navigation.dart';
import '../widgets/meat_pen_tattoos.dart';
import '../utils/species_sex.dart';
import '../widgets/rm_widgets.dart';
import '../widgets/stripe_payment_confirmation_dialog.dart';
import '../widgets/submitted_balance_payment.dart';
import '../widgets/show_layout_scope.dart';
import '../widgets/show_section_tabs.dart';

SupabaseClient get supabase => ringMasterClient;

class MyEntriesScreen extends StatefulWidget {
  const MyEntriesScreen({super.key, this.showPastReports = false});

  final bool showPastReports;

  @override
  State<MyEntriesScreen> createState() => _MyEntriesScreenState();
}

class _MyEntriesScreenState extends State<MyEntriesScreen> {
  bool _loading = true;
  String? _msg;

  final Map<String, Map<String, dynamic>> _showsById = {};
  final Map<String, Map<String, dynamic>> _sectionsById = {};
  final Map<String, Map<String, dynamic>> _exhibitorsById = {};

  List<Map<String, dynamic>> _entries = [];
  final Set<String> _expandedShowIds = {};
  late bool _showPastReports = widget.showPastReports;
  Future<List<_DraftEntryCart>>? _draftCarts;
  Future<Map<String, String>>? _addOnShows;
  String? _currentEntriesOwner;
  bool? _updatedLayout;
  int _loadGeneration = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final updated = ShowLayoutScope.isUpdated(context);
    final owner = updated ? AppSession.householdOwnerUserId : null;
    if (owner != _currentEntriesOwner) {
      _currentEntriesOwner = owner;
      _draftCarts = null;
      _addOnShows = null;
    }
    if (_updatedLayout != updated) {
      final starting = _updatedLayout == null;
      _updatedLayout = updated;
      if (starting && Uri.base.fragment.contains('stripe=success')) {
        _handleStripeSuccessReturn();
      } else {
        _load();
      }
    }
  }

  Future<List<_DraftEntryCart>> _loadDraftCarts(String owner) async {
    final rows = await supabase
        .from('entry_carts')
        .select('id,show_id,shows(name,start_date),entry_cart_items!inner(id)')
        .eq('user_id', owner)
        .eq('status', 'active')
        .limit(1, referencedTable: 'entry_cart_items')
        .order('created_at', ascending: false);
    return [
      for (final row in rows)
        _DraftEntryCart(
          id: row['id'] as String,
          showId: row['show_id'] as String,
          showName: (row['shows'] as Map?)?['name'] as String? ?? 'Show',
          showDate: _parseTs((row['shows'] as Map?)?['start_date']),
        ),
    ];
  }

  void _reloadDraftCarts() {
    setState(() => _draftCarts = null);
  }

  Future<List<_DraftEntryCart>>? get _draftFuture {
    final owner = _currentEntriesOwner;
    return owner == null ? null : (_draftCarts ??= _loadDraftCarts(owner));
  }

  Future<Map<String, String>> _loadAddOnShows(String owner) async {
    try {
      final rows = await ShowAddonService().registrations(ownerId: owner);
      return {
        for (final row in rows)
          if (row['show_id'] case final String id when id.isNotEmpty)
            id: (row['show_name'] as String?) ?? 'Show',
      };
    } on PostgrestException catch (e) {
      if (e.code == 'PGRST202') return const {};
      rethrow;
    }
  }

  Future<Map<String, String>>? get _addOnShowsFuture {
    final owner = _currentEntriesOwner;
    return owner == null ? null : (_addOnShows ??= _loadAddOnShows(owner));
  }

  Future<void> _resumeCheckout(_DraftEntryCart cart) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        settings: RefreshLocation(
          RefreshPage.cart,
          showId: cart.showId,
          detail: cart.id,
        ).settings(),
        builder: (_) => CartScreen(
          cartId: cart.id,
          showId: cart.showId,
          showName: cart.showName,
        ),
      ),
    );
    if (!mounted) return;
    _addOnShows = null;
    _reloadDraftCarts();
    await _load();
  }

  void _openAddOns({String? showId, String? showName}) {
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => showId == null
            ? const ShowAddonRegistrationsScreen()
            : ShowAddonRegistrationsScreen.forExhibitor(
                showId: showId,
                showName: showName ?? 'Show',
              ),
      ),
    );
  }

  void _handleStripeSuccessReturn() {
    final uri = Uri.base;
    final fragment = uri.fragment;

    if (!fragment.contains('stripe=success')) return;

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;

      await _load(); // use your existing entries reload method

      if (!mounted) return;

      final returnUri = Uri.parse(fragment);
      final confirmed = await showStripePaymentConfirmation(
        context,
        checkoutSessionId: returnUri.queryParameters['session_id'],
      );
      if (!mounted) return;
      await _load();
      if (!confirmed || !mounted) return;
      html.window.history.replaceState(
        null,
        '',
        '${Uri.base.origin}/#/entries',
      );
    });
  }

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    final userId = AppSession.householdOwnerUserId;
    final updated = _updatedLayout == true;
    if (userId == null) {
      setState(() {
        _loading = false;
        _msg = 'Not signed in.';
      });
      return;
    }

    setState(() {
      _loading = true;
      _msg = null;
    });

    try {
      final myExhibitorRows = await supabase
          .from('exhibitors')
          .select('id')
          .eq('owner_user_id', userId);

      final myExhibitorIds = (myExhibitorRows as List)
          .map((e) => (e['id'] ?? '').toString())
          .where((id) => id.isNotEmpty)
          .toSet();

      final selectColumns =
          'id,show_id,exhibitor_id,animal_id,'
          '${updated ? 'animal_name,' : ''}species,tattoo,meat_pen_id,meat_pen_tattoos,breed,variety,sex,'
          'class_name,status,is_fur,section_id,created_at,exhibitor_user_id';

      final rowsById = <String, Map<String, dynamic>>{};

      final accountRows = await supabase
          .from('entries')
          .select(selectColumns)
          .eq('exhibitor_user_id', userId)
          .order('created_at', ascending: true);

      for (final row in (accountRows as List).cast<Map<String, dynamic>>()) {
        final id = (row['id'] ?? '').toString();
        if (id.isNotEmpty) rowsById[id] = row;
      }

      if (myExhibitorIds.isNotEmpty) {
        final exhibitorRows = await supabase
            .from('entries')
            .select(selectColumns)
            .inFilter('exhibitor_id', myExhibitorIds.toList())
            .order('created_at', ascending: true);

        for (final row
            in (exhibitorRows as List).cast<Map<String, dynamic>>()) {
          final id = (row['id'] ?? '').toString();
          if (id.isNotEmpty) rowsById[id] = row;
        }
      }

      var entries = rowsById.values.toList()
        ..sort(
          (a, b) => (a['created_at'] ?? '').toString().compareTo(
            (b['created_at'] ?? '').toString(),
          ),
        );
      if (updated) await _fillMissingAnimalNames(userId, entries);

      final showIds = entries
          .map((e) => (e['show_id'] ?? '').toString())
          .where((s) => s.isNotEmpty)
          .toSet();

      final showsById = <String, Map<String, dynamic>>{};
      final sectionsById = <String, Map<String, dynamic>>{};
      final exhibitorsById = <String, Map<String, dynamic>>{};
      if (showIds.isNotEmpty) {
        final shows = await supabase
            .from('shows')
            .select(
              'id,name,start_date,entry_open_at,entry_close_at,is_locked,finalized_at,entry_change_cutoffs,'
              'superintendent_judge_order_published,'
              'superintendent_judge_order_published_at',
            )
            .inFilter('id', showIds.toList());

        showsById.addAll({
          for (final s in (shows as List).cast<Map<String, dynamic>>())
            s['id'].toString(): s,
        });

        final sections = await supabase
            .from('show_sections')
            .select('id,show_id,display_name,kind,letter,sort_order')
            .inFilter('show_id', showIds.toList());

        sectionsById.addAll({
          for (final s in (sections as List).cast<Map<String, dynamic>>())
            s['id'].toString(): s,
        });
      }

      entries = await withReportCatalogOrder(
        supabase,
        '',
        entries,
        additionalShowIds: showIds,
      );
      for (final entry in entries) {
        final section = sectionsById[entry['section_id']];
        entry['section_kind'] = section?['kind'];
        entry['section_letter'] = section?['letter'];
        entry['section_sort_order'] = section?['sort_order'];
      }

      final exhibitorIds = entries
          .map((e) => (e['exhibitor_id'] ?? '').toString())
          .where((s) => s.isNotEmpty)
          .toSet();

      if (exhibitorIds.isNotEmpty) {
        final exRows = await supabase
            .from('exhibitors')
            .select('id,showing_name,display_name')
            .inFilter('id', exhibitorIds.toList());

        exhibitorsById.addAll({
          for (final e in (exRows as List).cast<Map<String, dynamic>>())
            e['id'].toString(): e,
        });
      }

      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _entries = entries;
        _showsById
          ..clear()
          ..addAll(showsById);
        _sectionsById
          ..clear()
          ..addAll(sectionsById);
        _exhibitorsById
          ..clear()
          ..addAll(exhibitorsById);
        _loading = false;
      });
    } catch (e) {
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _loading = false;
        _msg = 'Load failed: $e';
      });
    }
  }

  Future<void> _fillMissingAnimalNames(
    String owner,
    List<Map<String, dynamic>> entries,
  ) async {
    final missing = [
      for (final entry in entries)
        if (!hasMeatPenId(entry) &&
            (entry['animal_name'] as String?)?.trim().isNotEmpty != true &&
            entry['animal_id'] is String)
          entry,
    ];
    if (missing.isEmpty) return;

    final ids = missing.map((entry) => entry['animal_id'] as String).toSet();
    final names = <String, String>{};
    try {
      for (var offset = 0; offset < ids.length; offset += 100) {
        final animals = await supabase
            .from('animals')
            .select('id,name')
            .eq('owner_user_id', owner)
            .inFilter('id', ids.skip(offset).take(100).toList())
            .isFilter('deleted_at', null);
        for (final animal in animals) {
          if (animal['name'] case final String name
              when name.trim().isNotEmpty) {
            names[animal['id'] as String] = name;
          }
        }
      }
    } on PostgrestException {
      // A missing saved animal name should not hide the entry.
    }
    for (final entry in missing) {
      if (names[entry['animal_id']] case final name?) {
        entry['animal_name'] = name;
      }
    }
  }

  DateTime? _parseTs(dynamic v) {
    if (v == null) return null;
    return DateTime.tryParse(v.toString());
  }

  DateTime? _showStartDate(String showId) {
    return _parseTs(_showsById[showId]?['start_date']);
  }

  String _showTitle(String showId) {
    final s = _showsById[showId];
    if (s == null) return 'Show';
    final name = (s['name'] ?? 'Show').toString();
    final sd = _parseTs(s['start_date']);
    final date = sd == null
        ? ''
        : ' (${sd.toIso8601String().substring(0, 10)})';
    return '$name$date';
  }

  bool _deadlinePassedForShow(String showId) {
    final closeAt = _parseTs(_showsById[showId]?['entry_close_at']);
    if (closeAt == null) return false;
    return !DateTime.now().isBefore(closeAt);
  }

  bool _hideShowAfter48h(String showId) {
    final sd = _showStartDate(showId);
    if (sd == null) return false;
    final cutoff = sd.toLocal().add(const Duration(hours: 48));
    return DateTime.now().isAfter(cutoff);
  }

  String _exhibitorLabelById(String? exhibitorId) {
    final id = (exhibitorId ?? '').toString();
    if (id.isEmpty) return '(Unknown Exhibitor)';
    final e = _exhibitorsById[id];
    if (e == null) return '(Unknown Exhibitor)';
    final sn = (e['showing_name'] ?? '').toString().trim();
    if (sn.isNotEmpty) return sn;
    final dn = (e['display_name'] ?? '').toString().trim();
    if (dn.isNotEmpty) return dn;
    return '(Unknown Exhibitor)';
  }

  String _sectionLabel(String? sectionId) {
    final id = (sectionId ?? '').toString();
    final s = _sectionsById[id];
    if (s == null) return 'Section';
    final dn = (s['display_name'] ?? '').toString().trim();
    if (dn.isNotEmpty) return dn;

    final kind = (s['kind'] ?? '').toString().trim();
    final letter = (s['letter'] ?? '').toString().trim();
    if (kind.isNotEmpty && letter.isNotEmpty) {
      return '${kind[0].toUpperCase()}${kind.substring(1)} $letter';
    }
    return 'Section';
  }

  Future<void> _scratchEntry(Map<String, dynamic> entry) async {
    final id = entry['id']?.toString() ?? '';
    if (id.isEmpty) return;

    try {
      final sections = await chooseEntrySections(
        context,
        entry: entry,
        action: 'Scratch',
      );
      if (sections == null) return;
      await EntrySectionService.apply(entry, sections, scratched: true);

      await _load();

      if (!mounted) return;
      setState(() {
        _msg = 'Entry scratched.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _msg = 'Scratch failed: $e');
    }
  }

  Future<void> _restoreEntry(Map<String, dynamic> entry) async {
    final id = entry['id']?.toString() ?? '';
    if (id.isEmpty) return;

    final showId = entry['show_id']?.toString() ?? '';
    if (showId.isEmpty) return;

    if (_deadlinePassedForShow(showId)) {
      setState(() {
        _msg =
            'Entry deadline passed. Scratched entries can no longer be restored.';
      });
      return;
    }

    try {
      final sections = await chooseEntrySections(
        context,
        entry: entry,
        action: 'Restore',
      );
      if (sections == null) return;
      await EntrySectionService.apply(entry, sections, scratched: false);

      await _load();

      if (!mounted) return;
      setState(() {
        _msg = 'Entry restored.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _msg = 'Restore failed: $e');
    }
  }

  Future<List<Map<String, dynamic>>> _loadMyAnimals({
    String? currentAnimalId,
  }) async {
    final userId = AppSession.householdOwnerUserId;
    if (userId == null) return [];

    final myExhibitorRows = await supabase
        .from('exhibitors')
        .select('id')
        .eq('owner_user_id', userId);

    final myExhibitorIds = (myExhibitorRows as List)
        .map((e) => (e['id'] ?? '').toString())
        .where((id) => id.isNotEmpty)
        .toSet();

    final selectColumns = 'id,species,name,tattoo,breed,variety,sex,birth_date';
    final animalsById = <String, Map<String, dynamic>>{};

    final ownedRows = await supabase
        .from('animals')
        .select(selectColumns)
        .eq('owner_user_id', userId)
        .isFilter('deleted_at', null)
        .order('created_at', ascending: false);

    for (final row in (ownedRows as List).cast<Map<String, dynamic>>()) {
      final id = (row['id'] ?? '').toString();
      if (id.isNotEmpty) animalsById[id] = row;
    }

    if (myExhibitorIds.isNotEmpty) {
      final exhibitorAnimalRows = await supabase
          .from('animals')
          .select(selectColumns)
          .inFilter('exhibitor_id', myExhibitorIds.toList())
          .isFilter('deleted_at', null)
          .order('created_at', ascending: false);

      for (final row
          in (exhibitorAnimalRows as List).cast<Map<String, dynamic>>()) {
        final id = (row['id'] ?? '').toString();
        if (id.isNotEmpty) animalsById[id] = row;
      }
    }

    final animals = animalsById.values.toList();

    final existingId = (currentAnimalId ?? '').trim();
    final alreadyLoaded = animals.any(
      (a) => (a['id'] ?? '').toString() == existingId,
    );

    if (existingId.isNotEmpty && !alreadyLoaded) {
      // Preserve an existing entry's animal selection even if the saved animal
      // was later deleted. New selections above only include active animals.
      final currentRows = await supabase
          .from('animals')
          .select(selectColumns)
          .eq('id', existingId)
          .limit(1);

      final currentAnimals = (currentRows as List).cast<Map<String, dynamic>>();
      if (currentAnimals.isNotEmpty) {
        animals.insert(0, currentAnimals.first);
      }
    }

    return animals;
  }

  Future<List<Map<String, dynamic>>> _loadMyExhibitors() async {
    final userId = AppSession.householdOwnerUserId;
    if (userId == null) return [];

    final rows = await supabase
        .from('exhibitors')
        .select('id,showing_name,display_name')
        .eq('owner_user_id', userId)
        .order('display_name', ascending: true);

    return (rows as List).cast<Map<String, dynamic>>();
  }

  Future<void> _addFurWool(Map<String, dynamic> entry) async {
    if (AppSession.supportReadOnly) return;
    final result = await showAddFurWoolDialog(context, entry);
    if (!mounted || result == null) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        settings: RefreshLocation(
          RefreshPage.cart,
          showId: result['show_id'] as String,
          detail: result['cart_id'] as String,
        ).settings(),
        builder: (_) => CartScreen(
          cartId: result['cart_id'] as String,
          showId: result['show_id'] as String,
          showName: result['show_name'] as String,
        ),
      ),
    );
    if (!mounted) return;
    _reloadDraftCarts();
    await _load();
  }

  Future<void> _editEntry(Map<String, dynamic> entry) async {
    final showId = entry['show_id']?.toString() ?? '';
    final show = _showsById[showId];
    if (showId.isEmpty ||
        AppSession.supportReadOnly ||
        show?['is_locked'] == true ||
        show?['finalized_at'] != null) {
      return;
    }

    final canMove = !_deadlinePassedForShow(showId);
    final hasChangeDeadlines = show?['entry_change_cutoffs'] != null;
    final openFields = openEntryChangeFields(show, entry, DateTime.now());
    if (openFields.isEmpty && (hasMeatPenId(entry) || !canMove)) {
      setState(() => _msg = 'The change deadlines for this entry have passed.');
      return;
    }

    if (hasMeatPenId(entry)) {
      if (AppSession.supportReadOnly) return;
      if (await showMeatPenTattooUpdate(context, entry)) await _load();
      return;
    }

    final currentAnimalId = (entry['animal_id'] ?? '').toString();
    var animals = canMove
        ? await _loadMyAnimals(currentAnimalId: currentAnimalId)
        : <Map<String, dynamic>>[];
    final exhibitors = canMove
        ? await _loadMyExhibitors()
        : <Map<String, dynamic>>[];

    List<Map<String, dynamic>> breeds;
    try {
      final rows = await supabase
          .from('breeds')
          .select(
            'id,name,species,class_system,has_prejunior,local_show_id,is_active',
          )
          .or('local_show_id.is.null,local_show_id.eq.$showId');
      final overrides = await supabase
          .from('show_breeds')
          .select('breed_id,class_system_override')
          .eq('show_id', showId);
      breeds = rows.map((row) => Map<String, dynamic>.from(row)).toList();
      for (final breed in breeds) {
        for (final override in overrides) {
          if (override['breed_id'] == breed['id'] &&
              (override['class_system_override'] ?? '')
                  .toString()
                  .trim()
                  .isNotEmpty) {
            breed['class_system'] = override['class_system_override'];
          }
        }
      }
      // Prefer this show's local catalog record over a global name match.
      breeds.sort(
        (a, b) => (b['local_show_id'] == showId ? 1 : 0).compareTo(
          a['local_show_id'] == showId ? 1 : 0,
        ),
      );
    } catch (_) {
      if (mounted) {
        setState(
          () => _msg = 'Unable to load breed classes. Please try again.',
        );
      }
      return;
    }

    if (!mounted) return;
    final showSections =
        _sectionsById.values
            .where((s) => (s['show_id'] ?? '').toString() == showId)
            .toList()
          ..sort((a, b) {
            int kindRank(dynamic value) {
              final v = (value ?? '').toString().trim().toLowerCase();
              if (v == 'open') return 0;
              if (v == 'youth') return 1;
              return 99;
            }

            int toInt(dynamic value, [int fallback = 9999]) {
              if (value == null) return fallback;
              if (value is int) return value;
              return int.tryParse(value.toString()) ?? fallback;
            }

            final kindCmp = kindRank(a['kind']).compareTo(kindRank(b['kind']));
            if (kindCmp != 0) return kindCmp;

            final sortCmp = toInt(
              a['sort_order'],
            ).compareTo(toInt(b['sort_order']));
            if (sortCmp != 0) return sortCmp;

            return (a['letter'] ?? '').toString().compareTo(
              (b['letter'] ?? '').toString(),
            );
          });

    final result = await showDialog<EditEntryResult>(
      context: context,
      builder: (_) => EditEntryDialog(
        breeds: breeds,
        initialClassName: (entry['class_name'] ?? '').toString(),
        initialAnimalId: (entry['animal_id'] ?? '').toString(),
        initialTattoo: (entry['tattoo'] ?? '').toString(),
        initialSectionId: (entry['section_id'] ?? '').toString(),
        initialExhibitorId: (entry['exhibitor_id'] ?? '').toString(),
        animals: animals,
        exhibitors: exhibitors,
        sections: showSections,
        sectionLabel: _sectionLabel,
        entrySnapshot: hasChangeDeadlines ? entry : null,
        openFields: openFields,
        canMove: canMove,
        onAddNewAnimal: () async {
          await Navigator.push(
            context,
            MaterialPageRoute(
              settings: const RefreshLocation(RefreshPage.animals).settings(),
              builder: (_) => const MyAnimalsScreen(),
            ),
          );
        },
        reloadAnimals: () async {
          animals = await _loadMyAnimals(currentAnimalId: currentAnimalId);
          return animals;
        },
      ),
    );

    if (!mounted || result == null) return;

    final newClass = canonicalEntryClassName(result.className);
    if (newClass.isEmpty && !hasChangeDeadlines) {
      setState(() => _msg = 'Class is required.');
      return;
    }

    final newSectionId = result.sectionId.trim();
    if (newSectionId.isEmpty) {
      setState(() => _msg = 'Show section is required.');
      return;
    }

    final newExhibitorId = result.exhibitorId.trim();
    if (newExhibitorId.isEmpty) {
      setState(() => _msg = 'Exhibitor is required.');
      return;
    }

    final classificationChanges = <String, dynamic>{
      ...result.classificationChanges,
      if (result.tattoo !=
              (entry['tattoo'] ?? '').toString().trim().toUpperCase() &&
          (!hasChangeDeadlines ||
              openFields.contains(EntryChangeField.earNumber)))
        'tattoo': result.tattoo,
      if (newClass.isNotEmpty &&
          newClass != canonicalEntryClassName(entry['class_name']) &&
          (!hasChangeDeadlines ||
              openFields.contains(EntryChangeField.entryClass)))
        'class_name': newClass,
    };
    if (result.chooseSections ||
        (result.animalId == currentAnimalId &&
            newSectionId == entry['section_id'] &&
            newExhibitorId == entry['exhibitor_id'])) {
      if (classificationChanges.isEmpty) return;
      try {
        final sections = result.chooseSections
            ? await chooseEntrySections(
                context,
                entry: entry,
                action: 'Apply edits',
              )
            : <String>[newSectionId];
        if (sections == null) return;
        await EntrySectionService.apply(
          entry,
          sections,
          changes: classificationChanges,
        );
        if (mounted) await _load();
      } catch (e) {
        if (mounted) setState(() => _msg = 'Edit failed: $e');
      }
      return;
    }

    final exhibitorBelongsToAccount = exhibitors.any(
      (e) => (e['id'] ?? '').toString() == newExhibitorId,
    );
    if (!exhibitorBelongsToAccount) {
      setState(
        () => _msg = 'Selected exhibitor was not found on your account.',
      );
      return;
    }

    final selectedSection = showSections
        .where((s) => (s['id'] ?? '').toString() == newSectionId)
        .toList();
    if (selectedSection.isEmpty) {
      setState(() => _msg = 'Selected show section was not found.');
      return;
    }

    // Youth eligibility is enforced when entries are created. This screen does
    // not select exhibitors.is_youth because that column does not exist in the
    // current exhibitors table.

    final swapping = result.animalId != currentAnimalId;
    final a = swapping
        ? animals
              .where((a) => (a['id'] ?? '').toString() == result.animalId)
              .firstOrNull
        : entry;
    if (a == null) {
      setState(() => _msg = 'Selected animal not found.');
      return;
    }

    final rawSpecies = (a['species'] ?? '').toString().trim().toLowerCase();
    final species = (rawSpecies == 'rabbit' || rawSpecies == 'cavy')
        ? rawSpecies
        : null;

    if (species == null) {
      setState(() => _msg = 'Animal species must be rabbit or cavy.');
      return;
    }

    try {
      await supabase
          .from('entries')
          .update({
            if (swapping) ...{
              'animal_id': a['id'],
              'species': species,
              if (!hasChangeDeadlines) ...{
                'breed': a['breed'],
                'variety': a['variety'],
                'sex': a['sex'],
              },
            },
            ...classificationChanges,
            if (!hasChangeDeadlines) ...{
              'tattoo': result.tattoo,
              'class_name': newClass,
            },
            'section_id': newSectionId,
            'exhibitor_id': newExhibitorId,
          })
          .eq('id', entry['id']);
      if (mounted) await _load();
    } catch (e) {
      if (mounted) setState(() => _msg = 'Edit failed: $e');
    }
  }

  Map<String, Map<String, List<Map<String, dynamic>>>> _grouped() {
    final Map<String, Map<String, List<Map<String, dynamic>>>> out = {};
    for (final e in _entries) {
      final showId = (e['show_id'] ?? '').toString();
      final exhibitorId = (e['exhibitor_id'] ?? '').toString();

      if (showId.isEmpty) continue;
      out.putIfAbsent(showId, () => {});
      out[showId]!.putIfAbsent(exhibitorId, () => []);
      out[showId]![exhibitorId]!.add(e);
    }

    return out;
  }

  void _openAnimals(BuildContext context) {
    if (AppSession.supportReadOnly) {
      setState(() {
        _msg = 'Animal management is disabled while viewing in support mode.';
      });
      return;
    }
    Navigator.push(
      context,
      MaterialPageRoute(
        settings: const RefreshLocation(RefreshPage.animals).settings(),
        builder: (_) => const MyAnimalsScreen(),
      ),
    );
  }

  void _openAccount(BuildContext context) {
    if (AppSession.supportReadOnly) {
      setState(() {
        _msg = 'Account settings are disabled while viewing in support mode.';
      });
      return;
    }
    Navigator.push(
      context,
      MaterialPageRoute(
        settings: const RefreshLocation(RefreshPage.account).settings(),
        builder: (_) => const AccountSettingsScreen(),
      ),
    );
  }

  void _openBreedCounts(BuildContext context, String showId, String showName) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => Scaffold(
          appBar: AppBar(title: Text('Breed Counts - $showName')),
          body: EntriesByBreedSectionTable(
            showId: showId,
            showName: showName,
            includeScratched: false,
            showExportButton: false,
            showExhibitorCounts: true,
            title: 'Breed Counts',
          ),
        ),
      ),
    );
  }

  bool _judgeOrderPublishedForShow(String showId) {
    return _showsById[showId]?['superintendent_judge_order_published'] == true;
  }

  String _publishedJudgeOrderTimestamp(String showId) {
    final raw = _showsById[showId]?['superintendent_judge_order_published_at'];
    if (raw == null) return '';
    return formatLocalDateTime(raw.toString());
  }

  Future<void> _openJudgeOrder(
    BuildContext context,
    String showId,
    String showName,
  ) async {
    if (!_judgeOrderPublishedForShow(showId)) {
      setState(() {
        _msg = 'Judge order has not been published for this show yet.';
      });
      return;
    }

    await showDialog<void>(
      context: context,
      builder: (_) => _JudgeOrderDialog(
        showId: showId,
        showName: showName,
        publishedAt: _publishedJudgeOrderTimestamp(showId),
        sectionLabel: _sectionLabel,
      ),
    );
  }

  void _downloadEntriesForShow(String showId, String showName) {
    final grouped = _grouped();
    final exhibitorBuckets =
        grouped[showId] ?? const <String, List<Map<String, dynamic>>>{};

    if (exhibitorBuckets.isEmpty) {
      setState(() => _msg = 'No entries found to download for this show.');
      return;
    }

    String esc(dynamic value) => htmlEscape.convert((value ?? '').toString());

    final exhibitorIds = exhibitorBuckets.keys.toList()
      ..sort(
        (a, b) => _exhibitorLabelById(
          a,
        ).toLowerCase().compareTo(_exhibitorLabelById(b).toLowerCase()),
      );

    final totalEntries = exhibitorBuckets.values.fold<int>(
      0,
      (sum, list) => sum + list.length,
    );

    final generatedAt = formatLocalDateTime(DateTime.now().toIso8601String());
    final closeAt = _parseTs(_showsById[showId]?['entry_close_at']);
    final deadlineText = closeAt == null
        ? 'Entry deadline not set'
        : 'Entry deadline: ${formatLocalDateTime(closeAt.toIso8601String())}';

    final buffer = StringBuffer();

    buffer.writeln('''
<!doctype html>
<html>
<head>
  <meta charset="utf-8">
  <title>${esc(showName)} Entries</title>
  <style>
    @page { size: letter; margin: 0.45in; }
    * { box-sizing: border-box; }
    body {
      margin: 0;
      font-family: Arial, Helvetica, sans-serif;
      color: #111827;
      background: #ffffff;
      font-size: 12px;
    }
    .header {
      border: 2px solid #0f2d52;
      border-radius: 12px;
      padding: 16px 18px;
      margin-bottom: 16px;
      background: #f8fafc;
    }
    .brand {
      font-size: 12px;
      text-transform: uppercase;
      letter-spacing: 1.5px;
      color: #0f2d52;
      font-weight: 700;
      margin-bottom: 4px;
    }
    h1 {
      margin: 0;
      font-size: 24px;
      color: #0f2d52;
    }
    .subtitle {
      margin-top: 6px;
      color: #374151;
      font-size: 13px;
    }
    .summary {
      display: flex;
      gap: 10px;
      flex-wrap: wrap;
      margin-top: 12px;
    }
    .pill {
      border: 1px solid #cbd5e1;
      border-radius: 999px;
      padding: 6px 10px;
      background: #ffffff;
      font-weight: 700;
      color: #1f2937;
    }
    .notice {
      border-left: 5px solid #f6c834;
      padding: 10px 12px;
      margin: 0 0 16px 0;
      background: #fffbeb;
      color: #374151;
      line-height: 1.4;
    }
    .exhibitor {
      break-inside: avoid;
      page-break-inside: avoid;
      margin-bottom: 18px;
      border: 1px solid #d1d5db;
      border-radius: 12px;
      overflow: hidden;
    }
    .exhibitor-head {
      background: #0f2d52;
      color: #ffffff;
      padding: 10px 12px;
      display: flex;
      justify-content: space-between;
      gap: 12px;
      align-items: center;
      font-weight: 700;
    }
    .entry-count {
      font-size: 11px;
      background: rgba(255,255,255,.16);
      border-radius: 999px;
      padding: 4px 8px;
      white-space: nowrap;
    }
    table {
      width: 100%;
      border-collapse: collapse;
    }
    th {
      background: #e5e7eb;
      color: #111827;
      text-align: left;
      font-size: 10px;
      text-transform: uppercase;
      letter-spacing: .4px;
      padding: 7px 6px;
      border-bottom: 1px solid #9ca3af;
    }
    td {
      padding: 7px 6px;
      border-bottom: 1px solid #e5e7eb;
      vertical-align: top;
    }
    tr:last-child td { border-bottom: none; }
    tr:nth-child(even) td { background: #f9fafb; }
    .status-scratched {
      color: #991b1b;
      font-weight: 700;
    }
    .footer {
      margin-top: 18px;
      padding-top: 10px;
      border-top: 1px solid #d1d5db;
      color: #6b7280;
      font-size: 10px;
      display: flex;
      justify-content: space-between;
      gap: 12px;
    }
    @media print {
      .no-print { display: none; }
      body { font-size: 11px; }
      .exhibitor { break-inside: avoid; page-break-inside: avoid; }
    }
  </style>
</head>
<body>
  <div class="header">
    <div class="brand">RingMaster Show</div>
    <h1>${esc(showName)}</h1>
    <div class="subtitle">Exhibitor Entries Report</div>
    <div class="summary">
      <div class="pill">${exhibitorIds.length} exhibitor${exhibitorIds.length == 1 ? '' : 's'}</div>
      <div class="pill">$totalEntries entr${totalEntries == 1 ? 'y' : 'ies'}</div>
      <div class="pill">${esc(deadlineText)}</div>
    </div>
  </div>

  <div class="notice">
    Please review all entries carefully. If anything is incorrect, contact the show secretary before judging begins.
    This report is intended to match the check-in style used by show administration.
  </div>
''');

    for (final exhibitorId in exhibitorIds) {
      final exhibitorName = _exhibitorLabelById(exhibitorId);
      final entries = List<Map<String, dynamic>>.from(
        exhibitorBuckets[exhibitorId] ?? const [],
      )..sort(compareReportEntryRows);

      buffer.writeln('''
  <section class="exhibitor">
    <div class="exhibitor-head">
      <div>${esc(exhibitorName)}</div>
      <div class="entry-count">${entries.length} entr${entries.length == 1 ? 'y' : 'ies'}</div>
    </div>
    <table>
      <thead>
        <tr>
          <th>Section</th>
          <th>Animal</th>
          <th>Tattoo / Ear #</th>
          <th>Breed</th>
          <th>Variety</th>
          <th>Class</th>
          <th>Sex</th>
          <th>Status</th>
        </tr>
      </thead>
      <tbody>
''');

      for (final e in entries) {
        final rawStatus = (e['status'] ?? 'entered').toString().trim();
        final status = rawStatus.isEmpty ? 'entered' : rawStatus;
        final statusClass = status.toLowerCase() == 'scratched'
            ? ' class="status-scratched"'
            : '';

        buffer.writeln('''
        <tr>
          <td>${esc(_sectionLabel(e['section_id']))}</td>
          <td>${esc(e['animal_name'])}</td>
          <td>${esc(e['tattoo'])}</td>
          <td>${esc(e['breed'])}</td>
          <td>${esc(e['variety'])}</td>
          <td>${esc(displayClassNameForSpecies(species: e['species'], className: e['class_name']))}</td>
          <td>${esc(displaySexForSpecies(species: e['species'], sex: e['sex'], className: e['class_name']))}</td>
          <td$statusClass>${esc(status)}</td>
        </tr>
''');
      }

      buffer.writeln('''
      </tbody>
    </table>
  </section>
''');
    }

    buffer.writeln('''
  <div class="footer">
    <div>Generated by RingMaster Show</div>
    <div>$generatedAt</div>
  </div>
  <script>
    window.addEventListener('load', function () {
      setTimeout(function () { window.print(); }, 350);
    });
  </script>
</body>
</html>
''');

    final blob = html.Blob([buffer.toString()], 'text/html;charset=utf-8');
    final url = html.Url.createObjectUrlFromBlob(blob);
    html.window.open(url, '_blank');

    Future.delayed(const Duration(seconds: 5), () {
      html.Url.revokeObjectUrl(url);
    });
  }

  @override
  Widget build(BuildContext context) {
    final updated = ShowLayoutScope.isUpdated(context);
    final grouped = _grouped();

    final visibleShowIds =
        grouped.keys.where((showId) => !_hideShowAfter48h(showId)).toList()
          ..sort((a, b) {
            final aDate = _showStartDate(a);
            final bDate = _showStartDate(b);

            if (aDate != null && bDate != null) {
              return aDate.compareTo(bDate);
            } else if (aDate != null) {
              return -1;
            } else if (bDate != null) {
              return 1;
            }

            return _showTitle(a).compareTo(_showTitle(b));
          });

    return RingMasterPageShell(
      title: 'RingMaster Show',
      subtitle: 'My Entries',
      showBackButton: true,
      useScrollView: false,
      bodyPadding: updated ? EdgeInsets.zero : const EdgeInsets.all(16),
      headerNavigation: updated
          ? const ExhibitorNavigation(current: ExhibitorDestination.entries)
          : null,
      actions: [
        if (!updated) ...[
          IconButton(
            tooltip: 'Contests & Add-Ons',
            icon: const Icon(Icons.confirmation_number_outlined),
            onPressed: _openAddOns,
          ),
          IconButton(
            tooltip: AppSession.supportReadOnly
                ? 'Animals disabled in support mode'
                : 'Animals',
            icon: const Icon(Icons.pets),
            onPressed: AppSession.supportReadOnly
                ? null
                : () => _openAnimals(context),
          ),
        ],
        IconButton(
          tooltip: AppSession.supportReadOnly
              ? 'Account disabled in support mode'
              : 'Account',
          icon: const Icon(Icons.manage_accounts),
          onPressed: AppSession.supportReadOnly
              ? null
              : () => _openAccount(context),
        ),
      ],
      body: updated
          ? Column(
              children: [
                Divider(
                  height: 1,
                  color: AppColors.headerForeground.withValues(alpha: .16),
                ),
                ShowSectionTabs(
                  labels: const {false: 'Current', true: 'Past Reports'},
                  selected: _showPastReports,
                  onSelected: (showPastReports) {
                    setState(() => _showPastReports = showPastReports);
                    PageRefreshScope.maybeOf(context)?.updateLocation(
                      context,
                      RefreshLocation(
                        showPastReports
                            ? RefreshPage.reports
                            : RefreshPage.entries,
                      ),
                    );
                  },
                ),
                Expanded(
                  child: _showPastReports
                      ? const ExhibitorPastReportsScreen(embedded: true)
                      : FutureBuilder<List<_DraftEntryCart>>(
                          key: ValueKey(_currentEntriesOwner),
                          future: _draftFuture,
                          builder: (context, draft) =>
                              FutureBuilder<Map<String, String>>(
                                future: _addOnShowsFuture,
                                builder: (context, addOns) =>
                                    _buildCurrentEntries(
                                      context,
                                      visibleShowIds,
                                      grouped,
                                      updated: true,
                                      draft: draft,
                                      addOns: addOns,
                                    ),
                              ),
                        ),
                ),
              ],
            )
          : _buildCurrentEntries(context, visibleShowIds, grouped),
    );
  }

  Widget _buildCurrentEntries(
    BuildContext context,
    List<String> visibleShowIds,
    Map<String, Map<String, List<Map<String, dynamic>>>> grouped, {
    bool updated = false,
    AsyncSnapshot<List<_DraftEntryCart>>? draft,
    AsyncSnapshot<Map<String, String>>? addOns,
  }) {
    final carts = draft?.data ?? const <_DraftEntryCart>[];
    final cartsByShow = <String, List<_DraftEntryCart>>{};
    for (final cart in carts) {
      cartsByShow.putIfAbsent(cart.showId, () => []).add(cart);
    }
    final addOnShows = addOns?.data ?? const <String, String>{};
    final showIds = {
      ...visibleShowIds,
      ...cartsByShow.keys,
      ...addOnShows.keys,
    };
    final loadingDrafts = draft?.connectionState == ConnectionState.waiting;
    final loadingAddOns = addOns?.connectionState == ConnectionState.waiting;
    return _loading
        ? const Center(child: CircularProgressIndicator())
        : showIds.isEmpty &&
              !loadingDrafts &&
              !loadingAddOns &&
              draft?.hasError != true &&
              addOns?.hasError != true &&
              (!updated || _msg == null)
        ? const RMEmptyState(
            title: 'No recent entries',
            subtitle: 'Shows disappear here 48 hours after their show date.',
            icon: Icons.receipt_long_outlined,
          )
        : ListView(
            padding: const EdgeInsets.all(AppSpacing.lg),
            children: [
              if (AppSession.supportReadOnly)
                Padding(
                  padding: const EdgeInsets.only(bottom: AppSpacing.md),
                  child: RMCard(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: const [
                        Icon(Icons.lock_outline, color: Colors.orange),
                        SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'You are viewing this account in support mode. Entry editing is disabled until you exit support mode.',
                            style: TextStyle(
                              color: Colors.orange,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              if (_msg != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: AppSpacing.md),
                  child: RMCard(
                    child: Text(
                      _msg!,
                      style: TextStyle(
                        color:
                            _msg!.toLowerCase().contains('failed') ||
                                _msg!.toLowerCase().contains('error') ||
                                _msg!.toLowerCase().contains('required') ||
                                _msg!.toLowerCase().contains('locked') ||
                                _msg!.toLowerCase().contains('disabled')
                            ? AppColors.danger
                            : AppColors.success,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              if ((loadingDrafts && carts.isEmpty) ||
                  (loadingAddOns && showIds.isEmpty))
                const LinearProgressIndicator(),
              if (draft?.hasError == true)
                RMCard(
                  child: ListTile(
                    title: const Text('Could not load draft carts.'),
                    trailing: TextButton(
                      onPressed: _reloadDraftCarts,
                      child: const Text('Retry'),
                    ),
                  ),
                ),
              if (addOns?.hasError == true)
                RMCard(
                  child: ListTile(
                    title: const Text('Could not load contests and add-ons.'),
                    trailing: TextButton(
                      onPressed: () => setState(() => _addOnShows = null),
                      child: const Text('Retry'),
                    ),
                  ),
                ),
              for (final showId in showIds) ...[
                if (cartsByShow[showId] case final drafts?)
                  for (final (index, cart) in drafts.indexed)
                    Padding(
                      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                      child: _buildDraftCard(
                        cart,
                        showAddOns:
                            updated &&
                            index == 0 &&
                            !visibleShowIds.contains(showId),
                      ),
                    ),
                if (visibleShowIds.contains(showId))
                  _ShowExpansionCard(
                    key: ValueKey(showId),
                    title: _showTitle(showId),
                    showId: showId,
                    updated: updated,
                    onOpenAddOns: updated
                        ? () => _openAddOns(
                            showId: showId,
                            showName: _showTitle(showId),
                          )
                        : null,
                    onBreedCounts: _openBreedCounts,
                    onDownloadEntries: _downloadEntriesForShow,
                    onJudgeOrder: _openJudgeOrder,
                    judgeOrderPublished: _judgeOrderPublishedForShow(showId),
                    deadlinePassed: _deadlinePassedForShow(showId),
                    show: _showsById[showId],
                    sectionsById: _sectionsById,
                    closeAt: _parseTs(_showsById[showId]?['entry_close_at']),
                    readOnly:
                        AppSession.supportReadOnly ||
                        _showsById[showId]?['is_locked'] == true ||
                        _showsById[showId]?['finalized_at'] != null,
                    exhibitorBuckets: grouped[showId] ?? const {},
                    exhibitorLabel: _exhibitorLabelById,
                    sectionLabel: _sectionLabel,
                    onEdit: _editEntry,
                    onAddFurWool: _addFurWool,
                    entriesOpened:
                        _parseTs(
                          _showsById[showId]?['entry_open_at'],
                        )?.isAfter(DateTime.now()) !=
                        true,
                    onScratch: _scratchEntry,
                    onRestore: _restoreEntry,
                    initiallyExpanded: _expandedShowIds.contains(showId),
                    onExpandedChanged: (expanded) {
                      setState(() {
                        if (expanded) {
                          _expandedShowIds.add(showId);
                        } else {
                          _expandedShowIds.remove(showId);
                        }
                      });
                    },
                  )
                else if (!cartsByShow.containsKey(showId))
                  RMCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        RMSectionHeader(title: addOnShows[showId]!),
                        const SizedBox(height: AppSpacing.sm),
                        _contestsAndAddOnsButton(
                          () => _openAddOns(
                            showId: showId,
                            showName: addOnShows[showId],
                          ),
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: AppSpacing.md),
              ],
            ],
          );
  }

  Widget _buildDraftCard(_DraftEntryCart cart, {required bool showAddOns}) =>
      RMCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              cart.showName,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            if (cart.showDate != null)
              Text(
                MaterialLocalizations.of(
                  context,
                ).formatMediumDate(cart.showDate!),
              ),
            const Text('Draft cart · Awaiting submission'),
            const SizedBox(height: AppSpacing.sm),
            FilledButton.icon(
              onPressed: AppSession.supportReadOnly
                  ? null
                  : () => _resumeCheckout(cart),
              icon: const Icon(Icons.shopping_cart_checkout),
              label: const Text('Resume checkout'),
            ),
            if (showAddOns) ...[
              const SizedBox(height: AppSpacing.sm),
              _contestsAndAddOnsButton(
                () => _openAddOns(showId: cart.showId, showName: cart.showName),
              ),
            ],
          ],
        ),
      );
}

Widget _contestsAndAddOnsButton(VoidCallback onPressed) => OutlinedButton.icon(
  onPressed: onPressed,
  icon: const Icon(Icons.confirmation_number_outlined),
  label: const Text('Contests & Add-Ons'),
);

String _entryAnimalLabel(Map<String, dynamic> entry) {
  final name = (entry['animal_name'] as String?)?.trim() ?? '';
  final tattoo = (entry['tattoo'] as String?)?.trim() ?? '';
  if (name.isEmpty) return tattoo.isEmpty ? '(No tattoo)' : tattoo;
  if (tattoo.isEmpty || name.toLowerCase() == tattoo.toLowerCase()) return name;
  return '$name • $tattoo';
}

class _DraftEntryCart {
  const _DraftEntryCart({
    required this.id,
    required this.showId,
    required this.showName,
    required this.showDate,
  });

  final String id;
  final String showId;
  final String showName;
  final DateTime? showDate;
}

class _ShowExpansionCard extends StatelessWidget {
  final String title;
  final String showId;
  final Map<String, Map<String, dynamic>> sectionsById;
  final bool deadlinePassed;
  final Map<String, dynamic>? show;
  final DateTime? closeAt;
  final bool readOnly;
  final Map<String, List<Map<String, dynamic>>> exhibitorBuckets;
  final String Function(String? exhibitorId) exhibitorLabel;
  final String Function(String? sectionId) sectionLabel;
  final Future<void> Function(Map<String, dynamic> entry) onEdit;
  final Future<void> Function(Map<String, dynamic> entry) onAddFurWool;
  final bool entriesOpened;
  final Future<void> Function(Map<String, dynamic> entry) onScratch;
  final Future<void> Function(Map<String, dynamic> entry) onRestore;
  final bool initiallyExpanded;
  final ValueChanged<bool> onExpandedChanged;
  final void Function(BuildContext context, String showId, String showName)
  onBreedCounts;
  final void Function(String showId, String showName) onDownloadEntries;
  final void Function(BuildContext context, String showId, String showName)
  onJudgeOrder;
  final bool judgeOrderPublished;
  final bool updated;
  final VoidCallback? onOpenAddOns;

  const _ShowExpansionCard({
    super.key,
    required this.title,
    required this.showId,
    required this.onBreedCounts,
    required this.onDownloadEntries,
    required this.onJudgeOrder,
    required this.judgeOrderPublished,
    required this.deadlinePassed,
    required this.show,
    required this.sectionsById,
    required this.closeAt,
    required this.readOnly,
    required this.exhibitorBuckets,
    required this.exhibitorLabel,
    required this.sectionLabel,
    required this.onEdit,
    required this.onAddFurWool,
    required this.entriesOpened,
    required this.onScratch,
    required this.onRestore,
    required this.initiallyExpanded,
    required this.onExpandedChanged,
    required this.updated,
    this.onOpenAddOns,
  });

  @override
  Widget build(BuildContext context) {
    final exhibitorIds = exhibitorBuckets.keys.toList()
      ..sort(
        (a, b) => exhibitorLabel(
          a,
        ).toLowerCase().compareTo(exhibitorLabel(b).toLowerCase()),
      );

    final deadlineText = closeAt == null
        ? '(deadline not set)'
        : formatLocalDateTime(closeAt!.toIso8601String());

    final totalEntries = exhibitorBuckets.values.fold<int>(
      0,
      (sum, list) => sum + list.length,
    );

    return RMCard(
      child: Theme(
        data: AppTheme.surfaceTheme(Theme.of(context)).copyWith(
          dividerColor: Colors.transparent,
          expansionTileTheme: const ExpansionTileThemeData(
            textColor: AppColors.text,
            collapsedTextColor: AppColors.text,
            iconColor: AppColors.muted,
            collapsedIconColor: AppColors.muted,
          ),
        ),
        child: ExpansionTile(
          initiallyExpanded: initiallyExpanded,
          onExpansionChanged: onExpandedChanged,
          tilePadding: EdgeInsets.zero,
          childrenPadding: const EdgeInsets.only(bottom: AppSpacing.sm),
          title: Text(
            title,
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
              color: AppColors.text,
              fontWeight: FontWeight.w700,
            ),
          ),
          subtitle: Padding(
            padding: const EdgeInsets.only(top: AppSpacing.xs),
            child: Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              children: [
                RMBadge(
                  text: updated
                      ? '$totalEntries submitted'
                      : '$totalEntries entr${totalEntries == 1 ? 'y' : 'ies'}',
                  icon: Icons.receipt_long,
                ),
                RMBadge(
                  text: deadlinePassed
                      ? 'Deadline Passed'
                      : 'Deadline: $deadlineText',
                  icon: Icons.event_available,
                  danger: deadlinePassed,
                  success: !deadlinePassed,
                ),
              ],
            ),
          ),
          children: [
            const SizedBox(height: AppSpacing.md),
            SubmittedBalancePayment(
              key: ValueKey(
                '$showId-${AppSession.impersonatedUserId}-${exhibitorBuckets.values.expand((entries) => entries).map((e) => '${e['id']}:${e['status']}').join(',')}',
              ),
              showId: showId,
              supportUserId: readOnly ? AppSession.impersonatedUserId : null,
              showPaymentStatus: updated,
            ),
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              children: [
                if (onOpenAddOns case final open?)
                  _contestsAndAddOnsButton(open),
                OutlinedButton.icon(
                  onPressed: () => onBreedCounts(context, showId, title),
                  icon: const Icon(Icons.bar_chart),
                  label: const Text('Breed Counts'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.secondaryButton,
                    side: const BorderSide(
                      color: AppColors.secondaryButton,
                      width: 1.4,
                    ),
                  ),
                ),
                if (judgeOrderPublished)
                  OutlinedButton.icon(
                    onPressed: () => onJudgeOrder(context, showId, title),
                    icon: const Icon(Icons.assignment_ind_outlined),
                    label: const Text('Judge Order'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.secondaryButton,
                      side: const BorderSide(
                        color: AppColors.secondaryButton,
                        width: 1.4,
                      ),
                    ),
                  ),
                OutlinedButton.icon(
                  onPressed: () => onDownloadEntries(showId, title),
                  icon: const Icon(Icons.download),
                  label: const Text('Download Entries'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.secondaryButton,
                    side: const BorderSide(
                      color: AppColors.secondaryButton,
                      width: 1.4,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            for (final exId in exhibitorIds) ...[
              Builder(
                builder: (context) {
                  final groupedEntries = groupExhibitorEntries(
                    exhibitorBuckets[exId]!,
                    sectionsById,
                  );

                  return Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(AppSpacing.md),
                    decoration: BoxDecoration(
                      color: AppColors.bg,
                      borderRadius: BorderRadius.circular(AppRadius.sm),
                    ),
                    child: AppTheme.gradientTextScope(
                      context,
                      child: Builder(
                        builder: (context) => Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              exhibitorLabel(exId),
                              style: Theme.of(context).textTheme.titleSmall,
                            ),
                            const SizedBox(height: AppSpacing.sm),
                            for (final entries in groupedEntries)
                              if (updated)
                                _animalCard(context, entries)
                              else
                                _classicAnimalGroup(context, entries),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
              const SizedBox(height: AppSpacing.md),
            ],
          ],
        ),
      ),
    );
  }

  Widget _classicAnimalGroup(
    BuildContext context,
    List<Map<String, dynamic>> entries,
  ) {
    final animal = entries.first;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${animal['tattoo'] ?? 'Animal'} • ${animal['breed'] ?? ''}',
            key: ValueKey('animal-group-${entryAnimalKey(animal)}'),
            style: Theme.of(context).textTheme.titleSmall,
          ),
          const SizedBox(height: AppSpacing.sm),
          for (final entry in entries) _entryDetails(context, entry),
        ],
      ),
    );
  }

  Widget _animalCard(BuildContext context, List<Map<String, dynamic>> entries) {
    final first = entries.first;
    final animalLabel = _entryAnimalLabel(first);
    final heading = hasMeatPenId(first)
        ? 'Pen ID: ${first['meat_pen_id']}'
        : animalLabel;
    final breed = (first['breed'] ?? '').toString().trim();

    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: RMCard(
        padding: EdgeInsets.zero,
        child: ExpansionTile(
          key: PageStorageKey(entryAnimalKey(first)),
          tilePadding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
            vertical: AppSpacing.xs,
          ),
          expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
          title: Text(
            heading,
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
              color: AppColors.text,
              fontWeight: FontWeight.w700,
            ),
          ),
          subtitle: Padding(
            padding: const EdgeInsets.only(top: AppSpacing.xs),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (breed.isNotEmpty)
                  Text(breed, style: const TextStyle(color: AppColors.muted)),
                Text(
                  _sectionSummary(entries),
                  style: const TextStyle(color: AppColors.muted),
                ),
              ],
            ),
          ),
          children: [
            for (final entry in entries)
              _entryDetails(context, entry, animalLabel: animalLabel),
          ],
        ),
      ),
    );
  }

  String _sectionSummary(List<Map<String, dynamic>> entries) {
    final sections = <String>{
      for (final entry in entries)
        if (!const {
          'scratched',
          'removed',
          'cancelled',
          'canceled',
          'withdrawn',
        }.contains(entry['status']?.toString().trim().toLowerCase()))
          _sectionName(entry),
    };
    return sections.isEmpty
        ? 'No active sections'
        : 'Section: ${sections.join(', ')}';
  }

  String _sectionName(Map<String, dynamic> entry) {
    final id = entry['section_id'] as String?;
    return sectionsById.containsKey(id) ? sectionLabel(id) : 'Unknown section';
  }

  Widget _entryDetails(
    BuildContext context,
    Map<String, dynamic> entry, {
    String? animalLabel,
  }) {
    final rawStatus = (entry['status'] ?? '').toString().trim();
    final status = rawStatus.isEmpty ? 'entered' : rawStatus;
    final scratched = status.toLowerCase() == 'scratched';
    final meatPen = hasMeatPenId(entry);
    final canEdit =
        !readOnly &&
        !scratched &&
        ((!deadlinePassed && !meatPen) ||
            openEntryChangeFields(show, entry, DateTime.now()).isNotEmpty);
    final canScratch = !readOnly && !scratched;
    final canRestore = !readOnly && scratched && !deadlinePassed;
    final animal = _entryAnimalLabel(entry);
    final fur = entry['is_fur'] == true;
    final species = entry['species'];
    final className = entry['class_name'];

    final tattoo = (entry['tattoo'] ?? '').toString().trim();
    final heading = updated
        ? _sectionName(entry)
        : meatPen
        ? 'Pen ID: ${entry['meat_pen_id']}\n${meatPenTattooSummary(entry)}'
        : tattoo.isEmpty
        ? '(No tattoo)'
        : tattoo;
    final details = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Text(
                heading,
                style: TextStyle(
                  color: AppColors.text,
                  fontWeight: updated ? FontWeight.w700 : FontWeight.w600,
                  decoration: scratched ? TextDecoration.lineThrough : null,
                ),
              ),
            ),
            if (!updated && readOnly)
              const Tooltip(
                message: 'Actions are disabled while viewing in support mode',
                child: Padding(
                  padding: EdgeInsets.only(left: 8),
                  child: Icon(Icons.lock_outline, color: Colors.grey),
                ),
              ),
          ],
        ),
        SizedBox(height: updated ? AppSpacing.xs : 6),
        Text(
          [
            if (updated && meatPen)
              meatPenTattooSummary(entry)
            else if (updated && animal != animalLabel)
              animal,
            '${fur ? 'Fur/Wool' : 'Class entry'} • ${entry['variety'] ?? ''} • '
                '${displayClassNameForSpecies(species: species, className: className)} • '
                '${displaySexForSpecies(species: species, sex: entry['sex'], className: className)}',
            'Status: $status',
            if (!updated) 'Section: ${sectionLabel(entry['section_id'])}',
          ].join('\n'),
          style: const TextStyle(color: AppColors.muted),
        ),
        if (canEdit || canScratch || canRestore) ...[
          const SizedBox(height: AppSpacing.sm),
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            children: [
              if (canEdit)
                FilledButton.icon(
                  onPressed: () => onEdit(entry),
                  icon: const Icon(Icons.edit, size: 18),
                  label: Text(
                    meatPen ? meatPenTattooAction(entry) : 'Edit Entry',
                  ),
                ),
              if (canEdit &&
                  !deadlinePassed &&
                  entriesOpened &&
                  !fur &&
                  (species ?? '').toString().toLowerCase() == 'rabbit' &&
                  !meatPen)
                OutlinedButton.icon(
                  onPressed: () => onAddFurWool(entry),
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('Add Fur/Wool'),
                ),
              if (canScratch)
                OutlinedButton.icon(
                  onPressed: () => onScratch(entry),
                  icon: const Icon(Icons.remove_circle_outline, size: 18),
                  label: const Text('Scratch'),
                ),
              if (canRestore)
                OutlinedButton.icon(
                  onPressed: () => onRestore(entry),
                  icon: const Icon(Icons.undo, size: 18),
                  label: const Text('Restore'),
                ),
            ],
          ),
        ],
        if (readOnly || (!canEdit && !scratched)) ...[
          const SizedBox(height: AppSpacing.sm),
          Text(
            readOnly
                ? 'Editing is disabled while viewing in support mode.'
                : show?['entry_change_cutoffs'] == null
                ? 'Editing is locked because the entry deadline has passed.'
                : 'The change deadlines for this entry have passed.',
            style: const TextStyle(
              color: AppColors.muted,
              fontStyle: FontStyle.italic,
            ),
          ),
        ],
      ],
    );
    final onTap = canEdit ? () => onEdit(entry) : null;
    if (updated) {
      return InkWell(
        onTap: onTap,
        child: Container(
          decoration: BoxDecoration(
            border: Border(
              top: BorderSide(color: AppColors.muted.withValues(alpha: .22)),
            ),
          ),
          padding: const EdgeInsets.all(AppSpacing.md),
          child: details,
        ),
      );
    }

    final radius = BorderRadius.circular(AppRadius.sm);
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: AppTheme.surfaceTextScope(
        context,
        child: Material(
          color: AppColors.surface,
          borderRadius: radius,
          child: InkWell(
            borderRadius: radius,
            onTap: onTap,
            child: Container(
              decoration: BoxDecoration(
                borderRadius: radius,
                border: Border.all(
                  color: canEdit
                      ? AppColors.secondaryButton.withValues(alpha: .35)
                      : Colors.grey.shade300,
                ),
              ),
              padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
              child: details,
            ),
          ),
        ),
      ),
    );
  }
}

// --- Judge Order Dialog and supporting classes ---

class _JudgeOrderDialog extends StatefulWidget {
  final String showId;
  final String showName;
  final String publishedAt;
  final String Function(String? sectionId) sectionLabel;

  const _JudgeOrderDialog({
    required this.showId,
    required this.showName,
    required this.publishedAt,
    required this.sectionLabel,
  });

  @override
  State<_JudgeOrderDialog> createState() => _JudgeOrderDialogState();
}

class _JudgeOrderDialogState extends State<_JudgeOrderDialog> {
  late Future<List<_JudgeOrderRow>> _future;

  @override
  void initState() {
    super.initState();
    _future = _loadJudgeOrder();
  }

  Future<List<_JudgeOrderRow>> _loadJudgeOrder() async {
    final assignmentRows = await supabase
        .from('show_judging_assignments')
        .select(
          'id,section_id,table_number,sort_order,breed_id,variety_key,judge_id,is_judge_change,notes',
        )
        .eq('show_id', widget.showId)
        .order('table_number', ascending: true)
        .order('sort_order', ascending: true);

    final assignments = (assignmentRows as List)
        .map((raw) => Map<String, dynamic>.from(raw as Map))
        .toList();

    final sectionRows = await supabase
        .from('show_sections')
        .select('id,display_name,kind,letter,sort_order')
        .eq('show_id', widget.showId)
        .order('sort_order', ascending: true);

    final sectionsById = <String, Map<String, dynamic>>{};
    for (final raw in sectionRows as List) {
      final row = Map<String, dynamic>.from(raw as Map);
      final id = (row['id'] ?? '').toString().trim();
      if (id.isNotEmpty) sectionsById[id] = row;
    }

    String formatSectionLabel(Map<String, dynamic> section) {
      final displayName = (section['display_name'] ?? '').toString().trim();
      if (displayName.isNotEmpty) return displayName;

      final kind = (section['kind'] ?? '').toString().trim();
      final letter = (section['letter'] ?? '').toString().trim();

      if (kind.isNotEmpty && letter.isNotEmpty) {
        return '${kind[0].toUpperCase()}${kind.substring(1)} $letter';
      }

      if (letter.isNotEmpty) return 'Show $letter';
      return 'Section';
    }

    String? inferredLetterFromAssignment(Map<String, dynamic> assignment) {
      final valuesToCheck = <String>[
        (assignment['breed_id'] ?? '').toString().trim(),
        (assignment['variety_key'] ?? '').toString().trim(),
        (assignment['notes'] ?? '').toString().trim(),
      ];

      for (final value in valuesToCheck) {
        if (value.isEmpty) continue;

        final pipeParts = value.split('|');
        if (pipeParts.length > 1) {
          final possibleLetter = pipeParts.first.trim();
          if (possibleLetter.length <= 3 &&
              RegExp(r'^[A-Za-z]+$').hasMatch(possibleLetter)) {
            return possibleLetter.toUpperCase();
          }
        }

        final match = RegExp(
          r'\b(?:show\s*)?([A-Za-z])\b',
          caseSensitive: false,
        ).firstMatch(value);
        if (match != null) return match.group(1)!.toUpperCase();
      }

      return null;
    }

    String? inferredKindFromAssignment(Map<String, dynamic> assignment) {
      final haystack = [
        assignment['breed_id'],
        assignment['variety_key'],
        assignment['notes'],
      ].map((value) => (value ?? '').toString().toLowerCase()).join(' ');

      if (haystack.contains('youth')) return 'youth';
      if (haystack.contains('open')) return 'open';
      return null;
    }

    String showLabelForAssignment(Map<String, dynamic> assignment) {
      final sectionId = (assignment['section_id'] ?? '').toString().trim();

      if (sectionId.isNotEmpty) {
        final section = sectionsById[sectionId];
        if (section != null) {
          return formatSectionLabel(section);
        }

        final parentLabel = widget.sectionLabel(sectionId);
        if (parentLabel.trim().isNotEmpty && parentLabel != 'Section') {
          return parentLabel;
        }
      }

      final inferredLetter = inferredLetterFromAssignment(assignment);
      final inferredKind = inferredKindFromAssignment(assignment);

      if (inferredLetter != null) {
        final matchingSections = sectionsById.values.where((section) {
          final sectionLetter = (section['letter'] ?? '')
              .toString()
              .trim()
              .toUpperCase();
          final sectionKind = (section['kind'] ?? '')
              .toString()
              .trim()
              .toLowerCase();

          if (sectionLetter != inferredLetter) return false;
          if (inferredKind != null && sectionKind != inferredKind) return false;
          return true;
        }).toList();

        if (matchingSections.length == 1) {
          return formatSectionLabel(matchingSections.first);
        }

        if (matchingSections.isNotEmpty) {
          matchingSections.sort((a, b) {
            int kindRank(Map<String, dynamic> section) {
              final kind = (section['kind'] ?? '')
                  .toString()
                  .trim()
                  .toLowerCase();
              if (kind == 'open') return 0;
              if (kind == 'youth') return 1;
              return 99;
            }

            final kindCmp = kindRank(a).compareTo(kindRank(b));
            if (kindCmp != 0) return kindCmp;

            final aSort =
                int.tryParse((a['sort_order'] ?? '').toString()) ?? 9999;
            final bSort =
                int.tryParse((b['sort_order'] ?? '').toString()) ?? 9999;
            return aSort.compareTo(bSort);
          });

          return formatSectionLabel(matchingSections.first);
        }
      }

      if (sectionsById.length == 1) {
        return formatSectionLabel(sectionsById.values.first);
      }

      return inferredLetter == null ? 'Show not set' : 'Show $inferredLetter';
    }

    final judgeIds = assignments
        .map((row) => (row['judge_id'] ?? '').toString().trim())
        .where((id) => id.isNotEmpty)
        .toSet()
        .toList();

    final judgesById = <String, Map<String, dynamic>>{};
    if (judgeIds.isNotEmpty) {
      final judgeRows = await supabase
          .from('judges')
          .select('id,display_name,name,first_name,last_name,arba_judge_number')
          .inFilter('id', judgeIds);

      for (final raw in judgeRows as List) {
        final row = Map<String, dynamic>.from(raw as Map);
        final id = (row['id'] ?? '').toString();
        if (id.isNotEmpty) judgesById[id] = row;
      }
    }

    String judgeLabel(String? judgeId) {
      final id = (judgeId ?? '').trim();
      if (id.isEmpty) return 'Judge not set';

      final judge = judgesById[id];
      if (judge == null) return 'Judge not set';

      final displayName = (judge['display_name'] ?? '').toString().trim();
      final name = (judge['name'] ?? '').toString().trim();
      final first = (judge['first_name'] ?? '').toString().trim();
      final last = (judge['last_name'] ?? '').toString().trim();
      final number = (judge['arba_judge_number'] ?? '').toString().trim();

      final baseName = displayName.isNotEmpty
          ? displayName
          : name.isNotEmpty
          ? name
          : [first, last].where((part) => part.isNotEmpty).join(' ');

      if (baseName.trim().isEmpty) return 'Judge not set';
      if (number.isNotEmpty && !baseName.contains('#$number')) {
        return '$baseName (#$number)';
      }

      return baseName;
    }

    final rows = <_JudgeOrderRow>[];
    String? activeJudgeId;

    for (final assignment in assignments) {
      final isJudgeChange =
          assignment['is_judge_change'] == true ||
          (assignment['breed_id'] ?? '').toString() == '__judge_change__';

      if (isJudgeChange) {
        final judgeId = (assignment['judge_id'] ?? '').toString().trim();
        if (judgeId.isNotEmpty) activeJudgeId = judgeId;
        continue;
      }

      final breed = (assignment['breed_id'] ?? '').toString().trim();
      final cleanBreed = breed.contains('|')
          ? breed.split('|').last.trim()
          : breed;
      if (cleanBreed.isEmpty || cleanBreed == '__judge_change__') continue;

      final variety = (assignment['variety_key'] ?? '').toString().trim();

      int parseIntValue(dynamic value, int fallback) {
        if (value is int) return value;
        if (value is num) return value.toInt();
        return int.tryParse((value ?? '').toString().trim()) ?? fallback;
      }

      final tableNumber = parseIntValue(assignment['table_number'], 0);
      final sortOrder = parseIntValue(assignment['sort_order'], 9999);

      rows.add(
        _JudgeOrderRow(
          tableNumber: tableNumber,
          showLabel: showLabelForAssignment(assignment),
          judgeLabel: judgeLabel(activeJudgeId),
          breed: cleanBreed,
          variety: variety,
          sortOrder: sortOrder,
        ),
      );
    }

    return rows;
  }

  @override
  Widget build(BuildContext context) {
    final screenSize = MediaQuery.of(context).size;
    final dialogWidth = screenSize.width < 760 ? screenSize.width - 24 : 720.0;
    final dialogHeight = screenSize.height < 720
        ? screenSize.height * 0.86
        : 640.0;

    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
      titlePadding: const EdgeInsets.fromLTRB(18, 16, 18, 4),
      contentPadding: const EdgeInsets.fromLTRB(18, 8, 18, 8),
      actionsPadding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
      title: Text(
        '${widget.showName} Judge Order',
        style: Theme.of(context).textTheme.titleLarge?.copyWith(
          fontWeight: FontWeight.w800,
          fontSize: screenSize.width < 520 ? 20 : null,
        ),
      ),
      content: SizedBox(
        width: dialogWidth,
        height: dialogHeight,
        child: FutureBuilder<List<_JudgeOrderRow>>(
          future: _future,
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting) {
              return const Center(child: CircularProgressIndicator());
            }

            if (snapshot.hasError) {
              return Center(
                child: Text(
                  'Judge order failed to load: ${snapshot.error}',
                  textAlign: TextAlign.center,
                ),
              );
            }

            final rows = snapshot.data ?? const <_JudgeOrderRow>[];
            if (rows.isEmpty) {
              return const Center(
                child: Text('No judge order has been added yet.'),
              );
            }

            final groupedByTable = <int, List<_JudgeOrderRow>>{};
            for (final row in rows) {
              groupedByTable.putIfAbsent(
                row.tableNumber,
                () => <_JudgeOrderRow>[],
              );
              groupedByTable[row.tableNumber]!.add(row);
            }

            final tableNumbers = groupedByTable.keys.toList()..sort();

            return CustomScrollView(
              slivers: [
                SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (widget.publishedAt.trim().isNotEmpty) ...[
                        Text(
                          'Published ${widget.publishedAt}',
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(
                                color: Theme.of(
                                  context,
                                ).colorScheme.onSurfaceVariant,
                                fontWeight: FontWeight.w700,
                              ),
                        ),
                        const SizedBox(height: 6),
                      ],
                      Text(
                        'Assignments may change at the show table.',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 10),
                    ],
                  ),
                ),
                for (final tableNumber in tableNumbers) ...[
                  SliverToBoxAdapter(
                    child: _JudgeOrderTableBlock(
                      tableNumber: tableNumber,
                      rows: List<_JudgeOrderRow>.from(
                        groupedByTable[tableNumber] ?? const <_JudgeOrderRow>[],
                      )..sort((a, b) => a.sortOrder.compareTo(b.sortOrder)),
                    ),
                  ),
                  const SliverToBoxAdapter(child: SizedBox(height: 10)),
                ],
              ],
            );
          },
        ),
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    );
  }
}

class _JudgeOrderTableBlock extends StatelessWidget {
  final int tableNumber;
  final List<_JudgeOrderRow> rows;

  const _JudgeOrderTableBlock({required this.tableNumber, required this.rows});

  @override
  Widget build(BuildContext context) {
    final label = tableNumber <= 0 ? 'Table' : 'Table $tableNumber';
    final sortedRows = List<_JudgeOrderRow>.from(rows)
      ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppColors.bg,
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
      child: AppTheme.gradientTextScope(
        context,
        child: Builder(
          builder: (context) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: Theme.of(
                  context,
                ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w900),
              ),
              const SizedBox(height: 8),
              ...sortedRows.map((row) {
                final breedLabel = row.variety.isEmpty
                    ? row.breed
                    : '${row.breed} • ${row.variety}';

                return AppTheme.surfaceTextScope(
                  context,
                  child: Container(
                    width: double.infinity,
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(AppRadius.sm),
                      border: Border.all(color: Colors.grey.shade300),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          breedLabel,
                          style: Theme.of(context).textTheme.bodyLarge
                              ?.copyWith(
                                color: AppColors.text,
                                fontWeight: FontWeight.w900,
                              ),
                        ),
                        const SizedBox(height: 4),
                        Wrap(
                          spacing: 10,
                          runSpacing: 2,
                          children: [
                            Text(
                              'Show: ${row.showLabel}',
                              style: const TextStyle(color: AppColors.muted),
                            ),
                            Text(
                              'Judge: ${row.judgeLabel}',
                              style: const TextStyle(color: AppColors.muted),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                );
              }),
            ],
          ),
        ),
      ),
    );
  }
}

class _JudgeOrderRow {
  final int tableNumber;
  final String showLabel;
  final String judgeLabel;
  final String breed;
  final String variety;
  final int sortOrder;

  const _JudgeOrderRow({
    required this.tableNumber,
    required this.showLabel,
    required this.judgeLabel,
    required this.breed,
    required this.variety,
    required this.sortOrder,
  });
}
