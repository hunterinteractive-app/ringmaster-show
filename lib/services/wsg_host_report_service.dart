import 'dart:convert';

import 'package:ringmaster_show/services/ringmaster_backend.dart';

import '../utils/file_download.dart';
import 'app_session.dart';

class WsgHostReport {
  const WsgHostReport(this.data);

  final Map<String, dynamic> data;

  String get offeringId => data['offering_id'] as String;
  String get name => data['name'] as String;
  String get status => data['sanction_status'] as String;
  String? get dueDate => data['due_date'] as String?;
  String? get sentAt => data['sent_at'] as String?;
  String get recipient => data['recipient_email'] as String? ?? '';
  String get recipientOverride => data['recipient_override'] as String? ?? '';
  String? get directoryEmail => data['directory_email'] as String?;
  bool get sentCopyAvailable => data['sent_copy_available'] == true;
  bool get autoSend => data['auto_send'] == true;
  String? get publishedAt => data['published_at'] as String?;
  bool get published => publishedAt != null;
  bool get deliveryPending => data['delivery_pending'] == true;
  bool get readyToSend =>
      status == 'sanctioned' &&
      autoSend &&
      recipient.isNotEmpty &&
      sentAt == null &&
      published;
}

class WsgHostReportService {
  WsgHostReportService({SupabaseClient? client})
    : _client = client ?? ringMasterClient;

  final SupabaseClient _client;

  Future<List<WsgHostReport>> reports(String showId) async {
    final rows =
        await _client.rpc('get_wsg_host_reports', params: {'p_show': showId})
            as List;
    return [
      for (final row in rows)
        WsgHostReport(Map<String, dynamic>.from(row as Map)),
    ];
  }

  Future<void> save(
    String offeringId, {
    required String status,
    required String? dueDate,
    required String recipient,
    required bool autoSend,
  }) async {
    _checkWrite();
    await _client.rpc(
      'update_wsg_host_report',
      params: {
        'p_offering': offeringId,
        'p_status': status,
        'p_due_date': dueDate,
        'p_email': recipient.trim(),
        'p_auto_send': autoSend,
      },
    );
  }

  Future<void> recordSent(String offeringId) async {
    _checkWrite();
    await _client.rpc(
      'update_wsg_host_report',
      params: {'p_offering': offeringId, 'p_record_sent': true},
    );
  }

  Future<void> download(String offeringId, {bool sentCopy = false}) async {
    final response = await _client.functions.invoke(
      'wsg-host-report',
      body: {
        'action': sentCopy ? 'download_sent' : 'download',
        'offering_id': offeringId,
      },
    );
    final data = Map<String, dynamic>.from(response.data as Map);
    await downloadFileBytes(
      base64Decode(data['pdf'] as String),
      fileName: data['filename'] as String,
      mimeType: 'application/pdf',
    );
  }

  Future<bool> sendWithClubReports(String showId, WsgHostReport report) async {
    _checkWrite();
    final response = await _client.functions.invoke(
      'wsg-host-report',
      body: {
        'action': 'send_with_club_reports',
        'show_id': showId,
        'offering_id': report.offeringId,
        'expected_recipient': report.recipient,
        'expected_published_at': report.publishedAt,
      },
    );
    return (response.data as Map)['sent'] == true;
  }

  void _checkWrite() {
    if (AppSession.supportReadOnly) {
      throw StateError('Exit support mode to make changes.');
    }
  }
}
