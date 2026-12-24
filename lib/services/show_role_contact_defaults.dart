import 'package:ringmaster_show/services/ringmaster_backend.dart';

/// Contact details derived from the current show secretary and superintendent
/// role assignments. These are suggestions only; callers keep saved show
/// details when they already exist.
class ShowRoleContactDefaults {
  const ShowRoleContactDefaults({
    this.secretaryName = '',
    this.secretaryAddress = '',
    this.secretaryEmail = '',
    this.secretaryPhone = '',
    this.superintendentName = '',
    this.superintendentArbaNumber = '',
  });

  final String secretaryName;
  final String secretaryAddress;
  final String secretaryEmail;
  final String secretaryPhone;
  final String superintendentName;
  final String superintendentArbaNumber;

  static Future<ShowRoleContactDefaults?> load(String showId) async {
    final raw = await ringMasterClient.rpc(
      'show_role_contact_defaults',
      params: {'p_show_id': showId},
    );
    if (raw is! List || raw.isEmpty || raw.first is! Map) return null;

    final row = Map<String, dynamic>.from(raw.first as Map);
    String value(String key) => (row[key] ?? '').toString().trim();
    return ShowRoleContactDefaults(
      secretaryName: value('secretary_name'),
      secretaryAddress: value('secretary_address'),
      secretaryEmail: value('secretary_email'),
      secretaryPhone: value('secretary_phone'),
      superintendentName: value('superintendent_name'),
      superintendentArbaNumber: value('superintendent_arba_number'),
    );
  }
}

/// An assigned secretary and the contact details available for that person.
class ShowSecretaryContact {
  const ShowSecretaryContact({
    required this.assignmentId,
    required this.name,
    required this.address,
    required this.email,
    required this.phone,
  });

  final String assignmentId;
  final String name;
  final String address;
  final String email;
  final String phone;

  /// Loads the contacts in the order they were assigned.
  static Future<List<ShowSecretaryContact>> loadAssigned(String showId) async {
    final rows = await ringMasterClient.rpc<List<dynamic>>(
      'show_secretary_contact_options',
      params: {'p_show_id': showId},
    );
    return rows.cast<Map<String, dynamic>>().map((row) {
      String value(String key) => (row[key] as String?)?.trim() ?? '';
      return ShowSecretaryContact(
        assignmentId: value('assignment_id'),
        name: value('name'),
        address: value('address'),
        email: value('email'),
        phone: value('phone'),
      );
    }).toList();
  }
}
