import 'package:flutter/foundation.dart';

import '../mod_platform/package/reward_rules_package_payload.dart';
import 'reward_calculation_policy.dart';

/// One validated Reward Rules profile contributed by an installed MOD.
///
/// This is an in-memory host projection only. It does not persist balances,
/// mutate the asset ledger, or execute package-provided code.
class RewardRulesProfileActivation {
  const RewardRulesProfileActivation({
    required this.ownerId,
    required this.installationId,
    required this.modId,
    required this.version,
    required this.payload,
    this.updatedAt,
  });

  final int ownerId;
  final String installationId;
  final String modId;
  final String version;
  final RewardRulesPackagePayload payload;
  final String? updatedAt;
}

/// Account-scoped projection of the currently enabled Reward Rules MOD.
///
/// The controller owns only validated configuration and projects it through
/// [RewardCalculationPolicyProvider]. Reward calculation and asset/ledger
/// transactions remain in LocalPlanRepository.
class RewardRulesController extends ChangeNotifier
    implements RewardCalculationPolicyProvider {
  final Map<int, RewardRulesProfileActivation> _profilesByOwner = {};
  int? _activeOwnerId;

  int? get activeOwnerId => _activeOwnerId;

  RewardRulesProfileActivation? get activeProfile {
    final ownerId = _activeOwnerId;
    if (ownerId == null) return null;
    return profileForOwner(ownerId);
  }

  /// Effective rules for the currently selected account, falling back to the
  /// exact reward values used by the host before Reward Rules MOD support.
  RewardRulesPackagePayload get activeRules =>
      activeProfile?.payload ?? RewardRulesPackagePayload.defaults();

  RewardRulesProfileActivation? profileForOwner(int ownerId) =>
      _profilesByOwner[ownerId];

  /// Returns the MOD-provided rules only, or null when the owner has no active
  /// Reward Rules MOD. Callers that need host defaults should use
  /// [effectiveRulesForOwner].
  RewardRulesPackagePayload? rulesForOwner(int ownerId) =>
      _profilesByOwner[ownerId]?.payload;

  RewardRulesPackagePayload effectiveRulesForOwner(int ownerId) =>
      rulesForOwner(ownerId) ?? RewardRulesPackagePayload.defaults();

  /// Projects the validated MOD profile into the host-owned reward contract.
  /// The repository resolves this by its own MOD owner ID, never by the
  /// controller's currently selected presentation account.
  @override
  RewardCalculationPolicy policyForOwner(int ownerId) {
    final rules = effectiveRulesForOwner(ownerId);
    return RewardCalculationPolicy(
      taskCompletionCoinByLevel: rules.taskCompletionCoinByLevel,
      taskCompletionExpByLevel: rules.taskCompletionExpByLevel,
      habitCheckInCoin: rules.habitCheckInCoin,
      habitCheckInExp: rules.habitCheckInExp,
    );
  }

  /// Changes the account whose rules are exposed by [activeRules].
  void setActiveOwner(int ownerId) {
    if (_activeOwnerId == ownerId) return;
    _activeOwnerId = ownerId;
    notifyListeners();
  }

  /// Publishes a validated profile. Activation is idempotent for an unchanged
  /// installation. During startup reconciliation, the newest enabled profile
  /// wins independently of installation iteration order.
  void activate({
    required int ownerId,
    required String installationId,
    required String modId,
    required String version,
    required RewardRulesPackagePayload payload,
    String? updatedAt,
  }) {
    if (installationId.isEmpty || modId.isEmpty || version.isEmpty) {
      throw ArgumentError('奖励规则安装身份字段不能为空');
    }

    final next = RewardRulesProfileActivation(
      ownerId: ownerId,
      installationId: installationId,
      modId: modId,
      version: version,
      payload: payload,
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

  /// Removes only the projection owned by [installationId]. A delayed cleanup
  /// from an older installation cannot remove a newer active profile.
  void deactivate({required int ownerId, required String installationId}) {
    final current = _profilesByOwner[ownerId];
    if (current == null || current.installationId != installationId) return;
    _profilesByOwner.remove(ownerId);
    if (_activeOwnerId == ownerId) notifyListeners();
  }

  /// Clears every in-memory reward-rule contribution for one owner.
  void deactivateOwner(int ownerId) {
    if (_profilesByOwner.remove(ownerId) == null) return;
    if (_activeOwnerId == ownerId) notifyListeners();
  }

  static bool _sameNullableProfile(
    RewardRulesProfileActivation? left,
    RewardRulesProfileActivation? right,
  ) {
    if (identical(left, right)) return true;
    if (left == null || right == null) return false;
    return _sameProfile(left, right);
  }

  static bool _sameProfile(
    RewardRulesProfileActivation left,
    RewardRulesProfileActivation right,
  ) {
    return left.ownerId == right.ownerId &&
        left.installationId == right.installationId &&
        left.modId == right.modId &&
        left.version == right.version &&
        left.updatedAt == right.updatedAt &&
        _samePayload(left.payload, right.payload);
  }

  static bool _samePayload(
    RewardRulesPackagePayload left,
    RewardRulesPackagePayload right,
  ) {
    if (left.habitCheckInCoin != right.habitCheckInCoin ||
        left.habitCheckInExp != right.habitCheckInExp ||
        left.taskCompletionCoinByLevel.length !=
            right.taskCompletionCoinByLevel.length ||
        left.taskCompletionExpByLevel.length !=
            right.taskCompletionExpByLevel.length) {
      return false;
    }
    for (var index = 0;
        index < left.taskCompletionCoinByLevel.length;
        index++) {
      if (left.taskCompletionCoinByLevel[index] !=
              right.taskCompletionCoinByLevel[index] ||
          left.taskCompletionExpByLevel[index] !=
              right.taskCompletionExpByLevel[index]) {
        return false;
      }
    }
    return true;
  }

  /// Positive means [left] is newer/preferred than [right]. Timestamps are
  /// host-generated; installation ID is a stable tie-breaker for legacy rows.
  static int _compareRecency(
    RewardRulesProfileActivation left,
    RewardRulesProfileActivation right,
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
