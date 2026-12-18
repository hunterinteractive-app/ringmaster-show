import 'closeout/widgets/report_email_confirmation.dart';
import '../../services/app_session.dart';
import '../../services/show_email_copy_preference.dart';
import '../../widgets/show_email_copy_field.dart';
import 'closeout/data/loaders/ribbon_payout_report_loader.dart';
import 'closeout/pdf/builders/ribbon_payout_report_pdf.dart';
import 'closeout/data/loaders/payback_report_loader.dart';
import 'closeout/pdf/builders/payback_report_pdf.dart';
import 'closeout/data/loaders/judge_report_loader.dart';
import 'closeout/pdf/builders/judge_report_pdf.dart';
import 'closeout/data/loaders/breed_judged_totals_report_loader.dart';
import 'closeout/pdf/builders/breed_judged_totals_report_pdf.dart';
import 'closeout/widgets/manual_report_delivery_panel.dart';
import '../../services/show_addon_report_service.dart';
import '../../services/wsg_host_report_service.dart';
import '../../widgets/show_addon_report_downloads.dart';
import 'closeout/models/report_recipient.dart';
import 'closeout/data/report_data_reader.dart';
import 'closeout/data/loaders/check_in_sheet_report_loader.dart';
import 'closeout/pdf/builders/check_in_sheet_report_pdf.dart';
import 'package:ringmaster_show/services/final_award_format.dart';
import 'package:ringmaster_show/reporting_core/network/transient_retry.dart';
import 'closeout/data/loaders/delivery_status_loader.dart';
import 'dart:async';
import 'dart:convert';
import 'package:ringmaster_show/screens/admin/closeout/data/loaders/exhibitor_mailing_labels_loader.dart';
import 'package:ringmaster_show/screens/admin/closeout/pdf/builders/exhibitor_mailing_labels_pdf.dart';
import 'package:ringmaster_show/screens/admin/closeout/data/loaders/breed_awards_overview_loader.dart';
import 'package:ringmaster_show/screens/admin/closeout/pdf/builders/breed_awards_overview_pdf.dart';

import 'package:flutter/material.dart';
import 'package:ringmaster_show/theme/app_theme.dart';
import '../../widgets/show_layout_scope.dart';
import 'package:ringmaster_show/reporting_core/assets/flutter_report_asset_loader.dart';
import 'package:ringmaster_show/screens/admin/closeout/csv/builders/michelles_special_report_csv.dart';
import 'package:ringmaster_show/screens/admin/closeout/csv/builders/other_reports_csv.dart';
import 'package:ringmaster_show/screens/admin/closeout/services/other_reports_csv_service.dart';
import 'package:ringmaster_show/utils/csv_exporter.dart';
import 'package:ringmaster_show/screens/admin/closeout/data/closeout_repository.dart';
import 'package:ringmaster_show/screens/admin/closeout/data/loaders/entered_exhibitors_contact_report_loader.dart';
import 'package:ringmaster_show/screens/admin/closeout/data/loaders/entered_exhibitors_list_report_loader.dart';
import 'package:ringmaster_show/screens/admin/closeout/data/loaders/michelles_special_report_loader.dart';
import 'package:ringmaster_show/screens/admin/closeout/data/loaders/paid_exhibitor_report_loader.dart';
import 'package:ringmaster_show/screens/admin/closeout/data/loaders/unpaid_balances_report_loader.dart';
import 'package:ringmaster_show/screens/admin/closeout/models/base/report_request.dart';
import 'package:ringmaster_show/screens/admin/closeout/models/arba_report_presentation.dart';
import 'package:ringmaster_show/screens/admin/closeout/models/delivery_failure_message.dart';
import 'package:ringmaster_show/screens/admin/closeout/models/report_artifact_summary.dart';
import 'package:ringmaster_show/screens/admin/closeout/models/report_distribution_selection.dart';
import 'package:ringmaster_show/screens/admin/closeout/models/report_delivery_grouping.dart';
import 'package:ringmaster_show/screens/admin/closeout/pdf/builders/entered_exhibitors_contact_report_pdf.dart';
import 'package:ringmaster_show/screens/admin/closeout/pdf/builders/entered_exhibitors_list_report_pdf.dart';
import 'package:ringmaster_show/screens/admin/closeout/pdf/builders/paid_exhibitor_report_pdf.dart';
import 'package:ringmaster_show/screens/admin/closeout/pdf/builders/unpaid_balances_report_pdf.dart';
import 'package:ringmaster_show/screens/admin/closeout/services/closeout_dashboard_poller.dart';
import 'package:ringmaster_show/screens/admin/closeout/services/closeout_status_error_message.dart';
import 'package:ringmaster_show/screens/admin/closeout/services/report_upload_service.dart';
import 'package:ringmaster_show/screens/admin/closeout/utils/club_report_grouping.dart';
import 'package:ringmaster_show/screens/admin/closeout/utils/closeout_sent_date.dart';
import 'package:ringmaster_show/screens/admin/closeout/widgets/closeout_scope_widgets.dart';
import 'package:ringmaster_show/screens/admin/closeout/results_entry_fix_launcher.dart';
import 'package:ringmaster_show/screens/admin/show_checkin_roster_screen.dart';
import 'package:ringmaster_show/services/locked_show_data_export.dart';
import 'package:ringmaster_show/services/report_email_service.dart';
import 'package:ringmaster_show/services/show_role_contact_defaults.dart';
import 'package:ringmaster_show/utils/file_download.dart';
import 'package:ringmaster_show/widgets/accessible_icon_button.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ringmaster_show/services/ringmaster_backend.dart';

final _activeDeliveryProgress = ValueNotifier<_ActiveDeliveryProgress?>(null);

class _ActiveDeliveryProgress {
  final String recipientType;
  final int totalBatches;
  final int completedBatches;

  const _ActiveDeliveryProgress({
    required this.recipientType,
    required this.totalBatches,
    required this.completedBatches,
  });

  double get progress =>
      totalBatches == 0 ? 0 : completedBatches / totalBatches;
}

/// The current closeout workflow.
///
/// Report generation, delivery, and ARBA-closeout edits are being promoted
/// incrementally; ARBA submission and final locking remain protected.
class ShowCloseoutV2PreviewPage extends StatefulWidget {
  final String showId;
  final String showName;
  final bool canFinalizeShow;

  const ShowCloseoutV2PreviewPage({
    super.key,
    required this.showId,
    required this.showName,
    required this.canFinalizeShow,
  });

  @override
  State<ShowCloseoutV2PreviewPage> createState() =>
      _ShowCloseoutV2PreviewPageState();
}

class _ShowCloseoutV2PreviewPageState extends State<ShowCloseoutV2PreviewPage> {
  static const _steps = <String>[
    'Show ARBA Details',
    'Needs Fixed',
    'Review Warnings',
    'Financial and Payout Review',
    'Generate Reports',
    'Send Results',
    'Report Delivery Status',
    'Submit ARBA Report and Lock Show',
  ];

  int _selectedStep = 0;
  _CloseoutCubeStatus _cubeStatus = const _CloseoutCubeStatus();
  final _pageScrollController = ScrollController();
  final _liveReportsKey = GlobalKey<_LiveReportDownloadsState>();
  Timer? _scrollSaveDebounce;

  @override
  void initState() {
    super.initState();
    _pageScrollController.addListener(_scheduleScrollPositionSave);
    unawaited(_restoreSelectedStep());
    unawaited(_restoreScrollPosition());
    _refreshCubeStatus();
  }

  String get _scrollPreferenceKey =>
      'closeout_v2_scroll_position_${widget.showId}';
  String get _stepPreferenceKey => 'closeout_v2_selected_step_${widget.showId}';

  Future<void> _restoreSelectedStep() async {
    final preferences = await SharedPreferences.getInstance();
    final savedStep = preferences.getInt(_stepPreferenceKey);
    if (!mounted || savedStep == null || savedStep >= _steps.length) return;
    setState(() => _selectedStep = savedStep.clamp(0, _steps.length - 1));
  }

  Future<void> _saveSelectedStep(int step) async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setInt(_stepPreferenceKey, step);
  }

  void _scheduleScrollPositionSave() {
    _scrollSaveDebounce?.cancel();
    _scrollSaveDebounce = Timer(const Duration(milliseconds: 250), () {
      if (_pageScrollController.hasClients) {
        unawaited(_saveScrollPosition(_pageScrollController.offset));
      }
    });
  }

  Future<void> _saveScrollPosition(double offset) async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setDouble(_scrollPreferenceKey, offset);
  }

  Future<void> _restoreScrollPosition() async {
    final preferences = await SharedPreferences.getInstance();
    final savedOffset = preferences.getDouble(_scrollPreferenceKey);
    if (savedOffset == null || savedOffset <= 0) return;

    for (var attempt = 0; attempt < 6; attempt += 1) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      if (!mounted) return;
      if (!_pageScrollController.hasClients) continue;
      final position = _pageScrollController.position;
      final target = savedOffset.clamp(0.0, position.maxScrollExtent);
      _pageScrollController.jumpTo(target);
      if (position.maxScrollExtent >= savedOffset) return;
    }
  }

  void _refreshReportsAfterGeneration() {
    _liveReportsKey.currentState?.refreshPreservingSelection();
    unawaited(_refreshCubeStatus());
  }

  @override
  void dispose() {
    _scrollSaveDebounce?.cancel();
    if (_pageScrollController.hasClients) {
      unawaited(_saveScrollPosition(_pageScrollController.offset));
    }
    _pageScrollController.dispose();
    super.dispose();
  }

  Future<void> _refreshCubeStatus() async {
    try {
      final client = ringMasterClient;
      final values = await Future.wait<dynamic>([
        client
            .from('shows')
            .select(
              'secretary_name,secretary_address,secretary_email,secretary_phone,final_award_mode',
            )
            .eq('id', widget.showId)
            .maybeSingle(),
        client
            .from('show_arba_report_details')
            .select(
              'superintendent_name,superintendent_arba_number,sweepstakes_issue,sweepstakes_club,official_protest,arba_report_filed',
            )
            .eq('show_id', widget.showId)
            .maybeSingle(),
        client
            .from('show_sections')
            .select('id')
            .eq('show_id', widget.showId)
            .eq('is_enabled', true),
        client
            .from('show_sanctions')
            .select(
              'section_id,sanctioning_body,breed_name,sanction_number,request_status,use_arba_number',
            )
            .eq('show_id', widget.showId),
        client.rpc(
          'show_results_blocking_entry_issues_scoped',
          params: {'p_show_id': widget.showId, 'p_section_ids': null},
        ),
        client
            .from('show_report_artifacts')
            .select('report_name,artifact_status,metadata')
            .eq('show_id', widget.showId)
            .eq('is_current', true),
        client
            .from('show_closeout_state')
            .select('exhibitor_emails_sent_at,club_reports_sent_at')
            .eq('show_id', widget.showId)
            .maybeSingle(),
        client
            .from('show_email_deliveries')
            .select('id')
            .eq('show_id', widget.showId)
            .inFilter('delivery_status', const [
              'failed',
              'bounced',
              'complained',
              'suppressed',
            ])
            .limit(1),
      ]);
      if (!mounted) return;

      final show = Map<String, dynamic>.from(values[0] as Map? ?? const {});
      final arba = Map<String, dynamic>.from(values[1] as Map? ?? const {});
      final sections = (values[2] as List)
          .map((row) => Map<String, dynamic>.from(row as Map))
          .toList();
      final sanctions = (values[3] as List)
          .map((row) => Map<String, dynamic>.from(row as Map))
          .toList();
      final blockingEntryIssues = Map<String, dynamic>.from(
        values[4] as Map? ?? const {},
      );
      final artifacts = (values[5] as List)
          .map((row) => Map<String, dynamic>.from(row as Map))
          .toList();
      final closeout = Map<String, dynamic>.from(values[6] as Map? ?? const {});
      final deliveriesNeedingResend = (values[7] as List).isNotEmpty;
      String text(Map<String, dynamic> row, String key) =>
          row[key]?.toString().trim() ?? '';

      final arbaDetailsIncomplete =
          [
            text(show, 'secretary_name'),
            text(show, 'secretary_address'),
            text(show, 'secretary_email'),
            text(show, 'secretary_phone'),
            text(arba, 'superintendent_name'),
            text(arba, 'superintendent_arba_number'),
          ].any((value) => value.isEmpty) ||
          (arba['sweepstakes_issue'] == true &&
              text(arba, 'sweepstakes_club').isEmpty) ||
          (arba['official_protest'] == true &&
              arba['arba_report_filed'] != true);

      final hasResultsIssue =
          (int.tryParse(
                    blockingEntryIssues['missing_placement_count']
                            ?.toString() ??
                        '',
                  ) ??
                  0) >
              0 ||
          (int.tryParse(
                    blockingEntryIssues['missing_judge_count']?.toString() ??
                        '',
                  ) ??
                  0) >
              0;

      final optionalAwards = await _optionalFinalAwards(
        widget.showId,
        show,
        sections,
      );
      if (!mounted) return;
      final hasWarning =
          optionalAwards.isNotEmpty ||
          sections.any((section) {
            final sectionId = text(section, 'id');
            return !sanctions.any(
              (sanction) =>
                  text(sanction, 'section_id') == sectionId &&
                  text(sanction, 'sanctioning_body').toLowerCase() == 'arba' &&
                  text(sanction, 'sanction_number').isNotEmpty,
            );
          }) ||
          sanctions.any((sanction) {
            final body = text(sanction, 'sanctioning_body').toLowerCase();
            final breed = text(sanction, 'breed_name');
            final number = text(sanction, 'sanction_number');
            final status = text(sanction, 'request_status').toLowerCase();
            return body != 'arba' &&
                breed.isNotEmpty &&
                number.isEmpty &&
                sanction['use_arba_number'] != true &&
                (status.contains('requested') ||
                    status.contains('waiting') ||
                    number.isEmpty);
          });

      final nonArbaArtifacts = artifacts
          .where((artifact) => text(artifact, 'report_name') != 'arba_report')
          .toList();
      final reportsGenerated =
          nonArbaArtifacts.isNotEmpty &&
          nonArbaArtifacts.every(
            (artifact) => text(artifact, 'artifact_status') == 'generated',
          );
      final reportsWaitingToSend = nonArbaArtifacts.any((artifact) {
        if (text(artifact, 'artifact_status') != 'generated') return false;
        final metadata = Map<String, dynamic>.from(
          artifact['metadata'] as Map? ?? const {},
        );
        final hasClubRecipient = (metadata['sweepstakes_email'] ?? '')
            .toString()
            .trim()
            .isNotEmpty;
        final isExhibitorReport =
            text(artifact, 'report_name') == 'exhibitor_report' ||
            text(artifact, 'report_name') == 'legs';
        final hasExhibitorRecipient = (metadata['exhibitor_email'] ?? '')
            .toString()
            .trim()
            .isNotEmpty;
        return hasClubRecipient || (isExhibitorReport && hasExhibitorRecipient);
      });
      final reportsSent =
          DateTime.tryParse(text(closeout, 'exhibitor_emails_sent_at')) !=
              null &&
          DateTime.tryParse(text(closeout, 'club_reports_sent_at')) != null;

      setState(() {
        _cubeStatus = _CloseoutCubeStatus(
          arbaDetailsIncomplete: arbaDetailsIncomplete,
          placementIssues: hasResultsIssue,
          warnings: hasWarning,
          reportsReadyToSend:
              reportsGenerated && reportsWaitingToSend && !reportsSent,
          deliveriesNeedingResend: deliveriesNeedingResend,
        );
      });
    } catch (_) {
      // Keep the neutral cube colors if the status check is temporarily unavailable.
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.canFinalizeShow) {
      return const Scaffold(
        body: Center(
          child: Text(
            'You do not have permission to close this show or manage reports.',
          ),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(
          ShowLayoutScope.isUpdated(context)
              ? '${widget.showName} • Reports & Closeout'
              : '${widget.showName} • Close Show/Reports V2',
        ),
      ),
      body: ListView(
        controller: _pageScrollController,
        key: PageStorageKey<String>('closeout-v2-${widget.showId}'),
        padding: const EdgeInsets.all(16),
        children: [
          _CloseoutStepper(
            steps: _steps,
            selectedIndex: _selectedStep,
            status: _cubeStatus,
            onSelected: (index) {
              setState(() => _selectedStep = index);
              unawaited(_saveSelectedStep(index));
              _refreshCubeStatus();
            },
          ),
          const SizedBox(height: 20),
          _buildSelectedPanel(),
          const SizedBox(height: 24),
          _LiveReportDownloads(
            key: _liveReportsKey,
            showId: widget.showId,
            showName: widget.showName,
            onArtifactsLoaded: () => unawaited(_restoreScrollPosition()),
          ),
        ],
      ),
    );
  }

  Widget _buildSelectedPanel() {
    switch (_selectedStep) {
      case 0:
        return _ArbaDetailsPreviewPanel(
          showId: widget.showId,
          onSaved: _refreshCubeStatus,
        );
      case 1:
        return _MustFixPanel(
          showId: widget.showId,
          showName: widget.showName,
          onChanged: _refreshCubeStatus,
        );
      case 2:
        return _ReviewWarningsPanel(showId: widget.showId);
      case 3:
        return _FinancialPayoutReviewPanel(showId: widget.showId);
      case 4:
        return _GenerateReportsPanel(
          showId: widget.showId,
          onGenerationComplete: _refreshReportsAfterGeneration,
        );
      case 5:
        return _PublishResultsPanel(
          showId: widget.showId,
          showName: widget.showName,
        );
      case 6:
        return _DeliveryStatusPanel(showId: widget.showId);
      case 7:
        return _FinalCloseoutPreviewPanel(
          showId: widget.showId,
          showName: widget.showName,
          onArbaReportsChanged: () =>
              _liveReportsKey.currentState?.refreshPreservingSelection(),
        );
      default:
        return _ComingSoonPanel(title: _steps[_selectedStep]);
    }
  }
}

class _CloseoutStepper extends StatelessWidget {
  final List<String> steps;
  final int selectedIndex;
  final _CloseoutCubeStatus status;
  final ValueChanged<int> onSelected;

  const _CloseoutStepper({
    required this.steps,
    required this.selectedIndex,
    required this.status,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 10,
    runSpacing: 10,
    children: List<Widget>.generate(steps.length, (index) {
      final selected = index == selectedIndex;
      final cubeColor = _cubeColor(context, index, selected);
      final foregroundColor = _cubeForegroundColor(context, index, selected);
      return Semantics(
        button: true,
        selected: selected,
        label: steps[index],
        child: InkWell(
          key: ValueKey('closeout-v2-step-$index'),
          borderRadius: BorderRadius.circular(14),
          onTap: () => onSelected(index),
          child: Ink(
            width: 142,
            height: 104,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: cubeColor,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: selected
                    ? Theme.of(context).colorScheme.primary
                    : _cubeBorderColor(context, index),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${index + 1}',
                  style: TextStyle(
                    color: foregroundColor,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const Spacer(),
                Text(
                  steps[index],
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: foregroundColor,
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }),
  );

  Color _cubeColor(BuildContext context, int index, bool selected) {
    final colors = Theme.of(context).colorScheme;
    if (selected) return colors.primary;
    if (index == 0 && status.arbaDetailsIncomplete) {
      return colors.errorContainer;
    }
    if (index == 1 && status.placementIssues) {
      return colors.errorContainer;
    }
    if (index == 2 && status.warnings) return Colors.amber.shade100;
    if (index == 5 && status.reportsReadyToSend) {
      return Colors.green.shade100;
    }
    if (index == 6 && status.deliveriesNeedingResend) {
      return colors.errorContainer;
    }
    return colors.surfaceContainerHighest;
  }

  Color? _cubeForegroundColor(BuildContext context, int index, bool selected) {
    final colors = Theme.of(context).colorScheme;
    if (selected) return Colors.white;
    if ((index == 0 && status.arbaDetailsIncomplete) ||
        (index == 1 && status.placementIssues)) {
      return colors.onErrorContainer;
    }
    if (index == 2 && status.warnings) return Colors.amber.shade900;
    if (index == 5 && status.reportsReadyToSend) return Colors.green.shade900;
    if (index == 6 && status.deliveriesNeedingResend) {
      return colors.onErrorContainer;
    }
    return null;
  }

  Color _cubeBorderColor(BuildContext context, int index) {
    final colors = Theme.of(context).colorScheme;
    if ((index == 0 && status.arbaDetailsIncomplete) ||
        (index == 1 && status.placementIssues)) {
      return colors.error;
    }
    if (index == 2 && status.warnings) return Colors.amber.shade800;
    if (index == 5 && status.reportsReadyToSend) return Colors.green.shade700;
    if (index == 6 && status.deliveriesNeedingResend) return colors.error;
    return Theme.of(context).dividerColor;
  }
}

class _CloseoutCubeStatus {
  final bool arbaDetailsIncomplete;
  final bool placementIssues;
  final bool warnings;
  final bool reportsReadyToSend;
  final bool deliveriesNeedingResend;

  const _CloseoutCubeStatus({
    this.arbaDetailsIncomplete = false,
    this.placementIssues = false,
    this.warnings = false,
    this.reportsReadyToSend = false,
    this.deliveriesNeedingResend = false,
  });
}

class _PreviewCard extends StatelessWidget {
  final String title;
  final String subtitle;
  final List<Widget> children;

  const _PreviewCard({
    required this.title,
    required this.subtitle,
    required this.children,
  });

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 4),
          Text(subtitle),
          const SizedBox(height: 16),
          ...children,
        ],
      ),
    ),
  );
}

String _closeoutSecretaryEmail(
  Map<String, dynamic>? show,
  Map<String, dynamic>? arba,
  ShowRoleContactDefaults? roleDefaults,
) {
  for (final value in [
    show?['secretary_email'],
    arba?['secretary_email'],
    roleDefaults?.secretaryEmail,
  ]) {
    final email = value?.toString().trim() ?? '';
    if (email.isNotEmpty) return email;
  }
  return '';
}

Future<String> _loadCloseoutSecretaryEmail(String showId) async {
  final client = ringMasterClient;
  final (show, arba, roleDefaults) = await (
    client
        .from('shows')
        .select('secretary_email')
        .eq('id', showId)
        .maybeSingle(),
    client
        .from('show_arba_report_details')
        .select('secretary_email')
        .eq('show_id', showId)
        .maybeSingle(),
    ShowRoleContactDefaults.load(showId),
  ).wait;
  return _closeoutSecretaryEmail(show, arba, roleDefaults);
}

class _ArbaDetailsPreviewPanel extends StatefulWidget {
  final String showId;
  final Future<void> Function() onSaved;

  const _ArbaDetailsPreviewPanel({required this.showId, required this.onSaved});

  @override
  State<_ArbaDetailsPreviewPanel> createState() =>
      _ArbaDetailsPreviewPanelState();
}

class _ArbaDetailsPreviewPanelState extends State<_ArbaDetailsPreviewPanel> {
  bool _sweepstakesIssue = false;
  bool _officialProtest = false;
  bool _arbaReportFiled = false;
  bool _loading = true;
  bool _saving = false;
  String? _error;
  Map<String, String> _values = const {};
  bool _exhibitorSentDateChanged = false;
  bool _clubSentDateChanged = false;

  @override
  void initState() {
    super.initState();
    _loadSavedDetails();
  }

  Future<void> _loadSavedDetails() async {
    try {
      final client = ringMasterClient;
      final results = await Future.wait<dynamic>([
        client
            .from('shows')
            .select(
              'secretary_name, secretary_address, secretary_email, secretary_phone',
            )
            .eq('id', widget.showId)
            .maybeSingle(),
        client
            .from('show_arba_report_details')
            .select(
              'secretary_name, secretary_address, secretary_email, secretary_phone, superintendent_name, superintendent_arba_number, sweepstakes_issue, sweepstakes_club, official_protest, arba_report_filed',
            )
            .eq('show_id', widget.showId)
            .maybeSingle(),
        client
            .from('show_closeout_state')
            .select('exhibitor_emails_sent_at, club_reports_sent_at')
            .eq('show_id', widget.showId)
            .maybeSingle(),
        ShowRoleContactDefaults.load(widget.showId),
      ]);
      if (!mounted) return;
      final show = Map<String, dynamic>.from(results[0] as Map? ?? {});
      final arba = Map<String, dynamic>.from(results[1] as Map? ?? {});
      final closeout = Map<String, dynamic>.from(results[2] as Map? ?? {});
      final roleDefaults = results[3] as ShowRoleContactDefaults?;
      String first(Iterable<Object?> values) {
        for (final candidate in values) {
          final value = candidate?.toString().trim() ?? '';
          if (value.isNotEmpty) return value;
        }
        return '';
      }

      setState(() {
        _values = {
          'Show Secretary Name': first([
            show['secretary_name'],
            arba['secretary_name'],
            roleDefaults?.secretaryName,
          ]),
          'Secretary Address': first([
            show['secretary_address'],
            arba['secretary_address'],
            roleDefaults?.secretaryAddress,
          ]),
          'Secretary Email': _closeoutSecretaryEmail(show, arba, roleDefaults),
          'Secretary Phone': first([
            show['secretary_phone'],
            arba['secretary_phone'],
            roleDefaults?.secretaryPhone,
          ]),
          'Superintendent Name': first([
            arba['superintendent_name'],
            roleDefaults?.superintendentName,
          ]),
          'Superintendent ARBA Number': first([
            arba['superintendent_arba_number'],
            roleDefaults?.superintendentArbaNumber,
          ]),
          'Date Reports Were Sent to Exhibitors': formatCloseoutSentDate(
            closeout['exhibitor_emails_sent_at'],
          ),
          'Date Sweepstakes Reports Were Filed with Clubs':
              formatCloseoutSentDate(closeout['club_reports_sent_at']),
          'Affected Sweepstakes Club':
              arba['sweepstakes_club']?.toString() ?? '',
        };
        _sweepstakesIssue = arba['sweepstakes_issue'] == true;
        _officialProtest = arba['official_protest'] == true;
        _arbaReportFiled =
            _officialProtest && arba['arba_report_filed'] == true;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = closeoutReportStatusErrorMessage(error);
      });
    }
  }

  void _setValue(String key, String value) =>
      setState(() => _values = {..._values, key: value});

  void _setSentDate(String key, String value) {
    setState(() {
      _values = {..._values, key: value};
      if (key == 'Date Reports Were Sent to Exhibitors') {
        _exhibitorSentDateChanged = true;
      } else {
        _clubSentDateChanged = true;
      }
    });
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      final client = ringMasterClient;
      final closeoutUpdate = <String, dynamic>{'show_id': widget.showId};
      if (_exhibitorSentDateChanged) {
        closeoutUpdate['exhibitor_emails_sent_at'] = closeoutSentDateToIso8601(
          _values['Date Reports Were Sent to Exhibitors'],
          fieldLabel: 'Date Reports Were Sent to Exhibitors',
        );
      }
      if (_clubSentDateChanged) {
        closeoutUpdate['club_reports_sent_at'] = closeoutSentDateToIso8601(
          _values['Date Sweepstakes Reports Were Filed with Clubs'],
          fieldLabel: 'Date Sweepstakes Reports Were Filed with Clubs',
        );
      }
      await client
          .from('shows')
          .update({
            'secretary_name': _values['Show Secretary Name']?.trim(),
            'secretary_address': _values['Secretary Address']?.trim(),
            'secretary_email': _values['Secretary Email']?.trim(),
            'secretary_phone': _values['Secretary Phone']?.trim(),
            'updated_at': DateTime.now().toUtc().toIso8601String(),
          })
          .eq('id', widget.showId);
      await client.from('show_arba_report_details').upsert({
        'show_id': widget.showId,
        'secretary_name': _values['Show Secretary Name']?.trim(),
        'secretary_address': _values['Secretary Address']?.trim(),
        'secretary_email': _values['Secretary Email']?.trim(),
        'secretary_phone': _values['Secretary Phone']?.trim(),
        'superintendent_name': _values['Superintendent Name']?.trim(),
        'superintendent_arba_number': _values['Superintendent ARBA Number']
            ?.trim(),
        'sweepstakes_issue': _sweepstakesIssue,
        'sweepstakes_club': _sweepstakesIssue
            ? _values['Affected Sweepstakes Club']?.trim()
            : null,
        'official_protest': _officialProtest,
        'arba_report_filed': _officialProtest ? _arbaReportFiled : null,
      });
      if (closeoutUpdate.length > 1) {
        await client.from('show_closeout_state').upsert(closeoutUpdate);
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('ARBA closeout information saved.')),
      );
      await widget.onSaved();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Unable to save ARBA closeout information: $error'),
        ),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => _PreviewCard(
    title: 'ARBA Final Closeout Confirmation',
    subtitle: 'Complete the required show and protest information',
    children: [
      if (_loading)
        const Center(
          child: Padding(
            padding: EdgeInsets.all(16),
            child: CircularProgressIndicator(),
          ),
        )
      else if (_error != null)
        Text(
          'Unable to load saved ARBA closeout details: '
          '${closeoutReportStatusErrorMessage(_error!)}',
        )
      else ...[
        _ArbaPreviewTextField(
          label: 'Show Secretary Name',
          initialValue: _values['Show Secretary Name'],
          onChanged: (value) => _setValue('Show Secretary Name', value),
        ),
        const SizedBox(height: 12),
        _ArbaPreviewTextField(
          label: 'Secretary Address',
          maxLines: 2,
          initialValue: _values['Secretary Address'],
          onChanged: (value) => _setValue('Secretary Address', value),
        ),
        const SizedBox(height: 12),
        _ArbaPreviewTextField(
          label: 'Secretary Email',
          keyboardType: TextInputType.emailAddress,
          initialValue: _values['Secretary Email'],
          onChanged: (value) => _setValue('Secretary Email', value),
        ),
        const SizedBox(height: 12),
        _ArbaPreviewTextField(
          label: 'Secretary Phone',
          keyboardType: TextInputType.phone,
          initialValue: _values['Secretary Phone'],
          onChanged: (value) => _setValue('Secretary Phone', value),
        ),
        const SizedBox(height: 12),
        _ArbaPreviewTextField(
          label: 'Superintendent Name',
          initialValue: _values['Superintendent Name'],
          onChanged: (value) => _setValue('Superintendent Name', value),
        ),
        const SizedBox(height: 12),
        _ArbaPreviewTextField(
          label: 'Superintendent ARBA Number',
          initialValue: _values['Superintendent ARBA Number'],
          onChanged: (value) => _setValue('Superintendent ARBA Number', value),
        ),
        const SizedBox(height: 12),
        _ArbaPreviewTextField(
          label: 'Date Reports Were Sent to Exhibitors',
          hintText: 'M/D/YYYY (auto-filled after the first successful send)',
          initialValue: _values['Date Reports Were Sent to Exhibitors'],
          keyboardType: TextInputType.datetime,
          onChanged: (value) =>
              _setSentDate('Date Reports Were Sent to Exhibitors', value),
        ),
        const SizedBox(height: 12),
        _ArbaPreviewTextField(
          label: 'Date Sweepstakes Reports Were Filed with Clubs',
          hintText: 'M/D/YYYY (auto-filled after the first successful send)',
          initialValue:
              _values['Date Sweepstakes Reports Were Filed with Clubs'],
          keyboardType: TextInputType.datetime,
          onChanged: (value) => _setSentDate(
            'Date Sweepstakes Reports Were Filed with Clubs',
            value,
          ),
        ),
        const SizedBox(height: 16),
        _ArbaQuestion(
          title: 'Sweepstakes Sanction Issues',
          question:
              'Did you have any trouble receiving sweepstakes sanctions from national specialty clubs?',
          value: _sweepstakesIssue,
          onChanged: (value) => setState(() => _sweepstakesIssue = value),
        ),
        if (_sweepstakesIssue) ...[
          const SizedBox(height: 12),
          _ArbaPreviewTextField(
            label: 'Affected Sweepstakes Club',
            initialValue: _values['Affected Sweepstakes Club'],
            onChanged: (value) => _setValue('Affected Sweepstakes Club', value),
          ),
        ],
        const SizedBox(height: 12),
        _ArbaQuestion(
          title: 'Official Protest',
          question: 'Was there an official protest filed at this show?',
          value: _officialProtest,
          onChanged: (value) => setState(() => _officialProtest = value),
        ),
        if (_officialProtest) ...[
          const SizedBox(height: 12),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('ARBA report filed for this protest'),
            value: _arbaReportFiled,
            onChanged: (value) =>
                setState(() => _arbaReportFiled = value ?? false),
          ),
        ],
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: _saving ? null : _save,
          icon: const Icon(Icons.save_outlined),
          label: Text(_saving ? 'Saving…' : 'Save ARBA Closeout Info'),
        ),
      ],
    ],
  );
}

class _ArbaPreviewTextField extends StatelessWidget {
  final String label;
  final String? hintText;
  final String? initialValue;
  final int maxLines;
  final TextInputType? keyboardType;
  final ValueChanged<String>? onChanged;

  const _ArbaPreviewTextField({
    required this.label,
    this.hintText,
    this.initialValue,
    this.maxLines = 1,
    this.keyboardType,
    this.onChanged,
  });

  @override
  Widget build(BuildContext context) => TextFormField(
    initialValue: initialValue,
    maxLines: maxLines,
    keyboardType: keyboardType,
    onChanged: onChanged,
    decoration: InputDecoration(
      labelText: label,
      hintText: hintText,
      border: const OutlineInputBorder(),
    ),
  );
}

class _ArbaQuestion extends StatelessWidget {
  final String title;
  final String question;
  final bool value;
  final ValueChanged<bool> onChanged;

  const _ArbaQuestion({
    required this.title,
    required this.question,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      border: Border.all(color: Theme.of(context).dividerColor),
      borderRadius: BorderRadius.circular(12),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: 4),
        Text(question),
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          title: Text(value ? 'Yes' : 'No'),
          value: value,
          onChanged: onChanged,
        ),
      ],
    ),
  );
}

class _MustFixPanel extends StatefulWidget {
  final String showId;
  final String showName;
  final Future<void> Function() onChanged;
  const _MustFixPanel({
    required this.showId,
    required this.showName,
    required this.onChanged,
  });

  @override
  State<_MustFixPanel> createState() => _MustFixPanelState();
}

class _MustFixPanelState extends State<_MustFixPanel> {
  bool _loading = true;
  String? _error;
  List<_ResultsReadinessIssue> _issues = const [];
  Map<String, dynamic> _readiness = const {};

  @override
  void initState() {
    super.initState();
    _loadIssues();
  }

  Future<void> _loadIssues() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final sections = await ringMasterClient
          .from('show_sections')
          .select('id')
          .eq('show_id', widget.showId)
          .eq('is_enabled', true)
          .order('sort_order')
          .order('letter');
      final sectionIds =
          (sections as List)
              .map((row) => (row as Map)['id']?.toString().trim() ?? '')
              .where((id) => id.isNotEmpty)
              .toList()
            ..sort();
      if (sectionIds.isEmpty) {
        throw StateError('No enabled show sections found.');
      }
      final values = await Future.wait<Object?>([
        ringMasterClient.rpc(
          'show_results_blocking_entry_issues_scoped',
          params: {'p_show_id': widget.showId, 'p_section_ids': sectionIds},
        ),
        ringMasterClient.rpc(
          'show_results_readiness_scoped',
          params: {'p_show_id': widget.showId, 'p_section_ids': sectionIds},
        ),
      ]);
      final blockingEntryIssues = Map<String, dynamic>.from(
        values[0] as Map? ?? const {},
      );
      final rows = blockingEntryIssues['items'] as List? ?? const [];
      final readiness = Map<String, dynamic>.from(
        values[1] as Map? ?? const {},
      );
      final issues = <_ResultsReadinessIssue>[];
      for (final raw in rows) {
        final row = Map<String, dynamic>.from(raw as Map);
        final type = switch (row['issue_type']?.toString()) {
          'missing_placement' => _ResultsReadinessIssueType.missingPlacement,
          'missing_judge' => _ResultsReadinessIssueType.missingJudge,
          _ => null,
        };
        if (type != null) {
          issues.add(_ResultsReadinessIssue.fromRow(row, type: type));
        }
      }
      for (final raw
          in (readiness['missing_final_award_judges'] as List? ?? const [])
              .whereType<Map>()) {
        issues.add(
          _ResultsReadinessIssue.fromRow(
            Map<String, dynamic>.from(raw),
            type: _ResultsReadinessIssueType.missingAwardJudge,
          ),
        );
      }
      issues.sort((a, b) {
        final description = a.description.compareTo(b.description);
        return description != 0
            ? description
            : a.type.index.compareTo(b.type.index);
      });
      if (!mounted) return;
      setState(() {
        _issues = issues;
        _readiness = readiness;
        _loading = false;
      });
      await widget.onChanged();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = closeoutReadinessErrorMessage(error);
        _loading = false;
      });
    }
  }

  int _readinessCount(String key) =>
      int.tryParse(_readiness[key]?.toString() ?? '') ?? 0;

  List<String> _finalAwardDetails(String key, {bool includeReason = false}) {
    final rawAwards = _readiness[key];
    if (rawAwards is! List) return const [];

    return rawAwards
        .whereType<Map>()
        .map((award) {
          final row = Map<String, dynamic>.from(award);
          final section = (row['section_label'] ?? 'This section').toString();
          final awardLabel =
              (row['award_label'] ?? row['award_code'] ?? 'Final award')
                  .toString();
          final reason = (row['reason'] ?? '').toString().trim();
          return includeReason && reason.isNotEmpty
              ? '$section — $awardLabel: $reason'
              : '$section — $awardLabel';
        })
        .toList(growable: false);
  }

  List<String> get _missingFinalAwardDetails =>
      _finalAwardDetails('missing_final_awards');

  List<String> get _invalidFinalAwardDetails =>
      _finalAwardDetails('invalid_final_awards', includeReason: true);

  List<String> get _otherBlockers {
    final blockers = <String>[];
    final missingFinalAwards = _readinessCount('missing_final_award_count');
    final duplicatePlacements = _readinessCount(
      'duplicate_placement_group_count',
    );
    final duplicateFinalAwards = _readinessCount('duplicate_final_award_count');
    final invalidFinalAwards = _readinessCount('invalid_final_award_count');
    if (missingFinalAwards > 0) {
      blockers.add(
        '$missingFinalAwards missing final award${missingFinalAwards == 1 ? '' : 's'}',
      );
    }
    if (duplicatePlacements > 0) {
      blockers.add(
        '$duplicatePlacements duplicate placement group${duplicatePlacements == 1 ? '' : 's'}',
      );
    }
    if (duplicateFinalAwards > 0) {
      blockers.add(
        '$duplicateFinalAwards duplicate final award${duplicateFinalAwards == 1 ? '' : 's'}',
      );
    }
    if (invalidFinalAwards > 0) {
      blockers.add(
        '$invalidFinalAwards invalid final award${invalidFinalAwards == 1 ? '' : 's'}',
      );
    }
    return blockers;
  }

  Future<void> _fix(_ResultsReadinessIssue issue) async {
    if (issue.entryId.isEmpty) return;
    await openResultsEntryFix(
      context,
      showId: widget.showId,
      showName: widget.showName,
      entryId: issue.entryId,
    );
    if (mounted) _loadIssues();
  }

  @override
  Widget build(BuildContext context) => _PreviewCard(
    title: 'Needs Fixed',
    subtitle: 'Everything currently blocking report generation is shown here.',
    children: [
      if (_loading)
        const Center(
          child: Padding(
            padding: EdgeInsets.all(16),
            child: CircularProgressIndicator(),
          ),
        )
      else if (_error != null)
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Unable to load results readiness: '
              '${closeoutReadinessErrorMessage(_error!)}',
            ),
            OutlinedButton.icon(
              onPressed: _loadIssues,
              icon: const Icon(Icons.refresh),
              label: const Text('Retry'),
            ),
          ],
        )
      else ...[
        if (_issues.isEmpty && _otherBlockers.isEmpty)
          const Text('No results issues are blocking report generation.')
        else ...[
          if (_otherBlockers.isNotEmpty)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.amber.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Additional results issues need review',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 4),
                  Text(_otherBlockers.join(' • ')),
                  if (_missingFinalAwardDetails.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    const Text(
                      'Required final awards:',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 2),
                    ..._missingFinalAwardDetails.map(
                      (detail) => Text('• $detail'),
                    ),
                  ],
                  if (_invalidFinalAwardDetails.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    const Text(
                      'Invalid final award selections:',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 2),
                    ..._invalidFinalAwardDetails.map(
                      (detail) => Text('• $detail'),
                    ),
                  ],
                  const SizedBox(height: 4),
                  const Text('Open Results Entry to correct these items.'),
                ],
              ),
            ),
          ..._issues.map(
            (issue) => ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.error_outline, color: Colors.red),
              title: Text(
                issue.tattoo.isEmpty
                    ? issue.label
                    : '${issue.label}: ${issue.tattoo}',
              ),
              subtitle: Text(issue.description),
              trailing: TextButton.icon(
                onPressed: issue.entryId.isEmpty ? null : () => _fix(issue),
                icon: const Icon(Icons.build_outlined),
                label: const Text('Fix now'),
              ),
            ),
          ),
        ],
      ],
    ],
  );
}

enum _ResultsReadinessIssueType {
  missingPlacement,
  missingJudge,
  missingAwardJudge,
}

class _ResultsReadinessIssue {
  final String entryId;
  final String tattoo;
  final String description;
  final _ResultsReadinessIssueType type;
  const _ResultsReadinessIssue({
    required this.entryId,
    required this.tattoo,
    required this.description,
    required this.type,
  });

  String get label => switch (type) {
    _ResultsReadinessIssueType.missingPlacement => 'Missing placement',
    _ResultsReadinessIssueType.missingJudge => 'Missing judge assignment',
    _ResultsReadinessIssueType.missingAwardJudge => 'Missing final award judge',
  };

  factory _ResultsReadinessIssue.fromRow(
    Map<String, dynamic> row, {
    required _ResultsReadinessIssueType type,
  }) {
    String value(String key) => row[key]?.toString().trim() ?? '';
    return _ResultsReadinessIssue(
      entryId: value('entry_id'),
      tattoo: value('tattoo'),
      description: [
        value('section_label'),
        if (type == _ResultsReadinessIssueType.missingAwardJudge) ...[
          value('species'),
          value('award_label'),
        ],
        value('breed_name'),
        value('group_name'),
        value('variety_name'),
        value('class_name'),
        value('sex'),
        value('exhibitor_label'),
      ].where((part) => part.isNotEmpty).join(' • '),
      type: type,
    );
  }
}

Future<List<Map<String, dynamic>>> _optionalFinalAwards(
  String showId,
  Map<String, dynamic> show,
  List<Map<String, dynamic>> sections,
) async {
  if (show['final_award_mode'] != bestOppositeFinalAwardMode) return const [];
  final sectionIds = sections
      .map((row) => row['id']?.toString() ?? '')
      .where((id) => id.isNotEmpty)
      .toList();
  if (sectionIds.isEmpty) return const [];
  final readiness = await ringMasterClient.rpc(
    'show_results_readiness_scoped',
    params: {'p_show_id': showId, 'p_section_ids': sectionIds},
  );
  return ((readiness as Map)['suggested_final_awards'] as List? ?? const [])
      .whereType<Map>()
      .map((row) => Map<String, dynamic>.from(row))
      .toList();
}

class _ReviewWarningsPanel extends StatefulWidget {
  final String showId;

  const _ReviewWarningsPanel({required this.showId});

  @override
  State<_ReviewWarningsPanel> createState() => _ReviewWarningsPanelState();
}

class _ReviewWarningsPanelState extends State<_ReviewWarningsPanel> {
  bool _loading = true;
  String? _error;
  List<_CloseoutWarning> _warnings = const [];

  @override
  void initState() {
    super.initState();
    _loadWarnings();
  }

  Future<void> _loadWarnings() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final client = ringMasterClient;
      final results = await Future.wait<dynamic>([
        client
            .from('show_sections')
            .select('id,display_name,kind,letter')
            .eq('show_id', widget.showId)
            .eq('is_enabled', true)
            .order('sort_order')
            .order('letter'),
        client
            .from('show_sanctions')
            .select(
              'section_id,sanctioning_body,club_name,breed_name,sanction_number,request_status,use_arba_number',
            )
            .eq('show_id', widget.showId),
        client
            .from('show_arba_report_details')
            .select(
              'superintendent_arba_number,sweepstakes_issue,sweepstakes_club,official_protest,arba_report_filed',
            )
            .eq('show_id', widget.showId)
            .maybeSingle(),
        client
            .from('shows')
            .select(
              'secretary_name,secretary_address,secretary_email,secretary_phone,final_award_mode',
            )
            .eq('id', widget.showId)
            .maybeSingle(),
      ]);

      String value(Map<String, dynamic> row, String key) =>
          row[key]?.toString().trim() ?? '';
      final sections = (results[0] as List)
          .map((row) => Map<String, dynamic>.from(row as Map))
          .toList();
      final sanctions = (results[1] as List)
          .map((row) => Map<String, dynamic>.from(row as Map))
          .toList();
      final arbaDetails = Map<String, dynamic>.from(results[2] as Map? ?? {});
      final show = Map<String, dynamic>.from(results[3] as Map? ?? {});
      final sectionNameById = <String, String>{
        for (final section in sections)
          value(section, 'id'): _sectionLabel(section),
      };
      final warnings = <_CloseoutWarning>[];
      final optionalAwards = await _optionalFinalAwards(
        widget.showId,
        show,
        sections,
      );
      for (final award in optionalAwards) {
        final label = value(award, 'award_label');
        final species = value(award, 'species');
        final scope = [
          value(award, 'section_label'),
          species,
        ].where((part) => part.isNotEmpty).join(' • ');
        warnings.add(
          _CloseoutWarning(
            title: 'Missing $label',
            detail:
                '$scope has no $label selected. This is optional and does not block closeout or reports.',
            icon: Icons.emoji_events_outlined,
          ),
        );
      }

      for (final section in sections) {
        final sectionId = value(section, 'id');
        final hasArbaNumber = sanctions.any(
          (sanction) =>
              value(sanction, 'section_id') == sectionId &&
              value(sanction, 'sanctioning_body').toLowerCase() == 'arba' &&
              value(sanction, 'sanction_number').isNotEmpty,
        );
        if (!hasArbaNumber) {
          warnings.add(
            _CloseoutWarning(
              title: 'Missing ARBA sanction number',
              detail:
                  '${_sectionLabel(section)} does not have an ARBA sanction number.',
              icon: Icons.badge_outlined,
            ),
          );
        }
      }

      for (final sanction in sanctions) {
        final body = value(sanction, 'sanctioning_body').toLowerCase();
        final breed = value(sanction, 'breed_name');
        final number = value(sanction, 'sanction_number');
        final status = value(sanction, 'request_status').toLowerCase();
        final usesArbaNumber = sanction['use_arba_number'] == true;
        if (body == 'arba' ||
            breed.isEmpty ||
            number.isNotEmpty ||
            usesArbaNumber) {
          continue;
        }

        final section =
            sectionNameById[value(sanction, 'section_id')] ?? 'This section';
        final club = value(sanction, 'club_name');
        final sanctionLabel = [
          club,
          breed,
        ].where((part) => part.isNotEmpty).join(' • ');
        if (_isWaitingOn(status)) {
          warnings.add(
            _CloseoutWarning(
              title:
                  'Breed sanction is still waiting on ${_waitingOnLabel(status)}',
              detail:
                  '$sanctionLabel in $section is marked ${_statusLabel(status)} and has no sanction number yet.',
              icon: Icons.hourglass_top_outlined,
            ),
          );
        } else {
          warnings.add(
            _CloseoutWarning(
              title: 'Breed sanction has no number',
              detail:
                  '$sanctionLabel in $section has no sanction number recorded.',
              icon: Icons.confirmation_number_outlined,
            ),
          );
        }
      }

      if (value(arbaDetails, 'superintendent_arba_number').isEmpty) {
        warnings.add(
          const _CloseoutWarning(
            title: 'Superintendent ARBA number is missing',
            detail: 'Review the Show ARBA Details before the final closeout.',
            icon: Icons.person_search_outlined,
          ),
        );
      }

      final missingSecretaryFields = <String>[];
      if (value(show, 'secretary_name').isEmpty) {
        missingSecretaryFields.add('name');
      }
      if (value(show, 'secretary_address').isEmpty) {
        missingSecretaryFields.add('address');
      }
      if (value(show, 'secretary_email').isEmpty) {
        missingSecretaryFields.add('email');
      }
      if (value(show, 'secretary_phone').isEmpty) {
        missingSecretaryFields.add('phone');
      }
      if (missingSecretaryFields.isNotEmpty) {
        warnings.add(
          _CloseoutWarning(
            title: 'Show secretary details are incomplete',
            detail:
                'Missing ${missingSecretaryFields.join(', ')} in Show ARBA Details.',
            icon: Icons.contact_page_outlined,
          ),
        );
      }

      if (arbaDetails['sweepstakes_issue'] == true &&
          value(arbaDetails, 'sweepstakes_club').isEmpty) {
        warnings.add(
          const _CloseoutWarning(
            title: 'Sweepstakes sanction issue needs a club',
            detail:
                'A sweepstakes issue is recorded, but no affected club is identified.',
            icon: Icons.flag_outlined,
          ),
        );
      }
      if (arbaDetails['official_protest'] == true &&
          arbaDetails['arba_report_filed'] != true) {
        warnings.add(
          const _CloseoutWarning(
            title: 'Official protest report is not marked filed',
            detail: 'Review the protest information in Show ARBA Details.',
            icon: Icons.gavel_outlined,
          ),
        );
      }

      if (!mounted) return;
      setState(() {
        _warnings = warnings;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = closeoutReportStatusErrorMessage(error);
      });
    }
  }

  String _sectionLabel(Map<String, dynamic> section) {
    final displayName = section['display_name']?.toString().trim() ?? '';
    if (displayName.isNotEmpty) return displayName;
    final kind = section['kind']?.toString().trim() ?? 'Section';
    final letter = section['letter']?.toString().trim() ?? '';
    return letter.isEmpty ? kind : '$kind $letter';
  }

  bool _isWaitingOn(String status) =>
      status.contains('requested') || status.contains('waiting');

  String _waitingOnLabel(String status) {
    if (status.contains('exhibitor')) return 'the exhibitor';
    if (status.contains('secretary')) return 'the secretary';
    return 'a response';
  }

  String _statusLabel(String status) {
    if (status == 'exhibitor_requested') return 'waiting on exhibitor';
    if (status == 'secretary_requested') return 'waiting on secretary';
    return status.replaceAll('_', ' ');
  }

  @override
  Widget build(BuildContext context) => _PreviewCard(
    title: 'Review Warnings',
    subtitle:
        'These issues will not prevent you from sending reports but you should review each one before continuing.',
    children: [
      if (_loading)
        const Center(
          child: Padding(
            padding: EdgeInsets.all(16),
            child: CircularProgressIndicator(),
          ),
        )
      else if (_error != null)
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Unable to load closeout warnings: '
              '${closeoutReportStatusErrorMessage(_error!)}',
            ),
            OutlinedButton.icon(
              onPressed: _loadWarnings,
              icon: const Icon(Icons.refresh),
              label: const Text('Retry'),
            ),
          ],
        )
      else if (_warnings.isEmpty)
        const Text('No sanction or ARBA details need review.')
      else
        ..._warnings.map(
          (warning) => ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(warning.icon, color: Colors.amber.shade900),
            title: Text(warning.title),
            subtitle: Text(warning.detail),
          ),
        ),
    ],
  );
}

class _CloseoutWarning {
  final String title;
  final String detail;
  final IconData icon;

  const _CloseoutWarning({
    required this.title,
    required this.detail,
    required this.icon,
  });
}

class _FinancialPayoutReviewPanel extends StatefulWidget {
  final String showId;

  const _FinancialPayoutReviewPanel({required this.showId});

  @override
  State<_FinancialPayoutReviewPanel> createState() =>
      _FinancialPayoutReviewPanelState();
}

class _FinancialPayoutReviewPanelState
    extends State<_FinancialPayoutReviewPanel> {
  bool _loading = true;
  String? _error;
  _FinancialCloseoutSummary? _summary;

  @override
  void initState() {
    super.initState();
    _loadSummary();
  }

  Future<void> _loadSummary() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final client = ringMasterClient;
      final sectionsRaw = await client
          .from('show_sections')
          .select('id')
          .eq('show_id', widget.showId)
          .eq('is_enabled', true)
          .order('sort_order')
          .order('letter');
      final sectionIds = (sectionsRaw as List)
          .map((row) => (row as Map)['id']?.toString().trim() ?? '')
          .where((id) => id.isNotEmpty)
          .toList(growable: false);
      if (sectionIds.isEmpty) {
        throw StateError('No enabled show sections were found.');
      }
      final checkinSettings = await client
          .from('show_checkin_settings')
          .select('is_enabled,opens_at,closes_at')
          .eq('show_id', widget.showId)
          .maybeSingle();

      final balanceRows =
          await _loadPagedRpc('report_show_exhibitor_balances_scoped', {
            'p_show_id': widget.showId,
            'p_section_ids': sectionIds,
            'p_submitted_only': true,
          });
      final paybackRowsBySection = await Future.wait(
        sectionIds.map(
          (sectionId) => _loadPagedRpc('report_payback_rows', {
            'p_show_id': widget.showId,
            'p_section_id': sectionId,
          }),
        ),
      );
      final paybackRows = paybackRowsBySection.expand((rows) => rows).toList();
      if (!mounted) return;
      setState(() {
        _summary = _FinancialCloseoutSummary.fromRows(
          balanceRows: balanceRows,
          paybackRows: paybackRows,
          checkinActive: _isCheckinActive(checkinSettings),
        );
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = closeoutReportStatusErrorMessage(error);
      });
    }
  }

  bool _isCheckinActive(Map<String, dynamic>? settings) {
    if (settings?['is_enabled'] != true) return false;
    final now = DateTime.now().toUtc();
    final opensAt = DateTime.tryParse(
      '${settings?['opens_at'] ?? ''}',
    )?.toUtc();
    final closesAt = DateTime.tryParse(
      '${settings?['closes_at'] ?? ''}',
    )?.toUtc();
    return (opensAt == null || !now.isBefore(opensAt)) &&
        (closesAt == null || !now.isAfter(closesAt));
  }

  Future<List<Map<String, dynamic>>> _loadPagedRpc(
    String rpcName,
    Map<String, dynamic> params,
  ) async {
    const pageSize = 1000;
    final allRows = <Map<String, dynamic>>[];
    for (var from = 0; ; from += pageSize) {
      final rows = await ringMasterClient
          .rpc(rpcName, params: params)
          .range(from, from + pageSize - 1);
      final batch = (rows as List)
          .map((row) => Map<String, dynamic>.from(row as Map))
          .toList();
      allRows.addAll(batch);
      if (batch.length < pageSize) return allRows;
    }
  }

  @override
  Widget build(BuildContext context) => _PreviewCard(
    title: 'Financial and Payout Review',
    subtitle:
        'Live, read-only totals from the current balance and payback data. No payments or payouts can be changed here.',
    children: [
      if (_loading)
        const Center(
          child: Padding(
            padding: EdgeInsets.all(16),
            child: CircularProgressIndicator(),
          ),
        )
      else if (_error != null)
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Unable to load financial closeout data: '
              '${closeoutReportStatusErrorMessage(_error!)}',
            ),
            OutlinedButton.icon(
              onPressed: _loadSummary,
              icon: const Icon(Icons.refresh),
              label: const Text('Retry'),
            ),
          ],
        )
      else if (_summary != null) ...[
        _FinancialTotalGrid(summary: _summary!),
        const SizedBox(height: 16),
        Text('Items to review', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 4),
        if (_summary!.reviewItems.isEmpty)
          const ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.check_circle_outline, color: Colors.green),
            title: Text(
              'No balance allocation or outstanding-balance issues found.',
            ),
          )
        else
          ..._summary!.reviewItems.map(
            (item) => ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(item.icon, color: Colors.amber.shade900),
              title: Text(item.title),
              subtitle: Text(item.detail),
              trailing: item.opensBalanceDueCheckIn && _summary!.checkinActive
                  ? TextButton.icon(
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => ShowCheckinRosterScreen(
                            showId: widget.showId,
                            initialStatus: 'balance_due',
                          ),
                        ),
                      ),
                      icon: const Icon(Icons.open_in_new),
                      label: const Text('Open Check-In'),
                    )
                  : null,
            ),
          ),
      ],
    ],
  );
}

class _FinancialTotalGrid extends StatelessWidget {
  final _FinancialCloseoutSummary summary;

  const _FinancialTotalGrid({required this.summary});

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 12,
    runSpacing: 12,
    children: [
      _FinancialTotalTile(
        label: 'Entry fees',
        amountCents: summary.calculatedTotalCents,
      ),
      _FinancialTotalTile(
        label: 'Payments received',
        amountCents: summary.paymentsReceivedCents,
      ),
      _FinancialTotalTile(label: 'Refunds', amountCents: summary.refundsCents),
      _FinancialTotalTile(
        label: 'Outstanding balance',
        amountCents: summary.outstandingBalanceCents,
        emphasize: summary.outstandingBalanceCents > 0,
        note:
            'Cash taken at the show must be recorded in Check-In before this balance will change.',
      ),
      _FinancialTotalTile(
        label: 'Paybacks to distribute',
        amountCents: summary.paybackTotalCents,
      ),
    ],
  );
}

class _FinancialTotalTile extends StatelessWidget {
  final String label;
  final int amountCents;
  final bool emphasize;
  final String? note;

  const _FinancialTotalTile({
    required this.label,
    required this.amountCents,
    this.emphasize = false,
    this.note,
  });

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 180,
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: emphasize ? Colors.amber.shade50 : null,
        border: Border.all(
          color: emphasize
              ? Colors.amber.shade700
              : Theme.of(context).dividerColor,
        ),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: Theme.of(context).textTheme.labelLarge),
            const SizedBox(height: 4),
            Text(
              _currency(amountCents),
              style: Theme.of(context).textTheme.titleLarge,
            ),
            if (note != null) ...[
              const SizedBox(height: 6),
              Text(note!, style: Theme.of(context).textTheme.bodySmall),
            ],
          ],
        ),
      ),
    ),
  );

  String _currency(int cents) {
    final absolute = (cents.abs() / 100).toStringAsFixed(2);
    return cents < 0 ? '-\$$absolute' : '\$$absolute';
  }
}

class _FinancialCloseoutSummary {
  final int calculatedTotalCents;
  final int paymentsReceivedCents;
  final int refundsCents;
  final int outstandingBalanceCents;
  final int paybackTotalCents;
  final bool checkinActive;
  final List<_FinancialReviewItem> reviewItems;

  const _FinancialCloseoutSummary({
    required this.calculatedTotalCents,
    required this.paymentsReceivedCents,
    required this.refundsCents,
    required this.outstandingBalanceCents,
    required this.paybackTotalCents,
    required this.checkinActive,
    required this.reviewItems,
  });

  factory _FinancialCloseoutSummary.fromRows({
    required List<Map<String, dynamic>> balanceRows,
    required List<Map<String, dynamic>> paybackRows,
    required bool checkinActive,
  }) {
    int cents(Object? value) {
      if (value is num) return value.round();
      return int.tryParse(value?.toString() ?? '') ?? 0;
    }

    String text(Map<String, dynamic> row, String key) =>
        row[key]?.toString().trim() ?? '';
    int sum(String key) =>
        balanceRows.fold(0, (total, row) => total + cents(row[key]));
    final calculatedTotal = sum('calculated_total_cents');
    final paidOnline = sum('paid_online_cents');
    final paidManual = sum('paid_manual_cents');
    final refunds = sum('refunded_cents');
    final outstanding = sum('balance_due_cents');
    final paybacks = paybackRows.fold(
      0,
      (total, row) => total + cents(row['amount_cents']).clamp(0, 1 << 62),
    );
    final reviewItems = <_FinancialReviewItem>[];

    final ambiguousRows = balanceRows
        .where(
          (row) =>
              text(row, 'payment_allocation_status').toLowerCase() ==
              'ambiguous',
        )
        .toList();
    if (ambiguousRows.isNotEmpty) {
      reviewItems.add(
        _FinancialReviewItem(
          title:
              '${ambiguousRows.length} payment allocation${ambiguousRows.length == 1 ? '' : 's'} need review',
          detail:
              'Those payments or discounts are recorded at the whole-show level and cannot be allocated reliably to a section.',
          icon: Icons.account_balance_outlined,
        ),
      );
    }

    final unpaidRows =
        balanceRows.where((row) => cents(row['balance_due_cents']) > 0).toList()
          ..sort(
            (a, b) => cents(
              b['balance_due_cents'],
            ).compareTo(cents(a['balance_due_cents'])),
          );
    if (unpaidRows.isNotEmpty) {
      final names = unpaidRows
          .take(3)
          .map((row) => text(row, 'exhibitor_name'))
          .where((name) => name.isNotEmpty)
          .join(', ');
      reviewItems.add(
        _FinancialReviewItem(
          title:
              '${unpaidRows.length} exhibitor${unpaidRows.length == 1 ? '' : 's'} still ha${unpaidRows.length == 1 ? 's' : 've'} a balance due',
          detail: names.isEmpty
              ? 'Outstanding balances total ${_money(outstanding)}.${checkinActive ? '' : ' Check-In is not active for this show.'}'
              : '$names${unpaidRows.length > 3 ? ', and more' : ''}. Outstanding balances total ${_money(outstanding)}.${checkinActive ? '' : ' Check-In is not active for this show.'}',
          icon: Icons.payments_outlined,
          opensBalanceDueCheckIn: true,
        ),
      );
    }
    final overpaidRows = balanceRows
        .where((row) => cents(row['balance_due_cents']) < 0)
        .length;
    if (overpaidRows > 0) {
      reviewItems.add(
        _FinancialReviewItem(
          title:
              '$overpaidRows overpaid balance${overpaidRows == 1 ? '' : 's'} found',
          detail: 'Review refunds or manual-payment records before closeout.',
          icon: Icons.currency_exchange_outlined,
        ),
      );
    }

    return _FinancialCloseoutSummary(
      calculatedTotalCents: calculatedTotal,
      paymentsReceivedCents: paidOnline + paidManual,
      refundsCents: refunds,
      outstandingBalanceCents: outstanding,
      paybackTotalCents: paybacks,
      checkinActive: checkinActive,
      reviewItems: reviewItems,
    );
  }

  static String _money(int cents) => '\$${(cents / 100).toStringAsFixed(2)}';
}

class _FinancialReviewItem {
  final String title;
  final String detail;
  final IconData icon;
  final bool opensBalanceDueCheckIn;

  const _FinancialReviewItem({
    required this.title,
    required this.detail,
    required this.icon,
    this.opensBalanceDueCheckIn = false,
  });
}

class _GenerateReportsPanel extends StatefulWidget {
  final String showId;
  final VoidCallback? onGenerationComplete;

  const _GenerateReportsPanel({
    required this.showId,
    this.onGenerationComplete,
  });

  @override
  State<_GenerateReportsPanel> createState() => _GenerateReportsPanelState();
}

class _GenerateReportsPanelState extends State<_GenerateReportsPanel> {
  late final CloseoutDashboardPoller _poller;
  bool _loading = true;
  bool _starting = false;
  String? _error;
  bool _preparationFailed = false;
  String? _progressWarning;
  _ReportGenerationState? _state;
  DateTime? _startedAt;
  int _initialReportTotal = 0;
  bool _awaitingGenerationCompletion = false;

  @override
  void initState() {
    super.initState();
    _poller = CloseoutDashboardPoller(
      onRefresh: _refreshProgress,
      interval: const Duration(seconds: 5),
    );
    unawaited(_refresh());
  }

  @override
  void dispose() {
    _poller.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    _preparationFailed = false;
    try {
      final latestProgress = await _loadLatestProgress();
      if (latestProgress != null && latestProgress.isActive) {
        _acceptState(latestProgress);
        return;
      }

      final sectionsRaw = await ringMasterClient
          .from('show_sections')
          .select('id')
          .eq('show_id', widget.showId)
          .eq('is_enabled', true)
          .order('sort_order')
          .order('letter');
      final sectionIds =
          (sectionsRaw as List)
              .map((row) => (row as Map)['id']?.toString().trim() ?? '')
              .where((id) => id.isNotEmpty)
              .toList()
            ..sort();
      if (sectionIds.isEmpty) {
        throw StateError('No enabled show sections found.');
      }
      final dashboard = await retryTransient(
        () => ringMasterClient.rpc(
          'get_closeout_dashboard_scoped_for_species',
          params: {
            'p_show_id': widget.showId,
            'p_scope_key': '${widget.showId}:${sectionIds.join(',')}',
            'p_section_ids': sectionIds,
            'p_artifact_limit': 100,
            'p_artifact_offset': 0,
            'p_species_filter': null,
          },
        ),
      );
      var next = _ReportGenerationState.fromJson(
        Map<String, dynamic>.from(dashboard as Map),
        sectionIds: sectionIds,
      );
      if (next.finalizeRunId.isNotEmpty) {
        next = await _loadProgress(next);
      }
      _acceptState(next);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = closeoutReportStatusErrorMessage(error);
      });
    }
  }

  Future<_ReportGenerationState?> _loadLatestProgress() async {
    final progress = await ringMasterClient.rpc(
      'get_closeout_report_generation_progress',
      params: {'p_show_id': widget.showId, 'p_finalize_run_id': null},
    );
    final json = Map<String, dynamic>.from(progress as Map);
    final finalizeRunId = '${json['finalize_run_id'] ?? ''}'.trim();
    if (finalizeRunId.isEmpty) return null;
    await _attachReportFailures(json);
    return _ReportGenerationState.fromProgress(json);
  }

  void _acceptState(_ReportGenerationState next) {
    if (!mounted) return;
    if (_startedAt == null && next.isActive) {
      _startedAt = DateTime.now();
    }
    final observedTotal = next.reportTotal > 0
        ? next.reportTotal
        : next.taskTotal;
    if (observedTotal > _initialReportTotal) {
      _initialReportTotal = observedTotal;
    }
    setState(() {
      _state = next;
      _loading = false;
      _error = null;
      _progressWarning = null;
    });
    _updatePolling(next.isActive);
    if (_awaitingGenerationCompletion && !next.isActive) {
      _awaitingGenerationCompletion = false;
      widget.onGenerationComplete?.call();
    }
  }

  Future<_ReportGenerationState> _loadProgress(
    _ReportGenerationState current,
  ) async {
    final progress = await ringMasterClient.rpc(
      'get_closeout_report_generation_progress',
      params: {
        'p_show_id': widget.showId,
        'p_finalize_run_id': current.finalizeRunId,
      },
    );
    final json = Map<String, dynamic>.from(progress as Map);
    await _attachReportFailures(json);
    return current.withProgress(json);
  }

  Future<void> _attachReportFailures(Map<String, dynamic> progress) async {
    final tasks = progress['task_counts'] as Map? ?? const {};
    final artifacts = progress['artifact_counts'] as Map? ?? const {};
    if ((num.tryParse('${tasks['failed'] ?? 0}') ?? 0) == 0 &&
        (num.tryParse('${artifacts['failed'] ?? 0}') ?? 0) == 0) {
      return;
    }
    try {
      final sectionIds =
          (progress['section_ids'] as List? ?? const [])
              .map((value) => value.toString())
              .toList()
            ..sort();
      final dashboard = await ringMasterClient.rpc(
        'get_closeout_dashboard_scoped_for_species',
        params: {
          'p_show_id': widget.showId,
          'p_scope_key': '${widget.showId}:${sectionIds.join(',')}',
          'p_section_ids': sectionIds,
          'p_artifact_limit': 100,
          'p_artifact_offset': 0,
          'p_species_filter': null,
        },
      );
      final rows = (dashboard['review_reports'] as List? ?? const [])
          .whereType<Map>()
          .where(
            (row) =>
                row['finalize_run_id'] == progress['finalize_run_id'] &&
                (row['artifact_status'] == 'failed' ||
                    row['task_status'] == 'failed'),
          );
      progress['failure_messages'] = rows
          .map((row) {
            final metadata = Map<String, dynamic>.from(
              row['metadata'] as Map? ?? {},
            );
            final name = '${row['report_name'] ?? 'Report'}'
                .split('_')
                .map(
                  (word) => word.isEmpty
                      ? word
                      : '${word[0].toUpperCase()}${word.substring(1)}',
                )
                .join(' ');
            final failure = closeoutFailureDisplay(
              taskLastError: '${row['task_last_error'] ?? ''}',
              taskErrorMessage: '${row['task_error_message'] ?? ''}',
              errorCategory: '${metadata['error_category'] ?? ''}',
              metadataLastError: '${metadata['last_error'] ?? ''}',
              metadataErrorMessage: '${metadata['error_message'] ?? ''}',
              sectionLabel: '${metadata['scope_label'] ?? ''}',
            );
            return '$name — ${failure.message.split('\n').first}';
          })
          .toSet()
          .toList();
    } catch (_) {
      progress['failure_messages'] = [
        'Failed report details could not be loaded. Refresh to try again.',
      ];
    }
  }

  Future<void> _refreshProgress() async {
    final current = _state;
    if (current == null || current.finalizeRunId.isEmpty) {
      await _refresh();
      return;
    }

    try {
      final next = await _loadProgress(current);
      if (!mounted) return;
      final generationFinished = current.isActive && !next.isActive;
      setState(() {
        _state = next;
        _progressWarning = null;
      });
      _updatePolling(next.isActive);
      if (generationFinished) {
        await _refresh();
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _progressWarning = isCloseoutStatusStatementTimeout(error)
            ? 'The latest progress check took too long. Report generation is still running on the server, and this page will try again automatically.'
            : 'The latest progress check could not be loaded. Report generation continues on the server, and this page will try again automatically.';
      });
      _updatePolling(true);
    }
  }

  void _updatePolling(bool active) {
    _poller.update(active: active, visible: true);
  }

  Future<void> _start() async {
    final state = _state;
    if (state == null || !state.ready || state.isActive) return;
    setState(() {
      _starting = true;
      _error = null;
    });
    try {
      final action = state.finalizeRunId.isEmpty
          ? 'finalize'
          : state.hasFailures
          ? 'generate_remaining'
          : 'regenerate_all';
      final response = await ringMasterClient.functions.invoke(
        'run-closeout',
        body: {
          'show_id': widget.showId,
          if (state.finalizeRunId.isNotEmpty)
            'finalize_run_id': state.finalizeRunId,
          'section_ids': state.sectionIds,
          'scope_label': 'Entire show',
          'scope_key': state.scopeKey,
          'action': action,
          'caller': 'closeoutV2Preview',
        },
      );
      if (response.status >= 400) {
        final data = response.data;
        throw StateError(
          data is Map && data['error'] != null
              ? data['error'].toString()
              : 'Closeout queue request failed.',
        );
      }
      _awaitingGenerationCompletion = true;
      _startedAt = DateTime.now();
      _initialReportTotal = 0;
      await _refresh();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _preparationFailed = true;
        _error = closeoutReportPreparationErrorMessage(error);
      });
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  @override
  Widget build(BuildContext context) => _PreviewCard(
    title: 'Generate Reports',
    subtitle:
        'All non-ARBA reports are prepared and generated for distribution. ARBA reports are generated in Step 8 after delivery dates are recorded.',
    children: [
      if (_loading)
        const Center(
          child: Padding(
            padding: EdgeInsets.all(16),
            child: CircularProgressIndicator(),
          ),
        )
      else if (_error != null)
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _preparationFailed
                  ? 'Unable to prepare reports: ${closeoutReportPreparationErrorMessage(_error!)}'
                  : 'Unable to load report generation status: ${closeoutReportStatusErrorMessage(_error!)}',
            ),
            OutlinedButton.icon(
              onPressed: () => unawaited(_refresh()),
              icon: const Icon(Icons.refresh),
              label: const Text('Retry'),
            ),
          ],
        )
      else if (_state != null) ...[
        _GenerationProgressPanel(
          state: _state!,
          startedAt: _startedAt,
          initialReportTotal: _initialReportTotal,
        ),
        if (_progressWarning != null) ...[
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.amber.shade50,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.amber.shade300),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.info_outline, color: Colors.amber.shade900),
                const SizedBox(width: 8),
                Expanded(child: Text(_progressWarning!)),
              ],
            ),
          ),
        ],
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: !_state!.ready || _state!.isActive || _starting
              ? null
              : _start,
          icon: Icon(
            _state!.finalizeRunId.isEmpty
                ? Icons.auto_awesome
                : Icons.play_circle_outline,
          ),
          label: Text(
            _starting
                ? 'Queueing reports…'
                : _state!.finalizeRunId.isEmpty
                ? 'Finalize & Queue Reports'
                : _state!.hasFailures
                ? 'Queue Remaining Reports'
                : 'Requeue All Reports',
          ),
        ),
        const SizedBox(height: 8),
        const Text(
          'You can leave this page while reports generate; progress will continue on the server.',
        ),
      ],
    ],
  );
}

class _GenerationProgressPanel extends StatelessWidget {
  final _ReportGenerationState state;
  final DateTime? startedAt;
  final int initialReportTotal;

  const _GenerationProgressPanel({
    required this.state,
    required this.startedAt,
    required this.initialReportTotal,
  });

  @override
  Widget build(BuildContext context) {
    final total = state.reportTotal > 0 ? state.reportTotal : state.taskTotal;
    final failureCount = state.failed > state.reportFailed
        ? state.failed
        : state.reportFailed;
    final complete = state.reportTotal > 0 ? state.generated : state.completed;
    final progress = total == 0
        ? 0.0
        : ((complete + failureCount) / total).clamp(0.0, 1.0);
    final eta = _eta(
      total: initialReportTotal > 0 ? initialReportTotal : total,
      complete: complete,
    );
    final title = state.isActive
        ? 'Report generation is running'
        : state.finalizeRunId.isEmpty
        ? 'Ready to finalize and queue reports'
        : state.hasFailures
        ? 'Report generation is blocked by failed reports'
        : total > 0
        ? 'Report generation is complete'
        : 'Reports are ready to be queued';
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: state.hasFailures ? Colors.orange.shade50 : Colors.blue.shade50,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 10),
          LinearProgressIndicator(value: progress),
          const SizedBox(height: 8),
          Text(
            '$complete of $total reports complete • ${state.queued} queued • ${state.running} running • $failureCount failed${state.retrying > 0 ? ' • ${state.retrying} retrying' : ''}',
          ),
          for (final message in state.failureMessages) ...[
            const SizedBox(height: 8),
            Text(message, style: TextStyle(color: Colors.red.shade800)),
          ],
          if (eta != null)
            Text('Estimated time remaining: ${_formatDuration(eta)}'),
          if (!state.ready) ...[
            const SizedBox(height: 8),
            Text(
              'Blocked: ${state.readinessMessage}',
              style: TextStyle(color: Colors.red.shade800),
            ),
          ],
        ],
      ),
    );
  }

  Duration? _eta({required int total, required int complete}) {
    final elapsed = startedAt == null
        ? Duration.zero
        : DateTime.now().difference(startedAt!);
    if (total <= 0 ||
        complete <= 0 ||
        complete >= total ||
        elapsed < const Duration(seconds: 3)) {
      return null;
    }
    return Duration(
      milliseconds: (elapsed.inMilliseconds * (total - complete) / complete)
          .round(),
    );
  }

  String _formatDuration(Duration duration) {
    if (duration < const Duration(minutes: 1)) return 'less than a minute';
    final minutes = (duration.inSeconds / 60).ceil();
    return minutes < 60
        ? 'about $minutes minutes'
        : 'about ${minutes ~/ 60} hr ${minutes % 60} min';
  }
}

class _ReportGenerationState {
  final List<String> sectionIds;
  final String scopeKey;
  final String finalizeRunId;
  final bool ready;
  final String readinessMessage;
  final int queued;
  final int running;
  final int completed;
  final int failed;
  final int retrying;
  final int reportTotal;
  final int generated;
  final int reportFailed;
  final List<String> failureMessages;

  const _ReportGenerationState({
    required this.sectionIds,
    required this.scopeKey,
    required this.finalizeRunId,
    required this.ready,
    required this.readinessMessage,
    required this.queued,
    required this.running,
    required this.completed,
    required this.failed,
    required this.retrying,
    required this.reportTotal,
    required this.generated,
    required this.reportFailed,
    this.failureMessages = const [],
  });

  factory _ReportGenerationState.fromJson(
    Map<String, dynamic> json, {
    required List<String> sectionIds,
  }) {
    final readiness = Map<String, dynamic>.from(
      json['results_readiness'] as Map? ?? {},
    );
    final tasks = Map<String, dynamic>.from(json['task_counts'] as Map? ?? {});
    final artifacts = Map<String, dynamic>.from(
      json['artifact_counts'] as Map? ?? {},
    );
    final latest = Map<String, dynamic>.from(
      json['latest_finalize'] as Map? ?? {},
    );
    int number(Map<String, dynamic> map, String key) =>
        (map[key] as num?)?.toInt() ?? int.tryParse('${map[key] ?? 0}') ?? 0;
    final problems = <String>[];
    for (final entry in <String, String>{
      'missing_placement_count': 'missing placements',
      'missing_judge_count': 'missing judges',
      'duplicate_placement_group_count': 'duplicate placements',
      'missing_final_award_count': 'missing final awards',
      'missing_final_award_judge_count': 'missing final award judges',
      'duplicate_final_award_count': 'duplicate final awards',
      'invalid_final_award_count': 'invalid final awards',
    }.entries) {
      final count = number(readiness, entry.key);
      if (count > 0) problems.add('$count ${entry.value}');
    }
    return _ReportGenerationState(
      sectionIds: sectionIds,
      scopeKey:
          '${json['dashboard'] is Map ? (json['dashboard'] as Map)['show_id'] ?? '' : ''}:${sectionIds.join(',')}',
      finalizeRunId: '${latest['id'] ?? ''}'.trim(),
      ready: readiness['ready'] == true,
      readinessMessage: problems.isEmpty
          ? 'Results are not ready.'
          : problems.join(', '),
      queued: number(tasks, 'queued'),
      running: number(tasks, 'running'),
      completed: number(tasks, 'completed'),
      failed: number(tasks, 'failed'),
      retrying: number(tasks, 'retryable_failed'),
      reportTotal: number(artifacts, 'total'),
      generated: number(artifacts, 'generated'),
      reportFailed: number(artifacts, 'failed'),
      failureMessages: (json['failure_messages'] as List? ?? const [])
          .map((value) => value.toString())
          .toList(),
    );
  }

  factory _ReportGenerationState.fromProgress(Map<String, dynamic> json) {
    final sectionIds = (json['section_ids'] as List? ?? const [])
        .map((value) => value.toString())
        .where((value) => value.isNotEmpty)
        .toList(growable: false);
    return _ReportGenerationState(
      sectionIds: sectionIds,
      scopeKey: '${json['scope_key'] ?? ''}',
      finalizeRunId: '${json['finalize_run_id'] ?? ''}'.trim(),
      ready: true,
      readinessMessage: '',
      queued: 0,
      running: 0,
      completed: 0,
      failed: 0,
      retrying: 0,
      reportTotal: 0,
      generated: 0,
      reportFailed: 0,
    ).withProgress(json);
  }

  int get taskTotal => queued + running + completed + failed;
  bool get isActive => queued > 0 || running > 0;
  bool get hasFailures => failed > 0 || reportFailed > 0;

  _ReportGenerationState withProgress(Map<String, dynamic> json) {
    final tasks = Map<String, dynamic>.from(
      json['task_counts'] as Map? ?? const {},
    );
    final artifacts = Map<String, dynamic>.from(
      json['artifact_counts'] as Map? ?? const {},
    );
    int number(Map<String, dynamic> map, String key) =>
        (map[key] as num?)?.toInt() ?? int.tryParse('${map[key] ?? 0}') ?? 0;
    return _ReportGenerationState(
      sectionIds: sectionIds,
      scopeKey: scopeKey,
      finalizeRunId: finalizeRunId,
      ready: ready,
      readinessMessage: readinessMessage,
      queued: number(tasks, 'queued'),
      running: number(tasks, 'running'),
      completed: number(tasks, 'completed'),
      failed: number(tasks, 'failed'),
      retrying: number(tasks, 'retryable_failed'),
      reportTotal: number(artifacts, 'total'),
      generated: number(artifacts, 'generated'),
      reportFailed: number(artifacts, 'failed'),
      failureMessages: (json['failure_messages'] as List? ?? const [])
          .map((value) => value.toString())
          .toList(),
    );
  }
}

class _PublishResultsPanel extends StatefulWidget {
  final String showId;
  final String showName;

  const _PublishResultsPanel({required this.showId, required this.showName});

  @override
  State<_PublishResultsPanel> createState() => _PublishResultsPanelState();
}

class _PublishResultsPanelState extends State<_PublishResultsPanel> {
  bool _loading = true;
  bool _sending = false;
  String? _error;
  List<ReportArtifactSummary> _artifacts = const [];
  List<Map<String, dynamic>> _sections = const [];
  String _scopeId = 'all';
  final _additionalMessageController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _loadArtifacts();
  }

  @override
  void dispose() {
    _additionalMessageController.dispose();
    super.dispose();
  }

  Future<List<Map<String, dynamic>>> _loadAllArtifacts() async {
    final rows = <Map<String, dynamic>>[];
    for (var offset = 0; ; offset += 500) {
      final page = await ringMasterClient
          .from('show_report_artifacts')
          .select(
            'id,show_id,finalize_run_id,report_name,artifact_status,file_name,storage_bucket,storage_path,generated_at,is_current,scope_key,section_ids,generation,created_at,error_count,metadata',
          )
          .eq('show_id', widget.showId)
          .eq('is_current', true)
          .order('id')
          .range(offset, offset + 499);
      rows.addAll(page);
      if (page.length < 500) return rows;
    }
  }

  Future<void> _loadArtifacts() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final responses = await Future.wait<dynamic>([
        _loadAllArtifacts(),
        ringMasterClient
            .from('show_sections')
            .select('id,display_name,kind,letter,sort_order')
            .eq('show_id', widget.showId)
            .eq('is_enabled', true)
            .order('sort_order')
            .order('letter'),
      ]);
      final artifacts = (responses[0] as List)
          .map(
            (row) => ReportArtifactSummary.fromJson(
              Map<String, dynamic>.from(row as Map),
            ),
          )
          .toList();
      final exhibitorIds = artifacts
          .where(
            (artifact) =>
                artifact.reportName == 'exhibitor_report' ||
                artifact.reportName == 'legs',
          )
          .map((artifact) => artifact.metadata['exhibitor_id']?.toString())
          .whereType<String>()
          .map((id) => id.trim())
          .where((id) => id.isNotEmpty)
          .toSet()
          .toList();
      if (exhibitorIds.isNotEmpty) {
        final rows = <Map<String, dynamic>>[];
        for (var offset = 0; offset < exhibitorIds.length; offset += 100) {
          rows.addAll(
            await ringMasterClient
                .from('exhibitors')
                .select('id,email')
                .inFilter('id', exhibitorIds.skip(offset).take(100).toList()),
          );
        }
        if (exhibitorIds.any((id) => !rows.any((row) => row['id'] == id))) {
          throw StateError(
            'Some exhibitor contact details could not be loaded. Refresh before sending reports.',
          );
        }
        final emailsByExhibitorId = <String, String>{
          for (final raw in rows)
            raw['id']?.toString().trim() ?? '': (raw['email'] ?? '')
                .toString()
                .trim(),
        }..removeWhere((id, email) => id.isEmpty);
        final contacts = {
          for (final entry in emailsByExhibitorId.entries)
            entry.key: <String, dynamic>{'email': entry.value},
        };
        for (final artifact in artifacts) {
          final email = exhibitorReportRecipient(artifact.metadata, contacts);
          if (contacts.containsKey(
            '${artifact.metadata['exhibitor_id'] ?? ''}',
          )) {
            artifact.metadata['exhibitor_email'] = email ?? '';
            artifact.metadata.remove('email');
          }
        }
      }
      if (!mounted) return;
      setState(() {
        _artifacts = artifacts;
        _sections = (responses[1] as List)
            .map((row) => Map<String, dynamic>.from(row as Map))
            .toList();
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = closeoutReportStatusErrorMessage(error);
      });
    }
  }

  int _generatedWhere(bool Function(ReportArtifactSummary artifact) test) =>
      _artifacts
          .where((artifact) => artifact.artifactStatus == 'generated')
          .where(test)
          .length;

  bool _inScope(ReportArtifactSummary artifact) =>
      _scopeId == 'all' ||
      artifact.sectionIds.contains(_scopeId) ||
      artifact.metadata['section_id']?.toString() == _scopeId;

  String _sectionLabel(Map<String, dynamic> section) {
    final name = section['display_name']?.toString().trim() ?? '';
    if (name.isNotEmpty) return name;
    final kind = section['kind']?.toString().trim() ?? 'Show';
    final letter = section['letter']?.toString().trim() ?? '';
    return letter.isEmpty ? kind : '$kind $letter';
  }

  String? _recipientEmail(
    ReportArtifactSummary artifact, {
    required bool clubs,
  }) {
    final value =
        (clubs
                ? artifact.metadata['sweepstakes_email']
                : artifact.metadata['exhibitor_email'] ??
                      artifact.metadata['email'])
            ?.toString()
            .trim()
            .toLowerCase();
    return value?.isEmpty ?? true ? null : value;
  }

  Map<String, List<ReportArtifactSummary>> _deliveryGroups(
    List<ReportArtifactSummary> artifacts, {
    required bool clubs,
  }) {
    final groups = <String, List<ReportArtifactSummary>>{};
    for (final artifact in artifacts) {
      final email = _recipientEmail(artifact, clubs: clubs);
      if (email == null) continue;

      // Club packages are keyed by the club identity as well as its address.
      // This keeps reports for two different clubs separate when they happen
      // to share one mailbox, while grouping every report for one club.
      final metadata = artifact.metadata;
      final clubKey = [
        metadata['sanctioning_body'],
        metadata['club_name'],
        metadata['breed_name'],
        metadata['species'],
        email,
      ].map((value) => value?.toString().trim().toLowerCase() ?? '').join('|');
      final key = clubs ? clubKey : email;
      groups.putIfAbsent(key, () => []).add(artifact);
    }
    return groups;
  }

  Future<void> _sendReports({required bool clubs}) async {
    await _loadArtifacts();
    if (!mounted || _error != null) return;
    final wsgService = WsgHostReportService();
    List<WsgHostReport> wsgReports = const [];
    var wsgLookupFailed = false;
    if (clubs && _scopeId == 'all' && !AppSession.supportReadOnly) {
      try {
        wsgReports = (await wsgService.reports(
          widget.showId,
        )).where((report) => report.readyToSend).toList();
      } catch (error) {
        // Club reports are also available to staff without contest access.
        wsgLookupFailed =
            error is! PostgrestException ||
            !const {'42501', 'PGRST202'}.contains(error.code);
      }
      if (!mounted) return;
    }
    if (!clubs &&
        _artifacts.any(
          (a) =>
              _inScope(a) &&
              (a.reportName == 'exhibitor_report' || a.reportName == 'legs') &&
              _recipientEmail(a, clubs: false) == null,
        )) {
      final proceed = await showManualReportDelivery(
        context,
        showId: widget.showId,
        sectionId: _scopeId == 'all' ? null : _scopeId,
        beforeEmail: true,
      );
      if (!proceed || !mounted) return;
      await _loadArtifacts();
      if (!mounted || _error != null) return;
    }
    final additionalMessage = _additionalMessageController.text.trim();
    final eligible = _artifacts
        .where((artifact) => artifact.artifactStatus == 'generated')
        .where(_inScope)
        .where(
          (artifact) => clubs
              ? artifact.metadata['sweepstakes_email']
                            ?.toString()
                            .trim()
                            .isNotEmpty ==
                        true &&
                    artifact.reportName != 'arba_report'
              : artifact.metadata['exhibitor_email']
                            ?.toString()
                            .trim()
                            .isNotEmpty ==
                        true &&
                    (artifact.reportName == 'exhibitor_report' ||
                        artifact.reportName == 'legs'),
        )
        .toList();
    if (eligible.isEmpty && wsgReports.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            wsgLookupFailed
                ? 'Unable to check whether NARBC host reports are ready. Try again.'
                : 'No generated ${clubs ? 'club' : 'exhibitor'} reports are ready to send.',
          ),
        ),
      );
      return;
    }
    final groups = _deliveryGroups(eligible, clubs: clubs);
    final recipientCount = groups.length;
    final wsgDescription = wsgLookupFailed
        ? '\n\nNARBC host report status is unavailable. This send includes the club report packages.'
        : wsgReports.isEmpty
        ? ''
        : '\n\nNARBC host reports will also be emailed for '
              '${wsgReports.map((report) => '${report.name} (${report.recipient})').join(', ')}.';
    final clubDescription = recipientCount == 0
        ? 'Only the configured NARBC host reports are ready.'
        : 'This will send one email to each of $recipientCount club '
              '${recipientCount == 1 ? 'recipient' : 'recipients'} with that club’s generated report package.';
    final confirmation = await showReportEmailConfirmation(
      context,
      title: 'Send ${clubs ? 'Club' : 'Exhibitor'} Reports?',
      description: clubs
          ? '$clubDescription$wsgDescription'
          : 'This will send one email to each of $recipientCount exhibitor ${recipientCount == 1 ? 'recipient' : 'recipients'}, including their generated reports.',
      sendLabel: 'Send Reports',
      initialMessage: additionalMessage,
      bulk: true,
    );
    if (confirmation == null || !mounted) return;
    setState(() => _sending = true);
    _activeDeliveryProgress.value = _ActiveDeliveryProgress(
      recipientType: clubs ? 'club' : 'exhibitor',
      totalBatches: groups.length + wsgReports.length,
      completedBatches: 0,
    );
    try {
      final emailService = ReportEmailService();
      var successful = 0;
      var skipped = 0;
      var attempted = 0;
      final failedRecipients = <String>[];
      var wsgSent = 0;
      var wsgFailed = 0;
      for (final entry in groups.entries) {
        final recipient = _recipientEmail(entry.value.first, clubs: clubs);
        if (recipient == null) continue;
        attempted++;
        var skippedEmail = false;
        try {
          if (clubs) {
            final result = await emailService.sendClubReportEmail(
              showId: widget.showId,
              artifactIds: entry.value.map((artifact) => artifact.id).toList(),
              to: recipient,
              subject: '${widget.showName} - Club Reports',
              message: confirmation.message,
              forceResend: confirmation.forceResend,
              bulkResend: true,
            );
            skippedEmail = result.alreadySent || result.skipped;
          } else {
            final result = await emailService.sendExhibitorReportEmail(
              showId: widget.showId,
              artifactIds: entry.value.map((artifact) => artifact.id).toList(),
              to: recipient,
              subject: '${widget.showName} - Exhibitor Reports',
              message: confirmation.message,
              allowLegs: true,
              forceResend: confirmation.forceResend,
              bulkResend: true,
            );
            skippedEmail = result.alreadySent || result.skipped;
          }
          if (skippedEmail) {
            skipped++;
          } else {
            successful++;
          }
        } catch (_) {
          // A bad address or provider failure for one recipient must not stop
          // later recipients from receiving their already-generated reports.
          failedRecipients.add(recipient);
        }
        _activeDeliveryProgress.value = _ActiveDeliveryProgress(
          recipientType: clubs ? 'club' : 'exhibitor',
          totalBatches: groups.length + wsgReports.length,
          completedBatches: attempted,
        );
      }
      for (final report in wsgReports) {
        try {
          if (await wsgService.sendWithClubReports(widget.showId, report)) {
            wsgSent++;
          } else {
            skipped++;
          }
        } catch (_) {
          wsgFailed++;
        }
        _activeDeliveryProgress.value = _ActiveDeliveryProgress(
          recipientType: 'club',
          totalBatches: groups.length + wsgReports.length,
          completedBatches: ++attempted,
        );
      }
      // Record the delivery attempt as soon as at least one batch was handed
      // off successfully. Individual failures remain visible in delivery
      // history and do not erase the date required by final closeout.
      if (successful > 0) {
        await ringMasterClient.from('show_closeout_state').upsert({
          'show_id': widget.showId,
          clubs ? 'club_reports_sent_at' : 'exhibitor_emails_sent_at':
              DateTime.now().toUtc().toIso8601String(),
        });
      }
      if (!mounted) return;
      final recipientLabel = clubs ? 'club' : 'exhibitor';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            (failedRecipients.isEmpty
                    ? '$successful $recipientLabel email batch${successful == 1 ? '' : 'es'} sent; $skipped skipped.'
                    : '$successful $recipientLabel email batch${successful == 1 ? '' : 'es'} sent; $skipped skipped; ${failedRecipients.length} failed. Review Report Delivery History.') +
                (wsgSent > 0 ? ' $wsgSent NARBC host report(s) sent.' : '') +
                (wsgFailed > 0
                    ? ' $wsgFailed WSG report(s) could not be sent. Review Manage Contests.'
                    : ''),
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Report send failed: $error')));
    } finally {
      _activeDeliveryProgress.value = null;
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final exhibitorReports = _generatedWhere(
      (artifact) =>
          _inScope(artifact) &&
          _recipientEmail(artifact, clubs: false) != null &&
          (artifact.reportName == 'exhibitor_report' ||
              artifact.reportName == 'legs'),
    );
    final clubReports = _generatedWhere(
      (artifact) =>
          _inScope(artifact) &&
          (artifact.reportName == 'sweepstakes_report' ||
              artifact.metadata['club_name'] != null),
    );
    final clubRecipients = _deliveryGroups(
      _artifacts
          .where((artifact) => artifact.artifactStatus == 'generated')
          .where(_inScope)
          .where((artifact) => artifact.reportName != 'arba_report')
          .where((artifact) => _recipientEmail(artifact, clubs: true) != null)
          .toList(),
      clubs: true,
    ).length;
    return _PreviewCard(
      title: 'Send Results',
      subtitle:
          'Review the generated report package and intended recipients before sending.',
      children: [
        if (_loading)
          const Center(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: CircularProgressIndicator(),
            ),
          )
        else if (_error != null)
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Unable to load publish results: '
                '${closeoutReportStatusErrorMessage(_error!)}',
              ),
              OutlinedButton.icon(
                onPressed: _loadArtifacts,
                icon: const Icon(Icons.refresh),
                label: const Text('Retry'),
              ),
            ],
          )
        else ...[
          SavedShowEmailCopyField(
            key: ValueKey(widget.showId),
            showId: widget.showId,
            preference: ShowEmailCopyPreference.closeoutReports,
            title: 'Please copy me when sending reports',
            description:
                'Receive a blind copy of exhibitor, club, and ARBA reports.',
            loadSuggestedAddress: _loadCloseoutSecretaryEmail,
            enabled: !_sending && !AppSession.supportReadOnly,
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            initialValue: _scopeId,
            decoration: const InputDecoration(
              labelText: 'Send scope',
              border: OutlineInputBorder(),
            ),
            items: [
              const DropdownMenuItem(value: 'all', child: Text('All shows')),
              ..._sections.map(
                (section) => DropdownMenuItem(
                  value: section['id']?.toString(),
                  child: Text(_sectionLabel(section)),
                ),
              ),
            ],
            onChanged: (value) => setState(() => _scopeId = value ?? 'all'),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _additionalMessageController,
            maxLines: 3,
            decoration: const InputDecoration(
              labelText: 'Optional message from the show secretary',
              hintText:
                  'Add a note to include with every selected report email.',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          _PublishTargetTile(
            icon: Icons.people_outline,
            title: 'Exhibitors',
            detail:
                '$exhibitorReports generated report files are ready for email. Exhibitors without email are listed under Print/mail reports.',
            buttonLabel: 'Send Exhibitor Reports',
            onPressed: _sending ? null : () => _sendReports(clubs: false),
          ),
          OutlinedButton.icon(
            onPressed: _sending
                ? null
                : () => showManualReportDelivery(
                    context,
                    showId: widget.showId,
                    sectionId: _scopeId == 'all' ? null : _scopeId,
                  ),
            icon: const Icon(Icons.print),
            label: const Text('Print/mail reports and delivery status'),
          ),
          _PublishTargetTile(
            icon: Icons.groups_outlined,
            title: 'Clubs',
            detail:
                '$clubRecipients club recipient${clubRecipients == 1 ? '' : 's'} would receive $clubReports generated report file${clubReports == 1 ? '' : 's'} for this show.',
            buttonLabel: 'Send Club Reports',
            onPressed: _sending ? null : () => _sendReports(clubs: true),
          ),
          const SizedBox(height: 8),
          const Text(
            'Each send requires confirmation. Step 7 will show each result.',
          ),
        ],
      ],
    );
  }
}

class _PublishTargetTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String detail;
  final String buttonLabel;
  final VoidCallback? onPressed;

  const _PublishTargetTile({
    required this.icon,
    required this.title,
    required this.detail,
    required this.buttonLabel,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final button = OutlinedButton.icon(
        onPressed: onPressed,
        icon: const Icon(Icons.send_outlined),
        label: Text(buttonLabel),
      );
      final narrow = constraints.maxWidth < 480;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(icon),
            title: Text(title),
            subtitle: Text(detail),
            trailing: narrow ? null : button,
          ),
          if (narrow) button,
        ],
      );
    },
  );
}

class _DeliveryStatusPanel extends StatefulWidget {
  final String showId;
  const _DeliveryStatusPanel({required this.showId});

  @override
  State<_DeliveryStatusPanel> createState() => _DeliveryStatusPanelState();
}

class _DeliveryStatusPanelState extends State<_DeliveryStatusPanel> {
  Timer? _poller;
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _deliveries = const [];
  Map<String, Map<String, dynamic>> _artifactMetadata = const {};
  Map<String, String> _artifactFileNames = const {};
  Map<String, Map<String, String>> _currentExhibitors = const {};
  final Set<String> _retryingDeliveryKeys = <String>{};
  final _search = TextEditingController();
  int _page = 0;
  static const _pageSize = 10;

  @override
  void initState() {
    super.initState();
    _activeDeliveryProgress.addListener(_onActiveDeliveryChanged);
    _load();
  }

  @override
  void dispose() {
    _poller?.cancel();
    _activeDeliveryProgress.removeListener(_onActiveDeliveryChanged);
    _search.dispose();
    super.dispose();
  }

  void _onActiveDeliveryChanged() {
    if (!mounted) return;
    if (_activeDeliveryProgress.value != null) {
      _poller ??= Timer.periodic(const Duration(seconds: 3), (_) => _load());
    }
    setState(() {});
  }

  bool _loadInFlight = false;

  Future<void> _load() async {
    if (_loadInFlight) return;
    _loadInFlight = true;
    try {
      final data = await loadDeliveryStatus(ringMasterClient, widget.showId);
      final allRows = data.deliveries;
      final artifactRows = data.artifacts;
      final currentExhibitors = <String, Map<String, String>>{};
      {
        for (final row in data.exhibitors) {
          final id = (row['id'] ?? '').toString().trim();
          if (id.isEmpty) continue;
          final displayName = (row['display_name'] ?? '').toString().trim();
          final firstName = (row['first_name'] ?? '').toString().trim();
          final lastName = (row['last_name'] ?? '').toString().trim();
          currentExhibitors[id] = {
            'email': (row['email'] ?? '').toString().trim().toLowerCase(),
            'name': displayName.isNotEmpty
                ? displayName
                : [
                    firstName,
                    lastName,
                  ].where((value) => value.isNotEmpty).join(' '),
          };
        }
      }
      if (!mounted) return;
      final deliveries = allRows;
      final active = deliveries.any((row) {
        final status = (row['delivery_status'] ?? '').toString().toLowerCase();
        return status == 'pending' ||
            status == 'sending' ||
            status == 'processing';
      });
      setState(() {
        _deliveries = deliveries;
        _artifactMetadata = {
          for (final artifact in artifactRows)
            artifact['id']?.toString() ?? '': Map<String, dynamic>.from(
              (artifact['metadata'] as Map?) ?? const {},
            ),
        };
        _artifactFileNames = {
          for (final artifact in artifactRows)
            artifact['id']?.toString() ?? '': (artifact['file_name'] ?? '')
                .toString()
                .trim(),
        }..removeWhere((id, fileName) => id.isEmpty || fileName.isEmpty);
        _currentExhibitors = currentExhibitors;
        _loading = false;
        _error = null;
      });
      if (active || _activeDeliveryProgress.value != null) {
        _poller ??= Timer.periodic(const Duration(seconds: 3), (_) => _load());
      } else {
        _poller?.cancel();
        _poller = null;
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = closeoutReportStatusErrorMessage(error);
      });
    } finally {
      _loadInFlight = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final batchProgress = _activeDeliveryProgress.value;
    final groupedDeliveries = groupReportDeliveriesForDisplay(_deliveries);
    final resolvedFailureKeys = resolvedReportDeliveryFailureKeys(
      groupedDeliveries,
    );
    final total = groupedDeliveries.length;
    final sent = groupedDeliveries.where((group) {
      return group.any(
        (row) => const [
          'sent',
          'delivered',
          'opened',
          'clicked',
        ].contains((row['delivery_status'] ?? '').toString().toLowerCase()),
      );
    }).length;
    final active = groupedDeliveries.where((group) {
      return group.any(
        (row) => const [
          'pending',
          'sending',
          'processing',
        ].contains((row['delivery_status'] ?? '').toString().toLowerCase()),
      );
    }).length;
    final filtered =
        groupedDeliveries.where((group) {
          final query = _search.text.trim().toLowerCase();
          if (query.isEmpty) return true;
          return group.any((row) {
            final artifactId = (row['artifact_id'] ?? '').toString();
            return '${_deliveryType(row)} ${row['recipient_name'] ?? ''} ${row['recipient_email'] ?? ''} ${row['report_name'] ?? ''} ${_artifactFileNames[artifactId] ?? ''}'
                .toLowerCase()
                .contains(query);
          });
        }).toList()..sort(
          (a, b) => compareReportDeliveryGroupsForDisplay(
            a,
            b,
            resolvedFailureKeys: resolvedFailureKeys,
          ),
        );
    final pageCount = (filtered.length / _pageSize).ceil().clamp(1, 1 << 20);
    final currentPage = _page.clamp(0, pageCount - 1);
    final pageRows = filtered
        .skip(currentPage * _pageSize)
        .take(_pageSize)
        .toList();
    return _PreviewCard(
      title: 'Report Delivery Status',
      subtitle: active > 0 || batchProgress != null
          ? 'Delivery is in progress and refreshes every few seconds.'
          : 'Live delivery history. Correct a recipient address, then retry the failed report package here.',
      children: [
        OutlinedButton.icon(
          onPressed: () =>
              showManualReportDelivery(context, showId: widget.showId),
          icon: const Icon(Icons.local_post_office_outlined),
          label: const Text('Print/mail outstanding and delivery status'),
        ),

        if (_loading)
          const Center(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: CircularProgressIndicator(),
            ),
          )
        else if (_error != null)
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Unable to load delivery status: '
                '${closeoutReportStatusErrorMessage(_error!)}',
              ),
              OutlinedButton.icon(
                onPressed: _load,
                icon: const Icon(Icons.refresh),
                label: const Text('Retry'),
              ),
            ],
          )
        else if (total == 0)
          const Text('No report deliveries have been recorded yet.')
        else ...[
          if (batchProgress != null) ...[
            LinearProgressIndicator(value: batchProgress.progress),
            const SizedBox(height: 8),
            Text(
              '${batchProgress.completedBatches} of ${batchProgress.totalBatches} '
              '${batchProgress.recipientType} email batches sent',
            ),
            const SizedBox(height: 8),
          ] else if (active > 0) ...[
            LinearProgressIndicator(value: sent / total),
            const SizedBox(height: 8),
            Text('$sent of $total deliveries sent • $active in progress'),
            const SizedBox(height: 8),
          ],
          TextField(
            controller: _search,
            decoration: const InputDecoration(
              labelText: 'Search deliveries',
              prefixIcon: Icon(Icons.search),
              border: OutlineInputBorder(),
            ),
            onChanged: (_) => setState(() => _page = 0),
          ),
          const SizedBox(height: 8),
          ...pageRows.map(
            (group) => _deliveryTile(
              group,
              fixedAndResent: resolvedFailureKeys.contains(
                reportDeliveryGroupKey(group),
              ),
            ),
          ),
          if (filtered.length > _pageSize)
            Row(
              children: [
                Text('Page ${currentPage + 1} of $pageCount'),
                const Spacer(),
                AccessibleIconButton(
                  tooltip: 'Previous page',
                  onPressed: currentPage == 0
                      ? null
                      : () => setState(() => _page = currentPage - 1),
                  icon: const Icon(Icons.chevron_left),
                ),
                AccessibleIconButton(
                  tooltip: 'Next page',
                  onPressed: currentPage >= pageCount - 1
                      ? null
                      : () => setState(() => _page = currentPage + 1),
                  icon: const Icon(Icons.chevron_right),
                ),
              ],
            ),
        ],
      ],
    );
  }

  Widget _deliveryTile(
    List<Map<String, dynamic>> packageRows, {
    required bool fixedAndResent,
  }) {
    final row = packageRows.first;
    final status = (row['delivery_status'] ?? 'unknown').toString();
    final normalized = status.toLowerCase();
    final failed = const [
      'failed',
      'bounced',
      'complained',
      'suppressed',
    ].contains(normalized);
    final pending = const [
      'pending',
      'sending',
      'processing',
    ].contains(normalized);
    final needsAttention = failed && !fixedAndResent;
    final color = fixedAndResent
        ? Colors.grey
        : failed
        ? Colors.red
        : pending
        ? Colors.orange
        : Colors.green;
    final recipient =
        (row['recipient_name'] ?? row['recipient_email'] ?? 'Recipient')
            .toString();
    final rawReason = (row['error_message'] ?? '').toString().trim();
    final metadata =
        _artifactMetadata[row['artifact_id']?.toString()] ?? const {};
    final exhibitorId = (metadata['exhibitor_id'] ?? '').toString().trim();
    final currentExhibitor = _currentExhibitors[exhibitorId];
    final currentEmail = (currentExhibitor?['email'] ?? '').trim();
    final previousEmail = (row['recipient_email'] ?? '').toString().trim();
    final hasCurrentEmail = currentEmail.contains('@');
    final addressNote = !needsAttention || !hasCurrentEmail
        ? ''
        : currentEmail.toLowerCase() == previousEmail.toLowerCase()
        ? 'Current saved address: $currentEmail.'
        : 'Saved address corrected to $currentEmail. Ready to retry.';
    final reason = fixedAndResent
        ? hasCurrentEmail
              ? 'The report package was successfully resent to $currentEmail.'
              : 'The corrected report package was successfully resent.'
        : failed
        ? [
            friendlyDeliveryFailureMessage(rawReason),
            if (addressNote.isNotEmpty) addressNote,
          ].join('\n')
        : rawReason;
    final sentAt = row['sent_at'];
    final timestamp = _formatDeliveryTime(sentAt ?? row['created_at']);
    final retryKey = _deliveryRetryKey(row);
    final retrying = _retryingDeliveryKeys.contains(retryKey);
    final fileNames =
        packageRows
            .map((candidate) {
              final artifactId = (candidate['artifact_id'] ?? '').toString();
              final fileName = _artifactFileNames[artifactId]?.trim() ?? '';
              return fileName.isNotEmpty
                  ? fileName
                  : (candidate['report_name'] ?? 'Report').toString();
            })
            .toSet()
            .toList()
          ..sort();
    return _DeliveryTile(
      icon: fixedAndResent
          ? Icons.mark_email_read_outlined
          : failed
          ? Icons.error_outline
          : pending
          ? Icons.schedule_outlined
          : Icons.check_circle_outline,
      color: color,
      status: fixedAndResent
          ? '${_deliveryType(row)} • Fixed and resent — $recipient'
          : '${_deliveryType(row)} • $status — $recipient',
      reason: reason.isEmpty
          ? pending
                ? 'The delivery provider is still processing this message.'
                : 'Accepted by the recipient mail server.'
          : reason,
      timestamp: timestamp.isEmpty
          ? null
          : '${sentAt == null ? 'Created' : 'Sent'}: $timestamp',
      fileNames: fileNames,
      showRetry: needsAttention,
      needsResend: needsAttention,
      retrying: retrying,
      retryTooltip: hasCurrentEmail
          ? 'Send the failed report package to $currentEmail.'
          : 'Correct the exhibitor\'s saved email address before retrying.',
      onRetry: needsAttention && hasCurrentEmail && !retrying
          ? () => _retryDelivery(
              packageRows,
              currentEmail,
              currentExhibitor?['name'],
            )
          : null,
    );
  }

  String _deliveryRetryKey(Map<String, dynamic> row) {
    final providerId = (row['provider_message_id'] ?? '').toString().trim();
    if (providerId.isNotEmpty) return 'provider:$providerId';
    return 'delivery:${row['id']}';
  }

  Future<void> _retryDelivery(
    List<Map<String, dynamic>> packageRows,
    String currentEmail,
    String? currentName,
  ) async {
    final row = packageRows.first;
    final retryKey = _deliveryRetryKey(row);
    final artifactIds = packageRows
        .map((candidate) => (candidate['artifact_id'] ?? '').toString().trim())
        .where((id) => id.isNotEmpty)
        .toSet()
        .toList();
    if (artifactIds.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('The original report package is no longer available.'),
        ),
      );
      return;
    }

    final oldEmail = (row['recipient_email'] ?? '').toString().trim();
    final changed = oldEmail.toLowerCase() != currentEmail.toLowerCase();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Retry exhibitor reports?'),
        content: Text(
          changed
              ? 'The saved address was changed from $oldEmail to $currentEmail. Send all ${artifactIds.length} report files to the corrected address?'
              : 'Send all ${artifactIds.length} report files again to $currentEmail?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Retry Send'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _retryingDeliveryKeys.add(retryKey));
    try {
      final result = await ReportEmailService().sendExhibitorReportEmail(
        showId: widget.showId,
        artifactIds: artifactIds,
        to: currentEmail,
        recipientName: currentName,
        subject: (row['subject'] ?? '').toString().trim(),
        allowLegs: packageRows.any(
          (candidate) => candidate['report_name']?.toString() == 'legs',
        ),
        forceResend: true,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            result.skipped
                ? 'No email sent; there are no leg certificates to deliver.'
                : 'Reports resent to $currentEmail.',
          ),
        ),
      );
      await _load();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Unable to retry this email: $error')),
      );
    } finally {
      if (mounted) {
        setState(() => _retryingDeliveryKeys.remove(retryKey));
      }
    }
  }

  String _formatDeliveryTime(Object? value) {
    final dateTime = DateTime.tryParse(value?.toString() ?? '')?.toLocal();
    if (dateTime == null) return '';
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    final hour = dateTime.hour % 12 == 0 ? 12 : dateTime.hour % 12;
    final minute = dateTime.minute.toString().padLeft(2, '0');
    final meridiem = dateTime.hour >= 12 ? 'PM' : 'AM';
    return '${months[dateTime.month - 1]} ${dateTime.day}, ${dateTime.year} at $hour:$minute $meridiem';
  }

  String _deliveryType(Map<String, dynamic> row) {
    final report = (row['report_name'] ?? '').toString();
    if (report == 'arba_report') return 'ARBA';
    final metadata =
        _artifactMetadata[row['artifact_id']?.toString()] ?? const {};
    final type =
        '${metadata['club_type'] ?? metadata['sanctioning_body'] ?? metadata['club_kind'] ?? ''}'
            .toLowerCase();
    if (type.contains('national')) return 'National Breed Club';
    if (type.contains('state breed')) return 'State Breed Club';
    if (type.contains('state')) return 'State Club';
    return report == 'exhibitor_report' || report == 'legs'
        ? 'Exhibitor'
        : 'National Breed Club';
  }
}

class _DeliveryTile extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String status;
  final String reason;
  final String? timestamp;
  final List<String> fileNames;
  final bool showRetry;
  final bool needsResend;
  final bool retrying;
  final String retryTooltip;
  final VoidCallback? onRetry;
  const _DeliveryTile({
    required this.icon,
    required this.color,
    required this.status,
    required this.reason,
    required this.timestamp,
    required this.fileNames,
    required this.showRetry,
    required this.needsResend,
    required this.retrying,
    required this.retryTooltip,
    required this.onRetry,
  });
  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.symmetric(vertical: 2),
    decoration: needsResend
        ? BoxDecoration(
            color: Theme.of(context).colorScheme.errorContainer,
            borderRadius: BorderRadius.circular(8),
          )
        : null,
    child: ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 8),
      leading: Icon(icon, color: color),
      title: Text(status),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(reason),
          const SizedBox(height: 4),
          Text(
            '${fileNames.length} file${fileNames.length == 1 ? '' : 's'} in this email:',
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          ...fileNames.map((fileName) => Text('• $fileName')),
          if (timestamp != null) ...[
            const SizedBox(height: 4),
            Text(timestamp!),
          ],
        ],
      ),
      trailing: showRetry
          ? Tooltip(
              message: retryTooltip,
              child: OutlinedButton(
                onPressed: retrying ? null : onRetry,
                child: retrying
                    ? const SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('Retry / resend'),
              ),
            )
          : null,
    ),
  );
}

typedef _ArbaReportVersion = (String artifactId, int generation);

_ArbaReportVersion _arbaReportVersion(ReportArtifactSummary report) =>
    (report.id, report.generation);

Future<List<ReportArtifactSummary>> _loadCurrentArbaReports(
  String showId,
) async {
  final rows = await ringMasterClient
      .from('show_report_artifacts')
      .select(
        'id,show_id,finalize_run_id,report_name,artifact_status,file_name,storage_bucket,storage_path,generated_at,is_current,scope_key,section_ids,generation,created_at,error_count,metadata',
      )
      .eq('show_id', showId)
      .eq('report_name', 'arba_report')
      .eq('is_current', true)
      .order('generated_at', ascending: false)
      .order('created_at', ascending: false);
  final seenSections = <String>{};
  return rows.map(ReportArtifactSummary.fromJson).where((report) {
    final sectionId = report.metadata['section_id']?.toString().trim();
    return seenSections.add(
      sectionId == null || sectionId.isEmpty ? report.id : sectionId,
    );
  }).toList();
}

class _FinalCloseoutPreviewPanel extends StatefulWidget {
  final String showId;
  final String showName;
  final VoidCallback onArbaReportsChanged;

  const _FinalCloseoutPreviewPanel({
    required this.showId,
    required this.showName,
    required this.onArbaReportsChanged,
  });

  @override
  State<_FinalCloseoutPreviewPanel> createState() =>
      _FinalCloseoutPreviewPanelState();
}

class _FinalCloseoutPreviewPanelState
    extends State<_FinalCloseoutPreviewPanel> {
  bool _loading = true;
  bool _savingLock = false;
  bool _downloadingLockedData = false;
  bool _isLocked = false;
  bool _isFinalized = false;
  String? _error;
  _FinalCloseoutReadiness? _readiness;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final sections = await ringMasterClient
          .from('show_sections')
          .select('id')
          .eq('show_id', widget.showId)
          .eq('is_enabled', true)
          .order('sort_order')
          .order('letter');
      final sectionIds =
          (sections as List)
              .map((row) => (row as Map)['id']?.toString().trim() ?? '')
              .where((id) => id.isNotEmpty)
              .toList()
            ..sort();
      if (sectionIds.isEmpty) {
        throw StateError('No enabled show sections found.');
      }
      final values = await Future.wait<Object?>([
        retryTransient(
          () => ringMasterClient.rpc(
            'get_closeout_dashboard_scoped_for_species',
            params: {
              'p_show_id': widget.showId,
              'p_scope_key': '${widget.showId}:${sectionIds.join(',')}',
              'p_section_ids': sectionIds,
              'p_artifact_limit': 1,
              'p_artifact_offset': 0,
              'p_species_filter': null,
            },
          ),
        ),
        ringMasterClient
            .from('show_arba_report_details')
            .select(
              'secretary_name,secretary_address,secretary_email,secretary_phone,superintendent_name,superintendent_arba_number,sweepstakes_issue,sweepstakes_club,official_protest,arba_report_filed',
            )
            .eq('show_id', widget.showId)
            .maybeSingle(),
        _loadCurrentArbaReports(widget.showId),
        ringMasterClient
            .from('show_closeout_state')
            .select('exhibitor_emails_sent_at,club_reports_sent_at')
            .eq('show_id', widget.showId)
            .maybeSingle(),
        ringMasterClient
            .from('shows')
            .select('is_locked,finalized_at')
            .eq('id', widget.showId)
            .maybeSingle(),
      ]);
      if (!mounted) return;
      setState(() {
        _readiness = _FinalCloseoutReadiness.fromJson(
          dashboard: Map<String, dynamic>.from(values[0] as Map),
          arba: values[1] == null
              ? const <String, dynamic>{}
              : Map<String, dynamic>.from(values[1] as Map),
          arbaReports: values[2] as List<ReportArtifactSummary>,
          exhibitorReportsSentAt:
              (values[3] as Map?)?['exhibitor_emails_sent_at']?.toString(),
          clubReportsSentAt: (values[3] as Map?)?['club_reports_sent_at']
              ?.toString(),
        );
        final show = Map<String, dynamic>.from(values[4] as Map? ?? const {});
        _isLocked = show['is_locked'] == true;
        _isFinalized = (show['finalized_at'] ?? '')
            .toString()
            .trim()
            .isNotEmpty;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = closeoutReportStatusErrorMessage(error);
      });
    }
  }

  Future<void> _toggleShowLock() async {
    if (_savingLock || _isFinalized) return;
    final nextLocked = !_isLocked;
    final confirmed =
        await showDialog<bool>(
          context: context,
          builder: (_) => AlertDialog(
            title: Text(nextLocked ? 'Lock Show?' : 'Unlock Show?'),
            content: Text(
              nextLocked
                  ? 'This will prevent setup changes like sections, fees, judges, sanctions, rules, and show details.\n\nShow data and report files may be retained on the server for up to 1 year.\n\nYou can unlock it at any time.'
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

    setState(() => _savingLock = true);
    try {
      await ringMasterClient
          .from('shows')
          .update({
            'is_locked': nextLocked,
            'locked_at': nextLocked
                ? DateTime.now().toUtc().toIso8601String()
                : null,
          })
          .eq('id', widget.showId);
      if (!mounted) return;
      setState(() => _isLocked = nextLocked);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(nextLocked ? 'Show locked.' : 'Show unlocked.')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Unable to update show lock: $error')),
      );
    } finally {
      if (mounted) setState(() => _savingLock = false);
    }
  }

  Future<void> _downloadLockedShowData() async {
    if (!_isLocked || _downloadingLockedData) return;
    setState(() => _downloadingLockedData = true);
    try {
      await downloadLockedShowDataExport(
        showId: widget.showId,
        showName: widget.showName,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Locked show ZIP downloaded.')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Unable to download locked show data: $error')),
      );
    } finally {
      if (mounted) setState(() => _downloadingLockedData = false);
    }
  }

  @override
  Widget build(BuildContext context) => _PreviewCard(
    title: 'Submit ARBA Report and Lock Show',
    subtitle:
        'Review the final readiness check before ARBA submission and locking the show.',
    children: [
      if (_loading)
        const Center(
          child: Padding(
            padding: EdgeInsets.all(16),
            child: CircularProgressIndicator(),
          ),
        )
      else if (_error != null)
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Unable to load final closeout readiness: '
              '${closeoutReportStatusErrorMessage(_error!)}',
            ),
            OutlinedButton.icon(
              onPressed: _load,
              icon: const Icon(Icons.refresh),
              label: const Text('Retry'),
            ),
          ],
        )
      else if (_readiness != null) ...[
        _FinalReadinessSummary(readiness: _readiness!),
        const SizedBox(height: 16),
        _ArbaReportActions(
          showId: widget.showId,
          showName: widget.showName,
          reports: _readiness!.arbaReports,
          exhibitorReportsSentAt: _readiness!.exhibitorReportsSentAt,
          clubReportsSentAt: _readiness!.clubReportsSentAt,
          onChanged: () async {
            await _load();
            widget.onArbaReportsChanged();
          },
        ),
        const SizedBox(height: 20),
        Text('Lock Show', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 4),
        const Text(
          'Prevent further setup changes before closeout. This will prevent setup changes like sections, fees, judges, sanctions, rules, and show details. You can unlock it at any time.',
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            OutlinedButton.icon(
              onPressed: _savingLock || _isFinalized ? null : _toggleShowLock,
              icon: Icon(
                _isLocked ? Icons.lock_open_outlined : Icons.lock_outline,
              ),
              label: Text(
                _savingLock
                    ? 'Saving…'
                    : _isFinalized
                    ? 'Show Finalized'
                    : _isLocked
                    ? 'Unlock Show'
                    : 'Lock Show',
              ),
            ),
            if (_isLocked)
              FilledButton.icon(
                onPressed: _downloadingLockedData
                    ? null
                    : _downloadLockedShowData,
                icon: const Icon(Icons.download_for_offline_outlined),
                label: Text(
                  _downloadingLockedData
                      ? 'Preparing ZIP…'
                      : 'Download Locked Show Data',
                ),
              ),
          ],
        ),
      ],
    ],
  );
}

class _FinalCloseoutReadiness {
  final List<String> blockingItems;
  final List<String> reviewItems;
  final int reportTotal;
  final int reportsGenerated;
  final int reportsFailed;
  final List<ReportArtifactSummary> arbaReports;
  final String? exhibitorReportsSentAt;
  final String? clubReportsSentAt;

  const _FinalCloseoutReadiness({
    required this.blockingItems,
    required this.reviewItems,
    required this.reportTotal,
    required this.reportsGenerated,
    required this.reportsFailed,
    required this.arbaReports,
    required this.exhibitorReportsSentAt,
    required this.clubReportsSentAt,
  });

  bool get readyToSubmit =>
      blockingItems.isEmpty &&
      reportTotal > 0 &&
      reportsGenerated >= reportTotal &&
      reportsFailed == 0;

  factory _FinalCloseoutReadiness.fromJson({
    required Map<String, dynamic> dashboard,
    required Map<String, dynamic> arba,
    required List<ReportArtifactSummary> arbaReports,
    required String? exhibitorReportsSentAt,
    required String? clubReportsSentAt,
  }) {
    int number(Map<String, dynamic> map, String key) =>
        (map[key] as num?)?.toInt() ?? int.tryParse('${map[key] ?? 0}') ?? 0;
    final results = Map<String, dynamic>.from(
      dashboard['results_readiness'] as Map? ?? const {},
    );
    final artifacts = Map<String, dynamic>.from(
      dashboard['artifact_counts'] as Map? ?? const {},
    );
    final blocking = <String>[];
    for (final entry in <String, String>{
      'missing_placement_count': 'missing placements',
      'missing_judge_count': 'missing judge assignments',
      'duplicate_placement_group_count': 'duplicate placements',
      'missing_final_award_count': 'missing final awards',
      'missing_final_award_judge_count': 'missing final award judges',
      'duplicate_final_award_count': 'duplicate final awards',
      'invalid_final_award_count': 'invalid final awards',
    }.entries) {
      final count = number(results, entry.key);
      if (count > 0) blocking.add('$count ${entry.value}');
    }
    String text(String key) => (arba[key] ?? '').toString().trim();
    for (final entry in <String, String>{
      'secretary_name': 'Show Secretary Name',
      'secretary_address': 'Secretary Address',
      'secretary_email': 'Secretary Email',
      'secretary_phone': 'Secretary Phone',
      'superintendent_name': 'Superintendent Name',
      'superintendent_arba_number': 'Superintendent ARBA Number',
    }.entries) {
      if (text(entry.key).isEmpty) blocking.add('Missing ${entry.value}');
    }
    if (arba['official_protest'] == true && arba['arba_report_filed'] != true) {
      blocking.add('Official protest has not been marked filed with ARBA');
    }
    final review = <String>[];
    if (arba['sweepstakes_issue'] == true) {
      final club = text('sweepstakes_club');
      review.add(
        club.isEmpty
            ? 'Sweepstakes sanction issue needs club details'
            : 'Sweepstakes sanction issue: $club',
      );
    }
    final failed = number(artifacts, 'failed');
    final total = number(artifacts, 'total');
    final generated = number(artifacts, 'generated');
    if (failed > 0) {
      review.add('$failed report${failed == 1 ? '' : 's'} failed to generate');
    }
    if (total > generated + failed) {
      review.add(
        '${total - generated - failed} report${total - generated - failed == 1 ? '' : 's'} still waiting to generate',
      );
    }
    return _FinalCloseoutReadiness(
      blockingItems: blocking,
      reviewItems: review,
      reportTotal: total,
      reportsGenerated: generated,
      reportsFailed: failed,
      arbaReports: arbaReports,
      exhibitorReportsSentAt: exhibitorReportsSentAt,
      clubReportsSentAt: clubReportsSentAt,
    );
  }
}

class _ArbaReportActions extends StatefulWidget {
  final String showId;
  final String showName;
  final List<ReportArtifactSummary> reports;
  final String? exhibitorReportsSentAt;
  final String? clubReportsSentAt;
  final Future<void> Function() onChanged;

  const _ArbaReportActions({
    required this.showId,
    required this.showName,
    required this.reports,
    required this.exhibitorReportsSentAt,
    required this.clubReportsSentAt,
    required this.onChanged,
  });

  @override
  State<_ArbaReportActions> createState() => _ArbaReportActionsState();
}

class _ArbaReportActionsState extends State<_ArbaReportActions> {
  final _reviews = <_ArbaReportVersion, String>{};
  final _downloading = <_ArbaReportVersion>{};
  bool _loadingReviews = true;
  bool _reviewHistoryUnavailable = false;
  bool _queueing = false;
  bool _sending = false;

  bool get _hasDeliveryDates =>
      DateTime.tryParse(widget.exhibitorReportsSentAt ?? '') != null &&
      DateTime.tryParse(widget.clubReportsSentAt ?? '') != null;

  bool _canView(ReportArtifactSummary artifact) =>
      artifact.artifactStatus == 'generated' &&
      artifact.storageBucket?.isNotEmpty == true &&
      artifact.storagePath?.isNotEmpty == true;

  @override
  void initState() {
    super.initState();
    _loadReviews();
  }

  Future<void> _loadReviews() async {
    setState(() {
      _loadingReviews = true;
      _reviewHistoryUnavailable = false;
    });
    try {
      final artifactIds = widget.reports
          .where(_canView)
          .map((r) => r.id)
          .toList();
      if (artifactIds.isEmpty) return;
      final rows = await ringMasterClient
          .from('arba_report_reviews')
          .select('artifact_id,generation,reviewed_at')
          .inFilter('artifact_id', artifactIds);
      if (!mounted) return;
      setState(() {
        for (final row in rows) {
          _reviews[(row['artifact_id'] as String, row['generation'] as int)] =
              row['reviewed_at'] as String;
        }
      });
    } catch (_) {
      if (mounted) setState(() => _reviewHistoryUnavailable = true);
    } finally {
      if (mounted) setState(() => _loadingReviews = false);
    }
  }

  bool get _readyToSend =>
      !AppSession.supportReadOnly &&
      !_loadingReviews &&
      !_reviewHistoryUnavailable &&
      widget.reports.isNotEmpty &&
      widget.reports.every(
        (report) =>
            _canView(report) &&
            _reviews.containsKey(_arbaReportVersion(report)),
      );

  Future<void> _generateReports() async {
    final reportsToQueue = widget.reports.where((report) => !_canView(report));
    if (!_hasDeliveryDates || reportsToQueue.isEmpty) return;
    setState(() => _queueing = true);
    try {
      final runScopeKeys = <String, String>{};
      for (final report in reportsToQueue) {
        final showId = report.showId?.trim() ?? '';
        final runId = report.finalizeRunId?.trim() ?? '';
        if (showId.isEmpty || runId.isEmpty) {
          throw StateError('This ARBA report is missing its closeout scope.');
        }
        final runScopeKey =
            runScopeKeys[runId] ??
            await _loadFinalizeRunScopeKey(showId: showId, runId: runId);
        runScopeKeys[runId] = runScopeKey;
        await ringMasterClient.rpc(
          'requeue_closeout_artifacts',
          params: {
            'p_show_id': showId,
            'p_finalize_run_id': runId,
            'p_scope_key': runScopeKey,
            'p_report_name': 'arba_report',
            'p_artifact_id': report.id,
          },
        );
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('ARBA reports queued for generation.')),
      );
      await widget.onChanged();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Unable to queue ARBA reports: $error')),
      );
    } finally {
      if (mounted) setState(() => _queueing = false);
    }
  }

  Future<String> _loadFinalizeRunScopeKey({
    required String showId,
    required String runId,
  }) async {
    final row = await ringMasterClient
        .from('show_finalize_runs')
        .select('scope_key')
        .eq('id', runId)
        .eq('show_id', showId)
        .maybeSingle();
    final scopeKey = (row?['scope_key'] ?? '').toString().trim();
    if (scopeKey.isEmpty) {
      throw StateError('This ARBA report is missing its finalize run scope.');
    }
    return scopeKey;
  }

  Future<void> _viewReport(ReportArtifactSummary artifact) async {
    final version = _arbaReportVersion(artifact);
    if (!_canView(artifact) || _downloading.contains(version)) return;
    setState(() => _downloading.add(version));
    try {
      final bytes = await ringMasterClient.storage
          .from(artifact.storageBucket!)
          .download(artifact.storagePath!);
      if (bytes.isEmpty) throw StateError('The ARBA report file is empty.');

      // Save after fetching the PDF and before handing it to the browser,
      // which can interrupt pending network requests when it opens the file.
      String? reviewedAt;
      var reviewSaveFailed = false;
      if (!AppSession.supportReadOnly && !_reviews.containsKey(version)) {
        try {
          reviewedAt = await _saveReview(artifact);
        } catch (_) {
          reviewSaveFailed = true;
        }
      }
      await downloadFileBytes(
        bytes,
        fileName: artifact.fileName?.trim().isNotEmpty == true
            ? artifact.fileName!.trim()
            : 'ARBA Report.pdf',
        mimeType: 'application/pdf',
      );
      if (!mounted) return;
      if (reviewedAt != null) {
        final timestamp = reviewedAt;
        setState(() => _reviews[version] = timestamp);
      }
      if (reviewSaveFailed) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'The report opened, but its review could not be saved. Try opening it again.',
            ),
          ),
        );
      }
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Unable to open ARBA report: $error')),
      );
    } finally {
      if (mounted) setState(() => _downloading.remove(version));
    }
  }

  Future<String> _saveReview(ReportArtifactSummary artifact) async {
    // A second opening, including in another tab, keeps the original time.
    final reviews = ringMasterClient.from('arba_report_reviews');
    await reviews.upsert({
      'artifact_id': artifact.id,
      'generation': artifact.generation,
    }, ignoreDuplicates: true);
    final row = await reviews
        .select('reviewed_at')
        .eq('artifact_id', artifact.id)
        .eq('generation', artifact.generation)
        .single();
    return row['reviewed_at'] as String;
  }

  Future<String?> _loadArbaEmailTarget() async {
    final rows = await ringMasterClient
        .from('show_sanctions')
        .select('sweepstakes_email')
        .eq('show_id', widget.showId)
        .ilike('sanctioning_body', 'ARBA');
    for (final raw in rows as List) {
      final email = (raw as Map)['sweepstakes_email']?.toString().trim() ?? '';
      if (email.isNotEmpty) return email;
    }
    return null;
  }

  Future<void> _sendAllArbaReports() async {
    if (_sending || !_readyToSend) return;
    final reviewedReports = widget.reports.map(_arbaReportVersion).toSet();
    final email = await _loadArbaEmailTarget();
    if (!mounted) return;
    if (email == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'No ARBA email is configured. Add the ARBA sweepstakes email to the ARBA sanction record first.',
          ),
        ),
      );
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => Theme(
        data: AppTheme.surfaceDialogTheme(Theme.of(dialogContext)),
        child: AlertDialog(
          title: const Text('Send All ARBA Reports?'),
          content: Text(
            'This will send one email to $email with all ${widget.reports.length} generated ARBA report${widget.reports.length == 1 ? '' : 's'} attached.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Send Reports'),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _sending = true);
    try {
      final currentReports = await _loadCurrentArbaReports(widget.showId);
      if (!mounted) return;
      if (currentReports.length != reviewedReports.length ||
          currentReports.any(
            (report) =>
                !_canView(report) ||
                !reviewedReports.contains(_arbaReportVersion(report)),
          )) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'The ARBA reports changed. Review the new versions before sending.',
            ),
          ),
        );
        await widget.onChanged();
        return;
      }
      _activeDeliveryProgress.value = const _ActiveDeliveryProgress(
        recipientType: 'ARBA',
        totalBatches: 1,
        completedBatches: 0,
      );
      final result = await ReportEmailService().sendArbaReportEmail(
        showId: widget.showId,
        artifactIds: currentReports.map((report) => report.id).toList(),
        to: email,
        subject: '${widget.showName} - ARBA Show Report',
        message:
            'Attached ${widget.reports.length == 1 ? 'is the ARBA show report' : 'are the ARBA show reports'} for ${widget.showName}.',
      );
      if (!mounted) return;
      _activeDeliveryProgress.value = const _ActiveDeliveryProgress(
        recipientType: 'ARBA',
        totalBatches: 1,
        completedBatches: 1,
      );
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            result.alreadySent
                ? 'These ARBA reports were already sent to $email.'
                : '${widget.reports.length} ARBA report${widget.reports.length == 1 ? '' : 's'} sent to $email.',
          ),
        ),
      );
      await widget.onChanged();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Unable to send ARBA reports: $error')),
      );
    } finally {
      _activeDeliveryProgress.value = null;
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final reports = widget.reports;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        border: Border.all(color: Theme.of(context).dividerColor),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('ARBA Report', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 4),
          Text(
            _hasDeliveryDates
                ? 'Exhibitor reports sent: ${_formatDateTime(widget.exhibitorReportsSentAt)}\nClub reports sent: ${_formatDateTime(widget.clubReportsSentAt)}'
                : 'Generate ARBA reports after Step 6 records the exhibitor and club report delivery dates.',
          ),
          const SizedBox(height: 8),
          if (reports.isEmpty)
            const Text('No ARBA reports have been prepared yet.')
          else
            ...reports.map((report) => Text(_arbaReportStatusText(report))),
          const SizedBox(height: 12),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              Tooltip(
                message: _hasDeliveryDates
                    ? 'ARBA reports are generated separately after Step 6.'
                    : 'Record both report-delivery dates in Step 6 first.',
                child: FilledButton.icon(
                  onPressed: _queueing || !_hasDeliveryDates || reports.isEmpty
                      ? null
                      : _generateReports,
                  icon: const Icon(Icons.auto_awesome_outlined),
                  label: Text(
                    _queueing
                        ? 'Queueing ARBA Reports…'
                        : 'Generate ARBA Reports',
                  ),
                ),
              ),
              if (_readyToSend)
                FilledButton.icon(
                  onPressed: _sending ? null : _sendAllArbaReports,
                  icon: const Icon(Icons.send_outlined),
                  label: Text(
                    _sending
                        ? 'Sending ARBA Reports…'
                        : 'Send All ARBA Reports',
                  ),
                ),
            ],
          ),
          if (reports.any(_canView)) ...[
            const SizedBox(height: 12),
            if (_reviewHistoryUnavailable)
              TextButton.icon(
                onPressed: _loadReviews,
                icon: const Icon(Icons.refresh),
                label: const Text('Retry loading saved reviews'),
              )
            else if (_loadingReviews)
              const Text('Checking saved reviews…')
            else
              Text(
                _readyToSend
                    ? 'All current ARBA reports have been viewed.'
                    : 'View any ARBA reports below that have not been reviewed.',
              ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: reports.where(_canView).map((report) {
                final label = arbaSectionDisplayName(metadata: report.metadata);
                final version = _arbaReportVersion(report);
                final viewedAt = _reviews[version];
                final button = OutlinedButton.icon(
                  onPressed: _downloading.contains(version)
                      ? null
                      : () => _viewReport(report),
                  icon: const Icon(Icons.visibility_outlined),
                  label: Text(
                    viewedAt == null ? 'View $label' : 'Viewed $label',
                  ),
                );
                return viewedAt == null
                    ? button
                    : Tooltip(
                        message: 'Viewed ${_formatDateTime(viewedAt)}',
                        child: button,
                      );
              }).toList(),
            ),
          ],
        ],
      ),
    );
  }

  String _formatDateTime(String? value) {
    final dateTime = DateTime.tryParse(value ?? '')?.toLocal();
    if (dateTime == null) return 'Not recorded';
    final hour = dateTime.hour % 12 == 0 ? 12 : dateTime.hour % 12;
    final minute = dateTime.minute.toString().padLeft(2, '0');
    final meridiem = dateTime.hour >= 12 ? 'PM' : 'AM';
    return '${dateTime.month}/${dateTime.day}/${dateTime.year} at $hour:$minute $meridiem';
  }

  String _arbaReportStatusText(ReportArtifactSummary report) {
    final section = arbaSectionDisplayName(metadata: report.metadata);
    if (report.artifactStatus != 'failed') {
      return '$section — '
          '${report.statusLabel}';
    }

    final failure = closeoutFailureDisplay(
      errorCategory: (report.metadata['error_category'] ?? '').toString(),
      metadataLastError: (report.metadata['last_error'] ?? '').toString(),
      metadataErrorMessage: (report.metadata['error_message'] ?? '').toString(),
      sectionLabel: section,
    );
    return '$section — Unable to render: ${failure.message}';
  }
}

class _FinalReadinessSummary extends StatelessWidget {
  final _FinalCloseoutReadiness readiness;

  const _FinalReadinessSummary({required this.readiness});

  @override
  Widget build(BuildContext context) {
    final ready = readiness.readyToSubmit;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: ready ? Colors.green.shade50 : Colors.orange.shade50,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: ready ? Colors.green.shade300 : Colors.orange.shade300,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                ready ? Icons.check_circle_outline : Icons.error_outline,
                color: ready ? Colors.green.shade700 : Colors.orange.shade800,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  ready
                      ? 'Ready for final closeout review'
                      : 'Final closeout needs attention',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            '${readiness.reportsGenerated} of ${readiness.reportTotal} reports generated${readiness.reportsFailed > 0 ? ' • ${readiness.reportsFailed} failed' : ''}',
          ),
          if (readiness.blockingItems.isNotEmpty) ...[
            const SizedBox(height: 12),
            const Text('Must be completed'),
            ...readiness.blockingItems.map(
              (item) => _FinalReadinessItem(
                icon: Icons.cancel_outlined,
                color: Colors.red,
                text: item,
              ),
            ),
          ],
          if (readiness.reviewItems.isNotEmpty) ...[
            const SizedBox(height: 12),
            const Text('Review before submitting'),
            ...readiness.reviewItems.map(
              (item) => _FinalReadinessItem(
                icon: Icons.warning_amber_outlined,
                color: Colors.orange,
                text: item,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _FinalReadinessItem extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String text;

  const _FinalReadinessItem({
    required this.icon,
    required this.color,
    required this.text,
  });

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 6),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, color: color, size: 18),
        const SizedBox(width: 8),
        Expanded(child: Text(text)),
      ],
    ),
  );
}

class _ComingSoonPanel extends StatelessWidget {
  final String title;
  const _ComingSoonPanel({required this.title});
  @override
  Widget build(BuildContext context) => _PreviewCard(
    title: title,
    subtitle:
        'This step is represented in the preview but does not yet have a working demo panel.',
    children: const [Text('Demo actions remain disabled.')],
  );
}

class _LiveReportDownloads extends StatefulWidget {
  final String showId;
  final String showName;
  final VoidCallback? onArtifactsLoaded;

  const _LiveReportDownloads({
    super.key,
    required this.showId,
    required this.showName,
    this.onArtifactsLoaded,
  });

  @override
  State<_LiveReportDownloads> createState() => _LiveReportDownloadsState();
}

class _LiveReportDownloadsState extends State<_LiveReportDownloads> {
  static const _printPackReportName = 'exhibitor_print_pack';
  bool _canAccessPrintPack = false;
  bool _canManageContests = false;
  Timer? _printPackPoller;
  static const _michellesSecretaryId = '96d62792-7aad-49da-a27a-4fb496289176';
  static const _operationalReportKeys = <String>{
    'exhibitor_mailing_labels',
    'breed_awards_overview',
    'unpaid_balances_report',
    'paid_exhibitor_report',
    'entered_exhibitors_contact_report',
    'entered_exhibitors_list_report',
    'michelles_special_report',
    'ribbon_payout_report',
    'payback_report',
    'judge_report',
    'breed_judged_totals_report',
  };
  static const _reportAssets = FlutterReportAssetLoader();

  final _supabase = ringMasterClient;
  bool _loading = true;
  String? _error;
  String? _downloadingArtifactId;
  bool _downloadingCsv = false;
  List<ReportArtifactSummary> _artifacts = const [];
  Map<String, Map<String, dynamic>> _checkInExhibitors = {};
  String? _selectedGroup;
  String? _selectedReportName;
  String? _selectedArbaArtifactId;
  String? _selectedExhibitorId;
  String? _selectedBreedName;
  String? _selectedClubName;
  String? _selectedShowLetter;
  String? _selectedScope;
  bool _queueingSelectedReport = false;
  MailingLabelMode _mailingLabelMode = MailingLabelMode.address;
  MailingLabelSort _mailingLabelSort = MailingLabelSort.lastName;
  bool _sendingSelectedReport = false;
  bool _isMichellesShow = false;
  bool _arbaReportsHaveBeenSent = false;
  bool _hasLoadedArtifacts = false;
  final _additionalMessageController = TextEditingController();

  static const _groupOrder = ['arba', 'exhibitor', 'club', 'other'];
  static const _manualOtherReports = {
    ...ShowAddonReportService.reportNames,
    'exhibitor_mailing_labels',
    'breed_awards_overview',
    'unpaid_balances_report',
    'paid_exhibitor_report',
    'entered_exhibitors_contact_report',
    'entered_exhibitors_list_report',
    'ribbon_payout_report',
    'judge_report',
    'breed_judged_totals_report',
    'payback_report',
  };

  @override
  void initState() {
    super.initState();
    _loadArtifacts();
  }

  String get _selectionPreferenceKey =>
      'closeout_v2_report_selection_${widget.showId}';

  CloseoutReportSelection get _currentSelection => CloseoutReportSelection(
    group: _selectedGroup,
    reportName: _selectedReportName,
    arbaArtifactId: _selectedArbaArtifactId,
    exhibitorId: _selectedExhibitorId,
    breedName: _selectedBreedName,
    clubName: _selectedClubName,
    showLetter: _selectedShowLetter,
    scope: _selectedScope,
  );

  Future<CloseoutReportSelection> _savedSelection() async {
    final preferences = await SharedPreferences.getInstance();
    final encoded = preferences.getString(_selectionPreferenceKey);
    if (encoded == null || encoded.isEmpty) {
      return const CloseoutReportSelection();
    }
    try {
      return CloseoutReportSelection.fromJson(
        Map<String, dynamic>.from(jsonDecode(encoded) as Map),
      );
    } catch (_) {
      return const CloseoutReportSelection();
    }
  }

  Future<void> _persistSelection() async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString(
      _selectionPreferenceKey,
      jsonEncode(_currentSelection.toJson()),
    );
  }

  void _updateSelection(VoidCallback update) {
    setState(update);
    unawaited(_persistSelection());
  }

  void _applySelection(CloseoutReportSelection selection) {
    _selectedGroup = selection.group;
    _selectedReportName = selection.reportName;
    _selectedArbaArtifactId = selection.arbaArtifactId;
    _selectedExhibitorId = selection.exhibitorId;
    _selectedBreedName = selection.breedName;
    _selectedClubName = selection.clubName;
    _selectedShowLetter = selection.showLetter;
    _selectedScope = selection.scope;
  }

  CloseoutReportSelection _reconcileSelection(
    CloseoutReportSelection preferred,
  ) {
    final reportNamesByGroup = <String, List<String>>{
      for (final group in _groupOrder) group: _reportNamesFor(group),
    };
    final metadataByReport = <String, Map<String, List<String>>>{};
    for (final reportNames in reportNamesByGroup.values) {
      for (final reportName in reportNames) {
        metadataByReport[reportName] = {
          for (final key in const [
            'exhibitor_id',
            'breed_name',
            'club_name',
            'show_letter',
            'scope',
          ])
            key: _metadataValuesFor(reportName, key),
        };
      }
    }
    return preferred.reconcile(
      groupOrder: _groupOrder,
      reportNamesByGroup: reportNamesByGroup,
      arbaArtifactIds: _arbaArtifacts.map((artifact) => artifact.id),
      metadataByReport: metadataByReport,
    );
  }

  void refreshPreservingSelection() {
    unawaited(_loadArtifacts());
  }

  @override
  void dispose() {
    _printPackPoller?.cancel();
    _additionalMessageController.dispose();
    super.dispose();
  }

  Future<void> _loadArtifacts() async {
    final preferred = _hasLoadedArtifacts
        ? _currentSelection
        : await _savedSelection();
    if (!mounted) return;
    setState(() {
      if (!_hasLoadedArtifacts) _loading = true;
      _error = null;
    });
    try {
      final values = await Future.wait<dynamic>([
        _supabase
            .from('show_report_artifacts')
            .select(
              'id, show_id, finalize_run_id, report_name, artifact_status, file_name, storage_bucket, storage_path, generated_at, is_current, scope_key, section_ids, generation, created_at, error_count, metadata',
            )
            .eq('show_id', widget.showId)
            .eq('is_current', true)
            .order('generated_at', ascending: false),
        _supabase
            .from('shows')
            .select('created_by')
            .eq('id', widget.showId)
            .maybeSingle(),
        _supabase
            .from('show_email_deliveries')
            .select('sent_at,provider_message_id')
            .eq('show_id', widget.showId)
            .eq('report_name', 'arba_report'),
        _supabase
            .rpc(
              'user_can_manage_show_contests',
              params: {'p_show_id': widget.showId},
            )
            .then((value) => value == true, onError: (Object _) => false),
      ]);
      if (!mounted) return;
      final entryRows = await readAllReportPages(
        (from, to) => _supabase
            .from('entries')
            .select(
              'exhibitor_id,exhibitors!entries_exhibitor_id_fkey(id,display_name,email)',
            )
            .eq('show_id', widget.showId)
            .order('id')
            .range(from, to),
      );
      if (!mounted) return;
      final checkInExhibitors = <String, Map<String, dynamic>>{};
      for (final entry in entryRows) {
        final exhibitor = entry['exhibitors'];
        if (exhibitor is Map) {
          checkInExhibitors[entry['exhibitor_id'].toString()] =
              Map<String, dynamic>.from(exhibitor);
        }
      }
      final rows = values[0] as List;
      final show = Map<String, dynamic>.from(
        values[1] as Map? ?? const <String, dynamic>{},
      );
      final arbaDeliveries = (values[2] as List)
          .map((row) => Map<String, dynamic>.from(row as Map))
          .toList();
      final canAccessPrintPack =
          await _supabase.rpc(
            'can_access_exhibitor_print_pack',
            params: {'p_show_id': widget.showId},
          ) ==
          true;
      final printPacks = canAccessPrintPack
          ? await _supabase
                .from('exhibitor_print_packs')
                .select(
                  'id,show_id,artifact_status,is_current,storage_bucket,storage_path,file_name,generated_at,created_at,error_message,page_count',
                )
                .eq('show_id', widget.showId)
                .eq('is_current', true)
                .eq('manual_delivery', false)
          : <Map<String, dynamic>>[];
      if (!mounted) return;
      _printPackPoller?.cancel();
      if (printPacks.any(
        (p) => const ['queued', 'running'].contains(p['artifact_status']),
      )) {
        _printPackPoller = Timer(const Duration(seconds: 5), _loadArtifacts);
      }
      setState(() {
        _checkInExhibitors = checkInExhibitors;
        _canAccessPrintPack = canAccessPrintPack;
        _canManageContests = values[3] == true;
        _artifacts = rows
            .map(
              (row) => ReportArtifactSummary.fromJson(
                Map<String, dynamic>.from(row as Map),
              ),
            )
            .toList();
        _artifacts.addAll(
          printPacks.map(
            (p) => ReportArtifactSummary.fromJson({
              ...p,
              'report_name': _printPackReportName,
              'metadata': {
                'error_message': p['error_message'],
                'page_count': p['page_count'],
              },
            }),
          ),
        );
        _isMichellesShow =
            (show['created_by'] ?? '').toString().trim() ==
            _michellesSecretaryId;
        _arbaReportsHaveBeenSent = arbaDeliveries.any(
          (delivery) =>
              (delivery['sent_at'] ?? '').toString().trim().isNotEmpty &&
              (delivery['provider_message_id'] ?? '')
                  .toString()
                  .trim()
                  .isNotEmpty,
        );
        _applySelection(_reconcileSelection(preferred));
        _hasLoadedArtifacts = true;
        _loading = false;
      });
      unawaited(_persistSelection());
      widget.onArtifactsLoaded?.call();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = closeoutReportStatusErrorMessage(error);
        _loading = false;
      });
    }
  }

  List<String> get _availableGroups => _groupOrder;

  String _reportPickerLabel(String reportName) => clubReportPickerLabel(
    reportName: reportName,
    title: _friendlyReportName(reportName),
    metadata: _artifacts
        .where((artifact) => artifact.reportName == reportName)
        .map((artifact) => artifact.metadata),
  );

  List<String> _reportNamesFor(String? group) {
    if (group == null) return const [];
    final reportNames =
        _artifacts
            .where((artifact) => _groupFor(artifact.reportName) == group)
            .map((artifact) => artifact.reportName)
            .toSet()
            .toList()
          ..sort();
    if (group == 'exhibitor' && !reportNames.contains('checkin_sheet')) {
      reportNames.add('checkin_sheet');
    }
    if (group == 'other') {
      if (_canAccessPrintPack && !reportNames.contains(_printPackReportName)) {
        reportNames.add(_printPackReportName);
      }
      for (final reportName in _manualOtherReports) {
        if (!reportNames.contains(reportName)) reportNames.add(reportName);
      }
      if (_isMichellesShow &&
          !reportNames.contains('michelles_special_report')) {
        reportNames.add('michelles_special_report');
      }
    }
    if (!_canManageContests) {
      reportNames.remove(ShowAddonReportService.registrations);
    }
    reportNames.sort(
      (a, b) => _friendlyReportName(
        a,
      ).toLowerCase().compareTo(_friendlyReportName(b).toLowerCase()),
    );
    return reportNames;
  }

  List<ReportArtifactSummary> get _arbaArtifacts {
    final artifacts =
        _artifacts
            .where((artifact) => artifact.reportName == 'arba_report')
            .toList()
          ..sort(compareCloseoutReportArtifacts);
    return artifacts;
  }

  ReportArtifactSummary? get _selectedArtifact {
    final reportName = _selectedReportName;
    if (reportName == null) return null;
    if (reportName == 'checkin_sheet' && _selectedExhibitorId == null) {
      return null;
    }
    if (reportName == 'arba_report') {
      return _arbaArtifacts.cast<ReportArtifactSummary?>().firstWhere(
        (artifact) => artifact?.id == _selectedArbaArtifactId,
        orElse: () => null,
      );
    }
    final matches = _filteredReportArtifacts.toList()
      ..sort(compareCloseoutReportArtifacts);
    if (reportName == 'exhibitor_mailing_labels') {
      matches.removeWhere(
        (artifact) =>
            artifact.metadata['label_mode'] != _mailingLabelMode.name ||
            artifact.metadata['label_sort'] != _mailingLabelSort.name,
      );
    }
    return matches.isEmpty ? null : matches.first;
  }

  bool get _needsExhibitor => const {
    'exhibitor_report',
    'legs',
    'checkin_sheet',
  }.contains(_selectedReportName);
  bool get _needsBreed => const {
    'sweepstakes_report',
    'breed_results_detail_report',
  }.contains(_selectedReportName);
  bool get _needsClub => const {
    'details_by_breed',
    'exh_by_breed',
    'best_display_report',
  }.contains(_selectedReportName);

  List<ReportArtifactSummary> get _selectedReportArtifacts => _artifacts
      .where((artifact) => artifact.reportName == _selectedReportName)
      .toList();

  /// V1 permits these reports before closeout is finalized. Keep their
  /// operational copy separate from report artifacts generated for a
  /// finalized scope so a pre-show refresh never overwrites historical output.
  ReportArtifactSummary? _operationalArtifactFor(
    String reportName, {
    String? exhibitorId,
  }) {
    for (final artifact in _artifacts) {
      if (artifact.reportName == reportName &&
          artifact.isCurrent &&
          (artifact.finalizeRunId ?? '').trim().isEmpty &&
          (reportName != 'checkin_sheet' ||
              artifact.metadata['exhibitor_id'] == exhibitorId)) {
        return artifact;
      }
    }
    return null;
  }

  List<ReportArtifactSummary> get _filteredReportArtifacts =>
      _selectedReportArtifacts
          .where(
            (a) =>
                !_needsExhibitor ||
                _selectedExhibitorId == null ||
                a.metadata['exhibitor_id']?.toString() == _selectedExhibitorId,
          )
          .where(
            (a) =>
                !_needsBreed ||
                _selectedBreedName == null ||
                a.metadata['breed_name']?.toString() == _selectedBreedName,
          )
          .where(
            (a) =>
                !_needsClub ||
                _selectedClubName == null ||
                a.metadata['club_name']?.toString() == _selectedClubName,
          )
          .where(
            (a) =>
                (!_needsBreed && !_needsClub) ||
                _selectedShowLetter == null ||
                a.metadata['show_letter']?.toString() == _selectedShowLetter,
          )
          .where(
            (a) =>
                (!_needsBreed && !_needsClub) ||
                _selectedScope == null ||
                a.metadata['scope']?.toString().toUpperCase() == _selectedScope,
          )
          .toList();

  List<String> _metadataValues(String key) =>
      _selectedReportArtifacts
          .map((a) => a.metadata[key]?.toString().trim() ?? '')
          .where((value) => value.isNotEmpty)
          .toSet()
          .toList()
        ..sort();

  Map<String, String> get _exhibitorNames {
    final names = <String, String>{
      if (_selectedReportName == 'checkin_sheet')
        for (final entry in _checkInExhibitors.entries)
          entry.key: (entry.value['display_name'] ?? entry.key).toString(),
    };
    for (final artifact in _selectedReportArtifacts) {
      final id = artifact.metadata['exhibitor_id']?.toString().trim() ?? '';
      if (id.isEmpty) continue;
      final name = artifact.metadata['exhibitor_name']?.toString().trim() ?? '';
      names.putIfAbsent(id, () => name.isEmpty ? id : name);
    }
    return names;
  }

  List<String> _exhibitorsByLastName(Map<String, String> names) {
    String normalized(String name) =>
        name.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();

    String lastName(String name) {
      final fullName = normalized(name);
      if (fullName.contains(',')) return fullName.split(',').first.trim();
      final words = fullName.split(' ');
      const suffixes = {'jr', 'jr.', 'sr', 'sr.', 'ii', 'iii', 'iv', 'v'};
      while (words.length > 1 && suffixes.contains(words.last)) {
        words.removeLast();
      }
      return words.last;
    }

    return names.keys.toList()..sort((a, b) {
      final surname = lastName(names[a]!).compareTo(lastName(names[b]!));
      if (surname != 0) return surname;
      final fullName = normalized(names[a]!).compareTo(normalized(names[b]!));
      return fullName != 0 ? fullName : a.compareTo(b);
    });
  }

  List<String> _metadataValuesFor(String reportName, String key) =>
      reportName == 'checkin_sheet' && key == 'exhibitor_id'
            ? _checkInExhibitors.keys.toList()
            : _artifacts
                  .where((artifact) => artifact.reportName == reportName)
                  .map(
                    (artifact) =>
                        artifact.metadata[key]?.toString().trim() ?? '',
                  )
                  .where((value) => value.isNotEmpty)
                  .map((value) => key == 'scope' ? value.toUpperCase() : value)
                  .toSet()
                  .toList()
        ..sort();

  Future<void> _queueSelectedReport() async {
    final selectedReportName = _selectedReportName;
    if (selectedReportName == _printPackReportName) {
      setState(() => _queueingSelectedReport = true);
      try {
        await _supabase.rpc(
          'queue_exhibitor_print_pack',
          params: {'p_show_id': widget.showId},
        );
        await _loadArtifacts();
      } catch (error) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Unable to generate print pack: $error')),
          );
        }
      } finally {
        if (mounted) setState(() => _queueingSelectedReport = false);
      }
      return;
    }
    if (selectedReportName == 'checkin_sheet' ||
        _operationalReportKeys.contains(selectedReportName)) {
      await _generateOperationalReport(selectedReportName!);
      return;
    }

    final artifact = _selectedArtifact;
    if (artifact == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'No report matches this selection. Adjust the filters to choose an available report.',
          ),
        ),
      );
      return;
    }
    final finalizeRunId = (artifact.finalizeRunId ?? '').trim();
    final scopeKey = (artifact.scopeKey ?? '').trim();
    if (finalizeRunId.isEmpty || scopeKey.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'This report is missing its closeout scope and cannot be queued.',
          ),
        ),
      );
      return;
    }

    setState(() => _queueingSelectedReport = true);
    try {
      await _supabase.rpc(
        'requeue_single_closeout_artifact',
        params: {
          'p_show_id': widget.showId,
          'p_finalize_run_id': finalizeRunId,
          'p_scope_key': scopeKey,
          'p_artifact_id': artifact.id,
        },
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${_friendlyReportName(artifact.reportName)} queued for generation.',
          ),
        ),
      );
      await _loadArtifacts();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Unable to queue this report: $error')),
      );
    } finally {
      if (mounted) setState(() => _queueingSelectedReport = false);
    }
  }

  Future<void> _generateOperationalReport(String reportName) async {
    if (reportName == 'checkin_sheet' && _selectedExhibitorId == null) return;
    final exhibitorId = _selectedExhibitorId;
    final checkInMetadata = <String, dynamic>{
      if (reportName == 'checkin_sheet') ...{
        'exhibitor_id': exhibitorId,
        'exhibitor_name': _checkInExhibitors[exhibitorId]?['display_name'],
        'exhibitor_email': _checkInExhibitors[exhibitorId]?['email'],
      },
    };
    final versionKey = reportName == 'checkin_sheet'
        ? 'operational/checkin/$exhibitorId'
        : 'operational';
    setState(() => _queueingSelectedReport = true);
    ReportArtifactSummary? artifact;
    try {
      final sectionRows = await _supabase
          .from('show_sections')
          .select('id')
          .eq('show_id', widget.showId)
          .eq('is_enabled', true);
      final sectionIds =
          (sectionRows as List)
              .map((row) => (row as Map)['id']?.toString().trim() ?? '')
              .where((id) => id.isNotEmpty)
              .toList()
            ..sort();

      if (sectionIds.isEmpty) {
        throw StateError('Add at least one enabled show section first.');
      }

      artifact = _operationalArtifactFor(reportName, exhibitorId: exhibitorId);
      if (artifact == null) {
        final inserted = await _supabase
            .from('show_report_artifacts')
            .insert({
              'show_id': widget.showId,
              'report_name': reportName,
              'artifact_status': 'queued',
              'is_current': true,
              'scope_key': 'operational',
              'section_ids': sectionIds,
              'metadata': {
                if (reportName == 'exhibitor_mailing_labels') ...{
                  'label_mode': _mailingLabelMode.name,
                  'label_sort': _mailingLabelSort.name,
                },
                ...checkInMetadata,
                'operational_report': true,
                'scope_key': 'operational',
                'scope_label': 'Operational report',
                'section_ids': sectionIds,
              },
            })
            .select(
              'id, show_id, finalize_run_id, report_name, artifact_status, '
              'file_name, storage_bucket, storage_path, generated_at, '
              'is_current, scope_key, section_ids, generation, created_at, '
              'error_count, metadata',
            )
            .single();
        artifact = ReportArtifactSummary.fromJson(
          Map<String, dynamic>.from(inserted),
        );
      } else {
        await _supabase
            .from('show_report_artifacts')
            .update({
              'artifact_status': 'queued',
              'error_count': 0,
              'warning_count': 0,
              'scope_key': 'operational',
              'section_ids': sectionIds,
              'metadata': {
                ...artifact.metadata,
                if (reportName == 'exhibitor_mailing_labels') ...{
                  'label_mode': _mailingLabelMode.name,
                  'label_sort': _mailingLabelSort.name,
                },
                ...checkInMetadata,
                'operational_report': true,
                'scope_key': 'operational',
                'scope_label': 'Operational report',
                'section_ids': sectionIds,
              },
            })
            .eq('id', artifact.id);
      }

      final request = ReportRequest(
        showId: widget.showId,
        reportName: reportName,
        // Operational reports intentionally have no closeout version. This
        // stable storage key permits regeneration before or after finalizing.
        finalizeRunId: versionKey,
        artifactId: artifact.id,
        sectionIds: sectionIds,
        showName: widget.showName,
        exhibitorId: exhibitorId,
      );

      final file = switch (reportName) {
        'checkin_sheet' =>
          await CheckInSheetReportPdfBuilder(assets: _reportAssets).buildFile(
            await CheckInSheetReportLoader(_supabase).load(request),
            request,
          ),
        'exhibitor_mailing_labels' =>
          await ExhibitorMailingLabelsPdf(assets: _reportAssets).buildFile(
            await ExhibitorMailingLabelsLoader(_supabase).load(request),
            request,
            mode: _mailingLabelMode,
            sort: _mailingLabelSort,
          ),
        'breed_awards_overview' =>
          await BreedAwardsOverviewPdf(assets: _reportAssets).buildFile(
            await BreedAwardsOverviewLoader(_supabase).load(request),
            request,
          ),
        'unpaid_balances_report' =>
          await (await UnpaidBalancesReportPdfBuilder.fromAssets(
            _reportAssets,
          )).buildFile(
            await UnpaidBalancesReportLoader(
              CloseoutRepository(_supabase),
            ).load(request),
            request,
          ),
        'paid_exhibitor_report' =>
          await (await PaidExhibitorReportPdfBuilder.fromAssets(
            _reportAssets,
          )).buildFile(
            await PaidExhibitorReportLoader(
              CloseoutRepository(_supabase),
            ).load(request),
            request,
          ),
        'entered_exhibitors_contact_report' =>
          await EnteredExhibitorsContactReportPdf(
            assets: _reportAssets,
          ).buildFile(
            await EnteredExhibitorsContactReportLoader(_supabase).load(request),
            request,
          ),
        'entered_exhibitors_list_report' =>
          await EnteredExhibitorsListReportPdf(assets: _reportAssets).buildFile(
            await EnteredExhibitorsListReportLoader(_supabase).load(request),
            request,
          ),
        'michelles_special_report' =>
          await MichellesSpecialReportCsvBuilder().buildFile(
            await MichellesSpecialReportLoader(_supabase).load(request),
            request,
          ),
        'ribbon_payout_report' =>
          await RibbonPayoutReportPdf(assets: _reportAssets).buildFile(
            await RibbonPayoutReportLoader(
              CloseoutRepository(_supabase),
            ).load(request),
            request,
          ),
        'payback_report' =>
          await (await PaybackReportPdfBuilder.fromAssets(
            _reportAssets,
          )).buildFile(
            await PaybackReportLoader(supabase: _supabase).loadRequest(request),
            request,
          ),
        'judge_report' =>
          await JudgeReportPdfBuilder(assets: _reportAssets).buildFile(
            await JudgeReportLoader(supabase: _supabase).load(request),
            request,
          ),
        'breed_judged_totals_report' =>
          await BreedJudgedTotalsReportPdfBuilder(
            assets: _reportAssets,
          ).buildFile(
            await BreedJudgedTotalsReportLoader(
              supabase: _supabase,
            ).load(request),
            request,
          ),
        _ => throw StateError('This report is not an operational report.'),
      };

      final uploadService = ReportUploadService(_supabase);
      final storagePath = await uploadService.upload(
        showId: widget.showId,
        showName: widget.showName,
        finalizeRunId: versionKey,
        artifactId: artifact.id,
        file: file,
      );
      await uploadService.markGenerated(
        artifactId: artifact.id,
        storagePath: storagePath,
        file: file,
      );

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            reportName == 'exhibitor_mailing_labels'
                ? '${file.metadata['label_count']} labels generated. ${file.metadata['skipped_count']} exhibitors omitted because required label details are missing.'
                : '${_friendlyReportName(reportName)} generated.',
          ),
        ),
      );
      await _loadArtifacts();
    } catch (error) {
      if (artifact != null) {
        await ReportUploadService(
          _supabase,
        ).markFailed(artifactId: artifact.id, error: error);
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Unable to generate this report: $error')),
      );
    } finally {
      if (mounted) setState(() => _queueingSelectedReport = false);
    }
  }

  bool _isGenerated(ReportArtifactSummary artifact) =>
      artifact.artifactStatus == 'generated' &&
      artifact.storageBucket?.trim().isNotEmpty == true &&
      artifact.storagePath?.trim().isNotEmpty == true;

  String _metadataString(ReportArtifactSummary artifact, String key) =>
      (artifact.metadata[key] ?? '').toString().trim();

  String? _recipientFor(ReportArtifactSummary artifact) {
    if (_groupFor(artifact.reportName) == 'exhibitor') {
      return exhibitorReportRecipient(artifact.metadata, _checkInExhibitors);
    }
    const keys = ['sweepstakes_email', 'email'];
    for (final key in keys) {
      final value = _metadataString(artifact, key);
      if (value.isNotEmpty) return value;
    }
    return null;
  }

  Future<String?> _loadArbaEmailTarget() async {
    final rows = await _supabase
        .from('show_sanctions')
        .select('sweepstakes_email')
        .eq('show_id', widget.showId)
        .ilike('sanctioning_body', 'ARBA');
    for (final raw in rows as List) {
      final email = (raw as Map)['sweepstakes_email']?.toString().trim() ?? '';
      if (email.isNotEmpty) return email;
    }
    return null;
  }

  Future<void> _emailSelectedArbaReportAgain() async {
    final artifact = _selectedArtifact;
    if (artifact == null ||
        artifact.reportName != 'arba_report' ||
        !_isGenerated(artifact) ||
        !_arbaReportsHaveBeenSent ||
        _sendingSelectedReport) {
      return;
    }

    final recipient = await _loadArbaEmailTarget();
    if (!mounted) return;
    if (recipient == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'No ARBA email is configured. Add the ARBA sweepstakes email to the ARBA sanction record first.',
          ),
        ),
      );
      return;
    }

    final sectionLabel = arbaSectionDisplayName(metadata: artifact.metadata);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Email This ARBA Report Again?'),
        content: Text(
          'This will send only the $sectionLabel ARBA report to $recipient. Any optional message entered above will be included.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Email Report Again'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _sendingSelectedReport = true);
    _activeDeliveryProgress.value = const _ActiveDeliveryProgress(
      recipientType: 'ARBA',
      totalBatches: 1,
      completedBatches: 0,
    );
    try {
      await ReportEmailService().sendArbaReportEmail(
        showId: widget.showId,
        artifactIds: [artifact.id],
        to: recipient,
        subject: '${widget.showName} - ARBA Show Report - $sectionLabel',
        message: _additionalMessageController.text.trim(),
        forceResend: true,
      );
      if (!mounted) return;
      _activeDeliveryProgress.value = const _ActiveDeliveryProgress(
        recipientType: 'ARBA',
        totalBatches: 1,
        completedBatches: 1,
      );
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('$sectionLabel ARBA report resent to $recipient.'),
        ),
      );
      await _loadArtifacts();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Unable to resend this ARBA report: $error')),
      );
    } finally {
      _activeDeliveryProgress.value = null;
      if (mounted) setState(() => _sendingSelectedReport = false);
    }
  }

  Future<List<ReportArtifactSummary>> _emailArtifactsFor(
    ReportArtifactSummary source, {
    required bool allShows,
    required bool includeReports,
    required bool includeLegs,
  }) async {
    final combinedExhibitorEmail =
        exhibitorPackageReportNames.contains(source.reportName) &&
        includeReports &&
        includeLegs;
    if (!allShows && !combinedExhibitorEmail) {
      return [source];
    }
    final recipient = _recipientFor(source);
    if (recipient == null) return const [];
    final exhibitorId = _metadataString(source, 'exhibitor_id');
    if (combinedExhibitorEmail && exhibitorId.isEmpty) return const [];
    final reportNames = emailReportNamesFor(
      sourceReportName: source.reportName,
      sourceMetadata: source.metadata,
      includeReports: includeReports,
      includeLegs: includeLegs,
    );

    // A regeneration supersedes the previous artifacts asynchronously. Fetch
    // the current rows again before building a multi-file email.
    final query = _supabase
        .from('show_report_artifacts')
        .select(
          'id, show_id, finalize_run_id, report_name, artifact_status, '
          'file_name, storage_bucket, storage_path, generated_at, is_current, '
          'scope_key, section_ids, generation, created_at, error_count, metadata',
        )
        .eq('show_id', widget.showId)
        .eq('is_current', true);
    final rows =
        await (combinedExhibitorEmail
                ? query
                      .eq('metadata->>exhibitor_id', exhibitorId)
                      .inFilter('report_name', reportNames.toList())
                : query)
            .order('generated_at', ascending: false);
    final currentArtifacts = rows.map(ReportArtifactSummary.fromJson);

    final sourceScope = combinedExhibitorEmail
        ? _exhibitorEmailArtifactScope(source)
        : null;
    final matches = currentArtifacts.where((artifact) {
      if (!artifact.isCurrent ||
          !_isGenerated(artifact) ||
          !reportNames.contains(artifact.reportName)) {
        return false;
      }
      if (_recipientFor(artifact)?.toLowerCase() != recipient.toLowerCase()) {
        return false;
      }
      if (exhibitorPackageReportNames.contains(source.reportName)) {
        return _metadataString(artifact, 'exhibitor_id') == exhibitorId &&
            (sourceScope == null ||
                _exhibitorEmailArtifactScope(artifact) == sourceScope);
      }
      if (_needsBreed) {
        // "Email All Shows" deliberately spans every show letter and scope
        // for the selected breed.  Limiting this to the selected scope made
        // the action omit the other Open/Youth report packages.
        return _metadataString(artifact, 'breed_name') ==
            _metadataString(source, 'breed_name');
      }
      if (_needsClub) {
        if (isStateClubPackage(source.reportName, source.metadata)) {
          return isStateClubPackage(artifact.reportName, artifact.metadata) &&
              _metadataString(artifact, 'club_name').toLowerCase() ==
                  _metadataString(source, 'club_name').toLowerCase();
        }
        return _metadataString(artifact, 'club_name') ==
                _metadataString(source, 'club_name') &&
            _metadataString(artifact, 'scope').toUpperCase() ==
                _metadataString(source, 'scope').toUpperCase();
      }
      return artifact.reportName == source.reportName;
    }).toList();

    if (!combinedExhibitorEmail) return matches;

    matches.sort(compareCloseoutReportArtifacts);
    final currentByType = <String, ReportArtifactSummary>{};
    for (final artifact in matches) {
      currentByType.putIfAbsent(artifact.reportName, () => artifact);
    }
    return [
      for (final name in reportNames)
        if (currentByType[name] case final artifact?) artifact,
    ];
  }

  ({String sections, String species}) _exhibitorEmailArtifactScope(
    ReportArtifactSummary artifact,
  ) {
    String normalizedValues(Object? raw) {
      final values = raw is List ? raw : [raw];
      final sorted =
          values
              .map((value) => (value ?? '').toString().trim().toLowerCase())
              .where((value) => value.isNotEmpty)
              .toSet()
              .toList()
            ..sort();
      return sorted.join(',');
    }

    final metadata = artifact.metadata;
    var sectionIds = normalizedValues(
      artifact.sectionIds.isNotEmpty
          ? artifact.sectionIds
          : metadata['section_ids'],
    );
    if (sectionIds.isEmpty) {
      sectionIds = _metadataString(artifact, 'section_id').toLowerCase();
    }
    final runScope = _metadataString(artifact, 'run_scope_key');
    // Scope keys on individual artifacts include a report-specific suffix.
    final sections = sectionIds.isNotEmpty
        ? 'sections:$sectionIds'
        : runScope.isNotEmpty
        ? 'run:$runScope'
        : 'legacy:${_metadataString(artifact, 'scope').toLowerCase()}'
              '|${_metadataString(artifact, 'show_letter').toLowerCase()}';
    return (sections: sections, species: normalizedValues(metadata['species']));
  }

  String _emailSubject(
    ReportArtifactSummary artifact, {
    required bool allShows,
    required bool includeReports,
    required bool includeLegs,
  }) {
    if (allShows &&
        isStateClubPackage(artifact.reportName, artifact.metadata)) {
      return '${widget.showName} - State Club Reports - All Shows';
    }
    final scope = _metadataString(artifact, 'scope');
    final letter = _metadataString(artifact, 'show_letter');
    final suffix = allShows
        ? 'All ${scope.isEmpty ? '' : '$scope '}Shows'
        : [scope, letter].where((value) => value.isNotEmpty).join(' ');
    if (artifact.reportName == 'checkin_sheet') {
      return '${widget.showName} - Check-In Sheet';
    }
    if (_groupFor(artifact.reportName) == 'exhibitor') {
      final label = includeReports && includeLegs
          ? 'Exhibitor Reports and Legs'
          : includeLegs
          ? 'Exhibitor Legs'
          : 'Exhibitor Reports';
      return '${widget.showName} - $label${suffix.isEmpty ? '' : ' - $suffix'}';
    }
    return '${widget.showName} - ${_friendlyReportName(artifact.reportName)}${suffix.isEmpty ? '' : ' - $suffix'}';
  }

  Future<void> _emailSelectedReport({
    required bool allShows,
    required bool includeReports,
    required bool includeLegs,
  }) async {
    final source = _selectedArtifact;
    if (source == null || !_isGenerated(source)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Generate this report before emailing it.'),
        ),
      );
      return;
    }
    if (source.reportName == 'arba_report') {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Send ARBA reports from Step 8 after they have been viewed.',
          ),
        ),
      );
      return;
    }
    final recipient = _recipientFor(source);
    if (recipient == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No email recipient is configured for this report.'),
        ),
      );
      return;
    }
    final List<ReportArtifactSummary> artifacts;
    try {
      artifacts = await _emailArtifactsFor(
        source,
        allShows: allShows,
        includeReports: includeReports,
        includeLegs: includeLegs,
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Unable to load email attachments: $error')),
      );
      return;
    }
    if (!mounted) return;
    if (artifacts.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No generated reports are ready for this email.'),
        ),
      );
      return;
    }
    final fullStatePackage =
        allShows && isStateClubPackage(source.reportName, source.metadata);
    final combinedExhibitorEmail =
        exhibitorPackageReportNames.contains(source.reportName) &&
        includeReports &&
        includeLegs;
    final packageDetails = fullStatePackage
        ? (artifacts
              .map(
                (artifact) =>
                    '${_metadataString(artifact, 'scope')} '
                    '${_metadataString(artifact, 'show_letter')} — '
                    '${_friendlyReportName(artifact.reportName)}',
              )
              .toList()
            ..sort())
        : combinedExhibitorEmail
        ? artifacts.map((a) => _friendlyReportName(a.reportName)).toList()
        : const <String>[];
    final confirmation = await showReportEmailConfirmation(
      context,
      title: allShows ? 'Email All Shows?' : 'Email This Show?',
      description:
          'This will send ${artifacts.length} generated report file${artifacts.length == 1 ? '' : 's'} to $recipient.'
          '${fullStatePackage ? '\n\nState club package across Open and Youth shows:\n${packageDetails.join('\n')}' : ''}'
          '${combinedExhibitorEmail ? '\n\nAttachments\n${packageDetails.join('\n')}' : ''}',
      initialMessage: _additionalMessageController.text.trim(),
    );
    if (confirmation == null || !mounted) return;

    setState(() => _sendingSelectedReport = true);
    try {
      final message = confirmation.message;
      final service = ReportEmailService();
      final result = _groupFor(source.reportName) == 'exhibitor'
          ? await service.sendExhibitorReportEmail(
              showId: widget.showId,
              artifactIds: artifacts.map((artifact) => artifact.id).toList(),
              to: recipient,
              subject: _emailSubject(
                source,
                allShows: allShows,
                includeReports: includeReports,
                includeLegs: includeLegs,
              ),
              message: message,
              allowLegs: includeLegs,
              forceResend: confirmation.forceResend,
            )
          : await service.sendClubReportEmail(
              showId: widget.showId,
              artifactIds: artifacts.map((artifact) => artifact.id).toList(),
              to: recipient,
              subject: _emailSubject(
                source,
                allShows: allShows,
                includeReports: includeReports,
                includeLegs: includeLegs,
              ),
              message: message,
              forceResend: confirmation.forceResend,
            );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            result.skipped
                ? 'No email sent; there are no leg certificates to deliver.'
                : result.alreadySent
                ? 'These reports were already sent to $recipient.'
                : 'Reports sent to $recipient.',
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Unable to send this report: $error')),
      );
    } finally {
      if (mounted) setState(() => _sendingSelectedReport = false);
    }
  }

  String _groupFor(String reportName) {
    if (reportName == 'arba_report') return 'arba';
    if (const {
      'exhibitor_report',
      'legs',
      'checkin_sheet',
    }.contains(reportName)) {
      return 'exhibitor';
    }
    if (const {
      'sweepstakes_report',
      'breed_results_detail_report',
      'details_by_breed',
      'exh_by_breed',
      'best_display_report',
    }.contains(reportName)) {
      return 'club';
    }
    return 'other';
  }

  String _friendlyReportName(String reportName) => switch (reportName) {
    ShowAddonReportService.purchases => 'Add-On Purchases',
    ShowAddonReportService.registrations => 'Contest Registrations',
    _printPackReportName => 'Exhibitor Reports & Legs Print Pack',
    'exhibitor_mailing_labels' => 'Exhibitor Labels',
    'arba_report' => 'ARBA Report',
    'entered_exhibitors_list_report' => 'Exhibitor Number Lookup Report',
    'entered_exhibitors_contact_report' => 'Entered Exhibitors Contact Report',
    'unpaid_balances_report' => 'Unpaid Exhibitor Balances',
    'paid_exhibitor_report' => 'Paid Exhibitor Report',
    'ribbon_payout_report' => 'Ribbon Report',
    'payback_report' => 'Paybacks Report',
    _ =>
      reportName
          .split('_')
          .where((word) => word.isNotEmpty)
          .map((word) => '${word[0].toUpperCase()}${word.substring(1)}')
          .join(' '),
  };

  String _arbaLabel(ReportArtifactSummary artifact) =>
      arbaSectionDisplayName(metadata: artifact.metadata);

  String _groupLabel(String group) => switch (group) {
    'arba' => 'ARBA Reports',
    'exhibitor' => 'Exhibitor Reports',
    'club' => 'Club Reports',
    _ => 'Other Reports',
  };

  Future<void> _download(ReportArtifactSummary artifact) async {
    if (artifact.artifactStatus != 'generated' ||
        artifact.storageBucket?.isEmpty != false ||
        artifact.storagePath?.isEmpty != false) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('This report does not have a downloadable file yet.'),
        ),
      );
      return;
    }
    setState(() => _downloadingArtifactId = artifact.id);
    try {
      final bytes = await _supabase.storage
          .from(artifact.storageBucket!)
          .download(artifact.storagePath!);
      await downloadFileBytes(
        bytes,
        fileName: artifact.fileName?.trim().isNotEmpty == true
            ? artifact.fileName!.trim()
            : '${_friendlyReportName(artifact.reportName)}.pdf',
        mimeType: 'application/pdf',
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Download failed: $error')));
    } finally {
      if (mounted) setState(() => _downloadingArtifactId = null);
    }
  }

  Future<void> _downloadSelectedCsv() async {
    final reportName = _selectedReportName;
    if (_downloadingCsv || reportName == null) return;
    final artifact = _selectedArtifact;
    final labelMode = _mailingLabelMode;
    final labelSort = _mailingLabelSort;
    setState(() => _downloadingCsv = true);
    try {
      final file = await OtherReportsCsvService(_supabase).build(
        showId: widget.showId,
        reportName: reportName,
        title: _friendlyReportName(reportName),
        artifact: artifact,
        labelMode: labelMode,
        labelSort: labelSort,
      );
      if (!mounted) return;
      final message = await exportCsvBytes(
        bytes: file.bytes,
        suggestedName: file.fileName,
      );
      if (!mounted || message == null) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('${_friendlyReportName(reportName)} CSV downloaded.'),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Unable to download CSV: $error')));
    } finally {
      if (mounted) setState(() => _downloadingCsv = false);
    }
  }

  Widget _metadataDropdown({
    required String label,
    required String? value,
    required List<String> values,
    required ValueChanged<String?> onChanged,
    String Function(String value)? display,
  }) {
    final selectedValue = values.contains(value) ? value : null;
    return DropdownButtonFormField<String>(
      key: ValueKey('closeout-v2-$label-$_selectedReportName'),
      initialValue: selectedValue,
      isExpanded: true,
      decoration: InputDecoration(
        labelText: label,
        border: const OutlineInputBorder(),
      ),
      items: values
          .map(
            (item) => DropdownMenuItem(
              value: item,
              child: Text(
                display?.call(item) ?? item,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          )
          .toList(),
      onChanged: values.isEmpty ? null : onChanged,
    );
  }

  @override
  Widget build(BuildContext context) => _PreviewCard(
    title: 'Reports & Distribution',
    subtitle: 'View and download generated reports for this show.',
    children: [
      if (_loading)
        const Center(
          child: Padding(
            padding: EdgeInsets.all(16),
            child: CircularProgressIndicator(),
          ),
        )
      else if (_error != null)
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Unable to load generated reports: '
              '${closeoutReportStatusErrorMessage(_error!)}',
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: _loadArtifacts,
              icon: const Icon(Icons.refresh),
              label: const Text('Retry'),
            ),
          ],
        )
      else ...[
        DropdownButtonFormField<String>(
          key: const ValueKey('closeout-v2-report-group'),
          isExpanded: true,
          initialValue: _selectedGroup,
          decoration: const InputDecoration(
            labelText: 'Report Group',
            border: OutlineInputBorder(),
          ),
          items: _availableGroups
              .map(
                (group) => DropdownMenuItem(
                  value: group,
                  child: Text(_groupLabel(group)),
                ),
              )
              .toList(),
          onChanged: (group) {
            if (group == null) return;
            final reportNames = _reportNamesFor(group);
            _updateSelection(() {
              _selectedGroup = group;
              _selectedReportName = reportNames.isEmpty
                  ? null
                  : reportNames.first;
              _selectedArbaArtifactId =
                  group == 'arba' && _arbaArtifacts.isNotEmpty
                  ? _arbaArtifacts.first.id
                  : null;
              _selectedExhibitorId = null;
              _selectedBreedName = null;
              _selectedClubName = null;
              _selectedShowLetter = null;
              _selectedScope = null;
            });
          },
        ),
        const SizedBox(height: 12),
        if (_selectedGroup == 'arba')
          DropdownButtonFormField<String>(
            key: ValueKey('closeout-v2-arba-picker-$_selectedArbaArtifactId'),
            initialValue: _selectedArbaArtifactId,
            decoration: const InputDecoration(
              labelText: 'ARBA Report',
              border: OutlineInputBorder(),
            ),
            items: _arbaArtifacts
                .map(
                  (artifact) => DropdownMenuItem(
                    value: artifact.id,
                    child: Text(_arbaLabel(artifact)),
                  ),
                )
                .toList(),
            onChanged: _arbaArtifacts.isEmpty
                ? null
                : (artifactId) => _updateSelection(
                    () => _selectedArbaArtifactId = artifactId,
                  ),
          )
        else
          DropdownButtonFormField<String>(
            key: ValueKey('closeout-v2-report-picker-$_selectedGroup'),
            isExpanded: true,
            initialValue: _selectedReportName,
            decoration: const InputDecoration(
              labelText: 'Report',
              border: OutlineInputBorder(),
            ),
            items: _reportNamesFor(_selectedGroup)
                .map(
                  (reportName) => DropdownMenuItem(
                    value: reportName,
                    child: Text(_reportPickerLabel(reportName)),
                  ),
                )
                .toList(),
            onChanged: (reportName) => _updateSelection(() {
              _selectedReportName = reportName;
              _selectedExhibitorId = null;
              _selectedBreedName = null;
              _selectedClubName = null;
              _selectedShowLetter = null;
              _selectedScope = null;
            }),
          ),
        if (ShowAddonReportService.reportNames.contains(
          _selectedReportName,
        )) ...[
          const SizedBox(height: 16),
          ShowAddonReportDownloads(
            key: ValueKey(_selectedReportName),
            showId: widget.showId,
            showName: widget.showName,
            reportName: _selectedReportName!,
          ),
        ] else ...[
          if (_needsExhibitor) ...[
            const SizedBox(height: 12),
            _metadataDropdown(
              label: 'Exhibitor',
              value: _selectedExhibitorId,
              values: _exhibitorsByLastName(_exhibitorNames),
              display: (id) => _exhibitorNames[id] ?? id,
              onChanged: (value) =>
                  _updateSelection(() => _selectedExhibitorId = value),
            ),
          ],
          if (_needsBreed || _needsClub) ...[
            const SizedBox(height: 12),
            _metadataDropdown(
              label: 'Show Letter',
              value: _selectedShowLetter,
              values: _metadataValues('show_letter'),
              onChanged: (value) =>
                  _updateSelection(() => _selectedShowLetter = value),
            ),
            const SizedBox(height: 12),
            _metadataDropdown(
              label: _needsBreed ? 'Breed Name' : 'Club Name',
              value: _needsBreed ? _selectedBreedName : _selectedClubName,
              values: _metadataValues(_needsBreed ? 'breed_name' : 'club_name'),
              onChanged: (value) => _updateSelection(() {
                if (_needsBreed) {
                  _selectedBreedName = value;
                } else {
                  _selectedClubName = value;
                }
              }),
            ),
            const SizedBox(height: 12),
            _metadataDropdown(
              label: 'Scope',
              value: _selectedScope,
              values: _metadataValues(
                'scope',
              ).map((v) => v.toUpperCase()).toSet().toList(),
              onChanged: (value) =>
                  _updateSelection(() => _selectedScope = value),
            ),
          ],
          const SizedBox(height: 16),
          TextField(
            controller: _additionalMessageController,
            maxLines: 3,
            decoration: const InputDecoration(
              labelText: 'Optional message from the show secretary',
              hintText: 'Add a note to include when emailing this report.',
              border: OutlineInputBorder(),
            ),
          ),
          if (_selectedReportName == 'exhibitor_mailing_labels') ...[
            const SizedBox(height: 12),
            DropdownButtonFormField<MailingLabelMode>(
              initialValue: _mailingLabelMode,
              decoration: const InputDecoration(
                labelText: 'Label contents',
                border: OutlineInputBorder(),
              ),
              items: const [
                DropdownMenuItem(
                  value: MailingLabelMode.address,
                  child: Text('Full name and mailing address'),
                ),
                DropdownMenuItem(
                  value: MailingLabelMode.exhibitorNumber,
                  child: Text('Full name and exhibitor number'),
                ),
              ],
              onChanged: _queueingSelectedReport
                  ? null
                  : (value) {
                      if (value != null) {
                        setState(() => _mailingLabelMode = value);
                      }
                    },
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<MailingLabelSort>(
              initialValue: _mailingLabelSort,
              decoration: const InputDecoration(
                labelText: 'Sort labels by',
                border: OutlineInputBorder(),
              ),
              items: const [
                DropdownMenuItem(
                  value: MailingLabelSort.lastName,
                  child: Text('Last name'),
                ),
                DropdownMenuItem(
                  value: MailingLabelSort.exhibitorNumber,
                  child: Text('Exhibitor number'),
                ),
              ],
              onChanged: _queueingSelectedReport
                  ? null
                  : (value) {
                      if (value != null) {
                        setState(() => _mailingLabelSort = value);
                      }
                    },
            ),
            const SizedBox(height: 8),
            const Text(
              'Avery 5160/8160 · 30 labels per US Letter sheet. Print at Actual size / 100%, with scaling disabled. Generate again after changing options. Exhibitors missing required address or number details are omitted.',
            ),
          ],
          const SizedBox(height: 16),
          if (_selectedReportName == _printPackReportName) ...[
            const Text(
              'One PDF for this show, sorted by exhibitor last name. Each exhibitor’s report is followed by their legs. Finish Step 5 first, and regenerate this pack after changing the source reports. Generation runs in the background; you can leave this page.',
            ),
            if (_selectedArtifact?.metadata['page_count'] != null)
              Text('${_selectedArtifact!.metadata['page_count']} pages'),
            if (_selectedArtifact?.metadata['error_message'] != null)
              Text(_selectedArtifact!.metadata['error_message'].toString()),
            const SizedBox(height: 12),
          ],
          _SelectedReportStatus(
            artifact: _selectedArtifact,
            reportName: _selectedReportName,
            friendlyReportName: _friendlyReportName,
            downloading:
                _downloadingArtifactId != null &&
                _downloadingArtifactId == _selectedArtifact?.id,
            downloadingCsv: _downloadingCsv,
            onDownloadCsv:
                _selectedGroup == 'other' &&
                    OtherReportsCsvBuilder.reportNames.contains(
                      _selectedReportName,
                    )
                ? _downloadSelectedCsv
                : null,
            queueing: _queueingSelectedReport,
            onDownload: _selectedArtifact?.artifactStatus == 'generated'
                ? () => _download(_selectedArtifact!)
                : null,
            onQueue:
                _selectedReportName == null ||
                    (_selectedReportName == 'checkin_sheet' &&
                        _selectedExhibitorId == null)
                ? null
                : _queueSelectedReport,
            sending: _sendingSelectedReport,
            onEmailThisShow: _selectedArtifact == null
                ? null
                : () => _emailSelectedReport(
                    allShows: false,
                    includeReports: _selectedReportName != 'legs',
                    includeLegs: _selectedReportName == 'legs',
                  ),
            onEmailAllShows:
                _selectedArtifact == null ||
                    _selectedReportName == 'checkin_sheet'
                ? null
                : () => _emailSelectedReport(
                    allShows: true,
                    includeReports: _selectedReportName != 'legs',
                    includeLegs: _selectedReportName == 'legs',
                  ),
            onEmailReportsAndLegs:
                _selectedArtifact == null ||
                    !const {
                      'exhibitor_report',
                      'legs',
                    }.contains(_selectedReportName)
                ? null
                : () => _emailSelectedReport(
                    allShows: false,
                    includeReports: true,
                    includeLegs: true,
                  ),
            onEmailArbaAgain:
                _selectedReportName == 'arba_report' &&
                    _selectedArtifact != null &&
                    _isGenerated(_selectedArtifact!) &&
                    _arbaReportsHaveBeenSent
                ? _emailSelectedArbaReportAgain
                : null,
          ),
        ],
      ],
    ],
  );
}

class _SelectedReportStatus extends StatelessWidget {
  final ReportArtifactSummary? artifact;
  final String? reportName;
  final String Function(String reportName) friendlyReportName;
  final bool downloading;
  final bool downloadingCsv;
  final bool queueing;
  final bool sending;
  final VoidCallback? onDownload;
  final VoidCallback? onDownloadCsv;
  final VoidCallback? onQueue;
  final VoidCallback? onEmailThisShow;
  final VoidCallback? onEmailAllShows;
  final VoidCallback? onEmailReportsAndLegs;
  final VoidCallback? onEmailArbaAgain;

  const _SelectedReportStatus({
    required this.artifact,
    required this.reportName,
    required this.friendlyReportName,
    required this.downloading,
    required this.downloadingCsv,
    required this.onDownloadCsv,
    required this.queueing,
    required this.sending,
    required this.onDownload,
    required this.onQueue,
    required this.onEmailThisShow,
    required this.onEmailAllShows,
    required this.onEmailReportsAndLegs,
    required this.onEmailArbaAgain,
  });

  @override
  Widget build(BuildContext context) {
    final selectedReportName = reportName;
    final status =
        artifact?.statusLabel ??
        closeoutReportStatusLabel(closeoutReportUiStatus(null));
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        border: Border.all(color: Theme.of(context).dividerColor),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            selectedReportName == null
                ? 'No report selected'
                : friendlyReportName(selectedReportName),
            style: Theme.of(context).textTheme.titleSmall,
          ),
          const SizedBox(height: 4),
          Text('Status: $status'),
          if (artifact == null && selectedReportName != null) ...[
            const SizedBox(height: 4),
            Text(
              selectedReportName == 'exhibitor_print_pack'
                  ? 'Generate the print pack to prepare one downloadable PDF.'
                  : onDownloadCsv != null
                  ? 'No PDF has been generated for this selection. You can download current report data as CSV.'
                  : 'No report artifact exists for this exact selection. This usually means the selected section has no eligible shown entries.',
            ),
          ],
          if (artifact?.generatedAt?.isNotEmpty == true) ...[
            const SizedBox(height: 4),
            Text('Generated: ${_formatGeneratedAt(artifact!.generatedAt!)}'),
          ],
          const SizedBox(height: 12),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              OutlinedButton.icon(
                onPressed: downloading ? null : onDownload,
                icon: downloading
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.download_outlined),
                label: Text(
                  onDownloadCsv != null &&
                          selectedReportName != 'michelles_special_report'
                      ? 'Download PDF'
                      : 'Download',
                ),
              ),
              if (onDownloadCsv != null)
                OutlinedButton.icon(
                  key: const ValueKey('other-reports-download-csv'),
                  onPressed: downloadingCsv ? null : onDownloadCsv,
                  icon: downloadingCsv
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.table_view_outlined),
                  label: Text(
                    downloadingCsv ? 'Preparing CSV…' : 'Download CSV',
                  ),
                ),
            ],
          ),
          if (onDownloadCsv != null) ...[
            const SizedBox(height: 8),
            const Text(
              'CSV uses current data with the same scope as this report.',
            ),
          ],
          const SizedBox(height: 10),
          FilledButton.icon(
            onPressed: queueing ? null : onQueue,
            icon: queueing
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh),
            label: Text(
              artifact?.artifactStatus == 'generated'
                  ? 'Regenerate Selected Report'
                  : 'Generate Selected Report',
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: _emailButtons(selectedReportName),
          ),
        ],
      ),
    );
  }

  List<Widget> _emailButtons(String? reportName) {
    if (reportName == 'exhibitor_print_pack') return const [];
    final labels = switch (reportName) {
      'arba_report' => const ['Email All to ARBA'],
      'exhibitor_report' => const [
        'Email Exhibitor Reports',
        'Email Exhibitor Reports & Legs',
      ],
      'legs' => const [
        'Email Exhibitor Legs',
        'Email Exhibitor Reports & Legs',
      ],
      'checkin_sheet' => const ['Email Check-In Sheet'],
      _ => const ['Email This Show', 'Email All Shows'],
    };
    if (reportName == 'arba_report') {
      return [
        Tooltip(
          message: onEmailArbaAgain == null
              ? 'Send all ARBA reports from Step 8 first.'
              : 'Resend only the selected ARBA report and include the optional message above.',
          child: OutlinedButton.icon(
            onPressed: sending ? null : onEmailArbaAgain,
            icon: sending
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.email_outlined),
            label: Text(
              sending
                  ? 'Sending…'
                  : onEmailArbaAgain == null
                  ? 'Email All to ARBA'
                  : 'Email This ARBA Report Again',
            ),
          ),
        ),
      ];
    }
    return List<Widget>.generate(labels.length, (index) {
      final enabled = reportName == 'exhibitor_report' || reportName == 'legs'
          ? (index == 0 ? onEmailThisShow : onEmailReportsAndLegs)
          : (index == 0 ? onEmailThisShow : onEmailAllShows);
      return Tooltip(
        message: enabled == null
            ? 'No eligible email recipient is configured for this report.'
            : '',
        child: OutlinedButton.icon(
          onPressed: sending ? null : enabled,
          icon: sending
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.email_outlined),
          label: Text(sending ? 'Sending…' : labels[index]),
        ),
      );
    });
  }

  String _formatGeneratedAt(String value) {
    final dateTime = DateTime.tryParse(value)?.toLocal();
    if (dateTime == null) return value;
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    final hour = dateTime.hour % 12 == 0 ? 12 : dateTime.hour % 12;
    final minute = dateTime.minute.toString().padLeft(2, '0');
    final meridiem = dateTime.hour >= 12 ? 'PM' : 'AM';
    return '${months[dateTime.month - 1]} ${dateTime.day}, ${dateTime.year} at $hour:$minute $meridiem';
  }
}
