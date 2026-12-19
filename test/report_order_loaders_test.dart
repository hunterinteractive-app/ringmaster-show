import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase/supabase.dart';
import 'package:ringmaster_show/screens/admin/closeout/data/closeout_repository.dart';
import 'package:ringmaster_show/screens/admin/closeout/data/loaders/check_in_sheet_report_loader.dart';
import 'package:ringmaster_show/screens/admin/closeout/data/loaders/details_by_breed_report_loader.dart';
import 'package:ringmaster_show/screens/admin/closeout/data/loaders/breed_results_detail_report_loader.dart';
import 'package:ringmaster_show/screens/admin/closeout/data/loaders/judge_report_loader.dart';
import 'package:ringmaster_show/screens/admin/closeout/data/loaders/breed_awards_overview_loader.dart';
import 'package:ringmaster_show/screens/admin/closeout/models/base/report_request.dart';
import 'package:ringmaster_show/screens/admin/closeout/utils/breed_results_detail_order.dart';
import 'package:ringmaster_show/reporting_core/assets/file_system_report_asset_loader.dart';
import 'package:ringmaster_show/screens/admin/closeout/pdf/builders/check_in_sheet_report_pdf.dart';
import 'package:ringmaster_show/screens/admin/closeout/pdf/builders/details_by_breed_report_pdf.dart';
import 'package:ringmaster_show/screens/admin/closeout/pdf/builders/breed_results_detail_report_pdf.dart';

const varieties = ['Lilac', 'Blue', 'Chocolate', 'Black'];
final expected = [
  for (final v in varieties)
    for (final age in ['Senior', 'Junior'])
      for (final sex in ['Buck', 'Doe']) '$v $age $sex',
];
final section = {
  'id': 'section',
  'kind': 'open',
  'letter': 'A',
  'sort_order': 1,
  'is_enabled': true,
};
List<Map<String, dynamic>> entryRows() => [
  for (final (rank, v) in varieties.indexed)
    for (final age in ['Junior', 'Senior'])
      for (final sex in ['Doe', 'Buck'])
        {
          'id': '$v $age $sex',
          'entry_id': '$v $age $sex',
          'section_id': 'section',
          'show_sections': section,
          'section_kind': 'open',
          'section_letter': 'A',
          'section_sort_order': 1,
          'species': 'rabbit',
          'breed': 'Tan',
          'breed_name': 'Tan',
          'variety': v,
          'variety_name': v,
          'variety_sort_order': rank + 1,
          'class_name': age,
          'sex': sex,
          'tattoo': '$v $age $sex',
          'exhibitor_id': 'exhibitor',
          'exhibitor_label': 'Ordering Tester',
          'exhibitor_name': 'Ordering Tester',
          'placement': 1,
          'is_shown': true,
          'is_disqualified': false,
          'is_fur': false,
          'judged_by_show_judge_id': 'judge',
        },
].reversed.toList();

SupabaseClient fixture({bool cavy = false, String? breed}) => SupabaseClient(
  'http://fixture.invalid',
  'key',
  authOptions: const AuthClientOptions(autoRefreshToken: false),
  httpClient: MockClient((request) async {
    final name = request.url.pathSegments.last;
    final single = request.headers['Accept']?.contains('object') == true;
    Object? data = [];
    switch (name) {
      case 'shows':
        data = [
          {
            'id': 'show',
            'name': 'Ordering Test',
            'start_date': '2026-10-24',
            'coop_numbering_mode': 'separate',
          },
        ];
      case 'show_sections':
        data = [section];
      case 'get_show_wave_schedule':
        data = {'enabled': false, 'waves': [], 'breeds': []};
      case 'exhibitors':
        data = [
          {'id': 'exhibitor', 'display_name': 'Ordering Tester'},
        ];
      case 'report_checkin_entries':
      case 'report_results_entry_rows_dated':
      case 'report_results_entry_rows_for_breed_detail_dated':
        data = entryRows();
      case 'entries':
        data = [
          for (final row in entryRows())
            Map<String, dynamic>.from(row)..remove('variety_sort_order'),
        ];
      case 'breeds':
        data = [
          {'id': 'tan', 'name': 'Tan', 'species': 'rabbit'},
        ];
      case 'varieties':
        data = [
          for (final (i, v) in varieties.indexed)
            {'id': v, 'breed_id': 'tan', 'name': v, 'sort_order': i + 1},
        ];
      case 'show_judges':
        data = [
          {'id': 'judge', 'judge_id': 'judge', 'name': 'Test Judge'},
        ];
      case 'judges':
        data = [
          {'id': 'judge', 'name': 'Test Judge'},
        ];
      case 'entry_awards':
      case 'report_results_awards_for_breed_detail':
        data = [
          for (final row in entryRows().where(
            (r) => r['class_name'] == 'Senior' && r['sex'] == 'Buck',
          ))
            {
              'id': row['id'],
              'entry_id': row['id'],
              'award_code': 'BOV',
              'entries': row,
              'breed': 'Tan',
              'variety': row['variety'],
              'exhibitor_label': 'Ordering Tester',
            },
        ];
    }
    if (breed == 'Himalayan') {
      switch (name) {
        case 'entries':
          data = _himalayanReportRows();
        case 'report_results_entry_rows_dated':
        case 'report_results_entry_rows_for_breed_detail_dated':
          data = [
            for (final entry in _himalayanReportRows())
              {...entry, 'result_status': entry['result_status'] ?? 'Shown'},
          ];
        case 'breeds':
          data = [
            {'id': 'himalayan', 'name': 'Himalayan', 'species': 'rabbit'},
          ];
        case 'varieties':
          data = [
            {
              'id': 'black',
              'breed_id': 'himalayan',
              'name': 'Black',
              'sort_order': 1,
            },
          ];
        case 'entry_awards':
          data = [
            {'entry_id': 'JR1', 'award_code': 'BJB'},
            {'entry_id': 'JR1', 'award_code': 'BJV'},
            {'entry_id': 'SR1', 'award_code': 'Best Senior of Breed'},
          ];
        case 'report_results_awards_for_breed_detail':
          data = [
            {..._himalayanReportRows().first, 'award_code': 'BOB'},
            {
              ..._himalayanReportRows().first,
              'award_code': 'Best Junior of Breed',
            },
          ];
        case 'sweepstakes_entry_results':
          data = [
            {'entry_id': 'JR1', 'placement': 1, 'points_earned': 6},
          ];
      }
    }
    if (breed == 'Czech Frosty') {
      final rows = _czechFrostyReportRows();
      switch (name) {
        case 'entries':
        case 'report_results_entry_rows_dated':
        case 'report_results_entry_rows_for_breed_detail_dated':
          data = rows;
        case 'breeds':
          data = [
            {'id': 'czech-frosty', 'name': 'Czech Frosty', 'species': 'rabbit'},
          ];
        case 'varieties':
          data = [
            {'id': 'standard', 'breed_id': 'czech-frosty', 'name': 'Standard'},
          ];
        case 'report_results_awards_for_breed_detail':
          data = [
            {...rows.first, 'award_code': 'BOB'},
            {...rows[8], 'award_code': 'BOSB'},
          ];
        case 'sweepstakes_entry_results':
          data = [
            {'entry_id': 'CF1', 'points_source': 'BOB', 'points': 18},
            {'entry_id': 'CF9', 'points_source': 'BOSB', 'points': 9},
          ];
      }
    }
    if (cavy &&
        (name == 'entry_awards' ||
            name == 'report_results_awards_for_breed_detail')) {
      data = [];
    }
    if (cavy &&
        data is List &&
        data.isNotEmpty &&
        data.first is Map &&
        (data.first as Map).containsKey('entry_id') &&
        name != 'entry_awards') {
      data = [
        for (final v in ['Agouti', 'Self'])
          for (final age in ['Senior', 'Intermediate', 'Junior'])
            for (final sex in ['Sow', 'Boar'])
              {
                ...entryRows().first,
                'id': '$v $age $sex',
                'entry_id': '$v $age $sex',
                'breed': 'Teddy Satin',
                'breed_name': 'Teddy Satin',
                'species': 'cavy',
                'variety': v,
                'variety_name': v,
                'class_name': age,
                'sex': sex,
                'tattoo': '$v $age $sex',
              },
      ];
    }
    if (data is List) {
      final offset =
          int.tryParse(request.url.queryParameters['offset'] ?? '') ?? 0;
      final limit =
          int.tryParse(request.url.queryParameters['limit'] ?? '') ?? 1000;
      data = data.skip(offset).take(limit).toList();
      if (single) data = data.isEmpty ? null : data.first;
    }
    return http.Response(
      jsonEncode(data),
      200,
      request: request,
      headers: {'content-type': 'application/json'},
    );
  }),
);

List<Map<String, dynamic>> _himalayanReportRows() => [
  for (final (id, name, age, placement, status, dqReason) in [
    ('JR1', 'Top Exhibitor', 'Junior', 1, 'Shown', null),
    ('SR1', 'Senior Exhibitor', 'Senior', 1, 'Shown', null),
    ('JR6', 'Sixth Place Exhibitor', 'Junior', 6, 'Shown', null),
    (
      'DQ1',
      'DQ Only Exhibitor',
      'Junior',
      null,
      'Disqualified - Wrong Class',
      'Wrong Class',
    ),
    (
      'DQ2',
      'Top Exhibitor',
      'Senior',
      null,
      'Disqualified - Overweight',
      'Overweight',
    ),
    ('DQ3', 'Tattoo Exhibitor', 'Junior', 2, 'DQ - Wrong Tattoo', null),
    ('DQ4', 'Sex DQ Exhibitor', 'Junior', null, 'Shown', 'Wrong Sex'),
    (
      'DQ5',
      'Variety DQ Exhibitor',
      'Senior',
      null,
      'Disqualified - Wrong Variety',
      null,
    ),
    (
      'DQ6',
      'Scratched Exhibitor',
      'Junior',
      null,
      'Disqualified - Overweight',
      'Overweight',
    ),
    (
      'FUR1',
      'Fur DQ Exhibitor',
      'Senior',
      null,
      'Disqualified - Other',
      'Coat stain',
    ),
    ('NS1', 'No Show Exhibitor', 'Junior', null, 'No Show', null),
    ('U1', 'Unjudged Exhibitor', 'Senior', null, null, null),
  ])
    {
      ...entryRows().first,
      'id': id,
      'entry_id': id,
      'tattoo': id,
      'breed': 'Himalayan',
      'breed_name': 'Himalayan',
      'variety': 'Black',
      'variety_name': 'Black',
      'class_name': age,
      'sex': const {'DQ4', 'DQ5'}.contains(id) ? 'Doe' : 'Buck',
      'exhibitor_id': name,
      'exhibitor_label': name,
      'placement': placement,
      'is_shown': status != 'No Show',
      'result_status': status,
      'is_disqualified': dqReason != null,
      'disqualified_reason': dqReason,
      if (id == 'DQ6') 'scratched_at': '2026-10-24T12:00:00Z',
      if (id == 'FUR1') ...{'is_fur': true, 'fur_variety': 'White'},
    },
];

List<Map<String, dynamic>> _czechFrostyReportRows() => [
  for (var i = 1; i <= 11; i++)
    {
      ...entryRows().first,
      'id': 'CF$i',
      'entry_id': 'CF$i',
      'tattoo': 'CF$i',
      'breed': 'Czech Frosty',
      'breed_name': 'Czech Frosty',
      'variety': 'Standard',
      'variety_name': 'Standard',
      'sex': i == 9 ? 'Doe' : 'Buck',
      'exhibitor_id': 'exhibitor-${i % 3}',
      'is_shown': i != 10,
      'is_fur': i == 11,
    },
];

ReportRequest request(String name) => ReportRequest(
  showId: 'show',
  reportName: name,
  finalizeRunId: 'run',
  sectionId: 'section',
  sectionIds: ['section'],
  scope: 'OPEN',
  showLetter: 'A',
  species: 'rabbit',
  breedName: 'Tan',
  exhibitorId: 'exhibitor',
  showName: 'Ordering Test',
);

void main() {
  test(
    'Czech Frosty breed awards display the full judged breed count',
    () async {
      final client = fixture(breed: 'Czech Frosty');
      addTearDown(client.dispose);
      final data =
          await BreedResultsDetailReportLoader(CloseoutRepository(client)).load(
            ReportRequest(
              showId: 'show',
              reportName: 'breed_results_detail_report',
              finalizeRunId: 'run',
              scope: 'OPEN',
              showLetter: 'A',
              species: 'rabbit',
              breedName: 'Czech Frosty',
            ),
          );
      expect(
        data.breedAwards.map(
          (award) =>
              (award.animalsJudged, award.exhibitorsJudged, award.pointsEarned),
        ),
        [(9, 3, 18.0), (9, 3, 9.0)],
      );
    },
  );

  test('Himalayan detail prints DQs in their classes with eligible counts', () async {
    final client = fixture(breed: 'Himalayan');
    addTearDown(client.dispose);
    final req = ReportRequest(
      showId: 'show',
      reportName: 'breed_results_detail_report',
      finalizeRunId: 'run',
      scope: 'OPEN',
      showLetter: 'A',
      species: 'rabbit',
      breedName: 'Himalayan',
      sectionIds: ['section'],
      showName: 'Himalayan report review',
      showDate: 'October 24, 2026',
    );
    final data = await BreedResultsDetailReportLoader(
      CloseoutRepository(client),
    ).load(req);
    final reportSection = data.sections.single;
    expect(reportSection.breedAgeHeadcounts, (juniors: 2, seniors: 1));
    expect(data.breedAwards.map((award) => (award.award, award.animal)), [
      ('Best of Breed', 'JR1'),
      ('Best Junior of Breed', 'JR1'),
      ('Best Senior of Breed', 'SR1'),
    ]);
    expect(data.breedAwards.last.pointsEarned, 0);
    expect(reportSection.zeroPointExhibitors, [
      'DQ Only Exhibitor',
      'Fur DQ Exhibitor',
      'Senior Exhibitor',
      'Sex DQ Exhibitor',
      'Sixth Place Exhibitor',
      'Tattoo Exhibitor',
      'Variety DQ Exhibitor',
    ]);
    final classes = {
      for (final variety in data.varieties)
        for (final block in rabbitBreedResultsClassBlocks(variety))
          block.heading: block.classSection,
    };
    expect(reportSection.totalAnimalsShown, 6);
    expect(
      classes.map(
        (heading, c) => MapEntry(heading, [
          c.animalsJudged,
          c.exhibitorsJudged,
          c.placedCount,
          ...c.disqualifications.map((dq) => (dq.animal, dq.reason)),
        ]),
      ),
      {
        'Senior Buck': [3, 3, 1, ('DQ2', 'Overweight')],
        'Senior Doe': [0, 0, 0, ('DQ5', 'Wrong Variety')],
        'Junior Buck': [
          3,
          3,
          1,
          ('DQ3', 'Wrong Tattoo'),
          ('DQ1', 'Wrong Class'),
        ],
        'Junior Doe': [0, 0, 0, ('DQ4', 'Wrong Sex')],
        '': [1, 1, 0, ('FUR1', 'Coat stain')],
      },
    );
    expect(classes['Junior Buck']!.rows.single.animal, 'JR1');
    final pdf = await BreedResultsDetailReportPdf(
      assets: FileSystemReportAssetLoader(Directory('assets')),
    ).buildFile(data, req);
    expect(pdf.bytes, isNotEmpty);
    if (Platform.environment['REPORT_ORDER_OUTPUT'] case final String path) {
      File('$path/himalayan-club.pdf').writeAsBytesSync(pdf.bytes);
    }
    if (Process.runSync('which', ['pdftotext']).exitCode == 0) {
      final folder = await Directory.systemTemp.createTemp('club-report-dqs-');
      addTearDown(() => folder.delete(recursive: true));
      final file = await File(
        '${folder.path}/report.pdf',
      ).writeAsBytes(pdf.bytes);
      final extracted = await Process.run('pdftotext', [
        '-layout',
        file.path,
        '-',
      ]);
      expect(extracted.exitCode, 0, reason: extracted.stderr.toString());
      final text = extracted.stdout.toString();
      expect(
        text,
        matches(
          RegExp(
            r'Senior Buck.*3 animals / 3 exhibitors judged[\s\S]*?DQ2\s+Top Exhibitor\s+Overweight[\s\S]*?Senior Doe',
          ),
        ),
      );
      expect(
        text,
        matches(
          RegExp(
            r'Junior Buck.*3 animals / 3 exhibitors judged[\s\S]*?DQ1\s+DQ Only Exhibitor\s+Wrong Class[\s\S]*?Junior Doe',
          ),
        ),
      );
      expect(
        text,
        matches(
          RegExp(
            r'Junior Doe.*0 animals / 0 exhibitors judged[\s\S]*?DQ4\s+Sex DQ Exhibitor\s+Wrong Sex',
          ),
        ),
      );
      expect(
        text,
        matches(
          RegExp(
            r'White Fur Placements[\s\S]*?FUR1\s+Fur DQ Exhibitor\s+Coat stain',
          ),
        ),
      );
      expect(text, isNot(contains('Disqualifications (DQ)')));
      expect(text, isNot(contains('DQ6')));
    }
  });

  test(
    'cavy detail keeps each variety separate and prints Junior through Senior',
    () async {
      final client = fixture(cavy: true);
      addTearDown(client.dispose);
      final req = ReportRequest(
        showId: 'show',
        reportName: 'breed_results_detail_report',
        finalizeRunId: 'run',
        scope: 'OPEN',
        showLetter: 'A',
        species: 'cavy',
        sectionIds: ['section'],
        showName: 'Cavy ordering test',
      );
      final data = await BreedResultsDetailReportLoader(
        CloseoutRepository(client),
      ).load(req);
      expect(data.varieties.map((v) => v.varietyName), [
        'Teddy Satin — Self',
        'Teddy Satin — Agouti',
      ]);
      expect(
        data.varieties
            .expand(cavyBreedResultsClassBlocks)
            .expand((b) => b.classSection.rows)
            .map((r) => r.animal),
        [
          for (final v in ['Self', 'Agouti'])
            for (final age in ['Junior', 'Intermediate', 'Senior'])
              for (final sex in ['Boar', 'Sow']) '$v $age $sex',
        ],
      );
      expect(
        data.varieties
            .expand(cavyBreedResultsClassBlocks)
            .every((b) => b.classSection.animalsJudged == 1),
        isTrue,
      );
      if (Platform.environment['REPORT_ORDER_OUTPUT'] case final String path) {
        final pdf = await BreedResultsDetailReportPdf(
          assets: FileSystemReportAssetLoader(Directory('assets')),
        ).buildFile(data, req);
        File('$path/cavy-club.pdf').writeAsBytesSync(pdf.bytes);
      }
    },
  );

  test(
    'check-in loader prints every variety before moving to the next',
    () async {
      final client = fixture();
      addTearDown(client.dispose);
      final data = await CheckInSheetReportLoader(
        client,
      ).load(request('checkin_sheet'));
      expect(data.entries.map((r) => r['tattoo']), expected);
      if (Platform.environment['REPORT_ORDER_OUTPUT'] case final String path) {
        final pdf = await CheckInSheetReportPdfBuilder(
          assets: FileSystemReportAssetLoader(Directory('assets')),
        ).buildFile(data, request('ordering'));
        File('$path/checkin.pdf').writeAsBytesSync(pdf.bytes);
      }
    },
  );
  test('state club details retain catalog order and placements', () async {
    final client = fixture();
    addTearDown(client.dispose);
    final data = await DetailsByBreedReportLoader(
      CloseoutRepository(client),
    ).load(request('details_by_breed'));
    expect(data.breeds.single.varieties.map((v) => v.varietyName), varieties);
    expect(
      data.breeds.single.varieties
          .expand((v) => v.classes)
          .expand((c) => c.placements)
          .map((p) => p.earNumber),
      expected,
    );
    expect(data.breeds.single.animalsShown, 16);
    if (Platform.environment['REPORT_ORDER_OUTPUT'] case final String path) {
      final pdf = await DetailsByBreedReportPdf(
        assets: FileSystemReportAssetLoader(Directory('assets')),
      ).buildFile(data, request('ordering'));
      File('$path/state-club.pdf').writeAsBytesSync(pdf.bytes);
    }
  });
  test(
    'breed club detail sections and awards both follow catalog order',
    () async {
      final client = fixture();
      addTearDown(client.dispose);
      final data = await BreedResultsDetailReportLoader(
        CloseoutRepository(client),
      ).load(request('breed_results_detail_report'));
      expect(data.varieties.map((v) => v.varietyName), varieties);
      expect(
        data.varieties
            .expand(rabbitBreedResultsClassBlocks)
            .expand((c) => c.classSection.rows)
            .map((r) => r.animal),
        expected,
      );
      final awards = [...data.breedAwards]
        ..sort(compareBreedResultsDetailAwards);
      expect(awards.map((a) => a.variety), varieties);
      expect(data.sections.single.breedAgeHeadcounts, isNull);
      if (Platform.environment['REPORT_ORDER_OUTPUT'] case final String path) {
        final pdf = await BreedResultsDetailReportPdf(
          assets: FileSystemReportAssetLoader(Directory('assets')),
        ).buildFile(data, request('ordering'));
        File('$path/breed-club.pdf').writeAsBytesSync(pdf.bytes);
      }
    },
  );
  test(
    'judge raw entry query hydrates catalog ranks before converting models',
    () async {
      final client = fixture();
      addTearDown(client.dispose);
      final data = await JudgeReportLoader(
        supabase: client,
      ).load(request('judge_report'));
      expect(data.judges.single.rows.map((r) => r.tattoo), expected);
    },
  );
  test('award overview uses catalog order within each award type', () async {
    final client = fixture();
    addTearDown(client.dispose);
    final data = await BreedAwardsOverviewLoader(
      client,
    ).load(request('breed_awards_overview'));
    expect(data.rows.map((r) => r.variety), varieties);
  });
}
