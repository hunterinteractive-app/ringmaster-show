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
import 'package:ringmaster_show/screens/admin/print_packs/check_in_generator_sheet.dart';
import 'package:ringmaster_show/screens/admin/print_packs/control_sheets_generator_sheet.dart';
import 'package:ringmaster_show/screens/admin/print_packs/coop_cards_generator_sheet.dart';
import 'package:ringmaster_show/screens/admin/print_packs/print_pack_wave.dart';
import 'package:ringmaster_show/screens/admin/print_packs/remark_cards_generator_sheet.dart';
import 'package:ringmaster_show/services/show_wave_schedule.dart';
import 'package:ringmaster_show/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _SaveDialog extends FileSelectorPlatform {
  _SaveDialog(this.directory);
  final Directory directory;
  File? file;

  @override
  Future<FileSaveLocation?> getSaveLocation({
    List<XTypeGroup>? acceptedTypeGroups,
    SaveDialogOptions options = const SaveDialogOptions(),
  }) async {
    file = File('${directory.path}/${options.suggestedName}');
    return FileSaveLocation(file!.path);
  }
}

void main() {
  const sectionId = '00000000-0000-0000-0000-000000000001';
  const showName = 'Houston Youth Breeding Rabbit Show';
  const section = {
    'id': sectionId,
    'letter': 'A',
    'kind': 'youth',
    'display_name': 'Youth Breeding Show',
  };
  const schedule = {
    'enabled': false,
    'waves': [
      {'id': 'one', 'wave_number': 1},
      {'id': 'two', 'wave_number': 2},
    ],
    'breeds': [
      {'species': 'rabbit', 'breed_name': 'Himalayan', 'wave_id': 'one'},
      {'species': 'rabbit', 'breed_name': 'Dutch', 'wave_id': 'two'},
    ],
  };
  final wave = PrintPackWave.forShow(
    houstonYouthBreedingShowId,
    ShowWaveSchedule.fromJson(schedule),
  ).last;
  final rows = [
    for (final (n, breed, tag) in [
      (1, 'Himalayan', 'ONEEAR'),
      (2, 'Dutch', 'TWOEAR'),
    ])
      {
        'id': 'entry-$n',
        'entry_id': 'entry-$n',
        'animal_id': '10000000-0000-4000-8000-${'$n'.padLeft(12, '0')}',
        'exhibitor_id': 'exhibitor-$n',
        'exhibitor_label': 'Exhibitor $n',
        'section_id': sectionId,
        'section_kind': 'youth',
        'section_letter': 'A',
        'species': 'rabbit',
        'breed': breed,
        'variety': 'Standard',
        'class_name': 'Senior',
        'sex': 'Buck',
        'tattoo': tag,
      },
  ];

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'https://wave-print-fixture.invalid',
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
          'get_show_wave_schedule' => schedule,
          'report_wave_checkin_entries' => throw StateError(
            'Printing saved waves must work with scheduling off.',
          ),
          'report_control_sheet_entries' ||
          'report_checkin_entries' => rows.skip(offset).toList(),
          'entries' when query['is_fur'] != null => [],
          'entries' => rows.skip(offset).toList(),
          'shows' => {
            'id': houstonYouthBreedingShowId,
            'name': showName,
            'start_date': '2027-03-06',
          },
          'show_sections' => [section],
          'show_animal_coop_numbers' when !query.containsKey('or') => [
            for (final (index, row) in rows.indexed.skip(offset))
              {
                'animal_id': row['animal_id'],
                'scope': 'youth',
                'coop_number': '${index + 1}',
              },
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

  test(
    'wave memberships match species and breed on the Houston Youth show',
    () {
      expect(wave.includes({'species': 'RABBIT', 'breed': ' Dutch '}), isTrue);
      expect(wave.includes({'species': 'cavy', 'breed': 'Dutch'}), isFalse);
      expect(
        wave.includes({'species': 'rabbit', 'breed': 'Himalayan'}),
        isFalse,
      );
      expect(
        PrintPackWave.forShow(
          'another-show',
          ShowWaveSchedule.fromJson(schedule),
        ),
        isEmpty,
      );
    },
  );

  testWidgets(
    'selected draft wave prints only its breeds in every PDF generator',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final directory = Directory.systemTemp.createTempSync('houston-wave-');
      final previous = FileSelectorPlatform.instance;
      final dialog = _SaveDialog(directory);
      FileSelectorPlatform.instance = dialog;
      addTearDown(() => directory.deleteSync(recursive: true));
      addTearDown(() => FileSelectorPlatform.instance = previous);

      Future<String> extract() async {
        final file = dialog.file;
        expect(
          file,
          isNotNull,
          reason: tester
              .widgetList<Text>(find.byType(Text))
              .map((t) => t.data)
              .whereType<String>()
              .join('\n'),
        );
        expect(file!.path, contains('_wave_2'));
        final result = await tester.runAsync(
          () => Process.run('pdftotext', [file.path, '-']),
        );
        expect(result!.exitCode, 0, reason: '${result.stderr}');
        final content = result.stdout as String;
        expect(content, contains('Wave 2'));
        expect(content, isNot(contains('Himalayan')));
        expect(content, isNot(contains('ONEEAR')));
        return content;
      }

      for (final (sheet, button) in [
        (
          ControlSheetsGeneratorSheet(
            showId: houstonYouthBreedingShowId,
            showName: showName,
            printWave: wave,
            sections: const [section],
            sectionId: sectionId,
            sectionIds: const [sectionId],
            sectionLabel: 'Youth Breeding Show',
            includeScratched: false,
            combineSections: false,
            youthFirst: true,
          ),
          'Generate PDF',
        ),
        (
          RemarkCardsGeneratorSheet(
            showId: houstonYouthBreedingShowId,
            showName: showName,
            printWave: wave,
            sections: const [section],
            includeScratched: false,
          ),
          'Generate PDF',
        ),
        (
          CoopCardsGeneratorSheet(
            showId: houstonYouthBreedingShowId,
            showName: showName,
            printWave: wave,
          ),
          'Save PDF',
        ),
        (
          CheckInGeneratorSheet(
            showId: houstonYouthBreedingShowId,
            showName: showName,
            printWave: wave,
            sections: const [section],
            sectionId: sectionId,
            sectionLabel: 'Youth Breeding Show',
            includeScratched: false,
            combineSections: false,
            pairOpenYouthByLetter: false,
            youthFirst: true,
          ),
          'Generate PDF',
        ),
      ]) {
        dialog.file = null;
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.lightTheme,
            home: Scaffold(body: sheet),
          ),
        );
        await tester.pumpAndSettle();
        final action = find.ancestor(
          of: find.text(button),
          matching: find.byWidgetPredicate(
            (widget) => widget is ButtonStyleButton,
          ),
        );
        final callback = tester.widget<ButtonStyleButton>(action).onPressed!;
        await tester.runAsync(
          () async => await Function.apply(callback, const []),
        );
        await tester.pumpAndSettle();
        final content = await extract();
        expect(content, contains('TWOEAR'), reason: '${sheet.runtimeType}');
      }

      dialog.file = null;
      await tester.runAsync(
        () => downloadBlankControlSheetsPdf(
          showId: houstonYouthBreedingShowId,
          showName: showName,
          sections: const [section],
          printWave: wave,
        ),
      );
      expect(await extract(), contains('Dutch'));
    },
    skip: Process.runSync('which', ['pdftotext']).exitCode != 0,
  );
}
