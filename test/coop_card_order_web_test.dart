@TestOn('browser')
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ringmaster_show/screens/admin/admin_print_packs_screen.dart';
import 'package:ringmaster_show/screens/admin/closeout/models/coop_cards/coop_cards_report_data.dart';
import 'package:ringmaster_show/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'https://coop-order-browser-fixture.invalid',
      publishableKey: 'test',
      authOptions: const FlutterAuthClientOptions(
        autoRefreshToken: false,
        detectSessionInUri: false,
        localStorage: EmptyLocalStorage(),
      ),
      httpClient: MockClient((request) async {
        final Object data = switch (request.url.pathSegments.last) {
          'shows' => {
            'secretary_name': 'Test Secretary',
            'secretary_address': '1 Test Street',
            'secretary_phone': '555-0101',
            'secretary_email': 'secretary@example.test',
          },
          'show_sections' => [
            {'id': 'open-a', 'kind': 'open', 'letter': 'A', 'sort_order': 0},
          ],
          _ => [],
        };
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

  testWidgets('coop card order is readable in the Print Packs bottom sheet', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: const AdminPrintPacksScreen(
          showId: 'fixture-show',
          showName: 'Coop Order Test',
        ),
      ),
    );
    await tester.pumpAndSettle();
    final generate = find.text('Generate Coop Cards');
    await tester.scrollUntilVisible(generate, 200);
    await tester.pumpAndSettle();
    await tester.tap(generate);
    await tester.pumpAndSettle();

    final dropdown = find.widgetWithText(InputDecorator, 'Arrange cards by');
    final decoration = tester.widget<InputDecorator>(dropdown).decoration;
    final fieldTheme = Theme.of(tester.element(dropdown)).inputDecorationTheme;
    final fill = decoration.fillColor ?? fieldTheme.fillColor!;
    final button = tester.widget<DropdownButton<CoopCardOrder>>(
      find.ancestor(
        of: dropdown,
        matching: find.byType(DropdownButton<CoopCardOrder>),
      ),
    );

    void expectReadable(Color dark, Color light) {
      expect(
        (light.computeLuminance() + .05) / (dark.computeLuminance() + .05),
        greaterThanOrEqualTo(4.5),
      );
    }

    expectReadable(decoration.labelStyle!.color!, fill);
    expectReadable(decoration.floatingLabelStyle!.color!, fill);
    expect(
      find.descendant(of: dropdown, matching: find.text('Coop number')),
      findsOneWidget,
    );

    for (final label in ['Breed', 'Exhibitor']) {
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
      expect(
        find.descendant(of: dropdown, matching: find.text(label)),
        findsOneWidget,
      );
    }
    expect(tester.takeException(), isNull);
  });
}
