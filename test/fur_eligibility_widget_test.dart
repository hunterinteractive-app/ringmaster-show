import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:ringmaster_show/screens/admin/results/admin_results_entry_screen.dart';
import 'package:ringmaster_show/theme/app_theme.dart';

void main() {
  const breedDq = 'Breed entry disqualified: Overweight';
  String? reason;
  final saves = <Map<String, dynamic>>[];
  setUp(() {
    reason = breedDq;
    saves.clear();
  });
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://localhost:54321',
      publishableKey: 'test',
      authOptions: const FlutterAuthClientOptions(
        autoRefreshToken: false,
        detectSessionInUri: false,
        localStorage: EmptyLocalStorage(),
      ),
      httpClient: MockClient((request) async {
        final List<Map<String, dynamic>> reply;
        if (request.url.path.endsWith('/save_results_entry')) {
          final save = jsonDecode(request.body) as Map<String, dynamic>;
          saves.add(save);
          reply = [
            {'id': 'fur', 'result_status': save['p_result_status']},
          ];
        } else {
          reply = [
            {'entry_id': 'fur', 'blocked_reason': reason},
          ];
        }
        return http.Response(
          jsonEncode(reply),
          200,
          headers: {'content-type': 'application/json'},
          request: request,
        );
      }),
    );
  });
  tearDownAll(() => Supabase.instance.dispose());
  Future<void> open(
    WidgetTester tester, {
    String? savedStatus,
    String? savedPlacement,
    bool qr = false,
  }) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final entry = <String, dynamic>{
      'entry_id': 'fur',
      'species': 'rabbit',
      'breed': 'Rex',
      'variety': 'Colored',
      'sex': 'Buck',
      'class_name': 'Fur / Wool',
      'tattoo': 'R1',
      'is_fur': true,
      'result_status': savedStatus,
      'placement': savedPlacement,
      '_awards': <String>[],
    };
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showModalBottomSheet<void>(
                context: context,
                isScrollControlled: true,
                builder: (_) => ResultsEntrySheet(
                  showId: 'show',
                  entry: entry,
                  classEntries: [entry],
                  judges: const [],
                  availablePlacements: const ['1'],
                  shownCount: 1,
                  currentIndex: 0,
                  totalCount: 1,
                  breedClassSystems: const {},
                  finalAwardMode: 'bis_ris',
                  showsByGroup: false,
                  showsByVariety: false,
                  isFurOrWoolClass: true,
                  isQrEntryMode: qr,
                  writerName: qr ? 'Fixture writer' : null,
                  writerPhone: qr ? '3175550134' : null,
                ),
              ),
              child: const Text('Open Fur / Wool'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open Fur / Wool'));
    await tester.pumpAndSettle();
  }

  Future<void> tapVisible(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  testWidgets('a breed DQ preselects the editable Fur / Wool result', (
    tester,
  ) async {
    await open(tester, qr: true);
    final notice = find.text('$breedDq. You can change the Fur / Wool result.');
    final foreground = tester.widget<Text>(notice).style!.color!;
    final background = tester
        .widget<Container>(
          find.ancestor(of: notice, matching: find.byType(Container)).first,
        )
        .color!;
    expect(
      (background.computeLuminance() + .05) /
          (foreground.computeLuminance() + .05),
      greaterThanOrEqualTo(4.5),
    );
    expect(find.text('Disqualified - Weight'), findsOneWidget);
    expect(find.text('Placement'), findsNothing);
    await tapVisible(
      tester,
      find.widgetWithText(DropdownButtonFormField<String>, 'Result Status'),
    );
    await tapVisible(tester, find.text('Shown').last);
    await tapVisible(
      tester,
      find.widgetWithText(DropdownButtonFormField<String>, 'Placement'),
    );
    await tapVisible(tester, find.text('1').last);
    await tapVisible(tester, find.text('Save'));
    expect(saves.single['p_result_status'], 'Shown');
    expect(saves.single['p_placement'], '1');
    expect(saves.single['p_is_disqualified'], false);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'a saved fur placement takes precedence over the breed DQ default',
    (tester) async {
      await open(tester, savedStatus: 'Shown', savedPlacement: '1');
      expect(find.text('Shown'), findsOneWidget);
      expect(find.text('Placement'), findsOneWidget);
      expect(find.text('1'), findsOneWidget);
    },
  );
  testWidgets('unjudged breed still blocks Fur / Wool placement', (
    tester,
  ) async {
    reason = 'Record the breed judging result first.';
    await open(tester);
    expect(
      find.text(
        'Fur / Wool unavailable: Record the breed judging result first.',
      ),
      findsOneWidget,
    );
    expect(find.text('Placement'), findsNothing);
  });
  testWidgets('eligible breed enables fur placement', (tester) async {
    reason = null;
    await open(tester);
    expect(find.text('Placement'), findsOneWidget);
    expect(find.textContaining('Fur / Wool unavailable:'), findsNothing);
  });
}
