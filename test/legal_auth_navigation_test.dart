@TestOn('browser')
library;

import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:web/web.dart' as web;
import 'package:ringmaster_show/main.dart' as app;
import 'package:ringmaster_show/config/legal_config.dart';
import 'package:ringmaster_show/screens/legal/legal_agreement_dialog.dart';
import 'package:ringmaster_show/screens/login_screen.dart';
import 'package:ringmaster_show/screens/show_list_screen.dart';
import 'package:ringmaster_show/theme/app_theme.dart';

const actor = 'aaaaaaaa-0000-4000-8000-000000000001';
const authFixtureUrl = 'http://auth-navigation-fixture.invalid';

class _InMemoryAuthStorage extends GotrueAsyncStorage {
  final _items = <String, String>{};

  @override
  Future<String?> getItem({required String key}) async => _items[key];

  @override
  Future<void> removeItem({required String key}) async {
    _items.remove(key);
  }

  @override
  Future<void> setItem({required String key, required String value}) async {
    _items[key] = value;
  }
}

Map<String, dynamic> session({
  String refreshToken = 'fixture',
  int expiresIn = 3600,
}) {
  final exp = DateTime.now().millisecondsSinceEpoch ~/ 1000 + expiresIn;
  String segment(Object v) =>
      base64Url.encode(utf8.encode(jsonEncode(v))).replaceAll('=', '');
  return {
    'access_token':
        '${segment({'alg': 'HS256'})}.${segment({'sub': actor, 'exp': exp, 'role': 'authenticated'})}.fixture',
    'refresh_token': refreshToken,
    'token_type': 'bearer',
    'expires_at': exp,
    'expires_in': expiresIn,
    'user': {
      'id': actor,
      'aud': 'authenticated',
      'email': 'fixture@example.invalid',
      'created_at': '2026-01-01T00:00:00Z',
      'app_metadata': {},
      'user_metadata': {},
    },
  };
}

void main() {
  var legalReads = 0, legalWrites = 0;
  final profile = <String, dynamic>{
    'user_id': actor,
    'accepted_terms_version': LegalConfig.currentTermsVersion,
    'accepted_privacy_version': '2026-09',
  };
  setUpAll(() async {
    // Flutter's browser test runner stores JSON metadata in the fragment. The
    // real app expects its normal route fragment rather than test-runner JSON.
    web.window.history.replaceState(
      null,
      '',
      '${web.window.location.pathname}${web.window.location.search}',
    );
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: authFixtureUrl,
      publishableKey: 'fixture',
      authOptions: FlutterAuthClientOptions(
        autoRefreshToken: false,
        detectSessionInUri: false,
        localStorage: const EmptyLocalStorage(),
        pkceAsyncStorage: _InMemoryAuthStorage(),
      ),
      httpClient: MockClient((request) async {
        http.Response response(Object? body) => http.Response(
          jsonEncode(body),
          200,
          headers: {'content-type': 'application/json'},
          request: request,
        );
        final path = request.url.path;
        if (path == '/auth/v1/token') return response(session());
        if (path == '/auth/v1/verify') {
          return response(session(refreshToken: 'new-session'));
        }
        if (path == '/auth/v1/logout') return response(null);
        if (path.endsWith('/household_access')) {
          return response({'households': [], 'invitations': []});
        }
        if (path.endsWith('/claim_pending_licenses')) return response(null);
        if (path.endsWith('/get_open_contest_shows')) return response([]);
        if (path.endsWith('/claim-or-import-exhibitor')) {
          return response({'status': 'already_exists'});
        }
        if (path.endsWith('/profiles')) {
          if (request.method == 'POST') {
            legalWrites++;
            profile.addAll(
              Map<String, dynamic>.from(jsonDecode(request.body) as Map),
            );
            return response(profile);
          }
          if ((request.url.queryParameters['select'] ?? '').contains(
            'accepted_terms',
          )) {
            legalReads++;
          }
          return response([profile]);
        }
        if (path.endsWith('/exhibitors')) {
          return response([
            {
              'id': 'fixture-exhibitor',
              'type': 'adult',
              'display_name': 'Fixture Exhibitor',
              'is_active': true,
              'created_at': '2026-01-01T00:00:00Z',
            },
          ]);
        }
        if (path.contains('/rpc/')) return response(false);
        return response([]);
      }),
    );
  });
  tearDownAll(() async => Supabase.instance.dispose());

  testWidgets(
    'root sign-in opens one agreement and token refresh preserves its state',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(theme: AppTheme.lightTheme, home: const app.Root()),
      );
      await tester.pump(const Duration(seconds: 1));
      expect(
        tester.widget<LoginScreen>(find.byType(LoginScreen)).rootManaged,
        true,
      );
      await Supabase.instance.client.auth.recoverSession(jsonEncode(session()));
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.byType(ShowListScreen), findsOneWidget);
      expect(find.byType(LegalAgreementDialog), findsOneWidget);
      expect(legalReads, 1);
      final listState = tester.state(find.byType(ShowListScreen));
      await tester.tap(find.byType(CheckboxListTile));
      await tester.pump(const Duration(milliseconds: 200));
      await Supabase.instance.client.auth.refreshSession();
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(
        identical(tester.state(find.byType(ShowListScreen)), listState),
        true,
      );
      expect(find.byType(LegalAgreementDialog), findsOneWidget);
      expect(legalReads, 1);
      expect(
        tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
        true,
      );
      await tester.tap(find.text('Agree & Continue'));
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.byType(LegalAgreementDialog), findsNothing);
      expect(legalWrites, 1);
      expect(
        profile['accepted_privacy_version'],
        LegalConfig.currentPrivacyVersion,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      // The existing time-zone notice expires with a delayed future. Drain it
      // after disposing the app so it does not outlive this browser fixture.
      await tester.pump(const Duration(minutes: 5));
    },
  );

  testWidgets('an expired refresh in another tab preserves a fresh sign-in', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final auth = Supabase.instance.client.auth;
    await auth.signOut(scope: SignOutScope.local);
    profile['accepted_privacy_version'] = LegalConfig.currentPrivacyVersion;
    await tester.pumpWidget(
      MaterialApp(theme: AppTheme.lightTheme, home: const app.Root()),
    );
    await tester.pumpAndSettle();
    expect(find.byType(LoginScreen), findsOneWidget);

    final staleRequest = Completer<http.Request>();
    final staleResponse = Completer<http.Response>();
    final otherTab = SupabaseClient(
      authFixtureUrl,
      'fixture',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
      httpClient: MockClient((request) {
        expect(request.url.path, '/auth/v1/token');
        staleRequest.complete(request);
        return staleResponse.future;
      }),
    );
    addTearDown(otherTab.dispose);
    await otherTab.auth.setInitialSession(
      jsonEncode(session(refreshToken: 'expired-session', expiresIn: -60)),
    );
    final previousRefresh = expectLater(
      otherTab.auth.refreshSession(),
      throwsA(isA<AuthApiException>()),
    );
    final request = await staleRequest.future;

    final codeResult = await auth.verifyOTP(
      email: 'fixture@example.invalid',
      token: '654321',
      type: OtpType.email,
    );
    expect(codeResult.session?.refreshToken, 'new-session');
    await tester.pumpAndSettle();
    expect(find.byType(ShowListScreen), findsOneWidget);
    // Allow the browser's cross-tab channel to deliver the new session before
    // resolving the previous request. Widget fake time cannot deliver it.
    await tester.runAsync(() async {
      for (var attempt = 0; attempt < 30; attempt++) {
        if (otherTab.auth.currentSession?.refreshToken == 'new-session') return;
        await Future<void>.delayed(const Duration(milliseconds: 15));
      }
    });
    expect(otherTab.auth.currentSession?.refreshToken, 'new-session');

    staleResponse.complete(
      http.Response(
        jsonEncode({'code': 'session_expired', 'msg': 'Old session expired'}),
        400,
        request: request,
        headers: {
          'content-type': 'application/json',
          'x-supabase-api-version': '2024-01-01',
        },
      ),
    );
    await previousRefresh;
    expect(otherTab.auth.currentSession?.refreshToken, 'new-session');
    await tester.pumpAndSettle();
    expect(auth.currentSession?.refreshToken, 'new-session');
    expect(find.byType(ShowListScreen), findsOneWidget);
    expect(find.byType(LoginScreen), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(minutes: 5));
  });
}
