import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase/supabase.dart';
import 'package:ringmaster_show/screens/admin/closeout/data/closeout_repository.dart';
import 'package:ringmaster_show/screens/admin/closeout/data/loaders/exhibitor_report_loader.dart';
import 'package:ringmaster_show/screens/admin/closeout/data/loaders/legs_report_loader.dart';
import 'package:ringmaster_show/screens/admin/closeout/models/base/report_request.dart';

void main() {
  test(
    'unplaced 001 is not promoted ahead of the saved class winner',
    () async {
      // Reproduce the reported class: five NP rows, places 1–11, 16 shown,
      // nine exhibitors. Tattoo 001 sorts first among the NP rows.
      final rows = <Map<String, dynamic>>[
        for (var i = 0; i < 16; i++)
          _row(
            i == 0
                ? '001'
                : i == 5
                ? 'EVE'
                : 'rabbit-$i',
            exhibitor: 'ex${i % 9 + 1}',
            values: {
              'breed_name': 'Holland Lop',
              'variety_name': 'Solid',
              'group_name': '',
              'uses_group_awards': false,
              'class_name': 'Senior',
              'sex': 'Doe',
              'placement': i < 5 ? '0' : '${i - 4}',
              'result_status': 'Shown',
            },
          ),
      ];
      final fixture = _Fixture(rows.reversed.toList());
      addTearDown(fixture.client.dispose);
      final report = await ExhibitorReportLoader(fixture.repo).load(_request);
      final unplaced = report.entries.singleWhere((row) => row.tattoo == '001');
      expect(unplaced.placing, 'No Place');
      expect(unplaced.classCount, 16);
      expect(unplaced.exhibitorCount, 9);
      expect(unplaced.earnedLeg, isFalse);
      expect(unplaced.totalPoints, 0);
      final winnerReport = await ExhibitorReportLoader(fixture.repo).load(
        ReportRequest(
          showId: 'show',
          reportName: 'regression',
          finalizeRunId: 'run',
          sectionIds: ['open'],
          exhibitorId: 'ex6',
        ),
      );
      final winner = winnerReport.entries.singleWhere(
        (row) => row.tattoo == 'EVE',
      );
      expect(winner.placing, '1');
      expect(winner.earnedLeg, isTrue);
      final legs = await LegsReportLoader(fixture.repo).load(
        ReportRequest(
          showId: 'show',
          reportName: 'legs',
          finalizeRunId: 'run',
          sectionIds: ['open'],
        ),
      );
      expect(legs.map((leg) => leg.entryId), ['EVE']);
    },
  );

  test(
    'report preserves saved places and result statuses without inventing ranks',
    () async {
      final fixture = _Fixture([
        _row('zero', values: {'placement': 0}),
        _row('missing', values: {'placement': null}),
        _row('empty', values: {'placement': ''}),
        _row('outside-count', values: {'placement': '99'}),
        _row(
          'no-show',
          values: {
            'placement': 0,
            'is_shown': false,
            'result_status': 'No Show',
          },
        ),
        _row(
          'dq',
          values: {
            'placement': 0,
            'is_disqualified': true,
            'disqualified_reason': 'Overweight',
          },
        ),
        _row(
          'unworthy',
          values: {'placement': 0, 'result_status': 'Unworthy of Award'},
        ),
      ]);
      addTearDown(fixture.client.dispose);
      final report = await ExhibitorReportLoader(fixture.repo).load(_request);
      expect(
        {for (final row in report.entries) row.tattoo: row.placing},
        {
          'zero': 'No Place',
          'missing': '',
          'empty': '',
          'outside-count': '99',
          'no-show': 'No Show',
          'dq': 'DQ - Weight',
          'unworthy': 'Unworthy of Award',
        },
      );
      expect(report.entries.every((row) => !row.earnedLeg), isTrue);
    },
  );

  for (final species in ['rabbit', 'cavy']) {
    test(
      'shared section keeps the legacy cavy finals judge separate from $species finals',
      () async {
        final rows = _qualificationRows();
        for (final row in rows) {
          row['species'] = species;
          row['breed_name'] = species == 'cavy' ? 'Peruvian' : 'Mini Rex';
        }
        final fixture = _Fixture(
          rows,
          award: 'RESERVE IN SHOW',
          finalSections: [
            {
              'id': 'open',
              'kind': 'open',
              'letter': 'A',
              'display_name': 'ARBA Open Show A',
              'is_enabled': true,
              'judging_date': '2026-09-10',
            },
            {
              'id': 'old-cavy',
              'kind': 'open',
              'letter': 'D',
              'display_name': 'ACBA Open Show A',
              'is_enabled': false,
              'judging_date': '2026-09-10',
            },
          ],
          finalPlans: [
            {
              'id': 'rabbit-final',
              'award_section_id': 'open',
              'award_code': 'FINALS',
              'table_number': '5',
              'sort_order': 15,
            },
            {
              'id': 'cavy-final',
              'award_section_id': 'old-cavy',
              'award_code': 'FINALS',
              'table_number': '8',
              'sort_order': 15,
            },
          ],
          judgeMarkers: [
            {
              'id': 'rabbit-judge',
              'table_number': '5',
              'sort_order': 0,
              'judge_id': 'corey',
            },
            {
              'id': 'cavy-judge',
              'table_number': '8',
              'sort_order': 0,
              'judge_id': 'cavyjudge',
            },
          ],
        );
        addTearDown(fixture.client.dispose);
        final legs = await LegsReportLoader(fixture.repo).load(_request);
        expect(
          legs.single.judgeName,
          species == 'cavy' ? 'G JOSEPH COLUCCI' : 'Corey San Jose',
        );
      },
    );
  }
  for (final hasMarker in [true, false]) {
    test(
      'explicit BIS plan takes precedence over combined finals (assigned: $hasMarker)',
      () async {
        final fixture = _Fixture(
          _qualificationRows(),
          award: 'BEST IN SHOW',
          finalPlans: [
            {
              'id': 'combined',
              'award_section_id': 'open',
              'award_code': 'FINALS',
              'table_number': '1',
              'sort_order': 15,
            },
            {
              'id': 'bis',
              'award_section_id': 'open',
              'award_code': 'BIS',
              'table_number': '10',
              'sort_order': 15,
            },
          ],
          judgeMarkers: [
            {
              'id': 'combined-judge',
              'table_number': '1',
              'sort_order': 0,
              'judge_id': 'judge',
            },
            if (hasMarker)
              {
                'id': 'bis-judge',
                'table_number': '10',
                'sort_order': 0,
                'judge_id': 'corey',
              },
          ],
        );
        addTearDown(fixture.client.dispose);
        final legs = await LegsReportLoader(fixture.repo).load(_request);
        expect(
          legs.single.judgeName,
          hasMarker ? 'Corey San Jose' : 'Judge Not Available',
        );
      },
    );
  }
  for (final award in [
    'BIS',
    'BEST IN SHOW',
    'RIS',
    'RESERVE IN SHOW',
    '1RIS',
  ]) {
    test(
      '$award leg uses the finals table judge instead of the breed judge',
      () async {
        final fixture = _Fixture(
          _qualificationRows(),
          award: '$award,BOB',
          finalPlans: [
            {
              'id': 'final',
              'award_section_id': 'open',
              'award_code': 'FINALS',
              'table_number': '10',
              'sort_order': 5,
            },
            // Same show letter in Youth must not override the Open judge.
            {
              'id': 'youth-final',
              'award_section_id': 'youth',
              'award_code': 'FINALS',
              'table_number': '2',
              'sort_order': 5,
            },
          ],
          judgeMarkers: [
            {
              'id': 'earlier',
              'table_number': '10',
              'sort_order': 0,
              'judge_id': 'judge',
            },
            {
              'id': 'finals',
              'table_number': '10',
              'sort_order': 3,
              'judge_id': 'corey',
            },
            {
              'id': 'later',
              'table_number': '10',
              'sort_order': 8,
              'judge_id': 'judge',
            },
            {
              'id': 'youth',
              'table_number': '2',
              'sort_order': 0,
              'judge_id': 'judge',
            },
          ],
        );
        addTearDown(fixture.client.dispose);
        final legs = await LegsReportLoader(fixture.repo).load(_request);
        expect(legs.single.winCode, award);
        expect(legs.single.judgeName, 'Corey San Jose');
      },
    );
  }
  for (final award in ['FIRST', 'BOB', 'BOV']) {
    test('$award leg retains the breed judge', () async {
      final fixture = _Fixture(_qualificationRows(), award: award);
      addTearDown(fixture.client.dispose);
      final legs = await LegsReportLoader(fixture.repo).load(_request);
      expect(legs.single.judgeName, 'Synthetic Judge');
      expect(fixture.finalJudgeReads, 0);
    });
  }
  for (final award in ['BIS', 'RIS', 'B4C', 'B6C']) {
    test(
      '$award leg uses its confirmed judge without a superintendent plan',
      () async {
        final fixture = _Fixture(
          _qualificationRows(),
          award: '$award,BOB',
          awardJudge: 'corey',
        );
        addTearDown(fixture.client.dispose);
        final legs = await LegsReportLoader(fixture.repo).load(_request);
        expect(legs.single.winCode, award);
        expect(legs.single.judgeName, 'Corey San Jose');
      },
    );
  }
  test('missing finals judge never becomes the breed judge', () async {
    final fixture = _Fixture(_qualificationRows(), award: 'BIS');
    addTearDown(fixture.client.dispose);
    final legs = await LegsReportLoader(fixture.repo).load(_request);
    expect(legs.single.judgeName, 'Judge Not Available');
  });
  test(
    'failed finals lookup fails the report instead of printing a wrong judge',
    () async {
      final fixture = _Fixture(
        _qualificationRows(),
        award: 'BIS',
        failFinals: true,
      );
      addTearDown(fixture.client.dispose);
      await expectLater(
        LegsReportLoader(fixture.repo).load(_request),
        throwsA(isA<PostgrestException>()),
      );
    },
  );
  test(
    'exhibitor report includes every breed special, not only the leg award',
    () async {
      final fixture = _Fixture(_qualificationRows(), award: 'BOB,BOG,BOV');
      addTearDown(fixture.client.dispose);
      final report = await ExhibitorReportLoader(fixture.repo).load(_request);
      final winner = report.entries.firstWhere((e) => e.tattoo == 'a');
      expect(
        winner.awardCounts.keys,
        containsAll(['Best of Breed', 'BOG', 'Best of Variety']),
      );
      expect(
        winner.awardCounts['Best of Breed']!.animals,
        greaterThan(winner.classCount!),
      );
      expect(winner.awardsText, 'Best of Breed, BOG, Best of Variety');
    },
  );
  for (final status in ['cod', 'recognized', 'retired']) {
    test(
      'leg and exhibitor reports honor dated $status despite COD label',
      () async {
        final rows = _qualificationRows();
        for (final row in rows) {
          row['variety_name'] = '${row['variety_name']} (COD)';
          row['recognition_status'] = status;
        }
        final fixture = _Fixture(rows, award: 'BOV');
        addTearDown(fixture.client.dispose);
        final legs = await LegsReportLoader(fixture.repo).load(_request);
        expect(legs.isNotEmpty, status == 'recognized');
        final report = await ExhibitorReportLoader(fixture.repo).load(_request);
        expect(
          report.entries.any((entry) => entry.earnedLeg),
          status == 'recognized',
        );
        expect(report.entries.map((entry) => entry.variety).toSet(), {
          status == 'recognized' ? 'Black' : 'Black (COD)',
        });
      },
    );
  }
  test(
    'exhibitor report prints Velveteen Lop with either Solid or Broken COD',
    () async {
      final fixture = _Fixture([
        for (final (tattoo, variety, status) in [
          ('solid', 'Solid (COD)', 'recognized'),
          ('broken', 'Broken (COD)', 'cod'),
        ])
          _row(
            tattoo,
            values: {
              'breed_name': 'Velveteen Lop (COD)',
              'variety_name': variety,
              'breed_recognition_status': 'recognized',
              'recognition_status': status,
            },
          ),
      ]);
      addTearDown(fixture.client.dispose);

      final report = await ExhibitorReportLoader(fixture.repo).load(_request);

      expect(report.entries.map((entry) => entry.breed).toSet(), {
        'Velveteen Lop',
      });
      expect(
        {for (final entry in report.entries) entry.tattoo: entry.variety},
        {'solid': 'Solid', 'broken': 'Broken (COD)'},
      );
    },
  );
  test('all-breed RIS scope uses recognition on the judging date', () {
    final catalog = [
      {
        'id': 'old',
        'name': 'Recognized Breed',
        'species': 'rabbit',
        'is_active': true,
      },
      {
        'id': 'new',
        'name': 'New Breed (COD)',
        'species': 'rabbit',
        'is_active': true,
      },
    ];
    final history = [
      {
        'id': 'event',
        'species': 'rabbit',
        'breed_key': 'new breed',
        'variety_name': '',
        'status': 'recognized',
        'effective_date': '2026-12-01',
      },
    ];
    final section = {
      'breed_scope': 'limited',
      'allowed_breed_ids': ['old'],
    };
    expect(
      sectionAllowsReserveLeg(
        section,
        'rabbit',
        catalog,
        recognitionHistory: history,
        judgingDate: DateTime(2026, 11, 30),
      ),
      isTrue,
    );
    expect(
      sectionAllowsReserveLeg(
        section,
        'rabbit',
        catalog,
        recognitionHistory: history,
        judgingDate: DateTime(2026, 12, 1),
      ),
      isFalse,
    );
  });

  for (final award in ['RIS', 'RESERVE IN SHOW', '1RIS']) {
    test('rabbit-only all-breed selection prints $award above BOB', () async {
      final fixture = _Fixture(
        _qualificationRows(),
        award: '$award,BOB,BOV',
        breedScope: 'limited',
        allowedBreedIds: ['rabbit1', 'rabbit2'],
      );
      addTearDown(fixture.client.dispose);
      final legs = await LegsReportLoader(fixture.repo).load(_request);
      expect(legs.single.winCode, award);
      expect(legs.single.legRule, 10);
      expect(legs.single.animalsCount, 9);
      expect(legs.single.exhibitorsCount, 9);
    });
  }
  test('partial rabbit selection still falls back to BOB', () async {
    final fixture = _Fixture(
      _qualificationRows(),
      award: 'RIS,BOB',
      breedScope: 'limited',
      allowedBreedIds: ['rabbit1'],
    );
    addTearDown(fixture.client.dispose);
    expect(
      (await LegsReportLoader(fixture.repo).load(_request)).single.winCode,
      'BOB',
    );
  });
  test('selected breeds are assessed per species, never by count', () {
    final section = {
      'breed_scope': 'limited',
      'allowed_breed_ids': ['rabbit1', 'rabbit2', 'cavy1'],
    };
    expect(sectionAllowsReserveLeg(section, 'rabbit', _breedCatalog), isTrue);
    expect(sectionAllowsReserveLeg(section, 'cavy', _breedCatalog), isFalse);
    expect(sectionAllowsReserveLeg(section, '', _breedCatalog), isFalse);
    expect(sectionAllowsReserveLeg(section, 'rabbit', []), isFalse);
    expect(
      sectionAllowsReserveLeg(
        {
          ...section,
          'allowed_breed_ids': ['cavy1', 'cavy2'],
        },
        'cavy',
        _breedCatalog,
      ),
      isTrue,
    );
    for (final scope in ['single', 'grouped_lop', 'meat_only', '']) {
      expect(
        sectionAllowsReserveLeg(
          {...section, 'breed_scope': scope},
          'rabbit',
          _breedCatalog,
        ),
        isFalse,
      );
    }
  });
  for (final showingName in ['Danny & Tracy Jarvis', '']) {
    test(
      'leg name prefers showing name with personal-name fallback: $showingName',
      () async {
        final rows = _qualificationRows();
        rows.first.addAll({
          'exhibitor_showing_name': showingName,
          'exhibitor_first_name': 'Danny',
          'exhibitor_last_name': 'Jarvis',
        });
        final fixture = _Fixture(rows, award: 'BOB');
        addTearDown(fixture.client.dispose);
        final legs = await LegsReportLoader(fixture.repo).load(_request);
        expect(
          legs.single.exhibitorName,
          showingName.isEmpty ? 'Danny Jarvis' : showingName,
        );
      },
    );
  }
  for (final award in ['FIRST', 'BOV', 'BOSV', 'BOB', 'BOSB']) {
    for (final markerField in ['breed_name', 'variety_name']) {
      test(
        'COD $markerField never earns a $award leg or exhibitor leg credit',
        () async {
          final rows = _qualificationRows();
          for (final row in rows) {
            row[markerField] = '${row[markerField]} (COD)';
          }
          final fixture = _Fixture(rows, award: award);
          addTearDown(fixture.client.dispose);
          expect(await LegsReportLoader(fixture.repo).load(_request), isEmpty);
          final report = await ExhibitorReportLoader(
            fixture.repo,
          ).load(_request);
          expect(report.entries.every((entry) => !entry.earnedLeg), isTrue);
        },
      );
    }
  }

  for (final (award, code) in [
    ('BEST 4-CLASS', 'B4C'),
    ('BEST 6-CLASS', 'B6C'),
  ]) {
    for (final awards in ['$award,BOB,BOV', 'BOV,BOB,$award']) {
      test('$awards prints the class-size win on the leg', () async {
        final fixture = _Fixture(_qualificationRows(), award: awards);
        addTearDown(fixture.client.dispose);
        final legs = await LegsReportLoader(fixture.repo).load(_request);
        expect(legs.single.winCode, code);
      });
    }
    test('BIS remains above $award on the leg', () async {
      final fixture = _Fixture(_qualificationRows(), award: '$award,BOB,BIS');
      addTearDown(fixture.client.dispose);
      final legs = await LegsReportLoader(fixture.repo).load(_request);
      expect(legs.single.winCode, 'BIS');
    });
  }

  test(
    'specialty RIS falls back to qualifying BOB rather than printing RIS',
    () async {
      final fixture = _Fixture(
        _qualificationRows(),
        award: 'RIS,BOB',
        breedScope: 'limited',
      );
      addTearDown(fixture.client.dispose);
      final legs = await LegsReportLoader(fixture.repo).load(_request);
      expect(legs.single.winCode, 'BOB');
    },
  );
  test('specialty RIS alone cannot create a leg', () async {
    final rows = _qualificationRows();
    for (final row in rows) {
      row['placement'] = 2;
    }
    final fixture = _Fixture(rows, award: 'RIS', breedScope: 'limited');
    addTearDown(fixture.client.dispose);
    expect(await LegsReportLoader(fixture.repo).load(_request), isEmpty);
  });

  for (final scope in ['all', 'all_breed', 'limited', 'single', '']) {
    for (final award in ['RIS', '1RIS', '2RIS', 'BIS', 'BOB']) {
      test(
        '$scope section $award leg eligibility, including historical shows',
        () async {
          final fixture = _Fixture(
            _qualificationRows(),
            award: award,
            breedScope: scope,
          );
          addTearDown(fixture.client.dispose);
          final legs = await LegsReportLoader(fixture.repo).load(_request);
          final expected = award == 'BIS' || award == 'BOB'
              ? award
              : (scope == 'all' || scope == 'all_breed') && award != '2RIS'
              ? award
              : 'FIRST';
          expect(legs.single.winCode, expected);
        },
      );
    }
  }

  test(
    'exhibitor counts preserve DQ rules and separate Open A from Youth A',
    () async {
      final fixture = _Fixture(_qualificationRows());
      addTearDown(fixture.client.dispose);
      final data = await ExhibitorReportLoader(fixture.repo).load(_request);
      final byTattoo = {for (final row in data.entries) row.tattoo: row};
      expect(byTattoo['a']!.classCount, 6);
      expect(byTattoo['a']!.exhibitorCount, 6);
      expect(byTattoo['a']!.earnedLeg, isTrue);
      expect(byTattoo['y']!.classCount, 2);
      expect(byTattoo['y']!.earnedLeg, isFalse);
      expect(
        fixture.repo.snapshotLoads,
        1,
        reason: 'The leg check reuses this report snapshot.',
      );
    },
  );

  test(
    'weight DQ supplies the fifth class animal but cannot earn a leg',
    () async {
      final fixture = _Fixture([
        _row('a'),
        _row('b'),
        _row('c', exhibitor: 'ex2'),
        _row('d', exhibitor: 'ex2'),
        _row(
          'weight',
          exhibitor: 'ex3',
          values: {
            'is_disqualified': true,
            'disqualified_reason': 'Overweight',
            'result_status': 'Disqualified - Overweight',
            'placement': 1,
          },
        ),
      ], award: 'FIRST');
      addTearDown(fixture.client.dispose);
      final legs = await LegsReportLoader(fixture.repo).load(_request);
      expect(legs.single.entryId, 'a');
      expect(legs.single.animalsCount, 5);
      expect(legs.single.exhibitorsCount, 3);
    },
  );

  for (final (award, animals) in [
    ('FIRST', 6),
    ('BOB', 8),
    ('BOG', 7),
    ('BOV', 7),
    ('BIS', 9),
  ]) {
    test(
      '$award preserves its own eligibility population ($animals)',
      () async {
        final fixture = _Fixture(_qualificationRows(), award: award);
        addTearDown(fixture.client.dispose);
        final legs = await LegsReportLoader(fixture.repo).load(_request);
        expect(legs.length, 1);
        expect(legs.single.entryId, 'a');
        expect(legs.single.winCode, award);
        expect(legs.single.animalsCount, animals);
        expect(legs.single.exhibitorsCount, animals);
      },
    );
  }

  test(
    'BIS populations keep rabbits and cavies separate in the same section',
    () async {
      final rows = <Map<String, dynamic>>[
        for (var i = 0; i < 5; i++)
          _row(i == 0 ? 'a' : 'r$i', exhibitor: 'ex${i + 1}'),
        for (var i = 0; i < 7; i++)
          _row(
            'c$i',
            exhibitor: 'cavy$i',
            values: {
              'species': 'cavy',
              'sex': 'Boar',
              'breed_name': 'American',
            },
          ),
      ];
      final fixture = _Fixture(rows, award: 'BIS');
      addTearDown(fixture.client.dispose);
      final legs = await LegsReportLoader(fixture.repo).load(_request);
      expect(legs.single.animalsCount, 5);
      expect(legs.single.exhibitorsCount, 5);
    },
  );

  test(
    'a later report reads changed results instead of reusing a stale snapshot',
    () async {
      final rows = _qualificationRows();
      final fixture = _Fixture(rows);
      addTearDown(fixture.client.dispose);
      final loader = ExhibitorReportLoader(fixture.repo);
      final first = await loader.load(_request);
      expect(
        first.entries.firstWhere((row) => row.tattoo == 'a').classCount,
        6,
      );
      rows.removeWhere((row) => row['entry_id'] == 'b');
      final next = await loader.load(_request);
      expect(next.entries.firstWhere((row) => row.tattoo == 'a').classCount, 5);
      expect(fixture.repo.snapshotLoads, 2);
    },
  );

  test('failed points read cannot produce a report with zero points', () async {
    final fixture = _Fixture(_qualificationRows(), failPoints: true);
    addTearDown(fixture.client.dispose);
    await expectLater(
      ExhibitorReportLoader(fixture.repo).load(_request),
      throwsA(isA<PostgrestException>()),
    );
  });

  test(
    'failed award reads fail the report instead of reporting no awards',
    () async {
      final fixture = _Fixture(_qualificationRows(), failAwards: true);
      addTearDown(fixture.client.dispose);
      await expectLater(
        ExhibitorReportLoader(fixture.repo).load(_request),
        throwsA(isA<PostgrestException>()),
      );
    },
  );
  test('exhibitor and leg outputs share Tan catalog/class/sex order', () async {
    final rows = <Map<String, dynamic>>[];
    final expected = <String>[];
    for (final (rank, variety) in [
      'Lilac',
      'Blue',
      'Chocolate',
      'Black',
    ].indexed) {
      for (final age in ['Senior', 'Junior']) {
        for (final sex in ['Buck', 'Doe']) {
          final label = '$variety $age $sex';
          expected.add(label);
          for (var i = 1; i <= 5; i++) {
            rows.add(
              _row(
                '$label-$i',
                exhibitor: 'ex$i',
                values: {
                  'breed_name': 'Tan',
                  'variety_name': variety,
                  'group_name': '',
                  'uses_group_awards': false,
                  'variety_sort_order': rank + 1,
                  'class_name': age,
                  'sex': sex,
                  'placement': i,
                  'tattoo': label,
                },
              ),
            );
          }
        }
      }
    }
    final fixture = _Fixture(rows.reversed.toList());
    addTearDown(fixture.client.dispose);
    final report = await ExhibitorReportLoader(fixture.repo).load(_request);
    final legs = await LegsReportLoader(fixture.repo).load(_request);
    expect(report.entries.map((entry) => entry.tattoo), expected);
    expect(legs.map((entry) => entry.earNumber), expected);
    expect(report.entries.every((entry) => entry.earnedLeg), isTrue);
    expect(report.entries.every((entry) => entry.classCount == 5), isTrue);
    expect(report.entries.every((entry) => entry.exhibitorCount == 5), isTrue);
  });
}

final _request = ReportRequest(
  showId: 'show',
  reportName: 'regression',
  finalizeRunId: 'run',
  sectionIds: ['open', 'youth'],
  exhibitorId: 'ex1',
  species: 'rabbit',
);

Map<String, dynamic> _row(
  String id, {
  String exhibitor = 'ex1',
  String section = 'open',
  Map<String, dynamic> values = const {},
}) => {
  'entry_id': id,
  'section_id': section,
  'exhibitor_id': exhibitor,
  'species': 'rabbit',
  'breed_name': 'Mini Rex',
  'variety_name': 'Black',
  'group_name': 'Self',
  'uses_group_awards': true,
  'sex': 'Buck',
  'class_name': 'Senior Buck',
  'tattoo': id,
  'is_shown': true,
  'placement': id == 'a' || id == 'y' ? 1 : 2,
  'judged_by_show_judge_id': 'judge',
  'exhibitor_number': exhibitor,
  'exhibitor_display_name': exhibitor,
  'exhibitor_city': 'Localtown',
  ...values,
};

List<Map<String, dynamic>> _qualificationRows() => [
  _row('a'), _row('b', exhibitor: 'ex2'), _row('c', exhibitor: 'ex3'),
  _row(
    'no-show',
    exhibitor: 'ex4',
    values: {'is_shown': false, 'result_status': 'No Show'},
  ),
  _row(
    'wrong-sex',
    exhibitor: 'ex5',
    values: {'is_disqualified': true, 'disqualified_reason': 'Wrong Sex'},
  ),
  _row(
    'other',
    exhibitor: 'ex6',
    values: {'is_disqualified': true, 'disqualified_reason': 'Other'},
  ),
  _row(
    'overweight',
    exhibitor: 'ex7',
    values: {'is_disqualified': true, 'disqualified_reason': 'Overweight'},
  ),
  _row(
    'wrong-class',
    exhibitor: 'ex8',
    values: {'is_disqualified': true, 'disqualified_reason': 'Wrong Class'},
  ),
  _row(
    'wrong-variety',
    exhibitor: 'ex9',
    values: {'is_disqualified': true, 'disqualified_reason': 'Wrong Variety'},
  ),
  _row(
    'unworthy',
    exhibitor: 'ex10',
    values: {'result_status': 'Unworthy of Award'},
  ),
  _row('scratch', exhibitor: 'ex11', values: {'scratched_at': '2026-09-10'}),
  // Duplicate fur result for the same entry must not inflate its population.
  _row(
    'other',
    exhibitor: 'ex6',
    values: {
      'is_fur': true,
      'is_disqualified': true,
      'disqualified_reason': 'Other',
    },
  ),
  _row('y', section: 'youth'), _row('y2', section: 'youth', exhibitor: 'ex2'),
];

final _breedCatalog = <Map<String, dynamic>>[
  for (final species in ['rabbit', 'cavy'])
    for (var i = 1; i <= 2; i++)
      {
        'id': '$species$i',
        'name': 'Breed $i',
        'species': species,
        'is_active': true,
        'local_show_id': null,
      },
  {'id': 'cod', 'name': 'Breed (COD)', 'species': 'rabbit', 'is_active': true},
  {
    'id': 'inactive',
    'name': 'Inactive',
    'species': 'rabbit',
    'is_active': false,
  },
  {
    'id': 'local',
    'name': 'Local',
    'species': 'rabbit',
    'is_active': true,
    'local_show_id': 'show',
  },
];

class _Fixture {
  _Fixture(
    List<Map<String, dynamic>> rows, {
    String award = 'FIRST',
    String breedScope = 'all',
    List<String>? allowedBreedIds,
    bool failAwards = false,
    bool failPoints = false,
    bool failFinals = false,
    String? awardJudge,
    List<Map<String, dynamic>> finalPlans = const [],
    List<Map<String, dynamic>> judgeMarkers = const [],
    List<Map<String, dynamic>> finalSections = const [],
  }) {
    client = SupabaseClient(
      'http://fixture.invalid',
      'fixture-key',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
      httpClient: MockClient((request) async {
        final table = request.url.pathSegments.last;
        if (table == 'workspace_specialties') {
          finalJudgeReads++;
          expect(
            request.url.queryParameters['award_section_id'],
            contains('open'),
          );
        }
        if ((table == 'entry_awards' && failAwards) ||
            (table == 'workspace_specialties' && failFinals) ||
            (table == 'sweepstakes_entry_results' && failPoints)) {
          return http.Response(
            jsonEncode({'code': '42501', 'message': 'read failed'}),
            403,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        Object data = <Object>[];
        if (table == 'shows') {
          final show = {
            'id': 'show',
            'name': 'Fixture',
            'start_date': '2026-09-10',
          };
          data = request.headers['Accept']?.contains('object') == true
              ? show
              : [show];
        } else if (table == 'breeds') {
          data = _breedCatalog;
        } else if (table == 'show_sanctions') {
          data = [
            for (final section in ['open', 'youth'])
              {'section_id': section, 'sanction_number': 'SYN-$section'},
          ];
        } else if (table == 'entry_awards' && award != 'FIRST') {
          data = [
            for (final awardCode in award.split(','))
              {
                'id': 'award',
                'show_id': 'show',
                'entry_id': 'a',
                'award_code': awardCode,
                if (awardJudge != null && awardCode != 'BOB')
                  'award_judge_id': awardJudge,
                'entries': {
                  'id': 'a',
                  'show_id': 'show',
                  'exhibitor_id': 'ex1',
                  'species': rows.first['species'],
                  'breed': rows.first['breed_name'],
                  'tattoo': 'a',
                  'sex': 'Buck',
                  'class_name': 'Senior Buck',
                  'is_shown': true,
                },
              },
          ];
        } else if (table == 'judges') {
          data = [
            {'id': 'judge', 'name': 'Synthetic Judge'},
            {'id': 'corey', 'name': 'Corey San Jose'},
            {'id': 'cavyjudge', 'name': 'G JOSEPH COLUCCI'},
          ];
        } else if (table == 'workspace_specialties') {
          data = finalPlans;
        } else if (table == 'show_sections') {
          data = finalSections;
        } else if (table == 'show_judging_assignments') {
          expect(request.url.queryParameters['show_id'], 'in.("show")');
          expect(request.url.queryParameters['is_judge_change'], 'eq.true');
          data = judgeMarkers;
        }
        if (data is List) {
          final offset =
              int.tryParse(request.url.queryParameters['offset'] ?? '') ?? 0;
          final limit =
              int.tryParse(request.url.queryParameters['limit'] ?? '') ?? 1000;
          data = data.skip(offset).take(limit).toList();
        }
        return http.Response(
          jsonEncode(data),
          200,
          request: request,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
    repo = _FixtureRepository(client, rows, breedScope, allowedBreedIds);
  }
  late final SupabaseClient client;
  int finalJudgeReads = 0;
  late final _FixtureRepository repo;
}

class _FixtureRepository extends CloseoutRepository {
  _FixtureRepository(
    super.client,
    this.rows,
    this.breedScope,
    this.allowedBreedIds,
  );
  final String breedScope;
  final List<String>? allowedBreedIds;
  final List<Map<String, dynamic>> rows;
  int snapshotLoads = 0;
  @override
  Future<ReportResultSnapshot> loadResultSnapshot(
    String showId, {
    List<String>? sectionIds,
  }) async {
    snapshotLoads++;
    final sections = ['open', 'youth'].where(
      (id) =>
          sectionIds == null || sectionIds.isEmpty || sectionIds.contains(id),
    );
    return ReportResultSnapshot(
      showId: showId,
      sections: [
        for (final id in sections)
          {
            'id': id,
            'kind': id,
            'breed_scope': breedScope,
            'allowed_breed_ids': allowedBreedIds,
            'letter': 'A',
            'sort_order': id == 'open' ? 1 : 2,
          },
      ],
      rowsBySection: {
        for (final id in sections)
          id: rows
              .where((row) => row['section_id'] == id)
              .map((row) => Map<String, dynamic>.from(row))
              .toList(),
      },
    );
  }
}
