import 'dart:convert';

import '../manifest/mod_manifest_v1_validator.dart';
import 'mod_package_handler.dart';
import 'mod_package_handler_registry.dart';
import 'mod_package_integrity.dart';
import 'mod_package_models.dart';

/// Validates common package metadata and delegates profile-specific content
/// validation to a registered [ModPackageHandler]. ZIP decoding and streaming
/// limits remain separate so the installer can bound expansion before inflate.
class ModPackageValidator {
  ModPackageValidator({
    required ModPackageHandlerRegistry handlerRegistry,
    ModManifestV1Validator? manifestValidator,
    ModPackageIntegrity? integrity,
  }) : _manifestValidator = manifestValidator ?? ModManifestV1Validator(),
       _integrity = integrity ?? ModPackageIntegrity(),
       _handlerRegistry = handlerRegistry;

  final ModManifestV1Validator _manifestValidator;
  final ModPackageIntegrity _integrity;
  final ModPackageHandlerRegistry _handlerRegistry;

  /// Exposes the same path rules to the installed-directory loader.
  static void validatePackagePath(String path) =>
      ModPackageIntegrity.validatePath(path);

  ModValidatedPackage validate(Map<String, List<int>> files) {
    if (files.isEmpty || files.length > ModPackageLimits.maxFiles) {
      throw const FormatException('MOD 包文件数量无效');
    }
    var expandedBytes = 0;
    for (final entry in files.entries) {
      ModPackageIntegrity.validatePath(entry.key);
      if (entry.value.length > ModPackageLimits.maxFileBytes) {
        throw FormatException('文件超过 20 MiB：${entry.key}');
      }
      expandedBytes += entry.value.length;
      if (expandedBytes > ModPackageLimits.maxExpandedBytes) {
        throw const FormatException('MOD 包解压后总大小超过 100 MiB');
      }
    }

    final manifestBytes = files['manifest.json'];
    final integrityBytes = files['integrity.json'];
    if (manifestBytes == null || integrityBytes == null) {
      throw const FormatException('MOD 包必须包含 manifest.json 和 integrity.json');
    }
    if (manifestBytes.length > ModPackageLimits.maxManifestBytes) {
      throw const FormatException('manifest.json 超过 64 KiB');
    }
    if (integrityBytes.length > ModPackageLimits.maxIntegrityBytes) {
      throw const FormatException('integrity.json 超过 64 KiB');
    }

    final fileDigests = _integrity.verify(
      files: files,
      integrityJson: utf8.decode(integrityBytes, allowMalformed: false),
    );
    final manifestRaw = utf8.decode(manifestBytes, allowMalformed: false);
    final manifest = _manifestValidator.parse(manifestRaw);

    final handler = _handlerRegistry.resolve(manifest);
    final payload = handler.validate(
      ModPackageHandlerContext(manifest: manifest, files: files),
    );

    return ModValidatedPackage(
      manifest: Map<String, dynamic>.unmodifiable(manifest),
      handlerKey: handler.key,
      payload: payload,
      fileDigests: fileDigests,
    );
  }
}
