import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase/supabase.dart';
import 'package:ringmaster_show/screens/admin/print_packs/print_reports_service.dart';
import 'package:ringmaster_show/screens/admin/print_packs/print_pack_wave.dart';
import 'package:ringmaster_show/screens/admin/closeout/models/base/report_request.dart';
import 'package:ringmaster_show/services/show_wave_schedule.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final request = ReportRequest(
    showId: 'show',
    showName: 'Sample Show',
    sectionIds: ['open-a', 'youth-b'],
    reportName: '',
    finalizeRunId: 'operational',
  );
  final defaultBalances = <Map<String, dynamic>>[
    {
      'source': 'entries',
      'exhibitor_id': 'exh',
      'exhibitor_name': 'Sample Exhibitor',
      'paid_online_cents': 500,
      'paid_manual_cents': 200,
      'refunded_cents': 100,
      'balance_due_cents': 400,
      'currency': 'USD',
      'entry_count': 2,
    },
  ];
  final entries = [
    {
      'id': 'entry',
      'exhibitor_id': 'exh',
      'exhibitors': {
        'id': 'exh',
        'display_name': 'Sample Exhibitor',
        'first_name': 'Sample',
        'last_name': 'Exhibitor',
        'exhibitor_number': 123,
        'address_line1': '1 Main St',
        'city': 'Sample City',
        'state': 'IN',
        'zip': '12345',
      },
    },
  ];
  final addons = [
    {
      'id': 'extra',
      'kind': 'extra',
      'name': 'Parking pass',
      'exhibitor_id': 'exh',
      'exhibitor_name': 'Sample Exhibitor',
      'quantity': 1,
      'unit_price_cents': 500,
      'payment_status': 'paid',
    },
    {
      'id': 'contest',
      'kind': 'contest',
      'name': 'Showmanship',
      'exhibitor_id': 'exh',
      'exhibitor_name': 'Sample Exhibitor',
      'quantity': 1,
      'unit_price_cents': 500,
      'payment_status': 'paid',
    },
  ];
  SupabaseClient client({
    bool failBalances = false,
    bool empty = false,
    List<Map<String, dynamic>>? balances,
    String showId = 'show',
  }) => SupabaseClient(
    'http://fixture.invalid',
    'test',
    httpClient: MockClient((r) async {
      Object body = [];
      final path = r.url.path;
      if (path.endsWith('/shows')) {
        body = {
          'id': showId,
          'name': 'Sample Show',
          'start_date': '2026-11-11',
        };
      } else if (path.endsWith('/show_sections')) {
        body = [
          {'id': 'open-a'},
          {'id': 'youth-b'},
        ];
      } else if (path.endsWith('/report_show_exhibitor_balances_scoped') ||
          path.endsWith('/report_current_show_balances')) {
        expect(jsonDecode(r.body)['p_show_id'], showId);
        expect(
          jsonDecode(r.body)['p_section_ids'],
          path.endsWith('/report_current_show_balances')
              ? null
              : ['open-a', 'youth-b'],
        );
        if (failBalances) {
          return http.Response(
            '{"message":"denied","code":"42501"}',
            403,
            request: r,
            headers: {'content-type': 'application/json'},
          );
        }
        body = balances ?? defaultBalances;
      } else if (path.endsWith('/entries')) {
        expect(r.url.queryParameters['show_id'], 'eq.$showId');
        expect(r.url.queryParameters['section_id'], 'in.("open-a","youth-b")');
        body = entries;
      } else if (path.endsWith('/get_show_addon_registrations')) {
        expect(jsonDecode(r.body)['p_show_id'], showId);
        body = addons;
      } else if (path.endsWith('/report_checkin_entries')) {
        expect(jsonDecode(r.body)['p_show_id'], showId);
        body = [
          {
            'entry_id': 'entry',
            'exhibitor_id': 'exh',
            'section_id': 'youth-b',
            'breed': 'Dutch',
            'species': 'rabbit',
          },
          {
            'entry_id': 'other-entry',
            'exhibitor_id': 'other',
            'section_id': 'youth-b',
            'breed': 'Himalayan',
            'species': 'rabbit',
          },
        ];
      } else {
        fail('Unexpected data request: $path');
      }
      if (empty ||
          (int.tryParse(r.url.queryParameters['offset'] ?? '0') ?? 0) > 0) {
        body = [];
      }
      return http.Response(
        jsonEncode(body),
        200,
        request: r,
        headers: {'content-type': 'application/json'},
      );
    }),
  );

  test('a submitted cart balance alone enables the unpaid report', () async {
    final c = client(
      balances: [
        {'source': 'cart', 'balance_due_cents': 200},
      ],
    );
    addTearDown(c.dispose);
    final available = await PrintReportsService(c).available(request);
    expect(available.reports, contains(PrintReport.unpaid));
    expect(available.reports, isNot(contains(PrintReport.paid)));
  });
  test('all six reports use scoped data and generate fresh PDFs', () async {
    final c = client();
    addTearDown(c.dispose);
    final service = PrintReportsService(c);
    final available = await service.available(request);
    expect(available.reports, PrintReport.values.toSet());
    expect(available.errors, isEmpty);
    for (final report in PrintReport.values) {
      final file = await service.build(report, request);
      expect(file.mimeType, 'application/pdf');
      expect(ascii.decode(file.bytes.take(5).toList()), '%PDF-');
      expect(file.bytes.length, greaterThan(1000));
    }
  });
  test(
    'all six report options honor Houston wave exhibitor membership',
    () async {
      final c = client(showId: houstonYouthBreedingShowId);
      addTearDown(c.dispose);
      final service = PrintReportsService(c);
      final scoped = request.copyWith(showId: houstonYouthBreedingShowId);
      final waves = PrintPackWave.forShow(
        houstonYouthBreedingShowId,
        ShowWaveSchedule(
          enabled: false,
          timezone: 'America/Chicago',
          waves: [
            ShowWave(id: 'one', number: 1),
            ShowWave(id: 'two', number: 2),
          ],
          breeds: [
            WaveBreed(species: 'rabbit', name: 'Dutch', waveId: 'one'),
            WaveBreed(species: 'rabbit', name: 'Himalayan', waveId: 'two'),
          ],
        ),
      );
      final first = await service.available(scoped, wave: waves.first);
      expect(first.reports, PrintReport.values.toSet());
      final second = await service.available(scoped, wave: waves.last);
      expect(second.reports, isEmpty);
      expect(second.errors, isEmpty);
      for (final report in PrintReport.values) {
        final file = await service.build(report, scoped, wave: waves.first);
        expect(file.bytes, isNotEmpty);
        if (report == PrintReport.labels) {
          expect(file.fileName, endsWith('_wave_1.pdf'));
        }
      }
    },
  );
  test('empty show hides every report', () async {
    final c = client(empty: true);
    addTearDown(c.dispose);
    final available = await PrintReportsService(c).available(request);
    expect(available.reports, isEmpty);
    expect(available.errors, isEmpty);
  });
  test(
    'payment failure does not hide available exhibitor and add-on reports',
    () async {
      final c = client(failBalances: true);
      addTearDown(c.dispose);
      final available = await PrintReportsService(c).available(request);
      expect(available.reports, {
        PrintReport.labels,
        PrintReport.numbers,
        PrintReport.addons,
        PrintReport.contests,
      });
      expect(
        available.errors,
        unorderedEquals(['Paid exhibitor report', 'Unpaid exhibitor report']),
      );
    },
  );
}
