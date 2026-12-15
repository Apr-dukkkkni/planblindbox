import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plan_blind_box/mod_platform/package/mod_package_directory_loader.dart';
import 'package:plan_blind_box/mod_platform/package/mod_package_handler.dart';
import 'package:plan_blind_box/mod_platform/package/mod_package_handler_registry.dart';
import 'package:plan_blind_box/mod_platform/package/mod_package_installer.dart';
import 'package:plan_blind_box/mod_platform/package/mod_package_models.dart';
import 'package:plan_blind_box/mod_platform/package/mod_package_validator.dart';

void main() {
  test(
    'rejects a valid Manifest profile without a registered package handler',
    () {
      expect(
        () => ModPackageValidator(
          handlerRegistry: ModPackageHandlerRegistry(handlers: const []),
        ).validate(_resourcePackFiles()),
        throwsA(
          isA<FormatException>().having(
            (error) => error.message,
            'message',
            contains('content:shop_resource_pack'),
          ),
        ),
      );
    },
  );

  test(
    'a registered custom handler validates a new profile without changing ZIP core',
    () {
      final validator = _resourcePackValidator();
      final package = validator.validate(_resourcePackFiles());

      expect(package.handlerKey, 'content:shop_resource_pack');
      expect(package.payload, isA<_ResourcePackPayload>());
      expect((package.payload as _ResourcePackPayload).resources, [
        'sample-item',
      ]);
    },
  );

  test(
    'generic installer and directory loader use the same registered handler',
    () async {
      final temp = await Directory.systemTemp.createTemp('pb-generic-handler-');
      addTearDown(() async {
        if (await temp.exists()) await temp.delete(recursive: true);
      });
      final root = Directory('${temp.path}${Platform.pathSeparator}installed');
      final validator = _resourcePackValidator();
      final installer = ModPackageInstaller(
        installationRoot: root,
        validator: validator,
      );

      final installed = await installer.installBytes(
        _zip(_resourcePackFiles()),
      );
      expect(installed.package.handlerKey, 'content:shop_resource_pack');
      expect(
        await File(
          '${installed.installDirectoryPath}${Platform.pathSeparator}'
          'content${Platform.pathSeparator}resource-pack.json',
        ).exists(),
        isTrue,
      );

      final installation = <String, dynamic>{
        'isV1Package': true,
        'manifestVersion': 1,
        'contentKind': 'shop_resource_pack',
        'packageHandlerKey': installed.package.handlerKey,
        'installedModId': installed.modId,
        'installedVersion': installed.version,
        'publisherId': 'com.example.publisher',
        'packageDirectory': installed.installDirectoryPath,
        'fileDigests': installed.package.fileDigests,
        'sourceManifest': installed.package.manifest,
        'runtime': installed.package.manifest['runtime'],
      };
      final loaded = await ModPackageDirectoryLoader(
        installationRoot: root,
        validator: validator,
      ).load(installation);

      expect(loaded.handlerKey, 'content:shop_resource_pack');
      expect((loaded.payload as _ResourcePackPayload).resources, [
        'sample-item',
      ]);
    },
  );
}

ModPackageValidator _resourcePackValidator() => ModPackageValidator(
  handlerRegistry: ModPackageHandlerRegistry(
    handlers: [_ResourcePackPackageHandler()],
  ),
);

class _ResourcePackPackageHandler implements ModPackageHandler {
  static const entrypoint = 'content/resource-pack.json';

  @override
  String get key => 'content:shop_resource_pack';

  @override
  ModPackagePayload validate(ModPackageHandlerContext context) {
    context.requireRuntime(type: 'declarative', entrypoint: entrypoint);
    context.requireExactFiles(requiredContentFiles: const {entrypoint});
    final decoded = context.decodeJson(entrypoint);
    if (decoded is! Map<String, dynamic> ||
        decoded.keys.toSet().difference({
          'schemaVersion',
          'resources',
        }).isNotEmpty ||
        decoded['schemaVersion'] != 1 ||
        decoded['resources'] is! List) {
      throw const FormatException('资源包测试文档格式无效');
    }
    return _ResourcePackPayload((decoded['resources'] as List).cast<String>());
  }
}

class _ResourcePackPayload extends ModPackagePayload {
  _ResourcePackPayload(List<String> resources)
    : resources = List<String>.unmodifiable(resources);

  final List<String> resources;

  @override
  Map<String, dynamic> toJson() => {'resources': resources};
}

Map<String, List<int>> _resourcePackFiles() {
  final manifest = <String, dynamic>{
    'manifestVersion': 1,
    'id': 'com.example.resourcepack',
    'version': '1.0.0',
    'name': {'en': 'Sample Resource Pack'},
    'publisher': {'id': 'com.example.publisher'},
    'type': 'content',
    'contentKind': 'shop_resource_pack',
    'runtime': {
      'type': 'declarative',
      'apiVersion': '1',
      'entrypoint': 'content/resource-pack.json',
    },
    'compatibility': {
      'hostApi': '^1.0.0',
      'platforms': ['android'],
    },
    'ui': {
      'allowedModes': ['modal'],
      'defaultMode': 'modal',
    },
    'storage': {
      'local': {'enabled': false, 'quotaMiB': 0, 'persistent': false},
    },
    'permissions': <Map<String, dynamic>>[],
  };
  final files = <String, List<int>>{
    'manifest.json': utf8.encode(jsonEncode(manifest)),
    'content/resource-pack.json': utf8.encode(
      jsonEncode({
        'schemaVersion': 1,
        'resources': ['sample-item'],
      }),
    ),
  };
  files['integrity.json'] = utf8.encode(
    jsonEncode({
      'algorithm': 'SHA-256',
      'files': {
        for (final entry in files.entries)
          entry.key: sha256.convert(entry.value).toString(),
      },
    }),
  );
  return files;
}

List<int> _zip(Map<String, List<int>> files) {
  final archive = Archive();
  for (final entry in files.entries) {
    archive.addFile(ArchiveFile(entry.key, entry.value.length, entry.value));
  }
  return ZipEncoder().encodeBytes(archive);
}
