import '../reporting_core/network/transient_retry.dart';
import 'ringmaster_backend.dart';

class ShowComparisonOption {
  ShowComparisonOption.fromJson(Map<String, dynamic> data)
    : id = data['show_id'] as String,
      name = data['show_name'] as String,
      date = DateTime.parse(data['show_date'] as String),
      clubName = data['club_name'] as String?;

  final String id;
  final String name;
  final DateTime date;
  final String? clubName;
}

class ShowComparisonEdition {
  ShowComparisonEdition.fromJson(Map<String, dynamic> data)
    : show = ShowComparisonOption.fromJson(data),
      activeEntries = (data['active_entries'] as num).toInt(),
      exhibitors = (data['exhibitors'] as num).toInt(),
      matchType = data['match_type'] as String;

  final ShowComparisonOption show;
  final int activeEntries;
  final int exhibitors;
  final String matchType;
}

class ShowComparison {
  ShowComparison.fromJson(Map<String, dynamic> data)
    : automatic = data['automatic'] as bool,
      editions = [
        for (final row in data['shows'] as List)
          ShowComparisonEdition.fromJson(Map<String, dynamic>.from(row as Map)),
      ];

  static const maxPastShows = 3;

  final bool automatic;
  final List<ShowComparisonEdition> editions;
}

class ShowComparisonService {
  const ShowComparisonService(this.showId);

  final String showId;

  Future<ShowComparison> load() async {
    final data = await retryTransient(
      () => ringMasterClient.rpc(
        'get_show_comparison',
        params: {'p_show_id': showId},
      ),
    );
    return ShowComparison.fromJson(Map<String, dynamic>.from(data as Map));
  }

  Future<List<ShowComparisonOption>> findShows(String search) async {
    final result = await retryTransient(
      () => ringMasterClient.rpc(
        'find_show_comparison_options',
        params: {'p_show_id': showId, 'p_search': search.trim()},
      ),
    );
    return [
      for (final row in result as List)
        ShowComparisonOption.fromJson(Map<String, dynamic>.from(row as Map)),
    ];
  }

  Future<void> save(List<String>? selectedIds) async {
    await ringMasterClient.rpc(
      'set_show_comparison',
      params: {'p_show_id': showId, 'p_comparison_ids': selectedIds},
    );
  }
}
