import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../services/app_session.dart';
import '../../services/wsg_host_report_service.dart';
import '../../theme/app_theme.dart';

class WsgHostReportPanel extends StatefulWidget {
  const WsgHostReportPanel({
    super.key,
    required this.showId,
    required this.offeringId,
  });

  final String showId;
  final String offeringId;

  @override
  State<WsgHostReportPanel> createState() => _WsgHostReportPanelState();
}

class _WsgHostReportPanelState extends State<WsgHostReportPanel> {
  late final _service = WsgHostReportService();
  final _email = TextEditingController();
  WsgHostReport? _report;
  String _status = 'unsanctioned';
  DateTime? _dueDate;
  bool _autoSend = false;
  bool _busy = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _run(_load);
  }

  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final reports = await _service.reports(widget.showId);
    if (!mounted) return;
    _report = reports.firstWhere(
      (report) => report.offeringId == widget.offeringId,
    );
    _status = _report!.status;
    _dueDate = DateTime.tryParse(_report!.dueDate ?? '');
    _autoSend = _report!.autoSend;
    _email.text = _report!.recipientOverride;
  }

  Future<void> _run(Future<void> Function() operation) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await operation();
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickDueDate() async {
    final now = DateTime.now();
    final selected = await showDatePicker(
      context: context,
      initialDate: _dueDate ?? now,
      firstDate: DateTime(2000),
      lastDate: DateTime(2200),
      helpText: 'WSG host report due date',
      builder: (context, child) => Theme(
        data: AppTheme.surfaceDialogTheme(Theme.of(context)),
        child: child!,
      ),
    );
    if (mounted && selected != null) setState(() => _dueDate = selected);
  }

  Future<void> _recordSent() async {
    final dismiss = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => Theme(
        data: AppTheme.surfaceDialogTheme(Theme.of(dialogContext)),
        child: AlertDialog(
          title: const Text('Record report as sent?'),
          content: const Text(
            'Confirm the NARBC host report has already been sent. '
            'Recording delivery also stops automatic sending for this contest.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Record as sent'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || dismiss != true) return;
    await _run(() async {
      await _service.recordSent(widget.offeringId);
      await _load();
    });
  }

  @override
  Widget build(BuildContext context) {
    final report = _report;
    final date = _dueDate;
    final canEdit = !_busy && !AppSession.supportReadOnly;
    final published = report?.published == true;
    final sent = DateTime.tryParse(report?.sentAt ?? '')?.toLocal();

    return AppTheme.surfaceTextScope(
      context,
      child: Card(
        color: AppColors.surface,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'NARBC Host Report',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              if (_error != null)
                Text(_error!, style: const TextStyle(color: AppColors.danger)),
              if (report == null && _busy) const LinearProgressIndicator(),
              if (report == null && !_busy)
                TextButton(
                  onPressed: () => _run(_load),
                  child: const Text('Retry'),
                ),
              if (report != null) ...[
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  key: ValueKey(_status),
                  initialValue: _status,
                  decoration: const InputDecoration(
                    labelText: 'NARBC sanction status',
                  ),
                  items: const [
                    DropdownMenuItem(
                      value: 'unsanctioned',
                      child: Text('Unsanctioned'),
                    ),
                    DropdownMenuItem(
                      value: 'requested',
                      child: Text('Requested'),
                    ),
                    DropdownMenuItem(
                      value: 'sanctioned',
                      child: Text('Sanctioned'),
                    ),
                  ],
                  onChanged: canEdit
                      ? (value) => setState(() {
                          _status = value!;
                          if (_status != 'sanctioned') _autoSend = false;
                        })
                      : null,
                ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: canEdit ? _pickDueDate : null,
                  icon: const Icon(Icons.calendar_today_outlined),
                  label: Text(
                    date == null
                        ? 'Set report due date'
                        : 'Due ${DateFormat.yMMMd().format(date)}',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _email,
                  enabled: canEdit,
                  keyboardType: TextInputType.emailAddress,
                  decoration: InputDecoration(
                    labelText: 'NARBC report recipient override',
                    helperText: report.directoryEmail == null
                        ? 'Enter the address provided by NARBC.'
                        : 'Club directory: ${report.directoryEmail}',
                  ),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Send automatically with club reports'),
                  subtitle: const Text(
                    'Requires a confirmed sanction, a recipient, and published contest results.',
                  ),
                  value: _autoSend,
                  onChanged: canEdit && _status == 'sanctioned'
                      ? (value) => setState(() => _autoSend = value)
                      : null,
                ),
                Text(
                  sent != null
                      ? 'Sent ${DateFormat.yMMMd().add_jm().format(sent)}'
                      : report.deliveryPending
                      ? 'Automatic delivery is awaiting confirmation.'
                      : 'Report is awaiting delivery.',
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  children: [
                    FilledButton(
                      onPressed: canEdit
                          ? () => _run(() async {
                              await _service.save(
                                widget.offeringId,
                                status: _status,
                                dueDate: date == null
                                    ? null
                                    : DateFormat('yyyy-MM-dd').format(date),
                                recipient: _email.text,
                                autoSend: _autoSend,
                              );
                              await _load();
                            })
                          : null,
                      child: const Text('Save report settings'),
                    ),
                    OutlinedButton.icon(
                      onPressed: _busy
                          ? null
                          : () => _run(
                              () => _service.download(widget.offeringId),
                            ),
                      icon: const Icon(Icons.download_outlined),
                      label: Text(
                        published
                            ? 'Download Host Report'
                            : 'Download Draft Host Report',
                      ),
                    ),
                    if (sent == null && report.status == 'sanctioned')
                      TextButton(
                        onPressed: canEdit ? _recordSent : null,
                        child: const Text('Record as sent'),
                      ),
                    if (report.sentCopyAvailable)
                      OutlinedButton.icon(
                        onPressed: _busy
                            ? null
                            : () => _run(
                                () => _service.download(
                                  widget.offeringId,
                                  sentCopy: true,
                                ),
                              ),
                        icon: const Icon(Icons.download_outlined),
                        label: const Text('Download Sent Copy'),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
