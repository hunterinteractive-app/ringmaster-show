@TestOn('browser')
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ringmaster_show/screens/admin/judging/mobile/qr_results_entry_screen.dart';
import 'package:ringmaster_show/screens/admin/results/admin_results_entry_screen.dart';
import 'package:ringmaster_show/screens/admin/results/results_judge_picker.dart';
import 'package:ringmaster_show/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _roster = [
  {
    'id': 'assignment-1',
    'judge_id': 'judge-1',
    'assignment_label': 'Morgan Lee',
  },
  {
    'id': 'assignment-2',
    'judge_id': 'judge-2',
    'assignment_label': 'Jamie Kim',
  },
];

// Active master and show-local breeds in the RingMaster Show catalog.
const _breeds = [
  _BreedFixture('American', six: true, variety: 'Blue', otherVariety: 'White'),
  _BreedFixture('American Chinchilla', six: true),
  _BreedFixture(
    'American Fuzzy Lop',
    variety: 'Solid Pattern',
    otherVariety: 'Broken Pattern',
  ),
  _BreedFixture('American Sable'),
  _BreedFixture('Argente Brun', six: true),
  _BreedFixture(
    'Argenté St. Hubert (COD)',
    six: true,
    variety: 'Chesnut Agouti (COD)',
    otherVariety: 'Chocolate Agouti (COD)',
  ),
  _BreedFixture('Belgian Hare', variety: 'Rufus', otherVariety: 'Tan'),
  _BreedFixture(
    'Beveren',
    six: true,
    variety: 'Chocolate (COD)',
    otherVariety: 'Lilac (COD)',
  ),
  _BreedFixture('Blanc de Hotot', six: true),
  _BreedFixture('Blue Holicer'),
  _BreedFixture(
    'Britannia Petite',
    variety: 'Chinchilla (COD)',
    otherVariety: 'Silver Marten Group (COD)',
  ),
  _BreedFixture('Californian', six: true),
  _BreedFixture("Champagne d'Argent", six: true),
  _BreedFixture(
    'Checkered Giant',
    six: true,
    variety: 'Black',
    otherVariety: 'Blue',
  ),
  _BreedFixture('Cinnamon', six: true),
  _BreedFixture('Cinnimini (COD)', variety: 'Standard'),
  _BreedFixture("Creme d'Argente", six: true),
  _BreedFixture('Czech Frosty'),
  _BreedFixture('Dutch', variety: 'Black', otherVariety: 'Blue'),
  _BreedFixture('Dwarf Hotot'),
  _BreedFixture(
    'Dwarf Papillon',
    variety: 'Tricolor Group (COD)',
    otherVariety: 'Black',
  ),
  _BreedFixture('English Angora', group: 'Colored', otherGroup: 'White'),
  _BreedFixture(
    'English Lop',
    six: true,
    variety: 'Solid',
    otherVariety: 'Broken',
  ),
  _BreedFixture('English Spot', variety: 'Black', otherVariety: 'Blue'),
  _BreedFixture(
    'Flemish Giant',
    six: true,
    variety: 'Black',
    otherVariety: 'Blue',
  ),
  _BreedFixture('Florida White'),
  _BreedFixture('French Angora', group: 'Colored', otherGroup: 'White'),
  _BreedFixture(
    'French Lop',
    six: true,
    variety: 'Otter Group (COD)',
    otherVariety: 'Silver Marten Group (COD)',
  ),
  _BreedFixture(
    'Giant Angora',
    six: true,
    group: 'Colored',
    otherGroup: 'White',
  ),
  _BreedFixture('Giant Chinchilla', six: true),
  _BreedFixture('Harlequin', group: 'Japanese', otherGroup: 'Magpie'),
  _BreedFixture('Havana', variety: 'Black', otherVariety: 'Blue'),
  _BreedFixture('Himalayan', variety: 'Black', otherVariety: 'Blue'),
  _BreedFixture(
    'Holland Lop',
    variety: 'Fox Group (COD)',
    otherVariety: 'Silver Marten Group (COD)',
  ),
  _BreedFixture('Jersey Wooly', group: 'Agouti', otherGroup: 'AOV'),
  _BreedFixture('Lilac'),
  _BreedFixture(
    'Lionhead',
    variety: 'Chocolate',
    otherVariety: 'Sable Point Group (COD)',
  ),
  _BreedFixture('Market', variety: ''),
  _BreedFixture('Mini Californian'),
  _BreedFixture('Mini Lop', variety: 'Solid', otherVariety: 'Broken'),
  _BreedFixture(
    'Mini Rex',
    group: 'Group 1 - Self',
    otherGroup: 'Group 2 - Shaded',
    variety: 'Black',
    otherVariety: 'Blue',
    outsideVariety: 'Sable',
  ),
  _BreedFixture(
    'Mini Satin',
    variety: 'Sable Marten (COD)',
    otherVariety: 'Smoke Pearl Marten (COD)',
  ),
  _BreedFixture(
    'Netherland Dwarf',
    group: 'Group 1 - Self',
    otherGroup: 'Group 2 - Shaded',
    variety: 'BEW',
    otherVariety: 'Black',
    outsideVariety: 'Tortoise Shell',
  ),
  _BreedFixture(
    'New Zealand',
    six: true,
    variety: 'Black',
    otherVariety: 'Blue',
  ),
  _BreedFixture('Other Commercial', six: true, variety: ''),
  _BreedFixture('Other Compact', variety: ''),
  _BreedFixture('Other Full Arch', variety: ''),
  _BreedFixture('Other Semi Arch', six: true, variety: ''),
  _BreedFixture('Palomino', six: true, variety: 'Golden', otherVariety: 'Lynx'),
  _BreedFixture('Polish', variety: 'Otter (COD)', otherVariety: 'Black'),
  _BreedFixture('Rex', variety: 'Brindle (COD)', otherVariety: 'Fawn (COD)'),
  _BreedFixture('Rhinelander', variety: 'Black', otherVariety: 'Blue'),
  _BreedFixture(
    'Satin',
    six: true,
    variety: 'Silver Marten Group (COD)',
    otherVariety: 'Black',
  ),
  _BreedFixture('Satin Angora', group: 'Colored', otherGroup: 'White'),
  _BreedFixture('Silver', variety: 'Black', otherVariety: 'Brown'),
  _BreedFixture(
    'Silver Fox',
    six: true,
    variety: 'Blue (COD)',
    otherVariety: 'Black',
  ),
  _BreedFixture('Silver Marten', variety: 'Black', otherVariety: 'Blue'),
  _BreedFixture('Standard Chinchilla'),
  _BreedFixture('Tan', variety: 'Lilac', otherVariety: 'Blue'),
  _BreedFixture('Thrianta'),
  _BreedFixture(
    'Velveteen Lop (COD)',
    variety: 'Broken (COD)',
    otherVariety: 'Solid (COD)',
  ),
  _BreedFixture(
    'Abyssinian',
    cavy: true,
    six: true,
    variety: 'Self',
    otherVariety: 'Agouti',
  ),
  _BreedFixture(
    'Abyssinian Satin',
    cavy: true,
    six: true,
    variety: 'Self',
    otherVariety: 'Agouti',
  ),
  _BreedFixture(
    'American',
    cavy: true,
    six: true,
    variety: 'Beige',
    otherVariety: 'Black',
  ),
  _BreedFixture(
    'American Satin',
    cavy: true,
    six: true,
    variety: 'Black',
    otherVariety: 'Cream',
  ),
  _BreedFixture(
    'Coronet',
    cavy: true,
    six: true,
    variety: 'Self',
    otherVariety: 'Agouti',
  ),
  _BreedFixture(
    'Peruvian',
    cavy: true,
    six: true,
    variety: 'Self',
    otherVariety: 'Agouti',
  ),
  _BreedFixture(
    'Peruvian Satin',
    cavy: true,
    six: true,
    variety: 'Self',
    otherVariety: 'Agouti',
  ),
  _BreedFixture(
    'Silkie',
    cavy: true,
    six: true,
    variety: 'Self',
    otherVariety: 'Agouti',
  ),
  _BreedFixture(
    'Silkie Satin',
    cavy: true,
    six: true,
    variety: 'Self',
    otherVariety: 'Agouti',
  ),
  _BreedFixture(
    'Teddy',
    cavy: true,
    six: true,
    variety: 'Black',
    otherVariety: 'Red',
  ),
  _BreedFixture(
    'Teddy Satin',
    cavy: true,
    six: true,
    variety: 'Self',
    otherVariety: 'Agouti',
  ),
  _BreedFixture(
    'Texel',
    cavy: true,
    six: true,
    variety: 'Self',
    otherVariety: 'Agouti',
  ),
  _BreedFixture(
    'White Crested',
    cavy: true,
    six: true,
    variety: 'Black',
    otherVariety: 'Red',
  ),
];

class _BreedFixture {
  const _BreedFixture(
    this.breed, {
    this.cavy = false,
    this.six = false,
    this.group,
    this.otherGroup,
    this.variety,
    this.otherVariety,
    this.outsideVariety,
  });

  final String breed;
  final bool cavy;
  final bool six;
  final String? group;
  final String? otherGroup;
  final String? variety;
  final String? otherVariety;
  final String? outsideVariety;

  String get species => cavy ? 'cavy' : 'rabbit';
  String get speciesLabel => cavy ? 'Cavy' : 'Rabbit';
  String get firstAgeClass => six ? 'Intermediate' : 'Senior';
  bool get groups => group != null;
  bool get varieties => variety != null;

  String storedVariety(int index) {
    if (groups && !varieties) return (index < 3 ? group : otherGroup)!;
    if (index < 2) return variety ?? '';
    return (index == 3 ? outsideVariety : null) ??
        otherVariety ??
        variety ??
        '';
  }

  Map<String, dynamic> entry({
    required int catalogIndex,
    required String section,
    required int entryIndex,
  }) {
    final id = '$section-$catalogIndex-$entryIndex';
    return {
      'entry_id': id,
      'section_id': section,
      'breed': breed,
      'breed_id': 'breed-$catalogIndex',
      'species': species,
      'class_name': entryIndex < 2 ? firstAgeClass : 'Junior',
      'sex': entryIndex.isEven
          ? (cavy ? 'Boar' : 'Buck')
          : (cavy ? 'Sow' : 'Doe'),
      'tattoo': id,
      'is_shown': true,
      'variety': storedVariety(entryIndex),
      'group_name': groups && varieties
          ? (entryIndex < 3 ? group : otherGroup)
          : null,
      'uses_group_awards': groups,
      'uses_variety_awards': varieties,
      'judged_by_show_judge_id': entryIndex == 0 ? 'assignment-1' : 'judge-2',
      '_awards': <String>[],
    };
  }
}

const _entryCount = 4;

void main() {
  final entries = <Map<String, dynamic>>[];
  final writes = <({String? judge, Set<String> ids, String source})>[];
  var failSave = false;
  var locked = false;

  List<Map<String, dynamic>> rows(Map<String, dynamic> params) {
    if (params['p_after_entry_id'] != null) return [];
    final section = params['p_section_id'];
    final breed = params['p_breed'];
    final ids = params['p_entry_ids'] as List?;
    return entries.where((entry) {
      return (section == null || entry['section_id'] == section) &&
          (breed == null || entry['breed'] == breed) &&
          (ids == null || ids.contains(entry['entry_id']));
    }).toList()..sort(
      (a, b) => (a['entry_id'] as String).compareTo(b['entry_id'] as String),
    );
  }

  List<Map<String, dynamic>> assign(
    String? judge,
    Set<String> ids,
    String source,
  ) {
    writes.add((judge: judge, ids: ids, source: source));
    return [
      for (final entry in entries)
        if (ids.contains(entry['entry_id']))
          {'id': (entry..['judged_by_show_judge_id'] = judge)['entry_id']},
    ];
  }

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'https://breed-judge-fixture.invalid',
      publishableKey: 'fixture',
      authOptions: const FlutterAuthClientOptions(
        autoRefreshToken: false,
        detectSessionInUri: false,
        localStorage: EmptyLocalStorage(),
      ),
      httpClient: MockClient((request) async {
        final path = request.url.path.split('/').last;
        final params = request.body.isEmpty
            ? <String, dynamic>{}
            : Map<String, dynamic>.from(jsonDecode(request.body) as Map);
        final query = request.url.queryParameters;
        if (failSave &&
            (request.method == 'PATCH' || path == 'set_qr_results_judge')) {
          return http.Response(
            '{"message":"Synthetic judge update rejected","code":"42501"}',
            403,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        final Object? response = switch (path) {
          'shows' => {'is_locked': locked},
          'show_sections' => [
            {'id': 'open', 'kind': 'open', 'display_name': 'Open A'},
            {'id': 'youth', 'kind': 'youth', 'display_name': 'Youth A'},
          ],
          'judge_assignments' => _roster,
          'breeds' => [
            for (final (index, item) in _breeds.indexed)
              {
                'id': 'breed-$index',
                'name': item.breed,
                'class_system': item.six ? 'six' : 'four',
                'uses_group_awards': item.groups,
                'uses_variety_awards': item.varieties,
              },
          ],
          'get_judging_breed_index' => [
            for (final name in _breeds.map((item) => item.breed).toSet())
              {
                'breed': name,
                'breed_key': name.toLowerCase(),
                'entry_count': entries
                    .where(
                      (entry) =>
                          entry['breed'] == name &&
                          entry['section_id'] == params['p_section_id'],
                    )
                    .length,
              },
          ],
          'get_judging_section_readiness' => <String, dynamic>{},
          'get_judging_entry_rows_page' ||
          'report_results_entry_rows_dated_page' ||
          'get_qr_results_entry_rows' => rows(params),
          'get_qr_results_context' => {
            'show': {'name': 'Fixture Show'},
            'section': {'display_name': 'Open A'},
            'judges': _roster,
            'locked': locked,
          },
          'set_qr_results_judge' => () {
            expect(params['p_show_id'], 'show');
            expect(params['p_section_id'], 'open');
            expect(
              _breeds.map((item) => item.breed),
              contains(params['p_breed']),
            );
            expect(params['p_writer_name'], 'Fixture Writer');
            assign(
              params['p_judge_id'] as String?,
              (params['p_entry_ids'] as List).cast<String>().toSet(),
              'qr',
            );
            return null;
          }(),
          'entries' when request.method == 'PATCH' => () {
            expect(query['show_id'], 'eq.show');
            final filter = query['id']!;
            return assign(
              params['judged_by_show_judge_id'] as String?,
              (jsonDecode('[${filter.substring(4, filter.length - 1)}]')
                      as List)
                  .cast<String>()
                  .toSet(),
              'staff',
            );
          }(),
          _ => [],
        };
        return http.Response(
          jsonEncode(response),
          200,
          request: request,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
  });

  setUp(() {
    failSave = false;
    locked = false;
    writes.clear();
    entries
      ..clear()
      ..addAll([
        for (final (breedIndex, item) in _breeds.indexed)
          for (final section in ['open', 'youth'])
            for (var index = 0; index < _entryCount; index++)
              item.entry(
                catalogIndex: breedIndex,
                section: section,
                entryIndex: index,
              ),
      ]);
  });
  tearDownAll(() => Supabase.instance.dispose());

  final picker = find.byType(ResultsJudgePicker);
  final judgeDropdown = find.descendant(
    of: picker,
    matching: find.byType(DropdownButtonFormField<String>),
  );
  final judgeLabel = find.text('Judge for this breed');

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> chooseJudge(WidgetTester tester, String judge) async {
    final button = tester.widget<DropdownButton<String>>(
      find.descendant(
        of: judgeDropdown,
        matching: find.byType(DropdownButton<String>),
      ),
    );
    await tap(tester, judgeDropdown);
    final option = find.text(judge).last;
    final foreground = DefaultTextStyle.of(tester.element(option)).style.color!;
    final background = button.dropdownColor!;
    expect(
      (background.computeLuminance() + .05) /
          (foreground.computeLuminance() + .05),
      greaterThanOrEqualTo(4.5),
    );
    final bounds = tester.getRect(option);
    expect(bounds.left, greaterThanOrEqualTo(0));
    expect(bounds.right, lessThanOrEqualTo(390));
    await tap(tester, option);
  }

  Future<void> openStaffBreed(WidgetTester tester, _BreedFixture item) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: const AdminResultsEntryScreen(
          showId: 'show',
          showName: 'Fixture Show',
        ),
      ),
    );
    await tester.pumpAndSettle();
    final breedFilter = tester.widget<DropdownButtonFormField<String>>(
      find.widgetWithText(DropdownButtonFormField<String>, 'Breed'),
    );
    breedFilter.onChanged!(item.breed);
    await tester.pumpAndSettle();
    await tap(
      tester,
      find.ancestor(
        of: find.textContaining('Open A • ${item.speciesLabel} • '),
        matching: find.widgetWithText(ListTile, item.breed),
      ),
    );
  }

  void expectReadablePicker(WidgetTester tester, String label) {
    final input = tester
        .widget<InputDecorator>(find.widgetWithText(InputDecorator, label))
        .decoration;
    final fill = input.fillColor!.computeLuminance();
    for (final color in [
      input.labelStyle!.color!,
      input.floatingLabelStyle!.color!,
    ]) {
      expect(
        (fill + .05) / (color.computeLuminance() + .05),
        greaterThanOrEqualTo(4.5),
      );
    }
    final dropdown = tester.widget<DropdownButtonFormField<String>>(
      judgeDropdown,
    );
    expect(dropdown.enabled, isTrue);
    expect(tester.takeException(), isNull);
  }

  Future<void> verifyChoice(
    WidgetTester tester, {
    required String label,
    required String judge,
    required String judgeId,
    required Set<String> ids,
    String source = 'staff',
  }) async {
    expect(picker, findsOneWidget);
    expect(find.text(label), findsOneWidget);
    expectReadablePicker(tester, label);
    final before = {
      for (final entry in entries)
        entry['entry_id']: entry['judged_by_show_judge_id'],
    };
    final writeCount = writes.length;
    await chooseJudge(tester, judge);
    expect(find.text('Judge updated.'), findsOneWidget);
    expect(writes, hasLength(writeCount + 1));
    expect(writes.last.ids, ids);
    expect(writes.last.judge, judgeId);
    expect(writes.last.source, source);
    for (final entry in entries) {
      final id = entry['entry_id'];
      expect(
        entry['judged_by_show_judge_id'],
        ids.contains(id) ? judgeId : before[id],
        reason: '$label should update only entries in the selected scope ($id)',
      );
    }
  }

  Future<void> verifyJudgingScopes(
    WidgetTester tester,
    int index,
    _BreedFixture item, {
    required String source,
  }) async {
    String id(int entryIndex) => 'open-$index-$entryIndex';
    String judgeName(String judgeId) =>
        judgeId == 'judge-1' ? 'Morgan Lee' : 'Jamie Kim';
    var judgeId = 'judge-1';
    await verifyChoice(
      tester,
      label: 'Judge for this breed',
      judge: judgeName(judgeId),
      judgeId: judgeId,
      ids: {for (var i = 0; i < _entryCount; i++) id(i)},
      source: source,
    );
    if (source == 'qr') await tap(tester, find.text('Class placements'));
    if (item.groups) {
      await tap(tester, find.text(item.group!).last);
      judgeId = 'judge-2';
      await verifyChoice(
        tester,
        label: 'Judge for this group',
        judge: judgeName(judgeId),
        judgeId: judgeId,
        ids: {id(0), id(1), id(2)},
        source: source,
      );
    }
    if (item.varieties) {
      final variety = item.variety!;
      final label = variety.isEmpty ? '(No Variety Assigned)' : variety;
      await tap(tester, find.text(label).last);
      judgeId = judgeId == 'judge-1' ? 'judge-2' : 'judge-1';
      await verifyChoice(
        tester,
        label: 'Judge for this variety',
        judge: judgeName(judgeId),
        judgeId: judgeId,
        ids: {
          for (var i = 0; i < _entryCount; i++)
            if (item.storedVariety(i) == variety && (!item.groups || i < 3))
              id(i),
        },
        source: source,
      );
    }

    final sex = item.cavy ? 'Boar' : 'Buck';
    await tap(tester, find.text('${item.firstAgeClass} $sex').last);
    expect(find.byType(ResultsAnimalsScreen), findsOneWidget);
    judgeId = judgeId == 'judge-1' ? 'judge-2' : 'judge-1';
    await verifyChoice(
      tester,
      label: 'Judge for this class and sex',
      judge: judgeName(judgeId),
      judgeId: judgeId,
      ids: {id(0)},
      source: source,
    );
    expect(tester.takeException(), isNull);
  }

  for (final (index, item) in _breeds.indexed) {
    testWidgets('Staff • ${item.breed} (${item.speciesLabel}) judge scopes', (
      tester,
    ) async {
      await openStaffBreed(tester, item);
      expect(find.text('Multiple judges assigned'), findsOneWidget);
      await verifyJudgingScopes(tester, index, item, source: 'staff');
    });
  }

  testWidgets(
    'a failed judge update keeps the existing assignments available',
    (tester) async {
      await openStaffBreed(
        tester,
        _breeds.firstWhere((item) => item.breed == 'Mini Satin'),
      );
      failSave = true;
      await chooseJudge(tester, 'Morgan Lee');
      expect(
        find.textContaining('Synthetic judge update rejected'),
        findsOneWidget,
      );
      expect(find.text('Multiple judges assigned'), findsOneWidget);
      expect(writes, isEmpty);
      failSave = false;
      await chooseJudge(tester, 'Morgan Lee');
      expect(find.text('Judge updated.'), findsOneWidget);
      expect(writes, hasLength(1));
    },
  );

  testWidgets('locked judging shows the breed picker without enabling edits', (
    tester,
  ) async {
    locked = true;
    await openStaffBreed(
      tester,
      _breeds.firstWhere((item) => item.breed == 'Mini Satin'),
    );
    expect(judgeLabel, findsOneWidget);
    expect(
      tester.widget<DropdownButtonFormField<String>>(judgeDropdown).onChanged,
      isNull,
    );
    expect(writes, isEmpty);
  });

  for (final (index, item) in _breeds.indexed) {
    testWidgets('QR • ${item.breed} (${item.speciesLabel}) judge scopes', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: QrResultsEntryScreen(
            showId: 'show',
            sectionId: 'open',
            breedId: item.breed,
            token: '',
          ),
        ),
      );
      await tester.pumpAndSettle();
      if (item.breed == 'American') {
        expect(find.text('Select a species for this breed'), findsOneWidget);
        expect(picker, findsNothing);
        await tap(tester, find.text('American • ${item.speciesLabel}'));
      }
      final writerForm = find.text('Continue to Results');
      if (writerForm.evaluate().isNotEmpty) {
        await tester.enterText(
          find.byType(TextFormField).at(0),
          'Fixture Writer',
        );
        await tester.enterText(find.byType(TextFormField).at(1), '3175550100');
        await tap(tester, writerForm);
      }
      await verifyJudgingScopes(tester, index, item, source: 'qr');
    });
  }
}
