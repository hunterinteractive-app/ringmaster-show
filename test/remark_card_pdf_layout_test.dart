import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:ringmaster_show/screens/admin/print_packs/print_pack_ear_numbers.dart';
import 'package:ringmaster_show/screens/admin/print_packs/remark_cards_pdf.dart';

void main() {
  final hasPoppler = Process.runSync('which', ['pdftotext']).exitCode == 0;
  for (final (runners, blankEar) in [
    (true, false),
    (false, false),
    (true, true),
  ]) {
    test(
      'remark cards fit with runners=$runners and blank ear fields=$blankEar',
      () async {
        pw.Font font(String name) => pw.Font.ttf(
          ByteData.sublistView(
            File('assets/fonts/$name.ttf').readAsBytesSync(),
          ),
        );
        final theme = pw.ThemeData.withFont(
          base: font('NotoSans-Regular'),
          bold: font('NotoSans-Bold'),
        );
        final rows = List.generate(
          3,
          (i) => <String, dynamic>{
            'tattoo': 'EAR$i',
            'coop_number': blankEar ? ['1 A', '1 B', '2 A'][i] : 'COOP$i',
            if (blankEar) blankPrintedEarNumber: true,
            'exhibitor_label': 'Test Exhibitor',
            'breed': 'American Fuzzy Lop',
            'variety': 'Broken',
            'class_name': 'Senior',
            'sex': 'Doe',
          },
        );
        final doc = RemarkCardsPdfBuilder(
          showName: 'North Country R&CBA Triple Fall Show',
          includeRunnerCards: runners,
        ).build(entries: rows, theme: theme, showDateLabel: '09/12/2026');
        final dir = Directory.systemTemp.createTempSync('remark-card-layout-');
        addTearDown(() => dir.deleteSync(recursive: true));
        final file = File('${dir.path}/remark-cards.pdf');
        await file.writeAsBytes(await doc.save());
        final result = await Process.run('pdftotext', [
          '-bbox',
          file.path,
          '-',
        ]);
        expect(result.exitCode, 0);
        final xml = result.stdout.toString();
        expect(RegExp('<page ').allMatches(xml).length, 2);
        expect(RegExp('>DETACHABLE<').allMatches(xml).length, runners ? 3 : 0);
        if (blankEar) {
          final layout = await Process.run('pdftotext', [
            '-layout',
            file.path,
            '-',
          ]);
          expect(layout.exitCode, 0);
          for (final coop in ['1 A', '1 B', '2 A']) {
            expect(
              RegExp(
                'Coop No\\.\\s+$coop\\b',
              ).allMatches(layout.stdout as String),
              hasLength(2),
            );
          }
        }
        for (var i = 0; i < 3; i++) {
          expect(
            RegExp('>EAR$i<').allMatches(xml).length,
            blankEar
                ? 0
                : runners
                ? 2
                : 1,
          );
          if (!blankEar) {
            expect(RegExp('>COOP$i<').allMatches(xml).length, runners ? 2 : 1);
          }
        }
        for (final match in RegExp('yMax="([0-9.]+)"').allMatches(xml)) {
          expect(
            double.parse(match[1]!),
            lessThanOrEqualTo(592.1),
            reason: 'Text must remain inside the bottom page margin',
          );
        }
      },
      skip: hasPoppler ? false : 'Install Poppler to verify PDF text positions',
    );
  }
}
