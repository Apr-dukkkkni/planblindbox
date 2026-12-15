import 'package:flutter_test/flutter_test.dart';
import 'package:plan_blind_box/mod_platform/package/mod_package_models.dart';
import 'package:plan_blind_box/mod_platform/mod_platform_services.dart';
import 'package:plan_blind_box/mod_platform/package/theme_package_payload.dart';
import 'package:plan_blind_box/mod_platform/runtime/mod_content_consumer.dart';
import 'package:plan_blind_box/mod_platform/runtime/mod_content_manager.dart';
import 'package:plan_blind_box/mod_platform/runtime/theme_consumer.dart';
import 'package:plan_blind_box/theme/theme_controller.dart';

void main() {
  group('ThemeConsumer', () {
    late ThemeController controller;
    late ThemeConsumer consumer;

    setUp(() {
      controller = ThemeController();
      consumer = ThemeConsumer(controller);
    });

    tearDown(() {
      controller.dispose();
    });

    test(
      'publishes a validated theme through the production consumer registry',
      () async {
        final services = ModPlatformServices.standard(
          additionalConsumers: [consumer],
        );
        controller.setActiveOwner(41);

        final package = _validatedThemePackage();
        final installation = _installation(
          ownerId: 41,
          installationId: 'theme-install-1',
          updatedAt: '2026-11-30T10:00:00.000Z',
        );
        final manager = ModContentManager(
          ownerId: 41,
          consumerRegistry: services.consumerRegistry,
          loadPackage: (_) async => package,
        );

        expect(
          services.handlerRegistry.registeredKeys,
          contains('content:theme'),
        );
        expect(
          services.consumerRegistry.registeredKeys,
          contains('content:theme'),
        );
        expect(
          services.consumerRegistry.exclusivityGroupForHandlerKey(
            'content:theme',
          ),
          'appearance.theme',
        );
        expect(
          services.consumerRegistry.exclusivityGroupForHandlerKey(
            'content:task_template',
          ),
          isNull,
        );
        expect(await manager.activateInstallation(installation), isTrue);
        expect(controller.activeTheme?.ownerId, 41);
        expect(controller.activeTheme?.installationId, 'theme-install-1');
        expect(controller.activeTheme?.tokens['forest'], '#25493E');

        await manager.deactivateInstallation(installation);
        expect(controller.activeTheme, isNull);
      },
    );

    test('isolates profiles by owner and switches the visible owner', () async {
      controller.setActiveOwner(10);
      await consumer.activate(
        _activationContext(
          ownerId: 10,
          installationId: 'owner-10-theme',
          updatedAt: '2026-11-30T10:00:00.000Z',
        ),
      );
      expect(controller.activeTheme?.installationId, 'owner-10-theme');

      controller.setActiveOwner(20);
      expect(controller.activeTheme, isNull);
      await consumer.activate(
        _activationContext(
          ownerId: 20,
          installationId: 'owner-20-theme',
          updatedAt: '2026-11-30T10:01:00.000Z',
          forest: '#123456',
        ),
      );
      expect(controller.activeTheme?.ownerId, 20);
      expect(controller.activeTheme?.tokens['forest'], '#123456');

      controller.setActiveOwner(10);
      expect(controller.activeTheme?.installationId, 'owner-10-theme');
      expect(controller.activeTheme?.tokens['forest'], '#25493E');
    });

    test(
      'newest enabled theme wins independent of restore iteration order',
      () async {
        controller.setActiveOwner(41);
        await consumer.activate(
          _activationContext(
            ownerId: 41,
            installationId: 'newer-theme',
            updatedAt: '2026-11-30T10:02:00.000Z',
            forest: '#222222',
          ),
        );
        await consumer.activate(
          _activationContext(
            ownerId: 41,
            installationId: 'older-theme',
            updatedAt: '2026-11-30T10:01:00.000Z',
            forest: '#111111',
          ),
        );

        expect(controller.activeTheme?.installationId, 'newer-theme');
        expect(controller.activeTheme?.tokens['forest'], '#222222');
      },
    );

    test('deactivating the selected installation clears its theme', () async {
      controller.setActiveOwner(41);
      await consumer.activate(
        _activationContext(
          ownerId: 41,
          installationId: 'selected-theme',
          updatedAt: '2026-11-30T10:02:00.000Z',
        ),
      );

      await consumer.deactivate(
        ModContentDeactivationContext(
          ownerId: 41,
          installation: _installation(
            ownerId: 41,
            installationId: 'selected-theme',
            updatedAt: '2026-11-30T10:02:00.000Z',
          ),
        ),
      );

      expect(controller.activeTheme, isNull);
    });

    test('stale deactivation cannot remove a different installation', () async {
      controller.setActiveOwner(41);
      await consumer.activate(
        _activationContext(
          ownerId: 41,
          installationId: 'current-theme',
          updatedAt: '2026-11-30T10:02:00.000Z',
        ),
      );
      await consumer.deactivate(
        ModContentDeactivationContext(
          ownerId: 41,
          installation: _installation(ownerId: 41, installationId: 'old-theme'),
        ),
      );

      expect(controller.activeTheme?.installationId, 'current-theme');
    });

    test(
      'activation is idempotent and deactivation is safe when absent',
      () async {
        controller.setActiveOwner(41);
        final context = _activationContext(
          ownerId: 41,
          installationId: 'theme-install-1',
          updatedAt: '2026-11-30T10:00:00.000Z',
        );

        await consumer.activate(context);
        final first = controller.activeTheme;
        await consumer.activate(context);
        expect(controller.activeTheme, same(first));

        await consumer.deactivate(
          ModContentDeactivationContext(
            ownerId: 41,
            installation: _installation(
              ownerId: 41,
              installationId: 'missing-installation',
            ),
          ),
        );
        expect(controller.activeTheme?.installationId, 'theme-install-1');
      },
    );

    test('rejects a non-theme payload or handler key', () async {
      final wrongPackage = ModValidatedPackage(
        manifest: _manifest(),
        fileDigests: const <String, String>{},
        payload: ModTaskTemplateDocument(
          templates: const <Map<String, dynamic>>[],
        ),
        handlerKey: 'content:task_template',
      );
      final context = ModContentActivationContext(
        ownerId: 41,
        installation: _installation(
          ownerId: 41,
          installationId: 'wrong-package',
        ),
        package: wrongPackage,
      );

      await expectLater(
        consumer.activate(context),
        throwsA(isA<FormatException>()),
      );
      expect(controller.themeForOwner(41), isNull);
    });
  });
}

ModValidatedPackage _validatedThemePackage() => ModValidatedPackage(
  manifest: _manifest(),
  fileDigests: const <String, String>{},
  payload: _themePayload(),
  handlerKey: 'content:theme',
);

Map<String, dynamic> _manifest() => <String, dynamic>{
  'id': 'com.example.theme',
  'version': '1.0.0',
  'publisher': <String, dynamic>{'id': 'publisher.example'},
  'permissions': <Map<String, dynamic>>[],
};

ThemePackagePayload _themePayload({String forest = '#25493E'}) =>
    ThemePackagePayload.fromJson(<String, dynamic>{
      'schemaVersion': 1,
      'tokens': <String, dynamic>{
        'canvas': '#F7F8F3',
        'surface': '#FFFFFF',
        'inputSurface': '#F7F8F5',
        'forest': forest,
        'deepForest': '#193B32',
        'leaf': '#6B9A79',
        'paleGreen': '#E5F0E5',
        'ink': '#23392E',
        'muted': '#78877B',
        'amber': '#EFAE5F',
        'paleAmber': '#FFF2DB',
        'rose': '#C6514A',
        'paleRose': '#FFECE9',
        'border': '#EBEEE6',
      },
    });

ModContentActivationContext _activationContext({
  required int ownerId,
  required String installationId,
  required String updatedAt,
  String forest = '#25493E',
}) => ModContentActivationContext(
  ownerId: ownerId,
  installation: _installation(
    ownerId: ownerId,
    installationId: installationId,
    updatedAt: updatedAt,
  ),
  package: ModValidatedPackage(
    manifest: _manifest(),
    fileDigests: const <String, String>{},
    payload: _themePayload(forest: forest),
    handlerKey: 'content:theme',
  ),
);

Map<String, dynamic> _installation({
  required int ownerId,
  required String installationId,
  String updatedAt = '2026-11-30T10:00:00.000Z',
}) => <String, dynamic>{
  'ownerId': ownerId,
  'isV1Package': true,
  'status': 'installed',
  'enabled': true,
  'grantedPermissions': <String>[],
  'installationId': installationId,
  'installedModId': 'com.example.theme',
  'installedVersion': '1.0.0',
  'publisherId': 'publisher.example',
  'packageHandlerKey': 'content:theme',
  'updatedAt': updatedAt,
};
