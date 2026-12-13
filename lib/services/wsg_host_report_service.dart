import 'dart:convert';
import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';
import 'package:ringmaster_show/services/ringmaster_backend.dart';

import '../utils/file_download.dart';
import 'app_session.dart';

enum WsgCommentCardOrder { category, exhibitor }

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
    final pdf = await _pdf(offeringId, sentCopy ? 'download_sent' : 'download');
    await downloadFileBytes(
      pdf.bytes,
      fileName: pdf.filename,
      mimeType: 'application/pdf',
    );
  }

  Future<void> printCommentCards(
    String offeringId, {
    required WsgCommentCardOrder order,
    String? category,
    int? exhibitorNumber,
  }) async {
    final pdf = await _pdf(offeringId, 'comment_cards', {
      'order': order.name,
      if (category != null) 'category': category,
      if (exhibitorNumber != null) 'exhibitor_number': exhibitorNumber,
    });
    await Printing.layoutPdf(
      name: pdf.filename,
      format: PdfPageFormat.letter.landscape,
      dynamicLayout: false,
      onLayout: (_) => pdf.bytes,
    );
  }

  Future<List<Map<String, dynamic>>> itemReturns(String offeringId) async {
    final rows =
        await _client.rpc(
              'get_wsg_item_returns',
              params: {'p_offering': offeringId},
            )
            as List;
    return [for (final row in rows) Map<String, dynamic>.from(row as Map)];
  }

  Future<void> signItemReturn({
    required String offeringId,
    required String exhibitorId,
    required List<String> selectionIds,
    required String signature,
  }) async {
    _checkWrite();
    await _client.rpc(
      'sign_wsg_item_return',
      params: {
        'p_offering': offeringId,
        'p_exhibitor': exhibitorId,
        'p_selection_ids': selectionIds,
        'p_signature': signature,
      },
    );
  }

  Future<({String filename, Uint8List bytes})> _pdf(
    String offeringId,
    String action, [
    Map<String, Object> options = const {},
  ]) async {
    final response = await _client.functions.invoke(
      'wsg-host-report',
      body: {'action': action, 'offering_id': offeringId, ...options},
    );
    final data = Map<String, dynamic>.from(response.data as Map);
    return (
      filename: data['filename'] as String,
      bytes: base64Decode(data['pdf'] as String),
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
