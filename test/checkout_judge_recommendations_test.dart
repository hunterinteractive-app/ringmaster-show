import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:ringmaster_show/theme/app_theme.dart';
import 'package:ringmaster_show/widgets/cart_registration_requirements_dialog.dart';

void main() {
  bool enabled = true;
  bool? continued;
  final saved = <Map<String, dynamic>>[];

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
        Object? body;
        if (request.url.path.endsWith('/get_cart_registration_requirements')) {
          body = {
            'required': false,
            if (enabled)
              'judge_recommendations': {
                'year': 2028,
                'prompt': 'Which judges should we invite in 2028?',
                'judges': [
                  {'id': '1', 'name': 'Avery Example', 'judge_number': '123'},
                  {'id': '2', 'name': 'Casey Sample'},
                  {'id': '3', 'name': 'Morgan Taylor'},
                ],
              },
          };
        } else if (request.url.path.endsWith(
          '/save_cart_judge_recommendations',
        )) {
          saved.add(jsonDecode(request.body) as Map<String, dynamic>);
        }
        return http.Response(
          jsonEncode(body),
          200,
          headers: {'content-type': 'application/json'},
          request: request,
        );
      }),
    );
  });
  tearDownAll(() => Supabase.instance.dispose());

  setUp(() {
    enabled = true;
    continued = null;
    saved.clear();
  });

  Future<void> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.onGradientTheme(AppTheme.lightTheme),
        home: Scaffold(
          body: Builder(
            builder: (context) => FilledButton(
              onPressed: () async {
                continued = await completeCartRegistrationRequirements(
                  context,
                  'cart',
                );
              },
              child: const Text('Checkout'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Checkout'));
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  testWidgets('phone checkout saves multiple directory picks and write-ins', (
    tester,
  ) async {
    await open(tester);
    final title = find.text('2028 Judge Recommendations');
    expect(title, findsOneWidget);
    expect(find.text('Which judges should we invite in 2028?'), findsOneWidget);
    final theme = Theme.of(tester.element(title));
    final background = theme.dialogTheme.backgroundColor!.computeLuminance();
    for (final foreground in [
      theme.dialogTheme.contentTextStyle!.color!,
      theme.inputDecorationTheme.floatingLabelStyle!.color!,
      theme.inputDecorationTheme.errorStyle!.color!,
      theme.textButtonTheme.style!.foregroundColor!.resolve({})!,
    ]) {
      final luminance = foreground.computeLuminance();
      final ratio = (background + .05) / (luminance + .05);
      expect(ratio < 1 ? 1 / ratio : ratio, greaterThanOrEqualTo(4.5));
    }
    await tap(tester, find.text('Avery Example'));
    await tester.enterText(
      find.widgetWithText(TextField, 'Search judges'),
      'Morgan',
    );
    await tester.pumpAndSettle();
    expect(find.text('Avery Example'), findsNothing);
    await tap(tester, find.text('Morgan Taylor'));
    final otherNames = find.widgetWithText(TextField, 'Other judge names');
    await tester.ensureVisible(otherNames);
    await tester.enterText(otherNames, 'Write-In One\nWrite-In Two');
    await tester.pumpAndSettle();
    expect(find.text('2 selected'), findsOneWidget);
    await tap(tester, find.text('Save and continue'));
    expect(continued, true);
    expect(saved.single, {
      'p_cart_id': 'cart',
      'p_year': 2028,
      'p_judge_ids': ['1', '3'],
      'p_write_ins': ['Write-In One', 'Write-In Two'],
    });
    expect(tester.takeException(), isNull);
  });

  testWidgets('the survey can be skipped without saving or stopping checkout', (
    tester,
  ) async {
    await open(tester);
    await tap(tester, find.text('Skip'));
    expect(continued, true);
    expect(saved, isEmpty);
  });

  testWidgets('the existing checkout proceeds when no survey is enabled', (
    tester,
  ) async {
    enabled = false;
    await open(tester);
    expect(continued, true);
    expect(find.byType(AlertDialog), findsNothing);
    expect(saved, isEmpty);
  });
}
