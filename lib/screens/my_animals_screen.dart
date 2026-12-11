import 'package:ringmaster_show/services/page_refresh_navigation.dart';
import '../widgets/animal_sync_panel.dart';
// lib/screens/my_animals_screen.dart

import 'package:flutter/material.dart';
import '../widgets/exhibitor_navigation.dart';
import '../widgets/show_layout_scope.dart';
import 'package:ringmaster_show/services/ringmaster_backend.dart';

import 'package:ringmaster_show/widgets/ringmaster_page_shell.dart';

import 'my_entries_screen.dart';
import 'account_settings_screen.dart';

import '../theme/app_theme.dart';
import '../services/app_session.dart';
import '../utils/entry_class_options.dart';
import '../utils/species_sex.dart';

import '../widgets/rm_widgets.dart';

import '../widgets/animal_editor/open_animal_editor_dialog.dart';

SupabaseClient get supabase => ringMasterClient;

enum _AnimalSort {
  recent('Recently added'),
  species('Species'),
  breed('Breed'),
  variety('Variety'),
  ageClass('Class'),
  sex('Sex'),
  earNumber('Ear Number');

  const _AnimalSort(this.label);

  final String label;
}

typedef _AnimalList = ({
  List<Map<String, dynamic>> animals,
  Map<String, Map<String, dynamic>> rabbitBreeds,
});

class MyAnimalsScreen extends StatefulWidget {
  const MyAnimalsScreen({super.key});

  @override
  State<MyAnimalsScreen> createState() => _MyAnimalsScreenState();
}

class _MyAnimalsScreenState extends State<MyAnimalsScreen> {
  late Future<_AnimalList> _animalsFuture;
  final _search = TextEditingController();
  _AnimalSort _sort = _AnimalSort.recent;
  String? _animalsOwnerId;
  bool? _animalsUpdated;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _reloadAnimals() async {
    final next = _loadAnimals(updated: _animalsUpdated == true);
    setState(() {
      _animalsFuture = next;
    });
    await next;
  }

  Future<_AnimalList> _loadAnimals({required bool updated}) async {
    final userId = AppSession.householdOwnerUserId;
    if (userId == null) {
      return (
        animals: const <Map<String, dynamic>>[],
        rabbitBreeds: const <String, Map<String, dynamic>>{},
      );
    }
    final res = await supabase
        .from('animals')
        .select(
          'id,species,name,tattoo,breed,variety,sex,birth_date,is_dob_unknown,created_at',
        )
        .eq('owner_user_id', userId)
        .isFilter('deleted_at', null)
        .order('created_at', ascending: false);

    final animals = (res as List).cast<Map<String, dynamic>>();
    final rabbitBreeds = <String, Map<String, dynamic>>{};
    if (updated &&
        animals.any(
          (animal) => _animalText(animal, 'species').toLowerCase() == 'rabbit',
        )) {
      try {
        final catalog = await supabase
            .from('breeds')
            .select(
              'name,class_system,has_prejunior,prejunior_age_max_months,'
              'prejunior_buck_age_max_months,prejunior_doe_age_max_months',
            )
            .eq('species', 'rabbit')
            .isFilter('local_show_id', null);
        for (final breed in catalog) {
          rabbitBreeds[_animalText(breed, 'name').toLowerCase()] = breed;
        }
      } on PostgrestException {
        // Saved animals are still usable when breed metadata is unavailable.
      }
    }
    return (animals: animals, rabbitBreeds: rabbitBreeds);
  }

  Future<void> _deleteAnimal(String id) async {
    try {
      final rows = await supabase
          .from('animals')
          .update({'deleted_at': DateTime.now().toUtc().toIso8601String()})
          .eq('id', id)
          .isFilter('deleted_at', null)
          .select('id');

      if ((rows as List).isEmpty) {
        throw Exception('The animal was not found or was already deleted.');
      }

      if (!mounted) return;
      await _reloadAnimals();
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Animal deleted.')));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Delete failed: $e')));
    }
  }

  Future<void> _confirmDeleteAnimal(Map<String, dynamic> animal) async {
    final name = (animal['name'] ?? '').toString().trim();
    final tattoo = (animal['tattoo'] ?? '').toString().trim().toUpperCase();
    final breed = (animal['breed'] ?? '').toString().trim();

    final label = name.isNotEmpty
        ? '$name${tattoo.isNotEmpty ? ' ($tattoo)' : ''}'
        : '$breed${tattoo.isNotEmpty ? ' ($tattoo)' : ''}';

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Delete Animal'),
        content: Text('Are you sure you want to delete $label?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      await _deleteAnimal(animal['id'] as String);
    }
  }

  Future<void> _openAnimalEditor({Map<String, dynamic>? existing}) async {
    final saved = await openAnimalEditorDialog(context, existing: existing);

    if (saved == true && mounted) {
      await _reloadAnimals();
    }
  }

  void _openEntries(BuildContext context) {
    Navigator.push(
      context,
      MaterialPageRoute(
        settings: const RefreshLocation(RefreshPage.entries).settings(),
        builder: (_) => const MyEntriesScreen(),
      ),
    );
  }

  void _openAccount(BuildContext context) {
    if (AppSession.supportReadOnly) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Account settings are disabled while viewing in support mode.',
          ),
        ),
      );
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

  String _speciesLabel(String value) {
    final s = value.trim().toLowerCase();
    if (s == 'rabbit') return 'Rabbit';
    if (s == 'cavy') return 'Cavy';
    return value;
  }

  String _dobBadgeText(Map<String, dynamic> animal) {
    final isUnknown = animal['is_dob_unknown'] == true;
    final dob = (animal['birth_date'] ?? '').toString().trim();

    if (isUnknown) return 'DOB Unknown';
    if (dob.isNotEmpty) return 'DOB: $dob';
    return 'DOB Unknown';
  }

  Widget _buildAnimalControls() => RMCard(
    padding: const EdgeInsets.all(AppSpacing.md),
    child: LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 520;
        final sortWidth = wide ? 190.0 : constraints.maxWidth;
        return Wrap(
          spacing: AppSpacing.md,
          runSpacing: AppSpacing.sm,
          children: [
            SizedBox(
              width: wide
                  ? constraints.maxWidth - sortWidth - AppSpacing.md
                  : constraints.maxWidth,
              child: TextField(
                controller: _search,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  labelText: 'Search animals',
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: _search.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'Clear search',
                          onPressed: () => setState(_search.clear),
                          icon: const Icon(Icons.close),
                        ),
                ),
              ),
            ),
            SizedBox(
              width: sortWidth,
              child: DropdownButtonFormField<_AnimalSort>(
                initialValue: _sort,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Sort by'),
                items: [
                  for (final sort in _AnimalSort.values)
                    DropdownMenuItem(value: sort, child: Text(sort.label)),
                ],
                onChanged: (sort) {
                  if (sort != null) setState(() => _sort = sort);
                },
              ),
            ),
          ],
        );
      },
    ),
  );

  @override
  Widget build(BuildContext context) {
    final updated = ShowLayoutScope.isUpdated(context);
    final ownerId = AppSession.householdOwnerUserId;
    if (_animalsUpdated != updated || _animalsOwnerId != ownerId) {
      _animalsUpdated = updated;
      _animalsOwnerId = ownerId;
      _animalsFuture = _loadAnimals(updated: updated);
    }
    return RingMasterPageShell(
      title: 'RingMaster Show',
      subtitle: 'My Animals',
      showBackButton: true,
      headerNavigation: updated
          ? const ExhibitorNavigation(current: ExhibitorDestination.animals)
          : null,
      useScrollView: false,
      actions: [
        if (!updated)
          IconButton(
            tooltip: 'Entries',
            icon: const Icon(Icons.receipt_long),
            onPressed: () => _openEntries(context),
          ),
        IconButton(
          tooltip: AppSession.supportReadOnly
              ? 'Account disabled in support mode'
              : 'Account',
          icon: const Icon(Icons.manage_accounts),
          onPressed: AppSession.supportReadOnly
              ? null
              : () => _openAccount(context),
        ),
        IconButton(
          tooltip: AppSession.supportReadOnly
              ? 'Add animal while viewing as this user'
              : 'Add Animal',
          icon: const Icon(Icons.add),
          onPressed: () => _openAnimalEditor(),
        ),
      ],
      body: FutureBuilder<_AnimalList>(
        future: _animalsFuture,
        builder: (context, snap) {
          final data = snap.data;
          final animals = data == null
              ? const <(Map<String, dynamic>, String?)>[]
              : _visibleAnimals(data, updated: updated);
          final Widget? status;
          if (snap.connectionState != ConnectionState.done) {
            status = const Center(child: CircularProgressIndicator());
          } else if (snap.hasError) {
            status = Center(child: Text('Error: ${snap.error}'));
          } else if (data == null || data.animals.isEmpty) {
            status = const RMEmptyState(
              title: 'No animals yet',
              subtitle:
                  'Add your animals here so they are ready when entering shows.',
              icon: Icons.pets_outlined,
            );
          } else if (animals.isEmpty) {
            status = const RMEmptyState(
              title: 'No matching animals',
              subtitle: 'Try a different name, ear number, or other detail.',
              icon: Icons.search_off_outlined,
            );
          } else {
            status = null;
          }

          return CustomScrollView(
            slivers: [
              if (updated) SliverToBoxAdapter(child: _buildAnimalControls()),
              SliverToBoxAdapter(
                child: AnimalSyncPanel(
                  ownerId: ownerId,
                  onRefreshed: _reloadAnimals,
                ),
              ),
              if (status != null)
                SliverFillRemaining(hasScrollBody: false, child: status)
              else
                SliverPadding(
                  padding: const EdgeInsets.all(AppSpacing.lg),
                  sliver: SliverList.builder(
                    itemCount: animals.length,
                    itemBuilder: (context, i) {
                      final (a, ageClass) = animals[i];
                      final species = (a['species'] ?? '').toString();
                      final breed = (a['breed'] ?? '').toString();
                      final variety = (a['variety'] ?? '').toString();
                      final sex = displaySexForSpecies(
                        species: a['species'],
                        sex: a['sex'],
                      );
                      final tattoo = (a['tattoo'] ?? '')
                          .toString()
                          .trim()
                          .toUpperCase();
                      final name = (a['name'] ?? '').toString().trim();

                      final title = name.isEmpty
                          ? '$breed${tattoo.isNotEmpty ? ' ($tattoo)' : ''}'
                          : '$name${tattoo.isNotEmpty ? ' ($tattoo)' : ''}';

                      return Padding(
                        padding: const EdgeInsets.only(bottom: AppSpacing.md),
                        child: RMCard(
                          onTap: () => _openAnimalEditor(existing: a),
                          child: AppTheme.surfaceTextScope(
                            context,
                            child: Builder(
                              builder: (context) => Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Expanded(
                                        child: Text(
                                          title,
                                          style: Theme.of(context)
                                              .textTheme
                                              .titleMedium
                                              ?.copyWith(
                                                fontWeight: FontWeight.w700,
                                              ),
                                        ),
                                      ),
                                      PopupMenuButton<String>(
                                        tooltip: AppSession.supportReadOnly
                                            ? 'Actions while viewing as this user'
                                            : 'Actions',
                                        color: AppColors.surface,
                                        iconColor: AppColors.text,
                                        onSelected: (value) {
                                          if (value == 'edit') {
                                            _openAnimalEditor(existing: a);
                                          } else if (value == 'delete') {
                                            _confirmDeleteAnimal(a);
                                          }
                                        },
                                        itemBuilder: (_) => const [
                                          PopupMenuItem(
                                            value: 'edit',
                                            child: Text('Edit'),
                                          ),
                                          PopupMenuItem(
                                            value: 'delete',
                                            child: Text('Delete'),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: AppSpacing.sm),
                                  Wrap(
                                    spacing: AppSpacing.sm,
                                    runSpacing: AppSpacing.sm,
                                    children: [
                                      RMBadge(
                                        text: _speciesLabel(species),
                                        icon: Icons.category_outlined,
                                      ),
                                      if (sex.isNotEmpty)
                                        RMBadge(
                                          text: sex,
                                          icon: Icons.info_outline,
                                        ),
                                      if (updated &&
                                          (ageClass != null ||
                                              _sort == _AnimalSort.ageClass))
                                        RMBadge(
                                          text: ageClass ?? 'Class unknown',
                                          icon: Icons.timeline,
                                        ),
                                      RMBadge(
                                        text: _dobBadgeText(a),
                                        icon: Icons.cake_outlined,
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: AppSpacing.md),
                                  Text(
                                    '$breed • $variety',
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodyMedium
                                        ?.copyWith(color: AppColors.muted),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  List<(Map<String, dynamic>, String?)> _visibleAnimals(
    _AnimalList data, {
    required bool updated,
  }) {
    final today = DateTime.now();
    final terms = _search.text.trim().toLowerCase().split(RegExp(r'\s+'));
    final animals = <(Map<String, dynamic>, String?)>[];
    for (final animal in data.animals) {
      final ageClass = updated
          ? suggestEntryClassFromDob(
              animal: animal,
              breed:
                  data.rabbitBreeds[_animalText(
                    animal,
                    'breed',
                  ).toLowerCase()] ??
                  const {},
              showDate: today,
              allowMissingCavyBreed: true,
            )
          : null;
      if (!updated || _matchesAnimal(animal, ageClass, terms)) {
        animals.add((animal, ageClass));
      }
    }
    if (updated && _sort != _AnimalSort.recent) {
      animals.sort(_compareAnimals);
    }
    return animals;
  }

  bool _matchesAnimal(
    Map<String, dynamic> animal,
    String? ageClass,
    List<String> terms,
  ) {
    final searchable = [
      for (final key in ['name', 'tattoo', 'species', 'breed', 'variety'])
        _animalText(animal, key),
      displaySexForSpecies(species: animal['species'], sex: animal['sex']),
      if (ageClass != null) ageClass,
    ].join(' ').toLowerCase();
    return terms.every(searchable.contains);
  }

  int _compareAnimals(
    (Map<String, dynamic>, String?) left,
    (Map<String, dynamic>, String?) right,
  ) {
    String sortValue((Map<String, dynamic>, String?) item) {
      final (animal, ageClass) = item;
      return switch (_sort) {
        _AnimalSort.recent => '',
        _AnimalSort.species => _animalText(animal, 'species'),
        _AnimalSort.breed => _animalText(animal, 'breed'),
        _AnimalSort.variety => _animalText(animal, 'variety'),
        _AnimalSort.ageClass => switch (ageClass) {
          'Pre-Junior' => '1',
          'Junior' => '2',
          'Intermediate' => '3',
          'Senior' => '4',
          _ => '',
        },
        _AnimalSort.sex => displaySexForSpecies(
          species: animal['species'],
          sex: animal['sex'],
        ),
        _AnimalSort.earNumber => _animalText(animal, 'tattoo'),
      }.toLowerCase();
    }

    final leftValue = sortValue(left);
    final rightValue = sortValue(right);
    if (leftValue.isEmpty != rightValue.isEmpty) {
      return leftValue.isEmpty ? 1 : -1;
    }
    final comparison = _sort == _AnimalSort.earNumber
        ? _compareEarNumbers(leftValue, rightValue)
        : leftValue.compareTo(rightValue);
    if (comparison != 0) return comparison;
    return _animalTieBreak(left.$1).compareTo(_animalTieBreak(right.$1));
  }

  String _animalTieBreak(Map<String, dynamic> animal) =>
      '${_animalText(animal, 'name').toLowerCase()}:${_animalText(animal, 'tattoo').toLowerCase()}:${animal['id']}';
}

String _animalText(Map<String, dynamic> animal, String key) =>
    (animal[key] ?? '').toString().trim();

final _earNumberParts = RegExp(r'\d+|\D+');

int _compareEarNumbers(String left, String right) {
  final a = _earNumberParts.allMatches(left).map((m) => m.group(0)!).toList();
  final b = _earNumberParts.allMatches(right).map((m) => m.group(0)!).toList();
  for (var i = 0; i < a.length && i < b.length; i++) {
    final leftNumber = int.tryParse(a[i]);
    final rightNumber = int.tryParse(b[i]);
    final compared = leftNumber != null && rightNumber != null
        ? leftNumber.compareTo(rightNumber)
        : a[i].compareTo(b[i]);
    if (compared != 0) return compared;
  }
  return a.length.compareTo(b.length);
}
