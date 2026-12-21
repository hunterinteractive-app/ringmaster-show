// Requires flutter test --platform chrome.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ringmaster_show/config/legal_config.dart';
import 'package:ringmaster_show/config/show_layout_rollout.dart';
import 'package:ringmaster_show/screens/account_settings_screen.dart';
import 'package:ringmaster_show/screens/admin/admin_shows_screen.dart';
import 'package:ringmaster_show/screens/admin/edit_show_settings_screen.dart';
import 'package:ringmaster_show/screens/admin/show_checkin_dashboard_screen.dart';
import 'package:ringmaster_show/screens/admin/show_overview_charts.dart';
import 'package:ringmaster_show/screens/cart_screen.dart';
import 'package:ringmaster_show/screens/create_show_screen.dart';
import 'package:ringmaster_show/screens/show_addon_registrations_screen.dart';
import 'package:ringmaster_show/screens/show_list_screen.dart';
import 'package:ringmaster_show/services/page_refresh_navigation.dart';
import 'package:ringmaster_show/services/page_refresh_storage.dart';
import 'package:ringmaster_show/services/support_impersonation_session.dart';
import 'package:ringmaster_show/theme/app_theme.dart';
import 'package:ringmaster_show/utils/entry_change_deadlines.dart';
import 'package:ringmaster_show/widgets/exhibitor_navigation.dart';
import 'package:ringmaster_show/widgets/ringmaster_page_shell.dart';
import 'package:ringmaster_show/widgets/rm_widgets.dart';
import 'package:ringmaster_show/widgets/show_layout_scope.dart';
import 'package:ringmaster_show/widgets/show_navigation_cards.dart';
import 'package:ringmaster_show/widgets/show_section_tabs.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const superAdmin = 'aaaaaaaa-0000-4000-8000-000000000001';
const secretary = 'aaaaaaaa-0000-4000-8000-000000000002';
const showId = 'bbbbbbbb-0000-4000-8000-000000000001';
const secondShowId = 'bbbbbbbb-0000-4000-8000-000000000002';
const cartId = 'cccccccc-0000-4000-8000-000000000001';
const exhibitorId = 'dddddddd-0000-4000-8000-000000000001';
const showName = 'Meadowbrook Spring Rabbit Show';
const secondShowName = 'Clover Valley Spring Rabbit Show';

Future<void> _signIn(String actor) async {
  final expires = DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600;
  String segment(Object value) =>
      base64Url.encode(utf8.encode(jsonEncode(value))).replaceAll('=', '');
  final session = {
    'access_token':
        '${segment({'alg': 'HS256'})}.${segment({'sub': actor, 'exp': expires, 'role': 'authenticated'})}.fixture',
    'refresh_token': 'fixture',
    'token_type': 'bearer',
    'expires_at': expires,
    'expires_in': 3600,
    'user': {
      'id': actor,
      'aud': 'authenticated',
      'email': 'fixture@example.invalid',
      'created_at': '2026-01-01T00:00:00Z',
      'app_metadata': {},
      'user_metadata': {},
    },
  };
  await Supabase.instance.client.auth.recoverSession(jsonEncode(session));
}

Future<void> _open(
  WidgetTester tester,
  Widget screen, {
  ShowLayoutRollout phase = ShowLayoutRollout.superAdminPreview,
  Size size = const Size(390, 844),
  PageRefreshNavigation? refresh,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final app = MaterialApp(
    theme: AppTheme.lightTheme,
    navigatorObservers: [if (refresh != null) refresh],
    builder: (_, child) => ShowLayoutHost(rollout: phase, child: child!),
    home: screen,
  );
  await tester.pumpWidget(
    refresh == null ? app : PageRefreshScope(navigation: refresh, child: app),
  );
  await _render(tester);
}

Future<void> _render(WidgetTester tester) async {
  for (var frame = 0; frame < 20; frame++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _close(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  // Drain the existing timezone notice timer after disposing the screen.
  await tester.pump(const Duration(minutes: 5));
}

void main() {
  late Map<String, dynamic> show;
  late Map<String, dynamic> secondShow;
  final requests = <Uri>[];
  final addOnRequests = <Map<String, dynamic>>[];
  final financeRequests = <String>[];
  final savedComparisons = <String, List<String>>{};
  final showUpdates = <Map<String, dynamic>>[];
  final sectionWrites = <String>[];
  var failShowUpdate = false;
  var mixedNationalSections = false;
  var creatingNationalShow = false;
  var contestsOnly = false;
  var secretaryWithoutContests = false;
  var judgeRecommendationsAllowed = false;
  var checkoutQuestion = 'Who should judge in 2028?';
  const feeSetupCreatedAt = '2026-01-01T00:00:00Z';
  final feeSetupRows = <Map<String, dynamic>>[];
  final feeSetupPayment = <String, dynamic>{};
  Map<String, dynamic>? feeSetupCheckout;
  const pastShows = [
    {
      'show_id': 'spring-2025',
      'show_name': 'Meadowbrook Spring Classic',
      'show_date': '2025-04-05',
      'match_type': 'similar_name',
      'active_entries': 112,
      'exhibitors': 38,
    },
    {
      'show_id': 'weekend-2024',
      'show_name': 'Spring Weekend',
      'show_date': '2024-04-06',
      'match_type': 'weekend',
      'active_entries': 93,
      'exhibitors': 24,
    },
    {
      'show_id': 'fall-2025',
      'show_name': 'Meadowbrook Fall Invitational',
      'show_date': '2025-10-11',
      'match_type': 'manual',
      'active_entries': 55,
      'exhibitors': 18,
    },
  ];
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    final now = DateTime.now();
    show = {
      'id': showId,
      'name': showName,
      'location_name': 'Lebanon, IN',
      'start_date': now.toIso8601String().substring(0, 10),
      'end_date': now.toIso8601String().substring(0, 10),
      'club_id': 'fixture-club',
      'club_name': 'Oak Club',
      'is_published': true,
      'contests_enabled': true,
      'is_national_show': false,
      'entry_open_at': now.subtract(const Duration(days: 4)).toIso8601String(),
      'entry_close_at': now.add(const Duration(days: 1)).toIso8601String(),
      'timezone': 'America/Indiana/Indianapolis',
      'is_locked': false,
    };
    secondShow = {...show, 'id': secondShowId, 'name': secondShowName};
    await Supabase.initialize(
      url: 'http://fixture.invalid',
      publishableKey: 'fixture-key',
      authOptions: const FlutterAuthClientOptions(
        autoRefreshToken: false,
        detectSessionInUri: false,
        localStorage: EmptyLocalStorage(),
      ),
      httpClient: MockClient((request) async {
        requests.add(request.url);
        final path = request.url.path.split('/').last;
        final query = request.url.queryParameters;
        final administrator = query['user_id'] == 'eq.$superAdmin';
        if (path == 'shows' && request.method == 'PATCH') {
          final update = jsonDecode(request.body) as Map<String, dynamic>;
          showUpdates.add(update);
          if (creatingNationalShow) {
            return http.Response('', 204, request: request);
          }
          if (update.containsKey('national_show_section_id')) {
            sectionWrites.add('national');
            final sectionFilter = show['national_show_section_id'] == null
                ? 'is.null'
                : 'eq.${show['national_show_section_id']}';
            final savedIds = show['national_show_section_ids'] as List?;
            final sectionsFilter = savedIds == null
                ? 'is.null'
                : 'eq.{${savedIds.join(',')}}';
            if (failShowUpdate ||
                query['is_national_show'] != 'eq.${show['is_national_show']}' ||
                query['national_show_section_id'] != sectionFilter ||
                query['national_show_section_ids'] != sectionsFilter ||
                show['is_locked'] == true ||
                show['finalized_at'] != null) {
              return http.Response('[]', 200, request: request);
            }
            show.addAll(update);
            return http.Response(
              '{"id":"$showId"}',
              200,
              headers: {'content-type': 'application/json'},
              request: request,
            );
          }
          return failShowUpdate
              ? http.Response(
                  '{"message":"Fixture save failed"}',
                  400,
                  headers: {'content-type': 'application/json'},
                  request: request,
                )
              : http.Response('', 204, request: request);
        }
        if (path == 'show_sections' && request.method != 'GET') {
          sectionWrites.add(request.method);
          if (creatingNationalShow && request.method == 'POST') {
            final rows = (jsonDecode(request.body) as List).cast<Map>();
            return http.Response(
              jsonEncode([
                for (final row in rows)
                  {...row, 'id': "created-${row['kind']}-${row['letter']}"},
              ]),
              201,
              headers: {'content-type': 'application/json'},
              request: request,
            );
          }
          return request.method == 'POST'
              ? http.Response(
                  '{"id":"new-section"}',
                  201,
                  headers: {'content-type': 'application/json'},
                  request: request,
                )
              : http.Response('', 204, request: request);
        }
        if (path == 'get_show_addon_registrations') {
          addOnRequests.add(jsonDecode(request.body) as Map<String, dynamic>);
        }
        if (path == 'set_show_judge_recommendations') {
          final settings = jsonDecode(request.body) as Map<String, dynamic>;
          expect(settings['p_show_id'], showId);
          checkoutQuestion = settings['p_prompt'] as String;
        }
        final body =
            const {
              'secretary_show_overview',
              'get_show_comparison',
              'find_show_comparison_options',
              'set_show_comparison',
              'get_show_finance_summary',
            }.contains(path)
            ? jsonDecode(request.body) as Map<String, dynamic>
            : const <String, dynamic>{};
        if (body.isNotEmpty) {
          if (path == 'get_show_finance_summary') {
            financeRequests.add(body['p_show_id'] as String);
            expect(
              body['p_show_id'],
              anyOf(
                showId,
                secondShowId,
                'spring-2025',
                'weekend-2024',
                'fall-2025',
              ),
            );
          } else {
            expect(body['p_show_id'], anyOf(showId, secondShowId));
          }
        }
        final pastIds = savedComparisons[body['p_show_id']];
        if (path == 'set_show_comparison') {
          final id = body['p_show_id'] as String;
          if (body['p_comparison_ids'] case final List ids) {
            savedComparisons[id] = ids.cast<String>();
          } else {
            savedComparisons.remove(id);
          }
        }
        Object? data = switch (path) {
          'can_manage_show_judge_recommendations' =>
            judgeRecommendationsAllowed,
          'get_show_judge_recommendations' => {
            'year': 2028,
            'enabled': true,
            'prompt': checkoutQuestion,
            'responses': [],
          },
          'get_hosting_clubs_for_user' when creatingNationalShow => [
            {'id': 'fixture-club', 'name': 'Oak Club', 'role': 'owner'},
          ],
          'has_active_secretary_license_for_user' when creatingNationalShow =>
            true,
          'create_show_with_license' when creatingNationalShow => showId,
          'super_admins' =>
            administrator
                ? [
                    {'user_id': superAdmin},
                  ]
                : [],
          'role_assignments' =>
            administrator
                ? [
                    {'role': 'super_admin', 'show_id': showId},
                  ]
                : [],
          'show_admins' => [
            {'show_id': showId},
          ],
          'shows' when query['id'] == 'eq.$secondShowId' => secondShow,
          'shows' when query['id']?.contains(secondShowId) == true => [
            show,
            secondShow,
          ],
          'shows' =>
            request.headers['Accept'] == 'application/vnd.pgrst.object+json'
                ? show
                : [show],
          'profiles' => [
            {
              'primary_exhibitor_id': exhibitorId,
              'accepted_terms_version': LegalConfig.currentTermsVersion,
              'accepted_privacy_version': LegalConfig.currentPrivacyVersion,
            },
          ],
          'household_access' => {'households': [], 'invitations': []},
          'claim-or-import-exhibitor' => {'status': 'already_exists'},
          'exhibitors' => [
            {
              'id': exhibitorId,
              'display_name': 'Sample Exhibitor',
              'type': 'adult',
              'is_active': true,
            },
          ],
          'show_checkin_settings' => [
            {'is_enabled': true},
          ],
          'secretary_show_overview' => {
            'active_entries': 18,
            'exhibitors': 7,
            'sections': [
              {'label': 'Open A', 'count': 12},
              {'label': 'Rare Breed', 'count': 6},
              {'label': 'Youth A', 'count': 0},
            ],
            'breeds': [
              {'label': 'American · Rabbit', 'count': 12},
              {'label': 'Dutch · Rabbit', 'count': 6},
            ],
          },
          'get_show_checkin_dashboard' => {
            'pending_change_requests': 3,
            'unpaid_exhibitors': 2,
            'records': {
              'completed': 2,
              'reviewed': 1,
              'locked': 1,
              'in_progress': 2,
              'not_started': 1,
            },
          },
          'get_show_comparison' => {
            'automatic': pastIds == null,
            'shows': pastIds == null
                ? pastShows.take(2).toList()
                : [
                    for (final row in pastShows)
                      if (pastIds.contains(row['show_id']))
                        {...row, 'match_type': 'manual'},
                  ],
          },
          'find_show_comparison_options' => [
            for (final row in pastShows)
              if ((row['show_name'] as String).toLowerCase().contains(
                (body['p_search'] as String).toLowerCase(),
              ))
                row,
          ],
          'set_show_comparison' => null,
          'get_show_finance_summary' when body['p_show_id'] == 'spring-2025' =>
            [
              {
                'currency': 'usd',
                'charges_cents': 56000,
                'due_cents': 8000,
                'club_earned_cents': 46000,
              },
            ],
          'get_show_finance_summary' when body['p_show_id'] == 'weekend-2024' =>
            [
              {
                'currency': 'cad',
                'charges_cents': 34000,
                'due_cents': 0,
                'club_earned_cents': null,
              },
            ],
          'get_show_finance_summary' when body['p_show_id'] == 'fall-2025' =>
            [],
          'get_show_finance_summary' => [
            {
              'currency': 'usd',
              'charges_cents': 1407400,
              'due_cents': 2500,
              'club_earned_cents': 1325000,
            },
            {
              'currency': 'cad',
              'charges_cents': 8700,
              'due_cents': 6200,
              'club_earned_cents': null,
            },
          ],
          'get_show_checkout_options' =>
            feeSetupCheckout ??
                {
                  'payment_timing_mode': 'pay_at_show_only',
                  'allow_at_show': true,
                },
          'show_sections' when query['select'] == 'id,created_at' => [
            {'id': 'section-A', 'created_at': feeSetupCreatedAt},
            {'id': 'section-B', 'created_at': feeSetupCreatedAt},
          ],
          'show_section_fee_settings' => feeSetupRows,
          'show_payment_settings' => [
            if (feeSetupPayment.isNotEmpty) feeSetupPayment,
          ],
          'entries' when query['exhibitor_user_id'] == 'eq.$superAdmin' => [
            for (final letter in ['A', 'B', 'C'])
              {
                'id': 'entry-juniper-$letter',
                'show_id': showId,
                'section_id': 'section-$letter',
                'exhibitor_user_id': superAdmin,
                'exhibitor_id': exhibitorId,
                'animal_id': 'juniper-animal',
                'animal_name': 'Juniper',
                'tattoo': 'DM01',
                'breed': 'American',
                'status': 'entered',
              },
            {
              'id': 'entry-pepper',
              'show_id': showId,
              'section_id': 'section-A',
              'exhibitor_user_id': superAdmin,
              'exhibitor_id': exhibitorId,
              'animal_id': 'pepper-animal',
              'tattoo': 'DM02',
              'breed': 'Dutch',
              'status': 'entered',
            },
          ],
          'show_sections'
              when query['select']?.contains('display_name') == true =>
            [
              for (final letter in ['A', 'B', 'C'])
                {
                  'id': 'section-$letter',
                  'show_id': showId,
                  'kind': mixedNationalSections && letter == 'B'
                      ? 'youth'
                      : 'open',
                  'letter': mixedNationalSections && letter == 'B'
                      ? 'A'
                      : letter,
                  'display_name': switch (letter) {
                    'C' => 'Rare Breed',
                    'B' when mixedNationalSections => 'Youth A',
                    _ => 'Open $letter',
                  },
                  'is_enabled': true,
                  'sort_order': letter.codeUnitAt(0) - 64,
                },
            ],
          'show_sanctions' => [
            {
              'id': 'saved-arba',
              'show_id': showId,
              'section_id': 'section-A',
              'sanctioning_body': 'ARBA',
              'club_name': 'ARBA',
              'sanction_number': 'XOA-SAVED',
            },
          ],
          'animals' when query['select'] == 'id,name' => [
            {'id': 'pepper-animal', 'name': 'Pepper'},
          ],
          'animals' when query['select']?.contains('created_at') == true => [
            {
              'id': 'juniper-animal',
              'name': 'Juniper',
              'tattoo': 'RM2',
              'species': 'rabbit',
              'breed': 'American',
              'variety': 'Blue',
              'sex': 'Doe',
              'birth_date': now
                  .subtract(const Duration(days: 215))
                  .toIso8601String(),
            },
            {
              'id': 'pepper-animal',
              'name': 'Pepper',
              'tattoo': 'RM10',
              'species': 'rabbit',
              'breed': 'Dutch',
              'variety': 'Black',
              'sex': 'Buck',
              'birth_date': now
                  .subtract(const Duration(days: 150))
                  .toIso8601String(),
            },
            {
              'id': 'clover-animal',
              'name': 'Clover',
              'tattoo': 'RM1',
              'species': 'rabbit',
              'breed': 'Dutch',
              'variety': 'Black',
              'sex': 'Doe',
              'is_dob_unknown': true,
            },
          ],
          'breeds'
              when query['select']?.contains('prejunior_age_max_months') ==
                  true =>
            [
              {'name': 'American', 'class_system': 'six'},
              {'name': 'Dutch', 'class_system': 'four'},
            ],
          'get_show_addon_registrations' => [
            {
              'id': 'parking-pass',
              'show_id': showId,
              'show_name': showName,
              'name': 'Parking Pass',
              'kind': 'extra',
              'quantity': 1,
              'unit_price_cents': 0,
            },
            {
              'id': 'banquet-ticket',
              'show_id': secondShowId,
              'show_name': secondShowName,
              'name': 'Banquet Ticket',
              'kind': 'extra',
              'quantity': 1,
              'unit_price_cents': 0,
            },
          ],
          'get_show_addons' when contestsOnly => {
            'can_manage_contests': true,
            'can_manage_extras': false,
            'contests_enabled': true,
            'currency': 'usd',
            'items': [],
          },
          'set_show_addons_enabled' => show['contests_enabled'] = jsonDecode(
            request.body,
          )['p_enabled'],
          'user_can_manage_show' || 'user_can_manage_entries' => !contestsOnly,
          'user_can_manage_show_settings'
              when secretaryWithoutContests || judgeRecommendationsAllowed =>
            true,
          'user_can_manage_show_contests' => contestsOnly,
          'entry_carts' when query['status'] == 'eq.active' => [
            {
              'id': cartId,
              'show_id': showId,
              'shows': show,
              'entry_cart_items': [
                {'id': 'item'},
              ],
            },
          ],
          _ when path.startsWith('user_can_') => false,
          _ => [],
        };
        if ((request.headers['Accept'] ?? '').contains('pgrst.object') &&
            data is List &&
            data.length == 1) {
          data = data.single;
        }
        return http.Response(
          jsonEncode(data),
          200,
          headers: {'content-type': 'application/json'},
          request: request,
        );
      }),
    );
  });
  tearDownAll(() async => Supabase.instance.dispose());

  testWidgets(
    'refresh restores Sanction Numbers for the same show from saved values',
    (tester) async {
      writePageRefreshLocation(null);
      addTearDown(() => writePageRefreshLocation(null));
      await _signIn(superAdmin);

      Future<void> startTab({String owner = superAdmin}) => _open(
        tester,
        const ShowListScreen(),
        phase: ShowLayoutRollout.launched,
        refresh: PageRefreshNavigation(account: () => owner),
      );

      await startTab();
      Navigator.of(tester.element(find.byType(ShowListScreen))).push<void>(
        MaterialPageRoute(
          builder: (_) => const AdminShowsScreen(allowedShowIds: [showId]),
        ),
      );
      await _render(tester);
      await tester.tap(find.text(showName));
      await _render(tester);
      await tester.tap(find.widgetWithText(TextButton, 'Setup'));
      await _render(tester);
      final sanctions = find.widgetWithText(ListTile, 'Sanction Numbers');
      await tester.ensureVisible(sanctions);
      await tester.tap(sanctions.hitTestable());
      await _render(tester);
      final dialog = find.byType(Dialog);
      final arba = find.descendant(
        of: dialog,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is TextField && widget.decoration?.labelText == 'Open A',
        ),
      );
      expect(tester.widget<TextField>(arba).controller?.text, 'XOA-SAVED');
      await tester.enterText(arba, 'UNSAVED-LOCAL-EDIT');
      expect(readPageRefreshLocation(), contains('sanctions'));
      expect(readPageRefreshLocation(), isNot(contains('UNSAVED-LOCAL-EDIT')));
      await _close(tester);

      await startTab();
      expect(find.text('Sanction Numbers — $showName'), findsOneWidget);
      expect(tester.widget<TextField>(arba).controller?.text, 'XOA-SAVED');
      await tester.tap(
        find.descendant(
          of: dialog,
          matching: find.widgetWithText(OutlinedButton, 'Close'),
        ),
      );
      await _render(tester);
      expect(readPageRefreshLocation(), isNot(contains('sanctions')));
      await _close(tester);

      await startTab();
      expect(
        tester
            .widget<EditShowSettingsScreen>(find.byType(EditShowSettingsScreen))
            .showId,
        showId,
      );
      expect(dialog, findsNothing);
      expect(tester.takeException(), isNull);
      await _close(tester);

      await startTab(owner: secretary);
      expect(find.byType(ShowListScreen), findsOneWidget);
      expect(find.byType(EditShowSettingsScreen), findsNothing);
      await _close(tester);
    },
  );

  testWidgets('secretary opens each show by its card or Manage Show button', (
    tester,
  ) async {
    await _signIn(secretary);
    await _open(
      tester,
      const AdminShowsScreen(allowedShowIds: [showId, secondShowId]),
      phase: ShowLayoutRollout.launched,
      size: const Size(1200, 900),
    );
    expect(find.text('Manage Show'), findsNWidgets(2));

    final workspace = find.byType(EditShowSettingsScreen);
    await tester.tap(find.text(showName));
    await _render(tester);
    expect(tester.widget<EditShowSettingsScreen>(workspace).showId, showId);
    Navigator.of(tester.element(workspace)).pop();
    await _render(tester);
    expect(workspace, findsNothing);

    final secondCard = find.ancestor(
      of: find.text(secondShowName),
      matching: find.byType(RMCard),
    );
    await tester.tap(
      find.descendant(of: secondCard, matching: find.text('Manage Show')),
    );
    await _render(tester);
    expect(
      tester.widget<EditShowSettingsScreen>(workspace).showId,
      secondShowId,
    );
    Navigator.of(tester.element(workspace)).pop();
    await _render(tester);
    expect(workspace, findsNothing);
    expect(find.byType(AdminShowsScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _close(tester);
  });

  testWidgets(
    'Super Admin can switch both layouts and resume a draft on mobile',
    (tester) async {
      await _signIn(superAdmin);
      await _open(tester, const ShowListScreen());
      expect(find.text('Upcoming Shows'), findsOneWidget);
      await tester.tap(find.byTooltip('More'));
      await _render(tester);
      await tester.tap(find.text('Account'));
      await _render(tester);
      final layoutSwitch = find.widgetWithText(
        SwitchListTile,
        'Use updated layout',
      );
      expect(tester.widget<SwitchListTile>(layoutSwitch).value, isFalse);
      await tester.tap(layoutSwitch);
      await _render(tester);
      expect(tester.widget<SwitchListTile>(layoutSwitch).value, isTrue);
      await tester.tap(layoutSwitch);
      await _render(tester);
      expect(tester.widget<SwitchListTile>(layoutSwitch).value, isFalse);
      await tester.tap(layoutSwitch);
      await _render(tester);
      expect(tester.widget<SwitchListTile>(layoutSwitch).value, isTrue);
      Navigator.of(tester.element(layoutSwitch)).pop();
      await _render(tester);

      expect(find.text('Open for Entry'), findsOneWidget);
      final navigation = find.byType(ExhibitorNavigation);
      final exhibitorTabs = find.byType(ShowSectionTabs<ExhibitorDestination>);
      expect(
        tester
            .widget<ShowSectionTabs<ExhibitorDestination>>(exhibitorTabs)
            .selected,
        ExhibitorDestination.shows,
      );
      for (final width in [320.0, 1200.0, 390.0]) {
        tester.view.physicalSize = Size(width, 844);
        await _render(tester);
        expect(
          find
              .descendant(of: exhibitorTabs, matching: find.byType(TextButton))
              .hitTestable(),
          findsNWidgets(3),
        );
        expect(tester.getSize(exhibitorTabs).height, lessThanOrEqualTo(96));
        expect(
          tester.getTopLeft(navigation).dy,
          tester.getBottomLeft(find.byType(AppBar)).dy,
        );
        expect(
          tester.getBottomLeft(navigation).dy,
          lessThan(tester.getTopLeft(find.text('Open for Entry')).dy),
        );
      }
      expect(
        find.ancestor(of: navigation, matching: find.byType(Scrollable)),
        findsNothing,
      );
      tester.view.physicalSize = const Size(320, 420);
      await _render(tester);
      final timezoneNotice = find.text(
        'All time is adjusted for your current time zone.',
      );
      final showListScroll = find.ancestor(
        of: timezoneNotice,
        matching: find.byType(Scrollable),
      );
      final showListPosition = tester
          .state<ScrollableState>(showListScroll)
          .position;
      await tester.drag(timezoneNotice.hitTestable(), const Offset(0, -180));
      await _render(tester);
      expect(showListPosition.pixels, greaterThan(0));
      showListPosition.jumpTo(0);
      tester.view.physicalSize = const Size(390, 844);
      await _render(tester);
      expect(find.widgetWithText(TextField, 'Search shows'), findsOneWidget);
      expect(find.text('Sort by'), findsNothing);
      await tester.tap(find.text('Filters'));
      await _render(tester);
      expect(find.text('Sort by'), findsOneWidget);
      await tester.tap(find.text('Filters'));
      await _render(tester);
      final showDetails = find.text('Show details');
      await tester.ensureVisible(showDetails);
      await tester.tap(showDetails);
      await _render(tester);
      await tester.tap(find.text('Payment options'));
      await _render(tester);
      expect(find.text('Pay at the show'), findsOneWidget);
      final dialog = find.byType(AlertDialog);
      expect(
        Theme.of(tester.element(dialog)).dialogTheme.backgroundColor,
        AppColors.surface,
      );
      await tester.tap(find.text('Close'));
      await _render(tester);

      await tester.tap(find.text('My Entries'));
      await _render(tester);
      final entryTabs = find.byType(ShowSectionTabs<bool>);
      final currentEntries = find.widgetWithText(TextButton, 'Current');
      final pastReports = find.widgetWithText(TextButton, 'Past Reports');
      final headerAddOns = find.descendant(
        of: entryTabs,
        matching: find.text('Contests & Add-Ons'),
      );
      for (final width in [320.0, 1200.0, 390.0]) {
        tester.view.physicalSize = Size(width, 844);
        await _render(tester);
        expect(currentEntries.hitTestable(), findsOneWidget);
        expect(pastReports.hitTestable(), findsOneWidget);
        expect(headerAddOns, findsNothing);
        expect(tester.takeException(), isNull);
      }
      expect(tester.widget<ShowSectionTabs<bool>>(entryTabs).selected, isFalse);
      final draft = find.text('Draft cart · Awaiting submission');
      expect(draft, findsOneWidget);
      expect(
        tester.getBottomLeft(navigation).dy,
        lessThan(tester.getTopLeft(draft).dy),
      );
      final request = requests.lastWhere(
        (uri) =>
            uri.queryParameters['select']?.contains('entry_cart_items!inner') ==
            true,
      );
      expect(request.queryParameters['user_id'], 'eq.$superAdmin');
      await tester.tap(find.text('Resume checkout'));
      await _render(tester);
      expect(tester.widget<CartScreen>(find.byType(CartScreen)).cartId, cartId);
      final cartShell = tester.widget<RingMasterPageShell>(
        find.descendant(
          of: find.byType(CartScreen),
          matching: find.byType(RingMasterPageShell),
        ),
      );
      expect(cartShell.title, 'Entry Cart');
      expect(cartShell.subtitle, showName);
      final cartSubtitle = find.descendant(
        of: find.byType(CartScreen),
        matching: find.text(showName),
      );
      expect(
        tester.widget<Text>(cartSubtitle.first).style?.color,
        AppColors.headerText,
      );
      Navigator.of(tester.element(find.byType(CartScreen))).pop();
      await _render(tester);

      final currentEvent = find.textContaining('$showName (');
      await tester.ensureVisible(currentEvent);
      await tester.tap(currentEvent);
      await _render(tester);
      final juniperCardTitle = find.text('Juniper • DM01');
      expect(juniperCardTitle, findsOneWidget);
      expect(find.text('Section: Open A, Open B, Rare Breed'), findsOneWidget);
      expect(find.text('Pepper • DM02'), findsOneWidget);
      expect(find.text('Section: Open A'), findsOneWidget);
      final currentEventCard = find.ancestor(
        of: currentEvent,
        matching: find.byType(RMCard),
      );
      final currentEventAddOns = find.descendant(
        of: currentEventCard,
        matching: find.text('Contests & Add-Ons'),
      );
      await tester.ensureVisible(currentEventAddOns);
      await tester.tap(currentEventAddOns);
      await _render(tester);
      final addOnsPage = find.byType(ShowAddonRegistrationsScreen);
      expect(
        tester.widget<ShowAddonRegistrationsScreen>(addOnsPage).showId,
        showId,
      );
      expect(find.text('Parking Pass × 1'), findsOneWidget);
      expect(find.text('Banquet Ticket × 1'), findsNothing);
      expect(addOnRequests.last['p_show_id'], isNull);
      expect(addOnRequests.last['p_owner_id'], superAdmin);
      Navigator.of(tester.element(addOnsPage)).pop();
      await _render(tester);
      expect(find.text('Rare Breed'), findsNothing);
      final currentList = find.ancestor(
        of: currentEvent,
        matching: find.byType(Scrollable),
      );
      await tester.scrollUntilVisible(
        juniperCardTitle.hitTestable(),
        180,
        scrollable: currentList,
      );
      await _render(tester);
      await tester.tap(juniperCardTitle.hitTestable());
      await _render(tester);
      expect(juniperCardTitle, findsOneWidget);
      expect(find.text('Rare Breed'), findsOneWidget);
      await tester.tap(juniperCardTitle.hitTestable());
      await _render(tester);
      expect(find.text('Rare Breed'), findsNothing);
      final position = tester.state<ScrollableState>(currentList).position;
      position.jumpTo(position.minScrollExtent);
      await _render(tester);
      await tester.tap(currentEvent.hitTestable());
      await _render(tester);

      await tester.scrollUntilVisible(
        find.text(secondShowName),
        180,
        scrollable: currentList,
      );
      final addOnOnlyAction = find.descendant(
        of: find.ancestor(
          of: find.text(secondShowName),
          matching: find.byType(RMCard),
        ),
        matching: find.text('Contests & Add-Ons'),
      );
      await tester.ensureVisible(addOnOnlyAction);
      await tester.tap(addOnOnlyAction);
      await _render(tester);
      expect(
        tester.widget<ShowAddonRegistrationsScreen>(addOnsPage).showId,
        secondShowId,
      );
      expect(find.text('Banquet Ticket × 1'), findsOneWidget);
      expect(find.text('Parking Pass × 1'), findsNothing);
      Navigator.of(tester.element(addOnsPage)).pop();
      await _render(tester);

      await tester.tap(pastReports);
      await _render(tester);
      expect(tester.widget<ShowSectionTabs<bool>>(entryTabs).selected, isTrue);
      expect(
        requests.any(
          (uri) => uri.path.endsWith('/household_exhibitor_past_show_reports'),
        ),
        isTrue,
      );
      expect(find.text('Contests & Add-Ons'), findsNothing);
      await tester.tap(currentEntries);
      await _render(tester);
      expect(tester.widget<ShowSectionTabs<bool>>(entryTabs).selected, isFalse);
      expect(draft, findsOneWidget);
      expect(find.text('My Animals'), findsOneWidget);
      await tester.tap(find.text('My Animals'));
      await _render(tester);
      expect(
        tester.widget<ExhibitorNavigation>(navigation).current,
        ExhibitorDestination.animals,
      );
      expect(
        find.ancestor(of: navigation, matching: find.byType(Scrollable)),
        findsNothing,
      );
      expect(
        tester
            .widget<ShowSectionTabs<ExhibitorDestination>>(exhibitorTabs)
            .selected,
        ExhibitorDestination.animals,
      );
      tester.view.physicalSize = const Size(390, 1050);
      await _render(tester);
      final searchAnimals = find.widgetWithText(TextField, 'Search animals');
      final juniper = find.text('Juniper (RM2)');
      final pepper = find.text('Pepper (RM10)');
      final clover = find.text('Clover (RM1)');
      tester.view.physicalSize = const Size(320, 420);
      await _render(tester);
      final animalScroll = find
          .descendant(
            of: find.byType(CustomScrollView),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(
        clover.hitTestable(),
        160,
        scrollable: animalScroll,
      );
      await _render(tester);
      expect(clover.hitTestable(), findsOneWidget);
      expect(searchAnimals.hitTestable(), findsNothing);
      tester.state<ScrollableState>(animalScroll).position.jumpTo(0);
      tester.view.physicalSize = const Size(390, 1050);
      await _render(tester);
      await tester.enterText(searchAnimals, 'RABBIT rm10');
      await _render(tester);
      expect(pepper, findsOneWidget);
      expect(juniper, findsNothing);
      expect(clover, findsNothing);
      await tester.enterText(searchAnimals, 'unmatched');
      await _render(tester);
      expect(find.text('No matching animals'), findsOneWidget);
      await tester.tap(find.byTooltip('Clear search'));
      await _render(tester);
      await tester.tap(find.text('Recently added'));
      await _render(tester);
      for (final label in [
        'Species',
        'Breed',
        'Variety',
        'Class',
        'Sex',
        'Ear Number',
      ]) {
        expect(find.text(label), findsWidgets);
      }
      await tester.tap(find.text('Ear Number').last);
      await _render(tester);
      expect(
        tester.getTopLeft(clover).dy,
        lessThan(tester.getTopLeft(juniper).dy),
      );
      expect(
        tester.getTopLeft(juniper).dy,
        lessThan(tester.getTopLeft(pepper).dy),
      );
      await tester.tap(find.text('Ear Number').last);
      await _render(tester);
      await tester.tap(find.text('Class').last);
      await _render(tester);
      expect(
        tester.getTopLeft(pepper).dy,
        lessThan(tester.getTopLeft(juniper).dy),
      );
      expect(
        tester.getTopLeft(juniper).dy,
        lessThan(tester.getTopLeft(clover).dy),
      );
      expect(find.text('Intermediate'), findsOneWidget);
      expect(find.text('Class unknown'), findsOneWidget);
      tester.view.physicalSize = const Size(390, 844);
      await _render(tester);
      await tester.tap(find.widgetWithText(TextButton, 'Shows'));
      await _render(tester);
      expect(find.text('Open for Entry'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await _close(tester);

      await _open(tester, const EditShowSettingsScreen(showId: showId));
      expect(find.text('Active entries'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(ShowOverviewEntries),
          matching: find.text('18'),
        ),
        findsOneWidget,
      );
      expect(find.text('Entries by section'), findsOneWidget);
      expect(find.text('Most-entered breeds'), findsOneWidget);
      expect(find.text('Rare Breed'), findsOneWidget);
      expect(find.text('American · Rabbit'), findsOneWidget);
      expect(find.text('Check-in progress'), findsOneWidget);
      expect(find.text('Checked in 4'), findsOneWidget);
      expect(find.text('In progress 2'), findsOneWidget);
      expect(find.text('2 exhibitors with balances due'), findsOneWidget);
      expect(find.text('3 pending change requests'), findsOneWidget);
      expect(find.text('Review change requests'), findsOneWidget);
      final checkinTitle = find.text('Check-in progress');
      final financeTitle = find.text('Finance summary');
      expect(financeTitle, findsOneWidget);
      expect(find.text('USD 14,074.00'), findsOneWidget);
      expect(find.text('USD 25.00'), findsOneWidget);
      expect(find.text('CAD 62.00'), findsOneWidget);
      expect(find.text('Unavailable'), findsOneWidget);
      expect(find.text('Open Show Finances'), findsOneWidget);
      expect(find.text('Year-over-year comparison'), findsOneWidget);
      expect(find.text('Meadowbrook Spring Classic'), findsOneWidget);
      expect(
        find.textContaining('Similar show name and weekend'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Hosting club and weekend match'),
        findsOneWidget,
      );
      expect(find.text('112'), findsOneWidget);
      final workspaceNav = find.byKey(const ValueKey('show-workspace-tabs'));
      for (final width in [320.0, 1200.0, 390.0]) {
        tester.view.physicalSize = Size(width, 844);
        await _render(tester);
        expect(
          find
              .descendant(of: workspaceNav, matching: find.byType(TextButton))
              .hitTestable(),
          findsNWidgets(6),
        );
        expect(
          tester.getBottomLeft(workspaceNav).dy,
          lessThan(tester.getTopLeft(find.text('Published')).dy),
        );
        expect(tester.takeException(), isNull);
        final checkinPosition = tester.getTopLeft(checkinTitle);
        final financePosition = tester.getTopLeft(financeTitle);
        if (width == 1200) {
          expect(tester.getSize(workspaceNav).height, lessThanOrEqualTo(96));
          expect(financePosition.dy, checkinPosition.dy);
          expect(financePosition.dx, greaterThan(checkinPosition.dx));
        } else {
          expect(financePosition.dx, checkinPosition.dx);
          expect(financePosition.dy, greaterThan(checkinPosition.dy));
        }
      }
      final comparison = find.byType(ShowOverviewComparison);
      final comparisonScroll = find.ancestor(
        of: comparison,
        matching: find.byType(Scrollable),
      );
      final compareExhibitors = find.descendant(
        of: comparison,
        matching: find.text('Exhibitors'),
      );
      await tester.scrollUntilVisible(
        compareExhibitors.hitTestable(),
        280,
        scrollable: comparisonScroll,
      );
      await _render(tester);
      await tester.tap(compareExhibitors.hitTestable());
      await _render(tester);
      expect(
        find.descendant(of: comparison, matching: find.text('38')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: comparison, matching: find.text('112')),
        findsNothing,
      );
      expect(financeRequests, isNot(contains('spring-2025')));
      final compareFinances = find.descendant(
        of: comparison,
        matching: find.text('Finances'),
      );
      await tester.tap(compareFinances.hitTestable());
      await _render(tester);
      for (final value in [
        'USD 14,074.00',
        'USD 560.00',
        'USD 80.00',
        'USD 460.00',
        'CAD 340.00',
        'CAD 0.00',
      ]) {
        expect(
          find.descendant(of: comparison, matching: find.text(value)),
          findsOneWidget,
        );
      }
      expect(
        find.descendant(of: comparison, matching: find.text('Unavailable')),
        findsNWidgets(2),
      );
      final gear = find.byTooltip('Choose comparison shows');
      await tester.ensureVisible(gear);
      await _render(tester);
      await tester.tap(gear.hitTestable());
      await _render(tester);
      final comparisonDialog = find.byType(AlertDialog);
      expect(comparisonDialog, findsOneWidget);
      expect(
        Theme.of(tester.element(comparisonDialog)).dialogTheme.backgroundColor,
        AppColors.surface,
      );
      expect(find.text('2 of 3 past shows selected'), findsOneWidget);
      await tester.tap(find.byTooltip('Remove Spring Weekend'));
      await _render(tester);
      await tester.enterText(
        find.descendant(of: comparisonDialog, matching: find.byType(TextField)),
        'Fall',
      );
      await _render(tester);
      final addFall = find.byTooltip('Add Meadowbrook Fall Invitational');
      await tester.ensureVisible(addFall);
      await _render(tester);
      await tester.tap(addFall.hitTestable());
      await _render(tester);
      expect(find.text('2 of 3 past shows selected'), findsOneWidget);
      await tester.tap(find.text('Save comparison'));
      await _render(tester);
      expect(comparisonDialog, findsNothing);
      expect(savedComparisons[showId], ['spring-2025', 'fall-2025']);
      expect(find.text('Meadowbrook Fall Invitational'), findsOneWidget);
      expect(find.text('Spring Weekend'), findsNothing);
      expect(find.textContaining('Selected for comparison'), findsNWidgets(2));
      expect(find.text('CAD 340.00'), findsNothing);
      expect(find.text('No finance activity recorded.'), findsOneWidget);
      await tester.tap(find.text('Judging'));
      await _render(tester);
      expect(
        find.ancestor(
          of: find.widgetWithText(TextButton, 'Judging'),
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Semantics && widget.properties.selected == true,
          ),
        ),
        findsOneWidget,
      );
      expect(find.text('Results Entry'), findsOneWidget);
      expect(find.text('Manage Contests'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Manage Contests')).dy,
        greaterThan(tester.getTopLeft(find.text('Results Entry')).dy),
      );
      expect(find.text('Superintendent Lineup'), findsOneWidget);
      expect(find.text('Control Sheets'), findsOneWidget);
      expect(find.text('Basic Show Info'), findsNothing);
      await tester.tap(
        find.descendant(of: workspaceNav, matching: find.text('Finances')),
      );
      await _render(tester);
      expect(find.text('Balances & Payment History'), findsOneWidget);
      expect(find.text('Fees & Payment Setup'), findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, 'Setup'));
      await _render(tester);
      Finder setupCard(String title) => find.widgetWithText(ListTile, title);
      Future<void> openSetupCard(String title) async {
        final card = setupCard(title);
        await tester.ensureVisible(card);
        await _render(tester);
        await tester.tap(card.hitTestable());
        await _render(tester);
      }

      Future<void> backToSetup() async {
        await tester.tap(find.byTooltip('Back to Setup'));
        await _render(tester);
      }

      Future<void> toggleSection(String title) async {
        final header = find.text(title);
        await tester.ensureVisible(header);
        await tester.tap(header.hitTestable());
        await _render(tester);
      }

      expect(find.byKey(const ValueKey('show-setup-tabs')), findsNothing);
      expect(setupCard('Show Sections'), findsOneWidget);
      expect(setupCard('Breed Settings'), findsOneWidget);
      expect(setupCard('Dates & Deadlines'), findsOneWidget);
      expect(setupCard('Publication & Awards'), findsOneWidget);
      expect(setupCard('Staff Approval PINs'), findsOneWidget);
      expect(find.text('Show Date'), findsNothing);
      final saveButton = find.widgetWithText(FilledButton, 'Save Changes');
      expect(saveButton, findsNothing);
      await openSetupCard('Publication & Awards');
      final published = find.widgetWithText(SwitchListTile, 'Published');
      expect(published, findsNothing);
      expect(find.text('Final award format'), findsNothing);
      await toggleSection('Publication & Awards');
      expect(published, findsOneWidget);
      expect(find.text('Final award format'), findsWidgets);
      expect(
        find.widgetWithText(SwitchListTile, 'National Show'),
        findsNothing,
      );
      expect(find.text('Make National Show'), findsNothing);
      expect(saveButton, findsNothing);
      await toggleSection('Publication & Awards');
      expect(published, findsNothing);
      await backToSetup();
      await openSetupCard('Show Details');
      expect(find.text('Basic Show Info'), findsOneWidget);
      final nameField = find.byWidgetPredicate(
        (widget) =>
            widget is TextField &&
            widget.decoration?.labelText == 'Show name (required)',
      );
      expect(saveButton, findsNothing);
      await tester.enterText(nameField, 'Updated show name');
      await _render(tester);
      expect(saveButton, findsOneWidget);
      await tester.enterText(nameField, showName);
      await _render(tester);
      expect(saveButton, findsNothing);
      await tester.enterText(nameField, 'Updated show name');
      await _render(tester);
      expect(saveButton.hitTestable(), findsOneWidget);
      expect(
        find.ancestor(of: saveButton, matching: find.byType(Scrollable)),
        findsNothing,
      );
      await backToSetup();
      await openSetupCard('Dates & Deadlines');
      expect(find.text('Show Date'), findsOneWidget);
      expect(find.text('Entry Window'), findsOneWidget);
      expect(find.text('Change Deadlines'), findsOneWidget);
      expect(find.text('Basic Show Info'), findsNothing);
      expect(find.widgetWithText(TextButton, 'Pick'), findsNothing);
      expect(find.widgetWithText(TextButton, 'Clear'), findsNothing);
      final earDate = find.byKey(const ValueKey(EntryChangeField.earNumber));
      expect(earDate, findsNothing);
      final showDate = find.widgetWithText(ExpansionTile, 'Show Date');
      final showDateTile = tester.widget<ExpansionTile>(showDate);
      expect(showDateTile.collapsedTextColor, AppColors.text);
      expect(showDateTile.collapsedIconColor, AppColors.secondaryButton);
      final savedShowDates = find.text(
        'Start · ${show['start_date']}\nEnd · ${show['end_date']}',
      );
      String savedTime(String key) =>
          (show[key] as String).substring(0, 16).replaceFirst('T', ' ');
      final savedEntryWindow = find.text(
        'Opens · ${savedTime('entry_open_at')}\n'
        'Closes · ${savedTime('entry_close_at')}',
      );
      expect(savedShowDates, findsOneWidget);
      expect(tester.widget<Text>(savedShowDates).style?.color, AppColors.muted);
      expect(savedEntryWindow, findsOneWidget);
      expect(find.text('All fields use entry close.'), findsOneWidget);
      await toggleSection('Show Date');
      expect(savedShowDates, findsNothing);
      expect(
        find.descendant(of: showDate, matching: find.text('Pick')),
        findsNWidgets(2),
      );
      await toggleSection('Show Date');
      expect(
        find.descendant(of: showDate, matching: find.text('Pick')),
        findsNothing,
      );
      await toggleSection('Entry Window');
      final clearClose = find.widgetWithText(TextButton, 'Clear').last;
      await tester.ensureVisible(clearClose);
      await _render(tester);
      await tester.tap(clearClose.hitTestable());
      await _render(tester);
      expect(find.text('Entry close: (not set)'), findsOneWidget);
      await toggleSection('Entry Window');
      expect(find.text('Entry close: (not set)'), findsNothing);
      expect(savedEntryWindow, findsOneWidget);
      await toggleSection('Entry Window');
      expect(find.text('Entry close: (not set)'), findsOneWidget);
      await toggleSection('Change Deadlines');
      await tester.ensureVisible(earDate);
      await _render(tester);
      await tester.tap(earDate.hitTestable());
      await _render(tester);
      final picker = tester.element(find.byType(DatePickerDialog));
      await tester.tap(
        find.byTooltip(
          MaterialLocalizations.of(picker).inputDateModeButtonLabel,
        ),
      );
      await _render(tester);
      await tester.enterText(find.byType(TextFormField), '02/03/2030');
      await tester.tap(find.widgetWithText(TextButton, 'OK'));
      await _render(tester);
      final timePicker = tester.element(find.byType(TimePickerDialog));
      await tester.tap(
        find.byTooltip(
          MaterialLocalizations.of(timePicker).inputTimeModeButtonLabel,
        ),
      );
      await _render(tester);
      final cutoffInputs = find.descendant(
        of: find.byType(TimePickerDialog),
        matching: find.byType(TextFormField),
      );
      await tester.enterText(cutoffInputs.first, '8');
      await tester.enterText(cutoffInputs.last, '15');
      await tester.tap(find.widgetWithText(TextButton, 'OK'));
      await _render(tester);
      await tester.binding.handlePopRoute();
      await _render(tester);
      expect(setupCard('Breed Settings'), findsOneWidget);
      await openSetupCard('Publication & Awards');
      expect(published, findsNothing);
      expect(find.text('Entry Window'), findsNothing);
      expect(find.text('Change Deadlines'), findsNothing);
      expect(saveButton.hitTestable(), findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, 'Setup'));
      await _render(tester);
      expect(setupCard('Breed Settings'), findsOneWidget);
      await openSetupCard('Dates & Deadlines');
      if (find.text('Entry close: (not set)').evaluate().isEmpty) {
        await toggleSection('Entry Window');
      }
      expect(find.text('Entry close: (not set)'), findsOneWidget);
      await backToSetup();
      await openSetupCard('Show Details');
      expect(
        tester.widget<TextField>(nameField).controller?.text,
        'Updated show name',
      );
      await tester.enterText(nameField, '');
      await backToSetup();
      await openSetupCard('Publication & Awards');
      await tester.tap(saveButton);
      await _render(tester);
      expect(find.text('Show name is required.'), findsOneWidget);
      expect(nameField, findsOneWidget);
      expect(find.text('Published'), findsNothing);
      await tester.enterText(nameField, showName);
      await _render(tester);
      // The cleared deadline remains pending after the name is restored.
      expect(saveButton, findsOneWidget);
      showUpdates.clear();
      failShowUpdate = true;
      try {
        await tester.tap(saveButton);
        await _render(tester);
      } finally {
        failShowUpdate = false;
      }
      expect(find.textContaining('Save failed:'), findsOneWidget);
      expect(saveButton, findsOneWidget);
      await tester.tap(saveButton);
      await _render(tester);
      expect(find.text('Saved.'), findsOneWidget);
      expect(saveButton, findsNothing);
      expect(showUpdates, hasLength(2));
      expect(showUpdates.last.containsKey('is_national_show'), isFalse);
      expect(showUpdates.last.containsKey('national_show_section_id'), isFalse);
      expect(showUpdates.last['entry_close_at'], isNull);
      expect(showUpdates.last['entry_change_tattoo_through'], '2030-02-03');
      expect(showUpdates.last['entry_change_tattoo_time'], '20:15:00');
      expect(showUpdates.last['entry_change_breed_through'], isNull);
      expect(showUpdates.last['entry_change_breed_time'], isNull);
      await backToSetup();
      await openSetupCard('Dates & Deadlines');
      await toggleSection('Entry Window');
      expect(find.textContaining('Closes · (not set)'), findsOneWidget);
      await toggleSection('Change Deadlines');
      expect(find.textContaining('Ear Number · 2030-02-03'), findsOneWidget);
      expect(
        find.textContaining('Other fields use entry close.'),
        findsOneWidget,
      );
      await backToSetup();
      await openSetupCard('Publication & Awards');
      await toggleSection('Publication & Awards');
      await tester.tap(published);
      await _render(tester);
      expect(find.text('Show unpublished.'), findsOneWidget);
      expect(saveButton, findsNothing);
      expect(showUpdates.last, {'is_published': false});
      await tester.tap(find.widgetWithText(TextButton, 'Entries & Check-In'));
      await _render(tester);
      expect(saveButton, findsNothing);
      await tester.tap(find.text('Check-In Dashboard'));
      await _render(tester);
      final checkin = find.byType(ShowCheckinDashboardScreen);
      expect(checkin, findsOneWidget);
      expect(
        find.widgetWithText(ShowNavigationCard, 'Complete Check-In'),
        findsOneWidget,
      );
      expect(
        find.widgetWithText(ShowNavigationCard, 'Record Payment'),
        findsOneWidget,
      );
      expect(
        Theme.of(tester.element(checkin)).appBarTheme.shape,
        AppTheme.workspaceHeaderDivider,
      );
      expect(tester.takeException(), isNull);
      await _close(tester);
    },
  );

  testWidgets(
    'a Contests Chair can open Manage Contests and Contest Settings',
    (tester) async {
      contestsOnly = true;
      addTearDown(() {
        contestsOnly = false;
        show['contests_enabled'] = true;
      });
      await _signIn(secretary);
      requests.clear();
      await _open(
        tester,
        const EditShowSettingsScreen(showId: showId),
        phase: ShowLayoutRollout.launched,
      );
      expect(find.text('Contest Settings'), findsOneWidget);
      expect(find.text('Manage Contests'), findsOneWidget);
      expect(find.text('Post-Show Operations'), findsOneWidget);
      expect(find.text('Results Entry'), findsNothing);
      expect(find.text('Show Add-Ons'), findsNothing);
      expect(find.text('Role Assignments'), findsNothing);
      await tester.tap(find.text('Manage Contests'));
      await _render(tester);
      expect(find.text('All contests'), findsOneWidget);
      expect(
        requests.any((uri) => uri.path.endsWith('/get_show_addons')),
        isTrue,
      );
      await tester.pageBack();
      await _render(tester);
      await tester.tap(find.text('Contest Settings'));
      await _render(tester);
      expect(find.text('Add Contest'), findsOneWidget);
      final toggle = find.widgetWithText(SwitchListTile, 'Enable contests');
      expect(tester.widget<SwitchListTile>(toggle).value, isTrue);
      await tester.tap(toggle);
      await _render(tester);
      await tester.pageBack();
      await _render(tester);
      expect(find.text('Manage Contests'), findsNothing);
      await tester.tap(find.text('Contest Settings'));
      await _render(tester);
      expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
      await tester.tap(toggle);
      await _render(tester);
      await tester.pageBack();
      await _render(tester);
      expect(find.text('Manage Contests'), findsOneWidget);
      expect(
        requests.any((uri) => uri.path.endsWith('/get_hosting_clubs_for_user')),
        isFalse,
      );
      await _close(tester);
    },
  );

  testWidgets('a secretary without contests still has Show Add-Ons', (
    tester,
  ) async {
    secretaryWithoutContests = true;
    addTearDown(() => secretaryWithoutContests = false);
    await _signIn(secretary);
    await _open(
      tester,
      const EditShowSettingsScreen(showId: showId),
      phase: ShowLayoutRollout.launched,
    );
    await tester.tap(find.widgetWithText(TextButton, 'Setup'));
    await _render(tester);
    expect(find.text('Show Add-Ons'), findsOneWidget);
    expect(find.text('Judge Recommendations'), findsNothing);
    expect(find.text('Role Assignments'), findsOneWidget);
    expect(find.text('Contest Settings'), findsNothing);
    await tester.tap(find.widgetWithText(TextButton, 'Judging'));
    await _render(tester);
    expect(find.text('Manage Contests'), findsNothing);
    await _close(tester);
  });

  testWidgets('the permitted show can edit the checkout question on a phone', (
    tester,
  ) async {
    judgeRecommendationsAllowed = true;
    addTearDown(() {
      judgeRecommendationsAllowed = false;
      checkoutQuestion = 'Who should judge in 2028?';
    });
    await _signIn(secretary);
    await _open(
      tester,
      const EditShowSettingsScreen(showId: showId),
      phase: ShowLayoutRollout.launched,
    );
    await tester.tap(find.widgetWithText(TextButton, 'Setup'));
    await _render(tester);

    final tool = find.widgetWithText(ListTile, 'Judge Recommendations');
    expect(tool, findsOneWidget);
    await tester.ensureVisible(tool);
    await tester.tap(tool.hitTestable());
    await _render(tester);
    final question = find.widgetWithText(TextFormField, 'Checkout question');
    final save = find.widgetWithText(FilledButton, 'Save settings');
    expect(
      tester.widget<TextFormField>(question).controller!.text,
      checkoutQuestion,
    );

    await tester.enterText(question, '');
    await tester.ensureVisible(save);
    await tester.tap(save);
    await _render(tester);
    expect(find.text('Enter a checkout question.'), findsOneWidget);

    const editedQuestion = 'Which judges would you invite to the convention?';
    await tester.enterText(question, editedQuestion);
    await tester.ensureVisible(save);
    await tester.tap(save);
    await _render(tester);
    expect(checkoutQuestion, editedQuestion);
    expect(
      tester.widget<TextFormField>(question).controller!.text,
      editedQuestion,
    );
    expect(tester.takeException(), isNull);
    await _close(tester);
  });

  testWidgets(
    'classic Post-Show Operations places Manage Contests below Results Entry',
    (tester) async {
      addTearDown(() => show['contests_enabled'] = true);
      await _signIn(superAdmin);
      await _open(
        tester,
        const EditShowSettingsScreen(showId: showId),
        phase: ShowLayoutRollout.classic,
      );
      final manage = find.text('Manage Contests');
      await tester.ensureVisible(manage);
      await _render(tester);
      expect(find.text('Post-Show Operations'), findsOneWidget);
      expect(
        tester.getTopLeft(manage).dy,
        greaterThan(tester.getTopLeft(find.text('Results Entry')).dy),
      );
      show['contests_enabled'] = false;
      await tester.tap(find.byTooltip('Reload'));
      await _render(tester);
      expect(manage, findsNothing);
      expect(find.text('Results Entry'), findsOneWidget);
      await _close(tester);
    },
  );

  testWidgets('Show Sections saves multiple national selections', (
    tester,
  ) async {
    mixedNationalSections = true;
    show.addAll({
      'is_national_show': true,
      'national_show_section_id': 'section-A',
    });
    addTearDown(() {
      show['is_national_show'] = false;
      show['is_locked'] = false;
      show.remove('national_show_section_id');
      show.remove('national_show_section_ids');
      mixedNationalSections = false;
      sectionWrites.clear();
    });
    await _signIn(superAdmin);
    await _open(
      tester,
      const EditShowSettingsScreen(showId: showId),
      phase: ShowLayoutRollout.launched,
    );
    await tester.tap(find.widgetWithText(TextButton, 'Setup'));
    await _render(tester);

    final dialog = find.byType(Dialog);
    Future<void> openSections() async {
      final link = find.widgetWithText(ListTile, 'Show Sections');
      await tester.ensureVisible(link);
      await tester.tap(link.hitTestable());
      await _render(tester);
      expect(dialog, findsOneWidget);
    }

    Finder section(String id) => find.byKey(ValueKey(id));
    Finder toggle(Finder card, String label) => find.descendant(
      of: card,
      matching: find.widgetWithText(SwitchListTile, label),
    );
    Future<void> reveal(Finder target) async {
      final list = find.descendant(of: dialog, matching: find.byType(ListView));
      final scrolling = find
          .descendant(of: list, matching: find.byType(Scrollable))
          .first;
      await tester.scrollUntilVisible(target, 125, scrollable: scrolling);
      await _render(tester);
    }

    final nationalA = toggle(section('section-A'), 'Make National Show');
    final nationalB = toggle(section('section-B'), 'Make National Show');
    final enabledA = toggle(section('section-A'), 'Enabled');
    final enabledB = toggle(section('section-B'), 'Enabled');
    final meatA = toggle(section('section-A'), 'Allow Meat Classes');
    final save = find.widgetWithText(FilledButton, 'Save');
    await openSections();
    await reveal(nationalA);

    expect(tester.widget<SwitchListTile>(nationalA).value, isTrue);
    expect(
      tester.getTopLeft(enabledA).dy,
      lessThan(tester.getTopLeft(meatA).dy),
    );
    expect(
      tester.getTopLeft(meatA).dy,
      lessThan(tester.getTopLeft(nationalA).dy),
    );
    expect(nationalA.hitTestable(), findsOneWidget);
    final card = tester.widget<Container>(section('section-A'));
    final surface = (card.decoration! as BoxDecoration).color!;
    for (final label in [
      'Make National Show',
      'Applies national reporting rules to this section.',
    ]) {
      final text = find.descendant(of: nationalA, matching: find.text(label));
      expect(text, findsOneWidget);
      final richText = find.descendant(
        of: text,
        matching: find.byType(RichText),
      );
      expect(richText, findsOneWidget);
      final renderedText = tester.widget<RichText>(richText);
      final foreground = renderedText.text.style!.color!;
      expect(
        (surface.computeLuminance() + .05) /
            (foreground.computeLuminance() + .05),
        greaterThanOrEqualTo(4.5),
      );
    }

    await reveal(nationalB);
    await tester.tap(nationalB);
    await _render(tester);
    expect(tester.widget<SwitchListTile>(nationalB).value, isTrue);
    await tester.tap(find.widgetWithText(OutlinedButton, 'Close'));
    await _render(tester);
    expect(show['national_show_section_id'], 'section-A');

    await openSections();
    await reveal(nationalB);
    await tester.tap(nationalB);
    await _render(tester);
    await tester.tap(save);
    await _render(tester);
    expect(dialog, findsNothing);
    expect(showUpdates.last, {
      'is_national_show': true,
      'national_show_section_id': 'section-A',
      'national_show_section_ids': ['section-A', 'section-B'],
    });

    await openSections();
    await reveal(nationalA);
    expect(tester.widget<SwitchListTile>(nationalA).value, isTrue);
    await reveal(enabledB);
    expect(tester.widget<SwitchListTile>(nationalB).value, isTrue);
    await tester.tap(enabledB);
    await _render(tester);
    expect(tester.widget<SwitchListTile>(nationalB).value, isFalse);
    expect(tester.widget<SwitchListTile>(nationalB).onChanged, isNull);
    await tester.tap(save);
    await _render(tester);
    expect(showUpdates.last, {
      'is_national_show': true,
      'national_show_section_id': 'section-A',
      'national_show_section_ids': ['section-A'],
    });

    await openSections();
    await tester.tap(find.text('Add Youth'));
    await _render(tester);
    final newNational = toggle(
      find.byWidgetPredicate(
        (widget) => widget is Container && widget.key is ObjectKey,
      ),
      'Make National Show',
    );
    await reveal(newNational);
    await tester.tap(newNational);
    await _render(tester);
    sectionWrites.clear();
    await tester.tap(save);
    await _render(tester);
    expect(sectionWrites, ['PATCH', 'PATCH', 'PATCH', 'POST', 'national']);
    expect(show['national_show_section_ids'], ['section-A', 'new-section']);
    expect(dialog, findsNothing);

    show['national_show_section_id'] = null;
    show.remove('national_show_section_ids');
    await openSections();
    expect(
      find.textContaining('National reporting applies to all sections'),
      findsOneWidget,
    );
    sectionWrites.clear();
    await tester.tap(save);
    await _render(tester);
    expect(show['is_national_show'], isTrue);
    expect(sectionWrites, ['PATCH', 'PATCH', 'PATCH']);

    show['is_locked'] = true;
    await openSections();
    await reveal(nationalA);
    expect(tester.widget<SwitchListTile>(nationalA).onChanged, isNull);
    expect(tester.widget<FilledButton>(save).onPressed, isNull);
    expect(tester.takeException(), isNull);
    await _close(tester);
  });

  testWidgets('Create Show saves Open and Youth as national sections', (
    tester,
  ) async {
    creatingNationalShow = true;
    addTearDown(() {
      creatingNationalShow = false;
      showUpdates.clear();
      sectionWrites.clear();
    });
    await _signIn(superAdmin);
    await _open(tester, const CreateShowScreen());

    Future<void> tapVisible(Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await _render(tester);
    }

    await tester.enterText(
      find.widgetWithText(TextField, 'Show name (required)'),
      'National Fixture',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Location (required)'),
      'Lebanon, IN',
    );
    final youthCount = find.widgetWithText(
      DropdownButtonFormField<int>,
      'Youth shows',
    );
    await tapVisible(youthCount);
    await tapVisible(find.text('2 (Youth A, B)').last);

    await tapVisible(find.widgetWithText(SwitchListTile, 'National Show'));
    final create = find.widgetWithText(FilledButton, 'Create');
    await tapVisible(create);
    final validation = find.text('Select at least one national show section.');
    expect(validation, findsOneWidget);
    final messageBox = tester.widget<Container>(
      find.ancestor(of: validation, matching: find.byType(Container)).first,
    );
    final message = tester.widget<Text>(validation);
    final background = (messageBox.decoration! as BoxDecoration).color!;
    expect(
      (background.computeLuminance() + .05) /
          (message.style!.color!.computeLuminance() + .05),
      greaterThanOrEqualTo(4.5),
    );
    final openA = find.widgetWithText(CheckboxListTile, 'Open A');
    final youthA = find.widgetWithText(CheckboxListTile, 'Youth A');
    final youthB = find.widgetWithText(CheckboxListTile, 'Youth B');
    await tapVisible(openA);
    await tapVisible(youthA);
    await tapVisible(youthB);
    final optionLabel = tester.widget<RichText>(
      find
          .descendant(of: find.text('Youth B'), matching: find.byType(RichText))
          .first,
    );
    expect(
      (Colors.white.computeLuminance() + .05) /
          (optionLabel.text.style!.color!.computeLuminance() + .05),
      greaterThanOrEqualTo(4.5),
    );
    expect(tester.widget<CheckboxListTile>(openA).value, isTrue);
    expect(tester.widget<CheckboxListTile>(youthA).value, isTrue);
    expect(tester.widget<CheckboxListTile>(youthB).value, isTrue);

    await tapVisible(youthCount);
    await tapVisible(find.text('1 (Youth A)').last);
    expect(tester.widget<CheckboxListTile>(openA).value, isTrue);
    expect(tester.widget<CheckboxListTile>(youthA).value, isTrue);
    expect(youthB, findsNothing);
    await tapVisible(create);
    expect(showUpdates.last, {
      'is_national_show': true,
      'national_show_section_id': 'created-open-A',
      'national_show_section_ids': ['created-open-A', 'created-youth-A'],
    });
    expect(tester.takeException(), isNull);
    await _close(tester);
  });

  testWidgets('Fees status follows saved prices and online readiness', (
    tester,
  ) async {
    addTearDown(() {
      feeSetupRows.clear();
      feeSetupPayment.clear();
      feeSetupCheckout = null;
      show.remove('online_payment_fee_mode');
    });
    feeSetupRows.addAll([
      {
        'section_id': 'section-A',
        'fee_per_entry': 4,
        'fur_fee': 0,
        'updated_at': feeSetupCreatedAt,
      },
      {
        'section_id': 'section-B',
        'fee_per_entry': 0,
        'fur_fee': 0,
        'updated_at': feeSetupCreatedAt,
      },
    ]);
    await _signIn(superAdmin);
    await _open(
      tester,
      const EditShowSettingsScreen(
        showId: showId,
        restore: RefreshLocation(
          RefreshPage.showSettings,
          showId: showId,
          section: 'finances',
        ),
      ),
      phase: ShowLayoutRollout.launched,
    );

    final fees = find.widgetWithText(ListTile, 'Fees & Payment Setup');
    final complete = find.descendant(
      of: fees,
      matching: find.text('Setup complete'),
    );
    Finder detail(String text) =>
        find.descendant(of: fees, matching: find.text(text));

    Future<void> refreshAfterDialog(VoidCallback update) async {
      await tester.ensureVisible(fees);
      await tester.tap(fees);
      await _render(tester);
      expect(find.text('Show Fees & Payments — $showName'), findsOneWidget);
      update();
      await tester.tap(find.byTooltip('Close show fees and payments'));
      await _render(tester);
    }

    expect(
      find.text('Save entry prices for each enabled section.'),
      findsOneWidget,
    );
    expect(complete, findsNothing);

    await refreshAfterDialog(() {
      // The club saved an intentionally free Youth section.
      feeSetupRows.last['updated_at'] = '2026-01-02T00:00:00Z';
    });
    expect(find.text('Save how exhibitors will pay.'), findsOneWidget);
    expect(complete, findsNothing);

    await refreshAfterDialog(() {
      feeSetupPayment.addAll({
        'payment_mode': 'pay_day_of_show',
        'updated_by': superAdmin,
      });
    });
    expect(complete, findsOneWidget);
    expect(detail('Payment timing: Pay at Show'), findsOneWidget);
    expect(detail('Online fee: Club absorbs'), findsOneWidget);
    expect(detail('Linked processor: None ready'), findsOneWidget);
    final check = find.descendant(
      of: fees,
      matching: find.byIcon(Icons.check_circle),
    );
    expect(check, findsOneWidget);
    expect(IconTheme.of(tester.element(check)).color, AppColors.success);
    final completionStyle = tester.widget<Text>(complete).style!;
    expect(
      (AppColors.surface.computeLuminance() + .05) /
          (completionStyle.color!.computeLuminance() + .05),
      greaterThanOrEqualTo(4.5),
    );
    final detailColor = tester
        .widget<Text>(detail('Payment timing: Pay at Show'))
        .style!
        .color!;
    expect(
      (AppColors.surface.computeLuminance() + .05) /
          (detailColor.computeLuminance() + .05),
      greaterThanOrEqualTo(4.5),
    );

    Map<String, dynamic> onlineCheckout({required bool ready}) => {
      'payment_timing_mode': 'online_or_at_show',
      'allow_online': true,
      'allow_at_show': true,
      'default_online_provider': 'square',
      'providers': [
        {'provider': 'square', 'enabled': true, 'ready': ready},
        {'provider': 'stripe', 'enabled': true, 'ready': true},
      ],
    };

    await refreshAfterDialog(() {
      feeSetupPayment['payment_mode'] = 'online_or_day_of_show';
      feeSetupCheckout = onlineCheckout(ready: false);
    });
    expect(
      find.text('Set up the default online payment processor.'),
      findsOneWidget,
    );
    expect(complete, findsNothing);
    expect(detail('Linked processor: Stripe'), findsNothing);

    await refreshAfterDialog(() {
      show['online_payment_fee_mode'] = 'pass_to_exhibitor';
      feeSetupCheckout = onlineCheckout(ready: true);
    });
    expect(complete, findsOneWidget);
    expect(
      detail('Payment timing: Both (Pay at Show or Pay Online)'),
      findsOneWidget,
    );
    expect(detail('Online fee: Passed to exhibitors'), findsOneWidget);
    expect(
      detail('Linked processor: Square (default), Stripe'),
      findsOneWidget,
    );

    await refreshAfterDialog(() {
      feeSetupPayment['payment_mode'] = 'pay_online';
      feeSetupCheckout = {
        'payment_timing_mode': 'online_only',
        'allow_online': true,
        'default_online_provider': 'paypal',
        'providers': [
          {'provider': 'paypal', 'enabled': true, 'ready': true},
        ],
      };
    });
    expect(complete, findsOneWidget);
    expect(detail('Payment timing: Pay Online'), findsOneWidget);
    expect(detail('Linked processor: PayPal'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _close(tester);

    feeSetupPayment['payment_mode'] = 'pay_day_of_show';
    feeSetupCheckout!['payment_timing_mode'] = 'pay_at_show_only';
    feeSetupCheckout!['allow_online'] = false;
    feeSetupCheckout!['allow_at_show'] = true;
    await _open(
      tester,
      const EditShowSettingsScreen(showId: showId),
      phase: ShowLayoutRollout.classic,
    );
    final classicFees = find.widgetWithText(ListTile, 'Show Fees & Payments');
    await tester.ensureVisible(classicFees);
    expect(
      find.descendant(of: classicFees, matching: find.text('Setup complete')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: classicFees,
        matching: find.text('Linked processor: PayPal'),
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    await _close(tester);
  });

  testWidgets('preview ignores a stored preference for an ordinary secretary', (
    tester,
  ) async {
    await _signIn(secretary);
    final preferences = await SharedPreferences.getInstance();
    await preferences.setBool('updated_show_layout.$secretary', true);
    await _open(tester, const AccountSettingsScreen());
    expect(find.text('Use updated layout'), findsNothing);
    await _close(tester);
    await _open(
      tester,
      const EditShowSettingsScreen(showId: showId),
      size: const Size(1200, 900),
    );
    expect(find.text('Basic Show Info'), findsOneWidget);
    expect(find.byKey(const ValueKey('show-setup-tabs')), findsNothing);
    expect(find.text('Overview'), findsNothing);
    await _close(tester);
  });

  testWidgets('public opt-in and launch keep the secretary permission gates', (
    tester,
  ) async {
    await _signIn(secretary);
    final preferences = await SharedPreferences.getInstance();
    await preferences.remove('updated_show_layout.$secretary');
    await _open(
      tester,
      const AccountSettingsScreen(),
      phase: ShowLayoutRollout.optIn,
    );
    final layoutSwitch = find.widgetWithText(
      SwitchListTile,
      'Use updated layout',
    );
    expect(tester.widget<SwitchListTile>(layoutSwitch).value, isFalse);
    await tester.tap(layoutSwitch);
    await _render(tester);
    expect(tester.widget<SwitchListTile>(layoutSwitch).value, isTrue);
    SupportImpersonationSession.start(
      const SupportImpersonatedUser(
        userId: superAdmin,
        email: 'support-target@example.invalid',
        displayName: 'Support Target',
        exhibitorName: '',
      ),
    );
    await _render(tester);
    expect(find.text('Use updated layout'), findsNothing);
    SupportImpersonationSession.stop();
    await _render(tester);
    expect(tester.widget<SwitchListTile>(layoutSwitch).value, isTrue);
    await _close(tester);

    await _open(
      tester,
      const EditShowSettingsScreen(showId: showId),
      phase: ShowLayoutRollout.optIn,
      size: const Size(1200, 900),
    );
    expect(find.text('Overview'), findsOneWidget);
    expect(find.text('Reports & Closeout'), findsNothing);
    await tester.tap(find.text('Judging'));
    await _render(tester);
    expect(find.text('Control Sheets'), findsOneWidget);
    expect(find.text('Results Entry'), findsNothing);
    expect(tester.takeException(), isNull);
    await _close(tester);

    await preferences.remove('updated_show_layout.$secretary');
    await _open(
      tester,
      const AccountSettingsScreen(),
      phase: ShowLayoutRollout.launched,
    );
    expect(find.text('Use updated layout'), findsNothing);
    final scope = ShowLayoutScope.of(
      tester.element(find.byType(AccountSettingsScreen)),
    )!;
    expect(scope.updated, isTrue);
    await _close(tester);
  });
}
