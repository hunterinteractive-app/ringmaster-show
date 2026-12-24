@TestOn('vm')
library;

// ignore_for_file: depend_on_referenced_packages
import 'dart:convert';
import 'dart:io';

import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ringmaster_show/screens/admin/closeout/models/coop_cards/coop_cards_report_data.dart';
import 'package:ringmaster_show/screens/admin/print_packs/coop_cards_generator_sheet.dart';
import 'package:ringmaster_show/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _SaveDialog extends FileSelectorPlatform {
  _SaveDialog(this.folder);

  final Directory folder;
  File? file;

  @override
  Future<FileSaveLocation?> getSaveLocation({
    List<XTypeGroup>? acceptedTypeGroups,
    SaveDialogOptions options = const SaveDialogOptions(),
  }) async {
    final destination = File('${folder.path}/${options.suggestedName!}');
    file = destination;
    return FileSaveLocation(destination.path);
  }
}

void main() {
  const showId = 'fixture-show';
  const showName = 'Coop Order Test';
  final entries = [
    for (final (number, breed, exhibitorId, name, scope) in [
      (1, 'New Zealand', 'ex-a', 'Amy Shared', 'open'),
      (2, 'Californian', 'ex-b', 'Amy Shared', 'open'),
      (3, 'New Zealand', 'ex-z', 'Zoe Baker', 'open'),
      (4, 'Californian', 'ex-a', 'Amy Shared', 'open'),
      (5, 'Californian', 'ex-z', 'Zoe Baker', 'youth'),
      (6, 'New Zealand', 'ex-b', 'Amy Shared', 'youth'),
    ])
      {
        'id': 'entry-$number',
        'animal_id': '00000000-0000-0000-0000-${'$number'.padLeft(12, '0')}',
        'exhibitor_id': exhibitorId,
        'exhibitor_label': name,
        'section_id': scope,
        'section_kind': scope,
        'species': 'rabbit',
        'breed': breed,
        'class_name': 'Senior',
        'sex': 'Buck',
        'tattoo': 'TESTEAR$number',
      },
  ];
  var hasEntries = true;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'https://coop-order-fixture.invalid',
      publishableKey: 'test',
      authOptions: const FlutterAuthClientOptions(
        autoRefreshToken: false,
        detectSessionInUri: false,
        localStorage: EmptyLocalStorage(),
      ),
      httpClient: MockClient((request) async {
        final query = request.url.queryParameters;
        final offset = int.parse(query['offset'] ?? '0');
        final Object data = switch (request.url.pathSegments.last) {
          'shows' => {
            'id': showId,
            'name': showName,
            'secretary_name': 'Test Secretary',
            'secretary_address': '1 Test Street',
            'secretary_phone': '555-0101',
            'secretary_email': 'secretary@example.test',
          },
          'show_sections' => [
            for (final (rank, kind) in ['open', 'youth'].indexed)
              {'id': kind, 'kind': kind, 'letter': 'A', 'sort_order': rank},
          ],
          'report_checkin_entries' ||
          'entries' => hasEntries ? entries.skip(offset).toList() : [],
          'show_animal_coop_numbers' when !query.containsKey('or') => [
            for (final (index, entry) in entries.indexed)
              if (query['scope'] == null ||
                  query['scope'] == 'eq.${entry['section_kind']}')
                {
                  'animal_id': entry['animal_id'],
                  'scope': entry['section_kind'],
                  'coop_number': '${index + 1}',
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
  });

  tearDownAll(() => Supabase.instance.dispose());

  testWidgets(
    'the coop card generator groups saved cards and keeps the selected scope',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final folder = Directory.systemTemp.createTempSync('coop-order-');
      addTearDown(() => folder.deleteSync(recursive: true));
      final previousDialog = FileSelectorPlatform.instance;
      final dialog = _SaveDialog(folder);
      FileSelectorPlatform.instance = dialog;
      addTearDown(() => FileSelectorPlatform.instance = previousDialog);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: Container(
              decoration: const BoxDecoration(gradient: AppGradients.page),
              child: Builder(
                builder: (context) => AppTheme.gradientTextScope(
                  context,
                  child: const CoopCardsGeneratorSheet(
                    showId: showId,
                    showName: showName,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final sheet = find.byType(CoopCardsGeneratorSheet);
      final dropdown = find.widgetWithText(InputDecorator, 'Arrange cards by');
      final decoration = tester.widget<InputDecorator>(dropdown).decoration;
      final controlTheme = Theme.of(tester.element(dropdown));
      final fill =
          decoration.fillColor ?? controlTheme.inputDecorationTheme.fillColor!;
      final button = tester.widget<DropdownButton<CoopCardOrder>>(
        find.ancestor(
          of: dropdown,
          matching: find.byType(DropdownButton<CoopCardOrder>),
        ),
      );
      final saveButton = find.descendant(
        of: sheet,
        matching: find.byWidgetPredicate((widget) => widget is OutlinedButton),
      );
      final secondaryTheme = Theme.of(tester.element(saveButton));

      void expectReadable(Color dark, Color light) {
        expect(
          (light.computeLuminance() + .05) / (dark.computeLuminance() + .05),
          greaterThanOrEqualTo(4.5),
        );
      }

      expectReadable(decoration.labelStyle!.color!, fill);
      expectReadable(decoration.floatingLabelStyle!.color!, fill);
      expectReadable(
        AppColors.pageBackgroundMid,
        secondaryTheme.outlinedButtonTheme.style!.foregroundColor!.resolve({})!,
      );
      expect(
        find.descendant(of: dropdown, matching: find.text('Coop number')),
        findsOneWidget,
      );

      Future<void> choose(String label) async {
        await tester.ensureVisible(dropdown);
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

      Future<void> save() async {
        await tester.ensureVisible(saveButton);
        final onPressed = tester.widget<OutlinedButton>(saveButton).onPressed!;
        await tester.runAsync(() async {
          await Function.apply(onPressed, const []);
        });
        await tester.pumpAndSettle();
      }

      Future<void> expectOutput(String suffix, List<int> orderedEars) async {
        await save();
        expect(find.textContaining('Coop cards saved to'), findsOneWidget);
        final file = dialog.file!;
        expect(file.path, endsWith('_coop_cards_$suffix.pdf'));
        final extracted = await tester.runAsync(
          () => Process.run('pdftotext', ['-raw', file.path, '-']),
        );
        expect(extracted!.exitCode, 0, reason: '${extracted.stderr}');
        final text = extracted.stdout as String;
        expect(
          RegExp(r'TESTEAR(\d+)').allMatches(text).map((m) => int.parse(m[1]!)),
          orderedEars,
        );
        expect(
          text.split('\f').where((page) => page.trim().isNotEmpty),
          hasLength((orderedEars.length / 4).ceil()),
        );
      }

      await expectOutput('all', [1, 2, 3, 4, 5, 6]);
      await choose('Breed');
      await expectOutput('all_by_breed', [2, 4, 5, 1, 3, 6]);
      await choose('Exhibitor');
      await expectOutput('all_by_exhibitor', [1, 4, 2, 6, 3, 5]);

      final youth = find.descendant(of: sheet, matching: find.text('Youth'));
      await tester.ensureVisible(youth);
      await tester.tap(youth);
      await tester.pumpAndSettle();
      await expectOutput('youth_by_exhibitor', [6, 5]);

      hasEntries = false;
      await save();
      final error = find.textContaining(
        'No Youth coop cards with active entries',
      );
      final panel = tester.widget<Container>(
        find.ancestor(of: error, matching: find.byType(Container)).first,
      );
      expectReadable(
        tester.widget<Text>(error).style!.color!,
        (panel.decoration! as BoxDecoration).color!,
      );
      expect(tester.takeException(), isNull);
    },
    skip: Process.runSync('which', ['pdftotext']).exitCode != 0,
  );
}
