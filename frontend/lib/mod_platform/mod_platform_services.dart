import 'package:plan_blind_box/mod_platform/package/mod_package_handler.dart';
import 'package:plan_blind_box/mod_platform/package/mod_package_handler_registry.dart';
import 'package:plan_blind_box/mod_platform/package/mod_package_services.dart';
import 'package:plan_blind_box/mod_platform/package/reward_rules_package_handler.dart';
import 'package:plan_blind_box/mod_platform/package/task_template_package_handler.dart';
import 'package:plan_blind_box/mod_platform/package/theme_package_handler.dart';
import 'package:plan_blind_box/mod_platform/runtime/mod_content_consumer.dart';
import 'package:plan_blind_box/mod_platform/runtime/mod_content_consumer_registry.dart';
import 'package:plan_blind_box/mod_platform/runtime/reward_rules_consumer.dart';
import 'package:plan_blind_box/mod_platform/runtime/task_template_consumer.dart';
import 'package:plan_blind_box/mod_platform/runtime/task_template_contribution_store.dart';
import 'package:plan_blind_box/mod_platform/runtime/theme_consumer.dart';
import 'package:plan_blind_box/rewards/reward_rules_controller.dart';
import 'package:plan_blind_box/theme/theme_controller.dart';

/// Host composition root for the MOD types built into PlanBlindBox.
///
/// Concrete business handlers and consumers are registered here rather than
/// inside the generic Handler/Consumer registries. Adding a built-in profile
/// therefore changes this composition only; dispatch and package algorithms
/// remain business-agnostic.
class ModPlatformServices extends ModPackageServices {
  ModPlatformServices._({
    required super.handlerRegistry,
    required super.consumerRegistry,
    required this.taskTemplateContributions,
  });

  /// Host-owned projection consumed by the task-template declarative runtime.
  final TaskTemplateContributionStore taskTemplateContributions;

  /// Composes the built-in declarative profiles supported by this host build.
  ///
  /// Task Template, Theme, and Reward Rules handlers are registered here.
  /// Theme and Reward Rules consumers are registered only when the host
  /// supplies their account-scoped controllers. Additional handlers and
  /// consumers are host-owned extensions.
  factory ModPlatformServices.standard({
    ThemeController? themeController,
    RewardRulesController? rewardRulesController,
    Iterable<ModPackageHandler> additionalHandlers = const [],
    Iterable<ModContentConsumer> additionalConsumers = const [],
    bool registerTaskTemplateConsumer = true,
  }) {
    final taskTemplateContributions = TaskTemplateContributionStore();
    final handlers = <ModPackageHandler>[
      TaskTemplatePackageHandler(),
      ThemePackageHandler(),
      RewardRulesPackageHandler(),
      ...additionalHandlers,
    ];
    final consumers = <ModContentConsumer>[
      if (registerTaskTemplateConsumer)
        TaskTemplateConsumer(taskTemplateContributions),
      if (themeController != null) ThemeConsumer(themeController),
      if (rewardRulesController != null)
        RewardRulesConsumer(rewardRulesController),
      ...additionalConsumers,
    ];

    return ModPlatformServices._(
      handlerRegistry: ModPackageHandlerRegistry(handlers: handlers),
      consumerRegistry: ModContentConsumerRegistry(consumers: consumers),
      taskTemplateContributions: taskTemplateContributions,
    );
  }
}
