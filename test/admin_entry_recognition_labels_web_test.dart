@TestOn('browser')
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ringmaster_show/screens/admin/admin_entry_management_screen.dart';
import 'package:ringmaster_show/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  testWidgets('the edit sheet shows dated labels and retains catalog values', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'https://entry-recognition-fixture.invalid',
      publishableKey: 'test',
      authOptions: const FlutterAuthClientOptions(
        autoRefreshToken: false,
        detectSessionInUri: false,
        localStorage: EmptyLocalStorage(),
      ),
      httpClient: MockClient((request) async {
        final data = switch (request.url.pathSegments.last) {
          'breeds' => [
            {'id': 'velveteen', 'name': 'Velveteen Lop (COD)'},
          ],
          'varieties' => [
            {'id': 'solid', 'name': 'Solid (COD)'},
            {'id': 'broken', 'name': 'Broken (COD)'},
          ],
          'catalog_recognition_history'
              when request.url.queryParameters['offset'] == '0' =>
            [
              for (final (id, variety, status, date) in [
                ('1', '', 'recognized', '2026-12-01'),
                ('2', 'Solid (COD)', 'recognized', '2026-12-01'),
                ('3', 'Broken (COD)', 'cod', '2026-11-03'),
              ])
                {
                  'id': id,
                  'species': 'rabbit',
                  'breed_key': 'velveteen lop',
                  'variety_name': variety,
                  'status': status,
                  'effective_date': date,
                },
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
    addTearDown(() => Supabase.instance.dispose());
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    const entry = {
      'id': 'entry',
      'show_id': 'show',
      'breed': 'Velveteen Lop (COD)',
      'variety': 'Solid (COD)',
      'species': 'rabbit',
      'class_name': 'Senior',
      'sex': 'Doe',
    };
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showAdminEntryEditSheet(
                context,
                entry: entry,
                judgingDate: DateTime(2026, 12, 19),
              ),
              child: const Text('Edit entry'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Edit entry'));
    await tester.pumpAndSettle();
    expect(find.text('Velveteen Lop'), findsOneWidget);
    expect(find.text('Solid'), findsOneWidget);

    final varietyDropdown = find.byWidgetPredicate(
      (widget) =>
          widget is DropdownButton<String> && widget.value == 'Solid (COD)',
    );
    expect(varietyDropdown, findsOneWidget);
    await tester.ensureVisible(varietyDropdown);
    await tester.tap(varietyDropdown);
    await tester.pumpAndSettle();
    final brokenOption = tester.widget<Text>(find.text('Broken (COD)').last);
    final surface = tester
        .widget<DropdownButton<String>>(varietyDropdown)
        .dropdownColor!;
    final light = surface.computeLuminance();
    final dark = brokenOption.style!.color!.computeLuminance();
    expect((light + .05) / (dark + .05), greaterThanOrEqualTo(4.5));
    expect(tester.takeException(), isNull);
  });
}
