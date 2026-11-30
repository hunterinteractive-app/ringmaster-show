import 'package:flutter/material.dart';
import '../theme/app_theme.dart';
import '../utils/species_sex.dart';
import '../utils/entry_class_name.dart';
import '../utils/entry_class_options.dart';
import '../utils/entry_change_deadlines.dart';

class EditEntryResult {
  final String animalId;
  final String className;
  final String sectionId;
  final String exhibitorId;
  final String tattoo;
  final bool chooseSections;
  final Map<String, dynamic> classificationChanges;

  EditEntryResult({
    required this.animalId,
    required this.className,
    required this.sectionId,
    required this.exhibitorId,
    this.tattoo = '',
    this.chooseSections = false,
    this.classificationChanges = const {},
  });
}

class EditEntryDialog extends StatefulWidget {
  final String initialAnimalId;
  final String? initialTattoo;
  final String initialClassName;
  final String initialSectionId;
  final String initialExhibitorId;
  final List<Map<String, dynamic>> breeds;
  final List<Map<String, dynamic>> animals;
  final List<Map<String, dynamic>> exhibitors;
  final List<Map<String, dynamic>> sections;
  final String Function(String? sectionId) sectionLabel;
  final Future<void> Function() onAddNewAnimal;
  final Future<List<Map<String, dynamic>>> Function() reloadAnimals;
  final Map<String, dynamic>? entrySnapshot;
  final Set<EntryChangeField> openFields;
  final bool canMove;

  const EditEntryDialog({
    required this.initialAnimalId,
    this.initialTattoo,
    required this.initialClassName,
    required this.initialSectionId,
    required this.initialExhibitorId,
    super.key,
    required this.breeds,
    required this.animals,
    required this.exhibitors,
    required this.sections,
    required this.sectionLabel,
    required this.onAddNewAnimal,
    required this.reloadAnimals,
    this.entrySnapshot,
    this.openFields = const {},
    this.canMove = true,
  });

  @override
  State<EditEntryDialog> createState() => EditEntryDialogState();
}

class EditEntryDialogState extends State<EditEntryDialog> {
  late List<Map<String, dynamic>> _animals;
  late String _animalId;
  late String _sectionId;
  late String _exhibitorId;
  String? _className;
  String? _dialogError;
  bool _busy = false;
  bool _chooseSections = false;
  final _tattoo = TextEditingController();
  final _variety = TextEditingController();
  String _breed = '';
  String _sex = '';
  Object? _species;

  bool get _fieldDeadlines => widget.entrySnapshot != null;
  bool _canChange(EntryChangeField field) =>
      !_busy && (!_fieldDeadlines || widget.openFields.contains(field));
  bool get _canSwap =>
      widget.canMove &&
      (!_fieldDeadlines ||
          EntryChangeField.values.every(widget.openFields.contains));

  String _value(Object? value) => (value ?? '').toString().trim();

  void _loadClassification(Map<String, dynamic> row) {
    _breed = _value(row['breed']);
    _variety.text = _value(row['variety']);
    _species = row['species'];
    _sex = displaySexForSpecies(species: _species, sex: row['sex']);
  }

  @override
  void initState() {
    super.initState();
    _animals = widget.animals;
    _tattoo.text =
        widget.initialTattoo ??
        _animals
            .where((a) => a['id'] == widget.initialAnimalId)
            .map((a) => (a['tattoo'] ?? '').toString())
            .firstOrNull ??
        '';
    _animalId = widget.initialAnimalId;
    _sectionId = widget.initialSectionId;
    _exhibitorId = widget.initialExhibitorId;
    _className = canonicalEntryClassName(widget.initialClassName);
    if (widget.entrySnapshot case final entry?) _loadClassification(entry);
    if (_canChange(EntryChangeField.entryClass)) _validateClassSelection();
  }

  @override
  void dispose() {
    _tattoo.dispose();
    _variety.dispose();
    super.dispose();
  }

  List<String> get _classOptions {
    final animal = _fieldDeadlines
        ? {'breed': _breed, 'species': _species}
        : _animals.where((a) => a['id'] == _animalId).firstOrNull;
    if (animal == null) return const [];
    String name(Object? value) => (value ?? '')
        .toString()
        .trim()
        .replaceFirst(RegExp(r'\s*\(COD\)$', caseSensitive: false), '')
        .trim()
        .toLowerCase();
    final matches = widget.breeds.where(
      (b) =>
          name(b['name']) == name(animal['breed']) &&
          name(b['species']) == name(animal['species']),
    );
    final breed = matches.firstOrNull;
    final options = breed == null
        ? <String>[]
        : allowedEntryClassOptions(
            species: animal['species'],
            classSystem: breed['class_system'],
            hasPreJunior: breed['has_prejunior'],
          );
    final existing = canonicalEntryClassName(widget.initialClassName);
    if (_fieldDeadlines &&
        _breed == _value(widget.entrySnapshot?['breed']) &&
        existing.isNotEmpty &&
        !options.contains(existing)) {
      return [...options, existing];
    }
    return options;
  }

  void _validateClassSelection() {
    if (!_classOptions.contains(_className)) _className = null;
  }

  void _selectAnimal(String? id) {
    final animal = _animals.where((row) => row['id'] == id).firstOrNull;
    if (animal == null) return;
    setState(() {
      _animalId = id!;
      _tattoo.text = _value(animal['tattoo']);
      if (_fieldDeadlines) _loadClassification(animal);
      _validateClassSelection();
      _dialogError = null;
    });
  }

  Map<String, dynamic> _classificationChanges() {
    final original = widget.entrySnapshot;
    if (original == null) return {};
    final originalSex = displaySexForSpecies(
      species: original['species'],
      sex: original['sex'],
    );
    return {
      if (_canChange(EntryChangeField.breed) &&
          _breed != _value(original['breed']))
        'breed': _breed,
      if (_canChange(EntryChangeField.variety) &&
          _variety.text.trim() != _value(original['variety']))
        'variety': _variety.text.trim(),
      if (_canChange(EntryChangeField.sex) &&
          _sex.toLowerCase() != originalSex.toLowerCase())
        'sex': _sex,
    };
  }

  Widget _lockedField(String label, String value) => ListTile(
    contentPadding: EdgeInsets.zero,
    title: Text(label),
    subtitle: Text(value.isEmpty ? '—' : value),
    trailing: const Icon(Icons.lock_outline),
  );

  List<Widget> _classificationFields() {
    final breedNames = {
      _breed,
      for (final breed in widget.breeds)
        if (_value(breed['species']).toLowerCase() ==
                _value(_species).toLowerCase() &&
            breed['is_active'] != false)
          _value(breed['name']),
    }.where((name) => name.isNotEmpty).toList()..sort();
    final sexes = isCavySpecies(_species) ? ['Boar', 'Sow'] : ['Buck', 'Doe'];
    return [
      if (_canChange(EntryChangeField.breed))
        DropdownButtonFormField<String>(
          key: ValueKey('breed-$_animalId'),
          initialValue: breedNames.contains(_breed) ? _breed : null,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Breed'),
          items: [
            for (final name in breedNames)
              DropdownMenuItem(value: name, child: Text(name)),
          ],
          onChanged: (value) => setState(() {
            _breed = value!;
            if (_canChange(EntryChangeField.entryClass)) {
              _validateClassSelection();
            }
          }),
        )
      else
        _lockedField('Breed', _breed),
      const SizedBox(height: 10),
      if (_canChange(EntryChangeField.variety))
        TextField(
          controller: _variety,
          maxLength: 120,
          decoration: const InputDecoration(labelText: 'Variety'),
        )
      else
        _lockedField('Variety', _variety.text),
      const SizedBox(height: 10),
      if (_canChange(EntryChangeField.sex))
        DropdownButtonFormField<String>(
          key: ValueKey('sex-$_animalId'),
          initialValue: sexes
              .where((s) => s.toLowerCase() == _sex.toLowerCase())
              .firstOrNull,
          decoration: const InputDecoration(labelText: 'Sex'),
          items: [
            for (final sex in sexes)
              DropdownMenuItem(value: sex, child: Text(sex)),
          ],
          onChanged: (value) => setState(() => _sex = value!),
        )
      else
        _lockedField('Sex', _sex),
      const SizedBox(height: 10),
    ];
  }

  String _animalLabel(Map<String, dynamic> a) {
    final tattoo = (a['tattoo'] ?? '').toString().trim();
    final name = (a['name'] ?? '').toString().trim();
    final breed = (a['breed'] ?? '').toString().trim();
    final variety = (a['variety'] ?? '').toString().trim();
    final sex = displaySexForSpecies(species: a['species'], sex: a['sex']);
    final top = tattoo.isNotEmpty
        ? tattoo
        : (name.isNotEmpty ? name : (a['id'] ?? '').toString());

    final details = [
      breed,
      variety,
      sex,
    ].where((part) => part.trim().isNotEmpty).join(' • ');

    return details.isEmpty ? top : '$top — $details';
  }

  String _exhibitorLabel(Map<String, dynamic> e) {
    final showingName = (e['showing_name'] ?? '').toString().trim();
    if (showingName.isNotEmpty) return showingName;

    final displayName = (e['display_name'] ?? '').toString().trim();
    if (displayName.isNotEmpty) return displayName;

    return (e['id'] ?? '').toString();
  }

  Future<void> _addNewAnimal() async {
    setState(() => _busy = true);
    try {
      await widget.onAddNewAnimal();
      final refreshed = await widget.reloadAnimals();
      if (!mounted) return;

      setState(() {
        _animals = refreshed;
        final exists = _animals.any(
          (a) => (a['id'] ?? '').toString() == _animalId,
        );
        if (!exists && _animals.isNotEmpty) {
          _animalId = (_animals.first['id'] ?? '').toString();
        }
        _validateClassSelection();
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasSelected = _animals.any(
      (a) => (a['id'] ?? '').toString() == _animalId,
    );
    final hasSelectedSection = widget.sections.any(
      (s) => (s['id'] ?? '').toString() == _sectionId,
    );
    final hasSelectedExhibitor = widget.exhibitors.any(
      (e) => (e['id'] ?? '').toString() == _exhibitorId,
    );

    return Theme(
      data: AppTheme.surfaceDialogTheme(Theme.of(context)),
      child: AlertDialog(
        title: const Text('Edit Entry'),
        content: SizedBox(
          width: 520,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_dialogError != null) ...[
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AppColors.danger.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(AppRadius.sm),
                      border: Border.all(
                        color: AppColors.danger.withValues(alpha: 0.35),
                      ),
                    ),
                    child: Text(
                      _dialogError!,
                      style: const TextStyle(
                        color: AppColors.danger,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                ],
                if (_canChange(EntryChangeField.earNumber))
                  TextField(
                    controller: _tattoo,
                    maxLength: 100,
                    textCapitalization: TextCapitalization.characters,
                    decoration: const InputDecoration(
                      labelText: 'Tattoo / ear number',
                      helperText:
                          'Updates the selected show entries. Your saved animal profile stays unchanged.',
                      helperMaxLines: 3,
                    ),
                  )
                else
                  _lockedField('Tattoo / ear number', _tattoo.text),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text(
                    'Choose other show sections for these edits',
                  ),
                  value: _chooseSections,
                  onChanged: (v) =>
                      setState(() => _chooseSections = v ?? false),
                ),
                if (widget.canMove) ...[
                  DropdownButtonFormField<String>(
                    isExpanded: true,
                    initialValue: hasSelectedSection ? _sectionId : null,
                    items: widget.sections.map((s) {
                      final id = (s['id'] ?? '').toString();
                      return DropdownMenuItem<String>(
                        value: id,
                        child: Text(widget.sectionLabel(id)),
                      );
                    }).toList(),
                    onChanged: _busy
                        ? null
                        : (v) {
                            if (v == null) return;
                            setState(() {
                              _sectionId = v;
                            });
                          },
                    decoration: const InputDecoration(
                      labelText: 'Show / Section',
                      helperText:
                          'Move this entry to another open/youth show section.',
                    ),
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    isExpanded: true,
                    initialValue: hasSelectedExhibitor ? _exhibitorId : null,
                    items: widget.exhibitors.map((e) {
                      final id = (e['id'] ?? '').toString();
                      final label = _exhibitorLabel(e);

                      return DropdownMenuItem<String>(
                        value: id,
                        child: Text(label),
                      );
                    }).toList(),
                    onChanged: _busy
                        ? null
                        : (v) {
                            if (v == null) return;
                            setState(() => _exhibitorId = v);
                          },
                    decoration: const InputDecoration(
                      labelText: 'Exhibitor',
                      helperText:
                          'Move this entry to another exhibitor on your account.',
                    ),
                  ),
                  const SizedBox(height: 10),
                  if (_canSwap) ...[
                    DropdownButtonFormField<String>(
                      initialValue: hasSelected ? _animalId : null,
                      isExpanded: true,
                      items: _animals.map((a) {
                        final id = (a['id'] ?? '').toString();
                        return DropdownMenuItem<String>(
                          value: id,
                          child: Text(
                            _animalLabel(a),
                            overflow: TextOverflow.ellipsis,
                            maxLines: 1,
                          ),
                        );
                      }).toList(),
                      onChanged: _busy ? null : _selectAnimal,
                      decoration: const InputDecoration(
                        labelText: 'Animal',
                        helperText:
                            'Swap to an existing animal from My Animals.',
                      ),
                    ),
                    const SizedBox(height: 10),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: _busy ? null : _addNewAnimal,
                        icon: const Icon(Icons.add),
                        label: const Text('Add new animal'),
                      ),
                    ),
                    const SizedBox(height: 10),
                  ],
                ],
                if (_fieldDeadlines) ..._classificationFields(),
                if (_canChange(EntryChangeField.entryClass))
                  DropdownButtonFormField<String>(
                    key: ValueKey(
                      'class-$_animalId-${_classOptions.join(',')}${_fieldDeadlines ? '-$_breed' : ''}',
                    ),
                    initialValue: _className,
                    isExpanded: true,
                    items: _classOptions
                        .map(
                          (value) => DropdownMenuItem(
                            value: value,
                            child: Text(value),
                          ),
                        )
                        .toList(),
                    onChanged: _busy
                        ? null
                        : (value) => setState(() => _className = value),
                    decoration: InputDecoration(
                      labelText: 'Class (required)',
                      helperMaxLines: 3,
                      helperText: _classOptions.isEmpty
                          ? 'Class options are unavailable for this breed. Contact the show secretary.'
                          : 'Select a class offered for this breed.',
                    ),
                  )
                else
                  _lockedField('Class', _className ?? ''),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: _busy ? null : () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: _busy || (!_fieldDeadlines && _classOptions.isEmpty)
                ? null
                : () {
                    final hasValidAnimal = _animals.any(
                      (a) => (a['id'] ?? '').toString() == _animalId,
                    );
                    final hasValidSection = widget.sections.any(
                      (s) => (s['id'] ?? '').toString() == _sectionId,
                    );
                    final hasValidExhibitor = widget.exhibitors.any(
                      (e) => (e['id'] ?? '').toString() == _exhibitorId,
                    );

                    if (_canChange(EntryChangeField.earNumber) &&
                        (_tattoo.text.trim().isEmpty ||
                            _tattoo.text.trim().length > 100)) {
                      setState(
                        () => _dialogError =
                            'Enter a tattoo / ear number (100 characters or fewer).',
                      );
                      return;
                    }
                    if (_chooseSections &&
                        (_animalId != widget.initialAnimalId ||
                            _exhibitorId != widget.initialExhibitorId ||
                            _sectionId != widget.initialSectionId)) {
                      setState(
                        () => _dialogError =
                            'Save animal, exhibitor, or section moves separately before editing across sections.',
                      );
                      return;
                    }
                    if (widget.canMove && !hasValidSection) {
                      setState(() => _dialogError = 'Select a show / section.');
                      return;
                    }

                    if (widget.canMove && !hasValidExhibitor) {
                      setState(() => _dialogError = 'Select an exhibitor.');
                      return;
                    }

                    if (!_fieldDeadlines && !hasValidAnimal) {
                      setState(() => _dialogError = 'Select an animal.');
                      return;
                    }

                    if (_canChange(EntryChangeField.entryClass) &&
                        !_classOptions.contains(_className) &&
                        (!_fieldDeadlines ||
                            _breed != _value(widget.entrySnapshot?['breed']) ||
                            _className !=
                                canonicalEntryClassName(
                                  widget.initialClassName,
                                ))) {
                      setState(
                        () => _dialogError =
                            'Select a valid class for this breed.',
                      );
                      return;
                    }

                    Navigator.pop(
                      context,
                      EditEntryResult(
                        animalId: _animalId,
                        className: _className ?? '',
                        sectionId: _sectionId,
                        exhibitorId: _exhibitorId,
                        tattoo: _canChange(EntryChangeField.earNumber)
                            ? _tattoo.text.trim().toUpperCase()
                            : (widget.initialTattoo ?? ''),
                        chooseSections: _chooseSections,
                        classificationChanges: _classificationChanges(),
                      ),
                    );
                  },
            child: Text(_busy ? 'Working…' : 'Save'),
          ),
        ],
      ),
    );
  }
}
