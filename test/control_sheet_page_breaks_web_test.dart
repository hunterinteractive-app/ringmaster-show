@TestOn('browser')
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ringmaster_show/screens/admin/admin_print_packs_screen.dart';
import 'package:ringmaster_show/screens/admin/print_packs/control_sheets_generator_sheet.dart';
import 'package:ringmaster_show/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _showId = '00000000-0000-0000-0000-000000000001';
const _sectionId = '00000000-0000-0000-0000-000000000002';

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'https://control-sheet-page-break-fixture.invalid',
      publishableKey: 'test',
      authOptions: const FlutterAuthClientOptions(
        autoRefreshToken: false,
        detectSessionInUri: false,
        localStorage: EmptyLocalStorage(),
      ),
      httpClient: MockClient((request) async {
        final Object data = switch (request.url.path.split('/').last) {
          'shows' => {
            'secretary_name': 'Test Secretary',
            'secretary_address': '1 Test Street',
            'secretary_phone': '5550101',
            'secretary_email': 'secretary@example.com',
          },
          'show_sections' => [
            {'id': _sectionId, 'letter': 'A', 'kind': 'open', 'sort_order': 0},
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
    'page break choices are readable in the phone-width Control Sheets sheet',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: const AdminPrintPacksScreen(
            showId: _showId,
            showName: 'Mini Rex Test Show',
            controlSheetsOnly: true,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final openGenerator = find.textContaining('Download Control Sheets —');
      await tester.scrollUntilVisible(openGenerator, 200);
      await tester.pumpAndSettle();
      await tester.tap(openGenerator);
      await tester.pumpAndSettle();

      expect(find.byType(ControlSheetsGeneratorSheet), findsOneWidget);
      final dropdown = find.widgetWithText(InputDecorator, 'Page breaks');
      expect(
        find.descendant(of: dropdown, matching: find.text('Compact')),
        findsOneWidget,
      );
      final decoration = tester.widget<InputDecorator>(dropdown).decoration;
      final fieldTheme = Theme.of(
        tester.element(dropdown),
      ).inputDecorationTheme;
      final fillColor = (decoration.fillColor ?? fieldTheme.fillColor)!;
      void expectReadable(Color foreground, Color background) {
        expect(
          (background.computeLuminance() + .05) /
              (foreground.computeLuminance() + .05),
          greaterThanOrEqualTo(4.5),
        );
      }

      expectReadable(decoration.floatingLabelStyle!.color!, fillColor);
      expectReadable(decoration.labelStyle!.color!, fillColor);
      final button = tester.widget<DropdownButton>(
        find.ancestor(
          of: dropdown,
          matching: find.byWidgetPredicate(
            (widget) => widget is DropdownButton,
          ),
        ),
      );

      Future<void> select(String label) async {
        await tester.ensureVisible(dropdown);
        await tester.pumpAndSettle();
        await tester.tap(dropdown);
        await tester.pumpAndSettle();
        final option = find.text(label).last;
        expectReadable(
          tester.widget<Text>(option).style!.color!,
          button.dropdownColor!,
        );
        await tester.tap(option);
        await tester.pumpAndSettle();
      }

      await select('By Variety');
      expect(
        find.descendant(of: dropdown, matching: find.text('By Variety')),
        findsOneWidget,
      );
      await select('By Class');
      expect(
        find.descendant(of: dropdown, matching: find.text('By Class')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );
}
