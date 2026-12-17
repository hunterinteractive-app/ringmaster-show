import 'screens/admin/admin_resources_screen.dart';
import 'screens/my_animals_screen.dart';
import 'screens/account_settings_screen.dart';
import 'screens/household_access_screen.dart';
import 'screens/admin/edit_show_settings_screen.dart';
import 'services/household_session.dart';
import 'services/page_refresh_navigation.dart';
import 'services/support_delegation.dart';
import 'widgets/support_idle_guard.dart';
import 'services/support_impersonation_session.dart';
import 'services/support_tab.dart';
import 'services/show_assistant_service.dart';
import 'widgets/show_assistant.dart';
import 'screens/my_entries_screen.dart';
import 'screens/exhibitor_past_reports_screen.dart';
// lib/main.dart
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:ringmaster_show/services/ringmaster_backend.dart';
import 'package:screenshot/screenshot.dart';
import 'package:ringmaster_show/services/help_report_service.dart';

import 'package:ringmaster_show/screens/admin/judging/mobile/qr_results_entry_screen.dart';
import 'package:ringmaster_show/screens/admin/judging/mobile/table_qr_queue_screen.dart';
import 'package:ringmaster_show/screens/admin/square_connect_return_screen.dart';
import 'package:ringmaster_show/screens/square_payment_return_screen.dart';
import 'package:ringmaster_show/screens/exhibitor_checkin_portal_screen.dart';

import 'screens/login_screen.dart';
import 'screens/convention_sale_screen.dart';
import 'screens/show_list_screen.dart';
import 'screens/account_profile_setup_screen.dart';

import 'config/supabase_config.dart';
import 'config/release_config.dart';
import 'config/show_layout_rollout.dart';
import 'theme/app_theme.dart';
import 'services/app_init_service.dart';
import 'widgets/show_layout_scope.dart';

SupabaseClient get supabase => ringMasterClient;

Uri? initialQrUri;
Uri? initialCheckinUri;
bool initialDemoMode = false;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  SupabaseConfig.validate();

  await Supabase.initialize(
    url: SupabaseConfig.url,
    publishableKey: SupabaseConfig.anonKey,
  );

  // Restore before any widget or data service can capture a client. A failed
  // restore must never continue into an admin workspace with stale show URLs.
  final id = savedSupportSession;
  if (id != null) {
    try {
      await SupportImpersonationSession.restore(id);
    } catch (_) {
      runApp(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('This support session is no longer available.'),
                  TextButton(
                    onPressed: () => restartSupportTab(null),
                    child: const Text('Return to administrator account'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      return;
    }
  }
  initialQrUri = _qrUriFromBrowser();
  initialCheckinUri = _checkinUriFromBrowser();
  initialDemoMode = _demoModeFromBrowser();

  runApp(const MyApp());
}

Uri? _qrUriFromBrowser() {
  final fragment = Uri.base.fragment.trim();

  if (fragment.isNotEmpty) {
    final uri = Uri.parse(fragment);
    if (uri.path == '/qr-results-entry' || uri.path == '/qr-table-results') {
      return uri;
    }
  }

  final path = Uri.base.path.trim();
  if (path.endsWith('/qr-results-entry') ||
      path.endsWith('/qr-table-results')) {
    return Uri.base;
  }

  return null;
}

Uri? _checkinUriFromBrowser() {
  final fragment = Uri.base.fragment.trim();
  if (fragment.isNotEmpty) {
    final uri = Uri.parse(fragment);
    if (uri.path == '/checkin') return uri;
  }
  return Uri.base.path.endsWith('/checkin') ? Uri.base : null;
}

Uri? _conventionUriFromBrowser() {
  final fragment = Uri.base.fragment.trim();
  if (fragment.isNotEmpty) {
    final uri = Uri.tryParse(fragment);
    if (uri?.path == '/convention-sale') return uri;
  }
  return Uri.base.path.endsWith('/convention-sale') ? Uri.base : null;
}

bool _isCheckinPortalHost() =>
    Uri.base.host.toLowerCase() == 'checkin.ringmasterone.com';

bool _demoModeFromBrowser() {
  final fragment = Uri.base.fragment.trim();

  if (fragment.isNotEmpty) {
    final uri = Uri.parse(fragment);
    if (uri.path == '/demo') return true;
  }

  final path = Uri.base.path.trim();
  return path.endsWith('/demo');
}

Uri? _squareConnectUriFromBrowser() {
  final fragment = Uri.base.fragment.trim();
  if (fragment.isNotEmpty) {
    final uri = Uri.parse(fragment);
    if (uri.path == '/square-connect') return uri;
  }
  return Uri.base.path.endsWith('/square-connect') ? Uri.base : null;
}

Widget _qrScreenFromUri(Uri uri) {
  return QrResultsEntryScreen(
    showId: uri.queryParameters['showId'] ?? '',
    sectionId: uri.queryParameters['sectionId'] ?? '',
    breedId:
        uri.queryParameters['breedId'] ?? uri.queryParameters['breed'] ?? '',
    token: uri.queryParameters['token'] ?? '',
    varietyKey: uri.queryParameters['varietyKey'],
    groupKey: uri.queryParameters['groupKey'],
    classSexLabel: uri.queryParameters['classSexLabel'],
  );
}

Widget _tableQrScreenFromUri(Uri uri) {
  return TableQrQueueScreen(
    showId: uri.queryParameters['showId'] ?? '',
    tableNumber:
        uri.queryParameters['table'] ??
        uri.queryParameters['tableNumber'] ??
        '',
    token: uri.queryParameters['token'] ?? '',
  );
}

class MyApp extends StatefulWidget {
  const MyApp({super.key});

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> {
  final _pageRefresh = PageRefreshNavigation(
    account: () {
      final user = supabase.auth.currentUser;
      if (user == null ||
          initialDemoMode ||
          Uri.base.queryParameters.containsKey('stripe') ||
          Uri.tryParse(
                Uri.base.fragment,
              )?.queryParameters.containsKey('stripe') ==
              true ||
          SupportImpersonationSession.isActive) {
        return null;
      }
      return '${user.id}/${HouseholdSession.ownerUserId ?? user.id}';
    },
  );

  @override
  Widget build(BuildContext context) {
    return PageRefreshScope(
      navigation: _pageRefresh,
      child: Screenshot(
        controller: HelpReportService.screenshotController,
        child: MaterialApp(
          title: 'RingMaster Show',
          theme: AppTheme.lightTheme,
          navigatorKey: ShowAssistantController.instance.navigatorKey,
          navigatorObservers: [
            ShowAssistantController.instance.navigation,
            _pageRefresh,
          ],
          builder: (context, child) => SupportIdleGuard(
            controller: RingMasterData.idle,
            onExit: SupportImpersonationSession.finish,
            child: Column(
              children: [
                if (RingMasterData.delegated)
                  Material(
                    color: AppColors.secondaryButton,
                    child: SafeArea(
                      bottom: false,
                      child: Row(
                        children: [
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              'Support Mode • ${SupportImpersonationSession.current.value?.email}',
                              style: const TextStyle(color: Colors.white),
                            ),
                          ),
                          TextButton(
                            onPressed: () async {
                              await SupportImpersonationSession.finish();
                            },
                            child: const Text(
                              'Exit',
                              style: TextStyle(color: Colors.white),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                Expanded(
                  child: ShowLayoutHost(
                    rollout: initialDemoMode || _demoModeFromBrowser()
                        ? ShowLayoutRollout.classic
                        : ShowLayoutRollout.current,
                    child: ShowAssistantOverlay(
                      child: child ?? const SizedBox.shrink(),
                    ),
                  ),
                ),
                const _BuildGenerationFooter(),
              ],
            ),
          ),
          home: const Root(),
          onGenerateRoute: (settings) {
            if (settings.name == '/assistant/entries') {
              return MaterialPageRoute(
                settings: const RefreshLocation(RefreshPage.entries).settings(),
                builder: (_) => const MyEntriesScreen(),
              );
            }
            if (settings.name == '/assistant/reports') {
              return MaterialPageRoute(
                settings: const RefreshLocation(RefreshPage.reports).settings(),
                builder: (context) => ShowLayoutScope.isUpdated(context)
                    ? const MyEntriesScreen(showPastReports: true)
                    : const ExhibitorPastReportsScreen(),
              );
            }
            final assistantDestinations = <String, WidgetBuilder>{
              '/assistant/resources': (_) => const AdminResourcesScreen(),
              '/assistant/animals': (_) => const MyAnimalsScreen(),
              '/assistant/account': (_) => const AccountSettingsScreen(),
              '/assistant/household': (_) => const HouseholdAccessScreen(),
              '/assistant/shows': (_) => const ShowListScreen(),
              '/assistant/manage': (_) => settings.arguments is String
                  ? EditShowSettingsScreen(showId: settings.arguments as String)
                  : const ShowListScreen(),
            };
            final destination = assistantDestinations[settings.name];
            if (destination != null) {
              final location = switch (settings.name) {
                '/assistant/resources' => const RefreshLocation(
                  RefreshPage.resources,
                ),
                '/assistant/animals' => const RefreshLocation(
                  RefreshPage.animals,
                ),
                '/assistant/account' => const RefreshLocation(
                  RefreshPage.account,
                ),
                '/assistant/household' => const RefreshLocation(
                  RefreshPage.household,
                ),
                '/assistant/manage' when settings.arguments is String =>
                  RefreshLocation(
                    RefreshPage.showSettings,
                    showId: settings.arguments as String,
                  ),
                _ => const RefreshLocation(RefreshPage.home),
              };
              return MaterialPageRoute(
                settings: location.settings(),
                builder: destination,
              );
            }
            final routeUri = Uri.parse(settings.name ?? '');
            if (routeUri.path == '/convention-sale') {
              return MaterialPageRoute(
                builder: (_) => ConventionSaleScreen(initialUri: routeUri),
              );
            }
            Uri uri = routeUri;

            if (Uri.base.fragment.isNotEmpty) {
              uri = Uri.parse(Uri.base.fragment);
            }

            if (uri.path == '/qr-table-results') {
              return MaterialPageRoute(
                builder: (_) => _tableQrScreenFromUri(uri),
              );
            }

            if (uri.path == '/qr-results-entry') {
              return MaterialPageRoute(builder: (_) => _qrScreenFromUri(uri));
            }

            if (uri.path == '/checkin') {
              return MaterialPageRoute(
                builder: (_) => ExhibitorCheckinPortalScreen(
                  initialToken: uri.queryParameters['token'],
                ),
              );
            }

            if (uri.path == '/convention-sale') {
              return MaterialPageRoute(
                builder: (_) => ConventionSaleScreen(initialUri: uri),
              );
            }

            if (uri.path == '/demo') {
              return MaterialPageRoute(builder: (_) => const DemoLoginScreen());
            }

            if (uri.path == '/square-connect') {
              return MaterialPageRoute(
                builder: (_) => SquareConnectReturnScreen(uri: uri),
              );
            }

            if (uri.path == '/square-payment-return') {
              return MaterialPageRoute(
                builder: (_) => SquarePaymentReturnScreen(uri: uri),
              );
            }

            return null;
          },
        ),
      ),
    );
  }
}

class _BuildGenerationFooter extends StatelessWidget {
  const _BuildGenerationFooter();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      color: Theme.of(context).colorScheme.surface,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      child: SafeArea(
        top: false,
        child: Text(
          'Version $appGeneration',
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

class Root extends StatefulWidget {
  const Root({super.key});

  @override
  State<Root> createState() => _RootState();
}

class _RootState extends State<Root> {
  String? _startupUserId;
  bool _loading = true;
  bool _hasExhibitor = false;
  String? _msg;

  StreamSubscription<AuthState>? _authSub;

  @override
  void initState() {
    super.initState();

    initialQrUri ??= _qrUriFromBrowser();
    initialCheckinUri ??= _checkinUriFromBrowser();
    initialDemoMode = initialDemoMode || _demoModeFromBrowser();

    _refresh();

    _authSub = supabase.auth.onAuthStateChange.listen((data) {
      if (!mounted) return;
      final event = data.event;
      final session = data.session;

      initialQrUri ??= _qrUriFromBrowser();
      initialCheckinUri ??= _checkinUriFromBrowser();
      initialDemoMode = initialDemoMode || _demoModeFromBrowser();

      if (event == AuthChangeEvent.signedOut || session == null) {
        if (event == AuthChangeEvent.signedOut) {
          PageRefreshScope.maybeOf(context)?.forget();
        }
        AppInitService.reset();
      } else if (session.user.id == _startupUserId) {
        // Refreshing a token or re-announcing the same sign-in must not dispose
        // the show list underneath an open agreement dialog.
        return;
      }

      _refresh();
    });
  }

  @override
  void dispose() {
    _authSub?.cancel();
    super.dispose();
  }

  Future<void> _refresh() async {
    final user = supabase.auth.currentUser;
    _startupUserId = user?.id;
    final demoMode = initialDemoMode || _demoModeFromBrowser();

    if (user == null) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _hasExhibitor = false;
        _msg = null;
      });
      return;
    }

    if (demoMode || RingMasterData.delegated) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _hasExhibitor = true;
        _msg = null;
      });
      return;
    }

    if (!mounted) return;
    setState(() {
      _loading = true;
      _msg = null;
    });

    try {
      await AppInitService.initializeForCurrentUser();
      try {
        await HouseholdSession.refresh();
      } on PostgrestException catch (e) {
        // Allow the existing portal during a staged database rollout.
        if (e.code != 'PGRST202') rethrow;
      }

      final row = await supabase
          .from('exhibitors')
          .select('id')
          .eq('owner_user_id', user.id)
          .limit(1)
          .maybeSingle();

      if (!mounted || supabase.auth.currentUser?.id != user.id) return;
      setState(() {
        _hasExhibitor =
            row != null ||
            HouseholdSession.invitations.isNotEmpty ||
            HouseholdSession.households.length > 1;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || supabase.auth.currentUser?.id != user.id) return;
      setState(() {
        _loading = false;
        _hasExhibitor = false;
        _msg = 'Startup check failed: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final qrUri = initialQrUri ?? _qrUriFromBrowser();
    final checkinUri = initialCheckinUri ?? _checkinUriFromBrowser();
    final session = supabase.auth.currentSession;
    final demoMode = initialDemoMode || _demoModeFromBrowser();
    final squareConnectUri = _squareConnectUriFromBrowser();

    if (qrUri != null) {
      if (qrUri.path == '/qr-table-results') {
        return _tableQrScreenFromUri(qrUri);
      }
      return _qrScreenFromUri(qrUri);
    }

    if (checkinUri != null || _isCheckinPortalHost()) {
      return ExhibitorCheckinPortalScreen(
        initialToken: checkinUri?.queryParameters['token'],
      );
    }

    if (demoMode) {
      return const DemoLoginScreen();
    }

    final conventionUri = _conventionUriFromBrowser();
    if (conventionUri != null) {
      return ConventionSaleScreen(initialUri: conventionUri);
    }

    if (session == null) return const LoginScreen(rootManaged: true);

    if (squareConnectUri != null) {
      return SquareConnectReturnScreen(uri: squareConnectUri);
    }

    if (_loading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    if (_msg != null) {
      return Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(_msg!, textAlign: TextAlign.center),
                const SizedBox(height: 12),
                FilledButton(onPressed: _refresh, child: const Text('Retry')),
              ],
            ),
          ),
        ),
      );
    }

    // if (demoMode) return const ShowListScreen(demoMode: true);

    if (!_hasExhibitor) return const AccountProfileSetupScreen();

    return const ShowListScreen();
  }
}
