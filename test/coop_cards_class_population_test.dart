import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase/supabase.dart';
import 'package:ringmaster_show/screens/admin/closeout/data/loaders/coop_cards_report_loader.dart';
import 'package:ringmaster_show/screens/admin/closeout/data/report_data_reader.dart';
import 'package:ringmaster_show/screens/admin/print_packs/print_pack_ear_numbers.dart';

void main() {
  const eligibleShowId = 'kyle-meat-pen-show';

  test(
    'only meat pens at an eligible show receive the print overrides',
    () async {
      var assignmentReads = 0;
      final client = SupabaseClient(
        'http://fixture.invalid',
        'fixture-key',
        authOptions: const AuthClientOptions(autoRefreshToken: false),
        httpClient: MockClient((request) async {
          final Object value;
          if (request.url.path.endsWith('/meat_pen_coop_printing_enabled')) {
            value = jsonDecode(request.body)['p_show_id'] == eligibleShowId;
          } else if (request.url.path.endsWith('/show_meat_pen_coop_numbers')) {
            expect(
              request.url.queryParameters['show_id'],
              'eq.$eligibleShowId',
            );
            assignmentReads++;
            value = request.url.queryParameters['offset'] == '0'
                ? [
                    {'entry_id': 'pen', 'coop_number': '1 A'},
                  ]
                : [];
          } else {
            throw StateError('Unexpected request: ${request.url.path}');
          }
          return http.Response(
            jsonEncode(value),
            200,
            headers: {'content-type': 'application/json'},
            request: request,
          );
        }),
      );
      addTearDown(client.dispose);
      final otherPen = <String, dynamic>{
        'id': 'pen',
        'class_name': 'Meat Pen',
        'tattoo': 'EAR1',
      };
      final assignedPen = Map<String, dynamic>.from(otherPen);
      final unassignedPen = <String, dynamic>{
        'id': 'unassigned',
        'class_name': 'Meat Pen',
        'tattoo': 'EAR2',
      };
      final breedingRabbit = <String, dynamic>{
        'id': 'rabbit',
        'class_name': 'Senior',
        'tattoo': 'EAR3',
      };
      await attachMeatPenCoopNumbers(
        client,
        showId: 'other-show',
        rows: [otherPen],
      );
      expect(assignmentReads, 0);
      expect(printPackEarNumber(otherPen), 'EAR1');
      expect(otherPen['coop_number'], isNull);
      await attachMeatPenCoopNumbers(
        client,
        showId: eligibleShowId,
        rows: [assignedPen, unassignedPen, breedingRabbit],
      );
      expect(assignedPen['coop_number'], '1 A');
      expect(printPackEarNumber(assignedPen), isEmpty);
      expect(printPackEarNumber(unassignedPen), isEmpty);
      expect(printPackEarNumber(breedingRabbit), 'EAR3');
    },
  );

  test(
    'each meat pen uses its own assignment with or without an animal ID',
    () async {
      final pens = [
        for (final (entry, exhibitor, penId) in [
          ('entry-one', 'exhibitor-one', 'MP-000010'),
          ('entry-two', 'exhibitor-one', 'MP-000011'),
          ('entry-three', 'exhibitor-two', 'MP-000012'),
        ])
          {
            'id': entry,
            'entry_id': entry,
            if (entry == 'entry-one') 'animal_id': 'a-linked-rabbit',
            'exhibitor_id': exhibitor,
            'section_id': 'youth',
            'section_kind': 'youth',
            'species': 'rabbit',
            'breed': 'New Zealand',
            'class_name': 'Meat Pen',
            'tattoo': penId,
          },
      ];
      final client = SupabaseClient(
        'http://fixture.invalid',
        'fixture-key',
        authOptions: const AuthClientOptions(autoRefreshToken: false),
        httpClient: MockClient((request) async {
          final offset = int.parse(
            request.url.queryParameters['offset'] ?? '0',
          );
          final Object data = switch (request.url.path) {
            '/rest/v1/shows' => {
              'id': eligibleShowId,
              'coop_numbering_mode': 'separate',
            },
            '/rest/v1/show_sections' => [
              {'id': 'youth', 'kind': 'youth', 'letter': 'A', 'sort_order': 1},
            ],
            '/rest/v1/rpc/report_checkin_entries' ||
            '/rest/v1/entries' => pens.skip(offset).toList(),
            '/rest/v1/exhibitors' => [
              {'id': 'exhibitor-one', 'exhibitor_number': 1000},
              {'id': 'exhibitor-two', 'exhibitor_number': 999},
            ].skip(offset).toList(),
            '/rest/v1/show_meat_pen_coop_numbers' => [
              {'entry_id': 'entry-one', 'coop_number': '1000 A'},
              {'entry_id': 'entry-two', 'coop_number': '1000 B'},
              {'entry_id': 'entry-three', 'coop_number': '999 A'},
            ].skip(offset).toList(),
            '/rest/v1/show_animal_coop_numbers' => [],
            '/rest/v1/rpc/meat_pen_coop_printing_enabled' => true,
            _ => throw StateError('Unexpected request: ${request.url.path}'),
          };
          return http.Response(
            jsonEncode(data),
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      addTearDown(client.dispose);
      final result = await CoopCardsReportLoader(
        supabase: client,
      ).load(showId: eligibleShowId, scope: 'youth');
      expect(result.cards.map((card) => card.coopNumber), [
        '999 A',
        '1000 A',
        '1000 B',
      ]);
      for (final card in result.cards) {
        expect(card.animalId, isEmpty);
        expect(card.leaveEarNumberBlank, isTrue);
        expect(card.classEntryCount, 3);
        expect(card.classExhibitorCount, 2);
      }
    },
  );

  test(
    'Prejunior spellings share their own population, separate from Junior',
    () async {
      String animalId(int index) =>
          '10000000-0000-4000-8000-${index.toString().padLeft(12, '0')}';
      final rows = [
        for (final (i, age) in [
          (1, 'PREJUNIOR BUCK'),
          (2, 'Pre-Junior Buck'),
          (3, 'Pre Junior Buck'),
          (4, 'Junior Buck'),
          (5, 'Junior Buck'),
        ])
          {
            'id': 'entry$i',
            'entry_id': 'entry$i',
            'animal_id': animalId(i),
            'exhibitor_id': 'ex$i',
            'section_id': 'open',
            'section_kind': 'OPEN',
            'species': 'rabbit',
            'breed': 'Californian',
            'variety': '',
            'class_name': age,
            'sex': 'Buck',
            'is_fur': false,
          },
      ];
      final client = SupabaseClient(
        'http://fixture.invalid',
        'fixture-key',
        authOptions: const AuthClientOptions(autoRefreshToken: false),
        httpClient: MockClient((request) async {
          final offset = int.parse(
            request.url.queryParameters['offset'] ?? '0',
          );
          final Object data;
          switch (request.url.path) {
            case '/rest/v1/shows':
              data = {
                'id': 'show',
                'name': 'Synthetic class regression',
                'coop_numbering_mode': 'separate',
              };
            case '/rest/v1/show_sections':
              data = [
                {'id': 'open', 'kind': 'open', 'letter': 'A', 'sort_order': 1},
              ];
            case '/rest/v1/rpc/report_checkin_entries':
            case '/rest/v1/entries':
              data = rows.skip(offset).toList();
            case '/rest/v1/exhibitors':
              data = [
                for (var n = 1; n <= 5; n++)
                  {'id': 'ex$n', 'exhibitor_number': '$n'},
              ].skip(offset).toList();
            case '/rest/v1/show_animal_coop_numbers':
              data = request.url.queryParameters.containsKey('or')
                  ? []
                  : [
                      for (var n = 1; n <= 5; n++)
                        {
                          'animal_id': animalId(n),
                          'scope': 'open',
                          'coop_number': '$n',
                        },
                    ];
            default:
              throw StateError('Unexpected request: ${request.url.path}');
          }
          return http.Response(
            jsonEncode(data),
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      addTearDown(client.dispose);
      final result = await CoopCardsReportLoader(
        supabase: client,
      ).load(showId: 'show');
      expect(result.cards, hasLength(5));
      for (final card in result.cards) {
        final preJunior = int.parse(card.coopNumber) <= 3;
        expect(card.className, preJunior ? 'Pre-Junior' : 'Junior');
        expect(card.classEntryCount, preJunior ? 3 : 2);
        expect(card.classExhibitorCount, preJunior ? 3 : 2);
      }
    },
  );
}
