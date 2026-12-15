import '../package/mod_package_models.dart';
import 'mod_content_consumer.dart';
import 'task_template_contribution_store.dart';

/// Adapts the existing declarative task-template package to the generic
/// Content Consumer lifecycle. It publishes only validated data to the host's
/// task-template contribution store; it never creates tasks itself.
class TaskTemplateConsumer
    implements ModContentConsumer, ModContentOwnerScopedConsumer {
  TaskTemplateConsumer(this._contributions);

  final TaskTemplateContributionStore _contributions;

  @override
  String get handlerKey => 'content:task_template';

  @override
  Future<void> activate(ModContentActivationContext context) async {
    if (context.handlerKey != handlerKey ||
        context.payload is! ModTaskTemplateDocument) {
      throw const FormatException(
        'TaskTemplateConsumer 收到不匹配的 Package Payload',
      );
    }

    final installation = context.installation;
    final name = installation['name'];
    final publisherId = installation['publisherId'];
    final effectiveProfile = installation['effectiveProfile'];
    if (name is! String ||
        publisherId is! String ||
        effectiveProfile is! String) {
      throw const FormatException('任务模板安装记录缺少宿主元数据');
    }

    final payload = context.payload as ModTaskTemplateDocument;
    _contributions.activate(
      ownerId: context.ownerId,
      installationId: context.installationId,
      modId: context.modId,
      modName: name,
      publisherId: publisherId,
      version: context.version,
      effectiveProfile: effectiveProfile,
      templates: payload.templates,
    );
  }

  @override
  Future<void> deactivateOwner(int ownerId) async {
    _contributions.deactivateOwner(ownerId);
  }

  @override
  Future<void> deactivate(ModContentDeactivationContext context) async {
    _contributions.deactivate(
      ownerId: context.ownerId,
      installationId: context.installationId,
    );
  }
}
