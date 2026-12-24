@TestOn('browser')
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ringmaster_show/screens/admin/admin_print_packs_screen.dart';
import 'package:ringmaster_show/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  const first = {
    'assignment_id': 'first',
    'name': 'First Secretary',
    'address': '10 First Street',
    'phone': '555-0101',
    'email': 'first@example.test',
  };
  const second = {
    'assignment_id': 'second',
    'name': 'Second Secretary',
    'address': '20 Second Street',
    'phone': '555-0202',
    'email': 'second@example.test',
  };
  final show = <String, dynamic>{};
  var assignments = <Map<String, String>>[];
  var saveCount = 0;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'https://print-packs-fixture.invalid',
      publishableKey: 'test',
      authOptions: const FlutterAuthClientOptions(
        autoRefreshToken: false,
        detectSessionInUri: false,
        localStorage: EmptyLocalStorage(),
      ),
      httpClient: MockClient((request) async {
        Object data = [];
        switch (request.url.pathSegments.last) {
          case 'shows':
            if (request.method == 'PATCH') {
              saveCount++;
              show.addAll(jsonDecode(request.body) as Map<String, dynamic>);
            } else {
              data = [show];
            }
          case 'show_secretary_contact_options':
            data = assignments;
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
    show.clear();
    assignments = [first, second];
    saveCount = 0;
  });

  final card = find.text('Show Secretary Information');
  final dropdown = find.widgetWithText(InputDecorator, 'Assigned secretary');
  final save = find.text('Save Secretary Info');

  String field(WidgetTester tester, String label) => tester
      .widget<TextField>(
        find.widgetWithText(TextField, 'Show Secretary $label'),
      )
      .controller!
      .text;

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: const AdminPrintPacksScreen(
          showId: 'fixture-show',
          showName: 'Fixture Show',
        ),
      ),
    );
    await tester.pumpAndSettle();
    if (save.evaluate().isEmpty) await tap(tester, card);
  }

  void expectReadable(Color foreground, Color background) {
    expect(
      (background.computeLuminance() + .05) /
          (foreground.computeLuminance() + .05),
      greaterThanOrEqualTo(4.5),
    );
  }

  testWidgets('defaults to the first assignment and saves a picked secretary', (
    tester,
  ) async {
    await open(tester);
    final selectedName = find.descendant(
      of: dropdown,
      matching: find.text(first['name']!),
    );
    expect(selectedName, findsOneWidget);
    expect(field(tester, 'Name'), first['name']);
    expect(field(tester, 'Address'), first['address']);
    expect(field(tester, 'Phone'), first['phone']);
    expect(field(tester, 'Email'), first['email']);

    final decoration = tester.widget<InputDecorator>(dropdown).decoration;
    final theme = Theme.of(tester.element(dropdown)).inputDecorationTheme;
    final fill = decoration.fillColor ?? theme.fillColor ?? Colors.white;
    expectReadable(decoration.labelStyle!.color!, fill);
    expectReadable(decoration.floatingLabelStyle!.color!, fill);
    expectReadable(tester.widget<Text>(selectedName).style!.color!, fill);

    final button = tester.widget<DropdownButton<String>>(
      find.ancestor(
        of: dropdown,
        matching: find.byType(DropdownButton<String>),
      ),
    );
    await tap(tester, dropdown);
    final secondOption = find.text(second['name']!).last;
    expectReadable(
      tester.widget<Text>(secondOption).style!.color!,
      button.dropdownColor!,
    );
    await tap(tester, secondOption);
    expect(field(tester, 'Name'), second['name']);
    expect(field(tester, 'Address'), second['address']);
    expect(field(tester, 'Phone'), second['phone']);
    expect(field(tester, 'Email'), second['email']);
    expect(saveCount, 0);

    await tap(tester, save);
    expect(saveCount, 1);
    expect(show['secretary_email'], second['email']);
    expect(show['secretary_name'], second['name']);
    expect(show['secretary_address'], second['address']);
    expect(show['secretary_phone'], second['phone']);

    await tap(tester, find.byTooltip('Reload sections'));
    if (save.evaluate().isEmpty) await tap(tester, card);
    expect(
      find.descendant(of: dropdown, matching: find.text(second['name']!)),
      findsOneWidget,
    );
    expect(field(tester, 'Email'), second['email']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('keeps saved custom details and shows the secretary choices', (
    tester,
  ) async {
    show.addAll({
      'secretary_name': 'Custom Contact',
      'secretary_address': '30 Third Street',
      'secretary_phone': '555-0303',
      'secretary_email': 'custom@example.test',
    });

    await open(tester);
    expect(field(tester, 'Name'), 'Custom Contact');
    expect(field(tester, 'Email'), 'custom@example.test');
    expect(
      find.descendant(of: dropdown, matching: find.text(first['name']!)),
      findsNothing,
    );
    await tap(tester, dropdown);
    expect(find.text(first['name']!), findsOneWidget);
    expect(find.text(second['name']!), findsOneWidget);
  });

  testWidgets(
    'selecting a secretary with missing details clears those fields',
    (tester) async {
      assignments[1] = {...second, 'address': '', 'phone': ''};
      await open(tester);
      await tap(tester, dropdown);
      await tap(tester, find.text(second['name']!).last);
      expect(field(tester, 'Name'), second['name']);
      expect(field(tester, 'Address'), isEmpty);
      expect(field(tester, 'Phone'), isEmpty);
      expect(field(tester, 'Email'), second['email']);
      await tap(tester, save);
      expect(saveCount, 0);
      final validation = find.textContaining('Please enter the show secretary');
      await tester.scrollUntilVisible(
        validation,
        -150,
        scrollable: find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      final banner = tester.widget<Container>(
        find.ancestor(of: validation, matching: find.byType(Container)).first,
      );
      expectReadable(
        tester.widget<Text>(validation).style!.color!,
        (banner.decoration! as BoxDecoration).color!,
      );
    },
  );
}
