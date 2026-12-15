import 'mod_package_handler.dart';
import 'mod_package_models.dart';

/// First built-in package profile. Its schema intentionally remains aligned
/// with the existing legacy task-template contract.
class TaskTemplatePackageHandler implements ModPackageHandler {
  static const entrypoint = 'content/task-templates.json';

  @override
  String get key => 'content:task_template';

  @override
  ModTaskTemplateDocument validate(ModPackageHandlerContext context) {
    context.requireRuntime(type: 'declarative', entrypoint: entrypoint);
    context.requireExactFiles(requiredContentFiles: const {entrypoint});

    final decoded = context.decodeJson(entrypoint);
    if (decoded is! Map<String, dynamic> ||
        decoded.keys.toSet().difference({
          'schemaVersion',
          'templates',
        }).isNotEmpty ||
        decoded['schemaVersion'] != 1) {
      throw const FormatException('任务模板文档格式无效');
    }
    final rawTemplates = decoded['templates'];
    if (rawTemplates is! List ||
        rawTemplates.length > ModPackageLimits.maxTaskTemplates) {
      throw const FormatException('任务模板最多只能包含 20 项');
    }

    final templates = <Map<String, dynamic>>[];
    for (final rawTemplate in rawTemplates) {
      if (rawTemplate is! Map<String, dynamic> ||
          rawTemplate.keys.toSet().difference({
            'title',
            'note',
            'targetCount',
            'importance',
            'difficulty',
          }).isNotEmpty) {
        throw const FormatException('任务模板字段无效');
      }
      final title = rawTemplate['title'];
      final note = rawTemplate['note'] ?? '';
      final targetCount = rawTemplate['targetCount'] ?? 1;
      final importance = rawTemplate['importance'] ?? 3;
      final difficulty = rawTemplate['difficulty'] ?? 3;
      if (title is! String ||
          title.trim().isEmpty ||
          title.length > 100 ||
          note is! String ||
          note.length > 500 ||
          targetCount is! int ||
          targetCount < 1 ||
          targetCount > 999 ||
          importance is! int ||
          importance < 1 ||
          importance > 5 ||
          difficulty is! int ||
          difficulty < 1 ||
          difficulty > 5) {
        throw const FormatException('任务模板参数不合法');
      }
      templates.add({
        'title': title.trim(),
        'note': note,
        'targetCount': targetCount,
        'importance': importance,
        'difficulty': difficulty,
      });
    }
    return ModTaskTemplateDocument(templates: templates);
  }
}
