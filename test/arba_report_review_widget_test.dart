@TestOn('browser')
library;

import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ringmaster_show/screens/admin/show_closeout_v2_preview.dart';
import 'package:ringmaster_show/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  const reviewedAt = '2026-12-09T21:30:00Z';
  final reviews = <Map<String, dynamic>>[];
  var generationA = 1;
  var rejectPdfB = true;
  var rejectReviewA = true;
  var sends = 0;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({
      'closeout_v2_selected_step_fixture': 7,
    });
    await Supabase.initialize(
      url: 'https://fixture.invalid',
      publishableKey: 'fixture-key',
      authOptions: const FlutterAuthClientOptions(
        autoRefreshToken: false,
        detectSessionInUri: false,
        localStorage: EmptyLocalStorage(),
      ),
      httpClient: MockClient((request) async {
        final path = request.url.pathSegments.last;
        final query = request.url.queryParameters;
        Object? payload = [];
        var status = 200;
        switch (path) {
          case 'show_sections':
            payload = [
              {'id': 'section-a'},
              {'id': 'section-b'},
            ];
          case 'show_report_artifacts':
            payload = [
              for (final letter in ['A', 'B'])
                {
                  'id': 'pdf-$letter',
                  'report_name': 'arba_report',
                  'artifact_status': 'generated',
                  'is_current': true,
                  'generation': letter == 'A' ? generationA : 1,
                  'storage_bucket': 'reports',
                  'storage_path': '$letter.pdf',
                  'file_name': 'arba-$letter.pdf',
                  'metadata': {
                    'section_id': 'section-${letter.toLowerCase()}',
                    'scope': 'OPEN',
                    'show_letter': letter,
                  },
                },
            ];
          case 'show_closeout_state':
            payload = [
              {
                'exhibitor_emails_sent_at': reviewedAt,
                'club_reports_sent_at': reviewedAt,
              },
            ];
          case 'get_closeout_dashboard_scoped_for_species':
          case 'show_results_blocking_entry_issues_scoped':
            payload = <String, dynamic>{};
          case 'show_sanctions':
            if (query['select'] == 'sweepstakes_email') {
              payload = [
                {'sweepstakes_email': 'arba@example.test'},
              ];
            }
          case 'arba_report_reviews':
            if (request.method == 'POST') {
              final row = jsonDecode(request.body) as Map<String, dynamic>;
              expect(row.keys.toSet(), {'artifact_id', 'generation'});
              if (row['artifact_id'] == 'pdf-A' && rejectReviewA) {
                return http.Response(
                  '{"message":"Review save temporarily unavailable"}',
                  400,
                  request: request,
                );
              }
              reviews.add({...row, 'reviewed_at': reviewedAt});
              return http.Response('', 201, request: request);
            }
            payload = [
              for (final row in reviews)
                if ((query['artifact_id']?.startsWith('eq.') != true ||
                        query['artifact_id'] == "eq.${row['artifact_id']}") &&
                    (query['generation'] == null ||
                        query['generation'] == "eq.${row['generation']}"))
                  row,
            ];
          case 'A.pdf':
          case 'B.pdf':
            if (path == 'B.pdf' && rejectPdfB) {
              return http.Response(
                '{"message":"File unavailable"}',
                404,
                request: request,
              );
            }
            return http.Response(
              '%PDF-1.7',
              200,
              headers: {'content-type': 'application/pdf'},
              request: request,
            );
          case 'send-report-email':
            sends++;
            status = 400;
        }
        if ((request.headers['Accept'] ?? '').contains('pgrst.object') &&
            payload is List &&
            payload.length == 1) {
          payload = payload.single;
        }
        return http.Response(
          jsonEncode(payload),
          status,
          request: request,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
  });
  tearDownAll(() => Supabase.instance.dispose());

  testWidgets(
    'Step 8 saves successful views and asks again only for a new PDF',
    (tester) async {
      tester.view.physicalSize = const Size(390, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final anchorConstructor = globalContext['HTMLAnchorElement'] as JSObject;
      final anchorPrototype = anchorConstructor['prototype'] as JSObject;
      final originalClick = anchorPrototype['click'] as JSFunction;
      final browserDownloads = <(String, int)>[];
      anchorPrototype['click'] = ((JSObject anchor) {
        final file = (anchor['download'] as JSString).toDart;
        if (file.startsWith('arba-')) {
          browserDownloads.add((file, reviews.length));
        } else {
          originalClick.callAsFunction(anchor);
        }
      }).toJSCaptureThis;
      addTearDown(() => anchorPrototype['click'] = originalClick);

      Future<void> openStep() async {
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.lightTheme,
            home: const ShowCloseoutV2PreviewPage(
              showId: 'fixture',
              showName: 'Report review fixture',
              canFinalizeShow: true,
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      Future<void> tapLabel(String label) async {
        final labels = find.text(label);
        expect(labels, findsWidgets, reason: label);
        final finder = labels.last;
        await Scrollable.ensureVisible(tester.element(finder), alignment: .5);
        await tester.pumpAndSettle();
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      final send = find.text('Send All ARBA Reports');
      await openStep();
      expect(send, findsNothing);
      await tapLabel('View Rabbit Open A');
      expect(browserDownloads.single, ('arba-A.pdf', 0));
      expect(
        find.textContaining('its review could not be saved'),
        findsOneWidget,
      );
      expect(send, findsNothing);

      rejectReviewA = false;
      await tapLabel('View Rabbit Open A');
      expect(reviews.single['artifact_id'], 'pdf-A');
      expect(browserDownloads.last, ('arba-A.pdf', 1));
      expect(find.text('Viewed Rabbit Open A'), findsOneWidget);
      await tapLabel('View Rabbit Open B');
      expect(browserDownloads, hasLength(2));
      expect(reviews, hasLength(1));
      expect(send, findsNothing);

      rejectPdfB = false;
      await tapLabel('View Rabbit Open B');
      expect(reviews, hasLength(2));
      expect(browserDownloads.last, ('arba-B.pdf', 2));
      expect(send, findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await openStep();
      expect(find.text('Viewed Rabbit Open A'), findsOneWidget);
      expect(find.text('Viewed Rabbit Open B'), findsOneWidget);
      expect(send, findsOneWidget);

      await tapLabel('Send All ARBA Reports');
      final dialog = tester.element(find.byType(AlertDialog));
      final dialogTheme = Theme.of(dialog);
      final background = dialogTheme.dialogTheme.backgroundColor!;
      final body = dialogTheme.dialogTheme.contentTextStyle!.color!;
      expect(
        (background.computeLuminance() + .05) / (body.computeLuminance() + .05),
        greaterThanOrEqualTo(4.5),
      );
      generationA = 2;
      await tapLabel('Send Reports');
      expect(sends, 0);
      expect(send, findsNothing);
      expect(find.text('View Rabbit Open A'), findsOneWidget);
      expect(find.text('Viewed Rabbit Open B'), findsOneWidget);

      await tapLabel('View Rabbit Open A');
      expect(reviews.last, containsPair('generation', 2));
      expect(send, findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );
}
