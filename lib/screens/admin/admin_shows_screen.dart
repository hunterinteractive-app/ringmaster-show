import 'package:ringmaster_show/services/page_refresh_navigation.dart';
import '../../services/show_assistant_service.dart';
// lib/screens/admin/admin_shows_screen.dart

import 'package:flutter/material.dart';
import 'package:ringmaster_show/services/ringmaster_backend.dart';
import 'package:url_launcher/url_launcher.dart';

import 'admin_resources_screen.dart';

import '../show_list_screen.dart';
import '../create_show_screen.dart';
import 'edit_show_settings_screen.dart';
import '../../screens/my_animals_screen.dart';
import '../../screens/my_entries_screen.dart';
import '../../screens/account_settings_screen.dart';
import '../../theme/app_theme.dart';
import '../../services/app_session.dart';
import '../../widgets/rm_widgets.dart';
import '../../widgets/show_layout_scope.dart';

SupabaseClient get supabase => ringMasterClient;

class AdminShowsScreen extends StatefulWidget {
  final List<String> allowedShowIds;
  final bool demoMode;

  const AdminShowsScreen({
    super.key,
    required this.allowedShowIds,
    this.demoMode = false,
  });

  @override
  State<AdminShowsScreen> createState() => _AdminShowsScreenState();
}

class _AdminShowsScreenState extends State<AdminShowsScreen> {
  late Future<_AdminShowsPageData> _pageFuture;
  final TextEditingController _searchController = TextEditingController();

  bool get _isDemoMode {
    if (widget.demoMode) return true;

    final fragment = Uri.base.fragment.trim();
    if (fragment == '/demo' || fragment.startsWith('/demo?')) return true;

    final path = Uri.base.path.trim();
    return path == '/demo' || path.startsWith('/demo/');
  }

  @override
  void initState() {
    super.initState();
    _pageFuture = _loadPage();
    _searchController.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<_AdminShowsPageData> _loadPage() async {
    final shows = await _loadShows();
    final license = await _loadLicenseStatus();
    final entryCounts = _loadEntryCounts(shows);

    return _AdminShowsPageData(
      shows: shows,
      license: license,
      entryCounts: entryCounts,
    );
  }

  Future<List<Map<String, dynamic>>> _loadShows() async {
    final realUserId = supabase.auth.currentUser?.id;
    final effectiveUserId = AppSession.effectiveUserId ?? realUserId;
    final userId = effectiveUserId;
    if (userId == null || userId.isEmpty) return [];

    final superAdminRes = await supabase
        .from('super_admins')
        .select('user_id')
        .eq('user_id', userId)
        .maybeSingle();

    final roleSuperAdminRes = await supabase
        .from('role_assignments')
        .select('user_id')
        .eq('user_id', userId)
        .eq('role', 'super_admin')
        .limit(1)
        .maybeSingle();

    final isSuperAdmin = superAdminRes != null || roleSuperAdminRes != null;

    final query = supabase
        .from('shows')
        .select(
          'id,name,start_date,end_date,location_name,is_published,entry_open_at,entry_close_at,created_at,'
          'timezone,is_locked,locked_at,finalized_at,owner_user_id',
        );

    // Superadmins must never be narrowed by the caller's cached show-ID list.
    // That list is intentionally scoped for secretaries and other show staff.
    // Keep this check after resolving the effective user so support-mode
    // impersonation continues to reflect the person being viewed.
    if (isSuperAdmin) {
      final res = await query.order('start_date').order('location_name');
      return (res as List).cast<Map<String, dynamic>>();
    }

    // If the previous screen already calculated allowed shows, trust that list.
    // This avoids losing secretary access if this screen's fallback role query is
    // narrower or blocked by RLS.
    if (widget.allowedShowIds.isNotEmpty) {
      final res = await query
          .inFilter('id', widget.allowedShowIds)
          .order('start_date')
          .order('location_name');

      return (res as List).cast<Map<String, dynamic>>();
    }

    final allowedShowIds = <String>{};

    if (!isSuperAdmin) {
      try {
        final roleRows = await supabase
            .from('role_assignments')
            .select('show_id, role')
            .eq('user_id', userId);
        const staffRoles = {
          'admin',
          'show_admin',
          'show_secretary',
          'secretary',
          'show_secretary_admin',
          'show_secretary_full',
          'reporting_clerk',
          'superintendent',
          'contests_chair',
        };

        for (final raw in (roleRows as List)) {
          final row = Map<String, dynamic>.from(raw as Map);
          final showId = row['show_id']?.toString();
          if (staffRoles.contains(row['role']) &&
              showId != null &&
              showId.isNotEmpty) {
            allowedShowIds.add(showId);
          }
        }
      } catch (_) {
        // No role-based show secretary access found or RLS blocked role_assignments.
      }

      try {
        final showAdminRows = await supabase
            .from('show_admins')
            .select('show_id')
            .eq('user_id', userId);

        for (final raw in (showAdminRows as List)) {
          final row = Map<String, dynamic>.from(raw as Map);
          final showId = row['show_id']?.toString();
          if (showId != null && showId.isNotEmpty) {
            allowedShowIds.add(showId);
          }
        }
      } catch (_) {
        // Older show secretary records may not exist in show_admins.
      }

      try {
        final ownedRows = await supabase
            .from('shows')
            .select('id')
            .eq('owner_user_id', userId);

        for (final raw in (ownedRows as List)) {
          final row = Map<String, dynamic>.from(raw as Map);
          final showId = row['id']?.toString();
          if (showId != null && showId.isNotEmpty) {
            allowedShowIds.add(showId);
          }
        }
      } catch (_) {
        // Some older show records may not have owner_user_id available to this user.
      }
    }

    if (allowedShowIds.isEmpty) {
      return <Map<String, dynamic>>[];
    }

    final orderedShowIds = allowedShowIds.toList();
    final res = await query
        .inFilter('id', orderedShowIds)
        .order('start_date')
        .order('location_name');

    return (res as List).cast<Map<String, dynamic>>();
  }

  Map<String, Future<_ShowEntryCounts?>> _loadEntryCounts(
    List<Map<String, dynamic>> shows,
  ) {
    // Two workers keep requests bounded while each card updates independently.
    final workers = [Future<void>.value(), Future<void>.value()];
    final result = <String, Future<_ShowEntryCounts?>>{};
    for (var i = 0; i < shows.length; i++) {
      final showId = shows[i]['id'].toString();
      final worker = i % workers.length;
      final pending = workers[worker].then((_) => _loadShowEntryCounts(showId));
      result[showId] = pending;
      workers[worker] = pending.then((_) {});
    }
    return result;
  }

  Future<_ShowEntryCounts?> _loadShowEntryCounts(String showId) async {
    try {
      final rows = await supabase.rpc(
        'secretary_show_entry_counts',
        params: {'p_show_id': showId},
      );
      final counts = _ShowEntryCounts();
      for (final raw in rows as List) {
        final row = Map<String, dynamic>.from(raw as Map);
        final displayName = (row['display_name'] ?? '').toString().trim();
        if (displayName.isEmpty) continue;
        counts.addCount(
          displayName,
          (row['entry_count'] as num).toInt(),
          kind: (row['kind'] ?? '').toString(),
          letter: (row['letter'] ?? '').toString(),
          sortOrder: (row['sort_order'] as num?)?.toInt() ?? 999999,
        );
      }
      return counts;
    } catch (error) {
      debugPrint('Show entry counts unavailable: $error');
      // Unavailable is distinct from zero; do not block access to the show.
      return null;
    }
  }

  Future<_ShowCreationStatus> _loadLicenseStatus() async {
    if (_isDemoMode) {
      return const _ShowCreationStatus(
        canCreate: false,
        remainingShowDays: 0,
        unlimitedActive: false,
        unlimitedExpiresAt: null,
        message: 'Demo mode is limited to the shared demo show.',
      );
    }
    if (AppSession.supportReadOnly) {
      final targetUserId = AppSession.effectiveUserId;
      if (targetUserId == null) {
        return const _ShowCreationStatus(
          canCreate: false,
          remainingShowDays: 0,
          unlimitedActive: false,
          unlimitedExpiresAt: null,
          message: 'No support user selected.',
        );
      }

      try {
        final result = await supabase.rpc(
          'support_user_access_snapshot',
          params: {'p_target_user_id': targetUserId},
        );
        return _ShowCreationStatus.fromMap(
          Map<String, dynamic>.from(result as Map),
        );
      } catch (e) {
        return _ShowCreationStatus(
          canCreate: false,
          remainingShowDays: 0,
          unlimitedActive: false,
          unlimitedExpiresAt: null,
          message: 'Support license check failed: $e',
        );
      }
    }

    final userId = AppSession.effectiveUserId;
    if (userId == null) {
      return const _ShowCreationStatus(
        canCreate: false,
        remainingShowDays: 0,
        unlimitedActive: false,
        unlimitedExpiresAt: null,
        message: 'Not signed in.',
      );
    }

    try {
      final result = await supabase.rpc(
        'show_creation_status',
        params: {'p_user_id': userId},
      );

      if (result is List && result.isNotEmpty) {
        return _ShowCreationStatus.fromMap(
          Map<String, dynamic>.from(result.first as Map),
        );
      }

      if (result is Map) {
        return _ShowCreationStatus.fromMap(Map<String, dynamic>.from(result));
      }

      return const _ShowCreationStatus(
        canCreate: false,
        remainingShowDays: 0,
        unlimitedActive: false,
        unlimitedExpiresAt: null,
        message: 'No license found.',
      );
    } catch (e) {
      return _ShowCreationStatus(
        canCreate: false,
        remainingShowDays: 0,
        unlimitedActive: false,
        unlimitedExpiresAt: null,
        message: 'License check failed: $e',
      );
    }
  }

  DateTime _todayDateOnly() {
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day);
  }

  DateTime? _showDateOnly(Map<String, dynamic> show, String key) {
    final value = (show[key] ?? '').toString().trim();
    if (value.isEmpty) return null;

    final parsed = DateTime.tryParse(value);
    if (parsed == null) return null;

    return DateTime(parsed.year, parsed.month, parsed.day);
  }

  String _showName(Map<String, dynamic> show) {
    return (show['name'] ?? '').toString().trim().toLowerCase();
  }

  bool _isCurrentShow(Map<String, dynamic> show, DateTime today) {
    final start = _showDateOnly(show, 'start_date');
    final end = _showDateOnly(show, 'end_date');
    if (start == null || end == null) return false;

    return !start.isAfter(today) && !end.isBefore(today);
  }

  bool _isUpcomingShow(Map<String, dynamic> show, DateTime today) {
    final start = _showDateOnly(show, 'start_date');
    return start != null && start.isAfter(today);
  }

  bool _isPastShow(Map<String, dynamic> show, DateTime today) {
    final end = _showDateOnly(show, 'end_date');
    return end != null && end.isBefore(today);
  }

  bool _isFinalizedShow(Map<String, dynamic> show) {
    return (show['finalized_at'] ?? '').toString().trim().isNotEmpty;
  }

  bool _needsCloseout(Map<String, dynamic> show, DateTime today) {
    return _isPastShow(show, today) && !_isFinalizedShow(show);
  }

  _ShowDashboardGroup _showDashboardGroup(
    Map<String, dynamic> show,
    DateTime today,
  ) {
    if (_isFinalizedShow(show)) return _ShowDashboardGroup.completedLocked;
    if (_needsCloseout(show, today)) return _ShowDashboardGroup.pastCloseout;
    return _ShowDashboardGroup.activeUpcoming;
  }

  int _compareNullableDate(
    DateTime? a,
    DateTime? b, {
    required bool descending,
  }) {
    if (a == null && b == null) return 0;
    if (a == null) return 1;
    if (b == null) return -1;

    final cmp = a.compareTo(b);
    return descending ? -cmp : cmp;
  }

  int _compareShowsWithinGroup(
    Map<String, dynamic> a,
    Map<String, dynamic> b,
    _ShowDashboardGroup group,
    DateTime today,
  ) {
    switch (group) {
      case _ShowDashboardGroup.activeUpcoming:
        final aCurrent = _isCurrentShow(a, today);
        final bCurrent = _isCurrentShow(b, today);
        if (aCurrent != bCurrent) return aCurrent ? -1 : 1;

        final aUpcoming = _isUpcomingShow(a, today);
        final bUpcoming = _isUpcomingShow(b, today);
        if (aUpcoming != bUpcoming) return aUpcoming ? -1 : 1;

        final startCmp = _compareNullableDate(
          _showDateOnly(a, 'start_date'),
          _showDateOnly(b, 'start_date'),
          descending: false,
        );
        if (startCmp != 0) return startCmp;
        break;

      case _ShowDashboardGroup.pastCloseout:
      case _ShowDashboardGroup.completedLocked:
        final endCmp = _compareNullableDate(
          _showDateOnly(a, 'end_date'),
          _showDateOnly(b, 'end_date'),
          descending: true,
        );
        if (endCmp != 0) return endCmp;
        break;
    }

    return _showName(a).compareTo(_showName(b));
  }

  List<Map<String, dynamic>> _filteredShows(List<Map<String, dynamic>> shows) {
    final q = _searchController.text.trim().toLowerCase();

    final filtered = shows.where((s) {
      if (q.isEmpty) return true;

      final published = s['is_published'] == true ? 'published' : 'draft';

      final haystack = [
        s['name'],
        s['location_name'],
        s['start_date'],
        s['end_date'],
        s['entry_open_at'],
        s['entry_close_at'],
        published,
      ].map((x) => (x ?? '').toString().toLowerCase()).join(' ');

      return haystack.contains(q);
    }).toList();

    return filtered;
  }

  List<_ShowDashboardSection> _groupedShowSections(
    List<Map<String, dynamic>> shows,
  ) {
    final today = _todayDateOnly();
    final groups = <_ShowDashboardGroup, List<Map<String, dynamic>>>{
      for (final group in _ShowDashboardGroup.values)
        group: <Map<String, dynamic>>[],
    };

    for (final show in shows) {
      groups[_showDashboardGroup(show, today)]!.add(show);
    }

    final sections = <_ShowDashboardSection>[];
    for (final group in _ShowDashboardGroup.values) {
      final groupShows = groups[group]!;
      if (groupShows.isEmpty) continue;

      groupShows.sort((a, b) => _compareShowsWithinGroup(a, b, group, today));
      sections.add(_ShowDashboardSection(group: group, shows: groupShows));
    }

    return sections;
  }

  String _fmtDate(String? v) {
    if (v == null || v.isEmpty) return '—';
    return v.length >= 10 ? v.substring(0, 10) : v;
  }

  String _fmtTs(String? v) {
    if (v == null || v.trim().isEmpty) return '—';
    final dt = DateTime.tryParse(v);
    if (dt == null) return '—';
    final local = dt.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${local.year}-${two(local.month)}-${two(local.day)} ${two(local.hour)}:${two(local.minute)}';
  }

  Future<void> _reload() async {
    setState(() {
      _pageFuture = _loadPage();
    });
  }

  Future<void> _openCreate() async {
    if (AppSession.supportReadOnly || _isDemoMode) return;
    final ok = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => const CreateShowScreen()),
    );
    if (ok == true && mounted) {
      await _reload();
    }
  }

  Future<void> _openEditShow(String showId) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        settings: RefreshLocation(
          RefreshPage.showSettings,
          showId: showId,
        ).settings(),
        builder: (_) =>
            EditShowSettingsScreen(showId: showId, demoMode: _isDemoMode),
      ),
    );
    if (mounted) {
      await _reload();
    }
  }

  void _openShows() {
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) =>
            ShowListScreen(demoMode: _isDemoMode, demoSecretaryMode: false),
      ),
    );
  }

  void _openAnimals() {
    if (_isDemoMode) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        settings: const RefreshLocation(RefreshPage.animals).settings(),
        builder: (_) => const MyAnimalsScreen(),
      ),
    );
  }

  void _openEntries() {
    if (_isDemoMode) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        settings: const RefreshLocation(RefreshPage.entries).settings(),
        builder: (_) => const MyEntriesScreen(),
      ),
    );
  }

  void _openAccount() {
    if (_isDemoMode) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        settings: const RefreshLocation(RefreshPage.account).settings(),
        builder: (_) => const AccountSettingsScreen(),
      ),
    );
  }

  void _openResources() {
    if (_isDemoMode) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        settings: const RefreshLocation(RefreshPage.resources).settings(),
        builder: (_) => const AdminResourcesScreen(),
      ),
    );
  }

  Widget _buildLicenseBanner(_ShowCreationStatus license) {
    final text = license.unlimitedActive
        ? 'Unlimited plan active${license.unlimitedExpiresAt == null ? '' : ' • Expires ${_fmtTs(license.unlimitedExpiresAt)}'}'
        : '${license.remainingShowDays} show day${license.remainingShowDays == 1 ? '' : 's'} remaining';

    return RMCard(
      child: Row(
        children: [
          Icon(
            license.canCreate
                ? Icons.check_circle_outline
                : Icons.warning_amber_rounded,
            color: license.canCreate ? AppColors.success : Colors.orange,
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                color: license.canCreate ? AppColors.success : Colors.orange,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildShowCounts(_ShowEntryCounts counts) {
    return Wrap(
      spacing: 20,
      runSpacing: 10,
      children: [
        for (final sectionName in counts.orderedSectionNames)
          Text(
            '$sectionName: ${counts.bySection[sectionName] ?? 0}',
            style: const TextStyle(
              color: Colors.black,
              fontWeight: FontWeight.w700,
            ),
          ),
        Text(
          'Grand Total All Active Sections: ${counts.grandTotal}',
          style: const TextStyle(
            color: Colors.black,
            fontWeight: FontWeight.w800,
          ),
        ),
      ],
    );
  }

  Widget _buildSectionHeader(_ShowDashboardGroup group) {
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.sm, bottom: AppSpacing.sm),
      child: Text(
        group.label,
        style: Theme.of(context).textTheme.titleMedium?.copyWith(
          color: AppColors.headerText,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }

  Widget _buildShowCard(
    Map<String, dynamic> show,
    Future<_ShowEntryCounts?> countsFuture, {
    required bool updated,
  }) {
    final showId = show['id'].toString();
    final name = (show['name'] ?? '').toString();
    final start = _fmtDate((show['start_date'] ?? '').toString());
    final end = _fmtDate((show['end_date'] ?? '').toString());
    final loc = (show['location_name'] ?? '').toString();
    final published = show['is_published'] == true;
    final isLocked = show['is_locked'] == true;
    final isFinalized = _isFinalizedShow(show);

    final openAt = _fmtTs(show['entry_open_at']?.toString());
    final closeAt = _fmtTs(show['entry_close_at']?.toString());

    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: RMCard(
        onTap: () => _openEditShow(showId),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(
                    name,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      color: AppColors.text,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  alignment: WrapAlignment.end,
                  children: [
                    RMBadge(
                      text: published ? 'Published' : 'Draft',
                      icon: published ? Icons.public : Icons.edit_note,
                      success: published,
                    ),
                    if (isFinalized)
                      const RMBadge(
                        text: 'Finalized',
                        icon: Icons.verified,
                        success: true,
                      )
                    else if (isLocked)
                      const RMBadge(text: 'Locked', icon: Icons.lock),
                  ],
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            Text(
              '$start${end != '—' ? ' → $end' : ''} • $loc',
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: AppColors.muted),
            ),
            const SizedBox(height: AppSpacing.md),
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              children: [
                RMBadge(text: 'Open: $openAt', icon: Icons.lock_open),
                RMBadge(
                  text: 'Deadline: $closeAt',
                  icon: Icons.event_available,
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            FutureBuilder<_ShowEntryCounts?>(
              future: countsFuture,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const Text('Loading entry counts…');
                }
                final counts = snapshot.data;
                if (counts != null) return _buildShowCounts(counts);
                return Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: AppSpacing.sm,
                  children: [
                    const Text(
                      'Entry counts unavailable. You can still open this show.',
                    ),
                    TextButton(
                      onPressed: _reload,
                      child: const Text('Retry counts'),
                    ),
                  ],
                );
              },
            ),
            if (updated) ...[
              const SizedBox(height: AppSpacing.sm),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton.icon(
                  onPressed: () => _openEditShow(showId),
                  icon: const Icon(Icons.arrow_forward, size: 18),
                  label: const Text('Manage Show'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final updated = !_isDemoMode && ShowLayoutScope.isUpdated(context);
    ShowAssistantController.instance.register(context, 'Manage Shows', null);
    return FutureBuilder<_AdminShowsPageData>(
      future: _pageFuture,
      builder: (context, snap) {
        final page = snap.data;
        final shows = _filteredShows(page?.shows ?? const []);
        final showSections = _groupedShowSections(shows);

        final license =
            page?.license ??
            const _ShowCreationStatus(
              canCreate: false,
              remainingShowDays: 0,
              unlimitedActive: false,
              unlimitedExpiresAt: null,
              message: 'Loading license…',
            );

        return Scaffold(
          appBar: _AdminShowsAppBar(
            canCreate:
                !AppSession.supportReadOnly &&
                license.canCreate &&
                snap.connectionState != ConnectionState.waiting,
            demoMode: _isDemoMode,
            updated: updated,
            onShows: _openShows,
            onAnimals: _openAnimals,
            onEntries: _openEntries,
            onResources: _openResources,
            onAccount: _openAccount,
            onReload: snap.connectionState == ConnectionState.waiting
                ? null
                : _reload,
            onCreate:
                (AppSession.supportReadOnly ||
                    snap.connectionState == ConnectionState.waiting ||
                    !license.canCreate)
                ? null
                : _openCreate,
          ),
          body: Container(
            decoration: const BoxDecoration(gradient: AppGradients.page),
            child: Theme(
              data: AppTheme.onGradientTheme(Theme.of(context)),
              child: snap.connectionState != ConnectionState.done
                  ? const Center(child: CircularProgressIndicator())
                  : snap.hasError
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(AppSpacing.lg),
                        child: RMCard(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Text(
                                'Unable to load your shows. Please try again.',
                              ),
                              const SizedBox(height: AppSpacing.md),
                              FilledButton.icon(
                                onPressed: _reload,
                                icon: const Icon(Icons.refresh),
                                label: const Text('Retry'),
                              ),
                            ],
                          ),
                        ),
                      ),
                    )
                  : Align(
                      alignment: Alignment.topCenter,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: updated ? 1050 : double.infinity,
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(AppSpacing.lg),
                          child: Column(
                            children: [
                              _buildLicenseBanner(license),
                              if (AppSession.isSupportMode) ...[
                                const SizedBox(height: AppSpacing.md),
                                RMCard(
                                  child: Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      const Icon(
                                        Icons.support_agent,
                                        color: Colors.orange,
                                      ),
                                      const SizedBox(width: AppSpacing.md),
                                      Expanded(
                                        child: Text(
                                          AppSession.supportReadOnly
                                              ? 'Support preview — creating shows is disabled.'
                                              : 'New shows belong to ${AppSession.impersonatedUserEmail} and use that account’s license.',
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                              const SizedBox(height: AppSpacing.md),
                              RMCard(
                                child: TextField(
                                  controller: _searchController,
                                  decoration: const InputDecoration(
                                    labelText: 'Search shows',
                                    hintText:
                                        'Show name, location, date, published, draft...',
                                    prefixIcon: Icon(Icons.search),
                                    border: OutlineInputBorder(),
                                  ),
                                ),
                              ),
                              const SizedBox(height: AppSpacing.md),
                              if (page?.hasAdminAccess != true)
                                const Expanded(
                                  child: RMEmptyState(
                                    title: 'No show secretary access yet',
                                    subtitle:
                                        'You do not currently have access to manage any shows.',
                                    icon: Icons.assignment_ind_outlined,
                                  ),
                                )
                              else if ((page?.shows ?? []).isEmpty)
                                const Expanded(
                                  child: RMEmptyState(
                                    title: 'No shows available',
                                    subtitle:
                                        'No shows were found for your current admin access.',
                                    icon: Icons.event_busy_outlined,
                                  ),
                                )
                              else if (shows.isEmpty)
                                const Expanded(
                                  child: RMEmptyState(
                                    title: 'No matching shows',
                                    subtitle: 'Try a different search term.',
                                    icon: Icons.search_off,
                                  ),
                                )
                              else
                                Expanded(
                                  child: ListView(
                                    children: [
                                      for (final section in showSections) ...[
                                        _buildSectionHeader(section.group),
                                        for (final show in section.shows)
                                          _buildShowCard(
                                            show,
                                            page!.entryCounts[show['id']
                                                .toString()]!,
                                            updated: updated,
                                          ),
                                      ],
                                    ],
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
            ),
          ),
        );
      },
    );
  }
}

class _AdminShowsAppBar extends StatelessWidget implements PreferredSizeWidget {
  final VoidCallback onShows;
  final VoidCallback onAnimals;
  final VoidCallback onEntries;
  final VoidCallback onResources;
  final VoidCallback onAccount;
  final VoidCallback? onReload;
  final VoidCallback? onCreate;
  final bool canCreate;
  final bool demoMode;
  final bool updated;

  const _AdminShowsAppBar({
    required this.onShows,
    required this.onAnimals,
    required this.onEntries,
    required this.onResources,
    required this.onAccount,
    required this.onReload,
    required this.onCreate,
    required this.canCreate,
    required this.demoMode,
    required this.updated,
  });

  @override
  Size get preferredSize => Size.fromHeight(updated ? 64 : 92);

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.of(context).size.width;
    if (updated) {
      return AppBar(
        toolbarHeight: preferredSize.height,
        title: const Text('Show Secretary'),
        actions: [
          if (canCreate && width >= 520)
            Padding(
              padding: const EdgeInsets.only(right: AppSpacing.sm),
              child: FilledButton.icon(
                onPressed: onCreate,
                icon: const Icon(Icons.add),
                label: const Text('Create Show'),
              ),
            ),
          _TopBarOverflowMenu(
            actions: [
              if (canCreate && width < 520)
                _TopBarActionData(
                  icon: Icons.add,
                  label: 'Create Show',
                  onTap: onCreate,
                ),
              _TopBarActionData(
                icon: Icons.refresh,
                label: 'Reload',
                onTap: onReload,
              ),
              _TopBarActionData(
                icon: Icons.perm_media_outlined,
                label: 'Secretary Resources',
                onTap: onResources,
              ),
              _TopBarActionData(
                icon: Icons.event,
                label: 'Exhibitor Home',
                onTap: onShows,
              ),
              _TopBarActionData(
                icon: Icons.manage_accounts,
                label: 'Account Settings',
                onTap: onAccount,
              ),
            ],
          ),
        ],
      );
    }
    final actionItems = demoMode
        ? [
            _TopBarActionData(
              icon: Icons.refresh,
              label: 'Reload',
              onTap: onReload,
            ),
            _TopBarActionData(
              icon: Icons.science_outlined,
              label: 'Demo Show',
              onTap: onShows,
            ),
            _TopBarActionData(
              icon: Icons.rocket_launch,
              label: 'Run Your Show',
              onTap: () async {
                final subject = Uri.encodeComponent(
                  'Ready to run my show with RingMaster Show',
                );
                final body = Uri.encodeComponent(
                  'Hi, I tried the RingMaster Show demo and would like help getting my show set up.',
                );

                final uri = Uri.parse(
                  'mailto:support@ringmasterone.com?subject=$subject&body=$body',
                );

                final opened = await launchUrl(uri);

                if (!opened && context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text(
                        'Ready to run your own show? Email support@ringmasterone.com and I’ll help you get set up.',
                      ),
                    ),
                  );
                }
              },
            ),
          ]
        : [
            _TopBarActionData(
              icon: Icons.refresh,
              label: 'Reload',
              onTap: onReload,
            ),
            _TopBarActionData(
              icon: Icons.add,
              label: 'Create Show',
              onTap: onCreate,
            ),
            _TopBarActionData(
              icon: Icons.event,
              label: 'Shows',
              onTap: onShows,
            ),
            _TopBarActionData(
              icon: Icons.pets,
              label: 'Animals',
              onTap: onAnimals,
            ),
            _TopBarActionData(
              icon: Icons.receipt_long,
              label: 'Entries',
              onTap: onEntries,
            ),
            _TopBarActionData(
              icon: Icons.perm_media_outlined,
              label: 'Resources',
              onTap: onResources,
            ),
            _TopBarActionData(
              icon: Icons.manage_accounts,
              label: 'Account',
              onTap: onAccount,
            ),
          ];
    final hasOverflow = actionItems.length > _TopBarActionData.maxVisibleIcons;
    final directCount = hasOverflow
        ? _TopBarActionData.maxVisibleIcons - 1
        : actionItems.length;
    final directActions = actionItems.take(directCount).toList();
    final overflowActions = hasOverflow
        ? actionItems.skip(directCount).toList()
        : const <_TopBarActionData>[];

    return AppBar(
      toolbarHeight: 92,
      titleSpacing: 12,
      title: Row(
        children: [
          Image.asset(
            'assets/images/RingMaster_One_Show_Transparent.png',
            excludeFromSemantics: true,
            height: width < 500 ? 58 : 80,
            width: width < 500 ? 96 : 128,
            fit: BoxFit.contain,
            filterQuality: FilterQuality.high,
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'RingMaster Show',
                  style: Theme.of(context).textTheme.titleLarge?.copyWith(
                    color: AppColors.headerText,
                    fontSize: width < 500 ? 20 : 28,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  demoMode ? 'Demo Secretary View' : 'Show Secretary',
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: AppColors.headerText.withValues(alpha: .82),
                    fontSize: width < 500 ? 13 : 15,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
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
        const SizedBox(width: 10),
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
  final VoidCallback? onTap;

  const _TopBarActionData({
    required this.icon,
    required this.label,
    required this.onTap,
  });
}

class _TopBarOverflowMenu extends StatelessWidget {
  final List<_TopBarActionData> actions;

  const _TopBarOverflowMenu({required this.actions});

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: AppTheme.menuFocusTheme(Theme.of(context)),
      child: PopupMenuButton<int>(
        tooltip: 'More',
        icon: const Icon(
          Icons.more_vert,
          color: AppColors.headerText,
          size: _TopBarActionData.iconSize,
        ),
        onSelected: (index) => actions[index].onTap?.call(),
        itemBuilder: (context) => [
          for (var index = 0; index < actions.length; index++)
            PopupMenuItem<int>(
              value: index,
              enabled: actions[index].onTap != null,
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
  final VoidCallback? onTap;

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

enum _ShowDashboardGroup {
  activeUpcoming('Active & Upcoming'),
  pastCloseout('Past / Closeout'),
  completedLocked('Completed / Locked');

  final String label;

  const _ShowDashboardGroup(this.label);
}

class _ShowDashboardSection {
  final _ShowDashboardGroup group;
  final List<Map<String, dynamic>> shows;

  const _ShowDashboardSection({required this.group, required this.shows});
}

class _AdminShowsPageData {
  final List<Map<String, dynamic>> shows;
  final _ShowCreationStatus license;
  final Map<String, Future<_ShowEntryCounts?>> entryCounts;

  const _AdminShowsPageData({
    required this.shows,
    required this.license,
    required this.entryCounts,
  });

  bool get hasAdminAccess => shows.isNotEmpty;
}

class _ShowCreationStatus {
  final bool canCreate;
  final int remainingShowDays;
  final bool unlimitedActive;
  final String? unlimitedExpiresAt;
  final String? message;

  const _ShowCreationStatus({
    required this.canCreate,
    required this.remainingShowDays,
    required this.unlimitedActive,
    required this.unlimitedExpiresAt,
    required this.message,
  });

  factory _ShowCreationStatus.fromMap(Map<String, dynamic> row) {
    return _ShowCreationStatus(
      canCreate: row['can_create'] == true,
      remainingShowDays: (row['remaining_show_days'] as num?)?.toInt() ?? 0,
      unlimitedActive: row['unlimited_active'] == true,
      unlimitedExpiresAt: row['unlimited_expires_at']?.toString(),
      message: row['message']?.toString(),
    );
  }
}

class _ShowEntryCounts {
  final Map<String, int> bySection;
  final Map<String, _SectionMeta> metaBySection;

  _ShowEntryCounts({
    Map<String, int>? bySection,
    Map<String, _SectionMeta>? metaBySection,
  }) : bySection = bySection ?? <String, int>{},
       metaBySection = metaBySection ?? <String, _SectionMeta>{};

  int get grandTotal => bySection.values.fold(0, (sum, value) => sum + value);

  void addCount(
    String sectionName,
    int count, {
    required String kind,
    required String letter,
    required int sortOrder,
  }) {
    bySection[sectionName] = (bySection[sectionName] ?? 0) + count;
    metaBySection.putIfAbsent(
      sectionName,
      () => _SectionMeta(
        name: sectionName,
        kind: kind,
        letter: letter,
        sortOrder: sortOrder,
      ),
    );
  }

  List<String> get orderedSectionNames {
    final names = bySection.keys.toList();

    names.sort((a, b) {
      final am = metaBySection[a]!;
      final bm = metaBySection[b]!;

      final aRank = am.displayRank;
      final bRank = bm.displayRank;
      if (aRank != bRank) return aRank.compareTo(bRank);

      final aLetterRank = am.letterRank;
      final bLetterRank = bm.letterRank;
      if (aLetterRank != bLetterRank) {
        return aLetterRank.compareTo(bLetterRank);
      }

      if (am.sortOrder != bm.sortOrder) {
        return am.sortOrder.compareTo(bm.sortOrder);
      }

      return a.toLowerCase().compareTo(b.toLowerCase());
    });

    return names;
  }
}

class _SectionMeta {
  final String name;
  final String kind;
  final String letter;
  final int sortOrder;

  const _SectionMeta({
    required this.name,
    required this.kind,
    required this.letter,
    required this.sortOrder,
  });

  int get displayRank {
    final k = kind.toLowerCase().trim();
    if (k == 'open') return 0;
    if (k == 'youth') return 1;
    return 2;
  }

  int get letterRank {
    final l = letter.toUpperCase().trim();
    if (l.isEmpty) return 999;

    const letters = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ';
    final idx = letters.indexOf(l);
    if (idx >= 0) return idx;

    return 999;
  }
}
