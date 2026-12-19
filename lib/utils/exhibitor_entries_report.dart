import 'dart:convert';

import '../services/catalog/recognition_timeline.dart';
import '../screens/admin/closeout/utils/report_entry_order.dart';
import 'species_sex.dart';

String buildExhibitorEntriesReport({
  required String showName,
  required Map<String, List<Map<String, dynamic>>> exhibitorBuckets,
  required String Function(String?) exhibitorLabel,
  required String Function(String?) sectionLabel,
  required String deadlineText,
  required String generatedAt,
}) {
  String esc(Object? value) => htmlEscape.convert((value ?? '').toString());

  final exhibitorIds = exhibitorBuckets.keys.toList()
    ..sort(
      (a, b) => exhibitorLabel(
        a,
      ).toLowerCase().compareTo(exhibitorLabel(b).toLowerCase()),
    );

  final totalEntries = exhibitorBuckets.values.fold<int>(
    0,
    (sum, list) => sum + list.length,
  );

  final buffer = StringBuffer();

  buffer.writeln('''
<!doctype html>
<html>
<head>
  <meta charset="utf-8">
  <title>${esc(showName)} Entries</title>
  <style>
    @page { size: letter; margin: 0.45in; }
    * { box-sizing: border-box; }
    body {
      margin: 0;
      font-family: Arial, Helvetica, sans-serif;
      color: #111827;
      background: #ffffff;
      font-size: 12px;
    }
    .header {
      border: 2px solid #0f2d52;
      border-radius: 12px;
      padding: 16px 18px;
      margin-bottom: 16px;
      background: #f8fafc;
    }
    .brand {
      font-size: 12px;
      text-transform: uppercase;
      letter-spacing: 1.5px;
      color: #0f2d52;
      font-weight: 700;
      margin-bottom: 4px;
    }
    h1 {
      margin: 0;
      font-size: 24px;
      color: #0f2d52;
    }
    .subtitle {
      margin-top: 6px;
      color: #374151;
      font-size: 13px;
    }
    .summary {
      display: flex;
      gap: 10px;
      flex-wrap: wrap;
      margin-top: 12px;
    }
    .pill {
      border: 1px solid #cbd5e1;
      border-radius: 999px;
      padding: 6px 10px;
      background: #ffffff;
      font-weight: 700;
      color: #1f2937;
    }
    .notice {
      border-left: 5px solid #f6c834;
      padding: 10px 12px;
      margin: 0 0 16px 0;
      background: #fffbeb;
      color: #374151;
      line-height: 1.4;
    }
    .exhibitor {
      break-inside: avoid;
      page-break-inside: avoid;
      margin-bottom: 18px;
      border: 1px solid #d1d5db;
      border-radius: 12px;
      overflow: hidden;
    }
    .exhibitor-head {
      background: #0f2d52;
      color: #ffffff;
      padding: 10px 12px;
      display: flex;
      justify-content: space-between;
      gap: 12px;
      align-items: center;
      font-weight: 700;
    }
    .entry-count {
      font-size: 11px;
      background: rgba(255,255,255,.16);
      border-radius: 999px;
      padding: 4px 8px;
      white-space: nowrap;
    }
    table {
      width: 100%;
      border-collapse: collapse;
    }
    th {
      background: #e5e7eb;
      color: #111827;
      text-align: left;
      font-size: 10px;
      text-transform: uppercase;
      letter-spacing: .4px;
      padding: 7px 6px;
      border-bottom: 1px solid #9ca3af;
    }
    td {
      padding: 7px 6px;
      border-bottom: 1px solid #e5e7eb;
      vertical-align: top;
    }
    tr:last-child td { border-bottom: none; }
    tr:nth-child(even) td { background: #f9fafb; }
    .status-scratched {
      color: #991b1b;
      font-weight: 700;
    }
    .footer {
      margin-top: 18px;
      padding-top: 10px;
      border-top: 1px solid #d1d5db;
      color: #6b7280;
      font-size: 10px;
      display: flex;
      justify-content: space-between;
      gap: 12px;
    }
    @media print {
      .no-print { display: none; }
      body { font-size: 11px; }
      .exhibitor { break-inside: avoid; page-break-inside: avoid; }
      .exhibitor-head { background: #ffffff; color: #0f2d52; border-bottom: 1px solid #d1d5db; }
    }
  </style>
</head>
<body>
  <div class="header">
    <div class="brand">RingMaster Show</div>
    <h1>${esc(showName)}</h1>
    <div class="subtitle">Exhibitor Entries Report</div>
    <div class="summary">
      <div class="pill">${exhibitorIds.length} exhibitor${exhibitorIds.length == 1 ? '' : 's'}</div>
      <div class="pill">$totalEntries entr${totalEntries == 1 ? 'y' : 'ies'}</div>
      <div class="pill">${esc(deadlineText)}</div>
    </div>
  </div>

  <div class="notice">
    Please review all entries carefully. If anything is incorrect, contact the show secretary before judging begins.
    This report is intended to match the check-in style used by show administration.
  </div>
''');

  for (final exhibitorId in exhibitorIds) {
    final exhibitorName = exhibitorLabel(exhibitorId);
    final entries = List<Map<String, dynamic>>.from(
      exhibitorBuckets[exhibitorId] ?? const [],
    )..sort(compareReportEntryRows);
    final breedSexByAnimalAndSection = <(Object?, Object?), String>{};
    for (final entry in entries) {
      if (entry['is_fur'] == true || entry['animal_id'] == null) continue;
      final sex = displaySexForSpecies(
        species: entry['species'],
        sex: entry['sex'],
        className: entry['class_name'],
      );
      if (sex.isNotEmpty) {
        breedSexByAnimalAndSection[(entry['animal_id'], entry['section_id'])] =
            sex;
      }
    }

    buffer.writeln('''
  <section class="exhibitor">
    <div class="exhibitor-head">
      <div>${esc(exhibitorName)}</div>
      <div class="entry-count">${entries.length} entr${entries.length == 1 ? 'y' : 'ies'}</div>
    </div>
    <table>
      <thead>
        <tr>
          <th>Section</th>
          <th>Animal</th>
          <th>Tattoo / Ear #</th>
          <th>Breed</th>
          <th>Variety</th>
          <th>Class</th>
          <th>Sex</th>
          <th>Status</th>
        </tr>
      </thead>
      <tbody>
''');

    for (final e in entries) {
      final isFur = e['is_fur'] == true;
      final species = e['species'];
      final className = e['class_name'];
      final furVariety = (e['fur_variety'] as String?)?.trim();
      final variety = isFur && furVariety?.isNotEmpty == true
          ? furVariety
          : resultsRecognitionDisplayName((e['variety'] ?? '').toString(), e);
      final breed = resultsBreedDisplayName((e['breed'] ?? '').toString(), e);
      var sex = displaySexForSpecies(
        species: species,
        sex: e['sex'],
        className: className,
      );
      if (isFur && sex.isEmpty) {
        final breedSex =
            breedSexByAnimalAndSection[(e['animal_id'], e['section_id'])];
        final animal = e['animal'];
        sex =
            breedSex ??
            displaySexForSpecies(
              species: species,
              sex: animal is Map ? animal['sex'] : null,
            );
      }
      final rawStatus = (e['status'] ?? 'entered').toString().trim();
      final status = rawStatus.isEmpty ? 'entered' : rawStatus;
      final statusClass = status.toLowerCase() == 'scratched'
          ? ' class="status-scratched"'
          : '';

      buffer.writeln('''
        <tr>
          <td>${esc(sectionLabel(e['section_id'] as String?))}</td>
          <td>${esc(e['animal_name'])}</td>
          <td>${esc(e['tattoo'])}</td>
          <td>${esc(breed)}</td>
          <td>${esc(variety)}</td>
          <td>${esc(isFur ? 'Fur / Wool' : displayClassNameForSpecies(species: species, className: className))}</td>
          <td>${esc(sex)}</td>
          <td$statusClass>${esc(status)}</td>
        </tr>
''');
    }

    buffer.writeln('''
      </tbody>
    </table>
  </section>
''');
  }

  buffer.writeln('''
  <div class="footer">
    <div>Generated by RingMaster Show</div>
    <div>${esc(generatedAt)}</div>
  </div>
  <script>
    window.addEventListener('load', function () {
      setTimeout(function () { window.print(); }, 350);
    });
  </script>
</body>
</html>
''');

  return buffer.toString();
}
