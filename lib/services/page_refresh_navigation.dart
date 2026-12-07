import 'dart:convert';

import 'package:flutter/widgets.dart';

import 'page_refresh_storage.dart';

enum RefreshPage {
  home,
  adminShows,
  showSettings,
  exhibitorSanctions,
  enterShow,
  breedCounts,
  animals,
  entries,
  reports,
  account,
  household,
  resources,
  helpRequests,
  superintendent,
  superAdmin,
  cart,
  showAddons,
}

/// A saved destination contains identifiers only. Forms are rebuilt from
/// saved data and never serialize their controllers or arguments.
class RefreshLocation {
  const RefreshLocation(this.page, {this.showId, this.section, this.detail});

  final RefreshPage page;
  final String? showId;
  final String? section;
  final String? detail;

  RouteSettings settings({String? name}) =>
      RouteSettings(name: name, arguments: this);

  Map<String, Object?> toJson() => {
    'page': page.name,
    'showId': showId,
    'section': section,
    'detail': detail,
  };

  static RefreshLocation? fromJson(Object? raw) {
    if (raw is! Map<String, dynamic>) return null;
    final page = RefreshPage.values.asNameMap()[raw['page']];
    if (page == null || page == RefreshPage.home) return null;
    String? identifier(String key) {
      final value = raw[key];
      return value is String && RegExp(r'^[a-zA-Z0-9_-]{1,80}$').hasMatch(value)
          ? value
          : null;
    }

    return RefreshLocation(
      page,
      showId: identifier('showId'),
      section: identifier('section'),
      detail: identifier('detail'),
    );
  }
}

class PageRefreshNavigation extends NavigatorObserver {
  PageRefreshNavigation({
    required this.account,
    this.read = readPageRefreshLocation,
    this.write = writePageRefreshLocation,
  });

  final String? Function() account;
  final String? Function() read;
  final void Function(String?) write;
  final _routes = <Route<dynamic>>[];
  final _locations = <Route<dynamic>, RefreshLocation>{};
  bool _started = false;
  bool _restoring = false;

  /// Called once, after the home screen finishes its normal sign-in checks.
  Future<void> restore(
    Future<void> Function(RefreshLocation location) open,
  ) async {
    final owner = account();
    if (_started || owner == null) return;
    _started = true;
    _restoring = true;
    try {
      final saved = read();
      if (saved == null) return;
      Object? decoded;
      try {
        decoded = jsonDecode(saved);
      } on FormatException {
        return;
      }
      if (decoded is! Map<String, dynamic> || decoded['owner'] != owner) {
        return;
      }
      final location = RefreshLocation.fromJson(decoded['location']);
      if (location != null) await open(location);
    } finally {
      _restoring = false;
      _remember();
    }
  }

  void forget() => write(null);

  void updateLocation(BuildContext context, RefreshLocation location) {
    final route = ModalRoute.of(context);
    if (!_routes.contains(route)) return;
    _locations[route!] = location;
    _remember();
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _routes.add(route);
    _remember();
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    didRemove(route, previousRoute);
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _routes.remove(route);
    _locations.remove(route);
    _remember();
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    final index = oldRoute == null ? -1 : _routes.indexOf(oldRoute);
    if (index != -1) {
      if (newRoute == null) {
        _routes.removeAt(index);
      } else {
        _routes[index] = newRoute;
      }
    }
    _locations.remove(oldRoute);
    _remember();
  }

  void _remember() {
    if (!_started || _restoring) return;
    final owner = account();
    if (owner == null) return;
    for (final route in _routes.reversed) {
      final location = _locations[route] ?? route.settings.arguments;
      if (location is! RefreshLocation) continue;
      if (location.page == RefreshPage.home) break;
      write(jsonEncode({'owner': owner, 'location': location.toJson()}));
      return;
    }
    forget();
  }
}

class PageRefreshScope extends InheritedWidget {
  const PageRefreshScope({
    super.key,
    required this.navigation,
    required super.child,
  });

  final PageRefreshNavigation navigation;

  static PageRefreshNavigation? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<PageRefreshScope>()?.navigation;

  @override
  bool updateShouldNotify(PageRefreshScope oldWidget) =>
      navigation != oldWidget.navigation;
}
