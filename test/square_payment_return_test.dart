@TestOn('browser')
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ringmaster_show/screens/my_entries_screen.dart';
import 'package:ringmaster_show/screens/square_payment_return_screen.dart';
import 'package:ringmaster_show/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _waiting =
    'Confirming your Square payment. Wait for confirmation before paying again.';
const _confirmed =
    'Payment confirmed. Your entries were submitted successfully.';

void main() {
  Future<List<bool>> openReturn(
    WidgetTester tester,
    ({int code, Map<String, Object> body}) Function(int poll) responseFor,
  ) async {
    final reconciliationRequests = <bool>[];
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.runAsync(() async {
      SharedPreferences.setMockInitialValues({});
      await Supabase.initialize(
        url: 'https://square-return-fixture.invalid',
        publishableKey: 'test',
        authOptions: const FlutterAuthClientOptions(
          autoRefreshToken: false,
          detectSessionInUri: false,
          localStorage: EmptyLocalStorage(),
        ),
        httpClient: MockClient((request) async {
          if (request.url.path.startsWith('/rest/v1/')) {
            return http.Response(
              '[]',
              200,
              headers: {'content-type': 'application/json'},
              request: request,
            );
          }
          expect(
            request.url.path,
            '/functions/v1/square-payment-attempt-status',
          );
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          expect(body['cart_id'], 'cart');
          expect(body['payment_session_id'], 'attempt');
          reconciliationRequests.add(body['reconcile_if_pending'] as bool);
          final response = responseFor(reconciliationRequests.length);
          return http.Response(
            jsonEncode(response.body),
            response.code,
            headers: {'content-type': 'application/json'},
            request: request,
          );
        }),
      );
      await Supabase.instance.client.auth.recoverSession(
        jsonEncode({
          'access_token': 'checkout-fixture',
          'token_type': 'bearer',
          'user': {
            'id': 'fixture-owner',
            'aud': 'authenticated',
            'created_at': '2026-01-01T00:00:00Z',
            'app_metadata': {},
            'user_metadata': {},
          },
        }),
      );
    });
    addTearDown(() => Supabase.instance.dispose());
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: SquarePaymentReturnScreen(
          uri: Uri.parse(
            '/square-payment-return?cart_id=cart&payment_session_id=attempt',
          ),
        ),
      ),
    );
    await tester.pump();
    return reconciliationRequests;
  }

  ({int code, Map<String, Object> body}) status({bool paid = false}) => (
    code: 200,
    body: {
      'show_id': 'show',
      'show_name': 'Fixture Show',
      'status': paid ? 'finalized' : 'pending',
      'finalized': paid,
      'pending': !paid,
      'terminal': false,
    },
  );

  testWidgets('waits past the old redirect window and retries a status error', (
    tester,
  ) async {
    final requests = await openReturn(tester, (poll) {
      if (poll == 2) {
        return (code: 503, body: {'error': 'Temporarily unavailable'});
      }
      return status(paid: poll == 8);
    });
    for (var step = 0; step < 5; step++) {
      await tester.pump(const Duration(seconds: 2));
    }
    expect(find.text(_waiting), findsOneWidget);
    expect(find.text('Return to Cart'), findsNothing);
    expect(find.byType(MyEntriesScreen), findsNothing);

    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(seconds: 2));
    expect(requests, [true, false, false, true, false, false, true, false]);
    expect(find.text(_confirmed), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.byType(MyEntriesScreen), findsOneWidget);
  });

  testWidgets(
    'keeps the original payment available for a manual status check',
    (tester) async {
      final requests = await openReturn(
        tester,
        (poll) => status(paid: poll > 16),
      );
      for (var step = 0; step < 15; step++) {
        await tester.pump(const Duration(seconds: 2));
      }
      expect(requests.length, 16);
      expect(find.text('Return to Cart'), findsNothing);
      final refresh = find.widgetWithText(FilledButton, 'Refresh Status');
      expect(refresh, findsOneWidget);
      final textContext = tester.element(find.text('Refresh Status'));
      final foreground = DefaultTextStyle.of(textContext).style.color!;
      final background = Theme.of(
        textContext,
      ).filledButtonTheme.style!.backgroundColor!.resolve({})!;
      final luminances = [
        foreground.computeLuminance(),
        background.computeLuminance(),
      ]..sort();
      expect(
        (luminances.last + .05) / (luminances.first + .05),
        greaterThanOrEqualTo(4.5),
      );
      await tester.tap(refresh);
      await tester.pump();
      expect(requests.last, isTrue);
      expect(find.text(_confirmed), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
    },
  );
}
