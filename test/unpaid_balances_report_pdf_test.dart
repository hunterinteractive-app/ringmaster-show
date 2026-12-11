import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ringmaster_show/reporting_core/assets/file_system_report_asset_loader.dart';
import 'package:ringmaster_show/screens/admin/closeout/models/base/report_request.dart';
import 'package:ringmaster_show/screens/admin/closeout/models/unpaid/unpaid_balances_report_data.dart';
import 'package:ringmaster_show/screens/admin/closeout/pdf/builders/unpaid_balances_report_pdf.dart';

void main() {
  final hasPoppler = Process.runSync('which', ['pdftotext']).exitCode == 0;

  test('unpaid PDF prints combined entries and the separate counts', () async {
    final builder = await UnpaidBalancesReportPdfBuilder.fromAssets(
      FileSystemReportAssetLoader(Directory('assets')),
    );
    final result = await builder.buildFile(
      UnpaidBalancesReportData(
        showName: 'Example Show',
        showDate: '',
        showLocation: '',
        currency: 'USD',
        rows: [
          UnpaidBalanceRow(
            exhibitorId: 'example',
            exhibitorName: 'Example Exhibitor',
            exhibitorType: 'adult',
            phone: '',
            sections: [
              SectionCountRow(label: 'Open A', count: 3807, furCount: 59),
            ],
            entryCount: 3807,
            furCount: 59,
            subtotal: 15346,
            showFee: 0,
            discount: 0,
            totalDue: 15346,
          ),
        ],
        totalExhibitors: 1,
        totalEntries: 3807,
        totalFurEntries: 59,
        grandTotalDue: 15346,
      ),
      ReportRequest(
        showId: 'example',
        reportName: 'unpaid_balances_report',
        finalizeRunId: '',
      ),
    );

    expect(result.bytes.length, greaterThan(1000));
    if (!hasPoppler) return;

    final directory = await Directory.systemTemp.createTemp('unpaid-report-');
    addTearDown(() => directory.delete(recursive: true));
    final file = await File(
      '${directory.path}/report.pdf',
    ).writeAsBytes(result.bytes);
    final extracted = await Process.run('pdftotext', [
      '-layout',
      file.path,
      '-',
    ]);
    expect(extracted.exitCode, 0, reason: extracted.stderr.toString());
    final text = extracted.stdout.toString();
    expect(text, matches(r'Open A: 3866\s+3866\s+\$15346\.00'));
    expect(text, matches(r'Total Entries\s+3,866'));
    expect(text, matches(r'Regular Entries\s+3,807'));
    expect(text, matches(r'Fur/Wool Entries\s+59'));
    expect(text, matches(r'Grand Balance Due\s+\$15346\.00'));
  });
}
