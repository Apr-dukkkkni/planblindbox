import 'package:flutter_test/flutter_test.dart';
import 'package:plan_blind_box/mod_platform/mod_platform_services.dart';
import 'package:plan_blind_box/mod_platform/package/mod_package_handler.dart';
import 'package:plan_blind_box/mod_platform/package/mod_package_handler_registry.dart';
import 'package:plan_blind_box/mod_platform/package/mod_package_models.dart';
import 'package:plan_blind_box/mod_platform/package/mod_package_services.dart';
import 'package:plan_blind_box/mod_platform/runtime/mod_content_consumer.dart';
import 'package:plan_blind_box/mod_platform/runtime/mod_content_consumer_registry.dart';
import 'package:plan_blind_box/rewards/reward_rules_controller.dart';
import 'package:plan_blind_box/theme/theme_controller.dart';

void main() {
  group('generic MOD registries and host composition', () {
    test('generic registries do not register business defaults', () {
      final handlers = ModPackageHandlerRegistry(handlers: const []);
      final consumers = ModContentConsumerRegistry(consumers: const []);

      expect(handlers.registeredKeys, isEmpty);
      expect(consumers.registeredKeys, isEmpty);

      final packageServices = ModPackageServices(
        handlerRegistry: handlers,
        consumerRegistry: consumers,
      );
      expect(packageServices.handlerRegistry.registeredKeys, isEmpty);
      expect(packageServices.consumerRegistry.registeredKeys, isEmpty);
    });

    test('host composition registers built-in handlers and consumers', () {
      final themeController = ThemeController();
      addTearDown(themeController.dispose);

      final services = ModPlatformServices.standard(
        themeController: themeController,
      );

      expect(
        services.handlerRegistry.registeredKeys,
        containsAll({
          'content:task_template',
          'content:theme',
          'content:reward_rules',
        }),
      );
      expect(
        services.consumerRegistry.registeredKeys,
        containsAll({'content:task_template', 'content:theme'}),
      );
      expect(
        services.consumerRegistry.registeredKeys,
        isNot(contains('content:reward_rules')),
      );
      expect(
        services.consumerRegistry.exclusivityGroupForHandlerKey(
          'content:theme',
        ),
        'appearance.theme',
      );
    });

    test('host registers Reward Rules consumer when its controller is supplied', () {
      final rewardRulesController = RewardRulesController();
      addTearDown(rewardRulesController.dispose);

      final services = ModPlatformServices.standard(
        rewardRulesController: rewardRulesController,
      );

      expect(
        services.consumerRegistry.resolveOrNull('content:reward_rules'),
        isNotNull,
      );
      expect(
        services.consumerRegistry.exclusivityGroupForHandlerKey(
          'content:reward_rules',
        ),
        'progression.reward_rules',
      );
    });

    test(
      'host can register a new handler and consumer without changing core',
      () {
        final services = ModPlatformServices.standard(
          additionalHandlers: [_ProbeHandler()],
          additionalConsumers: [_ProbeConsumer()],
        );

        expect(
          services.handlerRegistry.registeredKeys,
          contains('content:probe'),
        );
        expect(
          services.consumerRegistry.resolveOrNull('content:probe'),
          isA<_ProbeConsumer>(),
        );
      },
    );

    test('host rejects a consumer whose handler was not registered', () {
      expect(
        () => ModPlatformServices.standard(
          additionalConsumers: [_ProbeConsumer()],
        ),
        throwsArgumentError,
      );
    });
  });
}

class _ProbeHandler implements ModPackageHandler {
  @override
  String get key => 'content:probe';

  @override
  ModPackagePayload validate(ModPackageHandlerContext _) => _ProbePayload();
}

class _ProbePayload extends ModPackagePayload {
  @override
  Map<String, dynamic> toJson() => const {};
}

class _ProbeConsumer implements ModContentConsumer {
  @override
  String get handlerKey => 'content:probe';

  @override
  Future<void> activate(ModContentActivationContext _) async {}

  @override
  Future<void> deactivate(ModContentDeactivationContext _) async {}
}
