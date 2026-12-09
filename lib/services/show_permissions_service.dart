// lib/services/show_permissions_service.dart

import 'package:ringmaster_show/services/ringmaster_backend.dart';
import 'package:ringmaster_show/services/app_session.dart';

class ShowPermissions {
  final bool canManageShow;
  final bool canEnterResults;
  final bool canFinalizeShow;
  final bool canEmailReports;
  final bool canManageEntries;
  final bool canManageJudges;
  final bool canManageShowSettings;
  final bool canManageContests;
  final bool isSupportMode;
  final bool isReadOnlySupportMode;

  const ShowPermissions({
    required this.canManageShow,
    required this.canEnterResults,
    required this.canManageShowSettings,
    required this.canManageContests,
    required this.canFinalizeShow,
    required this.canEmailReports,
    required this.canManageEntries,
    required this.canManageJudges,
    required this.isSupportMode,
    required this.isReadOnlySupportMode,
  });

  bool get contestsOnly =>
      canManageContests &&
      !(canManageShow ||
          canManageShowSettings ||
          canManageEntries ||
          canManageJudges ||
          canEnterResults ||
          canFinalizeShow ||
          canEmailReports);

  static const none = ShowPermissions(
    canManageShow: false,
    canEnterResults: false,
    canManageShowSettings: false,
    canManageContests: false,
    canFinalizeShow: false,
    canEmailReports: false,
    canManageEntries: false,
    canManageJudges: false,
    isSupportMode: false,
    isReadOnlySupportMode: false,
  );
}

class ShowPermissionsService {
  ShowPermissionsService._();

  static SupabaseClient get _client => ringMasterClient;

  static Future<ShowPermissions> load(String showId) async {
    final user = _client.auth.currentUser;
    final effectiveUserId = AppSession.effectiveUserId ?? user?.id;
    final isSupportMode = AppSession.supportReadOnly;

    if (user == null || effectiveUserId == null || effectiveUserId.isEmpty) {
      return ShowPermissions.none;
    }

    // Resolve this using the effective user so support mode reflects the
    // person being viewed, not the support agent's own global access.
    final isSuperAdmin = await _isSuperAdmin(effectiveUserId);

    if (isSuperAdmin && !isSupportMode) {
      return const ShowPermissions(
        canManageShow: true,
        canEnterResults: true,
        canManageShowSettings: true,
        canManageContests: true,
        canFinalizeShow: true,
        canEmailReports: true,
        canManageEntries: true,
        canManageJudges: true,
        isSupportMode: false,
        isReadOnlySupportMode: false,
      );
    }

    final results = await Future.wait<bool>([
      _rpcBool('user_can_manage_show', showId, effectiveUserId),
      _rpcBool('user_can_enter_results', showId, effectiveUserId),
      _rpcBool('user_can_finalize_show', showId, effectiveUserId),
      _rpcBool('user_can_email_reports', showId, effectiveUserId),
      _rpcBool('user_can_manage_entries', showId, effectiveUserId),
      _rpcBool('user_can_manage_judges', showId, effectiveUserId),
      _rpcBool('user_can_manage_show_settings', showId, effectiveUserId),
      _client
          .rpc(
            'user_can_manage_show_contests',
            params: {'p_show_id': showId, 'p_user_id': effectiveUserId},
          )
          .then((value) => value == true, onError: (Object _) => false),
    ]);

    return ShowPermissions(
      canManageShow: isSuperAdmin || results[0],
      canEnterResults: isSuperAdmin || results[1],
      canFinalizeShow: isSuperAdmin || results[2],
      canEmailReports: isSuperAdmin || results[3],
      canManageEntries: isSuperAdmin || results[4],
      canManageJudges: isSuperAdmin || results[5],
      canManageShowSettings: isSuperAdmin || results[6],
      canManageContests: isSuperAdmin || results[7],
      isSupportMode: isSupportMode,
      isReadOnlySupportMode: isSupportMode,
    );
  }

  static Future<bool> _isSuperAdmin(String userId) async {
    // Some established accounts still live in the legacy super_admins table,
    // while newer accounts use role_assignments.  Permission checks must use
    // both sources, just like the show list does.
    try {
      final legacySuperAdmin = await _client
          .from('super_admins')
          .select('user_id')
          .eq('user_id', userId)
          .maybeSingle();
      if (legacySuperAdmin != null) return true;
    } catch (_) {
      // Continue to the current role source if the legacy lookup is blocked.
    }

    try {
      final roleRows = await _client
          .from('role_assignments')
          .select('id')
          .eq('user_id', userId)
          .eq('role', 'super_admin')
          .limit(1);

      return (roleRows as List).isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> _rpcBool(
    String functionName,
    String showId,
    String effectiveUserId,
  ) async {
    try {
      final result = await _client.rpc(
        functionName,
        params: {'p_show_id': showId, 'p_user_id': effectiveUserId},
      );

      return result == true;
    } catch (_) {
      final result = await _client.rpc(
        functionName,
        params: {'p_show_id': showId},
      );

      return result == true;
    }
  }
}
