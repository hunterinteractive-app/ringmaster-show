import 'ringmaster_backend.dart';

enum ShowEmailCopyPreference {
  closeoutReports('closeout_reports'),
  checkInSheets('checkin_sheets');

  const ShowEmailCopyPreference(this.kind);

  final String kind;

  static final _emailPattern = RegExp(
    r'^[^\s@,;<>]+@[^\s@,;<>]+\.[^\s@,;<>]+$',
  );

  static String? validationError(String? address) {
    final email = address?.trim();
    if (email == null) return null;
    if (email.isEmpty) return 'Enter an email address for copies.';
    if (email.length > 254 || !_emailPattern.hasMatch(email)) {
      return 'Enter one valid email address.';
    }
    return null;
  }

  Future<String?> load(String showId) async {
    final row = await ringMasterClient
        .from('show_email_copy_preferences')
        .select('email')
        .eq('show_id', showId)
        .eq('kind', kind)
        .maybeSingle();
    return row?['email'] as String?;
  }

  Future<void> save(String showId, String? address) async {
    final error = validationError(address);
    if (error != null) throw ArgumentError(error);
    await ringMasterClient.from('show_email_copy_preferences').upsert({
      'show_id': showId,
      'kind': kind,
      'email': address?.trim(),
    });
  }
}
