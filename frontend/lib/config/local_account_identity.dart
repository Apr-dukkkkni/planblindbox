import 'api_config.dart';

/// Centralizes the local account partition and MOD owner identity mapping.
///
/// The guest keeps the historical local partition [ApiConfig.userId], while
/// MOD data uses the dedicated owner ID -1. Authenticated accounts keep the
/// existing negative local partition (`-1000000 - accountId`) as their MOD
/// owner ID, so existing account-scoped MOD records and package directories
/// remain unchanged.
abstract final class LocalAccountIdentity {
  static const int _authenticatedLocalUserIdOffset = -1000000;
  static const int _guestModOwnerId = -1;

  /// Returns the local data partition used by TodayApi and CoreAutoSync.
  ///
  /// This intentionally preserves the existing partition mapping:
  /// guest -> [ApiConfig.userId], authenticated account -> -1000000 - ID.
  static int localUserIdForAccount(int? accountId) {
    if (accountId == null) return ApiConfig.userId;
    return _authenticatedLocalUserIdOffset - accountId;
  }

  /// Converts a local account partition ID to its MOD owner ID.
  ///
  /// Only the guest partition is translated. Authenticated account partition
  /// IDs are already namespaced negative IDs and must remain unchanged.
  static int modOwnerIdForLocalUser(int localUserId) {
    if (localUserId == ApiConfig.userId) return _guestModOwnerId;
    return localUserId;
  }
}
