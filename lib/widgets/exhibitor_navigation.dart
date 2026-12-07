import 'package:flutter/material.dart';

import '../screens/my_animals_screen.dart';
import '../screens/my_entries_screen.dart';
import '../screens/show_list_screen.dart';
import '../services/page_refresh_navigation.dart';
import 'show_section_tabs.dart';

enum ExhibitorDestination {
  shows('Shows'),
  entries('My Entries'),
  animals('My Animals');

  const ExhibitorDestination(this.label);

  final String label;
}

class ExhibitorNavigation extends StatelessWidget {
  const ExhibitorNavigation({super.key, required this.current});

  final ExhibitorDestination current;

  static const fromShowsRoute = 'exhibitor-tab';

  void _select(BuildContext context, ExhibitorDestination destination) {
    if (destination == current) return;

    final navigator = Navigator.of(context);
    final fromShows = ModalRoute.of(context)?.settings.name == fromShowsRoute;
    if (destination == ExhibitorDestination.shows &&
        fromShows &&
        navigator.canPop()) {
      navigator.pop();
      return;
    }

    final route = MaterialPageRoute<void>(
      settings:
          RefreshLocation(switch (destination) {
            ExhibitorDestination.shows => RefreshPage.home,
            ExhibitorDestination.entries => RefreshPage.entries,
            ExhibitorDestination.animals => RefreshPage.animals,
          }).settings(
            name: current == ExhibitorDestination.shows || fromShows
                ? fromShowsRoute
                : null,
          ),
      builder: (_) => switch (destination) {
        ExhibitorDestination.shows => const ShowListScreen(),
        ExhibitorDestination.entries => const MyEntriesScreen(),
        ExhibitorDestination.animals => const MyAnimalsScreen(),
      },
    );
    if (current == ExhibitorDestination.shows) {
      navigator.push(route);
    } else {
      navigator.pushReplacement(route);
    }
  }

  @override
  Widget build(BuildContext context) => ShowSectionTabs(
    labels: {
      for (final destination in ExhibitorDestination.values)
        destination: destination.label,
    },
    selected: current,
    onSelected: (destination) => _select(context, destination),
  );
}
