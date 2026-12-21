import 'package:flutter/material.dart';

import '../models/isrba_membership.dart';
import '../models/show_addon.dart';
import '../theme/app_theme.dart';

class IsrbaMembershipRenewalDialog extends StatefulWidget {
  const IsrbaMembershipRenewalDialog({
    super.key,
    required this.item,
    required this.household,
    required this.buyer,
    required this.save,
    this.existing,
  });

  final ShowAddon item;
  final List<Map<String, dynamic>> household;
  final Map<String, dynamic> buyer;
  final IsrbaRenewal? existing;
  final Future<void> Function(Map<String, dynamic>) save;

  @override
  State<IsrbaMembershipRenewalDialog> createState() =>
      _IsrbaMembershipRenewalDialogState();
}

class _IsrbaMembershipRenewalDialogState
    extends State<IsrbaMembershipRenewalDialog> {
  final _form = GlobalKey<FormState>();
  final _members = <_Member>[];
  late IsrbaMembershipPlan _plan;
  late int _years;
  late final TextEditingController _address, _phone, _email;
  late bool _confirmed;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final renewal = widget.existing;
    _address = TextEditingController(
      text:
          renewal?.data['mailing_address'] as String? ??
          [
                widget.buyer['address_line1'],
                widget.buyer['address_line2'],
                [
                      widget.buyer['city'],
                      widget.buyer['state'],
                      widget.buyer['zip'],
                    ]
                    .whereType<String>()
                    .where((part) => part.trim().isNotEmpty)
                    .join(' '),
              ]
              .whereType<String>()
              .where((part) => part.trim().isNotEmpty)
              .join('\n'),
    );
    _phone = TextEditingController(
      text: '${renewal?.data['phone'] ?? widget.buyer['phone'] ?? ''}',
    );
    _email = TextEditingController(
      text: '${renewal?.data['email'] ?? widget.buyer['email'] ?? ''}',
    );
    _plan =
        renewal?.plan ??
        (widget.buyer['type'] == 'youth'
            ? IsrbaMembershipPlan.youth
            : IsrbaMembershipPlan.adult);
    _years = renewal?.years ?? 1;
    _confirmed = renewal?.data['confirmed'] == true;
    if (renewal == null) {
      _resetMembers();
    } else {
      for (final member in renewal.members) {
        final profile = widget.household
            .where((e) => e['id'] == member['exhibitor_id'])
            .firstOrNull;
        _members.add(_Member(member['youth'] == true, profile, saved: member));
      }
    }
  }

  void _resetMembers() {
    if (_members.isNotEmpty) {
      final replaced = List.of(_members);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        for (final member in replaced) {
          member.dispose();
        }
      });
      _members.clear();
    }
    final buyerIsYouth = widget.buyer['type'] == 'youth';
    for (var i = 0; i < _plan.adults; i++) {
      _members.add(
        _Member(false, i == 0 && !buyerIsYouth ? widget.buyer : null),
      );
    }
    for (var i = 0; i < _plan.initialYouths; i++) {
      _members.add(_Member(true, i == 0 && buyerIsYouth ? widget.buyer : null));
    }
  }

  @override
  void dispose() {
    for (final member in _members) {
      member.dispose();
    }
    _address.dispose();
    _phone.dispose();
    _email.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final ids = _members.map((member) => member.id).toSet();
    if (ids.length != _members.length || !_confirmed) {
      setState(
        () => _error = !_confirmed
            ? 'Confirm that you can renew for the selected members.'
            : 'Choose a different person for each membership.',
      );
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.save({
        'plan': _plan.name,
        'years': _plan == IsrbaMembershipPlan.lifetime ? 1 : _years,
        'members': _members.map((member) => member.toJson()).toList(),
        'mailing_address': _address.text.trim(),
        'phone': _phone.text.trim(),
        'email': _email.text.trim(),
        'confirmed': _confirmed,
      });
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.toString();
        _saving = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final youths = _members.where((member) => member.youth).length;
    final price = _plan.totalCents(_years, youths);
    final term = widget.item.membershipYear! + _years - 1;
    return Theme(
      data: AppTheme.surfaceDialogTheme(Theme.of(context)),
      child: PopScope(
        canPop: !_saving,
        child: AlertDialog(
          title: Text(widget.item.name),
          scrollable: true,
          content: SizedBox(
            width: 480,
            child: Form(
              key: _form,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  DropdownButtonFormField<IsrbaMembershipPlan>(
                    initialValue: _plan,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Membership type',
                    ),
                    items: [
                      for (final plan in IsrbaMembershipPlan.values)
                        DropdownMenuItem(value: plan, child: Text(plan.label)),
                    ],
                    onChanged: _saving
                        ? null
                        : (plan) {
                            if (plan == null || plan == _plan) return;
                            setState(() {
                              _plan = plan;
                              _confirmed = false;
                              _error = null;
                              _resetMembers();
                            });
                          },
                  ),
                  const SizedBox(height: 8),
                  Text(_plan.priceLabel),
                  const SizedBox(height: 12),
                  if (_plan != IsrbaMembershipPlan.lifetime) ...[
                    DropdownButtonFormField<int>(
                      initialValue: _years,
                      decoration: const InputDecoration(
                        labelText: 'Years to renew',
                      ),
                      items: [
                        for (var years = 1; years <= 6; years++)
                          DropdownMenuItem(
                            value: years,
                            child: Text(years == 1 ? '1 year' : '$years years'),
                          ),
                      ],
                      onChanged: _saving
                          ? null
                          : (years) {
                              if (years != null) setState(() => _years = years);
                            },
                    ),
                    const SizedBox(height: 8),
                    Text('Membership expires December 31, $term.'),
                  ],
                  for (final member in _members) _memberFields(member),
                  if (_plan == IsrbaMembershipPlan.family &&
                      _members.length < widget.household.length &&
                      _members.length < 50)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: _saving
                            ? null
                            : () => setState(() {
                                _confirmed = false;
                                _members.add(_Member(true, null));
                              }),
                        icon: const Icon(Icons.person_add_outlined),
                        label: const Text('Add another youth'),
                      ),
                    ),
                  if (_members.length > widget.household.length)
                    const Text(
                      'Add any missing people in Account Settings before renewing for them.',
                    ),
                  const SizedBox(height: 16),
                  TextFormField(
                    controller: _address,
                    enabled: !_saving,
                    maxLines: 3,
                    maxLength: 500,
                    keyboardType: TextInputType.streetAddress,
                    decoration: const InputDecoration(
                      labelText: 'Mailing address',
                      hintText: 'Street, city, state, ZIP',
                    ),
                    validator: _required,
                  ),
                  const SizedBox(height: 8),
                  TextFormField(
                    controller: _phone,
                    enabled: !_saving,
                    maxLength: 40,
                    keyboardType: TextInputType.phone,
                    decoration: const InputDecoration(
                      labelText: 'Contact phone',
                    ),
                    validator: _required,
                  ),
                  const SizedBox(height: 8),
                  TextFormField(
                    controller: _email,
                    enabled: !_saving,
                    maxLength: 254,
                    keyboardType: TextInputType.emailAddress,
                    decoration: const InputDecoration(
                      labelText: 'Contact email (optional)',
                    ),
                    validator: (value) {
                      final email = value?.trim() ?? '';
                      return email.isNotEmpty &&
                              !RegExp(
                                r'^[^\s@]+@[^\s@]+\.[^\s@]+$',
                              ).hasMatch(email)
                          ? 'Enter a valid email address.'
                          : null;
                    },
                  ),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text(
                      'I am authorized to renew for the selected members.',
                    ),
                    value: _confirmed,
                    onChanged: _saving
                        ? null
                        : (value) => setState(() => _confirmed = value == true),
                  ),
                  Text(
                    'Renewal total ${addonMoney(price, 'usd')}',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  if (_error case final error?)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(
                        error,
                        style: const TextStyle(color: AppColors.danger),
                      ),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: _saving ? null : () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: _saving ? null : _save,
              child: Text(_saving ? 'Saving…' : 'Save to Cart'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _memberFields(_Member member) {
    final group = _members
        .where((other) => other.youth == member.youth)
        .toList();
    return Padding(
      key: ObjectKey(member),
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<String>(
                  initialValue: member.id,
                  isExpanded: true,
                  decoration: InputDecoration(
                    labelText:
                        '${member.youth ? 'Youth' : 'Adult'} ${group.indexOf(member) + 1}',
                  ),
                  items: [
                    for (final profile in widget.household)
                      DropdownMenuItem(
                        value: '${profile['id']}',
                        child: Text(
                          '${profile['display_name'] ?? profile['showing_name']}',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: _saving
                      ? null
                      : (id) {
                          if (id == null || id == member.id) return;
                          setState(() {
                            _confirmed = false;
                            member.select(
                              widget.household.firstWhere((e) => e['id'] == id),
                            );
                          });
                        },
                  validator: _required,
                ),
              ),
              if (member.youth && group.length > 1)
                IconButton(
                  tooltip: 'Remove youth',
                  onPressed: _saving
                      ? null
                      : () {
                          setState(() {
                            _members.remove(member);
                            _confirmed = false;
                          });
                          WidgetsBinding.instance.addPostFrameCallback(
                            (_) => member.dispose(),
                          );
                        },
                  icon: const Icon(Icons.remove_circle_outline),
                ),
            ],
          ),
          const SizedBox(height: 8),
          TextFormField(
            controller: member.membershipNumber,
            enabled: !_saving,
            maxLength: 64,
            decoration: const InputDecoration(
              labelText: 'ISRBA membership number (optional)',
            ),
          ),
          TextFormField(
            controller: member.arba,
            enabled: !_saving,
            maxLength: 64,
            decoration: InputDecoration(
              labelText: 'ARBA number${member.youth ? '' : ' (optional)'}',
            ),
            validator: member.youth ? _required : null,
          ),
          if (member.youth)
            TextFormField(
              controller: member.birthday,
              enabled: !_saving,
              readOnly: member.birthDateFromProfile,
              keyboardType: TextInputType.datetime,
              decoration: const InputDecoration(
                labelText: 'Youth birth date (YYYY-MM-DD)',
              ),
              validator: (value) {
                final input = value?.trim() ?? '';
                final date = DateTime.tryParse(input);
                if (date == null ||
                    !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(input) ||
                    date.toIso8601String().substring(0, 10) != input ||
                    date.isAfter(DateTime.now())) {
                  return 'Enter a valid birth date.';
                }
                return null;
              },
            ),
        ],
      ),
    );
  }

  String? _required(String? value) =>
      value == null || value.trim().isEmpty ? 'Required.' : null;
}

class _Member {
  _Member(
    this.youth,
    Map<String, dynamic>? profile, {
    Map<String, dynamic>? saved,
  }) {
    if (profile != null) select(profile);
    if (saved == null) return;
    membershipNumber.text = '${saved['isrba_membership_number'] ?? ''}';
    arba.text = '${saved['arba_number'] ?? ''}';
    if (!birthDateFromProfile) birthday.text = '${saved['birthdate'] ?? ''}';
  }

  final bool youth;
  final membershipNumber = TextEditingController();
  final arba = TextEditingController();
  final birthday = TextEditingController();
  String? id;
  bool birthDateFromProfile = false;

  void select(Map<String, dynamic> profile) {
    id = '${profile['id']}';
    membershipNumber.clear();
    arba.text = '${profile['arba_number'] ?? ''}';
    birthday.text = youth ? '${profile['birth_date'] ?? ''}' : '';
    birthDateFromProfile = birthday.text.isNotEmpty;
  }

  Map<String, dynamic> toJson() => {
    'exhibitor_id': id,
    'youth': youth,
    if (membershipNumber.text.trim().isNotEmpty)
      'isrba_membership_number': membershipNumber.text.trim(),
    'arba_number': arba.text.trim(),
    if (youth) 'birthdate': birthday.text.trim(),
  };

  void dispose() {
    membershipNumber.dispose();
    arba.dispose();
    birthday.dispose();
  }
}
