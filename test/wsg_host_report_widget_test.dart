@TestOn('browser')
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ringmaster_show/screens/admin/show_closeout_v2_preview.dart';
import 'package:ringmaster_show/screens/show_addon_registrations_screen.dart';
import 'package:ringmaster_show/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  final tracking = <String, dynamic>{
    'offering_id': 'wsg',
    'name': 'Wool, Skein & Garment',
    'published_at': '2026-12-02T16:00:00Z',
    'sanction_status': 'unsanctioned',
    'due_date': '2027-01-01',
    'auto_send': false,
    'directory_email': 'directory@example.test',
    'recipient_email': 'directory@example.test',
  };
  Map<String, dynamic>? saved;
  Map<String, dynamic>? sent;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'https://fixture.invalid',
      anonKey: 'fixture',
      authOptions: const FlutterAuthClientOptions(
        autoRefreshToken: false,
        detectSessionInUri: false,
        localStorage: EmptyLocalStorage(),
      ),
      httpClient: MockClient((request) async {
        Object? payload;
        switch (request.url.pathSegments.last) {
          case 'get_show_addon_registrations':
          case 'show_report_artifacts':
          case 'show_sections':
            payload = [];
          case 'get_show_addons':
            payload = {
              'can_manage_contests': true,
              'items': [
                {
                  'id': 'wsg',
                  'kind': 'contest',
                  'name': 'Wool, Skein & Garment',
                  'results_published_at': tracking['published_at'],
                  'contest_config': {'report_format': 'narbc_wsg'},
                },
              ],
            };
          case 'get_wsg_host_reports':
            payload = [tracking];
          case 'update_wsg_host_report':
            saved = jsonDecode(request.body) as Map<String, dynamic>;
            if (saved!['p_record_sent'] == true) {
              tracking['sent_at'] = '2026-12-05T12:00:00Z';
            } else {
              tracking.addAll({
                'sanction_status': saved!['p_status'],
                'recipient_email': saved!['p_email'] == ''
                    ? tracking['directory_email']
                    : saved!['p_email'],
                'recipient_override': saved!['p_email'],
                'auto_send': saved!['p_auto_send'],
              });
            }
          case 'wsg-host-report':
            sent = jsonDecode(request.body) as Map<String, dynamic>;
            payload = {'sent': true};
        }
        return http.Response(
          jsonEncode(payload),
          200,
          request: request,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
  });
  tearDownAll(() => Supabase.instance.dispose());

  testWidgets('tracks sanction, due date, and sent status in Manage Contests', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 980);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    Future<void> tapVisible(Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: const ShowAddonRegistrationsScreen(
          showId: 'show',
          showName: 'Sample show',
          kind: 'contest',
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tapVisible(
      find.widgetWithText(DropdownButtonFormField<String>, 'Contest'),
    );
    await tapVisible(find.text('Wool, Skein & Garment').last);
    expect(find.text('NARBC Host Report'), findsOneWidget);
    expect(find.text('Due Jan 1, 2027'), findsOneWidget);
    expect(find.text('Club directory: directory@example.test'), findsOneWidget);
    expect(find.text('Download Sent Copy'), findsNothing);
    expect(
      tester
          .widget<SwitchListTile>(
            find.widgetWithText(
              SwitchListTile,
              'Send automatically with club reports',
            ),
          )
          .onChanged,
      isNull,
    );

    await tapVisible(
      find.widgetWithText(
        DropdownButtonFormField<String>,
        'NARBC sanction status',
      ),
    );
    await tapVisible(find.text('Sanctioned').last);
    final email = find.widgetWithText(
      TextField,
      'NARBC report recipient override',
    );
    expect(tester.widget<TextField>(email).controller!.text, isEmpty);
    await tester.ensureVisible(email);
    await tester.enterText(email, 'wsg@example.test');
    await tapVisible(
      find.widgetWithText(
        SwitchListTile,
        'Send automatically with club reports',
      ),
    );
    await tapVisible(find.text('Save report settings'));
    expect(saved, containsPair('p_auto_send', true));
    expect(saved, containsPair('p_email', 'wsg@example.test'));
    expect(saved, containsPair('p_due_date', '2027-01-01'));
    expect(find.text('Download Host Report'), findsOneWidget);
    expect(
      tester.widget<TextField>(email).controller!.text,
      'wsg@example.test',
    );

    await tapVisible(find.text('Record as sent'));
    final dialog = find.byType(AlertDialog);
    final theme = Theme.of(tester.element(dialog));
    final background = theme.dialogTheme.backgroundColor!;
    final content = theme.dialogTheme.contentTextStyle!.color!;
    expect(
      (background.computeLuminance() + .05) /
          (content.computeLuminance() + .05),
      greaterThanOrEqualTo(4.5),
    );
    await tapVisible(
      find.descendant(of: dialog, matching: find.text('Record as sent')),
    );
    expect(saved, containsPair('p_record_sent', true));
    expect(find.textContaining('Sent Dec 5, 2026'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Step 6 confirms and includes the opted-in NARBC host report', (
    tester,
  ) async {
    tracking.remove('sent_at');
    tracking.addAll({
      'sanction_status': 'sanctioned',
      'recipient_email': 'wsg@example.test',
      'auto_send': true,
    });
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('closeout_v2_selected_step_show', 5);
    tester.view.physicalSize = const Size(390, 980);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    Future<void> tapVisible(Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: const ShowCloseoutV2PreviewPage(
          showId: 'show',
          showName: 'Sample show',
          canFinalizeShow: true,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tapVisible(find.text('Send Club Reports'));
    expect(
      find.textContaining('Wool, Skein & Garment (wsg@example.test)'),
      findsOneWidget,
    );
    expect(sent, isNull);
    await tapVisible(find.text('Send Reports'));
    expect(sent, containsPair('action', 'send_with_club_reports'));
    expect(sent, containsPair('offering_id', 'wsg'));
    expect(sent, containsPair('expected_recipient', 'wsg@example.test'));
    expect(find.textContaining('1 NARBC host report'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
