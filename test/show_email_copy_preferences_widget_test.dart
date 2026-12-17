@TestOn('browser')
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ringmaster_show/screens/admin/admin_print_packs_screen.dart';
import 'package:ringmaster_show/screens/admin/show_closeout_v2_preview.dart';
import 'package:ringmaster_show/screens/create_show_screen.dart';
import 'package:ringmaster_show/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  const secretaryEmail = 'secretary@example.test';
  const roleSecretaryEmail = 'assigned-secretary@example.test';
  const reportCopies = 'Please copy me when sending reports';
  const checkInCopies = 'Please copy me when emailing check-in sheets';
  final preferences = <String, String?>{};
  var automaticCheckIn = true;
  String? showSecretaryEmail;
  String? arbaSecretaryEmail;
  String? assignedSecretaryEmail;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://fixture.invalid',
      publishableKey: 'test',
      authOptions: const FlutterAuthClientOptions(
        autoRefreshToken: false,
        detectSessionInUri: false,
        localStorage: EmptyLocalStorage(),
      ),
      httpClient: MockClient((request) async {
        final path = request.url.pathSegments.last;
        Object? data = [];
        if (path == 'show_email_copy_preferences') {
          if (request.method == 'POST') {
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            expect(body['show_id'], 'fixture-show');
            preferences[body['kind'] as String] = body['email'] as String?;
          } else {
            final kind = request.url.queryParameters['kind']!.substring(3);
            if (preferences.containsKey(kind)) {
              data = [
                {'email': preferences[kind]},
              ];
            }
          }
        } else if (path == 'shows') {
          if (request.method == 'PATCH') {
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            automaticCheckIn = body['auto_email_checkin_sheets'] == true;
          } else {
            data = [
              {
                'id': 'fixture-show',
                'secretary_email': showSecretaryEmail,
                'entry_close_at': '2027-01-01T18:00:00Z',
                'auto_email_checkin_sheets': automaticCheckIn,
              },
            ];
          }
        } else if (path == 'show_arba_report_details') {
          data = [
            {'secretary_email': arbaSecretaryEmail},
          ];
        } else if (path == 'show_role_contact_defaults') {
          data = [
            {'secretary_email': assignedSecretaryEmail},
          ];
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

  tearDownAll(() => Supabase.instance.dispose());

  setUp(() {
    preferences.clear();
    automaticCheckIn = true;
    showSecretaryEmail = secretaryEmail;
    arbaSecretaryEmail = null;
    assignedSecretaryEmail = null;
    SharedPreferences.setMockInitialValues({});
  });

  Future<void> open(WidgetTester tester, Widget page) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(theme: AppTheme.lightTheme, home: page),
    );
    await tester.pumpAndSettle();
  }

  Future<void> makeVisible(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
  }

  final copyEmail = find.widgetWithText(TextFormField, 'Email for copies');
  final save = find.widgetWithText(OutlinedButton, 'Save copy preference');

  testWidgets('Step 6 prefills the ARBA email from Step 1 and saves edits', (
    tester,
  ) async {
    showSecretaryEmail = '  ';
    arbaSecretaryEmail = secretaryEmail;
    assignedSecretaryEmail = roleSecretaryEmail;
    preferences['checkin_sheets'] = 'checkin@example.test';
    await open(
      tester,
      const ShowCloseoutV2PreviewPage(
        showId: 'fixture-show',
        showName: 'Fixture Show',
        canFinalizeShow: true,
      ),
    );
    expect(find.text(secretaryEmail), findsOneWidget);
    await tester.tap(find.text('Send Results'));
    await tester.pumpAndSettle();
    final toggle = find.widgetWithText(SwitchListTile, reportCopies);
    await makeVisible(tester, toggle);
    expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
    expect(copyEmail, findsNothing);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    await makeVisible(tester, copyEmail);
    expect(find.text(secretaryEmail), findsOneWidget);

    await tester.enterText(copyEmail, 'invalid');
    await tester.pumpAndSettle();
    expect(find.text('Enter one valid email address.'), findsOneWidget);
    expect(tester.widget<OutlinedButton>(save).onPressed, isNull);
    final fieldContext = tester.element(copyEmail);
    final inputTheme = Theme.of(fieldContext).inputDecorationTheme;
    final background = inputTheme.fillColor!;
    for (final foreground in [
      Theme.of(fieldContext).textTheme.bodyLarge!.color!,
      inputTheme.errorStyle?.color ?? Theme.of(fieldContext).colorScheme.error,
    ]) {
      final contrast =
          (background.computeLuminance() + 0.05) /
          (foreground.computeLuminance() + 0.05);
      expect(contrast, greaterThanOrEqualTo(4.5));
    }
    await tester.enterText(copyEmail, 'archive@example.test');
    await tester.pumpAndSettle();
    await makeVisible(tester, save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(preferences['closeout_reports'], 'archive@example.test');
    expect(preferences['checkin_sheets'], 'checkin@example.test');

    await makeVisible(tester, toggle);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    await makeVisible(tester, save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(copyEmail, findsNothing);
    expect(preferences['closeout_reports'], isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'Step 6 keeps an override and prefills the role email on re-enable',
    (tester) async {
      showSecretaryEmail = null;
      assignedSecretaryEmail = roleSecretaryEmail;
      preferences['closeout_reports'] = 'archive@example.test';
      await open(
        tester,
        const ShowCloseoutV2PreviewPage(
          showId: 'fixture-show',
          showName: 'Fixture Show',
          canFinalizeShow: true,
        ),
      );
      expect(find.text(roleSecretaryEmail), findsOneWidget);
      await tester.tap(find.text('Send Results'));
      await tester.pumpAndSettle();
      final toggle = find.widgetWithText(SwitchListTile, reportCopies);
      await makeVisible(tester, copyEmail);
      expect(find.text('archive@example.test'), findsOneWidget);
      await makeVisible(tester, toggle);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(copyEmail, findsNothing);
      await makeVisible(tester, toggle);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      await makeVisible(tester, copyEmail);
      expect(find.text(roleSecretaryEmail), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('Print Packs offers copies when automatic email is enabled', (
    tester,
  ) async {
    automaticCheckIn = false;
    await open(
      tester,
      const AdminPrintPacksScreen(
        showId: 'fixture-show',
        showName: 'Fixture Show',
      ),
    );
    final automatic = find.widgetWithText(
      SwitchListTile,
      'Automatically email check-in sheets when entries close',
    );
    await tester.scrollUntilVisible(
      automatic,
      350,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.text(checkInCopies), findsNothing);
    await tester.tap(automatic);
    await tester.pumpAndSettle();
    final toggle = find.widgetWithText(SwitchListTile, checkInCopies);
    await makeVisible(tester, toggle);
    expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    await makeVisible(tester, copyEmail);
    expect(find.text(secretaryEmail), findsOneWidget);
    await tester.enterText(copyEmail, 'checkin@example.test');
    await tester.pumpAndSettle();
    await makeVisible(tester, save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(preferences['checkin_sheets'], 'checkin@example.test');
    expect(preferences.containsKey('closeout_reports'), isFalse);
  });

  testWidgets('Show Startup reveals the copy address only on opt-in', (
    tester,
  ) async {
    await open(tester, const CreateShowScreen());
    final automatic = find.widgetWithText(
      SwitchListTile,
      'Automatically email check-in sheets when entries close?',
    );
    await tester.scrollUntilVisible(
      automatic,
      320,
      scrollable: find.byType(Scrollable).first,
    );
    expect(tester.widget<SwitchListTile>(automatic).onChanged, isNull);
    final deadlineCard = find
        .ancestor(of: automatic, matching: find.byType(Container))
        .first;
    final pick = find.descendant(
      of: deadlineCard,
      matching: find.widgetWithText(TextButton, 'Pick'),
    );
    await makeVisible(tester, pick);
    await tester.tap(pick);
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    await makeVisible(tester, automatic);
    await tester.tap(automatic);
    await tester.pumpAndSettle();
    final toggle = find.widgetWithText(SwitchListTile, checkInCopies);
    await makeVisible(tester, toggle);
    expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    await makeVisible(tester, copyEmail);
    expect(copyEmail, findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(minutes: 5));
  });
}
