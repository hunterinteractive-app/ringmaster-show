@TestOn('browser')
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ringmaster_show/models/contest_template.dart';
import 'package:ringmaster_show/models/show_addon.dart';
import 'package:ringmaster_show/screens/admin/show_closeout_v2_preview.dart';
import 'package:ringmaster_show/screens/show_addon_registrations_screen.dart';
import 'package:ringmaster_show/screens/show_addons_screen.dart';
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
  Map<String, dynamic>? signed;
  String? printOffering;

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
          case 'get_wsg_item_returns':
            payload = [
              for (final (id, title) in [
                ('1', 'Blue skein'),
                ('2', 'White fleece'),
              ])
                {
                  'exhibitor_id': 'exhibitor',
                  'exhibitor_name': 'Fiber Artist',
                  'exhibitor_number': '7123',
                  'selection_id': id,
                  'project_title': title,
                  'signed_at': signed == null ? null : '2026-12-10T16:00:00Z',
                  'typed_signature': signed?['p_signature'],
                },
            ];
          case 'sign_wsg_item_return':
            signed = jsonDecode(request.body) as Map<String, dynamic>;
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
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            if (body['action'] == 'comment_cards') {
              printOffering = body['offering_id'] as String;
              return http.Response(
                jsonEncode({
                  'error': 'There are no accepted WSG entries to print.',
                }),
                404,
                request: request,
                headers: {'content-type': 'application/json'},
              );
            }
            sent = body;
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
    expect(find.text('Print Comment Cards'), findsNothing);
    await tapVisible(
      find.widgetWithText(DropdownButtonFormField<String>, 'Contest'),
    );
    await tapVisible(find.text('Wool, Skein & Garment').last);
    expect(find.text('NARBC Host Report'), findsOneWidget);
    final print = find.widgetWithText(OutlinedButton, 'Print Comment Cards');
    final printContext = tester.element(print);
    final card = printContext.findAncestorWidgetOfExactType<Card>()!;
    final foreground = OutlinedButtonTheme.of(
      printContext,
    ).style!.foregroundColor!.resolve({})!;
    expect(
      (card.color!.computeLuminance() + .05) /
          (foreground.computeLuminance() + .05),
      greaterThanOrEqualTo(4.5),
    );
    await tapVisible(print);
    expect(printOffering, 'wsg');
    expect(
      find.text('There are no accepted WSG entries to print.'),
      findsOneWidget,
    );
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

    await tapVisible(find.text('Item Returns'));
    await tapVisible(find.text('Sign for Items'));
    expect(find.text('Blue skein'), findsOneWidget);
    expect(find.text('White fleece'), findsOneWidget);
    expect(find.textContaining('all 2 WSG items'), findsOneWidget);
    final signingDialog = find.byType(AlertDialog);
    final signingTheme = Theme.of(tester.element(signingDialog));
    expect(signingTheme.dialogTheme.backgroundColor, AppColors.surface);
    expect(signingTheme.dialogTheme.contentTextStyle?.color, AppColors.text);
    await tapVisible(find.text('Sign and Save'));
    expect(find.text('Enter your name to sign.'), findsOneWidget);
    final signature = find.widgetWithText(
      TextField,
      'Exhibitor’s typed signature',
    );
    await tester.ensureVisible(signature);
    await tester.enterText(signature, '  Fiber Artist  ');
    await tapVisible(find.text('Sign and Save'));
    expect(signed, containsPair('p_offering', 'wsg'));
    expect(signed, containsPair('p_exhibitor', 'exhibitor'));
    expect(signed, containsPair('p_selection_ids', ['1', '2']));
    expect(signed, containsPair('p_signature', 'Fiber Artist'));
    expect(find.text('2 of 2 items signed for'), findsOneWidget);
    expect(find.textContaining('Signed by Fiber Artist'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('WSG entry fields validate and save with display consent', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 980);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final item = ContestTemplate.woolSkeinGarment.createDraft();
    final fiber = item.fields.singleWhere((f) => f.id == 'wsg_fiber_content');
    final skein = item.contest.categories.firstWhere(
      (name) => name.startsWith('Skein '),
    );
    AddonEntryValues? result;
    Map<String, dynamic> existingAnswers = {};
    String? endUse;

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result = await showDialog<AddonEntryValues>(
                  context: context,
                  builder: (_) => AddonEntryDialog(
                    item: item,
                    currency: 'usd',
                    existing: {
                      'answers': existingAnswers,
                      'registration_data': {
                        'category': skein,
                        if (endUse != null) 'project_title': endUse,
                      },
                    },
                  ),
                );
              },
              child: const Text('Register'),
            ),
          ),
        ),
      ),
    );
    final consent = find.widgetWithText(
      CheckboxListTile,
      'Allow this item to be displayed',
    );
    final fiberInput = find.widgetWithText(
      TextFormField,
      'Fiber content (breed/color) *',
    );
    final yarnWeight = find.widgetWithText(
      DropdownButtonFormField<String>,
      'Yarn weight (optional)',
    );
    final wpi = find.widgetWithText(TextFormField, 'Approx. WPI (optional)');
    final yards = find.widgetWithText(TextFormField, 'Yards (optional)');
    for (final allow in [false, true]) {
      result = null;
      await tester.tap(find.text('Register'));
      await tester.pumpAndSettle();
      expect(find.text('Class name *'), findsOneWidget);
      expect(find.text('Intended end use (optional)'), findsOneWidget);
      if (endUse != null) expect(find.text(endUse!), findsOneWidget);
      expect(find.text('How fiber was prepared (optional)'), findsOneWidget);
      expect(find.text('Techniques used (optional)'), findsOneWidget);
      expect(find.textContaining('Weight (oz)'), findsNothing);
      await tester.ensureVisible(consent);
      expect(tester.widget<CheckboxListTile>(consent).value, isFalse);
      final theme = Theme.of(tester.element(consent));
      expect(theme.dialogTheme.backgroundColor, AppColors.surface);
      if (allow) {
        await tester.tap(consent);
        await tester.pumpAndSettle();
        expect(find.text('English Angora, white'), findsOneWidget);
      } else {
        await tester.tap(find.text('Add to Cart'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(fiberInput);
        expect(
          find.text('Fiber content (breed/color) is required.'),
          findsOneWidget,
        );
        expect(result, isNull);
        await tester.enterText(fiberInput, 'English Angora, white');
      }
      await tester.ensureVisible(yarnWeight);
      await tester.tap(yarnWeight);
      await tester.pumpAndSettle();
      for (final option in ['Fine', 'Medium', 'Novelty']) {
        expect(find.text(option), findsOneWidget);
      }
      await tester.tap(find.text('Medium'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(wpi);
      await tester.enterText(wpi, '12.5');
      await tester.ensureVisible(yards);
      await tester.enterText(yards, '120');
      await tester.tap(find.text('Add to Cart'));
      await tester.pumpAndSettle();
      expect(result?.registrationData['wsg_display_allowed'], allow);
      expect(result?.registrationData['project_title'], endUse);
      expect(result?.registrationData['category'], skein);
      expect(result?.answers, {
        fiber.id: 'English Angora, white',
        'wsg_yarn_weight': 'Medium',
        'wsg_approx_wpi': '12.5',
        'wsg_yards': '120',
      });
      existingAnswers = {fiber.id: 'English Angora, white'};
      endUse = 'Baby blanket';
    }
  });

  testWidgets('WSG shows and saves only the selected class questions', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 980);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final item = ContestTemplate.woolSkeinGarment.createDraft();
    final wool = item.contest.categories.first;
    final garment = item.contest.categories.firstWhere(
      (name) => name.startsWith('Garment '),
    );
    final processedFiber = item.contest.categories.firstWhere(
      (name) => name.startsWith('Processed Fiber '),
    );
    const bloom = 'Michigan in Bloom';
    expect(item.contest.categories, contains(bloom));
    item.contest.data['categories'] = [wool, garment, processedFiber, bloom];
    final savedItem = ShowAddon.fromJson(item.toJson());
    const fiberAnswer = {'wsg_fiber_content': 'English Angora, white'};
    AddonEntryValues? result;

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result = await showDialog<AddonEntryValues>(
                  context: context,
                  builder: (_) => AddonEntryDialog(
                    item: savedItem,
                    currency: 'usd',
                    existing: {
                      'answers': fiberAnswer,
                      'registration_data': {
                        'category': wool,
                        'project_title': 'Winter wear',
                      },
                    },
                  ),
                );
              },
              child: const Text('Register'),
            ),
          ),
        ),
      ),
    );

    final classField = find.widgetWithText(
      DropdownButtonFormField<String>,
      'Class name *',
    );
    Future<void> chooseClass(String name) async {
      await tester.ensureVisible(classField);
      await tester.tap(classField);
      await tester.pumpAndSettle();
      await tester.tap(find.text(name).last);
      await tester.pumpAndSettle();
    }

    final garmentHeading = find.text('(Garments, complete below)');
    final pattern = find.widgetWithText(
      TextFormField,
      'Name of pattern and author (optional)',
    );
    final techniques = find.widgetWithText(
      TextFormField,
      'Construction techniques (optional)',
    );
    final endUse = find.text('Intended end use (optional)');
    final display = find.text('Allow this item to be displayed');
    final prep = find.text('How fiber was prepared (optional)');
    final artist = find.widgetWithText(
      TextFormField,
      "Artist's Statement (no names) (optional)",
    );
    final entryTitle = find.widgetWithText(
      TextFormField,
      'Entry title/description (optional)',
    );
    for (final target in [garment, wool, processedFiber, bloom]) {
      await tester.tap(find.text('Register'));
      await tester.pumpAndSettle();
      expect(garmentHeading, findsNothing);
      expect(endUse, findsOneWidget);
      expect(display, findsOneWidget);
      expect(prep, findsNothing);
      expect(find.text('Yarn weight (optional)'), findsNothing);
      await chooseClass(garment);
      expect(garmentHeading, findsOneWidget);
      expect(endUse, findsNothing);
      expect(find.text('Approx. WPI (optional)'), findsNothing);
      expect(find.text('Techniques used (optional)'), findsNothing);
      expect(prep, findsOneWidget);
      await tester.ensureVisible(pattern);
      await tester.enterText(pattern, 'Winter Hat by Jane Smith');
      await tester.ensureVisible(techniques);
      await tester.enterText(techniques, 'Knit in the round');

      if (target != garment) {
        await chooseClass(target);
        expect(garmentHeading, findsNothing);
        expect(pattern, findsNothing);
        expect(techniques, findsNothing);
        expect(endUse, target == bloom ? findsNothing : findsOneWidget);
        expect(
          display,
          target == processedFiber ? findsNothing : findsOneWidget,
        );
        expect(prep, target == processedFiber ? findsOneWidget : findsNothing);
        expect(find.text('Yarn weight (optional)'), findsNothing);
        if (target == bloom) {
          expect(find.text('Fiber Discipline (optional)'), findsOneWidget);
          expect(find.text('Other Fiber (optional)'), findsOneWidget);
          expect(
            find.text('Also entered in regular WSG (optional)'),
            findsOneWidget,
          );
          await tester.ensureVisible(entryTitle);
          expect(find.text('Winter wear'), findsNothing);
          await tester.enterText(entryTitle, 'Spring garden');
          await tester.ensureVisible(artist);
          await tester.enterText(artist, 'A study of spring colors');
        } else {
          expect(artist, findsNothing);
          expect(entryTitle, findsNothing);
        }
      }
      await tester.tap(find.text('Add to Cart'));
      await tester.pumpAndSettle();
      expect(result?.registrationData['category'], target);
      expect(
        result?.registrationData['project_title'],
        target == garment
            ? null
            : target == bloom
            ? 'Spring garden'
            : 'Winter wear',
      );
      expect(
        result?.registrationData['wsg_display_allowed'],
        target == processedFiber ? null : false,
      );
      expect(result?.answers, {
        ...fiberAnswer,
        if (target == garment) ...{
          'wsg_pattern_name_and_author': 'Winter Hat by Jane Smith',
          'wsg_construction_techniques': 'Knit in the round',
        },
        if (target == bloom)
          'wsg_artists_statement': 'A study of spring colors',
      });
    }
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
