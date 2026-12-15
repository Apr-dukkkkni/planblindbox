import 'dart:convert';

import '../manifest/mod_manifest_v1_validator.dart';
import 'mod_package_models.dart';

/// Context shared by package handlers after ZIP-level checks, Manifest V1
/// validation, and integrity verification have completed.
///
/// A handler is responsible only for its own package profile. It must not
/// write files, mutate the registry, grant permissions, or execute MOD code.
class ModPackageHandlerContext {
  ModPackageHandlerContext({
    required Map<String, dynamic> manifest,
    required Map<String, List<int>> files,
  }) : manifest = Map<String, dynamic>.unmodifiable(manifest),
       files = Map<String, List<int>>.unmodifiable(files);

  final Map<String, dynamic> manifest;
  final Map<String, List<int>> files;

  /// Confirms that the package uses the entry point declared by its handler.
  void requireRuntime({required String type, required String entrypoint}) {
    final declaredRuntime = manifest['runtime'];
    if (declaredRuntime is! Map ||
        declaredRuntime['type'] != type ||
        declaredRuntime['entrypoint'] != entrypoint) {
      throw FormatException('MOD Runtime 必须使用 $type / $entrypoint');
    }
  }

  /// Enforces an exact file inventory for this package profile.
  ///
  /// The common Manifest and integrity files are always required. A declared
  /// assets.icon is also required and is the only shared optional asset path;
  /// handlers can add their own required/optional content paths.
  void requireExactFiles({
    required Set<String> requiredContentFiles,
    Set<String> optionalContentFiles = const <String>{},
  }) {
    final allowed = <String>{
      'manifest.json',
      'integrity.json',
      ...requiredContentFiles,
      ...optionalContentFiles,
    };
    final requiredFiles = <String>{
      'manifest.json',
      'integrity.json',
      ...requiredContentFiles,
    };

    final assets = manifest['assets'];
    if (assets is Map && assets['icon'] is String) {
      final iconPath = assets['icon'] as String;
      allowed.add(iconPath);
      requiredFiles.add(iconPath);
    }

    final actual = files.keys.toSet();
    final missing = requiredFiles.difference(actual);
    final unexpected = actual.difference(allowed);
    if (missing.isNotEmpty || unexpected.isNotEmpty) {
      final details = <String>[];
      if (missing.isNotEmpty) {
        final missingList = missing.toList()..sort();
        details.add('缺少文件：$missingList');
      }
      if (unexpected.isNotEmpty) {
        final unexpectedList = unexpected.toList()..sort();
        details.add('包含未声明文件：$unexpectedList');
      }
      throw FormatException('MOD 包文件清单无效（${details.join('；')}）');
    }
  }

  Object? decodeJson(String path) {
    final bytes = files[path];
    if (bytes == null) throw FormatException('缺少 MOD 内容文件：$path');
    return ModManifestV1Validator.parseStrictJson(
      utf8.decode(bytes, allowMalformed: false),
    );
  }
}

/// Validates one package profile and returns its typed, data-only payload.
///
/// Keys use `content:<contentKind>` or `app:<runtime.type>`. Registering a new
/// handler must not require changes to ZIP decoding or installation commits.
abstract interface class ModPackageHandler {
  String get key;

  ModPackagePayload validate(ModPackageHandlerContext context);
}
