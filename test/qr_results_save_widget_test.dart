// Run with flutter test --platform chrome test/qr_results_save_widget_test.dart
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:ringmaster_show/screens/admin/results/admin_results_entry_screen.dart';
import 'package:ringmaster_show/services/results/result_status.dart';
import 'package:ringmaster_show/theme/app_theme.dart';

void main() {
  final saves = <Map<String, dynamic>>[];
  var expired = false;
  var furChecks = 0;
  var sessionCalls = 0;
  Map<String, String> awardJudgeDefaults = {};
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://fixture.invalid',
      publishableKey: 'test-key',
      authOptions: const FlutterAuthClientOptions(
        autoRefreshToken: false,
        detectSessionInUri: false,
        localStorage: EmptyLocalStorage(),
      ),
      httpClient: MockClient((request) async {
        final path = request.url.path.split('/').last;
        Object response;
        var status = 200;
        if (path == 'save_results_entry' ||
            path == 'save_results_entry_with_award_judges') {
          final body = Map<String, dynamic>.from(
            jsonDecode(request.body) as Map,
          );
          saves.add(body);
          if (expired) {
            status = 403;
            response = {
              'code': '42501',
              'message':
                  'This QR results link is locked. The 20-minute correction window after BOB has ended.',
            };
          } else {
            response = [
              {'id': 'entry', 'placement': 1, 'result_status': 'Shown'},
            ];
          }
        } else if (path == 'get_results_award_judges') {
          response = awardJudgeDefaults;
        } else if (path == 'shows') {
          response = {'is_locked': false};
        } else if (path == 'logout') {
          response = {};
        } else if (path == 'record_judging_session_entry') {
          sessionCalls++;
          status = 403;
          response = {'code': '42501', 'message': 'Permission denied'};
        } else if (path == 'get_qr_fur_eligibility') {
          furChecks++;
          expect(jsonDecode(request.body)['p_entry_id'], 'entry');
          response = [
            {'entry_id': 'entry', 'blocked_reason': null},
          ];
        } else {
          fail('Unexpected QR request: $path');
        }
        return http.Response(
          jsonEncode(response),
          status,
          headers: {'content-type': 'application/json'},
          request: request,
        );
      }),
    );
  });
  tearDownAll(() => Supabase.instance.dispose());
  setUp(() {
    expired = false;
    saves.clear();
    furChecks = 0;
    sessionCalls = 0;
    awardJudgeDefaults = {};
  });

  Future<void> openSheet(
    WidgetTester tester, {
    bool fur = false,
    bool cod = false,
    bool group = false,
    bool placements = false,
    bool assignedJudge = false,
    bool finals = false,
    bool staff = false,
  }) async {
    tester.view.physicalSize = finals
        ? const Size(390, 844)
        : const Size(430, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final entry = <String, dynamic>{
      'entry_id': 'entry',
      'section_id': 'section',
      'species': 'rabbit',
      'breed': cod ? 'Velveteen Lop (COD)' : 'Standard Chinchilla',
      'recognition_status': cod ? 'cod' : 'recognized',
      'uses_variety_awards': cod,
      'uses_group_awards': group,
      'variety': 'Standard',
      'class_name': fur ? 'Fur / Wool' : 'Senior',
      'sex': 'Buck',
      'placement': '1',
      'result_status': 'Shown',
      'is_shown': true,
      'is_fur': fur,
      'tattoo': '67',
      if (assignedJudge) 'judged_by_show_judge_id': 'judge',
      '_awards': <String>[
        if (cod) 'BOV',
        if (finals) ...['BOB', if (!staff) 'Best In Show'],
      ],
    };
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Builder(
          builder: (context) => Scaffold(
            body: AppTheme.surfaceTextScope(
              context,
              child: Builder(
                builder: (context) => TextButton(
                  onPressed: () => showModalBottomSheet<void>(
                    context: context,
                    isScrollControlled: true,
                    builder: (context) => fur || placements || staff
                        ? ResultsEntrySheet(
                            showId: 'show',
                            entry: entry,
                            classEntries: [entry],
                            judges: [
                              if (assignedJudge)
                                {'id': 'judge', 'name': 'Synthetic Judge'},
                              if (staff)
                                {'id': 'finals', 'name': 'Finals Judge'},
                            ],
                            availablePlacements: const ['1'],
                            shownCount: 1,
                            currentIndex: 0,
                            totalCount: 1,
                            breedClassSystems: const {
                              'standard chinchilla': 'four',
                            },
                            finalAwardMode: 'bis_ris',
                            showsByGroup: group,
                            showsByVariety: cod,
                            isFurOrWoolClass: fur,
                            writerName: 'Test Writer',
                            writerPhone: '3175550100',
                            isQrEntryMode: !staff,
                            placementsOnly: !staff,
                          )
                        : ResultsEntrySheet.qrAwards(
                            showId: 'show',
                            entry: entry,
                            breedEntries: [entry],
                            judges: finals
                                ? const [
                                    {'id': 'judge', 'name': 'Class Judge'},
                                    {'id': 'finals', 'name': 'Finals Judge'},
                                  ]
                                : const [],
                            breedClassSystems: const {
                              'standard chinchilla': 'four',
                            },
                            finalAwardMode: 'bis_ris',
                            writerName: 'Test Writer',
                            writerPhone: '3175550100',
                            awardCodes: finals
                                ? const {'Best In Show'}
                                : const {'BOB', 'BOSB'},
                          ),
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
  }

  testWidgets(
    'final award requires a judge and can explicitly use the class judge',
    (tester) async {
      await openSheet(tester, finals: true, assignedJudge: true);
      final picker = find.byWidgetPredicate(
        (widget) =>
            widget is DropdownButtonFormField<String> &&
            widget.key.toString().contains('award-judge-BIS'),
      );
      expect(picker, findsOneWidget);
      final save = find.widgetWithText(FilledButton, 'Save');
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(saves, isEmpty);
      expect(find.textContaining('Select an Award Judge'), findsOneWidget);
      final useClass = find.text('Use class judge');
      await tester.ensureVisible(useClass);
      await tester.tap(useClass);
      await tester.pumpAndSettle();
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(saves.single['p_award_judges'], {'BIS': 'judge'});
      expect(saves.single['p_judged_by_show_judge_id'], 'judge');
    },
  );

  testWidgets(
    'final award prefills its own judge without changing the class judge',
    (tester) async {
      awardJudgeDefaults = {'BIS': 'finals'};
      final auth = Supabase.instance.client.auth;
      await tester.runAsync(
        () => auth.recoverSession(
          jsonEncode({
            'access_token': 'staff-fixture',
            'token_type': 'bearer',
            'user': {
              'id': 'staff',
              'aud': 'authenticated',
              'created_at': '2026-01-01T00:00:00Z',
            },
          }),
        ),
      );
      addTearDown(() => auth.signOut(scope: SignOutScope.local));
      await openSheet(tester, finals: true, assignedJudge: true, staff: true);
      expect(find.textContaining('Award Judge'), findsNothing);
      final award = find.widgetWithText(CheckboxListTile, 'Best In Show');
      await tester.ensureVisible(award);
      await tester.tap(award);
      await tester.pumpAndSettle();
      final picker = find.byKey(const ValueKey('award-judge-BIS-finals'));
      expect(picker, findsOneWidget);
      await tester.ensureVisible(picker);
      expect(tester.getRect(picker).width, lessThanOrEqualTo(390));
      expect(tester.takeException(), isNull);
      final theme = Theme.of(tester.element(picker));
      final foreground = theme.textTheme.bodyLarge!.color!.computeLuminance();
      final surface = AppColors.surface.computeLuminance();
      expect((surface + .05) / (foreground + .05), greaterThanOrEqualTo(4.5));
      final save = find.widgetWithText(FilledButton, 'Save');
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(saves.single['p_award_judges'], {'BIS': 'finals'});
      expect(saves.single['p_judged_by_show_judge_id'], 'judge');
      expect(saves.single['p_is_qr_entry_mode'], isFalse);
    },
  );

  testWidgets(
    'class counter includes weight DQ and unworthy but excludes wrong class',
    (tester) async {
      tester.view.physicalSize = const Size(430, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final statuses = [
        'Shown',
        'Disqualified - Overweight',
        'Unworthy of Award',
        'Disqualified - Wrong Class',
        'No Show',
      ];
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: ResultsAnimalsScreen(
            showId: 'show',
            showName: 'Test Show',
            sectionLabel: 'Open A',
            breed: 'Mini Rex',
            variety: 'Black',
            classSexLabel: 'Senior Buck',
            isFurOrWoolClass: false,
            entries: [
              for (var i = 0; i < statuses.length; i++)
                {
                  'entry_id': 'entry$i',
                  'exhibitor_id': 'ex$i',
                  'tattoo': 'ear$i',
                  'breed': 'Mini Rex',
                  'variety': 'Black',
                  'class_name': 'Senior',
                  'sex': 'Buck',
                  'result_status': statuses[i],
                  'is_shown': statuses[i] != 'No Show',
                  'is_disqualified': statuses[i].startsWith('Disqualified'),
                },
            ],
            judges: const [],
            onBulkJudgeApply: (entries, judge) async {},
            breedClassSystems: const {'mini rex': 'four'},
            finalAwardMode: 'bis_ris',
            showsByGroup: false,
            showsByVariety: true,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('5 entries'), findsOneWidget);
      expect(find.text('3 in class count'), findsOneWidget);
      expect(find.textContaining('shown/eligible'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  for (final group in [false, true]) {
    for (final award in ['Best of Breed', 'Best Opposite Sex of Breed']) {
      testWidgets(
        'COD $award (group=$group) is selectable and saves without finals',
        (tester) async {
          await openSheet(tester, cod: true, group: group);
          expect(
            find.widgetWithText(CheckboxListTile, 'Best In Show'),
            findsNothing,
          );
          expect(
            find.widgetWithText(CheckboxListTile, 'Reserve In Show'),
            findsNothing,
          );
          await tester.ensureVisible(
            find.widgetWithText(CheckboxListTile, award),
          );
          await tester.tap(find.widgetWithText(CheckboxListTile, award));
          await tester.pumpAndSettle();
          await tester.ensureVisible(find.text('Save'));
          await tester.tap(find.text('Save'));
          await tester.pumpAndSettle();
          expect(
            saves.last['p_awards'],
            containsAll(['BOV', award == 'Best of Breed' ? 'BOB' : 'BOSB']),
          );
          expect(find.byType(ResultsEntrySheet), findsNothing);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets(
    'Disqualified - Weight saves a disqualification without placement or awards',
    (tester) async {
      await openSheet(tester, placements: true, assignedJudge: true);
      final statusMenu = tester.widget<DropdownButton<String>>(
        find.descendant(
          of: find.byType(DropdownButtonFormField<String>).at(1),
          matching: find.byWidgetPredicate(
            (widget) => widget is DropdownButton<String>,
          ),
        ),
      );
      expect(
        statusMenu.items!.map((item) => (item.child as Text).data),
        resultEntryStatuses.map((status) => status.label),
      );
      await tester.tap(find.byType(DropdownButtonFormField<String>).at(1));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Disqualified - Weight').last);
      await tester.tap(find.text('Disqualified - Weight').last);
      await tester.pumpAndSettle();
      expect(find.text('Disqualified - Overweight'), findsNothing);
      await tester.ensureVisible(find.text('Save'));
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(saves.single['p_is_disqualified'], true);
      expect(saves.single['p_is_shown'], true);
      expect(saves.single['p_disqualified_reason'], 'Overweight');
      expect(saves.single['p_result_status'], 'Disqualified - Overweight');
      expect(saves.single['p_placement'], '');
      expect(saves.single['p_awards'], isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('anonymous writer saves attribution and BOB', (tester) async {
    await openSheet(tester);
    expect(Supabase.instance.client.auth.currentSession, isNull);
    await tester.tap(find.widgetWithText(CheckboxListTile, 'Best of Breed'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Save'));
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(saves.last['p_is_qr_entry_mode'], true);
    expect(saves.last['p_result_entered_by_name'], 'Test Writer');
    expect(saves.last['p_result_entered_by_phone'], '3175550100');
    expect(saves.last['p_placement'], '1');
    expect(saves.last['p_result_status'], 'Shown');
    expect(saves.last['p_awards'], contains('BOB'));
    expect(find.byType(ResultsEntrySheet), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'expired page shows server lock error without pretending save succeeded',
    (tester) async {
      expired = true;
      await openSheet(tester);
      await tester.ensureVisible(find.text('Save'));
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('20-minute correction window'),
        findsOneWidget,
      );
      expect(find.byType(ResultsEntrySheet), findsOneWidget);
      expect(tester.takeException(), isNull);
      expired = false;
    },
  );

  testWidgets('fur QR uses public eligibility check and separate result save', (
    tester,
  ) async {
    await openSheet(tester, fur: true, assignedJudge: true);
    expect(furChecks, 1);
    await tester.ensureVisible(find.text('Save'));
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(saves.last['p_is_qr_entry_mode'], true);
    expect(saves.last['p_judged_by_show_judge_id'], 'judge');
    expect(saves.last['p_awards'], isEmpty);
    expect(sessionCalls, 0);
    expect(find.byType(ResultsEntrySheet), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('guest Save & Next saves the judge and preserves awards', (
    tester,
  ) async {
    await openSheet(tester, cod: true, placements: true, assignedJudge: true);
    expect(find.byType(CheckboxListTile), findsNothing);
    await tester.ensureVisible(find.text('Save & Next'));
    await tester.tap(find.text('Save & Next'));
    await tester.pumpAndSettle();
    expect(saves.single['p_placement'], '1');
    expect(saves.single['p_judged_by_show_judge_id'], 'judge');
    expect(saves.single['p_awards'], ['BOV']);
    expect(sessionCalls, 0);
    expect(find.byType(ResultsEntrySheet), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
