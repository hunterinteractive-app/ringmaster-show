import 'package:supabase/supabase.dart';
import 'package:ringmaster_show/reporting_core/assets/flutter_report_asset_loader.dart';
import 'package:ringmaster_show/services/show_addon_service.dart';
import 'package:ringmaster_show/services/show_addon_report_service.dart';
import '../closeout/data/closeout_repository.dart';
import '../closeout/data/report_data_reader.dart';
import '../closeout/data/loaders/paid_exhibitor_report_loader.dart';
import '../closeout/data/loaders/unpaid_balances_report_loader.dart';
import '../closeout/data/loaders/exhibitor_mailing_labels_loader.dart';
import '../closeout/data/loaders/entered_exhibitors_list_report_loader.dart';
import '../closeout/models/base/report_request.dart';
import '../closeout/models/unpaid/unpaid_balances_report_data.dart';
import '../closeout/models/base/report_file_result.dart';
import '../closeout/pdf/builders/paid_exhibitor_report_pdf.dart';
import '../closeout/pdf/builders/unpaid_balances_report_pdf.dart';
import '../closeout/pdf/builders/exhibitor_mailing_labels_pdf.dart';
import '../closeout/pdf/builders/entered_exhibitors_list_report_pdf.dart';
import 'print_pack_wave.dart';

enum PrintReport {
  paid('paid_exhibitor_report', 'Paid Exhibitor Report'),
  unpaid('unpaid_balances_report', 'Unpaid Exhibitor Balance'),
  labels('exhibitor_mailing_labels', 'Exhibitor Labels'),
  numbers('entered_exhibitors_list_report', 'Exhibitor Number Lookup Report'),
  addons(ShowAddonReportService.purchases, 'Add-On Purchases'),
  contests(ShowAddonReportService.registrations, 'Contest Registrations');

  const PrintReport(this.reportName, this.label);
  final String reportName, label;
}

class PrintReportAvailability {
  const PrintReportAvailability({
    this.reports = const {},
    this.labelModes = const {},
    this.errors = const [],
  });
  final Set<PrintReport> reports;
  final Set<MailingLabelMode> labelModes;
  final List<String> errors;
}

num _cents(Object? value) => num.tryParse('$value') ?? 0;

Set<MailingLabelMode> availablePrintLabelModes(
  List<ExhibitorMailingLabel> labels,
) => {
  if (labels.any(
    (r) => r.name.isNotEmpty && r.hasMailingAddress && r.address.isNotEmpty,
  ))
    MailingLabelMode.address,
  if (labels.any((r) => r.name.isNotEmpty && r.number.isNotEmpty))
    MailingLabelMode.exhibitorNumber,
};

class PrintReportsService {
  PrintReportsService(this.client);
  final SupabaseClient client;
  static const _assets = FlutterReportAssetLoader();

  Future<Set<String>?> _waveExhibitorIds(
    ReportRequest request,
    PrintPackWave? wave,
  ) async {
    if (wave == null) return null;
    final rows = await readAllReportPages(
      (from, to) async => List<Map<String, dynamic>>.from(
        await client
            .rpc(
              'report_checkin_entries',
              params: {
                'p_show_id': request.showId,
                'p_include_scratched': false,
                'p_section_id': null,
              },
            )
            .order('entry_id')
            .range(from, to),
      ),
    );
    final sections = request.sectionIds?.toSet();
    return {
      for (final row in rows)
        if ((sections == null || sections.contains(row['section_id'])) &&
            wave.includes(row))
          if (row['exhibitor_id'] case final String id when id.isNotEmpty) id,
    };
  }

  Future<PrintReportAvailability> available(
    ReportRequest request, {
    PrintPackWave? wave,
  }) async {
    final exhibitorIds = await _waveExhibitorIds(request, wave);
    if (exhibitorIds?.isEmpty == true) return const PrintReportAvailability();
    bool includes(Map<String, dynamic> row) =>
        exhibitorIds?.contains(row['exhibitor_id']) ?? true;
    final reports = <PrintReport>{};
    final modes = <MailingLabelMode>{};
    final errors = <String>[];
    Future<void> check(String label, Future<void> Function() load) async {
      try {
        await load();
      } catch (_) {
        errors.add(label);
      }
    }

    await Future.wait([
      if (request.sectionIds?.isNotEmpty == true) ...[
        check('Paid exhibitor report', () async {
          final balances = await CloseoutRepository(client)
              .loadShowExhibitorBalancesReport(
                request.showId,
                sectionIds: request.sectionIds,
              );
          if (balances.any(
            (row) =>
                includes(row) &&
                _cents(row['paid_online_cents']) +
                        _cents(row['paid_manual_cents']) -
                        _cents(row['refunded_cents']) >
                    0,
          )) {
            reports.add(PrintReport.paid);
          }
        }),
        check('Exhibitor reports', () async {
          final labels = await ExhibitorMailingLabelsLoader(
            client,
          ).load(request, exhibitorIds: exhibitorIds);
          if (labels.isNotEmpty) reports.add(PrintReport.numbers);
          modes.addAll(availablePrintLabelModes(labels));
          if (modes.isNotEmpty) reports.add(PrintReport.labels);
        }),
      ],
      check('Unpaid exhibitor report', () async {
        final balances = await CloseoutRepository(
          client,
        ).loadCurrentShowBalances(request.showId);
        if (balances.any(
          (row) => includes(row) && _cents(row['balance_due_cents']) > 0,
        )) {
          reports.add(PrintReport.unpaid);
        }
      }),
      check('Add-on and contest reports', () async {
        final rows = await ShowAddonService(
          client: client,
        ).registrations(showId: request.showId);
        if (rows.any((r) => includes(r) && r['kind'] == 'extra')) {
          reports.add(PrintReport.addons);
        }
        if (rows.any((r) => includes(r) && r['kind'] == 'contest')) {
          reports.add(PrintReport.contests);
        }
      }),
    ]);
    return PrintReportAvailability(
      reports: reports,
      labelModes: modes,
      errors: errors,
    );
  }

  Future<ReportFileResult> build(
    PrintReport report,
    ReportRequest request, {
    MailingLabelMode labelMode = MailingLabelMode.address,
    MailingLabelSort labelSort = MailingLabelSort.lastName,
    OutstandingBalanceFilter outstandingFilter = OutstandingBalanceFilter.all,
    PrintPackWave? wave,
  }) async {
    final exhibitorIds = await _waveExhibitorIds(request, wave);
    if (exhibitorIds?.isEmpty == true) {
      throw StateError('No exhibitors with active entries in ${wave!.name}.');
    }
    final showLabel = wave?.labelFor(request.showName ?? 'Show');
    final label =
        wave != null &&
            (report == PrintReport.paid || report == PrintReport.unpaid)
        ? '$showLabel (full-show balances)'
        : showLabel;
    final req = request.copyWith(
      reportName: report.reportName,
      showName: label,
    );
    switch (report) {
      case PrintReport.paid:
        final data = await PaidExhibitorReportLoader(
          CloseoutRepository(client),
        ).load(req, exhibitorIds: exhibitorIds);
        if (data.rows.isEmpty) {
          throw StateError('No paid exhibitors to report.');
        }
        return (await PaidExhibitorReportPdfBuilder.fromAssets(
          _assets,
        )).buildFile(data, req);
      case PrintReport.unpaid:
        final data = await UnpaidBalancesReportLoader(
          CloseoutRepository(client),
        ).load(req, filter: outstandingFilter, exhibitorIds: exhibitorIds);
        if (data.rows.isEmpty) {
          throw StateError('No unpaid exhibitor balances to report.');
        }
        return (await UnpaidBalancesReportPdfBuilder.fromAssets(
          _assets,
        )).buildFile(data, req);
      case PrintReport.labels:
        final file = await ExhibitorMailingLabelsPdf(assets: _assets).buildFile(
          await ExhibitorMailingLabelsLoader(
            client,
          ).load(req, exhibitorIds: exhibitorIds),
          req,
          mode: labelMode,
          sort: labelSort,
        );
        if (wave == null) return file;
        return ReportFileResult(
          fileName: file.fileName.replaceFirst(
            '.pdf',
            '${wave.fileSuffix}.pdf',
          ),
          mimeType: file.mimeType,
          bytes: file.bytes,
          metadata: file.metadata,
        );
      case PrintReport.numbers:
        final data = await EnteredExhibitorsListReportLoader(
          client,
        ).load(req, exhibitorIds: exhibitorIds);
        if (data.rows.isEmpty) {
          throw StateError('No entered exhibitors to report.');
        }
        return EnteredExhibitorsListReportPdf(
          assets: _assets,
        ).buildFile(data, req);
      case PrintReport.addons:
      case PrintReport.contests:
        final rows = await ShowAddonService(
          client: client,
        ).registrations(showId: req.showId);
        final data = ShowAddonReportData(
          showName: req.showName ?? '',
          reportName: report.reportName,
          entries: exhibitorIds == null
              ? rows
              : rows
                    .where((row) => exhibitorIds.contains(row['exhibitor_id']))
                    .toList(),
        );
        if (data.entries.isEmpty) {
          throw StateError('No ${report.label.toLowerCase()} to report.');
        }
        return data.pdf();
    }
  }
}
