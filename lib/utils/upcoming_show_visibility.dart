/// Published shows are discoverable during their animal entry window, through
/// the show's last calendar day. [now] supplies the viewer's calendar date.
List<Map<String, dynamic>> visibleUpcomingShows(
  Iterable<Map<String, dynamic>> shows, {
  required DateTime now,
  Iterable<Map<String, dynamic>> contestShows = const [],
}) {
  final today = now.toIso8601String().substring(0, 10);
  final openContestIds = contestShows
      .where((show) => show['contest_registration_open'] == true)
      .map((show) => show['id'].toString())
      .toSet();
  final visible = shows
      .where((show) {
        if (show['is_published'] != true) return false;
        // PostgREST returns the date columns as YYYY-MM-DD.
        final lastShowDate = show['end_date'] ?? show['start_date'];
        if (lastShowDate != null &&
            lastShowDate.toString().compareTo(today) < 0) {
          return false;
        }
        for (final field in ['entry_open_at', 'entry_close_at']) {
          final value = show[field];
          if (value == null) continue;
          final date = DateTime.tryParse(value.toString());
          if (date == null) return false;
          if (field == 'entry_open_at' && now.isBefore(date)) return false;
          if (field == 'entry_close_at' && now.isAfter(date)) return false;
        }
        return true;
      })
      .map(
        (show) => <String, dynamic>{
          ...show,
          'contest_registration_open': openContestIds.contains(
            show['id'].toString(),
          ),
        },
      )
      .toList();
  visible.sort(
    (a, b) => (a['start_date'] ?? '').toString().compareTo(
      (b['start_date'] ?? '').toString(),
    ),
  );
  return visible;
}
