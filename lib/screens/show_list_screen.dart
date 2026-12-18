import 'package:ringmaster_show/services/page_refresh_navigation.dart';
import '../widgets/show_favorite_button.dart';
import 'dart:async';
import '../services/show_assistant_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../widgets/household_access_announcement.dart';
import '../services/household_session.dart';
import 'household_access_screen.dart';
import 'package:ringmaster_show/widgets/account_exhibitor_welcome.dart';
import 'package:ringmaster_show/reporting_core/network/transient_retry.dart';
// lib/screens/show_list_screen.dart
// ignore_for_file: deprecated_member_use

import 'package:flutter/material.dart';
import '../widgets/exhibitor_navigation.dart';
import '../widgets/show_layout_scope.dart';
import '../widgets/convention_sale_banner.dart';
import 'package:ringmaster_show/services/ringmaster_backend.dart';

import 'package:ringmaster_show/screens/admin/admin_shows_screen.dart';
import 'package:ringmaster_show/screens/admin/admin_resources_screen.dart';
import 'package:ringmaster_show/screens/admin/edit_show_settings_screen.dart';
import 'package:ringmaster_show/screens/admin/entries_by_breed_section_table.dart';
import 'package:ringmaster_show/screens/admin/show_sanctions_dialog.dart';

import 'package:ringmaster_show/widgets/help_report_dialog.dart';
import 'login_screen.dart';
import 'my_animals_screen.dart';
import 'enter_show_screen.dart';
import 'cart_screen.dart';
import 'account_settings_screen.dart';
import 'my_entries_screen.dart';
import 'my_help_requests_screen.dart';
import 'package:ringmaster_show/screens/exhibitor_past_reports_screen.dart'
    as past_reports;
import 'legal/legal_agreement_dialog.dart';
import 'super_admin/superadmin_home_screen.dart';
import 'package:ringmaster_show/superintendent/superintendent_shows_screen.dart';
import 'package:ringmaster_show/services/superintendent_access_service.dart';
import 'account_profile_setup_screen.dart';

import '../services/legal_acceptance_service.dart';
import '../services/app_session.dart';
import '../services/show_permissions_service.dart';
import 'show_addons_screen.dart';
import '../services/show_addon_service.dart';
import '../services/show_payment_configuration_service.dart';
import '../utils/date_time_utils.dart';
import '../utils/upcoming_show_visibility.dart';
import '../theme/app_theme.dart';
import '../widgets/rm_widgets.dart';
import '../widgets/show_list_header.dart';
import '../widgets/rm_timezone_notice_banner.dart';

SupabaseClient get supabase => ringMasterClient;

enum _ShowInformationChoice { breedCounts, sanctions }

class _ShowInformationOption extends StatelessWidget {
  const _ShowInformationOption({
    required this.icon,
    required this.title,
    required this.description,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String description;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Material(
      color: colorScheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: colorScheme.outlineVariant),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              Icon(icon, color: colorScheme.primary, size: 28),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      description,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              const Icon(Icons.chevron_right),
            ],
          ),
        ),
      ),
    );
  }
}

class ShowListScreen extends StatefulWidget {
  const ShowListScreen({
    super.key,
    this.demoMode = false,
    this.demoSecretaryMode = false,
  });

  final bool demoMode;
  final bool demoSecretaryMode;

  @override
  State<ShowListScreen> createState() => _ShowListScreenState();
}

class _ShowListScreenState extends State<ShowListScreen> {
  final TextEditingController _searchController = TextEditingController();

  late Future<_ShowListBundle> _bundleFuture;

  final Set<String> _favorites = {};
  final Set<String> _favoriteBusy = {};

  Future<void> _loadFavorites() async {
    if (widget.demoMode || SupportImpersonationSession.readOnly) return;
    final user = supabase.auth.currentUser;
    if (user == null) return;
    try {
      final rows = await supabase
          .from('show_favorites')
          .select('show_id')
          .eq('user_id', user.id);
      if (mounted) {
        setState(() {
          _favorites
            ..clear()
            ..addAll(rows.map((r) => r['show_id'].toString()));
        });
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Unable to load favorite shows. Refresh to retry.'),
          ),
        );
      }
    }
  }

  Future<void> _toggleFavorite(String id) async {
    final user = supabase.auth.currentUser;
    if (user == null || _favoriteBusy.contains(id)) return;
    final remove = _favorites.contains(id);
    setState(() => _favoriteBusy.add(id));
    try {
      if (remove) {
        await supabase
            .from('show_favorites')
            .delete()
            .eq('user_id', user.id)
            .eq('show_id', id);
      } else {
        await supabase.from('show_favorites').insert({
          'user_id': user.id,
          'show_id': id,
        });
      }
      if (mounted) {
        setState(() {
          if (remove) {
            _favorites.remove(id);
          } else {
            _favorites.add(id);
          }
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              remove
                  ? 'Show removed from favorites.'
                  : 'Show favorited. Its entry deadline syncs to your linked Breeder calendar, with reminders 1 day and 2 hours before.',
            ),
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Unable to save favorite. Please retry.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _favoriteBusy.remove(id));
    }
  }

  String _searchQuery = '';
  String _sortMode = 'date';
  String _stateFilter = 'All';
  bool _showSearchFilters = true;
  bool _showUpdatedFilters = false;
  bool _checkingLegal = true;
  String? _legalError;
  bool _canAccessAdmin = false;
  bool _canAccessSuperintendent = false;
  bool _loadingAdminAccess = true;
  String? _adminAccessError;
  bool _resolvingExhibitorAccount = false;
  // Temporary feature flag. Change to true when superintendent-role access
  // is ready to be released. Super admins always retain access.
  // CHANGE THIS TO TRUE
  static const bool _enableSuperintendentRoleAccess = true;
  Future<bool> _ensureExhibitorAccount() async {
    if (widget.demoMode || SupportImpersonationSession.isActive) {
      return true;
    }

    if (_resolvingExhibitorAccount) return false;
    try {
      await HouseholdSession.refresh();
      if (HouseholdSession.invitations.isNotEmpty ||
          HouseholdSession.households.length > 1) {
        return true;
      }
    } on PostgrestException catch (e) {
      if (e.code != 'PGRST202') rethrow;
    }

    final user = supabase.auth.currentUser;
    if (user == null) return false;

    _resolvingExhibitorAccount = true;

    try {
      final response = await retryTransient(
        () => supabase.functions.invoke(
          'claim-or-import-exhibitor',
          body: const {'action': 'lookup'},
        ),
      );

      final data = response.data is Map
          ? Map<String, dynamic>.from(response.data as Map)
          : <String, dynamic>{};

      final status = (data['status'] ?? '').toString();

      switch (status) {
        case 'already_exists':
        case 'imported':
        case 'claimed':
          return true;

        case 'claim_confirmation_required':
          final match = data['match'] is Map
              ? Map<String, dynamic>.from(data['match'] as Map)
              : <String, dynamic>{};

          final shouldClaim = await _showClaimConfirmationDialog(match);
          if (!shouldClaim) {
            return await _openManualAccountSetup();
          }

          final exhibitorId = (match['id'] ?? '').toString();
          if (exhibitorId.isEmpty) {
            return await _openManualAccountSetup();
          }

          return await _claimExhibitor(exhibitorId);

        case 'multiple_unclaimed_matches':
          final rawMatches = data['matches'];
          final matches = rawMatches is List
              ? rawMatches
                    .whereType<Map>()
                    .map((row) => Map<String, dynamic>.from(row))
                    .toList()
              : <Map<String, dynamic>>[];

          final selectedId = await _showMultipleClaimDialog(matches);
          if (selectedId == null) {
            return await _openManualAccountSetup();
          }

          return await _claimExhibitor(selectedId);

        case 'club_not_found':
        case 'club_multiple_matches':
        case 'incomplete_club_match':
          return await _openManualAccountSetup();

        default:
          throw Exception(
            (data['message'] ??
                    'Unable to verify or import your exhibitor account.')
                .toString(),
          );
      }
    } catch (error) {
      if (!mounted) return false;

      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) {
          return AlertDialog(
            title: const Text('Unable to Set Up Account'),
            content: Text(
              'RingMaster Show could not verify, claim, or import your '
              'account information.\n\n$error',
            ),
            actions: [
              FilledButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: const Text('Try Manual Setup'),
              ),
            ],
          );
        },
      );

      return await _openManualAccountSetup();
    } finally {
      _resolvingExhibitorAccount = false;
    }
  }

  Future<bool> _claimExhibitor(String exhibitorId) async {
    final response = await supabase.functions.invoke(
      'claim-or-import-exhibitor',
      body: {'action': 'claim', 'exhibitor_id': exhibitorId},
    );

    final data = response.data is Map
        ? Map<String, dynamic>.from(response.data as Map)
        : <String, dynamic>{};

    final status = (data['status'] ?? '').toString();

    if (status == 'claimed' || status == 'already_exists') {
      return true;
    }

    if (status == 'claim_unavailable') {
      if (!mounted) return false;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'That exhibitor record is no longer available to claim.',
          ),
          backgroundColor: AppColors.danger,
        ),
      );

      return await _openManualAccountSetup();
    }

    throw Exception(
      (data['message'] ?? 'Unable to claim the exhibitor record.').toString(),
    );
  }

  Future<bool> _openManualAccountSetup() async {
    if (!mounted) return false;

    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => const AccountProfileSetupScreen()),
    );

    return saved == true;
  }

  Future<bool> _showClaimConfirmationDialog(Map<String, dynamic> match) async {
    final displayName = (match['display_name'] ?? 'this exhibitor').toString();
    final city = (match['city'] ?? '').toString().trim();
    final state = (match['state'] ?? '').toString().trim();
    final phoneLastFour = (match['phone_last_four'] ?? '').toString().trim();

    final location = [
      city,
      state,
    ].where((value) => value.isNotEmpty).join(', ');

    return await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (dialogContext) {
            return AlertDialog(
              title: const Text('Existing Exhibitor Record Found'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'A show secretary previously created an exhibitor record '
                    'for $displayName.',
                  ),
                  if (location.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text('Location: $location'),
                  ],
                  if (phoneLastFour.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text('Phone ending in $phoneLastFour'),
                  ],
                  const SizedBox(height: 12),
                  const Text('Is this your exhibitor account?'),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(false),
                  child: const Text('No, Create New'),
                ),
                FilledButton(
                  onPressed: () => Navigator.of(dialogContext).pop(true),
                  child: const Text('Yes, Link Account'),
                ),
              ],
            );
          },
        ) ??
        false;
  }

  Future<String?> _showMultipleClaimDialog(
    List<Map<String, dynamic>> matches,
  ) async {
    if (matches.isEmpty) return null;

    String? selectedId;

    return await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: const Text('Select Your Exhibitor Record'),
              content: SizedBox(
                width: 520,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: matches.map((match) {
                      final id = (match['id'] ?? '').toString();
                      final name =
                          (match['display_name'] ?? 'Unnamed exhibitor')
                              .toString();
                      final city = (match['city'] ?? '').toString().trim();
                      final state = (match['state'] ?? '').toString().trim();
                      final phone = (match['phone_last_four'] ?? '')
                          .toString()
                          .trim();

                      final details = <String>[
                        if (city.isNotEmpty || state.isNotEmpty)
                          [
                            city,
                            state,
                          ].where((value) => value.isNotEmpty).join(', '),
                        if (phone.isNotEmpty) 'Phone ending in $phone',
                      ].join(' • ');

                      return RadioListTile<String>(
                        value: id,
                        groupValue: selectedId,
                        title: Text(name),
                        subtitle: details.isEmpty ? null : Text(details),
                        onChanged: (value) {
                          setDialogState(() {
                            selectedId = value;
                          });
                        },
                      );
                    }).toList(),
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  child: const Text('Create New Instead'),
                ),
                FilledButton(
                  onPressed: selectedId == null
                      ? null
                      : () => Navigator.of(dialogContext).pop(selectedId),
                  child: const Text('Link Selected Account'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  SupportImpersonatedUser? get _impersonatedUser =>
      SupportImpersonationSession.current.value;

  String? get _effectiveUserId => AppSession.effectiveUserId;

  static const Map<String, String> _stateAbbreviationToName = {
    'AL': 'Alabama',
    'AK': 'Alaska',
    'AZ': 'Arizona',
    'AR': 'Arkansas',
    'CA': 'California',
    'CO': 'Colorado',
    'CT': 'Connecticut',
    'DE': 'Delaware',
    'FL': 'Florida',
    'GA': 'Georgia',
    'HI': 'Hawaii',
    'ID': 'Idaho',
    'IL': 'Illinois',
    'IN': 'Indiana',
    'IA': 'Iowa',
    'KS': 'Kansas',
    'KY': 'Kentucky',
    'LA': 'Louisiana',
    'ME': 'Maine',
    'MD': 'Maryland',
    'MA': 'Massachusetts',
    'MI': 'Michigan',
    'MN': 'Minnesota',
    'MS': 'Mississippi',
    'MO': 'Missouri',
    'MT': 'Montana',
    'NE': 'Nebraska',
    'NV': 'Nevada',
    'NH': 'New Hampshire',
    'NJ': 'New Jersey',
    'NM': 'New Mexico',
    'NY': 'New York',
    'NC': 'North Carolina',
    'ND': 'North Dakota',
    'OH': 'Ohio',
    'OK': 'Oklahoma',
    'OR': 'Oregon',
    'PA': 'Pennsylvania',
    'RI': 'Rhode Island',
    'SC': 'South Carolina',
    'SD': 'South Dakota',
    'TN': 'Tennessee',
    'TX': 'Texas',
    'UT': 'Utah',
    'VT': 'Vermont',
    'VA': 'Virginia',
    'WA': 'Washington',
    'WV': 'West Virginia',
    'WI': 'Wisconsin',
    'WY': 'Wyoming',
    'DC': 'District of Columbia',
  };

  Future<bool> _loadSuperintendentAccessFlag() async {
    if (widget.demoMode) {
      return false;
    }

    final userId = _effectiveUserId;
    if (userId == null) return false;

    try {
      final access = await SuperintendentAccessService.loadShowAccess(userId);
      return access.isSuperAdmin ||
          (_enableSuperintendentRoleAccess && access.showIds.isNotEmpty);
    } catch (_) {
      return false;
    }
  }

  Future<void> _loadAdminAccess() async {
    final user = supabase.auth.currentUser;
    final effectiveUserId = _effectiveUserId;

    if (user == null || effectiveUserId == null || widget.demoMode) {
      if (!mounted) return;
      setState(() {
        _canAccessAdmin = false;
        _canAccessSuperintendent = false;
        _loadingAdminAccess = false;
        _adminAccessError = null;
      });
      return;
    }

    if (mounted) {
      setState(() {
        _loadingAdminAccess = true;
        _adminAccessError = null;
        _canAccessAdmin = false;
        _canAccessSuperintendent = false;
      });
    }

    var canAdmin = false;
    var canSuperintendent = false;

    try {
      if (SupportImpersonationSession.readOnly) {
        final supportAccess = await _loadSupportAccessSnapshot();
        canAdmin = supportAccess.canAccessAdmin;
        canSuperintendent = false;
      } else {
        final roleRows = await supabase
            .from('role_assignments')
            .select('show_id, role')
            .eq('user_id', effectiveUserId)
            .inFilter('role', const [
              'super_admin',
              'admin',
              'superintendent',
              'reporting_clerk',
              'contests_chair',
            ]);

        final showAdminRows = await supabase
            .from('show_admins')
            .select('show_id')
            .eq('user_id', effectiveUserId)
            .limit(1);

        canAdmin =
            (roleRows as List).isNotEmpty || (showAdminRows as List).isNotEmpty;

        canSuperintendent = (roleRows as List).cast<Map<String, dynamic>>().any(
          (row) {
            final role = (row['role'] ?? '').toString();
            return role == 'super_admin' ||
                (_enableSuperintendentRoleAccess && role == 'superintendent');
          },
        );
      }
    } catch (error) {
      debugPrint('Show access lookup failed: $error');
      _adminAccessError = 'Staff access could not be loaded. Please retry.';
      canAdmin = false;
    }

    if (!canSuperintendent) {
      try {
        canSuperintendent = await _loadSuperintendentAccessFlag();
      } catch (_) {
        canSuperintendent = false;
      }
    }

    if (!mounted) return;

    setState(() {
      _canAccessAdmin = canAdmin;
      _canAccessSuperintendent = canSuperintendent;
      _loadingAdminAccess = false;
    });
  }

  static final Map<String, String> _stateNameLookup = {
    for (final entry in _stateAbbreviationToName.entries)
      entry.value.toUpperCase(): entry.value,
  };

  @override
  void initState() {
    super.initState();
    _bundleFuture = Future.value(
      _ShowListBundle(
        shows: [],
        superAdminShows: [],
        adminShowIds: {},
        isSuperAdmin: false,
        hasAvailableShowCapacity: false,
        hasAnyAssignedShows: false,
        exhibitorWelcome: null,
      ),
    );
    _verifyLegalAcceptance();
    _loadFavorites();
    SupportImpersonationSession.current.addListener(_handleSupportModeChanged);
  }

  @override
  void dispose() {
    SupportImpersonationSession.current.removeListener(
      _handleSupportModeChanged,
    );
    _searchController.dispose();
    super.dispose();
  }

  void _handleSupportModeChanged() {
    if (!mounted) return;
    _loadAdminAccess();
    setState(() {
      _bundleFuture = _loadBundle();
    });
  }

  Future<List<Map<String, dynamic>>> _loadShows() async {
    final query = supabase
        .from('shows')
        .select(
          'id,name,start_date,end_date,location_name,is_published,entry_open_at,entry_close_at,is_demo,demo_resets_at',
        );

    if (widget.demoMode) {
      final res = await query
          .eq('id', '0f432fe8-2be2-467a-842f-ff3777436992')
          .limit(1);

      return (res as List).cast<Map<String, dynamic>>();
    }

    final now = DateTime.now();
    final today = now.toIso8601String().substring(0, 10);
    final timestamp = now.toUtc().toIso8601String();

    final res = await query
        .eq('is_published', true)
        .or(
          'and(or(entry_open_at.is.null,entry_open_at.lte.$timestamp),'
          'or(entry_close_at.is.null,entry_close_at.gte.$timestamp),'
          'or(end_date.gte.$today,and(end_date.is.null,'
          'or(start_date.is.null,start_date.gte.$today))))',
        )
        .order('start_date');

    final rows = (res as List).cast<Map<String, dynamic>>();
    final contestShows = await ShowAddonService().openContestShows();
    return visibleUpcomingShows(rows, now: now, contestShows: contestShows);
  }

  Future<Set<String>> _loadAdminShowIds() async {
    final userId = _effectiveUserId;
    if (userId == null) return <String>{};

    if (widget.demoMode && !widget.demoSecretaryMode) {
      return <String>{};
    }

    final allowedShowIds = <String>{};

    try {
      final roleRows = await supabase
          .from('role_assignments')
          .select('show_id, role')
          .eq('user_id', userId);

      const allowedRoles = {
        'super_admin',
        'admin',
        'superintendent',
        'reporting_clerk',
        'contests_chair',
      };

      allowedShowIds.addAll(
        (roleRows as List)
            .cast<Map<String, dynamic>>()
            .where((r) => allowedRoles.contains((r['role'] ?? '').toString()))
            .map((r) => (r['show_id'] ?? '').toString())
            .where((id) => id.isNotEmpty),
      );
    } catch (error) {
      throw StateError('Unable to load show role assignments. Please retry.');
    }

    try {
      final adminRows = await supabase
          .from('show_admins')
          .select('show_id')
          .eq('user_id', userId);

      allowedShowIds.addAll(
        (adminRows as List)
            .cast<Map<String, dynamic>>()
            .map((r) => (r['show_id'] ?? '').toString())
            .where((id) => id.isNotEmpty),
      );
    } catch (error) {
      throw StateError(
        'Unable to load show administrator assignments. Please retry.',
      );
    }

    if (widget.demoMode && widget.demoSecretaryMode) {
      allowedShowIds.add('0f432fe8-2be2-467a-842f-ff3777436992');
    }

    return allowedShowIds;
  }

  Future<bool> _hasAnyAssignedShows() async {
    final userId = _effectiveUserId;
    if (userId == null) return false;

    final rows = await supabase
        .from('role_assignments')
        .select('show_id')
        .eq('user_id', userId)
        .limit(1);

    return (rows as List).isNotEmpty;
  }

  Future<bool> _hasAvailableShowCapacity() async {
    final userId = _effectiveUserId;
    if (userId == null) return false;

    final row = await supabase
        .from('account_license_balances')
        .select(
          'purchased_show_days, consumed_show_days, unlimited_access, unlimited_active',
        )
        .eq('user_id', userId)
        .maybeSingle();

    if (row == null) return false;

    final unlimitedAccess = row['unlimited_access'] == true;
    final unlimitedActive = row['unlimited_active'] == true;

    if (unlimitedAccess || unlimitedActive) return true;

    final purchased = (row['purchased_show_days'] as num?)?.toInt() ?? 0;
    final consumed = (row['consumed_show_days'] as num?)?.toInt() ?? 0;

    return purchased > consumed;
  }

  Future<bool> _effectiveUserIsSuperAdmin() async {
    final userId = _effectiveUserId;
    if (userId == null || widget.demoMode) return false;

    final row = await supabase
        .from('role_assignments')
        .select('id')
        .eq('user_id', userId)
        .eq('role', 'super_admin')
        .limit(1)
        .maybeSingle();

    return row != null;
  }

  Future<_SupportAccessSnapshot> _loadSupportAccessSnapshot() async {
    final targetUserId = SupportImpersonationSession.targetUserId;
    if (targetUserId == null || targetUserId.isEmpty) {
      return const _SupportAccessSnapshot.empty();
    }

    final raw = await supabase.rpc(
      'support_user_access_snapshot',
      params: {'p_target_user_id': targetUserId},
    );

    return _SupportAccessSnapshot.fromMap(
      Map<String, dynamic>.from(raw as Map),
    );
  }

  bool _householdNoticeScheduled = false;
  void _scheduleHouseholdNotice(_ExhibitorWelcome? welcome) {
    final actor = supabase.auth.currentUser?.id;
    if (_householdNoticeScheduled ||
        widget.demoMode ||
        AppSession.isSupportMode ||
        actor == null ||
        actor != AppSession.householdOwnerUserId ||
        (welcome?.exhibitors.length ?? 0) < 2) {
      return;
    }
    _householdNoticeScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final prefs = await SharedPreferences.getInstance();
      final key = 'household_access_announcement_v1_$actor';
      if (!mounted ||
          prefs.getBool(key) == true ||
          supabase.auth.currentUser?.id != actor) {
        return;
      }
      final edit = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => const HouseholdAccessAnnouncement(),
      );
      await prefs.setBool(key, true);
      if (edit == true && mounted) {
        await Navigator.push(
          context,
          MaterialPageRoute(
            settings: const RefreshLocation(RefreshPage.household).settings(),
            builder: (_) => const HouseholdAccessScreen(),
          ),
        );
        if (mounted) {
          setState(() {
            _bundleFuture = _loadBundle();
          });
        }
      }
    });
  }

  Future<_ShowListBundle> _loadBundle() async {
    final shows = await _loadShows();
    final exhibitorWelcome = await _loadExhibitorWelcome();
    _scheduleHouseholdNotice(exhibitorWelcome);
    final supportAccess = SupportImpersonationSession.readOnly
        ? await _loadSupportAccessSnapshot()
        : null;
    final isSuper =
        supportAccess?.isSuperAdmin ?? await _effectiveUserIsSuperAdmin();

    List<Map<String, dynamic>> superAdminShows = <Map<String, dynamic>>[];
    if (isSuper) {
      try {
        superAdminShows = await _loadAllShowsForSuperAdmin();
      } catch (_) {
        superAdminShows = <Map<String, dynamic>>[];
      }
    }

    Set<String> adminShowIds = <String>{};
    if (supportAccess != null) {
      adminShowIds = supportAccess.adminShowIds;
    } else {
      try {
        adminShowIds = await _loadAdminShowIds();
      } catch (_) {
        adminShowIds = <String>{};
      }
    }

    bool hasAvailableShowCapacity = false;
    if (supportAccess != null) {
      hasAvailableShowCapacity = supportAccess.hasAvailableShowCapacity;
    } else if (widget.demoMode && widget.demoSecretaryMode) {
      hasAvailableShowCapacity = true;
    } else if (!widget.demoMode) {
      try {
        hasAvailableShowCapacity = await _hasAvailableShowCapacity();
      } catch (_) {
        hasAvailableShowCapacity = false;
      }
    }

    bool hasAnyAssignedShows = false;
    if (supportAccess != null) {
      hasAnyAssignedShows = supportAccess.hasAnyAssignedShows;
    } else if (!widget.demoMode) {
      try {
        hasAnyAssignedShows = await _hasAnyAssignedShows();
      } catch (_) {
        hasAnyAssignedShows = false;
      }
    }

    return _ShowListBundle(
      shows: shows,
      superAdminShows: superAdminShows,
      adminShowIds: adminShowIds,
      isSuperAdmin: isSuper,
      hasAvailableShowCapacity: hasAvailableShowCapacity,
      hasAnyAssignedShows: hasAnyAssignedShows,
      exhibitorWelcome: exhibitorWelcome,
    );
  }

  Future<_ExhibitorWelcome?> _loadExhibitorWelcome() async {
    if (widget.demoMode) return null;
    final userId = AppSession.householdOwnerUserId;
    if (userId == null) return null;

    try {
      final profile = await supabase
          .from('profiles')
          .select('primary_exhibitor_id')
          .eq('user_id', userId)
          .maybeSingle();
      final primaryId = profile?['primary_exhibitor_id']?.toString().trim();
      final rows = await supabase
          .from('exhibitors')
          .select(
            'id,type,display_name,first_name,last_name,exhibitor_number,is_active,created_at',
          )
          .eq('owner_user_id', userId)
          .eq('is_active', true)
          .order('created_at', ascending: true);
      final exhibitors = (rows as List)
          .map((row) => Map<String, dynamic>.from(row as Map))
          .toList();
      if (exhibitors.isEmpty) return null;

      Map<String, dynamic>? selected;
      if (primaryId != null && primaryId.isNotEmpty) {
        selected = exhibitors.cast<Map<String, dynamic>?>().firstWhere(
          (row) => row?['id']?.toString() == primaryId,
          orElse: () => null,
        );
      }
      selected ??= exhibitors.cast<Map<String, dynamic>?>().firstWhere(
        (row) => (row?['type'] ?? '').toString().toLowerCase() == 'adult',
        orElse: () => exhibitors.first,
      );
      final selectedExhibitor = selected;
      if (selectedExhibitor == null) return null;

      return _ExhibitorWelcome(
        initialExhibitorId: selectedExhibitor['id'].toString(),
        exhibitors: exhibitors,
      );
    } catch (_) {
      return null;
    }
  }

  String? _formatDemoResetText(List<Map<String, dynamic>> shows) {
    if (shows.isEmpty) return null;

    final raw = shows.first['demo_resets_at']?.toString();
    if (raw == null || raw.trim().isEmpty) return null;

    final resetAt = DateTime.tryParse(raw)?.toLocal();
    if (resetAt == null) return null;

    final remaining = resetAt.difference(DateTime.now());
    if (remaining.isNegative) return 'soon';

    final hours = remaining.inHours;
    final minutes = remaining.inMinutes.remainder(60);

    if (hours <= 0) return '${minutes}m';
    return '${hours}h ${minutes}m';
  }

  Future<List<Map<String, dynamic>>> _loadAllShowsForSuperAdmin() async {
    final res = await supabase
        .from('shows')
        .select('id,name,start_date,location_name,entry_close_at,is_published')
        .order('start_date');

    return (res as List).cast<Map<String, dynamic>>();
  }

  String _extractState(String location) {
    final raw = location.trim();
    if (raw.isEmpty) return '';

    final upper = raw.toUpperCase();

    // Look for ", ST 12345" or ", ST" or " ST 12345"
    final abbrPattern = RegExp(
      r'(?:^|,|\s)([A-Z]{2})(?=\s+\d{5}(?:-\d{4})?$|$)',
    );
    for (final match in abbrPattern.allMatches(upper)) {
      final abbr = match.group(1);
      if (abbr != null && _stateAbbreviationToName.containsKey(abbr)) {
        return _stateAbbreviationToName[abbr]!;
      }
    }

    // Look for full state names anywhere in the string, longest first
    final stateNames = _stateNameLookup.keys.toList()
      ..sort((a, b) => b.length.compareTo(a.length));

    for (final upperStateName in stateNames) {
      final pattern = RegExp(
        r'(^|[^A-Z])' + RegExp.escape(upperStateName) + r'([^A-Z]|$)',
      );
      if (pattern.hasMatch(upper)) {
        return _stateNameLookup[upperStateName]!;
      }
    }

    // Fallback: inspect comma-separated parts from right to left
    final parts = raw
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList()
        .reversed;

    for (final part in parts) {
      final partUpper = part.toUpperCase();

      final firstTokenMatch = RegExp(
        r'^([A-Z]{2})(?:\s|$)',
      ).firstMatch(partUpper);
      if (firstTokenMatch != null) {
        final abbr = firstTokenMatch.group(1)!;
        if (_stateAbbreviationToName.containsKey(abbr)) {
          return _stateAbbreviationToName[abbr]!;
        }
      }

      if (_stateNameLookup.containsKey(partUpper)) {
        return _stateNameLookup[partUpper]!;
      }
    }

    return '';
  }

  DateTime? _parseDate(String raw) {
    if (raw.trim().isEmpty) return null;
    return DateTime.tryParse(raw);
  }

  List<String> _availableStates(List<Map<String, dynamic>> shows) {
    final values =
        shows
            .map((s) => _extractState((s['location_name'] ?? '').toString()))
            .where((s) => s.isNotEmpty)
            .toSet()
            .toList()
          ..sort();

    return ['All', ...values];
  }

  List<Map<String, dynamic>> _applyFiltersAndSort(
    List<Map<String, dynamic>> shows,
  ) {
    final query = _searchQuery.trim().toLowerCase();

    final filtered = shows.where((s) {
      final name = (s['name'] ?? '').toString();
      final location = (s['location_name'] ?? '').toString();
      final state = _extractState(location);
      final startDate = (s['start_date'] ?? '').toString();

      final matchesState = _stateFilter == 'All' || state == _stateFilter;

      final haystack = [
        name,
        location,
        state,
        startDate,
      ].join(' ').toLowerCase();

      final matchesSearch = query.isEmpty || haystack.contains(query);

      return matchesState && matchesSearch;
    }).toList();

    filtered.sort((a, b) {
      final aDate = _parseDate((a['start_date'] ?? '').toString());
      final bDate = _parseDate((b['start_date'] ?? '').toString());
      final aState = _extractState((a['location_name'] ?? '').toString());
      final bState = _extractState((b['location_name'] ?? '').toString());
      final aName = (a['name'] ?? '').toString().toLowerCase();
      final bName = (b['name'] ?? '').toString().toLowerCase();

      if (_sortMode == 'state') {
        final stateCmp = aState.compareTo(bState);
        if (stateCmp != 0) return stateCmp;

        if (aDate != null && bDate != null) {
          final dateCmp = aDate.compareTo(bDate);
          if (dateCmp != 0) return dateCmp;
        } else if (aDate != null) {
          return -1;
        } else if (bDate != null) {
          return 1;
        }

        return aName.compareTo(bName);
      }

      // Default: show date, then state alphabetically, then show name
      if (aDate != null && bDate != null) {
        final dateCmp = aDate.compareTo(bDate);
        if (dateCmp != 0) return dateCmp;
      } else if (aDate != null) {
        return -1;
      } else if (bDate != null) {
        return 1;
      }

      final stateCmp = aState.compareTo(bState);
      if (stateCmp != 0) return stateCmp;

      return aName.compareTo(bName);
    });

    return filtered;
  }

  Future<void> _verifyLegalAcceptance() async {
    if (mounted) setState(() => _legalError = null);
    if (widget.demoMode) {
      if (!mounted) return;
      setState(() {
        _canAccessAdmin = false;
        _loadingAdminAccess = false;
        _bundleFuture = _loadBundle();
        _checkingLegal = false;
      });
      return;
    }

    final user = supabase.auth.currentUser;

    if (user == null) {
      if (!mounted) return;
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const LoginScreen()),
        (_) => false,
      );
      return;
    }

    if (SupportImpersonationSession.isActive) {
      await _loadAdminAccess();
      if (!mounted) return;
      setState(() {
        _bundleFuture = _loadBundle();
        _checkingLegal = false;
      });
      return;
    }

    try {
      final agreed = await LegalAcceptanceService(supabase, user.id)
          .ensureAccepted(
            prompt: (save) async {
              if (!mounted) return null;
              return showDialog<bool>(
                context: context,
                barrierDismissible: false,
                builder: (_) => LegalAgreementDialog(onAccept: save),
              );
            },
          );
      if (!mounted || supabase.auth.currentUser?.id != user.id) return;
      if (agreed == null) {
        setState(
          () => _legalError =
              'The agreement check was interrupted. Please retry.',
        );
        return;
      }
      if (!agreed) {
        await supabase.auth.signOut();
        if (!mounted) return;
        Navigator.of(context).pushAndRemoveUntil(
          MaterialPageRoute(builder: (_) => const LoginScreen()),
          (_) => false,
        );
        return;
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _legalError =
              'Your saved agreement could not be checked. Please retry.',
        );
      }
      return;
    }

    if (!mounted) return;

    final accountReady = await _ensureExhibitorAccount();
    if (!accountReady || !mounted) return;

    await _loadAdminAccess();
    if (!mounted) return;
    setState(() {
      _bundleFuture = _loadBundle();
      _checkingLegal = false;
    });
    final refresh = PageRefreshScope.maybeOf(context);
    if (refresh == null) return;
    try {
      await refresh.restore(_reopenPage);
    } catch (_) {
      // A destination that cannot be loaded falls back to Shows.
    }
  }

  Future<void> _reopenPage(RefreshLocation location) async {
    final actor = _effectiveUserId;
    final household = AppSession.householdOwnerUserId;
    bool canReopen() =>
        mounted &&
        ModalRoute.of(context)?.isCurrent == true &&
        _effectiveUserId == actor &&
        AppSession.householdOwnerUserId == household;
    final bundle = await _bundleFuture;
    if (!mounted || !canReopen()) return;

    final showId = location.showId;
    if (location.page == RefreshPage.showSettings && showId != null) {
      final permissions = await ShowPermissionsService.load(showId);
      if (!mounted || !canReopen()) return;
      if (permissions.canManageShow ||
          permissions.canManageShowSettings ||
          permissions.canManageEntries ||
          permissions.canManageJudges ||
          permissions.canEnterResults ||
          permissions.canFinalizeShow ||
          permissions.canManageContests) {
        _openEditShow(context, showId, restore: location);
      }
      return;
    }
    if (location.page == RefreshPage.adminShows && bundle.canSeeAdminButton) {
      _openAdmin(context, bundle);
      return;
    }

    if (showId != null) {
      final show = await supabase
          .from('shows')
          .select('name,is_published,is_demo')
          .eq('id', showId)
          .maybeSingle();
      if (!mounted || !canReopen() || show == null || show['is_demo'] == true) {
        return;
      }
      final name = show['name']?.toString() ?? 'Show';
      final cartId = location.detail;
      if ((location.page == RefreshPage.cart ||
              location.page == RefreshPage.showAddons) &&
          cartId != null &&
          household != null) {
        final cart = await supabase
            .from('entry_carts')
            .select('id')
            .eq('id', cartId)
            .eq('show_id', showId)
            .eq('user_id', household)
            .eq('status', 'active')
            .maybeSingle();
        if (!mounted || !canReopen() || cart == null) return;
        unawaited(
          Navigator.of(context).push<void>(
            MaterialPageRoute(
              settings: location.settings(),
              builder: (_) => location.page == RefreshPage.cart
                  ? CartScreen(cartId: cartId, showId: showId, showName: name)
                  : ShowAddonsScreen(
                      cartId: cartId,
                      showId: showId,
                      showName: name,
                    ),
            ),
          ),
        );
        return;
      }
      if (show['is_published'] == true) {
        switch (location.page) {
          case RefreshPage.enterShow:
            _openEnterShow(
              context,
              showId,
              name,
              addingFamilyMembers: location.detail == 'additional-exhibitor',
            );
            return;
          case RefreshPage.breedCounts:
            _openBreedCounts(context, showId, name);
            return;
          case RefreshPage.exhibitorSanctions:
            unawaited(
              ShowSanctionsDialog.openForExhibitor(
                context,
                showId: showId,
                showName: name,
              ),
            );
            return;
          default:
            break;
        }
      }
      return;
    }

    final Widget? page = switch (location.page) {
      RefreshPage.animals => const MyAnimalsScreen(),
      RefreshPage.entries => const MyEntriesScreen(),
      RefreshPage.reports =>
        ShowLayoutScope.isUpdated(context)
            ? const MyEntriesScreen(showPastReports: true)
            : const past_reports.ExhibitorPastReportsScreen(),
      RefreshPage.account => const AccountSettingsScreen(),
      RefreshPage.household => const HouseholdAccessScreen(),
      RefreshPage.resources => const AdminResourcesScreen(),
      RefreshPage.helpRequests => const MyHelpRequestsScreen(),
      RefreshPage.superintendent
          when _canAccessSuperintendent || bundle.isSuperAdmin =>
        const SuperintendentShowsScreen(),
      RefreshPage.superAdmin when bundle.isSuperAdmin =>
        const SuperadminHomeScreen(),
      _ => null,
    };
    if (page != null) {
      final tab =
          location.page == RefreshPage.animals ||
          location.page == RefreshPage.entries;
      unawaited(
        Navigator.of(context).push<void>(
          MaterialPageRoute(
            settings: location.settings(
              name: tab ? ExhibitorNavigation.fromShowsRoute : null,
            ),
            builder: (_) => page,
          ),
        ),
      );
    }
  }

  Future<void> _logout(BuildContext context) async {
    if (AppSession.isSupportMode) {
      await _exitSupportMode();
      return;
    }
    await supabase.auth.signOut();
    if (!context.mounted) return;
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const LoginScreen()),
      (_) => false,
    );
  }

  Future<void> _exitSupportMode() async {
    await SupportImpersonationSession.finish();
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('Support mode ended.')));
    _loadAdminAccess();
    setState(() {
      _bundleFuture = _loadBundle();
    });
  }

  void _openAdmin(BuildContext context, _ShowListBundle bundle) {
    final allowedShowIds = bundle.isSuperAdmin
        ? bundle.superAdminShowIds.toList()
        : bundle.adminShowIds.toList();

    Navigator.push(
      context,
      MaterialPageRoute(
        settings: const RefreshLocation(RefreshPage.adminShows).settings(),
        builder: (_) => AdminShowsScreen(allowedShowIds: allowedShowIds),
      ),
    );
  }

  void _openEditShow(
    BuildContext context,
    String showId, {
    RefreshLocation? restore,
  }) {
    Navigator.push(
      context,
      MaterialPageRoute(
        settings:
            (restore ??
                    RefreshLocation(RefreshPage.showSettings, showId: showId))
                .settings(),
        builder: (_) =>
            EditShowSettingsScreen(showId: showId, restore: restore),
      ),
    );
  }

  void _openEnterShow(
    BuildContext context,
    String showId,
    String showName, {
    bool addingFamilyMembers = false,
  }) {
    Navigator.push(
      context,
      MaterialPageRoute(
        settings: RefreshLocation(
          RefreshPage.enterShow,
          showId: showId,
          detail: addingFamilyMembers ? 'additional-exhibitor' : null,
        ).settings(),
        builder: (_) => EnterShowScreen(
          showId: showId,
          showName: showName,
          addingFamilyMembers: addingFamilyMembers,
        ),
      ),
    ).then((_) {
      if (!mounted) return;
      if (widget.demoMode) {
        setState(() {
          _bundleFuture = _loadBundle();
        });
      }
    });
  }

  void _openBreedCounts(BuildContext context, String showId, String showName) {
    Navigator.push(
      context,
      MaterialPageRoute(
        settings: RefreshLocation(
          RefreshPage.breedCounts,
          showId: showId,
        ).settings(),
        builder: (_) => Scaffold(
          appBar: AppBar(title: Text('Breed Counts - $showName')),
          body: EntriesByBreedSectionTable(
            showId: showId,
            showName: showName,
            includeScratched: false,
            showExportButton: false,
            showExhibitorCounts: true,
            title: 'Breed Counts',
          ),
        ),
      ),
    );
  }

  Future<void> _openBreedsAndSanctions(
    BuildContext context,
    String showId,
    String showName,
  ) async {
    final selection = await showDialog<_ShowInformationChoice>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Sanctions and Counts'),
        content: SizedBox(
          width: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _ShowInformationOption(
                icon: Icons.bar_chart,
                title: 'Breed Counts',
                description:
                    'View current breed and exhibitor counts by show section.',
                onTap: () => Navigator.of(
                  dialogContext,
                ).pop(_ShowInformationChoice.breedCounts),
              ),
              const SizedBox(height: AppSpacing.sm),
              _ShowInformationOption(
                icon: Icons.verified_outlined,
                title: 'Sanction Information',
                description:
                    'View sanctioned breeds and clubs, ARBA numbers, and requested sanctions.',
                onTap: () => Navigator.of(
                  dialogContext,
                ).pop(_ShowInformationChoice.sanctions),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );

    if (!context.mounted || selection == null) return;
    switch (selection) {
      case _ShowInformationChoice.breedCounts:
        _openBreedCounts(context, showId, showName);
        break;
      case _ShowInformationChoice.sanctions:
        await ShowSanctionsDialog.openForExhibitor(
          context,
          showId: showId,
          showName: showName,
        );
        break;
    }
  }

  void _openPastShowReports(BuildContext context) {
    Navigator.push(
      context,
      MaterialPageRoute(
        settings: const RefreshLocation(RefreshPage.reports).settings(),
        builder: (_) => const past_reports.ExhibitorPastReportsScreen(),
      ),
    );
  }

  Future<void> _showPaymentInfo(
    BuildContext context,
    String showId,
    String showName,
  ) async {
    final updated = ShowLayoutScope.isUpdated(context);
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const AlertDialog(
        content: Row(
          children: [
            SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            SizedBox(width: 14),
            Expanded(child: Text('Checking payment setup...')),
          ],
        ),
      ),
    );

    bool payOnline = false;
    bool payAtShow = false;
    String? cartId;
    bool hasCartItems = false;
    String? error;

    try {
      // Use the same public-safe checkout configuration as the cart. Payment
      // account rows are manager-only, so querying account status here made
      // the payment indicator disagree with what exhibitors can check out.
      final configuration = await ShowPaymentConfigurationService.load(showId);
      payAtShow = configuration.allowAtShow;
      payOnline =
          configuration.allowOnline &&
          configuration.providers.any(
            (provider) => provider.enabled && provider.ready,
          );

      final userId = AppSession.householdOwnerUserId;
      if (userId != null && userId.isNotEmpty) {
        final carts = await supabase
            .from('entry_carts')
            .select('id')
            .eq('show_id', showId)
            .eq('user_id', userId)
            .eq('status', 'active')
            .limit(1);
        if ((carts as List).isNotEmpty) {
          cartId = carts.first['id'].toString();
          final items = await supabase
              .from('entry_cart_items')
              .select('id')
              .eq('cart_id', cartId)
              .limit(1);
          hasCartItems = (items as List).isNotEmpty;
        }
      }
    } catch (e) {
      error = e.toString();
    }

    if (!context.mounted) return;
    Navigator.of(context, rootNavigator: true).pop();

    if (!context.mounted) return;
    final paymentLabel = updated
        ? switch ((error != null, payOnline, payAtShow)) {
            (true, _, _) => 'Payment options unavailable',
            (false, true, true) => 'Pay online or at the show',
            (false, true, false) => 'Pay online',
            (false, false, true) => 'Pay at the show',
            _ => 'Payment options unavailable',
          }
        : payOnline
        ? 'Payment: Pay Online'
        : 'Payment: Paid at Show';
    showDialog<void>(
      context: context,
      builder: (dialogContext) {
        final baseTheme = Theme.of(dialogContext);
        final theme = updated
            ? AppTheme.surfaceDialogTheme(baseTheme)
            : baseTheme;
        return Theme(
          data: theme,
          child: AlertDialog(
            title: Text(showName),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      payOnline ? Icons.credit_card : Icons.payments_outlined,
                      color: payOnline
                          ? Colors.green
                          : Theme.of(context).colorScheme.primary,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        paymentLabel,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ],
                ),
                if (error != null) ...[
                  const SizedBox(height: AppSpacing.sm),
                  Text(
                    updated
                        ? 'Try again later or contact the show secretary.'
                        : 'Online payment not setup, so this show is paid at show.',
                    style: updated
                        ? theme.textTheme.bodySmall
                        : Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: AppColors.muted,
                          ),
                  ),
                ],
                if (payOnline) ...[
                  const SizedBox(height: AppSpacing.sm),
                  Text(
                    hasCartItems
                        ? 'Your active cart is ready to review and check out.'
                        : 'Add entries before checking out online.',
                    style: updated
                        ? theme.textTheme.bodySmall
                        : Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Close'),
              ),
              if (payOnline)
                FilledButton.icon(
                  onPressed: () {
                    Navigator.pop(context);
                    if (hasCartItems && cartId != null) {
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          settings: RefreshLocation(
                            RefreshPage.cart,
                            showId: showId,
                            detail: cartId,
                          ).settings(),
                          builder: (_) => CartScreen(
                            cartId: cartId!,
                            showId: showId,
                            showName: showName,
                          ),
                        ),
                      );
                    } else {
                      _openEnterShow(context, showId, showName);
                    }
                  },
                  icon: Icon(
                    hasCartItems
                        ? Icons.shopping_cart_checkout
                        : Icons.add_circle_outline,
                  ),
                  label: Text(hasCartItems ? 'Go to checkout' : 'Add entries'),
                ),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final updated = !widget.demoMode && ShowLayoutScope.isUpdated(context);
    final pageTitle = updated ? 'Open for Entry' : 'Upcoming Shows';
    final filtersExpanded = updated ? _showUpdatedFilters : _showSearchFilters;
    ShowAssistantController.instance.register(context, pageTitle, null);
    if (_checkingLegal) {
      return Scaffold(
        body: Center(
          child: _legalError == null
              ? const CircularProgressIndicator()
              : Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(_legalError!, textAlign: TextAlign.center),
                      const SizedBox(height: 12),
                      FilledButton(
                        onPressed: _verifyLegalAcceptance,
                        child: const Text('Retry agreement check'),
                      ),
                    ],
                  ),
                ),
        ),
      );
    }

    return FutureBuilder<_ShowListBundle>(
      future: _bundleFuture,
      builder: (context, snap) {
        final bundle = snap.data;
        final staffAccessError = _adminAccessError;
        final staffAccessBanner = staffAccessError == null
            ? null
            : MaterialBanner(
                content: Text(staffAccessError),
                actions: [
                  TextButton(
                    onPressed: _loadAdminAccess,
                    child: const Text('Retry staff access'),
                  ),
                ],
              );

        return Scaffold(
          appBar: _ResponsiveShowAppBar(
            headerHeight: updated
                ? 60
                : ShowListHeader.heightFor(context, demoMode: widget.demoMode),
            bundle: bundle,
            showAdmin:
                !_loadingAdminAccess &&
                (_canAccessAdmin || (bundle?.canSeeAdminButton ?? false)),
            onAdmin: bundle == null ? null : () => _openAdmin(context, bundle),
            showSuperintendent:
                !_loadingAdminAccess &&
                (bundle?.isSuperAdmin == true || _canAccessSuperintendent),
            onSuperintendent: bundle == null
                ? null
                : () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        settings: const RefreshLocation(
                          RefreshPage.superintendent,
                        ).settings(),
                        builder: (_) => const SuperintendentShowsScreen(),
                      ),
                    );
                  },
            onAnimals: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  settings: const RefreshLocation(
                    RefreshPage.animals,
                  ).settings(),
                  builder: (_) => const MyAnimalsScreen(),
                ),
              );
            },
            onEntries: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  settings: const RefreshLocation(
                    RefreshPage.entries,
                  ).settings(),
                  builder: (_) => const MyEntriesScreen(),
                ),
              );
            },
            onPastShowReports: () => _openPastShowReports(context),
            onSuperAdmin: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  settings: const RefreshLocation(
                    RefreshPage.superAdmin,
                  ).settings(),
                  builder: (_) => const SuperadminHomeScreen(),
                ),
              ).then((_) {
                if (!mounted) return;
                setState(() {
                  _bundleFuture = _loadBundle();
                });
              });
            },
            onAccount: () async {
              await Navigator.push(
                context,
                MaterialPageRoute(
                  settings: const RefreshLocation(
                    RefreshPage.account,
                  ).settings(),
                  builder: (_) => const AccountSettingsScreen(),
                ),
              );
              if (mounted) {
                setState(() {
                  _bundleFuture = _loadBundle();
                });
              }
            },
            onHelp: () => showDialog<void>(
              context: context,
              builder: (_) => HelpReportDialog(
                pageTitle: widget.demoMode
                    ? 'Demo Mode — RingMaster Show'
                    : pageTitle,
                pageRoute: ModalRoute.of(context)?.settings.name,
              ),
            ),
            onLogout: () => _logout(context),
            demoMode: widget.demoMode,
            updated: updated,
          ),
          body: Container(
            decoration: const BoxDecoration(gradient: AppGradients.page),
            child: Theme(
              data: AppTheme.onGradientTheme(Theme.of(context)),
              child: Builder(
                builder: (_) {
                  final impersonatedUser = _impersonatedUser;
                  final demoResetText = widget.demoMode
                      ? _formatDemoResetText(bundle?.shows ?? const [])
                      : null;

                  final demoBanner = widget.demoMode
                      ? Container(
                          width: double.infinity,
                          color: Colors.blue.shade50,
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.lg,
                            vertical: AppSpacing.sm,
                          ),
                          child: Row(
                            children: [
                              const Icon(Icons.science_outlined, size: 18),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'Demo Mode — this is a shared demo account. No login required. Entries are temporary and reset every 24 hours. Emails and real payments are disabled.${demoResetText == null ? '' : ' Resets in: $demoResetText'}',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        )
                      : null;

                  final notices = <Widget>[
                    if (staffAccessBanner != null)
                      AppTheme.surfaceTextScope(
                        context,
                        child: staffAccessBanner,
                      ),
                    if (demoBanner != null)
                      AppTheme.surfaceTextScope(context, child: demoBanner),
                    if (!widget.demoMode) const ConventionSaleBanner(),
                    if (impersonatedUser != null)
                      AppTheme.surfaceTextScope(
                        context,
                        child: Container(
                          width: double.infinity,
                          color: Colors.amber.shade100,
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.lg,
                            vertical: AppSpacing.sm,
                          ),
                          child: Row(
                            children: [
                              const Icon(Icons.support_agent, size: 18),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'Support Mode — ${impersonatedUser.label} (${impersonatedUser.email})',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              TextButton.icon(
                                onPressed: _exitSupportMode,
                                icon: const Icon(Icons.close),
                                label: const Text('Exit'),
                              ),
                            ],
                          ),
                        ),
                      ),
                    const Padding(
                      padding: EdgeInsets.fromLTRB(
                        AppSpacing.lg,
                        AppSpacing.lg,
                        AppSpacing.lg,
                        12,
                      ),
                      child: RMTimezoneNoticeBanner(),
                    ),
                  ];

                  Widget scrollPage(Widget content) => ListView(
                    children: [
                      ...notices,
                      Center(
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: updated ? 1050 : double.infinity,
                          ),
                          child: SizedBox(
                            width: double.infinity,
                            child: content,
                          ),
                        ),
                      ),
                    ],
                  );

                  Widget content;

                  if (snap.connectionState != ConnectionState.done) {
                    content = scrollPage(
                      const Center(child: CircularProgressIndicator()),
                    );
                  } else if (snap.hasError) {
                    content = scrollPage(
                      Center(child: Text('Error: ${snap.error}')),
                    );
                  } else {
                    final bundle = snap.data!;
                    final allShows = bundle.shows;
                    final stateOptions = _availableStates(allShows);
                    final shows = _applyFiltersAndSort(allShows);

                    if (allShows.isEmpty) {
                      content = scrollPage(
                        _UpcomingShowsEmptyState(
                          updated: updated,
                          showAdminButton:
                              !_loadingAdminAccess &&
                              (_canAccessAdmin || bundle.canSeeAdminButton),
                          onAdmin: () => _openAdmin(context, bundle),
                        ),
                      );
                    } else {
                      content = LayoutBuilder(
                        builder: (context, constraints) {
                          final isMobile = constraints.maxWidth < 700;
                          final horizontalPadding = isMobile
                              ? AppSpacing.md
                              : AppSpacing.lg;

                          return scrollPage(
                            Column(
                              children: [
                                if (!widget.demoMode)
                                  TextButton.icon(
                                    icon: const Icon(Icons.house),
                                    label: const Text(
                                      'Switch household / Household access',
                                    ),
                                    onPressed: () async {
                                      await Navigator.push(
                                        context,
                                        MaterialPageRoute(
                                          settings: const RefreshLocation(
                                            RefreshPage.household,
                                          ).settings(),
                                          builder: (_) =>
                                              const HouseholdAccessScreen(),
                                        ),
                                      );
                                      if (mounted) {
                                        setState(() {
                                          _bundleFuture = _loadBundle();
                                        });
                                      }
                                    },
                                  ),
                                if (bundle.exhibitorWelcome != null)
                                  Padding(
                                    padding: EdgeInsets.fromLTRB(
                                      horizontalPadding,
                                      AppSpacing.md,
                                      horizontalPadding,
                                      0,
                                    ),
                                    child: Align(
                                      alignment: Alignment.centerLeft,
                                      child: AccountExhibitorWelcome(
                                        key: ValueKey(
                                          AppSession.householdOwnerUserId,
                                        ),
                                        exhibitors:
                                            bundle.exhibitorWelcome!.exhibitors,
                                        initialExhibitorId: bundle
                                            .exhibitorWelcome!
                                            .initialExhibitorId,
                                      ),
                                    ),
                                  ),
                                Padding(
                                  padding: EdgeInsets.fromLTRB(
                                    horizontalPadding,
                                    AppSpacing.md,
                                    horizontalPadding,
                                    AppSpacing.md,
                                  ),
                                  child: RMCard(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Expanded(
                                              child: Text(
                                                updated
                                                    ? pageTitle
                                                    : 'Search Shows',
                                                style: Theme.of(context)
                                                    .textTheme
                                                    .titleSmall
                                                    ?.copyWith(
                                                      color: AppColors.text,
                                                      fontWeight:
                                                          FontWeight.w700,
                                                    ),
                                              ),
                                            ),
                                            TextButton.icon(
                                              onPressed: () {
                                                setState(() {
                                                  if (updated) {
                                                    _showUpdatedFilters =
                                                        !_showUpdatedFilters;
                                                  } else {
                                                    _showSearchFilters =
                                                        !_showSearchFilters;
                                                  }
                                                });
                                              },
                                              icon: Icon(
                                                filtersExpanded
                                                    ? Icons.expand_less
                                                    : Icons.expand_more,
                                              ),
                                              label: Text(
                                                updated
                                                    ? 'Filters'
                                                    : (filtersExpanded
                                                          ? 'Hide'
                                                          : 'Show'),
                                              ),
                                            ),
                                          ],
                                        ),
                                        if (updated || filtersExpanded) ...[
                                          const SizedBox(height: AppSpacing.sm),
                                          TextField(
                                            controller: _searchController,
                                            decoration: InputDecoration(
                                              labelText: 'Search shows',
                                              prefixIcon: const Icon(
                                                Icons.search,
                                              ),
                                              border:
                                                  const OutlineInputBorder(),
                                            ),
                                            onChanged: (value) {
                                              setState(() {
                                                _searchQuery = value;
                                              });
                                            },
                                          ),
                                        ],
                                        if (filtersExpanded) ...[
                                          const SizedBox(height: AppSpacing.md),
                                          Wrap(
                                            spacing: AppSpacing.md,
                                            runSpacing: AppSpacing.md,
                                            children: [
                                              SizedBox(
                                                width: isMobile
                                                    ? double.infinity
                                                    : 220,
                                                child:
                                                    DropdownButtonFormField<
                                                      String
                                                    >(
                                                      initialValue: _sortMode,
                                                      decoration:
                                                          const InputDecoration(
                                                            labelText:
                                                                'Sort by',
                                                            border:
                                                                OutlineInputBorder(),
                                                          ),
                                                      items: const [
                                                        DropdownMenuItem(
                                                          value: 'date',
                                                          child: Text(
                                                            'Show Date',
                                                          ),
                                                        ),
                                                        DropdownMenuItem(
                                                          value: 'state',
                                                          child: Text('State'),
                                                        ),
                                                      ],
                                                      onChanged: (value) {
                                                        if (value == null) {
                                                          return;
                                                        }
                                                        setState(() {
                                                          _sortMode = value;
                                                        });
                                                      },
                                                    ),
                                              ),
                                              SizedBox(
                                                width: isMobile
                                                    ? double.infinity
                                                    : 220,
                                                child: DropdownButtonFormField<String>(
                                                  initialValue:
                                                      stateOptions.contains(
                                                        _stateFilter,
                                                      )
                                                      ? _stateFilter
                                                      : 'All',
                                                  decoration:
                                                      const InputDecoration(
                                                        labelText:
                                                            'Filter by State',
                                                        border:
                                                            OutlineInputBorder(),
                                                      ),
                                                  items: stateOptions
                                                      .map(
                                                        (state) =>
                                                            DropdownMenuItem<
                                                              String
                                                            >(
                                                              value: state,
                                                              child: Text(
                                                                state,
                                                              ),
                                                            ),
                                                      )
                                                      .toList(),
                                                  onChanged: (value) {
                                                    if (value == null) return;
                                                    setState(() {
                                                      _stateFilter = value;
                                                    });
                                                  },
                                                ),
                                              ),
                                            ],
                                          ),
                                        ],
                                        const SizedBox(height: AppSpacing.sm),
                                        Text(
                                          '${shows.length} show${shows.length == 1 ? '' : 's'} found',
                                          style: Theme.of(context)
                                              .textTheme
                                              .bodySmall
                                              ?.copyWith(
                                                color: AppColors.muted,
                                              ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                if (updated && shows.isEmpty)
                                  const Padding(
                                    padding: EdgeInsets.all(AppSpacing.xl),
                                    child: Text(
                                      'No shows match your search and filters.',
                                    ),
                                  ),
                                ListView.builder(
                                  primary: false,
                                  shrinkWrap: true,
                                  physics: const NeverScrollableScrollPhysics(),
                                  padding: EdgeInsets.fromLTRB(
                                    horizontalPadding,
                                    0,
                                    horizontalPadding,
                                    AppSpacing.xl,
                                  ),
                                  itemCount: shows.length,
                                  itemBuilder: (context, i) {
                                    final s = shows[i];
                                    final showId = s['id'].toString();
                                    final showName = (s['name'] ?? '')
                                        .toString();
                                    final location = (s['location_name'] ?? '')
                                        .toString();

                                    final formattedStartDate =
                                        formatLocalDateTime(
                                          s['start_date']?.toString(),
                                        );

                                    final entryDeadlineText =
                                        formatLocalDateTime(
                                          s['entry_close_at']?.toString(),
                                        );

                                    final deadlinePassed =
                                        s['entry_close_at'] != null &&
                                        DateTime.parse(
                                          s['entry_close_at'].toString(),
                                        ).toLocal().isBefore(DateTime.now());

                                    final isAdminForShow =
                                        !widget.demoMode &&
                                        (bundle.isSuperAdmin ||
                                            bundle.adminShowIds.contains(
                                              showId,
                                            ));

                                    return Padding(
                                      padding: const EdgeInsets.only(
                                        bottom: AppSpacing.md,
                                      ),
                                      child: RMCard(
                                        onTap: updated
                                            ? null
                                            : () => _openEnterShow(
                                                context,
                                                showId,
                                                showName,
                                              ),
                                        child: LayoutBuilder(
                                          builder: (context, cardConstraints) {
                                            // The action row needs considerably
                                            // more room than the show details.
                                            // Keeping both in a Row at tablet
                                            // widths collapses the details into
                                            // a nearly unreadable strip.
                                            final compactCard =
                                                cardConstraints.maxWidth <
                                                (updated ? 660 : 960);

                                            final showInfo = Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Row(
                                                  children: [
                                                    Expanded(
                                                      child: Text(
                                                        showName,
                                                        style: Theme.of(context)
                                                            .textTheme
                                                            .titleMedium
                                                            ?.copyWith(
                                                              fontWeight:
                                                                  FontWeight
                                                                      .w700,
                                                            ),
                                                      ),
                                                    ),
                                                    if (!widget.demoMode &&
                                                        !SupportImpersonationSession
                                                            .readOnly)
                                                      ShowFavoriteButton(
                                                        selected: _favorites
                                                            .contains(showId),
                                                        onPressed:
                                                            _favoriteBusy
                                                                .contains(
                                                                  showId,
                                                                )
                                                            ? null
                                                            : () =>
                                                                  _toggleFavorite(
                                                                    showId,
                                                                  ),
                                                      ),
                                                  ],
                                                ),
                                                const SizedBox(
                                                  height: AppSpacing.sm,
                                                ),
                                                Text(
                                                  '$formattedStartDate • $location',
                                                ),
                                                if (entryDeadlineText
                                                    .isNotEmpty) ...[
                                                  const SizedBox(
                                                    height: AppSpacing.xs,
                                                  ),
                                                  Text(
                                                    deadlinePassed
                                                        ? 'Entries closed: $entryDeadlineText'
                                                        : 'Entries close: $entryDeadlineText',
                                                    style: Theme.of(context)
                                                        .textTheme
                                                        .bodySmall
                                                        ?.copyWith(
                                                          color: deadlinePassed
                                                              ? AppColors.danger
                                                              : AppColors.muted,
                                                          fontWeight:
                                                              FontWeight.w600,
                                                        ),
                                                  ),
                                                ],
                                                if (s['contest_registration_open'] ==
                                                    true)
                                                  const Text(
                                                    'Contest registration is open.',
                                                  ),
                                              ],
                                            );

                                            final actions = Wrap(
                                              spacing: AppSpacing.sm,
                                              runSpacing: AppSpacing.sm,
                                              alignment: compactCard
                                                  ? WrapAlignment.start
                                                  : WrapAlignment.end,
                                              children: [
                                                if (updated)
                                                  PopupMenuButton<
                                                    _ShowCardAction
                                                  >(
                                                    tooltip: 'Show details',
                                                    onSelected: (action) {
                                                      switch (action) {
                                                        case _ShowCardAction
                                                            .counts:
                                                          _openBreedsAndSanctions(
                                                            context,
                                                            showId,
                                                            showName,
                                                          );
                                                        case _ShowCardAction
                                                            .payment:
                                                          _showPaymentInfo(
                                                            context,
                                                            showId,
                                                            showName,
                                                          );
                                                        case _ShowCardAction
                                                            .manage:
                                                          _openEditShow(
                                                            context,
                                                            showId,
                                                          );
                                                      }
                                                    },
                                                    itemBuilder: (_) => [
                                                      const PopupMenuItem(
                                                        value: _ShowCardAction
                                                            .counts,
                                                        child: Text(
                                                          'Sanctions and Counts',
                                                        ),
                                                      ),
                                                      const PopupMenuItem(
                                                        value: _ShowCardAction
                                                            .payment,
                                                        child: Text(
                                                          'Payment options',
                                                        ),
                                                      ),
                                                      if (isAdminForShow)
                                                        const PopupMenuItem(
                                                          value: _ShowCardAction
                                                              .manage,
                                                          child: Text(
                                                            'Manage Show',
                                                          ),
                                                        ),
                                                    ],
                                                    child: const Padding(
                                                      padding:
                                                          EdgeInsets.symmetric(
                                                            horizontal: 12,
                                                            vertical: 13,
                                                          ),
                                                      child: Text(
                                                        'Show details',
                                                        style: TextStyle(
                                                          color: AppColors
                                                              .secondaryButton,
                                                          fontWeight:
                                                              FontWeight.w600,
                                                        ),
                                                      ),
                                                    ),
                                                  ),
                                                if (!updated)
                                                  OutlinedButton.icon(
                                                    onPressed: () =>
                                                        _openBreedsAndSanctions(
                                                          context,
                                                          showId,
                                                          showName,
                                                        ),
                                                    icon: const Icon(
                                                      Icons.fact_check_outlined,
                                                      size: 18,
                                                    ),
                                                    label: const Text(
                                                      'Sanctions and Counts',
                                                    ),
                                                  ),
                                                if (!updated)
                                                  OutlinedButton.icon(
                                                    onPressed: () =>
                                                        _showPaymentInfo(
                                                          context,
                                                          showId,
                                                          showName,
                                                        ),
                                                    icon: const Icon(
                                                      Icons.payments_outlined,
                                                      size: 18,
                                                    ),
                                                    label: const Text(
                                                      'Payment',
                                                    ),
                                                  ),
                                                if (!updated && isAdminForShow)
                                                  OutlinedButton.icon(
                                                    onPressed: () =>
                                                        _openEditShow(
                                                          context,
                                                          showId,
                                                        ),
                                                    icon: const Icon(
                                                      Icons.settings,
                                                      size: 18,
                                                    ),
                                                    label: const Text('Manage'),
                                                  ),
                                                FilledButton.icon(
                                                  onPressed: () =>
                                                      _openEnterShow(
                                                        context,
                                                        showId,
                                                        showName,
                                                      ),
                                                  icon: const Icon(
                                                    Icons.login,
                                                    size: 18,
                                                  ),
                                                  label: const Text(
                                                    'Enter Show',
                                                  ),
                                                ),
                                              ],
                                            );

                                            if (compactCard) {
                                              return Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  showInfo,
                                                  const SizedBox(
                                                    height: AppSpacing.md,
                                                  ),
                                                  actions,
                                                ],
                                              );
                                            }

                                            return Row(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.center,
                                              children: [
                                                Expanded(child: showInfo),
                                                const SizedBox(
                                                  width: AppSpacing.lg,
                                                ),
                                                actions,
                                              ],
                                            );
                                          },
                                        ),
                                      ),
                                    );
                                  },
                                ),
                              ],
                            ),
                          );
                        },
                      );
                    }
                  }

                  return Column(
                    children: [
                      if (updated)
                        const ExhibitorNavigation(
                          current: ExhibitorDestination.shows,
                        ),
                      Expanded(child: content),
                    ],
                  );
                },
              ),
            ),
          ),
        );
      },
    );
  }
}

enum _ShowCardAction { counts, payment, manage }

class _ResponsiveShowAppBar extends StatelessWidget
    implements PreferredSizeWidget {
  final _ShowListBundle? bundle;
  final double headerHeight;
  final bool showAdmin;
  final VoidCallback? onAdmin;
  final bool showSuperintendent;
  final VoidCallback? onSuperintendent;
  final VoidCallback onAnimals;
  final VoidCallback onEntries;
  final VoidCallback onPastShowReports;
  final VoidCallback onSuperAdmin;
  final VoidCallback onAccount;
  final VoidCallback onHelp;
  final VoidCallback onLogout;
  final bool demoMode;
  final bool updated;

  const _ResponsiveShowAppBar({
    required this.headerHeight,
    required this.bundle,
    required this.showAdmin,
    required this.onAdmin,
    required this.showSuperintendent,
    required this.onSuperintendent,
    required this.onAnimals,
    required this.onEntries,
    required this.onPastShowReports,
    required this.onSuperAdmin,
    required this.onAccount,
    required this.onHelp,
    required this.onLogout,
    this.demoMode = false,
    this.updated = false,
  });

  @override
  Size get preferredSize => Size.fromHeight(headerHeight);

  @override
  Widget build(BuildContext context) {
    final actionItems = <_TopBarActionData>[
      if (!demoMode && showAdmin && onAdmin != null)
        _TopBarActionData(
          icon: Icons.admin_panel_settings,
          label: 'Show Secretary',
          onTap: onAdmin!,
        ),
      if (!demoMode && showSuperintendent && onSuperintendent != null)
        _TopBarActionData(
          icon: Icons.fact_check,
          label: 'Superintendent',
          onTap: onSuperintendent!,
        ),
      if (!demoMode && !updated)
        _TopBarActionData(icon: Icons.pets, label: 'Animals', onTap: onAnimals),
      if (!demoMode && !updated)
        _TopBarActionData(
          icon: Icons.receipt_long,
          label: 'Entries',
          onTap: onEntries,
        ),
      if (!demoMode && !updated)
        _TopBarActionData(
          icon: Icons.description_outlined,
          label: 'Past Show Reports',
          onTap: onPastShowReports,
        ),
      if (!demoMode &&
          !SupportImpersonationSession.isActive &&
          bundle?.isSuperAdmin == true)
        _TopBarActionData(
          icon: Icons.library_books,
          label: 'Super Admin',
          onTap: onSuperAdmin,
        ),
      if (!demoMode)
        _TopBarActionData(
          icon: Icons.manage_accounts,
          label: 'Account',
          onTap: onAccount,
        ),
      _TopBarActionData(icon: Icons.help_outline, label: 'Help', onTap: onHelp),
      if (!demoMode)
        _TopBarActionData(
          icon: Icons.support_agent,
          label: 'My Help Requests',
          onTap: () {
            Navigator.push(
              context,
              MaterialPageRoute(
                settings: const RefreshLocation(
                  RefreshPage.helpRequests,
                ).settings(),
                builder: (_) => const MyHelpRequestsScreen(),
              ),
            );
          },
        ),
      if (!demoMode)
        _TopBarActionData(icon: Icons.logout, label: 'Logout', onTap: onLogout),
    ];
    if (updated) {
      return AppBar(
        toolbarHeight: headerHeight,
        title: const Text('RingMaster Show'),
        actions: [
          if (showAdmin &&
              onAdmin != null &&
              MediaQuery.sizeOf(context).width >= 560)
            _TopBarAction(
              icon: Icons.admin_panel_settings,
              label: 'Show Secretary',
              showLabel: true,
              onTap: onAdmin!,
            ),
          _TopBarOverflowMenu(
            tooltip: 'Account and staff tools',
            actions: actionItems
                .where(
                  (action) =>
                      action.label != 'Show Secretary' ||
                      MediaQuery.sizeOf(context).width < 560,
                )
                .toList(),
          ),
        ],
      );
    }
    final hasOverflow = actionItems.length > _TopBarActionData.maxVisibleIcons;
    final directCount = hasOverflow
        ? _TopBarActionData.maxVisibleIcons - 1
        : actionItems.length;
    final directActions = actionItems.take(directCount).toList();
    final overflowActions = hasOverflow
        ? actionItems.skip(directCount).toList()
        : const <_TopBarActionData>[];

    return ShowListHeader(
      height: headerHeight,
      demoMode: demoMode,
      actions: [
        for (final action in directActions)
          _TopBarAction(
            icon: action.icon,
            label: action.label,
            showLabel: false,
            onTap: action.onTap,
          ),
        if (overflowActions.isNotEmpty)
          _TopBarOverflowMenu(actions: overflowActions),
      ],
    );
  }
}

class _TopBarActionData {
  static const maxVisibleIcons = 4;
  static const double iconSize = 30;
  static const double menuIconSize = 24;

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _TopBarActionData({
    required this.icon,
    required this.label,
    required this.onTap,
  });
}

class _TopBarOverflowMenu extends StatelessWidget {
  final List<_TopBarActionData> actions;
  final String tooltip;

  const _TopBarOverflowMenu({required this.actions, this.tooltip = 'More'});

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: AppTheme.menuFocusTheme(Theme.of(context)),
      child: PopupMenuButton<int>(
        tooltip: tooltip,
        icon: const Icon(
          Icons.more_vert,
          color: AppColors.headerText,
          size: _TopBarActionData.iconSize,
        ),
        onSelected: (index) => actions[index].onTap(),
        itemBuilder: (context) => [
          for (var index = 0; index < actions.length; index++)
            PopupMenuItem<int>(
              value: index,
              child: ListTile(
                dense: true,
                leading: Icon(
                  actions[index].icon,
                  size: _TopBarActionData.menuIconSize,
                ),
                title: Text(actions[index].label),
              ),
            ),
        ],
      ),
    );
  }
}

class _TopBarAction extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool showLabel;
  final VoidCallback onTap;

  const _TopBarAction({
    required this.icon,
    required this.label,
    required this.showLabel,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    if (!showLabel) {
      return IconButton(
        tooltip: label,
        icon: Icon(
          icon,
          color: AppColors.headerText,
          size: _TopBarActionData.iconSize,
        ),
        onPressed: onTap,
      );
    }

    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: TextButton.icon(
        onPressed: onTap,
        style: TextButton.styleFrom(
          foregroundColor: AppColors.headerText,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.sm),
          ),
        ),
        icon: Icon(icon, size: 22, color: AppColors.headerText),
        label: Text(
          label,
          style: const TextStyle(
            color: AppColors.headerText,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

class _UpcomingShowsEmptyState extends StatelessWidget {
  final bool showAdminButton;
  final VoidCallback onAdmin;
  final bool updated;

  const _UpcomingShowsEmptyState({
    required this.showAdminButton,
    required this.onAdmin,
    required this.updated,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.xl),
          child: RMCard(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.event_busy_outlined,
                  size: 42,
                  color: AppColors.muted,
                ),
                const SizedBox(height: AppSpacing.md),
                Text(
                  updated ? 'No shows open for entry' : 'No upcoming shows yet',
                  style: Theme.of(context).textTheme.titleMedium,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: AppSpacing.sm),
                Text(
                  updated
                      ? 'Published shows appear here when their entry window opens.'
                      : showAdminButton
                      ? 'Published shows will appear here once they are available. If you are a show secretary, open Show Secretary to create or manage shows.'
                      : 'Published shows will appear here once they are available.',
                  style: Theme.of(context).textTheme.bodySmall,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: AppSpacing.lg),
                Wrap(
                  spacing: AppSpacing.sm,
                  runSpacing: AppSpacing.sm,
                  alignment: WrapAlignment.center,
                  children: [
                    if (showAdminButton)
                      FilledButton.icon(
                        onPressed: onAdmin,
                        icon: const Icon(Icons.admin_panel_settings),
                        label: const Text('Open Show Secretary'),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ShowListBundle {
  final List<Map<String, dynamic>> shows;
  final List<Map<String, dynamic>> superAdminShows;
  final Set<String> adminShowIds;
  final bool isSuperAdmin;
  final bool hasAvailableShowCapacity;
  final bool hasAnyAssignedShows;
  final _ExhibitorWelcome? exhibitorWelcome;

  _ShowListBundle({
    required this.shows,
    required this.superAdminShows,
    required this.adminShowIds,
    required this.isSuperAdmin,
    required this.hasAvailableShowCapacity,
    required this.hasAnyAssignedShows,
    required this.exhibitorWelcome,
  });

  Set<String> get superAdminShowIds => superAdminShows
      .map((s) => (s['id'] ?? '').toString())
      .where((id) => id.isNotEmpty)
      .toSet();

  bool get canSeeAdminButton =>
      isSuperAdmin ||
      adminShowIds.isNotEmpty ||
      hasAvailableShowCapacity ||
      hasAnyAssignedShows;
}

class _ExhibitorWelcome {
  final String initialExhibitorId;
  final List<Map<String, dynamic>> exhibitors;

  const _ExhibitorWelcome({
    required this.initialExhibitorId,
    required this.exhibitors,
  });
}

class _SupportAccessSnapshot {
  final bool isSuperAdmin;
  final bool canAccessAdmin;
  final bool hasAvailableShowCapacity;
  final bool hasAnyAssignedShows;
  final Set<String> adminShowIds;

  const _SupportAccessSnapshot({
    required this.isSuperAdmin,
    required this.canAccessAdmin,
    required this.hasAvailableShowCapacity,
    required this.hasAnyAssignedShows,
    required this.adminShowIds,
  });

  const _SupportAccessSnapshot.empty()
    : isSuperAdmin = false,
      canAccessAdmin = false,
      hasAvailableShowCapacity = false,
      hasAnyAssignedShows = false,
      adminShowIds = const <String>{};

  factory _SupportAccessSnapshot.fromMap(Map<String, dynamic> map) {
    final rawIds = map['admin_show_ids'];
    final ids = rawIds is List
        ? rawIds
              .map((value) => value.toString())
              .where((value) => value.isNotEmpty)
              .toSet()
        : <String>{};

    return _SupportAccessSnapshot(
      isSuperAdmin: map['is_super_admin'] == true,
      canAccessAdmin: map['can_access_admin'] == true,
      hasAvailableShowCapacity: map['has_available_show_capacity'] == true,
      hasAnyAssignedShows: map['has_any_assigned_shows'] == true,
      adminShowIds: ids,
    );
  }
}
