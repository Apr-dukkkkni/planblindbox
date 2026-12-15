import 'mod_package_handler.dart';
import 'theme_package_payload.dart';

/// Built-in validator for the data-only Theme Profile V1 package.
///
/// The handler validates package metadata and theme tokens only. It does not
/// create Flutter ThemeData, modify host UI state, or execute package code.
class ThemePackageHandler implements ModPackageHandler {
  static const String entrypoint = 'content/theme.json';
  static const String runtimeApiVersion = '1';

  @override
  String get key => 'content:theme';

  @override
  ThemePackagePayload validate(ModPackageHandlerContext context) {
    if (context.manifest['type'] != 'content' ||
        context.manifest['contentKind'] != 'theme') {
      throw const FormatException('ThemePackageHandler 只接受 content:theme');
    }

    context.requireRuntime(type: 'declarative', entrypoint: entrypoint);

    final permissions = context.manifest['permissions'];
    if (permissions is! List || permissions.isNotEmpty) {
      throw const FormatException('纯数据主题包不得申请宿主权限');
    }

    final runtime = context.manifest['runtime'];
    if (runtime is! Map || runtime['apiVersion'] != runtimeApiVersion) {
      throw const FormatException('主题 Runtime apiVersion 必须为 1');
    }

    context.requireExactFiles(requiredContentFiles: const <String>{entrypoint});

    return ThemePackagePayload.fromJson(context.decodeJson(entrypoint));
  }
}
