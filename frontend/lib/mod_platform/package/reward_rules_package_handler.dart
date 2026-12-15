import 'mod_package_handler.dart';
import 'reward_rules_package_payload.dart';

/// Validates the data-only Reward Rules Profile V1 package.
///
/// The handler never calculates or grants rewards. It only validates bounded
/// lookup tables; the host-owned RewardRulesConsumer and reward transaction
/// path remain responsible for applying them.
class RewardRulesPackageHandler implements ModPackageHandler {
  static const String entrypoint = 'content/reward-rules.json';
  static const String runtimeApiVersion = '1';
  static const int maxDocumentBytes = 16 * 1024;

  @override
  String get key => 'content:reward_rules';

  @override
  RewardRulesPackagePayload validate(ModPackageHandlerContext context) {
    if (context.manifest['type'] != 'content' ||
        context.manifest['contentKind'] != 'reward_rules') {
      throw const FormatException(
        'RewardRulesPackageHandler 只接受 content:reward_rules',
      );
    }

    context.requireRuntime(type: 'declarative', entrypoint: entrypoint);

    final permissions = context.manifest['permissions'];
    if (permissions is! List || permissions.isNotEmpty) {
      throw const FormatException('纯数据奖励规则包不得申请宿主权限');
    }

    final runtime = context.manifest['runtime'];
    if (runtime is! Map || runtime['apiVersion'] != runtimeApiVersion) {
      throw const FormatException('奖励规则 Runtime apiVersion 必须为 1');
    }

    context.requireExactFiles(
      requiredContentFiles: const <String>{entrypoint},
    );
    final documentBytes = context.files[entrypoint];
    if (documentBytes == null || documentBytes.length > maxDocumentBytes) {
      throw const FormatException('奖励规则文档不得超过 16 KiB');
    }

    return RewardRulesPackagePayload.fromJson(context.decodeJson(entrypoint));
  }
}
