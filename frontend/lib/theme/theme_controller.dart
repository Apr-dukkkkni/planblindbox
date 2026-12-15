import 'package:flutter/foundation.dart';

/// One validated theme profile contributed by an installed MOD.
///
/// The controller stores data only. It does not create ThemeData or interpret
/// package-provided code; the Flutter presentation layer consumes [tokens].
class ThemeProfileActivation {
  ThemeProfileActivation({
    required this.ownerId,
    required this.installationId,
    required this.modId,
    required this.version,
    required Map<String, String> tokens,
    this.updatedAt,
  }) : tokens = Map<String, String>.unmodifiable(tokens);

  final int ownerId;
  final String installationId;
  final String modId;
  final String version;
  final Map<String, String> tokens;

  /// Host-owned installation update timestamp used to choose the most
  /// recently enabled theme when reconciling old duplicate enabled records.
  final String? updatedAt;
}

/// Account-scoped in-memory projection of the one enabled Theme MOD profile.
///
/// ThemeConsumer declares an exclusive group, so normal enable operations
/// disable the previous theme before activating another one. The timestamp
/// comparison is a defensive reconciliation rule for legacy databases that
/// may contain more than one enabled theme record.
class ThemeController extends ChangeNotifier {
  final Map<int, ThemeProfileActivation> _profilesByOwner = {};
  int? _activeOwnerId;

  int? get activeOwnerId => _activeOwnerId;

  /// The currently effective theme for the selected local account.
  ThemeProfileActivation? get activeTheme {
    final ownerId = _activeOwnerId;
    if (ownerId == null) return null;
    return themeForOwner(ownerId);
  }

  /// Returns the effective theme for [ownerId] without changing account state.
  ThemeProfileActivation? themeForOwner(int ownerId) =>
      _profilesByOwner[ownerId];

  /// Selects which account's theme is visible to the host application.
  /// Profiles belonging to other accounts remain isolated and are never
  /// returned by [activeTheme].
  void setActiveOwner(int ownerId) {
    if (_activeOwnerId == ownerId) return;
    _activeOwnerId = ownerId;
    notifyListeners();
  }

  /// Publishes a validated profile. Repeated activation of the same
  /// installation is idempotent. A newer profile wins if old duplicate
  /// enabled records are encountered during startup reconciliation.
  void activate({
    required int ownerId,
    required String installationId,
    required String modId,
    required String version,
    required Map<String, String> tokens,
    String? updatedAt,
  }) {
    if (installationId.isEmpty || modId.isEmpty || version.isEmpty) {
      throw ArgumentError('主题安装身份字段不能为空');
    }

    final next = ThemeProfileActivation(
      ownerId: ownerId,
      installationId: installationId,
      modId: modId,
      version: version,
      tokens: tokens,
      updatedAt: updatedAt,
    );
    final previous = _profilesByOwner[ownerId];
    if (previous != null) {
      if (previous.installationId == installationId &&
          _sameProfile(previous, next)) {
        return;
      }
      if (previous.installationId != installationId &&
          _compareRecency(next, previous) <= 0) {
        return;
      }
    }

    _profilesByOwner[ownerId] = next;
    if (_activeOwnerId == ownerId && !_sameNullableProfile(previous, next)) {
      notifyListeners();
    }
  }

  /// Removes only the projection owned by the specified installation.
  /// A stale deactivation cannot clear a newer installation's theme.
  void deactivate({required int ownerId, required String installationId}) {
    final current = _profilesByOwner[ownerId];
    if (current == null || current.installationId != installationId) return;
    _profilesByOwner.remove(ownerId);
    if (_activeOwnerId == ownerId) notifyListeners();
  }

  /// Clears the in-memory theme contribution for one account.
  void deactivateOwner(int ownerId) {
    if (_profilesByOwner.remove(ownerId) == null) return;
    if (_activeOwnerId == ownerId) notifyListeners();
  }

  static bool _sameNullableProfile(
    ThemeProfileActivation? left,
    ThemeProfileActivation? right,
  ) {
    if (identical(left, right)) return true;
    if (left == null || right == null) return false;
    return _sameProfile(left, right);
  }

  static bool _sameProfile(
    ThemeProfileActivation left,
    ThemeProfileActivation right,
  ) {
    if (left.ownerId != right.ownerId ||
        left.installationId != right.installationId ||
        left.modId != right.modId ||
        left.version != right.version ||
        left.updatedAt != right.updatedAt ||
        left.tokens.length != right.tokens.length) {
      return false;
    }
    for (final entry in left.tokens.entries) {
      if (right.tokens[entry.key] != entry.value) return false;
    }
    return true;
  }

  /// Positive means [left] is more recent/preferred than [right]. ISO-8601
  /// timestamps are host-generated and parseable; installation ID provides a
  /// stable tie-breaker for old records without timestamps or equal timestamps.
  static int _compareRecency(
    ThemeProfileActivation left,
    ThemeProfileActivation right,
  ) {
    final leftTime = DateTime.tryParse(left.updatedAt ?? '');
    final rightTime = DateTime.tryParse(right.updatedAt ?? '');
    if (leftTime != null && rightTime != null) {
      final byTime = leftTime.compareTo(rightTime);
      if (byTime != 0) return byTime;
    } else if (leftTime != null) {
      return 1;
    } else if (rightTime != null) {
      return -1;
    }
    return left.installationId.compareTo(right.installationId);
  }
}
