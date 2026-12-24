@TestOn('browser')
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ringmaster_show/screens/admin/admin_print_packs_screen.dart';
import 'package:ringmaster_show/screens/admin/print_packs/check_in_generator_sheet.dart';
import 'package:ringmaster_show/screens/admin/print_packs/control_sheets_generator_sheet.dart';
import 'package:ringmaster_show/screens/admin/print_packs/coop_cards_generator_sheet.dart';
import 'package:ringmaster_show/screens/admin/print_packs/print_pack_wave.dart';
import 'package:ringmaster_show/screens/admin/print_packs/remark_cards_generator_sheet.dart';
import 'package:ringmaster_show/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'https://houston-wave-print-fixture.invalid',
      publishableKey: 'test',
      authOptions: const FlutterAuthClientOptions(
        autoRefreshToken: false,
        detectSessionInUri: false,
        localStorage: EmptyLocalStorage(),
      ),
      httpClient: MockClient((request) async {
        final Object data = switch (request.url.pathSegments.last) {
          'get_show_wave_schedule' => {
            'enabled': false,
            'waves': [
              {'id': 'wave-1', 'wave_number': 1},
              {'id': 'wave-2', 'wave_number': 2},
            ],
            'breeds': [
              {
                'species': 'rabbit',
                'breed_name': 'Himalayan',
                'wave_id': 'wave-1',
              },
              {'species': 'rabbit', 'breed_name': 'Dutch', 'wave_id': 'wave-2'},
            ],
          },
          'shows' => {
            'secretary_name': 'Test Secretary',
            'secretary_address': '1 Test Street',
            'secretary_phone': '555-0101',
            'secretary_email': 'secretary@example.test',
          },
          'show_sections' => [
            {
              'id': 'section',
              'kind': 'youth',
              'letter': 'A',
              'display_name': 'Youth Breeding Show',
            },
          ],
          _ => [],
        };
        return http.Response(
          jsonEncode(data),
          200,
          request: request,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
  });

  tearDownAll(() => Supabase.instance.dispose());

  testWidgets(
    'only Houston Youth opens its print generators with the selected wave',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      Future<void> open(String id) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.lightTheme,
            home: AdminPrintPacksScreen(
              key: ValueKey(id),
              showId: id,
              showName: 'Youth Breeding',
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      final picker = find.widgetWithText(InputDecorator, 'Wave');
      await open('other-show');
      expect(picker, findsNothing);
      await open(houstonYouthBreedingShowId);
      expect(
        find.descendant(of: picker, matching: find.text('All breeds')),
        findsOneWidget,
      );
      final field = tester.widget<InputDecorator>(picker).decoration;
      final fill =
          field.fillColor ??
          Theme.of(tester.element(picker)).inputDecorationTheme.fillColor!;
      for (final label in [field.labelStyle, field.floatingLabelStyle]) {
        expect(
          (fill.computeLuminance() + .05) /
              (label!.color!.computeLuminance() + .05),
          greaterThanOrEqualTo(4.5),
        );
      }
      await tester.tap(picker);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Wave 2 (1 breed)').last);
      await tester.pumpAndSettle();
      expect(find.text('Dutch'), findsOneWidget);

      for (final (label, sheetType) in [
        (
          'Download Control Sheets — Youth Breeding Show',
          ControlSheetsGeneratorSheet,
        ),
        ('Generate Check-In Sheets (Combined)', CheckInGeneratorSheet),
        ('Generate Coop Cards', CoopCardsGeneratorSheet),
        ('Generate Remark Cards', RemarkCardsGeneratorSheet),
      ]) {
        final action = find.text(label);
        await tester.scrollUntilVisible(action, 180);
        await tester.pumpAndSettle();
        await tester.tap(action);
        await tester.pumpAndSettle();
        final sheet = tester.widget(find.byType(sheetType));
        final wave = switch (sheet) {
          ControlSheetsGeneratorSheet() => sheet.printWave,
          RemarkCardsGeneratorSheet() => sheet.printWave,
          CoopCardsGeneratorSheet() => sheet.printWave,
          CheckInGeneratorSheet() => sheet.printWave,
          _ => null,
        };
        expect(wave?.name, 'Wave 2');
        Navigator.of(tester.element(find.byType(sheetType))).pop();
        await tester.pumpAndSettle();
      }
      expect(tester.takeException(), isNull);
    },
  );
}
