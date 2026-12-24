@TestOn('vm')
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:ringmaster_show/screens/admin/print_packs/control_sheets_generator_sheet.dart';
import 'package:ringmaster_show/screens/admin/print_packs/print_pack_pdf_helpers.dart';
import 'package:ringmaster_show/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _showId = '00000000-0000-0000-0000-000000000001';
const _sectionId = '00000000-0000-0000-0000-000000000002';
const _houstonMeatPenShowId = '373e7ed1-5528-401d-90ed-8d9a12881d78';

List<Map<String, dynamic>> _entries(int buckCount) => [
  for (final (variety, sex, count, prefix, idOffset) in [
    ('Black', 'Buck', buckCount, 'BUCK', 1000),
    ('Black', 'Doe', 1, 'DOE', 2000),
    ('Castor', 'Buck', 1, 'CASTOR', 3000),
  ])
    for (var i = 1; i <= count; i++)
      {
        'entry_id':
            '00000000-0000-0000-0000-${(idOffset + i).toString().padLeft(12, '0')}',
        'section_id': _sectionId,
        'section_kind': 'open',
        'section_letter': 'A',
        'breed': 'Mini Rex',
        'species': 'rabbit',
        'variety': variety,
        'class_name': 'Senior',
        'sex': sex,
        'coop_number': '$i',
        'tattoo': '$prefix$i',
        'exhibitor_label': 'Test Exhibitor',
      },
];

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'https://control-sheet-page-break-fixture.invalid',
      publishableKey: 'test',
      authOptions: const FlutterAuthClientOptions(
        autoRefreshToken: false,
        detectSessionInUri: false,
        localStorage: EmptyLocalStorage(),
      ),
    );
  });
  tearDownAll(() => Supabase.instance.dispose());

  testWidgets('page break choices paginate the actual Control Sheets PDF', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: ColoredBox(
            color: AppColors.pageBackground,
            child: Builder(
              builder: (context) => AppTheme.gradientTextScope(
                context,
                child: const ControlSheetsGeneratorSheet(
                  showId: _showId,
                  showName: 'Mini Rex Test Show',
                  sections: [],
                  sectionId: _sectionId,
                  sectionIds: [_sectionId],
                  sectionLabel: 'Open A',
                  includeScratched: false,
                  combineSections: false,
                  youthFirst: false,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final generator = find.byType(ControlSheetsGeneratorSheet);
    final dropdown = find.widgetWithText(InputDecorator, 'Page breaks');

    Future<void> select(String label) async {
      await tester.ensureVisible(dropdown);
      await tester.tap(dropdown);
      await tester.pumpAndSettle();
      await tester.tap(find.text(label).last);
      await tester.pumpAndSettle();
    }

    final theme = await buildPrintPackPdfTheme();
    final dynamic state = tester.state(generator);
    pw.Document build(int buckCount, {bool qr = false, bool bubble = false}) =>
        state.buildPdf(
              _entries(buckCount),
              theme,
              includeQrCode: qr,
              bubbleSheet: bubble,
              cavySopSortMap: <String, Map<String, int>>{},
            )
            as pw.Document;

    int pageCount(pw.Document doc) => doc.document.pdfPageList.pages.length;

    expect(pageCount(build(1)), 1);
    await select('By Variety');
    expect(pageCount(build(1)), 2);
    await select('By Class');
    expect(pageCount(build(1)), 3);
    expect(tester.takeException(), isNull);

    await tester.runAsync(() async {
      final temp = await Directory.systemTemp.createTemp(
        'control-sheet-page-breaks-',
      );
      try {
        final hasPoppler =
            Process.runSync('which', ['pdftotext']).exitCode == 0;
        final output = Platform.environment['CONTROL_SHEET_PDF_OUTPUT'];
        for (final (name, qr, bubble) in [
          ('plain', false, false),
          ('qr', true, false),
          ('bubble', false, true),
        ]) {
          const buckCount = 55;
          final doc = build(buckCount, qr: qr, bubble: bubble);
          final total = pageCount(doc);
          expect(total, greaterThan(3), reason: name);
          final bytes = await doc.save();
          expect(bytes.length, greaterThan(1000));
          if (output != null) {
            await Directory(output).create(recursive: true);
            await File('$output/by-class-$name.pdf').writeAsBytes(bytes);
          }
          if (!hasPoppler) continue;

          final file = await File('${temp.path}/$name.pdf').writeAsBytes(bytes);
          final result = await Process.run('pdftotext', [
            '-layout',
            file.path,
            '-',
          ]);
          expect(result.exitCode, 0, reason: '${result.stderr}');
          final pages = (result.stdout as String)
              .split('\f')
              .where((page) => page.trim().isNotEmpty)
              .toList();
          expect(pages, hasLength(total));
          final longClassPageCount = total - 2;
          for (var i = 0; i < longClassPageCount; i++) {
            final page = pages[i];
            expect(
              page,
              contains('Class page ${i + 1} of $longClassPageCount'),
            );
            expect(page, contains('Mini Rex'));
            expect(page, contains('Black'));
            expect(page, contains('Senior'));
            expect(page, contains('Buck'));
            expect(page, contains('Ear #'));
            expect(page, isNot(contains('DOE1')));
            expect(page, isNot(contains('CASTOR1')));
          }
          expect(pages[longClassPageCount], contains('DOE1'));
          expect(pages.last, contains('CASTOR1'));
          for (final page in pages.skip(longClassPageCount)) {
            expect(page, contains('Class page 1 of 1'));
          }
          expect(
            RegExp(
              r'\bBUCK\d+\b',
            ).allMatches(pages.join()).map((match) => match[0]),
            [for (var i = 1; i <= buckCount; i++) 'BUCK$i'],
          );
        }
      } finally {
        await temp.delete(recursive: true);
      }
    });
  });

  testWidgets(
    'only Houston Youth Meat Pen prints empty Specials',
    (tester) async {
      final theme = await buildPrintPackPdfTheme();
      final rows = [
        {
          ..._entries(1).first,
          'breed': 'Himalayan',
          'uses_variety_awards': true,
          'uses_group_awards': true,
        },
      ];
      final awards = RegExp(r'\b(BOV|BOSV|BOG|BOSG|BOB|BOSB?)\b');

      for (final showId in [_houstonMeatPenShowId, _showId]) {
        final isHoustonMeatPen = showId == _houstonMeatPenShowId;
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.lightTheme,
            home: Scaffold(
              body: ControlSheetsGeneratorSheet(
                key: ValueKey(showId),
                showId: showId,
                showName:
                    'Houston Livestock Show and Rodeo - Youth Meat Pen Show',
                sections: const [],
                sectionId: _sectionId,
                sectionIds: const [_sectionId],
                sectionLabel: 'Open A',
                includeScratched: false,
                combineSections: false,
                youthFirst: false,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final dynamic state = tester.state(
          find.byType(ControlSheetsGeneratorSheet),
        );
        await tester.runAsync(() async {
          final temp = await Directory.systemTemp.createTemp(
            'control-specials-',
          );
          try {
            for (final (format, qr, bubble) in [
              ('plain', false, false),
              ('qr', true, false),
              ('bubble', false, true),
            ]) {
              final pw.Document document = state.buildPdf(
                rows,
                theme,
                includeQrCode: qr,
                bubbleSheet: bubble,
                cavySopSortMap: <String, Map<String, int>>{},
              );
              final file = await File(
                '${temp.path}/$format.pdf',
              ).writeAsBytes(await document.save());
              final result = await Process.run('pdftotext', [
                '-layout',
                file.path,
                '-',
              ]);
              expect(result.exitCode, 0, reason: '${result.stderr}');
              final page = result.stdout as String;
              expect(page, contains('Himalayan'), reason: format);
              expect(page, contains('Place'), reason: format);
              if (!bubble || !isHoustonMeatPen) {
                expect(page, contains('Specials'), reason: format);
              }
              expect(awards.hasMatch(page), !isHoustonMeatPen, reason: format);
              if (isHoustonMeatPen) {
                expect(page, isNot(contains('Best Sr')), reason: format);
              } else {
                expect(page, contains('Best of Breed'), reason: format);
                if (!bubble) expect(page, contains('Best Sr'), reason: format);
              }
            }
          } finally {
            await temp.delete(recursive: true);
          }
        });
      }
    },
    skip: Process.runSync('which', ['pdftotext']).exitCode != 0,
  );
}
