import 'package:flutter/material.dart';

import '../services/show_email_copy_preference.dart';
import '../services/ringmaster_backend.dart';
import '../theme/app_theme.dart';

class ShowEmailCopyField extends StatelessWidget {
  const ShowEmailCopyField({
    super.key,
    required this.title,
    required this.description,
    required this.address,
    required this.suggestedAddress,
    required this.onChanged,
  });

  final String title;
  final String description;
  final String? address;
  final String? suggestedAddress;
  final ValueChanged<String?>? onChanged;

  @override
  Widget build(BuildContext context) {
    final onChanged = this.onChanged;
    return AppTheme.surfaceTextScope(
      context,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(title),
            subtitle: Text(description),
            value: address != null,
            onChanged: onChanged == null
                ? null
                : (enabled) => onChanged(
                    enabled ? suggestedAddress?.trim() ?? '' : null,
                  ),
          ),
          if (address != null)
            TextFormField(
              initialValue: address,
              enabled: onChanged != null,
              keyboardType: TextInputType.emailAddress,
              autofillHints: const [AutofillHints.email],
              autocorrect: false,
              onChanged: onChanged,
              decoration: InputDecoration(
                labelText: 'Email for copies',
                border: const OutlineInputBorder(),
                errorText: ShowEmailCopyPreference.validationError(address),
              ),
            ),
        ],
      ),
    );
  }
}

class SavedShowEmailCopyField extends StatefulWidget {
  const SavedShowEmailCopyField({
    super.key,
    required this.showId,
    required this.preference,
    required this.title,
    required this.description,
    this.suggestedAddress,
    this.loadSuggestedAddress,
    this.enabled = true,
  });

  final String showId;
  final ShowEmailCopyPreference preference;
  final String title;
  final String description;
  final String? suggestedAddress;
  final Future<String> Function(String showId)? loadSuggestedAddress;
  final bool enabled;

  @override
  State<SavedShowEmailCopyField> createState() =>
      _SavedShowEmailCopyFieldState();
}

class _SavedShowEmailCopyFieldState extends State<SavedShowEmailCopyField> {
  String? _address;
  String? _savedAddress;
  String? _suggestedAddress;
  bool _loading = true;
  bool _loadFailed = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final address = await widget.preference.load(widget.showId);
      String? suggestedAddress;
      if (widget.loadSuggestedAddress case final loadSuggestedAddress?) {
        suggestedAddress = await loadSuggestedAddress(widget.showId);
      } else if (widget.suggestedAddress == null && address == null) {
        final show = await ringMasterClient
            .from('shows')
            .select('secretary_email')
            .eq('id', widget.showId)
            .maybeSingle();
        suggestedAddress = show?['secretary_email'] as String?;
      }
      if (!mounted) return;
      setState(() {
        _address = _savedAddress = address;
        _suggestedAddress = suggestedAddress;
        _loadFailed = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadFailed = true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _save() async {
    final address = _address?.trim();
    setState(() => _saving = true);
    try {
      await widget.preference.save(widget.showId, address);
      if (!mounted) return;
      setState(() => _savedAddress = address);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Copy preference saved.')));
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Could not save the copy preference. Please try again.',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.enabled && !_saving && !_loading && !_loadFailed;
    return AppTheme.surfaceTextScope(
      context,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ShowEmailCopyField(
            title: widget.title,
            description: widget.description,
            address: _address,
            suggestedAddress:
                widget.suggestedAddress ??
                _suggestedAddress ??
                ringMasterClient.auth.currentUser?.email,
            onChanged: enabled
                ? (email) => setState(() => _address = email)
                : null,
          ),
          if (_loadFailed)
            TextButton(
              onPressed: _loading ? null : _load,
              child: const Text('Retry loading copy preference'),
            ),
          if (_address?.trim() != _savedAddress)
            OutlinedButton(
              onPressed:
                  enabled &&
                      ShowEmailCopyPreference.validationError(_address) == null
                  ? _save
                  : null,
              child: Text(_saving ? 'Saving…' : 'Save copy preference'),
            ),
        ],
      ),
    );
  }
}
