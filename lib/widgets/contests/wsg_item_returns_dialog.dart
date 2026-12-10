import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../services/app_session.dart';
import '../../services/ringmaster_backend.dart';
import '../../services/wsg_host_report_service.dart';
import '../../theme/app_theme.dart';

class WsgItemReturnsDialog extends StatefulWidget {
  const WsgItemReturnsDialog({super.key, required this.offeringId});

  final String offeringId;

  @override
  State<WsgItemReturnsDialog> createState() => _WsgItemReturnsDialogState();
}

class _WsgItemReturnsDialogState extends State<WsgItemReturnsDialog> {
  final _service = WsgHostReportService();
  final _form = GlobalKey<FormState>();
  final _signature = TextEditingController();
  List<Map<String, dynamic>> _items = [];
  String _search = '';
  String? _exhibitorId, _error;
  bool _busy = true;

  @override
  void initState() {
    super.initState();
    _run(_load);
  }

  @override
  void dispose() {
    _signature.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final items = await _service.itemReturns(widget.offeringId);
    if (mounted) setState(() => _items = items);
  }

  Future<void> _run(Future<void> Function() operation) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await operation();
    } on PostgrestException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Unable to load or save item returns.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _sign(List<Map<String, dynamic>> pending) async {
    if (!_form.currentState!.validate()) return;
    await _run(() async {
      await _service.signItemReturn(
        offeringId: widget.offeringId,
        exhibitorId: _exhibitorId!,
        selectionIds: pending
            .map((item) => item['selection_id'] as String)
            .toList(),
        signature: _signature.text.trim(),
      );
      if (!mounted) return;
      _backToList();
      await _load();
    });
  }

  void _backToList() {
    _signature.clear();
    setState(() {
      _exhibitorId = null;
      _error = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final exhibitors = <String, List<Map<String, dynamic>>>{};
    for (final item in _items) {
      exhibitors
          .putIfAbsent(item['exhibitor_id'] as String, () => [])
          .add(item);
    }
    final selected = exhibitors[_exhibitorId];
    final pending = selected
        ?.where((item) => item['signed_at'] == null)
        .toList();
    return AlertDialog(
      title: Text(
        selected == null ? 'WSG Item Returns' : 'Sign for Returned Items',
      ),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_busy) const LinearProgressIndicator(),
              if (_error != null) ...[
                Text(_error!, style: const TextStyle(color: AppColors.danger)),
                TextButton(
                  onPressed: _busy
                      ? null
                      : () {
                          _backToList();
                          _run(_load);
                        },
                  child: const Text('Reload Item Returns'),
                ),
              ],
              if (selected == null) ...[
                TextFormField(
                  initialValue: _search,
                  decoration: const InputDecoration(
                    labelText: 'Search by exhibitor name or number',
                    prefixIcon: Icon(Icons.search),
                  ),
                  onChanged: (value) => setState(() => _search = value),
                ),
                if (!_busy && _error == null && exhibitors.isEmpty)
                  const Padding(
                    padding: EdgeInsets.only(top: 12),
                    child: Text('There are no WSG items to return.'),
                  ),
                for (final entry in exhibitors.entries)
                  if (_exhibitorLabel(
                    entry.value.first,
                  ).toLowerCase().contains(_search.trim().toLowerCase()))
                    _exhibitorTile(entry.key, entry.value),
              ] else ...[
                Text(_exhibitorLabel(selected.first)),
                const SizedBox(height: 12),
                for (final item in pending!)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: Text('${item['project_title'] ?? 'WSG item'}'),
                    subtitle: Text('${item['category'] ?? ''}'),
                  ),
                const SizedBox(height: 12),
                Text(
                  'I confirm that I received all ${pending.length} WSG items listed above.',
                ),
                const SizedBox(height: 8),
                Form(
                  key: _form,
                  child: TextFormField(
                    controller: _signature,
                    enabled: !_busy,
                    decoration: const InputDecoration(
                      labelText: 'Exhibitor’s typed signature',
                    ),
                    maxLength: 200,
                    validator: (value) => (value ?? '').trim().isEmpty
                        ? 'Enter your name to sign.'
                        : null,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy
              ? null
              : selected == null
              ? () => Navigator.pop(context)
              : _backToList,
          child: Text(selected == null ? 'Close' : 'Back'),
        ),
        if (pending != null)
          FilledButton(
            onPressed: _busy || pending.isEmpty ? null : () => _sign(pending),
            child: const Text('Sign and Save'),
          ),
      ],
    );
  }

  String _exhibitorLabel(Map<String, dynamic> item) =>
      '${item['exhibitor_name']} • #${item['exhibitor_number']}';

  Widget _exhibitorTile(String exhibitorId, List<Map<String, dynamic>> items) {
    final returned = items.where((item) => item['signed_at'] != null).toList()
      ..sort((a, b) => ('${b['signed_at']}').compareTo('${a['signed_at']}'));
    final latest = returned.firstOrNull;
    final signedAt = DateTime.tryParse('${latest?['signed_at']}')?.toLocal();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _exhibitorLabel(items.first),
            style: Theme.of(context).textTheme.titleSmall,
          ),
          Text('${returned.length} of ${items.length} items signed for'),
          if (signedAt != null)
            Text(
              'Signed by ${latest?['typed_signature']} • ${DateFormat.yMMMd().add_jm().format(signedAt)}',
            ),
          if (returned.length < items.length && !AppSession.supportReadOnly)
            OutlinedButton(
              onPressed: _busy
                  ? null
                  : () => setState(() => _exhibitorId = exhibitorId),
              child: const Text('Sign for Items'),
            ),
        ],
      ),
    );
  }
}
