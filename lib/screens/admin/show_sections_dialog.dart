// lib/screens/admin/show_sections_dialog.dart
// ignore_for_file: deprecated_member_use

import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/material.dart';
import 'package:ringmaster_show/reporting_core/national_show_designation.dart';
import 'package:ringmaster_show/services/page_refresh_navigation.dart';
import 'package:ringmaster_show/theme/app_theme.dart';
import 'package:ringmaster_show/services/ringmaster_backend.dart';
import 'package:ringmaster_show/services/show_lock_service.dart';
import 'package:ringmaster_show/utils/grouped_specialty_breed_scopes.dart';

SupabaseClient get supabase => ringMasterClient;

class ShowSectionsDialog {
  static Future<bool> open(
    BuildContext context, {
    required String showId,
    required String showName,
  }) async {
    final result = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      routeSettings: RefreshLocation(
        RefreshPage.showSettings,
        showId: showId,
        section: 'setup',
        detail: 'sections',
      ).settings(),
      builder: (_) => _ShowSectionsDialog(showId: showId, showName: showName),
    );

    return result == true;
  }
}

class _ShowSectionsDialog extends StatefulWidget {
  final String showId;
  final String showName;

  const _ShowSectionsDialog({required this.showId, required this.showName});

  @override
  State<_ShowSectionsDialog> createState() => _ShowSectionsDialogState();
}

class _ShowSectionsDialogState extends State<_ShowSectionsDialog> {
  bool _loading = true;
  bool _saving = false;
  bool _loadingBreeds = false;
  String? _msg;
  bool _isLocked = false;
  bool _isFinalized = false;
  DateTime? _showStartDate;
  DateTime? _showEndDate;
  NationalShowDesignation _savedNational = const NationalShowDesignation();
  final Set<_EditableSection> _nationalSections = {};
  bool _legacyNational = false;

  bool get _isReadOnly => _isLocked || _isFinalized;
  bool get _isSingleDayShow =>
      _showStartDate != null &&
      _showEndDate != null &&
      _sameDate(_showStartDate!, _showEndDate!);

  final List<_EditableSection> _sections = [];
  final Set<String> _deletedIds = <String>{};
  List<Map<String, dynamic>> _breedOptions = [];

  static const List<Map<String, dynamic>> _commercialClassDefaults = [
    {
      'class_code': 'single_fryer',
      'display_name': 'Single Fryers',
      'sort_order': 10,
    },
    {'class_code': 'roaster', 'display_name': 'Roasters', 'sort_order': 20},
    {'class_code': 'stewer', 'display_name': 'Stewers', 'sort_order': 30},
    {'class_code': 'meat_pen', 'display_name': 'Meat Pens', 'sort_order': 40},
  ];

  @override
  void initState() {
    super.initState();
    _loadAll();
  }

  @override
  void dispose() {
    for (final s in _sections) {
      s.dispose();
    }
    super.dispose();
  }

  Future<void> _loadAll() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _msg = null;
    });

    try {
      final show = await supabase
          .from('shows')
          .select(
            'is_locked,finalized_at,start_date,end_date,${NationalShowDesignation.columns}',
          )
          .eq('id', widget.showId)
          .single();

      _isLocked = show['is_locked'] == true;
      _isFinalized = (show['finalized_at'] ?? '').toString().trim().isNotEmpty;
      _showStartDate = _parseDate(show['start_date']);
      _showEndDate = _parseDate(show['end_date']);

      await Future.wait([_loadBreeds(), _loadSections()]);

      if (!mounted) return;
      setState(() {
        _savedNational = NationalShowDesignation.fromRow(show);
        final selectedIds = _savedNational.sectionIds;
        _legacyNational = _savedNational.isNational && selectedIds == null;
        _nationalSections
          ..clear()
          ..addAll(
            _sections.where(
              (s) =>
                  _savedNational.isNational &&
                  (selectedIds?.contains(s.id) ?? false),
            ),
          );
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _msg = 'Load failed: $e';
      });
    }
  }

  Future<void> _loadBreeds() async {
    _loadingBreeds = true;

    final res = await supabase
        .from('breeds')
        .select('id, name, species, is_active')
        .eq('is_active', true)
        .order('species')
        .order('name');

    _breedOptions = (res as List).cast<Map<String, dynamic>>();
    _loadingBreeds = false;
  }

  Future<void> _loadSections() async {
    final res = await supabase
        .from('show_sections')
        .select(
          'id, show_id, kind, letter, display_name, judging_date, is_enabled, sort_order, breed_scope, allowed_breed_ids, allow_meat_classes',
        )
        .eq('show_id', widget.showId);
    if (!mounted) return;

    final rows = (res as List).cast<Map<String, dynamic>>();

    rows.sort((a, b) {
      int rank(String kind) {
        switch (kind.toLowerCase()) {
          case 'open':
            return 0;
          case 'youth':
            return 1;
          default:
            return 99;
        }
      }

      final kr = rank(
        (a['kind'] ?? '').toString(),
      ).compareTo(rank((b['kind'] ?? '').toString()));
      if (kr != 0) return kr;

      final aso = int.tryParse((a['sort_order'] ?? '').toString()) ?? 9999;
      final bso = int.tryParse((b['sort_order'] ?? '').toString()) ?? 9999;
      final sr = aso.compareTo(bso);
      if (sr != 0) return sr;

      final ad = (a['display_name'] ?? a['letter'] ?? '')
          .toString()
          .toLowerCase();
      final bd = (b['display_name'] ?? b['letter'] ?? '')
          .toString()
          .toLowerCase();
      return ad.compareTo(bd);
    });

    for (final s in _sections) {
      s.dispose();
    }
    _sections.clear();
    _deletedIds.clear();

    for (final row in rows) {
      _sections.add(_EditableSection.fromDb(row, fallbackDate: _showStartDate));
    }

    _normalizeSortOrder();
    _rebuildLettersByKind();
  }

  void _normalizeSortOrder() {
    for (int i = 0; i < _sections.length; i++) {
      _sections[i].sortOrder = i + 1;
    }
  }

  void _rebuildLettersByKind() {
    int openIndex = 0;
    int youthIndex = 0;

    for (final s in _sections) {
      if (s.kind == 'open') {
        openIndex++;
        s.letterCtrl.text = _alphaLabel(openIndex);
      } else if (s.kind == 'youth') {
        youthIndex++;
        s.letterCtrl.text = _alphaLabel(youthIndex);
      }
    }
  }

  String _alphaLabel(int index) {
    if (index <= 0) return '';
    const letters = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ';

    var n = index;
    var result = '';

    while (n > 0) {
      n--;
      result = letters[n % 26] + result;
      n ~/= 26;
    }

    return result;
  }

  String _defaultDisplayNameForKind(String kind) {
    final count = _sections.where((s) => s.kind == kind).length + 1;
    final letter = _alphaLabel(count);
    final label = kind == 'youth' ? 'Youth' : 'Open';
    return '$label $letter';
  }

  void _addSection(String kind) {
    if (_saving || _isReadOnly) return;
    setState(() {
      _sections.add(
        _EditableSection.newRow(
          kind: kind,
          displayName: _defaultDisplayNameForKind(kind),
          judgingDate: _showStartDate,
        ),
      );
      _normalizeSortOrder();
      _rebuildLettersByKind();
    });
  }

  void _removeSection(int index) {
    if (_saving || _isReadOnly) return;
    final row = _sections[index];

    setState(() {
      if (row.id != null && row.id!.isNotEmpty) {
        _deletedIds.add(row.id!);
      }
      _nationalSections.remove(row);
      row.dispose();
      _sections.removeAt(index);
      _normalizeSortOrder();
      _rebuildLettersByKind();
    });
  }

  void _moveUp(int index) {
    if (_saving || _isReadOnly || index <= 0) return;
    setState(() {
      final item = _sections.removeAt(index);
      _sections.insert(index - 1, item);
      _normalizeSortOrder();
      _rebuildLettersByKind();
    });
  }

  void _moveDown(int index) {
    if (_saving || _isReadOnly || index >= _sections.length - 1) return;
    setState(() {
      final item = _sections.removeAt(index);
      _sections.insert(index + 1, item);
      _normalizeSortOrder();
      _rebuildLettersByKind();
    });
  }

  bool _validate() {
    if (_isReadOnly) {
      setState(
        () => _msg = _isFinalized
            ? 'This show has been finalized. Sections can no longer be changed.'
            : 'This show is locked. Sections can no longer be changed.',
      );
      return false;
    }
    if (_sections.isEmpty) {
      setState(() => _msg = 'Add at least one section.');
      return false;
    }

    final enabled = _sections.where((s) => s.isEnabled).toList();
    if (enabled.isEmpty) {
      setState(() => _msg = 'At least one section must be enabled.');
      return false;
    }

    for (final s in _sections) {
      final name = s.displayNameCtrl.text.trim();
      if (name.isEmpty) {
        setState(() => _msg = 'Every section needs a display name.');
        return false;
      }

      final judgingDate = s.judgingDate;
      final startDate = _showStartDate;
      final endDate = _showEndDate;
      if (judgingDate == null || startDate == null || endDate == null) {
        setState(() => _msg = '$name needs a judging date.');
        return false;
      }
      if (judgingDate.isBefore(startDate) || judgingDate.isAfter(endDate)) {
        setState(
          () => _msg = '$name must use a date within the show date range.',
        );
        return false;
      }

      if (s.breedScope == 'single' && s.allowedBreedIds.length != 1) {
        setState(
          () => _msg =
              '${name.isEmpty ? "A section" : name} must have exactly 1 breed selected.',
        );
        return false;
      }

      if (s.breedScope == 'limited') {
        if (s.allowedBreedIds.isEmpty) {
          setState(
            () => _msg =
                '${name.isEmpty ? "A section" : name} must have at least 1 allowed breed.',
          );
          return false;
        }
      }

      final groupedPreset = groupedSpecialtyBreedScopeForValue(s.breedScope);
      if (groupedPreset != null &&
          s.allowedBreedIds.length != groupedPreset.catalogBreedNames.length) {
        setState(
          () => _msg =
              '${name.isEmpty ? "A section" : name} could not resolve every breed in ${groupedPreset.label}. Select the preset again or verify the breed catalog.',
        );
        return false;
      }
    }

    return true;
  }

  Future<void> _saveAll() async {
    if (!_validate()) return;

    setState(() {
      _saving = true;
      _msg = null;
    });

    try {
      await ShowLockService.assertShowUnlocked(widget.showId);

      for (final id in _deletedIds.toList()) {
        final beforeDelete = _savedNational;
        final savedSections = beforeDelete.sectionIds;
        final clearsNational =
            beforeDelete.isNational && (savedSections?.contains(id) ?? false);
        // Save before deleting so the legacy foreign key cannot change while
        // the national designation is being updated.
        if (clearsNational) {
          await _saveNationalDesignation(
            NationalShowDesignation.selected(
              savedSections!.where((sectionId) => sectionId != id).toList(),
            ),
          );
        }
        try {
          await supabase.from('show_sections').delete().eq('id', id);
        } on PostgrestException {
          if (clearsNational) await _saveNationalDesignation(beforeDelete);
          rethrow;
        }
        _deletedIds.remove(id);
      }

      for (int i = 0; i < _sections.length; i++) {
        final s = _sections[i];
        s.sortOrder = i + 1;

        final payload = <String, dynamic>{
          'show_id': widget.showId,
          'kind': s.kind,
          'letter': s.letterCtrl.text.trim(),
          'display_name': s.displayNameCtrl.text.trim(),
          'judging_date': _dateToIso(s.judgingDate!),
          'is_enabled': s.isEnabled,
          'sort_order': s.sortOrder,
          'breed_scope': s.breedScope,
          'allowed_breed_ids': s.allowedBreedIds.isEmpty
              ? null
              : s.allowedBreedIds,
          'allow_meat_classes': s.allowMeatClasses,
        };

        if (s.id != null && s.id!.isNotEmpty) {
          await supabase.from('show_sections').update(payload).eq('id', s.id!);
        } else {
          final inserted = await supabase
              .from('show_sections')
              .insert(payload)
              .select('id')
              .single();

          s.id = (inserted['id'] ?? '').toString();
        }
      }

      await _ensureCommercialClassesForMeatSections();
      if (!_legacyNational) {
        await _saveNationalDesignation(
          NationalShowDesignation.selected([
            for (final s in _sections)
              if (_nationalSections.contains(s) && s.id != null) s.id!,
          ]),
        );
      }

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

  Future<void> _saveNationalDesignation(
    NationalShowDesignation designation,
  ) async {
    if (designation.isNational == _savedNational.isNational &&
        (!designation.isNational ||
            setEquals(
              designation.sectionIds?.toSet(),
              _savedNational.sectionIds?.toSet(),
            ))) {
      return;
    }
    var update = supabase
        .from('shows')
        .update(designation.toUpdate())
        .eq('id', widget.showId)
        .eq('is_locked', false)
        .isFilter('finalized_at', null)
        .eq('is_national_show', _savedNational.isNational);
    final savedId = _savedNational.legacySectionId;
    update = savedId == null
        ? update.isFilter('national_show_section_id', null)
        : update.eq('national_show_section_id', savedId);
    final savedIds = _savedNational.storedSectionIds;
    update = savedIds == null
        ? update.isFilter('national_show_section_ids', null)
        : update.eq('national_show_section_ids', '{${savedIds.join(',')}}');
    final updated = await update.select('id').maybeSingle();
    if (updated == null) {
      throw StateError(
        'The national designation could not be updated. Reload the sections.',
      );
    }
    _savedNational = designation;
  }

  /// A meat-capable section needs commercial classes to be available at entry
  /// time. Initialize any missing defaults when that capability is enabled,
  /// but leave an existing disabled class disabled so an admin's class-level
  /// choice is never overwritten.
  Future<void> _ensureCommercialClassesForMeatSections() async {
    final hasMeatSection = _sections.any(
      (section) => section.isEnabled && section.allowMeatClasses,
    );
    if (!hasMeatSection) return;

    final existingRows = await supabase
        .from('show_commercial_classes')
        .select('class_code')
        .eq('show_id', widget.showId);
    final existingCodes = (existingRows as List)
        .cast<Map<String, dynamic>>()
        .map((row) => (row['class_code'] ?? '').toString().trim())
        .where((code) => code.isNotEmpty)
        .toSet();

    final missingRows = _commercialClassDefaults
        .where((item) => !existingCodes.contains(item['class_code'].toString()))
        .map(
          (item) => <String, dynamic>{
            'show_id': widget.showId,
            'class_code': item['class_code'],
            'display_name': item['display_name'],
            'sort_order': item['sort_order'],
            'is_enabled': true,
          },
        )
        .toList();

    if (missingRows.isNotEmpty) {
      await supabase.from('show_commercial_classes').insert(missingRows);
    }
  }

  Widget _kindChip(String kind) {
    final label = kind == 'youth' ? 'Youth' : 'Open';
    final bgColor = kind == 'youth'
        ? const Color(0xFFEEE8FF)
        : const Color(0xFFE8F0FF);
    final fgColor = kind == 'youth'
        ? const Color(0xFF5B3FA8)
        : const Color(0xFF1D4E89);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: fgColor,
          fontWeight: FontWeight.w700,
          fontSize: 12,
        ),
      ),
    );
  }

  Future<void> _pickJudgingDate(_EditableSection section) async {
    final startDate = _showStartDate;
    final endDate = _showEndDate;
    if (_saving || _isReadOnly || _isSingleDayShow) return;
    if (startDate == null || endDate == null) return;

    final initialDate =
        section.judgingDate == null ||
            section.judgingDate!.isBefore(startDate) ||
            section.judgingDate!.isAfter(endDate)
        ? startDate
        : section.judgingDate!;
    final selected = await showDatePicker(
      context: context,
      initialDate: initialDate,
      firstDate: startDate,
      lastDate: endDate,
      helpText: 'Select the day this section is judged',
    );
    if (selected == null || !mounted) return;
    setState(() => section.judgingDate = _dateOnly(selected));
  }

  Widget _buildJudgingDateField(_EditableSection section) {
    final date = section.judgingDate;
    final enabled = !_saving && !_isReadOnly && !_isSingleDayShow;
    final label = date == null
        ? 'Select a date'
        : MaterialLocalizations.of(context).formatMediumDate(date);

    return Semantics(
      button: enabled,
      label: 'Judging date, $label',
      child: InkWell(
        onTap: enabled ? () => _pickJudgingDate(section) : null,
        borderRadius: BorderRadius.circular(4),
        child: InputDecorator(
          decoration: InputDecoration(
            labelText: 'Date this section is judged',
            helperText: _isSingleDayShow
                ? 'Locked to the show date for this one-day show.'
                : 'Only dates within the show are available.',
            border: const OutlineInputBorder(),
            isDense: true,
            enabled: enabled,
            suffixIcon: const Icon(Icons.calendar_today_outlined),
          ),
          child: Text(label),
        ),
      ),
    );
  }

  String _breedLabelFromId(String breedId) {
    final match = _breedOptions.cast<Map<String, dynamic>?>().firstWhere(
      (b) => b?['id']?.toString() == breedId,
      orElse: () => null,
    );

    if (match == null) return breedId;

    final species = (match['species'] ?? '').toString().trim();
    final name = (match['name'] ?? '').toString().trim();

    if (species.isEmpty) return name;
    return '${species.toUpperCase()} — $name';
  }

  Future<void> _pickBreedsForSection(_EditableSection s) async {
    if (_loadingBreeds) return;

    final working = Set<String>.from(s.allowedBreedIds);

    await showDialog<void>(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setInnerState) {
            return AppTheme.gradientTextScope(
              context,
              child: AlertDialog(
                title: Text(
                  s.breedScope == 'single'
                      ? 'Select breed'
                      : 'Select allowed breeds',
                ),
                content: SizedBox(
                  width: 520,
                  height: 420,
                  child: _loadingBreeds
                      ? const Center(child: CircularProgressIndicator())
                      : ListView.builder(
                          itemCount: _breedOptions.length,
                          itemBuilder: (context, index) {
                            final breed = _breedOptions[index];
                            final breedId = breed['id'].toString();
                            final species = (breed['species'] ?? '')
                                .toString()
                                .toUpperCase();
                            final name = (breed['name'] ?? '').toString();
                            final checked = working.contains(breedId);

                            if (s.breedScope == 'single') {
                              return RadioListTile<String>(
                                value: breedId,
                                groupValue: working.isEmpty
                                    ? null
                                    : working.first,
                                title: Text('$species — $name'),
                                onChanged: _isReadOnly
                                    ? null
                                    : (value) {
                                        if (value == null) return;
                                        setInnerState(() {
                                          working
                                            ..clear()
                                            ..add(value);
                                        });
                                      },
                              );
                            }

                            return CheckboxListTile(
                              value: checked,
                              title: Text('$species — $name'),
                              subtitle: const Text(
                                'Choose the breeds allowed in this show.',
                              ),
                              onChanged: _isReadOnly
                                  ? null
                                  : (value) {
                                      setInnerState(() {
                                        if (value == true) {
                                          working.add(breedId);
                                        } else {
                                          working.remove(breedId);
                                        }
                                      });
                                    },
                            );
                          },
                        ),
                ),
                actions: [
                  TextButton(
                    onPressed: _isReadOnly
                        ? null
                        : () {
                            working.clear();
                            Navigator.pop(ctx);
                          },
                    child: const Text('Clear'),
                  ),
                  TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('Cancel'),
                  ),
                  FilledButton(
                    onPressed: _isReadOnly
                        ? null
                        : () {
                            setState(() {
                              s.allowedBreedIds = working.toList();
                            });
                            Navigator.pop(ctx);
                          },
                    child: const Text('Apply'),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildBreedScopeSelector(_EditableSection s) {
    return DropdownButtonFormField<String>(
      initialValue: s.breedScope,
      isExpanded: true,
      decoration: const InputDecoration(
        labelText: 'Breed scope',
        border: OutlineInputBorder(),
        isDense: true,
      ),
      items: [
        const DropdownMenuItem(value: 'all', child: Text('All Breeds')),
        const DropdownMenuItem(value: 'single', child: Text('Single Breed')),
        const DropdownMenuItem(
          value: 'limited',
          child: Text('Selected Breeds'),
        ),
        const DropdownMenuItem(
          value: 'meat_only',
          child: Text('Meat Classes Only'),
        ),
        ...groupedSpecialtyBreedScopes.map(
          (preset) =>
              DropdownMenuItem(value: preset.value, child: Text(preset.label)),
        ),
      ],
      onChanged: (_saving || _isReadOnly)
          ? null
          : (value) {
              if (value == null) return;
              setState(() {
                s.breedScope = value;
                if (value == 'all') {
                  s.allowedBreedIds = [];
                } else if (value == 'single' && s.allowedBreedIds.length > 1) {
                  s.allowedBreedIds = [s.allowedBreedIds.first];
                }
                if (value == 'meat_only') {
                  s.allowedBreedIds = [];
                  s.allowMeatClasses = true; // force on
                } else if (isGroupedSpecialtyBreedScope(value)) {
                  _applyGroupedSpecialtyPreset(s, value);
                }
              });
            },
    );
  }

  Widget _buildAllowedBreedSummary(_EditableSection s) {
    if (s.breedScope == 'meat_only') {
      return Text(
        'This section is for commercial (meat) classes only.',
        style: Theme.of(context).textTheme.bodySmall,
      );
    }

    if (s.breedScope == 'all') {
      return Text(
        'This section accepts all breeds.',
        style: Theme.of(context).textTheme.bodySmall,
      );
    }

    final labels = s.allowedBreedIds.map(_breedLabelFromId).toList();
    final groupedPreset = groupedSpecialtyBreedScopeForValue(s.breedScope);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: labels.isEmpty
              ? [const Chip(label: Text('No breeds selected'))]
              : labels
                    .map(
                      (x) =>
                          Chip(label: Text(x, overflow: TextOverflow.ellipsis)),
                    )
                    .toList(),
        ),
        const SizedBox(height: 8),
        if (groupedPreset != null)
          Text(
            'ARBA grouped specialty preset • ${labels.length} breeds',
            style: Theme.of(context).textTheme.bodySmall,
          )
        else
          Row(
            children: [
              OutlinedButton.icon(
                onPressed: (_saving || _isReadOnly)
                    ? null
                    : () => _pickBreedsForSection(s),
                icon: const Icon(Icons.pets),
                label: Text(
                  s.breedScope == 'single' ? 'Choose Breed' : 'Choose Breeds',
                ),
              ),
              if (s.allowedBreedIds.isNotEmpty) ...[
                const SizedBox(width: 8),
                TextButton(
                  onPressed: (_saving || _isReadOnly)
                      ? null
                      : () => setState(() => s.allowedBreedIds = []),
                  child: const Text('Clear'),
                ),
              ],
            ],
          ),
      ],
    );
  }

  void _applyGroupedSpecialtyPreset(_EditableSection section, String value) {
    final preset = groupedSpecialtyBreedScopeForValue(value);
    if (preset == null) return;

    final idsByName = <String, String>{
      for (final breed in _breedOptions)
        if ((breed['species'] ?? '').toString().trim().toLowerCase() ==
            'rabbit')
          (breed['name'] ?? '').toString().trim().toLowerCase():
              (breed['id'] ?? '').toString(),
    };
    final missing = <String>[];
    final ids = <String>[];
    for (final name in preset.catalogBreedNames) {
      final id = idsByName[name.toLowerCase()];
      if (id == null || id.isEmpty) {
        missing.add(name);
      } else {
        ids.add(id);
      }
    }

    section.allowedBreedIds = ids;
    section.allowMeatClasses = false;
    _msg = missing.isEmpty
        ? null
        : 'Could not find these rabbit breeds: ${missing.join(', ')}.';
  }

  Widget _sectionCard(int index) {
    final s = _sections[index];
    final id = s.id;
    final isNational = _nationalSections.contains(s);

    return AppTheme.surfaceTextScope(
      context,
      child: Container(
        key: id == null ? ObjectKey(s) : ValueKey(id),
        margin: const EdgeInsets.only(bottom: 12),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(16),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: .05),
              blurRadius: 10,
            ),
          ],
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 14, 14, 10),
          child: Column(
            children: [
              Row(
                children: [
                  _kindChip(s.kind),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Section ${index + 1}',
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 15,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Move up',
                    onPressed: (_saving || _isReadOnly || index == 0)
                        ? null
                        : () => _moveUp(index),
                    icon: const Icon(Icons.arrow_upward),
                  ),
                  IconButton(
                    tooltip: 'Move down',
                    onPressed:
                        (_saving ||
                            _isReadOnly ||
                            index == _sections.length - 1)
                        ? null
                        : () => _moveDown(index),
                    icon: const Icon(Icons.arrow_downward),
                  ),
                  IconButton(
                    tooltip: 'Delete',
                    onPressed: (_saving || _isReadOnly)
                        ? null
                        : () => _removeSection(index),
                    icon: const Icon(Icons.delete_outline),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  SizedBox(
                    width: 90,
                    child: TextField(
                      controller: s.letterCtrl,
                      enabled: false,
                      decoration: const InputDecoration(
                        labelText: 'Letter',
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(
                      controller: s.displayNameCtrl,
                      enabled: !_saving && !_isReadOnly,
                      decoration: const InputDecoration(
                        labelText: 'Display Name',
                        hintText: 'Example: Open A or Sweepstakes Youth',
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              _buildJudgingDateField(s),
              const SizedBox(height: 12),
              _buildBreedScopeSelector(s),
              const SizedBox(height: 10),
              _buildAllowedBreedSummary(s),
              const SizedBox(height: 8),
              SwitchListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                value: s.isEnabled,
                onChanged: (_saving || _isReadOnly)
                    ? null
                    : (v) {
                        setState(() {
                          s.isEnabled = v;
                          if (!v) _nationalSections.remove(s);
                        });
                      },
                title: const Text('Enabled'),
              ),
              SwitchListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                value: s.allowMeatClasses,
                onChanged: (_saving || _isReadOnly)
                    ? null
                    : (v) {
                        setState(() {
                          s.allowMeatClasses = v;
                        });
                      },
                title: const Text('Allow Meat Classes'),
                subtitle: const Text(
                  'Show commercial entries like Fryer, Roaster, Stewer, and Meat Pen for this section.',
                ),
              ),
              SwitchListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                value: isNational,
                onChanged:
                    (_saving || _isReadOnly || (!s.isEnabled && !isNational))
                    ? null
                    : (v) {
                        setState(() {
                          if (v) {
                            _nationalSections.add(s);
                          } else {
                            _nationalSections.remove(s);
                          }
                          _legacyNational = false;
                        });
                      },
                title: const Text('Make National Show'),
                subtitle: Text(
                  s.isEnabled || isNational
                      ? 'Applies national reporting rules to this section.'
                      : 'Enable this section to make it national.',
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context).size;

    return Dialog(
      insetPadding: const EdgeInsets.all(16),
      backgroundColor: Colors.transparent,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: media.width < 700 ? media.width - 16 : media.width * 0.76,
          maxHeight: media.height * 0.92,
        ),
        child: Container(
          decoration: BoxDecoration(
            gradient: AppGradients.page,
            borderRadius: BorderRadius.circular(24),
          ),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 14),
                child: Row(
                  children: [
                    Image.asset(
                      'assets/images/RingMaster_One_Show_Transparent.png',
                      excludeFromSemantics: true,
                      height: 38,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'Show Sections — ${widget.showName}',
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w700,
                          fontSize: 20,
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: _saving
                          ? null
                          : () => Navigator.pop(context, false),
                      icon: const Icon(Icons.close, color: Colors.white),
                      tooltip: 'Close',
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Container(
                  margin: const EdgeInsets.only(top: 4),
                  decoration: const BoxDecoration(
                    color: AppColors.bg,
                    borderRadius: BorderRadius.vertical(
                      top: Radius.circular(24),
                    ),
                  ),
                  child: AppTheme.gradientTextScope(
                    context,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Set the show order, enable or disable sections, customize names, and control which breeds are allowed in each letter show.',
                            style: TextStyle(
                              color: AppColors.headerForeground.withValues(
                                alpha: .9,
                              ),
                            ),
                          ),
                          const SizedBox(height: 14),
                          if (_isReadOnly) ...[
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: AppColors.warningBg,
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: AppColors.warningBorder,
                                ),
                              ),
                              child: Text(
                                _isFinalized
                                    ? 'This show has been finalized. Sections are view-only.'
                                    : 'This show is locked. Sections are view-only.',
                                style: const TextStyle(
                                  color: AppColors.warning,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            const SizedBox(height: 12),
                          ],
                          if (_msg != null) ...[
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: AppColors.dangerBg,
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: AppColors.danger.withValues(
                                    alpha: .25,
                                  ),
                                ),
                              ),
                              child: Text(
                                _msg!,
                                style: const TextStyle(
                                  color: AppColors.danger,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            const SizedBox(height: 12),
                          ],
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              FilledButton.icon(
                                onPressed: (_saving || _isReadOnly)
                                    ? null
                                    : () => _addSection('open'),
                                icon: const Icon(Icons.add),
                                label: const Text('Add Open'),
                              ),
                              FilledButton.icon(
                                onPressed: (_saving || _isReadOnly)
                                    ? null
                                    : () => _addSection('youth'),
                                icon: const Icon(Icons.add),
                                label: const Text('Add Youth'),
                              ),
                              OutlinedButton.icon(
                                onPressed: (_loading || _saving)
                                    ? null
                                    : _loadAll,
                                icon: const Icon(Icons.refresh),
                                label: const Text('Reload'),
                              ),
                            ],
                          ),
                          const SizedBox(height: 14),
                          Expanded(
                            child: _loading
                                ? const Center(
                                    child: CircularProgressIndicator(),
                                  )
                                : _sections.isEmpty
                                ? const Align(
                                    alignment: Alignment.topLeft,
                                    child: Text(
                                      'No sections yet. Add Open and/or Youth sections.',
                                    ),
                                  )
                                : ListView.builder(
                                    itemCount:
                                        _sections.length +
                                        (_legacyNational ? 1 : 0),
                                    itemBuilder: (context, index) {
                                      final sectionIndex = _legacyNational
                                          ? index - 1
                                          : index;
                                      if (sectionIndex >= 0) {
                                        return _sectionCard(sectionIndex);
                                      }
                                      return Padding(
                                        padding: const EdgeInsets.only(
                                          bottom: 12,
                                        ),
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              _isReadOnly
                                                  ? 'National reporting applies to all sections.'
                                                  : 'National reporting applies to all sections. Select one or more sections to set a specific scope.',
                                            ),
                                            if (!_isReadOnly)
                                              OutlinedButton(
                                                onPressed: _saving
                                                    ? null
                                                    : () => setState(
                                                        () => _legacyNational =
                                                            false,
                                                      ),
                                                child: const Text(
                                                  'Turn off national reporting',
                                                ),
                                              ),
                                          ],
                                        ),
                                      );
                                    },
                                  ),
                          ),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Expanded(
                                child: OutlinedButton(
                                  onPressed: _saving
                                      ? null
                                      : () => Navigator.pop(context, false),
                                  child: const Text('Close'),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: FilledButton(
                                  style: FilledButton.styleFrom(
                                    backgroundColor: AppColors.primaryButton,
                                    foregroundColor:
                                        AppColors.primaryButtonText,
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 16,
                                    ),
                                  ),
                                  onPressed:
                                      (_loading || _saving || _isReadOnly)
                                      ? null
                                      : _saveAll,
                                  child: Text(_saving ? 'Saving…' : 'Save'),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EditableSection {
  String? id;
  String kind;
  bool isEnabled;
  bool allowMeatClasses;
  int sortOrder;
  String breedScope;
  List<String> allowedBreedIds;
  DateTime? judgingDate;
  final TextEditingController letterCtrl;
  final TextEditingController displayNameCtrl;

  _EditableSection({
    required this.id,
    required this.kind,
    required this.isEnabled,
    required this.allowMeatClasses,
    required this.sortOrder,
    required this.breedScope,
    required this.allowedBreedIds,
    required this.judgingDate,
    required this.letterCtrl,
    required this.displayNameCtrl,
  });

  factory _EditableSection.fromDb(
    Map<String, dynamic> row, {
    DateTime? fallbackDate,
  }) {
    final rawAllowed = row['allowed_breed_ids'];
    final allowed = <String>[];

    if (rawAllowed is List) {
      allowed.addAll(
        rawAllowed.map((e) => e.toString()).where((e) => e.trim().isNotEmpty),
      );
    }

    return _EditableSection(
      id: (row['id'] ?? '').toString(),
      kind: (row['kind'] ?? 'open').toString().trim().toLowerCase(),
      isEnabled: row['is_enabled'] == true,
      allowMeatClasses: row['allow_meat_classes'] == true,
      sortOrder: int.tryParse((row['sort_order'] ?? '').toString()) ?? 0,
      breedScope: (row['breed_scope'] ?? 'all').toString().trim().toLowerCase(),
      allowedBreedIds: allowed,
      judgingDate: _parseDate(row['judging_date']) ?? fallbackDate,
      letterCtrl: TextEditingController(text: (row['letter'] ?? '').toString()),
      displayNameCtrl: TextEditingController(
        text: (row['display_name'] ?? '').toString(),
      ),
    );
  }

  factory _EditableSection.newRow({
    required String kind,
    required String displayName,
    required DateTime? judgingDate,
  }) {
    return _EditableSection(
      id: null,
      kind: kind,
      isEnabled: true,
      allowMeatClasses: false,
      sortOrder: 0,
      breedScope: 'all',
      allowedBreedIds: <String>[],
      judgingDate: judgingDate,
      letterCtrl: TextEditingController(),
      displayNameCtrl: TextEditingController(text: displayName),
    );
  }

  void dispose() {
    letterCtrl.dispose();
    displayNameCtrl.dispose();
  }
}

DateTime? _parseDate(dynamic value) {
  final parsed = DateTime.tryParse((value ?? '').toString().trim());
  return parsed == null ? null : _dateOnly(parsed);
}

DateTime _dateOnly(DateTime value) =>
    DateTime(value.year, value.month, value.day);

bool _sameDate(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

String _dateToIso(DateTime value) {
  final date = _dateOnly(value);
  final month = date.month.toString().padLeft(2, '0');
  final day = date.day.toString().padLeft(2, '0');
  return '${date.year}-$month-$day';
}
