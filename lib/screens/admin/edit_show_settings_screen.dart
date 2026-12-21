import 'package:ringmaster_show/services/page_refresh_navigation.dart';
import '../../services/show_assistant_service.dart';
// lib/screens/admin/edit_show_settings_screen.dart
// ignore_for_file: avoid_web_libraries_in_flutter, deprecated_member_use, use_build_context_synchronously

import 'package:ringmaster_show/services/final_award_format.dart';
import 'package:ringmaster_show/services/final_award_access_service.dart';
import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/material.dart';
import 'show_addon_settings_screen.dart';
import 'package:ringmaster_show/theme/app_theme.dart';
import 'package:ringmaster_show/services/ringmaster_backend.dart';
import 'package:ringmaster_show/widgets/help_report_dialog.dart';
import '../../services/locked_show_data_export.dart';

import '../show_list_screen.dart';
import '../show_addon_registrations_screen.dart';
import '../../services/club_service.dart';
import '../../services/app_session.dart';
import '../../services/show_comparison_service.dart';
import '../../services/show_finances_service.dart';
import '../../services/show_fees_setup_service.dart';
import 'show_breed_settings_screen.dart';
import 'show_sanctions_dialog.dart';
import 'show_fees_dialog.dart';
import 'payback_settings_dialog.dart';
import 'show_role_assignments_dialog.dart';
import 'show_sections_dialog.dart';
import 'show_judges_dialog.dart';
import 'show_checkin_settings_dialog.dart';
import 'show_wave_schedule_dialog.dart';
import 'show_checkin_dashboard_screen.dart';
import 'checkin_change_requests_screen.dart';
import 'show_finances_screen.dart';
import 'show_judge_recommendations_screen.dart';
import 'show_comparison_dialog.dart';
import 'show_overview_charts.dart';
import '../../widgets/rm_timezone_notice_banner.dart';
import '../../widgets/rm_widgets.dart';
import '../../widgets/entry_change_deadline_fields.dart';
import '../../utils/entry_change_deadlines.dart';
import '../../widgets/show_layout_scope.dart';
import '../../widgets/show_navigation_cards.dart';
import '../../widgets/show_section_tabs.dart';
import '../../widgets/ringmaster_page_shell.dart';
import '../../services/show_permissions_service.dart';
import '../../services/stripe_connect_service.dart';

// ✅ Admin Operations (Pre-show) screens
import 'admin_entry_management_screen.dart';
import 'admin_show_reports_screen.dart';
import 'coop_numbers_screen.dart';
import 'admin_print_packs_screen.dart';

// ✅ Admin Operations (Post-show) screens
import 'results/admin_results_entry_screen.dart';
import 'package:ringmaster_show/screens/admin/show_closeout.dart';
import 'package:ringmaster_show/screens/admin/show_closeout_v2_preview.dart';
import 'admin_audit_log_screen.dart';
import '../../superintendent/superintendent_lineup_screen.dart';

SupabaseClient get supabase => ringMasterClient;

enum _ShowWorkspaceArea {
  overview('Overview', AppColors.warningBorder),
  setup('Setup', AppColors.infoBorder),
  entries('Entries & Check-In', AppColors.successBg),
  judging('Judging', AppColors.warningBg),
  finances('Finances', AppColors.dangerBg),
  reports('Reports & Closeout', AppColors.infoBg);

  const _ShowWorkspaceArea(this.label, this.accent);

  final String label;
  final Color accent;
}

enum _ShowTool {
  judges,
  balances,
  entries,
  breedCounts,
  coopNumbers,
  printPacks,
  checkIn,
  results,
  manageContests,
  legacyCloseout,
  closeout,
  lock,
  export,
  breeds,
  sections,
  sanctions,
  fees,
  waves,
  contests,
  addOns,
  judgeRecommendations,
  checkInSettings,
  paybacks,
  lineup,
  roles,
  audit,
  controlSheets,
  changeRequests,
}

enum _ShowSetupSection {
  details(
    'Show Details',
    Icons.info_outline,
    'Show name, location, and hosting club',
  ),
  dates(
    'Dates & Deadlines',
    Icons.event_outlined,
    'Show dates and the entry window',
  ),
  publishing(
    'Publication & Awards',
    Icons.emoji_events_outlined,
    'Show visibility and award format',
  ),
  staffPins(
    'Staff Approval PINs',
    Icons.pin_outlined,
    'View your PIN for approving judging corrections',
  );

  const _ShowSetupSection(this.label, this.icon, this.subtitle);

  final String label;
  final IconData icon;
  final String subtitle;
}

class EditShowSettingsScreen extends StatefulWidget {
  final String showId;
  final bool demoMode;
  final RefreshLocation? restore;

  const EditShowSettingsScreen({
    super.key,
    required this.showId,
    this.demoMode = false,
    this.restore,
  });

  @override
  State<EditShowSettingsScreen> createState() => _EditShowSettingsScreenState();
}

class _EditShowSettingsScreenState extends State<EditShowSettingsScreen> {
  // Keep the previous entry points available in code while Close Show/Reports
  // V2 is rolled out.  They can be restored by changing this flag.
  static const bool _showLegacyCloseoutActions = false;

  bool _loading = true;
  bool _loadingPermissions = true;
  ShowPermissions _permissions = ShowPermissions.none;
  bool _canManageCheckinSettings = false;
  bool _canManageJudgeRecommendations = false;
  bool _contestsEnabled = false;
  bool get _canOpenManageContests =>
      _permissions.canManageContests && _contestsEnabled;
  bool _saving = false;
  String? _msg;
  bool _loadingStripeStatus = false;
  Map<String, dynamic>? _stripeStatus;
  Map<String, dynamic>? _myStaffPin;
  bool _loadingPins = false;
  bool _regeneratingPins = false;
  _ShowWorkspaceArea _workspaceArea = _ShowWorkspaceArea.overview;
  _ShowSetupSection? _setupSection;
  bool _restoredWorkspace = false;
  Future<Map<String, dynamic>>? _checkinSummary;
  Future<ShowOverviewEntryData>? _overviewEntries;
  Future<List<Map<String, dynamic>>>? _financeSummary;
  Future<ShowComparison>? _showHistory;
  Future<ShowFeesSetup>? _feesSetup;
  Future<void> _loadStaffPins() async {
    setState(() => _loadingPins = true);

    try {
      final userId = supabase.auth.currentUser?.id;
      if (userId == null || userId.isEmpty) {
        throw Exception('No signed-in user found.');
      }

      final rows = await supabase
          .rpc(
            'get_my_show_staff_approval_pin',
            params: {'p_show_id': widget.showId},
          )
          .timeout(
            const Duration(seconds: 10),
            onTimeout: () => throw Exception('PIN lookup timed out.'),
          );
      if (!mounted) return;
      setState(() {
        final list = rows as List;
        _myStaffPin = list.isEmpty
            ? null
            : Map<String, dynamic>.from(list.first as Map);
        _loadingPins = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingPins = false;
        _msg = 'Failed to load your staff PIN: $e';
      });
    }
  }

  Future<void> _regenerateStaffPins() async {
    final confirmed =
        await showDialog<bool>(
          context: context,
          builder: (_) => AlertDialog(
            title: const Text('Regenerate Staff PINs?'),
            content: const Text(
              'This will replace your approval PIN for this show. You will need the new code before approving corrections.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Regenerate'),
              ),
            ],
          ),
        ) ??
        false;

    if (!confirmed) return;

    setState(() {
      _regeneratingPins = true;
      _msg = null;
    });

    try {
      await supabase
          .rpc(
            'regenerate_my_show_staff_approval_pin',
            params: {'p_show_id': widget.showId},
          )
          .timeout(
            const Duration(seconds: 10),
            onTimeout: () => throw Exception('PIN generation timed out.'),
          );

      await _loadStaffPins();

      if (!mounted) return;
      setState(() {
        _regeneratingPins = false;
        _msg = 'Your staff PIN was regenerated.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _regeneratingPins = false;
        _msg = 'Failed to regenerate your staff PIN: $e';
      });
    }
  }

  final _name = TextEditingController();
  final _location = TextEditingController();
  Map<String, Object?>? _savedSetup;
  final _expandedSetupCards = <String>{};

  DateTime? _startDate;
  DateTime? _endDate;

  DateTime? _entryOpenAt;
  DateTime? _entryCloseAt;

  bool _published = false;
  bool _isLocked = false;
  bool _isFinalized = false;
  bool _isCheckinPortalEnabled = false;

  bool get _isReadOnly => _isLocked || _isFinalized;

  String _timezone = 'America/Indiana/Indianapolis';
  Map<EntryChangeField, EntryChangeDeadline> _entryChangeDeadlines = {};
  String _showNameForTitle = 'Show';
  String _finalAwardMode = 'four_six_bis';
  bool _useCavyFinalAwards = false;
  bool _canConfigureBestOpposite = false;

  List<Map<String, dynamic>> _clubs = [];
  String? _selectedClubId;
  String? _selectedClubName;
  bool _loadingClubs = false;
  bool _canSwitchHostingClub = false;
  bool _canManageHostingClubs = false;
  static const String _addClubActionValue = '__add_new_club__';
  static const String _manageClubsActionValue = '__manage_clubs__';

  @override
  void initState() {
    super.initState();
    final restore = widget.restore;
    _workspaceArea =
        _ShowWorkspaceArea.values.asNameMap()[restore?.section] ??
        _ShowWorkspaceArea.overview;
    final detail = restore?.detail;
    if (detail != null && detail.startsWith('setup-')) {
      _setupSection = _ShowSetupSection.values.asNameMap()[detail.substring(6)];
    }
    _initialize();
  }

  Future<void> _initialize() async {
    setState(() {
      _loading = true;
      _loadingPermissions = true;
      _msg = null;
    });
    await _loadPermissions();
    if (!mounted) return;
    if (!_permissions.contestsOnly) {
      await _load();
      return;
    }
    try {
      final show = await supabase
          .from('shows')
          .select('name,contests_enabled')
          .eq('id', widget.showId)
          .single();
      if (!mounted) return;
      setState(() {
        _showNameForTitle = (show['name'] ?? 'Show').toString();
        _contestsEnabled = show['contests_enabled'] == true;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _msg = 'Could not load the show. Please try again.';
        _loading = false;
      });
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _location.dispose();
    super.dispose();
  }

  DateTime _asLocal(DateTime dt) => dt.toLocal();

  String _effectiveShowName() {
    final n = _name.text.trim();
    return n.isEmpty ? _showNameForTitle : n;
  }

  String _fmtDate(DateTime? d) {
    if (d == null) return '(not set)';
    final x = _asLocal(d);
    return '${x.year.toString().padLeft(4, '0')}-'
        '${x.month.toString().padLeft(2, '0')}-'
        '${x.day.toString().padLeft(2, '0')}';
  }

  String _fmtDateTime(DateTime? d) {
    if (d == null) return '(not set)';
    final x = _asLocal(d);
    final hh = x.hour.toString().padLeft(2, '0');
    final mm = x.minute.toString().padLeft(2, '0');
    return '${_fmtDate(x)} $hh:$mm';
  }

  DateTime? _parseDateOnly(String? s) {
    if (s == null || s.trim().isEmpty) return null;
    final d = DateTime.tryParse(s);
    if (d == null) return null;
    return DateTime(d.year, d.month, d.day);
  }

  DateTime? _parseTs(String? s) {
    if (s == null || s.trim().isEmpty) return null;
    return DateTime.tryParse(s);
  }

  List<String> _savedChangeDeadlineSummary() {
    final fieldsByDeadline = <String, List<String>>{};
    var usesEntryClose = false;
    for (final field in EntryChangeField.values) {
      final date = _parseDateOnly(_savedSetup?[field.dateColumn] as String?);
      if (date == null) {
        usesEntryClose = true;
        continue;
      }
      final time = parseEntryChangeTime(_savedSetup?[field.timeColumn]);
      final deadline =
          '${_fmtDate(date)} · ${time?.format(context) ?? 'End of day'}';
      fieldsByDeadline.putIfAbsent(deadline, () => []).add(field.label);
    }
    if (fieldsByDeadline.isEmpty) return ['All fields use entry close.'];
    return [
      for (final entry in fieldsByDeadline.entries)
        '${entry.value.join(', ')} · ${entry.key}',
      if (usesEntryClose) 'Other fields use entry close.',
    ];
  }

  String _finalAwardModeLabel(String mode) => finalAwardFormatLabel(mode);

  Future<void> _toggleShowLock() async {
    if (_isFinalized) return;

    final nextLocked = !_isLocked;

    final confirmed =
        await showDialog<bool>(
          context: context,
          builder: (_) => AlertDialog(
            title: Text(nextLocked ? 'Lock Show?' : 'Unlock Show?'),
            content: Text(
              nextLocked
                  ? 'This will prevent setup changes like sections, fees, judges, sanctions, rules, and show details.\n\n Show data and report files may be retained on the server for up to 1 year.\n\nYou can unlock it at any time.'
                  : 'This will allow setup changes again. Only unlock if corrections are needed.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(nextLocked ? 'Lock Show' : 'Unlock Show'),
              ),
            ],
          ),
        ) ??
        false;

    if (!confirmed) return;

    setState(() {
      _saving = true;
      _msg = null;
    });

    try {
      await supabase
          .from('shows')
          .update({
            'is_locked': nextLocked,
            'locked_at': nextLocked
                ? DateTime.now().toUtc().toIso8601String()
                : null,
          })
          .eq('id', widget.showId);

      if (!mounted) return;
      setState(() {
        _saving = false;
        _isLocked = nextLocked;
        _msg = nextLocked ? 'Show locked.' : 'Show unlocked.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _msg = 'Failed to update lock status: $e';
      });
    }
  }

  Future<void> _loadClubs() async {
    setState(() => _loadingClubs = true);

    try {
      final clubs = await ClubService.loadMyClubs();
      final canSwitch = await ClubService.canSwitchHostingClub();
      final canManage =
          clubs.isEmpty || clubs.any(ClubService.canManageClubRecord);

      if (!mounted) return;
      setState(() {
        _clubs = clubs;
        _canSwitchHostingClub = canSwitch && canManage;
        _canManageHostingClubs = canManage;

        if ((_selectedClubId == null || _selectedClubId!.isEmpty) &&
            _clubs.isNotEmpty) {
          _selectedClubId = _clubs.first['id']?.toString();
          _selectedClubName = _clubs.first['name']?.toString();
        }

        // Keep the show's saved hosting club even if it is not in the user's club list.
        // This prevents existing shows from "falling back" to the first club on your account.
        if (_selectedClubId != null &&
            _selectedClubId!.isNotEmpty &&
            !_clubs.any((club) => club['id']?.toString() == _selectedClubId)) {
          _clubs.insert(0, {
            'id': _selectedClubId,
            'name':
                (_selectedClubName == null || _selectedClubName!.trim().isEmpty)
                ? 'Current Hosting Club'
                : _selectedClubName,
          });
        }

        if (_selectedClubId != null && _selectedClubId!.isNotEmpty) {
          final selected = _clubs.cast<Map<String, dynamic>?>().firstWhere(
            (club) => club?['id']?.toString() == _selectedClubId,
            orElse: () => null,
          );

          if (selected != null) {
            _selectedClubName = selected['name']?.toString();
          }
        }

        _loadingClubs = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingClubs = false;
        _msg = 'Failed to load clubs: $e';
      });
    }
  }

  Future<void> _showAddClubDialog() async {
    final controller = TextEditingController();
    bool submitting = false;
    String? errorText;

    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            Future<void> submit() async {
              final name = controller.text.trim();

              if (name.isEmpty) {
                setDialogState(() => errorText = 'Club name is required.');
                return;
              }

              setDialogState(() {
                submitting = true;
                errorText = null;
              });

              try {
                final created = await ClubService.createClub(name: name);

                if (!mounted) return;

                await _loadClubs();

                if (!mounted) return;
                setState(() {
                  _selectedClubId = created['id']?.toString();
                  _selectedClubName = created['name']?.toString();
                  _msg = 'Club added.';
                });

                Navigator.of(dialogContext).pop();
              } catch (e) {
                setDialogState(() {
                  submitting = false;
                  errorText = 'Failed to add club: $e';
                });
              }
            }

            return AlertDialog(
              title: const Text('Add New Club'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: controller,
                    autofocus: true,
                    enabled: !submitting,
                    decoration: InputDecoration(
                      labelText: 'Club name',
                      border: const OutlineInputBorder(),
                      errorText: errorText,
                    ),
                    onSubmitted: (_) => submit(),
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: submitting
                      ? null
                      : () => Navigator.of(dialogContext).pop(),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: submitting ? null : submit,
                  child: Text(submitting ? 'Adding…' : 'Add Club'),
                ),
              ],
            );
          },
        );
      },
    );

    controller.dispose();
  }

  Future<void> _loadPermissions() async {
    try {
      var canManageCheckinSettings = false;
      try {
        canManageCheckinSettings =
            await supabase.rpc(
              'user_can_manage_show_checkin_settings',
              params: {'p_show_id': widget.showId},
            ) ==
            true;
      } catch (_) {
        // Keep this fail-closed until the database confirms access.
      }
      final permissions = await ShowPermissionsService.load(widget.showId);
      var canManageJudgeRecommendations = false;
      if (permissions.canManageShowSettings) {
        try {
          canManageJudgeRecommendations =
              await supabase.rpc(
                'can_manage_show_judge_recommendations',
                params: {'p_show_id': widget.showId},
              ) ==
              true;
        } catch (_) {
          // Hide this tool until the database confirms access.
        }
      }

      if (!mounted) return;
      setState(() {
        _permissions = permissions;
        _canManageCheckinSettings = canManageCheckinSettings;
        _canManageJudgeRecommendations = canManageJudgeRecommendations;
        _loadingPermissions = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _permissions = ShowPermissions.none;
        _canManageCheckinSettings = false;
        _canManageJudgeRecommendations = false;
        _loadingPermissions = false;
        _msg = 'Failed to load permissions: $e';
      });
    }
  }

  Future<void> _showManageClubsDialog() async {
    final renamedValues = <String, TextEditingController>{};

    for (final club in _clubs.where(ClubService.canManageClubRecord)) {
      final id = club['id']?.toString() ?? '';
      final name = (club['name'] ?? '').toString();
      renamedValues[id] = TextEditingController(text: name);
    }

    bool saving = false;
    String? errorText;

    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            Future<void> saveChanges() async {
              setDialogState(() {
                saving = true;
                errorText = null;
              });

              try {
                for (final club in _clubs.where(
                  ClubService.canManageClubRecord,
                )) {
                  final id = club['id']?.toString() ?? '';
                  final originalName = (club['name'] ?? '').toString();
                  final updatedName = renamedValues[id]!.text.trim();

                  if (updatedName.isEmpty) {
                    throw Exception('Club names cannot be blank.');
                  }

                  if (updatedName != originalName) {
                    await ClubService.updateClub(clubId: id, name: updatedName);
                  }
                }

                if (!mounted) return;

                await _loadClubs();

                if (!mounted) return;
                setState(() {
                  _msg = 'Clubs updated.';
                });

                Navigator.of(dialogContext).pop();
              } catch (e) {
                setDialogState(() {
                  saving = false;
                  errorText = 'Failed to update clubs: $e';
                });
              }
            }

            return AlertDialog(
              title: const Text('Manage Clubs'),
              content: SizedBox(
                width: 500,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (errorText != null) ...[
                        Container(
                          width: double.infinity,
                          margin: const EdgeInsets.only(bottom: 12),
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: Colors.red.withValues(alpha: .08),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: Colors.red.withValues(alpha: .25),
                            ),
                          ),
                          child: Text(
                            errorText!,
                            style: const TextStyle(
                              color: Colors.red,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                      for (final club in _clubs) ...[
                        Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: TextField(
                            controller:
                                renamedValues[club['id']?.toString() ?? ''],
                            enabled: !saving,
                            decoration: const InputDecoration(
                              labelText: 'Club name',
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: saving
                      ? null
                      : () => Navigator.of(dialogContext).pop(),
                  child: const Text('Close'),
                ),
                FilledButton(
                  onPressed: saving ? null : saveChanges,
                  child: Text(saving ? 'Saving…' : 'Save Changes'),
                ),
              ],
            );
          },
        );
      },
    );

    for (final controller in renamedValues.values) {
      controller.dispose();
    }
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _msg = null;
      _savedSetup = null;
      _feesSetup = null;
      _resetOverviewData();
    });

    try {
      final show = await supabase
          .from('shows')
          .select(
            'id,name,location_name,start_date,end_date,timezone,is_published,contests_enabled,entry_open_at,entry_close_at,final_award_mode,use_cavy_final_awards,club_id,club_name,is_locked,locked_at,finalized_at,'
            '${EntryChangeField.values.map((field) => '${field.dateColumn},${field.timeColumn}').join(',')}',
          )
          .eq('id', widget.showId)
          .single();

      _showNameForTitle = (show['name'] ?? 'Show').toString();

      _name.text = (show['name'] ?? '').toString();
      _location.text = (show['location_name'] ?? '').toString();

      _startDate = _parseDateOnly(show['start_date']?.toString());
      _endDate = _parseDateOnly(show['end_date']?.toString());

      _timezone = (show['timezone'] ?? _timezone).toString();
      _published = show['is_published'] == true;
      _contestsEnabled = show['contests_enabled'] == true;
      _isLocked = show['is_locked'] == true;

      final checkinSettings = await supabase
          .from('show_checkin_settings')
          .select('is_enabled')
          .eq('show_id', widget.showId)
          .maybeSingle();
      _isCheckinPortalEnabled = checkinSettings?['is_enabled'] == true;

      final finalizedAt = (show['finalized_at'] ?? '').toString().trim();
      _isFinalized = finalizedAt.isNotEmpty;

      _entryOpenAt = _parseTs(show['entry_open_at']?.toString());
      _entryCloseAt = _parseTs(show['entry_close_at']?.toString());
      _entryChangeDeadlines = {
        for (final field in EntryChangeField.values)
          if (_parseDateOnly(show[field.dateColumn]?.toString())
              case final date?)
            field: (
              date: date,
              time: parseEntryChangeTime(show[field.timeColumn]),
            ),
      };

      _canConfigureBestOpposite =
          await FinalAwardAccessService.canConfigureBestOpposite(widget.showId);
      _finalAwardMode = (show['final_award_mode'] ?? 'four_six_bis').toString();
      _useCavyFinalAwards = show['use_cavy_final_awards'] == true;

      _selectedClubId = show['club_id']?.toString();
      _selectedClubName = show['club_name']?.toString();

      await _loadClubs();
      await _loadStripeStatus(showErrorInBanner: false);
      await _loadStaffPins();

      if (!mounted) return;
      setState(() {
        _savedSetup = _setupValues();
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _msg = 'Load failed: $e';
      });
    }
  }

  Future<void> _loadStripeStatus({bool showErrorInBanner = true}) async {
    if (mounted) {
      setState(() => _loadingStripeStatus = true);
    }

    try {
      final status = await StripeConnectService.getAccountStatus(widget.showId);

      if (!mounted) return;
      setState(() {
        _stripeStatus = status;
        _loadingStripeStatus = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingStripeStatus = false;
        if (showErrorInBanner) {
          _msg = 'Stripe status check failed: $e';
        }
      });
    }
  }

  Future<void> _refreshStripeStatusFromBanner() async {
    if (mounted) {
      setState(() {
        _loadingStripeStatus = true;
        _msg = null;
      });
    }

    try {
      await StripeConnectService.refreshAccountStatus(widget.showId);
      await _loadStripeStatus(showErrorInBanner: true);

      if (!mounted) return;
      setState(() {
        _msg = 'Stripe status refreshed.';
        _feesSetup = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingStripeStatus = false;
        _msg = 'Stripe status refresh failed: $e';
      });
    }
  }

  Future<void> _pickStartDate() async {
    final initial = _startDate ?? DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2020),
      lastDate: DateTime(2035),
    );
    if (picked == null) return;
    setState(
      () => _startDate = DateTime(picked.year, picked.month, picked.day),
    );
  }

  Future<void> _pickEndDate() async {
    final initial = _endDate ?? _startDate ?? DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2020),
      lastDate: DateTime(2035),
    );
    if (picked == null) return;
    setState(() => _endDate = DateTime(picked.year, picked.month, picked.day));
  }

  Future<DateTime?> _pickDateTime(DateTime? current) async {
    final base = current?.toLocal() ?? DateTime.now();
    final d = await showDatePicker(
      context: context,
      initialDate: DateTime(base.year, base.month, base.day),
      firstDate: DateTime(2020),
      lastDate: DateTime(2035),
    );
    if (d == null) return null;

    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: base.hour, minute: base.minute),
    );
    if (t == null) return null;

    return DateTime(d.year, d.month, d.day, t.hour, t.minute);
  }

  Future<void> _pickEntryOpenAt() async {
    final picked = await _pickDateTime(_entryOpenAt);
    if (picked == null) return;
    setState(() => _entryOpenAt = picked);
  }

  Future<void> _pickEntryCloseAt() async {
    final picked = await _pickDateTime(_entryCloseAt);
    if (picked == null) return;
    setState(() => _entryCloseAt = picked);
  }

  bool _invalidSetup(_ShowSetupSection section, String message) {
    setState(() {
      _setupSection = section;
      _msg = message;
    });
    return false;
  }

  bool _validate() {
    if (_name.text.trim().isEmpty) {
      return _invalidSetup(_ShowSetupSection.details, 'Show name is required.');
    }

    if (_location.text.trim().isEmpty) {
      return _invalidSetup(_ShowSetupSection.details, 'Location is required.');
    }

    if (_selectedClubId == null || _selectedClubId!.isEmpty) {
      return _invalidSetup(
        _ShowSetupSection.details,
        'Hosting club is required.',
      );
    }

    if (_startDate == null || _endDate == null) {
      return _invalidSetup(
        _ShowSetupSection.dates,
        'Start and end dates are required.',
      );
    }

    if (_endDate!.isBefore(_startDate!)) {
      return _invalidSetup(
        _ShowSetupSection.dates,
        'End date can’t be before start date.',
      );
    }

    if (_entryOpenAt != null && _entryCloseAt != null) {
      if (_entryCloseAt!.isBefore(_entryOpenAt!)) {
        return _invalidSetup(
          _ShowSetupSection.dates,
          'Entry close can’t be before entry open.',
        );
      }
    }

    if (!isValidFinalAwardMode(_finalAwardMode)) {
      return _invalidSetup(
        _ShowSetupSection.publishing,
        'Final award mode is invalid.',
      );
    }

    return true;
  }

  // The Published switch saves independently.
  Map<String, Object?> _setupValues() => {
    'name': _name.text.trim(),
    'location_name': _location.text.trim(),
    'start_date': _startDate?.toIso8601String().substring(0, 10),
    'end_date': _endDate?.toIso8601String().substring(0, 10),
    'timezone': _timezone,
    'entry_open_at': _entryOpenAt?.toUtc().toIso8601String(),
    'entry_close_at': _entryCloseAt?.toUtc().toIso8601String(),
    for (final field in EntryChangeField.values) ...{
      field.dateColumn: _entryChangeDeadlines[field]?.date
          .toIso8601String()
          .split('T')
          .first,
      field.timeColumn: serializeEntryChangeTime(
        _entryChangeDeadlines[field]?.time,
      ),
    },
    'final_award_mode': _finalAwardMode,
    'club_id': _selectedClubId,
    'club_name': _selectedClubName,
  };

  Future<void> _save() async {
    if (!_validate()) return;

    final values = _setupValues();
    setState(() {
      _saving = true;
      _msg = null;
    });

    try {
      await supabase.from('shows').update(values).eq('id', widget.showId);

      if (!mounted) return;
      setState(() {
        _saving = false;
        _savedSetup = values;
        _showNameForTitle = _name.text.trim();
        _msg = 'Saved.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _msg = 'Save failed: $e';
      });
    }
  }

  Future<void> _openBreedSettings() async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        settings: _workspaceLocation(detail: _ShowTool.breeds.name).settings(),
        builder: (_) => ShowBreedSettingsScreen(
          showId: widget.showId,
          showName: _effectiveShowName(),
        ),
      ),
    );
  }

  void _openSanctions() {
    ShowSanctionsDialog.open(
      context,
      showId: widget.showId,
      showName: _effectiveShowName(),
    );
  }

  Future<void> _openSections() async {
    final saved = await ShowSectionsDialog.open(
      context,
      showId: widget.showId,
      showName: _effectiveShowName(),
    );
    if (saved && mounted) {
      setState(() {
        _feesSetup = null;
        _resetOverviewData();
      });
    }
  }

  Future<void> _openFees() async {
    await ShowFeesDialog.open(
      context,
      showId: widget.showId,
      showName: _effectiveShowName(),
    );
    if (mounted) setState(() => _feesSetup = null);
  }

  void _openPaybacks() {
    showDialog<void>(
      context: context,
      builder: (_) => PaybackSettingsDialog(showId: widget.showId),
    );
  }

  Future<void> _openCheckinSettings() async {
    await ShowCheckinSettingsDialog.open(
      context,
      showId: widget.showId,
      showName: _effectiveShowName(),
    );

    if (mounted) await _load();
  }

  Future<void> _openRoleAssignments() async {
    await ShowRoleAssignmentsDialog.open(
      context,
      showId: widget.showId,
      showName: _effectiveShowName(),
      canManageContests: _permissions.canManageContests,
    );
    if (mounted) await _loadPermissions();
  }

  void _openAddonSettings(String kind, _ShowTool tool) {
    final allowed = kind == 'contest'
        ? _permissions.canManageContests
        : _permissions.canManageShowSettings;
    if (_saving || _isReadOnly || !allowed) return;
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        settings: _workspaceLocation(detail: tool.name).settings(),
        builder: (_) => ShowAddonSettingsScreen(
          showId: widget.showId,
          showName: _effectiveShowName(),
          kind: kind,
          onEnabledChanged: kind == 'contest'
              ? (enabled) {
                  if (mounted) setState(() => _contestsEnabled = enabled);
                }
              : null,
        ),
      ),
    );
  }

  void _openManageContests() {
    if (_saving || !_canOpenManageContests) return;
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        settings: _workspaceLocation(
          detail: _ShowTool.manageContests.name,
        ).settings(),
        builder: (_) => ShowAddonRegistrationsScreen(
          showId: widget.showId,
          showName: _effectiveShowName(),
          kind: 'contest',
        ),
      ),
    );
  }

  void _openJudgeRecommendations() {
    if (_saving || !_canManageJudgeRecommendations) return;
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        settings: _workspaceLocation(
          detail: _ShowTool.judgeRecommendations.name,
        ).settings(),
        builder: (_) => ShowJudgeRecommendationsScreen(
          showId: widget.showId,
          showName: _effectiveShowName(),
          defaultYear: (_startDate ?? DateTime.now()).year + 1,
          readOnly: _isReadOnly,
        ),
      ),
    );
  }

  void _openAuditLogTable() {
    Navigator.push(
      context,
      MaterialPageRoute(
        settings: _workspaceLocation(detail: _ShowTool.audit.name).settings(),
        builder: (_) => AdminAuditLogScreen(
          showId: widget.showId,
          showName: _effectiveShowName(),
        ),
      ),
    );
  }

  void _openSuperintendentLayout() {
    Navigator.push(
      context,
      MaterialPageRoute(
        settings: _workspaceLocation(detail: _ShowTool.lineup.name).settings(),
        builder: (_) => SuperintendentLineupScreen(
          showId: widget.showId,
          showName: _effectiveShowName(),
          readOnly: true,
        ),
      ),
    );
  }

  Future<void> _openEntryManagement() async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        settings: _workspaceLocation(detail: _ShowTool.entries.name).settings(),
        builder: (_) => AdminEntryManagementScreen(
          showId: widget.showId,
          showName: _effectiveShowName(),
        ),
      ),
    );
    _refreshOverview();
  }

  void _openShowReports() {
    Navigator.push(
      context,
      MaterialPageRoute(
        settings: _workspaceLocation(
          detail: _ShowTool.breedCounts.name,
        ).settings(),
        builder: (_) => AdminShowReportsScreen(
          showId: widget.showId,
          showName: _effectiveShowName(),
        ),
      ),
    );
  }

  Future<void> _openShowFinances() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        settings: _workspaceLocation(
          detail: _ShowTool.balances.name,
        ).settings(),
        builder: (_) => ShowFinancesScreen(showId: widget.showId),
      ),
    );
    _refreshOverview();
  }

  void _openCoopNumbers() {
    Navigator.push(
      context,
      MaterialPageRoute(
        settings: _workspaceLocation(
          detail: _ShowTool.coopNumbers.name,
        ).settings(),
        builder: (_) => AdminCoopNumbersScreen(
          showId: widget.showId,
          showName: _effectiveShowName(),
        ),
      ),
    );
  }

  void _openPrintPacks({bool controlSheetsOnly = false}) {
    Navigator.push(
      context,
      MaterialPageRoute(
        settings: _workspaceLocation(
          detail:
              (controlSheetsOnly
                      ? _ShowTool.controlSheets
                      : _ShowTool.printPacks)
                  .name,
        ).settings(),
        builder: (_) => AdminPrintPacksScreen(
          showId: widget.showId,
          showName: _effectiveShowName(),
          controlSheetsOnly: controlSheetsOnly,
        ),
      ),
    );
  }

  void _openResultsEntry() {
    Navigator.push(
      context,
      MaterialPageRoute(
        settings: _workspaceLocation(detail: _ShowTool.results.name).settings(),
        builder: (_) => AdminResultsEntryScreen(
          showId: widget.showId,
          showName: _effectiveShowName(),
        ),
      ),
    );
  }

  //  void _openResultsValidation() {
  //    _showPostShowPlaceholder(
  //      title: 'Results Validation',
  //      body:
  //          'This is the next post-show screen to build.\n\nUse it to review missing placements, inconsistent specials, and incomplete class results before publishing.',
  //    );
  //  }

  Future<void> _downloadLockedShowData() async {
    setState(() {
      _saving = true;
      _msg = null;
    });

    try {
      await downloadLockedShowDataExport(
        showId: widget.showId,
        showName: _effectiveShowName(),
      );

      if (!mounted) return;
      setState(() {
        _saving = false;
        _msg = 'Locked show ZIP downloaded.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _msg = 'Download failed: $e';
      });
    }
  }

  void _openShowCloseout() {
    Navigator.of(context).push(
      MaterialPageRoute(
        settings: _workspaceLocation(
          detail: _ShowTool.legacyCloseout.name,
        ).settings(),
        builder: (_) => ShowCloseoutPage(
          showId: widget.showId,
          showName: _effectiveShowName(),
        ),
      ),
    );
  }

  Future<void> _openReportsAndCloseout() async {
    if (!_permissions.canFinalizeShow) return;
    final updated = ShowLayoutScope.isUpdated(context);
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        settings: _workspaceLocation(
          detail: _ShowTool.closeout.name,
        ).settings(),
        builder: (_) => ShowCloseoutV2PreviewPage(
          showId: widget.showId,
          showName: _effectiveShowName(),
          canFinalizeShow: _permissions.canFinalizeShow,
        ),
      ),
    );
    if (mounted && updated) await _load();
  }

  bool get _canOpenCheckin =>
      _isCheckinPortalEnabled &&
      (_permissions.canManageEntries || _permissions.canManageShowSettings);

  Future<void> _openCheckinDashboard() async {
    if (!_canOpenCheckin) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        settings: _workspaceLocation(detail: _ShowTool.checkIn.name).settings(),
        builder: (_) => ShowCheckinDashboardScreen(showId: widget.showId),
      ),
    );
    _refreshOverview();
  }

  Future<void> _openChangeRequests() async {
    if (!_canOpenCheckin) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        settings: _workspaceLocation(
          detail: _ShowTool.changeRequests.name,
        ).settings(),
        builder: (_) => CheckinChangeRequestsScreen(showId: widget.showId),
      ),
    );
    _refreshOverview();
  }

  void _refreshOverview() {
    if (!mounted) return;
    setState(_resetOverviewData);
  }

  Future<void> _configureComparison(ShowComparison comparison) async {
    final saved = await ShowComparisonDialog.open(
      context,
      service: ShowComparisonService(widget.showId),
      comparison: comparison,
    );
    if (saved == true && mounted) setState(() => _showHistory = null);
  }

  void _resetOverviewData() {
    _overviewEntries = null;
    _checkinSummary = null;
    _financeSummary = null;
    _showHistory = null;
  }

  Map<_ShowWorkspaceArea, List<_ShowTool>> _workspaceTools() {
    final permissions = _permissions;
    return {
      _ShowWorkspaceArea.overview: const [],
      _ShowWorkspaceArea.setup: [
        if (permissions.canManageShowSettings) ...[
          _ShowTool.sections,
          _ShowTool.breeds,
          _ShowTool.sanctions,
          _ShowTool.roles,
        ],
        if (permissions.canManageContests) _ShowTool.contests,
        if (permissions.canManageShowSettings) ...[
          _ShowTool.addOns,
          if (_canManageJudgeRecommendations) _ShowTool.judgeRecommendations,
          if (_canConfigureBestOpposite) _ShowTool.waves,
          if (_canManageCheckinSettings) _ShowTool.checkInSettings,
        ],
      ],
      if (permissions.canManageShow)
        _ShowWorkspaceArea.entries: [
          if (_canOpenCheckin) ...[_ShowTool.checkIn, _ShowTool.changeRequests],
          if (permissions.canManageEntries) _ShowTool.entries,
          _ShowTool.breedCounts,
          if (permissions.canManageEntries) _ShowTool.coopNumbers,
          _ShowTool.printPacks,
        ],
      if (permissions.canManageShow ||
          permissions.canEnterResults ||
          permissions.canManageJudges ||
          _canOpenManageContests)
        _ShowWorkspaceArea.judging: [
          if (permissions.canManageJudges) _ShowTool.judges,
          if (permissions.canManageShowSettings) _ShowTool.lineup,
          if (permissions.canManageShow) _ShowTool.controlSheets,
          if (permissions.canEnterResults) _ShowTool.results,
          if (_canOpenManageContests) _ShowTool.manageContests,
          if (permissions.canManageShowSettings) _ShowTool.audit,
        ],
      if (permissions.canManageEntries || permissions.canManageShowSettings)
        _ShowWorkspaceArea.finances: [
          _ShowTool.balances,
          if (permissions.canManageShowSettings) ...[
            _ShowTool.fees,
            _ShowTool.paybacks,
          ],
        ],
      if (permissions.canFinalizeShow)
        _ShowWorkspaceArea.reports: [_ShowTool.closeout],
    };
  }

  Widget _buildWorkspaceBody({
    required _ShowWorkspaceArea? selected,
    required Iterable<_ShowWorkspaceArea> areas,
    required Widget child,
    Widget? footer,
  }) {
    final setup = selected == _ShowWorkspaceArea.setup;
    final desktopOverview =
        selected == _ShowWorkspaceArea.overview &&
        MediaQuery.sizeOf(context).width >= 600;
    final scroll = SingleChildScrollView(
      key: selected == null
          ? null
          : ValueKey((selected, setup ? _setupSection : null)),
      padding: EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.lg,
        AppSpacing.lg,
        // Leave room to scroll the last chart above the assistant launcher.
        desktopOverview ? 96 : AppSpacing.lg,
      ),
      child: selected == null
          ? child
          : Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 960),
                child: child,
              ),
            ),
    );
    if (selected == null) return scroll;
    return Column(
      children: [
        ShowSectionTabs(
          key: const ValueKey('show-workspace-tabs'),
          labels: {for (final area in areas) area: area.label},
          selected: selected,
          onSelected: _saving ? null : _selectWorkspaceArea,
        ),
        Expanded(child: scroll),
        if (footer != null) footer,
      ],
    );
  }

  Widget _buildWorkspaceOverview(
    Map<_ShowWorkspaceArea, List<_ShowTool>> available,
  ) {
    final now = DateTime.now();
    final today = DateUtils.dateOnly(now);
    final finalDate = _endDate ?? _startDate;
    final showEnded = finalDate != null && today.isAfter(finalDate);
    final showStarted = _startDate != null && !today.isBefore(_startDate!);
    final showDate = _startDate == null
        ? 'Show date to be set'
        : MaterialLocalizations.of(context).formatFullDate(_startDate!);
    return FutureBuilder<Map<String, dynamic>>(
      future: _canOpenCheckin
          ? (_checkinSummary ??= loadShowCheckinDashboard(widget.showId))
          : null,
      builder: (context, snapshot) {
        final data = snapshot.data;
        final pending = (data?['pending_change_requests'] as num?)?.toInt();
        final (actionTitle, actionIcon, VoidCallback onAction) = switch ((
          _isReadOnly,
          _published,
          pending ?? 0,
          showEnded,
          showStarted,
        )) {
          (true, _, _, _, _)
              when available.containsKey(_ShowWorkspaceArea.reports) =>
            (
              'Open Reports & Closeout',
              Icons.archive_outlined,
              _openReportsAndCloseout,
            ),
          (false, false, _, _, _) when _permissions.canManageShowSettings => (
            'Continue show setup',
            Icons.tune,
            () => _selectWorkspaceArea(_ShowWorkspaceArea.setup),
          ),
          (false, _, > 0, _, _) => (
            'Review change requests',
            Icons.playlist_add_check,
            _openChangeRequests,
          ),
          (_, _, _, true, _) when _permissions.canEnterResults => (
            'Open Results Entry',
            Icons.fact_check_outlined,
            _openResultsEntry,
          ),
          (_, _, _, true, _)
              when available.containsKey(_ShowWorkspaceArea.reports) =>
            (
              'Open Reports & Closeout',
              Icons.archive_outlined,
              _openReportsAndCloseout,
            ),
          (_, _, _, _, true) when _canOpenCheckin => (
            'Open Check-In Dashboard',
            Icons.how_to_reg,
            _openCheckinDashboard,
          ),
          (_, _, _, _, true)
              when available.containsKey(_ShowWorkspaceArea.judging) =>
            (
              'Open judging tools',
              Icons.gavel,
              () => _selectWorkspaceArea(_ShowWorkspaceArea.judging),
            ),
          _ => (
            'Open entry tools',
            Icons.list_alt,
            () => _selectWorkspaceArea(_ShowWorkspaceArea.entries),
          ),
        };

        final checkin = _canOpenCheckin
            ? ShowOverviewCheckin(
                snapshot: snapshot,
                onRetry: () => setState(() => _checkinSummary = null),
                onOpenCheckin: _saving ? null : _openCheckinDashboard,
              )
            : null;
        final financeSummary =
            available.containsKey(_ShowWorkspaceArea.finances)
            ? (_financeSummary ??= ShowFinancesService(
                supabase,
              ).loadSummary(widget.showId))
            : null;
        final finances = financeSummary != null
            ? FutureBuilder<List<Map<String, dynamic>>>(
                future: financeSummary,
                builder: (context, summary) => ShowOverviewFinances(
                  snapshot: summary,
                  onRetry: () => setState(() => _financeSummary = null),
                  onOpenFinances: _saving ? null : _openShowFinances,
                ),
              )
            : null;
        final entries = _permissions.canManageEntries
            ? (_overviewEntries ??= ShowOverviewEntryData.load(widget.showId))
            : null;
        final showStartDate = _startDate;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.lg),
              child: Material(
                color: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppRadius.lg),
                  side: const BorderSide(color: AppColors.header, width: 2),
                ),
                child: AppTheme.surfaceTextScope(
                  context,
                  child: Padding(
                    padding: const EdgeInsets.all(AppSpacing.xl),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _buildStatusBadges(updated: true),
                        const SizedBox(height: AppSpacing.md),
                        Text(
                          _effectiveShowName(),
                          style: Theme.of(context).textTheme.headlineSmall
                              ?.copyWith(
                                color: AppColors.text,
                                fontWeight: FontWeight.w800,
                              ),
                        ),
                        const SizedBox(height: AppSpacing.sm),
                        Wrap(
                          spacing: AppSpacing.lg,
                          runSpacing: AppSpacing.sm,
                          children: [
                            _overviewDetail(Icons.event_outlined, showDate),
                            if (_location.text.trim().isNotEmpty)
                              _overviewDetail(
                                Icons.place_outlined,
                                _location.text.trim(),
                              ),
                            if (_entryOpenAt?.isAfter(now) == true)
                              _overviewDetail(
                                Icons.schedule,
                                'Entries open ${_fmtDateTime(_entryOpenAt)}',
                              )
                            else if (_entryCloseAt != null)
                              _overviewDetail(
                                Icons.schedule,
                                '${now.isBefore(_entryCloseAt!) ? 'Entries close' : 'Entries closed'} ${_fmtDateTime(_entryCloseAt)}',
                              ),
                          ],
                        ),
                        const SizedBox(height: AppSpacing.lg),
                        FilledButton.icon(
                          onPressed: _saving ? null : onAction,
                          icon: Icon(actionIcon),
                          label: Text(actionTitle),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            if (entries != null)
              FutureBuilder<ShowOverviewEntryData>(
                future: entries,
                builder: (context, snapshot) => ShowOverviewEntries(
                  snapshot: snapshot,
                  onRetry: () => setState(() => _overviewEntries = null),
                  onOpenEntries: _saving ? null : _openEntryManagement,
                ),
              ),
            if ((checkin ?? finances) case final first?) ...[
              if (entries != null) const SizedBox(height: AppSpacing.lg),
              ShowOverviewCardPair(
                first: first,
                second: checkin == null ? null : finances,
              ),
            ],
            if (entries != null && showStartDate != null)
              FutureBuilder<ShowOverviewEntryData>(
                future: entries,
                builder: (context, currentSnapshot) {
                  final current = currentSnapshot.data;
                  if (current == null) return const SizedBox.shrink();
                  return Padding(
                    padding: const EdgeInsets.only(top: AppSpacing.lg),
                    child: FutureBuilder<ShowComparison>(
                      future: _showHistory ??= ShowComparisonService(
                        widget.showId,
                      ).load(),
                      builder: (context, history) => ShowOverviewComparison(
                        snapshot: history,
                        current: current,
                        currentDate: showStartDate,
                        entriesOpen:
                            !showEnded &&
                            (_entryOpenAt?.isAfter(now) != true) &&
                            (_entryCloseAt?.isAfter(now) == true),
                        onRetry: () => setState(() => _showHistory = null),
                        currentFinances: financeSummary,
                        onRetryFinances: () =>
                            setState(() => _financeSummary = null),
                        onConfigure:
                            _permissions.canManageShowSettings &&
                                !_permissions.isReadOnlySupportMode &&
                                !_saving
                            ? _configureComparison
                            : null,
                      ),
                    ),
                  );
                },
              ),
          ],
        );
      },
    );
  }

  void _selectWorkspaceArea(_ShowWorkspaceArea area) {
    if (_workspaceArea == area && _setupSection == null) return;
    setState(() {
      _workspaceArea = area;
      _setupSection = null;
      if (area == _ShowWorkspaceArea.overview) _resetOverviewData();
    });
    _rememberWorkspace();
  }

  void _closeSetupSection() {
    if (_saving) return;
    setState(() => _setupSection = null);
    _rememberWorkspace();
  }

  RefreshLocation _workspaceLocation({String? detail}) => RefreshLocation(
    RefreshPage.showSettings,
    showId: widget.showId,
    section: _workspaceArea.name,
    detail:
        detail ??
        (_setupSection == null ? null : 'setup-${_setupSection!.name}'),
  );

  void _rememberWorkspace() {
    PageRefreshScope.maybeOf(
      context,
    )?.updateLocation(context, _workspaceLocation());
  }

  void _restoreWorkspaceTool(
    Map<_ShowWorkspaceArea, List<_ShowTool>> available,
  ) {
    if (_restoredWorkspace ||
        widget.restore == null ||
        _loading ||
        _loadingPermissions) {
      return;
    }
    _restoredWorkspace = true;
    final tool = _ShowTool.values.asNameMap()[widget.restore?.detail];
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      _rememberWorkspace();
      if ((_savedSetup == null && !_permissions.contestsOnly) ||
          tool == null ||
          !available.values.any((tools) => tools.contains(tool))) {
        return;
      }
      final VoidCallback? open = switch (tool) {
        _ShowTool.sanctions => _openSanctions,
        _ShowTool.sections => _openSections,
        _ShowTool.fees => _openFees,
        _ShowTool.breeds => _openBreedSettings,
        _ShowTool.entries => _openEntryManagement,
        _ShowTool.breedCounts => _openShowReports,
        _ShowTool.balances => _openShowFinances,
        _ShowTool.coopNumbers => _openCoopNumbers,
        _ShowTool.printPacks => _openPrintPacks,
        _ShowTool.controlSheets => () => _openPrintPacks(
          controlSheetsOnly: true,
        ),
        _ShowTool.results => _openResultsEntry,
        _ShowTool.manageContests => _openManageContests,
        _ShowTool.closeout => _openReportsAndCloseout,
        _ShowTool.checkIn => _openCheckinDashboard,
        _ShowTool.changeRequests => _openChangeRequests,
        _ShowTool.audit => _openAuditLogTable,
        _ShowTool.lineup => _openSuperintendentLayout,
        _ShowTool.contests => () => _openAddonSettings(
          'contest',
          _ShowTool.contests,
        ),
        _ShowTool.addOns => () => _openAddonSettings('extra', _ShowTool.addOns),
        _ShowTool.judgeRecommendations => _openJudgeRecommendations,
        _ => null,
      };
      open?.call();
    });
  }

  Widget _buildSetupActions(List<Widget> tools) => _buildWorkspaceTools([
    for (final section in _ShowSetupSection.values)
      if (_permissions.canManageShowSettings ||
          section == _ShowSetupSection.details ||
          section == _ShowSetupSection.staffPins)
        _buildSettingsActionTile(
          icon: section.icon,
          title: section.label,
          subtitle: section.subtitle,
          onTap: _saving
              ? null
              : () {
                  setState(() => _setupSection = section);
                  _rememberWorkspace();
                },
        ),
    ...tools,
  ]);

  Map<_ShowTool, Widget> _buildTools({required bool updated}) => {
    _ShowTool.judges: _buildSettingsActionTile(
      icon: Icons.gavel,
      title: 'Judges',
      subtitle: 'Select judges available for staff assignment',
      onTap: (_saving || !_permissions.canManageJudges)
          ? null
          : () async {
              final changed = await ShowJudgesDialog.open(
                context,
                showId: widget.showId,
                showName: _showNameForTitle,
              );
              if (changed == true && mounted) {
                setState(() => _msg = 'Judges updated.');
              }
            },
    ),
    _ShowTool.balances: _buildSettingsActionTile(
      icon: Icons.account_balance_wallet_outlined,
      title: updated ? 'Balances & Payment History' : 'Show Finances',
      subtitle: 'Balances, payment history, external payments and credits',
      onTap: _saving ? null : _openShowFinances,
    ),
    _ShowTool.entries: _buildSettingsActionTile(
      icon: Icons.edit_note,
      title: 'Entry Management',
      subtitle: 'Search, edit, scratch, move class, add notes',
      onTap: _saving ? null : _openEntryManagement,
    ),
    _ShowTool.breedCounts: _buildSettingsActionTile(
      icon: Icons.bar_chart,
      title: 'Breed Counts',
      subtitle: 'Totals by breed/show',
      onTap: _saving ? null : _openShowReports,
    ),
    _ShowTool.coopNumbers: _buildSettingsActionTile(
      icon: Icons.grid_on,
      title: 'Coop Numbers',
      subtitle: 'Generate, review, and manually edit coop assignments',
      onTap: _saving ? null : _openCoopNumbers,
    ),
    _ShowTool.printPacks: _buildSettingsActionTile(
      icon: Icons.print,
      title: 'Print Packs',
      subtitle: 'Check-In Sheets, Control Sheets, Coop Tags, Comment Cards',
      onTap: _saving ? null : _openPrintPacks,
    ),
    _ShowTool.checkIn: _buildSettingsActionTile(
      icon: Icons.fact_check_outlined,
      title: 'Check-In Dashboard',
      subtitle: 'Live check-in progress, balances, and exhibitor activity',
      onTap: _saving ? null : _openCheckinDashboard,
    ),
    _ShowTool.results: _buildSettingsActionTile(
      icon: Icons.fact_check,
      title: 'Results Entry',
      subtitle: 'Enter placements, DQs, and specials by class',
      onTap: _saving ? null : _openResultsEntry,
    ),
    _ShowTool.manageContests: _buildSettingsActionTile(
      icon: Icons.emoji_events_outlined,
      title: 'Manage Contests',
      subtitle:
          'Review registrations, check in exhibitors, and record contest results',
      onTap: _saving ? null : _openManageContests,
    ),
    _ShowTool.legacyCloseout: _buildSettingsActionTile(
      icon: Icons.archive,
      title: 'Close Show/Reports',
      subtitle: 'Finalize, send reports, and lock/download copy',
      onTap: _saving ? null : _openShowCloseout,
    ),
    _ShowTool.closeout: _buildSettingsActionTile(
      icon: Icons.archive_outlined,
      title: updated ? 'Open Reports & Closeout' : 'Close Show/Reports V2',
      subtitle: 'Finalize, send reports, and lock/download a copy',
      onTap: _saving ? null : _openReportsAndCloseout,
    ),
    _ShowTool.lock: _buildSettingsActionTile(
      icon: _isLocked ? Icons.lock_open : Icons.lock,
      title: _isLocked ? 'Unlock Show' : 'Lock Show',
      subtitle: _isFinalized
          ? 'Finalized shows cannot be unlocked.'
          : _isLocked
          ? 'Allow setup changes again if corrections are needed'
          : 'Prevent further setup changes before closeout',
      onTap: (_saving || _isFinalized) ? null : _toggleShowLock,
    ),
    _ShowTool.export: _buildSettingsActionTile(
      icon: Icons.download_for_offline,
      title: 'Download Locked Show Data',
      subtitle:
          'Download a ZIP backup of this show’s entries, results, settings, and reports',
      onTap: _saving ? null : _downloadLockedShowData,
    ),
    _ShowTool.breeds: _buildSettingsActionTile(
      icon: Icons.pets,
      title: 'Breed Settings',
      subtitle: 'Manage allowed breeds and varieties for this show',
      onTap: _saving ? null : _openBreedSettings,
    ),
    _ShowTool.sections: _buildSettingsActionTile(
      icon: Icons.view_module,
      title: updated ? 'Show Sections' : 'Modify Number of Shows',
      subtitle:
          'Open and Youth sections, breed scope, and national designation',
      onTap: _saving ? null : _openSections,
    ),
    _ShowTool.sanctions: _buildSettingsActionTile(
      icon: Icons.confirmation_number,
      title: 'Sanction Numbers',
      subtitle: 'Add or edit ARBA and breed/club sanction numbers',
      onTap: _saving ? null : _openSanctions,
    ),
    _ShowTool.fees: Builder(
      builder: (context) => FutureBuilder<ShowFeesSetup>(
        future: _feesSetup ??= ShowFeesSetupService.load(widget.showId),
        builder: (context, snapshot) {
          final setup = snapshot.connectionState == ConnectionState.done
              ? snapshot.data
              : null;
          return _buildSettingsActionTile(
            icon: Icons.attach_money,
            title: updated ? 'Fees & Payment Setup' : 'Show Fees & Payments',
            subtitle:
                setup?.status.label ??
                (snapshot.hasError
                    ? 'Unable to check setup.'
                    : 'Checking setup…'),
            onTap: _saving ? null : _openFees,
            complete: setup?.status == ShowFeesSetupStatus.complete,
            details: setup?.details ?? const [],
          );
        },
      ),
    ),
    _ShowTool.waves: _buildSettingsActionTile(
      icon: Icons.schedule,
      title: 'Wave Schedule',
      subtitle:
          'Assign breeds to waves and schedule check-in, showing, check-out, and emails',
      onTap: (_saving || _isReadOnly)
          ? null
          : () async {
              await ShowWaveScheduleDialog.open(
                context,
                showId: widget.showId,
                showName: _effectiveShowName(),
              );
              if (mounted) await _load();
            },
    ),
    _ShowTool.contests: _buildSettingsActionTile(
      icon: Icons.emoji_events_outlined,
      title: 'Contest Settings',
      subtitle:
          'Enable contests, set entry fees, and choose registration fields',
      onTap: (_saving || _isReadOnly)
          ? null
          : () => _openAddonSettings('contest', _ShowTool.contests),
    ),
    _ShowTool.addOns: _buildSettingsActionTile(
      icon: Icons.confirmation_number_outlined,
      title: 'Show Add-Ons',
      subtitle:
          'Offer extra coops, parking passes, banquet tickets, tours, and custom items',
      onTap: (_saving || _isReadOnly)
          ? null
          : () => _openAddonSettings('extra', _ShowTool.addOns),
    ),
    _ShowTool.judgeRecommendations: _buildSettingsActionTile(
      icon: Icons.how_to_vote_outlined,
      title: 'Judge Recommendations',
      subtitle: 'Ask at checkout and view or export responses',
      onTap: _saving ? null : _openJudgeRecommendations,
    ),
    _ShowTool.checkInSettings: _buildSettingsActionTile(
      icon: Icons.qr_code_2,
      title: 'Check-In Settings',
      subtitle:
          'Portal availability, QR code, confirmations, and entry-change permissions',
      onTap: (_saving || _isReadOnly) ? null : _openCheckinSettings,
    ),
    _ShowTool.paybacks: _buildSettingsActionTile(
      icon: Icons.payments_outlined,
      title: 'Payback Settings',
      subtitle:
          'Enter class payback schedules and special money by show letter',
      onTap: (_saving || _isReadOnly) ? null : _openPaybacks,
    ),
    _ShowTool.lineup: _buildSettingsActionTile(
      icon: Icons.visibility_outlined,
      title: updated ? 'Superintendent Lineup' : 'View Superintendent Layout',
      subtitle:
          'View the judging line-up for this show; superintendent changes are disabled',
      onTap: _openSuperintendentLayout,
    ),
    _ShowTool.roles: _buildSettingsActionTile(
      icon: Icons.manage_accounts,
      title: 'Role Assignments',
      subtitle: 'Assign Show Superintendent, and Other Staff Roles',
      onTap: _saving ? null : _openRoleAssignments,
    ),
    _ShowTool.audit: _buildSettingsActionTile(
      icon: Icons.history,
      title: updated ? 'Judging Activity' : 'Audit Log Table',
      subtitle: 'Review QR overrides and writer activity for this show',
      onTap: _saving ? null : _openAuditLogTable,
    ),
    _ShowTool.controlSheets: _buildSettingsActionTile(
      icon: Icons.description_outlined,
      title: 'Control Sheets',
      subtitle: 'Print judging control sheets in table and breed order',
      onTap: _saving ? null : () => _openPrintPacks(controlSheetsOnly: true),
    ),
    _ShowTool.changeRequests: _buildSettingsActionTile(
      icon: Icons.playlist_add_check,
      title: 'Check-In Change Requests',
      subtitle: 'Review exhibitor corrections and requests',
      onTap: _saving ? null : _openChangeRequests,
    ),
  };

  Widget _buildSectionCard({
    required String title,
    String? subtitle,
    required List<Widget> children,
    Color backgroundColor = Colors.white,
  }) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(18),
        boxShadow: [
          BoxShadow(color: Colors.black.withValues(alpha: .05), blurRadius: 12),
        ],
      ),
      child: AppTheme.surfaceTextScope(
        context,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: Theme.of(
                context,
              ).textTheme.titleMedium?.copyWith(color: AppColors.text),
            ),
            if (subtitle != null) ...[
              const SizedBox(height: 4),
              Text(
                subtitle,
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: AppColors.muted),
              ),
            ],
            const SizedBox(height: 12),
            ...children,
          ],
        ),
      ),
    );
  }

  Widget _buildCollapsibleSectionCard({
    required String title,
    required List<Widget> children,
    String? instructions,
    List<String> summary = const [],
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: RMCard(
      padding: EdgeInsets.zero,
      child: ExpansionTile(
        key: ValueKey(title),
        initiallyExpanded: _expandedSetupCards.contains(title),
        onExpansionChanged: (expanded) => setState(() {
          if (expanded) {
            _expandedSetupCards.add(title);
          } else {
            _expandedSetupCards.remove(title);
          }
        }),
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
        subtitle: summary.isEmpty || _expandedSetupCards.contains(title)
            ? null
            : Text(
                summary.join('\n'),
                style: const TextStyle(color: AppColors.muted),
              ),
        textColor: AppColors.text,
        collapsedTextColor: AppColors.text,
        iconColor: AppColors.secondaryButton,
        collapsedIconColor: AppColors.secondaryButton,
        shape: const Border(),
        collapsedShape: const Border(),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        children: [
          if (instructions != null) ...[
            Text(instructions, style: const TextStyle(color: AppColors.muted)),
            const SizedBox(height: 8),
          ],
          ...children,
        ],
      ),
    ),
  );

  Widget _buildSettingsActionTile({
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback? onTap,
    bool complete = false,
    List<String> details = const [],
  }) {
    final leadingIcon = complete ? Icons.check_circle : icon;
    final subtitleText = Text(
      subtitle,
      style: complete
          ? const TextStyle(
              color: AppColors.success,
              fontWeight: FontWeight.w700,
            )
          : null,
    );
    final subtitleContent = details.isEmpty
        ? subtitleText
        : Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              subtitleText,
              const SizedBox(height: AppSpacing.xs),
              for (final detail in details)
                Text(detail, style: const TextStyle(color: AppColors.muted)),
            ],
          );
    if (!widget.demoMode && ShowLayoutScope.isUpdated(context)) {
      return RMCard(
        padding: EdgeInsets.zero,
        child: ListTile(
          enabled: onTap != null,
          onTap: onTap,
          leading: IconTheme.merge(
            data: IconThemeData(color: complete ? AppColors.success : null),
            child: ShowNavigationIcon(
              icon: leadingIcon,
              accent: complete ? AppColors.successBg : _workspaceArea.accent,
            ),
          ),
          title: Text(
            title,
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          subtitle: subtitleContent,
          trailing: const Icon(Icons.chevron_right),
        ),
      );
    }
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.black.withValues(alpha: .05)),
      ),
      child: ListTile(
        leading: Icon(leadingIcon, color: complete ? AppColors.success : null),
        title: Text(title),
        subtitle: subtitleContent,
        trailing: const Icon(Icons.chevron_right),
        onTap: onTap,
      ),
    );
  }

  Widget _buildWorkspaceTools(List<Widget> tools) => LayoutBuilder(
    builder: (context, constraints) {
      const gap = AppSpacing.md;
      final cardWidth = constraints.maxWidth >= 640
          ? (constraints.maxWidth - gap) / 2
          : constraints.maxWidth;
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: [
          for (final tool in tools) SizedBox(width: cardWidth, child: tool),
        ],
      );
    },
  );

  Widget _buildSaveButton() => FilledButton(
    style: FilledButton.styleFrom(
      backgroundColor: AppColors.primaryButton,
      foregroundColor: AppColors.primaryButtonText,
      padding: const EdgeInsets.symmetric(vertical: 16),
    ),
    onPressed: (_saving || _isReadOnly) ? null : _save,
    child: Text(
      _saving
          ? 'Saving…'
          : _isReadOnly
          ? 'View Only'
          : 'Save Changes',
    ),
  );

  Widget _statusBadge({
    required String text,
    required IconData icon,
    required Color color,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: .10),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: .30)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 6),
          Text(
            text,
            style: TextStyle(color: color, fontWeight: FontWeight.w700),
          ),
        ],
      ),
    );
  }

  Widget _overviewDetail(IconData icon, String label) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(icon, size: 18, color: AppColors.secondaryButton),
      const SizedBox(width: AppSpacing.xs),
      Flexible(
        child: Text(label, style: const TextStyle(color: AppColors.text)),
      ),
    ],
  );

  Widget _buildStatusBanner() {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.black.withValues(alpha: .05)),
      ),
      child: _buildStatusBadges(updated: false),
    );
  }

  Widget _buildStatusBadges({required bool updated}) => Wrap(
    spacing: 10,
    runSpacing: 10,
    children: [
      _statusBadge(
        text: _published ? 'Published' : 'Draft',
        icon: _published ? Icons.public : Icons.edit_note,
        color: updated
            ? (_published ? AppColors.success : AppColors.muted)
            : (_published ? Colors.green : Colors.grey),
      ),
      if (_isFinalized)
        _statusBadge(
          text: 'Finalized',
          icon: Icons.verified,
          color: updated ? AppColors.success : Colors.green,
        )
      else if (_isLocked)
        _statusBadge(
          text: 'Locked',
          icon: Icons.lock,
          color: updated ? AppColors.warning : Colors.orange,
        ),
    ],
  );

  bool _stripeReadyForPayments() {
    if (_stripeStatus == null) return true;

    final status = (_stripeStatus?['status'] ?? '')
        .toString()
        .toLowerCase()
        .trim();
    if (status == 'not_connected' || status.isEmpty) return true;

    final chargesEnabled = _stripeStatus?['charges_enabled'] == true;
    final payoutsEnabled = _stripeStatus?['payouts_enabled'] == true;
    final detailsSubmitted = _stripeStatus?['details_submitted'] == true;
    final cardPaymentsActive = _stripeStatus?['card_payments_active'] == true;
    final disabledReason = (_stripeStatus?['disabled_reason'] ?? '')
        .toString()
        .trim();

    return status == 'ready' &&
        chargesEnabled &&
        payoutsEnabled &&
        detailsSubmitted &&
        cardPaymentsActive &&
        disabledReason.isEmpty;
  }

  Widget _buildStripeAdminWarningBanner() {
    if (_loadingStripeStatus) {
      return Container(
        width: double.infinity,
        margin: const EdgeInsets.only(bottom: 16),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: Colors.black.withValues(alpha: .05)),
        ),
        child: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Checking Stripe account status…',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
            SizedBox(height: 8),
            LinearProgressIndicator(),
          ],
        ),
      );
    }

    if (_stripeStatus == null || _stripeReadyForPayments()) {
      return const SizedBox.shrink();
    }

    final status = (_stripeStatus?['status'] ?? 'not_connected').toString();
    final showPaymentAccount =
        _stripeStatus?['show_payment_account'] as Map<String, dynamic>?;
    final connectedAccountId =
        (showPaymentAccount?['provider_account_id'] ??
                showPaymentAccount?['stripe_account_id'] ??
                '')
            .toString()
            .trim();

    if (connectedAccountId.isEmpty || status == 'not_connected') {
      return const SizedBox.shrink();
    }

    final chargesEnabled = _stripeStatus?['charges_enabled'] == true;
    final payoutsEnabled = _stripeStatus?['payouts_enabled'] == true;
    final detailsSubmitted = _stripeStatus?['details_submitted'] == true;
    final cardPaymentsActive = _stripeStatus?['card_payments_active'] == true;
    final disabledReason = (_stripeStatus?['disabled_reason'] ?? '')
        .toString()
        .trim();

    final requirements =
        (_stripeStatus?['requirements'] as Map<String, dynamic>?) ?? {};
    final currentlyDue =
        (requirements['currently_due'] as List?)?.cast<dynamic>() ?? const [];
    final pastDue =
        (requirements['past_due'] as List?)?.cast<dynamic>() ?? const [];
    final pendingVerification =
        (requirements['pending_verification'] as List?)?.cast<dynamic>() ??
        const [];

    final issues = <String>[];
    if (!chargesEnabled) issues.add('charges are not enabled');
    if (!payoutsEnabled) issues.add('payouts are not enabled');
    if (!detailsSubmitted) issues.add('details are incomplete');
    if (!cardPaymentsActive) issues.add('card payments are not active');
    if (disabledReason.isNotEmpty) issues.add(disabledReason);
    if (currentlyDue.isNotEmpty) {
      issues.add(
        '${currentlyDue.length} Stripe requirement${currentlyDue.length == 1 ? '' : 's'} currently due',
      );
    }
    if (pastDue.isNotEmpty) {
      issues.add(
        '${pastDue.length} Stripe requirement${pastDue.length == 1 ? '' : 's'} past due',
      );
    }
    if (pendingVerification.isNotEmpty) {
      issues.add(
        '${pendingVerification.length} Stripe item${pendingVerification.length == 1 ? '' : 's'} pending verification',
      );
    }

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.orange.withValues(alpha: .10),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.orange.withValues(alpha: .35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(Icons.warning_amber_rounded, color: Color(0xFFFFC928)),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Stripe account needs attention',
                      style: TextStyle(
                        color: const Color(0xFFFFC928),
                        fontWeight: FontWeight.w800,
                        fontSize: 15,
                      ),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'Online payments may not work for exhibitors until this is resolved. Open Show Fees & Payments, continue Stripe setup if needed, then refresh the status.',
                      style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (issues.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              'Current issue${issues.length == 1 ? '' : 's'}: ${issues.join(', ')}.',
              style: const TextStyle(color: Colors.white, fontSize: 13),
            ),
          ],
          const SizedBox(height: 12),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              FilledButton.icon(
                onPressed: (_saving || _isReadOnly) ? null : _openFees,
                icon: const Icon(Icons.attach_money),
                label: const Text('Open Show Fees & Payments'),
              ),
              OutlinedButton.icon(
                onPressed: (_saving || _isReadOnly || _loadingStripeStatus)
                    ? null
                    : _refreshStripeStatusFromBanner,
                icon: const Icon(Icons.refresh),
                label: const Text('Refresh Stripe Status'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.white,
                  side: const BorderSide(color: Colors.white70),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_permissions.contestsOnly) {
      if (_loading || _msg != null) {
        return Scaffold(
          appBar: AppBar(title: const Text('Contest Settings')),
          body: Center(
            child: _loading
                ? const CircularProgressIndicator()
                : TextButton(onPressed: _initialize, child: Text(_msg!)),
          ),
        );
      }
      _restoreWorkspaceTool({
        _ShowWorkspaceArea.setup: [_ShowTool.contests],
        if (_canOpenManageContests)
          _ShowWorkspaceArea.judging: [_ShowTool.manageContests],
      });
      final tools = _buildTools(updated: false);
      return RingMasterPageShell(
        title: _showNameForTitle,
        showBackButton: true,
        useScrollView: true,
        body: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_canOpenManageContests)
                _buildSectionCard(
                  title: 'Post-Show Operations',
                  children: [tools[_ShowTool.manageContests]!],
                ),
              _buildSectionCard(
                title: 'Show Settings',
                children: [tools[_ShowTool.contests]!],
              ),
            ],
          ),
        ),
      );
    }
    final updated = !widget.demoMode && ShowLayoutScope.isUpdated(context);
    final available = _workspaceTools();
    _restoreWorkspaceTool(available);
    final selected = available.containsKey(_workspaceArea)
        ? _workspaceArea
        : _ShowWorkspaceArea.overview;
    final showingSetup = !updated || selected == _ShowWorkspaceArea.setup;
    final setupDetail = updated && showingSetup ? _setupSection : null;
    bool showingSetupSection(_ShowSetupSection section) =>
        showingSetup && (!updated || setupDetail == section);
    final workspaceLabel = setupDetail?.label ?? selected.label;
    final pageTitle = updated
        ? '$_showNameForTitle · $workspaceLabel'
        : 'Show Settings — $_showNameForTitle';
    final tools = _buildTools(updated: updated);
    ShowAssistantController.instance.register(
      context,
      updated ? 'Show Workspace · $workspaceLabel' : pageTitle,
      widget.showId,
    );
    final canManageShow = _permissions.canManageShow;
    final canManageShowSettings = _permissions.canManageShowSettings;
    final showSetupSave =
        updated &&
        showingSetup &&
        canManageShowSettings &&
        !_isReadOnly &&
        _savedSetup != null &&
        !mapEquals(_savedSetup, _setupValues());
    final canManageEntries = _permissions.canManageEntries;
    final canEnterResults = _permissions.canEnterResults;
    final canFinalizeShow = _permissions.canFinalizeShow;

    final page = Scaffold(
      appBar: AppBar(
        toolbarHeight: 70,
        titleSpacing: 0,
        leading: setupDetail == null
            ? null
            : IconButton(
                tooltip: 'Back to Setup',
                icon: const BackButtonIcon(),
                onPressed: _saving ? null : _closeSetupSection,
              ),
        title: Row(
          children: [
            const SizedBox(width: 12),
            if (!updated || MediaQuery.sizeOf(context).width >= 600) ...[
              Image.asset(
                'assets/images/RingMaster_One_Show_Transparent.png',
                excludeFromSemantics: true,
                height: 42,
              ),
              const SizedBox(width: 12),
            ],
            Expanded(
              child: Text(
                pageTitle,
                style: const TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: 18,
                ),
                maxLines: 2,
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: updated ? 'Exhibitor home' : 'Home',
            icon: const Icon(Icons.home_outlined),
            onPressed: _saving
                ? null
                : () {
                    Navigator.of(context).pushAndRemoveUntil(
                      MaterialPageRoute(
                        settings: const RefreshLocation(
                          RefreshPage.home,
                        ).settings(),
                        builder: (_) => const ShowListScreen(),
                      ),
                      (route) => false,
                    );
                  },
          ),
          IconButton(
            tooltip: 'Reload',
            icon: const Icon(Icons.refresh),
            onPressed: _saving ? null : _initialize,
          ),
          IconButton(
            tooltip: 'Report an issue',
            icon: const Icon(Icons.help_outline),
            onPressed: () => showDialog<void>(
              context: context,
              builder: (_) => HelpReportDialog(
                pageTitle: pageTitle,
                pageRoute: ModalRoute.of(context)?.settings.name,
                showId: widget.showId,
              ),
            ),
          ),
        ],
      ),
      body: Container(
        decoration: const BoxDecoration(gradient: AppGradients.page),
        child: (_loading || _loadingPermissions)
            ? const Center(
                child: CircularProgressIndicator(color: Colors.white),
              )
            : !canManageShow
            ? const Center(
                child: Text(
                  'You do not have permission to manage this show.',
                  style: TextStyle(color: Colors.white),
                ),
              )
            : SafeArea(
                child: Container(
                  margin: const EdgeInsets.only(top: 8),
                  decoration: const BoxDecoration(
                    color: AppColors.bg,
                    borderRadius: BorderRadius.vertical(
                      top: Radius.circular(24),
                    ),
                  ),
                  child: _buildWorkspaceBody(
                    selected: updated ? selected : null,
                    areas: available.keys,
                    footer: showSetupSave
                        ? Material(
                            color: AppColors.pageBackgroundDeep,
                            child: Padding(
                              padding: const EdgeInsets.all(AppSpacing.md),
                              child: Center(
                                heightFactor: 1,
                                child: ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    maxWidth: 960,
                                  ),
                                  child: SizedBox(
                                    width: double.infinity,
                                    child: _buildSaveButton(),
                                  ),
                                ),
                              ),
                            ),
                          )
                        : null,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const RMTimezoneNoticeBanner(),
                        if (!updated) _buildStatusBanner(),
                        if (canManageShowSettings &&
                            (!updated ||
                                selected == _ShowWorkspaceArea.overview ||
                                selected == _ShowWorkspaceArea.finances))
                          _buildStripeAdminWarningBanner(),
                        if (AppSession.supportReadOnly)
                          Container(
                            width: double.infinity,
                            margin: const EdgeInsets.only(bottom: 16),
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: Colors.amber.shade100,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: Colors.amber.shade300),
                            ),
                            child: const Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Icon(Icons.support_agent, size: 18),
                                SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    'Support Mode — You are managing this show as an admin while viewing another user.',
                                    style: TextStyle(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        if (_isReadOnly)
                          Container(
                            width: double.infinity,
                            margin: const EdgeInsets.only(bottom: 16),
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: Colors.amber.shade100,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: Colors.amber.shade300),
                            ),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Icon(Icons.lock, size: 18),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    _isFinalized
                                        ? 'This show has been finalized. Show settings are view-only.'
                                        : 'This show is locked. Show settings are view-only.',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        if (_msg != null)
                          Container(
                            width: double.infinity,
                            margin: const EdgeInsets.only(bottom: 16),
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color:
                                  (_msg == 'Saved.' ||
                                      _msg == 'Show locked.' ||
                                      _msg == 'Show unlocked.')
                                  ? Colors.green.withValues(alpha: .08)
                                  : Colors.red.withValues(alpha: .08),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color:
                                    (_msg == 'Saved.' ||
                                        _msg == 'Show locked.' ||
                                        _msg == 'Show unlocked.')
                                    ? Colors.green.withValues(alpha: .25)
                                    : Colors.red.withValues(alpha: .25),
                              ),
                            ),
                            child: Text(
                              _msg!,
                              style: TextStyle(
                                color:
                                    (_msg == 'Saved.' ||
                                        _msg == 'Show locked.' ||
                                        _msg == 'Show unlocked.')
                                    ? Colors.green
                                    : Colors.red,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),

                        if (updated && showingSetup && setupDetail == null)
                          _buildSetupActions([
                            for (final tool in available[selected]!)
                              tools[tool]!,
                          ]),
                        if (showingSetupSection(_ShowSetupSection.staffPins) &&
                            (canManageShow ||
                                canEnterResults ||
                                canFinalizeShow))
                          _buildSectionCard(
                            title: 'Staff Approval PINs',
                            subtitle:
                                'Use these codes to approve corrections during judging.',
                            children: [
                              if (_loadingPins) const LinearProgressIndicator(),
                              if (!_loadingPins && _myStaffPin == null)
                                const Text(
                                  'No active approval PIN was found for your account on this show.',
                                ),
                              if (!_loadingPins && _myStaffPin != null)
                                Container(
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(
                                    color: Colors.black.withValues(alpha: .04),
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        ((_myStaffPin!['role'] ?? '')
                                                .toString())
                                            .replaceAll('_', ' ')
                                            .toUpperCase(),
                                        style: const TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                          color: Colors.black54,
                                        ),
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        (_myStaffPin!['pin_code'] ?? '')
                                            .toString(),
                                        style: const TextStyle(
                                          fontSize: 22,
                                          fontWeight: FontWeight.w800,
                                          letterSpacing: 2,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              if (!_loadingPins) ...[
                                const SizedBox(height: 12),
                                Align(
                                  alignment: Alignment.centerLeft,
                                  child: OutlinedButton.icon(
                                    onPressed:
                                        (_saving ||
                                            _isReadOnly ||
                                            _loadingPins ||
                                            _regeneratingPins)
                                        ? null
                                        : _regenerateStaffPins,
                                    icon: _regeneratingPins
                                        ? const SizedBox(
                                            width: 16,
                                            height: 16,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                            ),
                                          )
                                        : const Icon(Icons.refresh),
                                    label: Text(
                                      _regeneratingPins
                                          ? 'Generating…'
                                          : _myStaffPin == null
                                          ? 'Generate My PIN'
                                          : 'Regenerate My PIN',
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),

                        if (showingSetupSection(_ShowSetupSection.details) &&
                            canManageShow)
                          _buildSectionCard(
                            title: 'Basic Show Info',
                            children: [
                              TextField(
                                controller: _name,
                                onChanged: updated
                                    ? (_) => setState(() {})
                                    : null,
                                enabled:
                                    !_saving &&
                                    !_isReadOnly &&
                                    canManageShowSettings,
                                decoration: const InputDecoration(
                                  labelText: 'Show name (required)',
                                  border: OutlineInputBorder(),
                                ),
                              ),
                              const SizedBox(height: 12),
                              TextField(
                                controller: _location,
                                onChanged: updated
                                    ? (_) => setState(() {})
                                    : null,
                                enabled:
                                    !_saving &&
                                    !_isReadOnly &&
                                    canManageShowSettings,
                                decoration: const InputDecoration(
                                  labelText: 'Location (required)',
                                  border: OutlineInputBorder(),
                                ),
                              ),
                              const SizedBox(height: 12),
                              if (_loadingClubs)
                                const LinearProgressIndicator(),
                              DropdownButtonFormField<String>(
                                initialValue:
                                    _clubs.any(
                                      (club) =>
                                          club['id']?.toString() ==
                                          _selectedClubId,
                                    )
                                    ? _selectedClubId
                                    : null,
                                decoration: InputDecoration(
                                  labelText: 'Hosting Club',
                                  border: const OutlineInputBorder(),
                                  helperText: _clubs.isEmpty
                                      ? 'No active clubs found. Add your first hosting club to continue.'
                                      : _canSwitchHostingClub
                                      ? 'Select a hosting club, add a new club, or manage your existing clubs.'
                                      : 'Locked to your account. A Secretary License is required to change this.',
                                ),
                                items: [
                                  ..._clubs.map((club) {
                                    return DropdownMenuItem<String>(
                                      value: club['id'].toString(),
                                      enabled: ClubService.canManageClubRecord(
                                        club,
                                      ),
                                      child: Text(
                                        (club['name'] ?? 'Club').toString(),
                                      ),
                                    );
                                  }),
                                  if (_canManageHostingClubs)
                                    const DropdownMenuItem<String>(
                                      value: _addClubActionValue,
                                      child: Row(
                                        children: [
                                          Icon(Icons.add, size: 18),
                                          SizedBox(width: 8),
                                          Text('Add New Club'),
                                        ],
                                      ),
                                    ),
                                  if (_canManageHostingClubs &&
                                      _clubs.any(
                                        ClubService.canManageClubRecord,
                                      ))
                                    const DropdownMenuItem<String>(
                                      value: _manageClubsActionValue,
                                      child: Row(
                                        children: [
                                          Icon(Icons.settings, size: 18),
                                          SizedBox(width: 8),
                                          Text('Manage Clubs'),
                                        ],
                                      ),
                                    ),
                                ],
                                onChanged:
                                    (_saving ||
                                        _isReadOnly ||
                                        _loadingClubs ||
                                        !_canManageHostingClubs ||
                                        !canManageShowSettings)
                                    ? null
                                    : (value) async {
                                        if (value == null) return;

                                        if (value == _addClubActionValue) {
                                          await _showAddClubDialog();
                                          return;
                                        }

                                        if (value == _manageClubsActionValue) {
                                          await _showManageClubsDialog();
                                          return;
                                        }

                                        setState(() {
                                          _selectedClubId = value;

                                          final selected = _clubs.firstWhere(
                                            (c) => c['id'].toString() == value,
                                            orElse: () => <String, dynamic>{},
                                          );

                                          _selectedClubName =
                                              (selected['name'] ?? '')
                                                  .toString();
                                        });
                                      },
                              ),
                            ],
                          ),

                        if (showingSetupSection(_ShowSetupSection.dates) &&
                            canManageShowSettings)
                          _buildCollapsibleSectionCard(
                            title: 'Show Date',
                            summary: [
                              'Start · ${_fmtDate(_parseDateOnly(_savedSetup?['start_date'] as String?))}',
                              'End · ${_fmtDate(_parseDateOnly(_savedSetup?['end_date'] as String?))}',
                            ],
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      'Show Start: ${_startDate == null ? '(required)' : _fmtDate(_startDate)}',
                                    ),
                                  ),
                                  TextButton(
                                    onPressed: (_saving || _isReadOnly)
                                        ? null
                                        : _pickStartDate,
                                    child: const Text('Pick'),
                                  ),
                                ],
                              ),
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      'Show End: ${_endDate == null ? '(required)' : _fmtDate(_endDate)}',
                                    ),
                                  ),
                                  TextButton(
                                    onPressed: (_saving || _isReadOnly)
                                        ? null
                                        : _pickEndDate,
                                    child: const Text('Pick'),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        if (showingSetupSection(_ShowSetupSection.dates) &&
                            canManageShowSettings)
                          _buildCollapsibleSectionCard(
                            title: 'Entry Window',
                            summary: [
                              'Opens · ${_fmtDateTime(_parseTs(_savedSetup?['entry_open_at'] as String?))}',
                              'Closes · ${_fmtDateTime(_parseTs(_savedSetup?['entry_close_at'] as String?))}',
                            ],
                            instructions:
                                'Date and time for when exhibitors can begin and stop entering.',
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      'Entry open: ${_fmtDateTime(_entryOpenAt)}',
                                    ),
                                  ),
                                  TextButton(
                                    onPressed: (_saving || _isReadOnly)
                                        ? null
                                        : _pickEntryOpenAt,
                                    child: const Text('Pick'),
                                  ),
                                  TextButton(
                                    onPressed: (_saving || _isReadOnly)
                                        ? null
                                        : () => setState(
                                            () => _entryOpenAt = null,
                                          ),
                                    child: const Text('Clear'),
                                  ),
                                ],
                              ),
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      'Entry close: ${_fmtDateTime(_entryCloseAt)}',
                                    ),
                                  ),
                                  TextButton(
                                    onPressed: (_saving || _isReadOnly)
                                        ? null
                                        : _pickEntryCloseAt,
                                    child: const Text('Pick'),
                                  ),
                                  TextButton(
                                    onPressed: (_saving || _isReadOnly)
                                        ? null
                                        : () => setState(
                                            () => _entryCloseAt = null,
                                          ),
                                    child: const Text('Clear'),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Text(
                                'Timezone: $_timezone',
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ],
                          ),
                        if (showingSetupSection(_ShowSetupSection.dates) &&
                            canManageShowSettings)
                          _buildCollapsibleSectionCard(
                            title: 'Change Deadlines',
                            summary: _savedChangeDeadlineSummary(),
                            instructions:
                                'Exhibitors can edit submitted entries until the selected date and time in the show’s timezone. Setting a deadline also updates every field below it. Unset fields use entry close.',
                            children: [
                              EntryChangeDeadlineFields(
                                deadlines: _entryChangeDeadlines,
                                initialDate:
                                    _entryCloseAt?.toLocal() ??
                                    _startDate ??
                                    DateTime.now(),
                                onChanged: (_saving || _isReadOnly)
                                    ? null
                                    : (deadlines) => setState(
                                        () => _entryChangeDeadlines = deadlines,
                                      ),
                              ),
                            ],
                          ),
                        if (showingSetupSection(_ShowSetupSection.publishing) &&
                            canManageShowSettings)
                          _buildCollapsibleSectionCard(
                            title: 'Publication & Awards',
                            children: [
                              SwitchListTile(
                                contentPadding: EdgeInsets.zero,
                                title: const Text('Published'),
                                subtitle: const Text(
                                  'Controls whether this show is published.',
                                ),
                                value: _published,
                                onChanged: (_saving || _isReadOnly)
                                    ? null
                                    : (v) async {
                                        final previous = _published;

                                        setState(() {
                                          _published = v;
                                          _saving = true;
                                          _msg = null;
                                        });

                                        try {
                                          await supabase
                                              .from('shows')
                                              .update({'is_published': v})
                                              .eq('id', widget.showId);

                                          if (!mounted) return;
                                          setState(() {
                                            _saving = false;
                                            _msg = v
                                                ? 'Show published.'
                                                : 'Show unpublished.';
                                          });
                                        } catch (e) {
                                          if (!mounted) return;
                                          setState(() {
                                            _published = previous;
                                            _saving = false;
                                            _msg =
                                                'Failed to update publish status: $e';
                                          });
                                        }
                                      },
                              ),
                              const SizedBox(height: 12),
                              DropdownButtonFormField<String>(
                                initialValue: _finalAwardMode,
                                decoration: InputDecoration(
                                  labelText: _useCavyFinalAwards
                                      ? 'Rabbit final award format'
                                      : 'Final award format',
                                  border: const OutlineInputBorder(),
                                ),
                                isExpanded: true,
                                items: [
                                  for (final mode in [
                                    'four_six_bis',
                                    'bis_ris',
                                    'bis_1ris_2ris',
                                    if (_canConfigureBestOpposite ||
                                        _finalAwardMode ==
                                            bestOppositeFinalAwardMode)
                                      bestOppositeFinalAwardMode,
                                  ])
                                    DropdownMenuItem(
                                      value: mode,
                                      child: Text(
                                        finalAwardFormatLabel(mode),
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                ],
                                onChanged: (_saving || _isReadOnly)
                                    ? null
                                    : (v) => setState(
                                        () => _finalAwardMode =
                                            v ?? 'four_six_bis',
                                      ),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                'Current mode: ${_finalAwardModeLabel(_finalAwardMode)}',
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ],
                          ),

                        if (!updated) ...[
                          _buildSectionCard(
                            title: 'Admin Operations (Pre-show)',
                            children: [
                              tools[_ShowTool.judges]!,
                              if (canManageEntries || canManageShowSettings)
                                tools[_ShowTool.balances]!,
                              if (canManageEntries) tools[_ShowTool.entries]!,
                              if (canManageShow) tools[_ShowTool.breedCounts]!,
                              if (canManageEntries)
                                tools[_ShowTool.coopNumbers]!,
                              if (canManageShow) tools[_ShowTool.printPacks]!,
                              if (_isCheckinPortalEnabled &&
                                  (canManageEntries || canManageShowSettings))
                                tools[_ShowTool.checkIn]!,
                            ],
                          ),

                          if (canEnterResults ||
                              _canOpenManageContests ||
                              canFinalizeShow ||
                              canManageShowSettings)
                            _buildSectionCard(
                              title: 'Post-Show Operations',
                              children: [
                                if (canEnterResults) tools[_ShowTool.results]!,
                                if (_canOpenManageContests)
                                  tools[_ShowTool.manageContests]!,
                                if (_showLegacyCloseoutActions &&
                                    canFinalizeShow)
                                  tools[_ShowTool.legacyCloseout]!,
                                if (canFinalizeShow) tools[_ShowTool.closeout]!,
                                if (_showLegacyCloseoutActions &&
                                    canManageShowSettings)
                                  tools[_ShowTool.lock]!,
                                if (_showLegacyCloseoutActions &&
                                    _isLocked &&
                                    canManageShowSettings)
                                  tools[_ShowTool.export]!,
                              ],
                            ),

                          if (canManageShowSettings)
                            _buildSectionCard(
                              title: 'Show Settings',
                              children: [
                                tools[_ShowTool.breeds]!,
                                tools[_ShowTool.sections]!,
                                tools[_ShowTool.sanctions]!,
                                tools[_ShowTool.fees]!,
                                if (_canConfigureBestOpposite)
                                  tools[_ShowTool.waves]!,
                                if (_permissions.canManageContests)
                                  tools[_ShowTool.contests]!,
                                tools[_ShowTool.addOns]!,
                                if (_canManageJudgeRecommendations)
                                  tools[_ShowTool.judgeRecommendations]!,
                                if (_canManageCheckinSettings)
                                  tools[_ShowTool.checkInSettings]!,
                                tools[_ShowTool.paybacks]!,
                                tools[_ShowTool.lineup]!,
                                if (canManageShowSettings)
                                  tools[_ShowTool.roles]!,
                                if (canManageShowSettings)
                                  tools[_ShowTool.audit]!,
                              ],
                            ),
                        ] else if (selected == _ShowWorkspaceArea.overview)
                          _buildWorkspaceOverview(available)
                        else if (selected != _ShowWorkspaceArea.setup)
                          _buildWorkspaceTools([
                            for (final tool in available[selected]!)
                              tools[tool]!,
                          ]),

                        const SizedBox(height: 8),

                        if (!updated && canManageShowSettings)
                          _buildSaveButton(),
                      ],
                    ),
                  ),
                ),
              ),
      ),
    );
    return PopScope(
      canPop: setupDetail == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && setupDetail != null) _closeSetupSection();
      },
      child: page,
    );
  }
}
