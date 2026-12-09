import 'dart:async';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:printing/printing.dart';
import 'package:ringmaster_show/services/ringmaster_backend.dart';
import 'package:ringmaster_show/theme/app_theme.dart';
import 'package:ringmaster_show/utils/file_download.dart';
import 'package:ringmaster_show/reporting_core/assets/flutter_report_asset_loader.dart';
import '../models/report_artifact_summary.dart';
import '../models/base/report_request.dart';
import '../data/loaders/exhibitor_mailing_labels_loader.dart';
import '../pdf/builders/exhibitor_mailing_labels_pdf.dart';

/// Review is explicit: printing/downloading never records physical delivery.
Future<bool> showManualReportDelivery(
  BuildContext context, {
  required String showId,
  String? sectionId,
  bool beforeEmail = false,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => Theme(
        data: AppTheme.surfaceDialogTheme(Theme.of(context)),
        child: Dialog(
          child: SizedBox(
            width: 850,
            height: MediaQuery.sizeOf(context).height * .85,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Print/mail reports',
                          style: TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Close',
                        onPressed: () => Navigator.pop(context, false),
                        icon: const Icon(Icons.close),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: ManualReportDeliveryPanel(
                    showId: showId,
                    sectionId: sectionId,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: FilledButton(
                    onPressed: () => Navigator.pop(context, true),
                    child: Text(beforeEmail ? 'Continue with emails' : 'Done'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ) ??
    false;

class ManualReportDeliveryPanel extends StatefulWidget {
  const ManualReportDeliveryPanel({
    super.key,
    required this.showId,
    this.sectionId,
  });
  final String showId;
  final String? sectionId;
  @override
  State<ManualReportDeliveryPanel> createState() =>
      _ManualReportDeliveryPanelState();
}

enum _PacketAction { download, print }

class _ManualReportDeliveryPanelState extends State<ManualReportDeliveryPanel> {
  bool _loading = true, _busy = false;
  bool _reportsLoaded = false;
  bool _canDownloadAll = false, _includeAll = false;
  String? _error;
  String _family = 'results';
  List<ReportArtifactSummary> _artifacts = [];
  Map<String, Map<String, dynamic>> _contacts = {};
  Map<String, String> _delivered = {};
  Map<String, dynamic>? _pack;
  _PacketAction? _packetAction;
  bool _includeCheckoutSheet = false;
  Timer? _poll;
  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  String _key(ReportArtifactSummary a) => '${a.id}:${a.generation}';
  String _id(ReportArtifactSummary a) => '${a.metadata['exhibitor_id'] ?? ''}';
  bool _hasEmail(String id) =>
      (_contacts[id]?['email'] ?? '').toString().trim().isNotEmpty;
  String _name(String id) {
    final c = _contacts[id]!;
    return [
          c['showing_name'],
          c['display_name'],
          '${c['first_name'] ?? ''} ${c['last_name'] ?? ''}',
        ]
        .map((v) => (v ?? '').toString().trim())
        .firstWhere((v) => v.isNotEmpty, orElse: () => 'Exhibitor');
  }

  Map<String, List<ReportArtifactSummary>> get _groups {
    final groups = <String, List<ReportArtifactSummary>>{};
    for (final a in _artifacts) {
      final id = _id(a);
      if (_contacts.containsKey(id) && (_includeAll || !_hasEmail(id))) {
        groups.putIfAbsent(id, () => []).add(a);
      }
    }
    return groups;
  }

  Future<void> _load() async {
    try {
      final canDownloadAll = await ringMasterClient.rpc(
        'can_access_exhibitor_print_pack',
        params: {'p_show_id': widget.showId},
      );
      final rows = <Map<String, dynamic>>[];
      for (var offset = 0; ; offset += 500) {
        final page = await ringMasterClient
            .from('show_report_artifacts')
            .select()
            .eq('show_id', widget.showId)
            .eq('is_current', true)
            .inFilter(
              'report_name',
              _family == 'results'
                  ? ['exhibitor_report', 'legs']
                  : ['checkin_sheet'],
            )
            .order('id')
            .range(offset, offset + 499);
        rows.addAll(List<Map<String, dynamic>>.from(page));
        if (page.length < 500) break;
      }
      final artifacts = rows
          .map(ReportArtifactSummary.fromJson)
          .where(
            (a) =>
                widget.sectionId == null ||
                a.sectionIds.contains(widget.sectionId) ||
                a.metadata['section_id'] == widget.sectionId,
          )
          .toList();
      final ids = artifacts
          .map(_id)
          .where((id) => id.isNotEmpty)
          .toSet()
          .toList();
      final contacts = <String, Map<String, dynamic>>{};
      for (var offset = 0; offset < ids.length; offset += 100) {
        final rows = await ringMasterClient
            .from('exhibitors')
            .select(
              'id,email,showing_name,display_name,first_name,last_name,address_line1,address_line2,city,state,zip,phone,arba_number',
            )
            .inFilter('id', ids.skip(offset).take(100).toList());
        for (final row in rows) {
          contacts['${row['id']}'] = Map<String, dynamic>.from(row);
        }
      }
      if (ids.any((id) => !contacts.containsKey(id))) {
        throw StateError(
          'Some exhibitor contacts could not be loaded. Refresh before sending or printing.',
        );
      }
      final deliveries = <String, String>{};
      for (var offset = 0; ; offset += 500) {
        final page = await ringMasterClient
            .from('report_manual_deliveries')
            .select('artifact_id,generation,method')
            .eq('show_id', widget.showId)
            .order('artifact_id')
            .order('generation')
            .range(offset, offset + 499);
        for (final row in page) {
          deliveries['${row['artifact_id']}:${row['generation']}'] =
              '${row['method']}';
        }
        if (page.length < 500) break;
      }
      if (!mounted) return;
      setState(() {
        _artifacts = artifacts;
        _contacts = contacts;
        _delivered = deliveries;
        _reportsLoaded = true;
        _canDownloadAll = canDownloadAll == true;
        if (!_canDownloadAll && _includeAll) {
          _includeAll = false;
          _pack = null;
        }
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _reportsLoaded = false;
          _error = 'Unable to load print/mail reports: $e';
        });
      }
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } catch (e) {
      if (mounted) {
        setState(() {
          _packetAction = null;
          _error = e is PostgrestException ? e.message : '$e';
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<String> _queuePack() async {
    final id = await ringMasterClient.rpc(
      'queue_manual_report_print_pack',
      params: {
        'p_show_id': widget.showId,
        'p_section_id': widget.sectionId,
        'p_family': _family,
        if (_includeAll || _includeCheckoutSheet)
          'p_include_all_exhibitors': _includeAll,
        if (_includeCheckoutSheet) 'p_include_checkout_sheet': true,
      },
    );
    return '$id';
  }

  Future<void> _downloadPacket() async {
    if (_family == 'checkin') {
      await _run(() => _requestPack(_PacketAction.download));
      return;
    }
    var includeSheet = false;
    final choice = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => Theme(
        data: AppTheme.surfaceDialogTheme(Theme.of(dialogContext)),
        child: StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            title: const Text('Download checkout packet'),
            content: CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Include checkout sheet'),
              subtitle: const Text(
                'Add an exhibitor sign-off sheet to the front of the PDF.',
              ),
              value: includeSheet,
              onChanged: (value) =>
                  setDialogState(() => includeSheet = value ?? false),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, includeSheet),
                child: const Text('Download'),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || choice == null) return;
    await _run(
      () => _requestPack(_PacketAction.download, includeCheckoutSheet: choice),
    );
  }

  Future<void> _requestPack(
    _PacketAction action, {
    bool includeCheckoutSheet = false,
  }) async {
    setState(() {
      _packetAction = action;
      _includeCheckoutSheet = includeCheckoutSheet;
      _pack = null;
    });
    final id = await _queuePack();
    if (mounted) await _readPack(id);
  }

  Future<void> _readPack(String id) async {
    final pack = await ringMasterClient
        .from('exhibitor_print_packs')
        .select()
        .eq('id', id)
        .single();
    if (!mounted) return;
    setState(() => _pack = pack);
    switch (pack['artifact_status']) {
      case 'queued' || 'running':
        _poll = Timer(
          const Duration(seconds: 5),
          () => _run(() => _readPack(id)),
        );
      case 'generated':
        await _openPack(pack);
      default:
        setState(() => _packetAction = null);
    }
  }

  Future<void> _openPack(Map<String, dynamic> pack) async {
    // Revalidate the manifest before handing out an existing packet.
    final id = await _queuePack();
    if (!mounted) return;
    if (id != pack['id']) {
      _poll = Timer(
        const Duration(seconds: 5),
        () => _run(() => _readPack(id)),
      );
      return;
    }
    final bytes = await ringMasterClient.storage
        .from('${pack['storage_bucket']}')
        .download('${pack['storage_path']}');
    if (!mounted) return;
    final action = _packetAction;
    setState(() => _packetAction = null);
    if (action == _PacketAction.print) {
      await showDialog<void>(
        context: context,
        builder: (context) => Theme(
          data: AppTheme.surfaceDialogTheme(Theme.of(context)),
          child: Dialog(
            child: SizedBox(
              width: 850,
              height: MediaQuery.sizeOf(context).height * .85,
              child: Column(
                children: [
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Close preview'),
                    ),
                  ),
                  Expanded(
                    child: PdfPreview(
                      build: (_) => bytes,
                      pdfFileName: '${pack['file_name']}',
                      allowSharing: false,
                      canChangePageFormat: false,
                      canChangeOrientation: false,
                      canDebug: false,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    } else if (action == _PacketAction.download) {
      await downloadFileBytes(
        bytes,
        fileName: '${pack['file_name']}',
        mimeType: 'application/pdf',
      );
    }
  }

  Future<void> _labels() async {
    final labels = buildExhibitorMailingLabels([
      for (final id in _groups.keys)
        {'exhibitor_id': id, 'exhibitors': _contacts[id]},
    ]);
    final result =
        await ExhibitorMailingLabelsPdf(
          assets: FlutterReportAssetLoader(),
        ).buildFile(
          labels,
          ReportRequest(
            showId: widget.showId,
            reportName: 'exhibitor_mailing_labels',
            finalizeRunId: '',
          ),
          mode: MailingLabelMode.address,
          sort: MailingLabelSort.lastName,
        );
    await downloadFileBytes(
      Uint8List.fromList(result.bytes),
      fileName: result.fileName,
      mimeType: 'application/pdf',
    );
  }

  Future<void> _mark(
    String id,
    List<ReportArtifactSummary> reports,
    String method,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => Theme(
        data: AppTheme.surfaceDialogTheme(Theme.of(context)),
        child: AlertDialog(
          title: Text(
            method == 'pending'
                ? 'Mark delivery outstanding?'
                : 'Confirm report delivery',
          ),
          content: Text(
            method == 'pending'
                ? 'Reopen delivery for ${_name(id)}?'
                : 'Have all ${reports.length} report files for ${_name(id)} been ${method == 'mailed' ? 'mailed' : 'handed out'}?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Confirm'),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true) return;
    await ringMasterClient.rpc(
      'mark_report_manual_delivery',
      params: {
        'p_show_id': widget.showId,
        'p_artifacts': [
          for (final a in reports) {'id': a.id, 'generation': a.generation},
        ],
        'p_method': method,
      },
    );
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final groups = _groups.entries.toList()
      ..sort((a, b) => _name(a.key).compareTo(_name(b.key)));
    final pending = groups
        .where(
          (g) =>
              !_hasEmail(g.key) &&
              g.value.any((a) => !_delivered.containsKey(_key(a))),
        )
        .length;
    final working = _busy || _loading || _packetAction != null;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        DropdownButtonFormField<String>(
          isExpanded: true,
          initialValue: _family,
          decoration: const InputDecoration(labelText: 'Reports'),
          items: const [
            DropdownMenuItem(
              value: 'results',
              child: Text('Exhibitor reports and legs'),
            ),
            DropdownMenuItem(value: 'checkin', child: Text('Check-in sheets')),
          ],
          onChanged: working
              ? null
              : (v) {
                  setState(() {
                    _family = v!;
                    _includeAll = false;
                    _pack = null;
                    _loading = true;
                  });
                  _load();
                },
        ),
        if (_canDownloadAll && _family == 'results') ...[
          const SizedBox(height: 12),
          DropdownButtonFormField<bool>(
            key: ValueKey(_includeAll),
            initialValue: _includeAll,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Exhibitors'),
            items: const [
              DropdownMenuItem(value: false, child: Text('Without email')),
              DropdownMenuItem(value: true, child: Text('All exhibitors')),
            ],
            onChanged: working
                ? null
                : (value) => setState(() {
                    _includeAll = value!;
                    _pack = null;
                    _error = null;
                  }),
          ),
        ],
        const SizedBox(height: 12),
        const Text('Record delivery after reports are mailed or handed out.'),
        if (_loading) const LinearProgressIndicator(),
        if (_error != null)
          Text(
            _error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        OutlinedButton.icon(
          onPressed: working ? null : () => _run(_load),
          icon: const Icon(Icons.refresh),
          label: const Text('Refresh'),
        ),
        if (!_loading && _reportsLoaded) ...[
          Text(
            _includeAll
                ? '${groups.length} exhibitors • $pending without email awaiting print/mail'
                : '${groups.length} exhibitors without email • $pending print/mail outstanding',
          ),
          if (groups.isEmpty)
            Text(
              _includeAll
                  ? 'No reports in this selection. Generate the reports in Step 5.'
                  : 'No reports for exhibitors without email in this selection. Generate the reports in Step 5 if needed.',
            ),
          if (groups.isNotEmpty)
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  onPressed: working ? null : _downloadPacket,
                  icon: const Icon(Icons.picture_as_pdf),
                  label: Text(
                    _family == 'results'
                        ? 'Download checkout packet'
                        : 'Download check-in packet',
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: working
                      ? null
                      : () => _run(() => _requestPack(_PacketAction.print)),
                  icon: const Icon(Icons.print),
                  label: const Text('Print reports'),
                ),
                if (!_includeAll)
                  OutlinedButton.icon(
                    onPressed: working ? null : () => _run(_labels),
                    icon: const Icon(Icons.mail_outline),
                    label: const Text('Mailing labels'),
                  ),
              ],
            ),
          if (_packetAction != null)
            Semantics(
              liveRegion: true,
              child: const Text(
                'Preparing the PDF. Keep this window open for it to start automatically.',
              ),
            )
          else if (_pack?['artifact_status'] == 'generated' && _error == null)
            const Text('Packet ready.')
          else if (_pack != null && _error == null)
            Text(
              '${_pack!['error_message'] ?? 'The packet could not be prepared. Try again.'}',
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          for (final group in groups)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _name(group.key),
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    Text(
                      '${group.value.length} report files • ${group.value.where((a) => _delivered.containsKey(_key(a))).length} delivered',
                    ),
                    if (['address_line1', 'city', 'state', 'zip'].any(
                      (key) => (_contacts[group.key]![key] ?? '')
                          .toString()
                          .trim()
                          .isEmpty,
                    ))
                      const Text(
                        'Mailing address incomplete — update exhibitor details before mailing.',
                      ),
                    for (final a in group.value)
                      Text(
                        '${a.reportName == 'legs'
                            ? 'Leg certificates'
                            : a.reportName == 'checkin_sheet'
                            ? 'Check-in sheet'
                            : 'Exhibitor report'}: ${a.artifactStatus != 'generated'
                            ? 'Awaiting generation'
                            : _delivered[_key(a)] == 'mailed'
                            ? 'Mailed'
                            : _delivered[_key(a)] == 'handed_out'
                            ? 'Handed out'
                            : _hasEmail(group.key)
                            ? 'No manual delivery recorded'
                            : 'Print/mail required'}',
                      ),
                    Wrap(
                      spacing: 8,
                      children: [
                        for (final method in [
                          'mailed',
                          'handed_out',
                          'pending',
                        ])
                          TextButton(
                            onPressed:
                                working ||
                                    group.value.any(
                                      (a) => a.artifactStatus != 'generated',
                                    )
                                ? null
                                : () => _run(
                                    () => _mark(group.key, group.value, method),
                                  ),
                            child: Text(
                              method == 'mailed'
                                  ? 'Mark mailed'
                                  : method == 'handed_out'
                                  ? 'Mark handed out'
                                  : 'Mark outstanding',
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
        ],
      ],
    );
  }
}
