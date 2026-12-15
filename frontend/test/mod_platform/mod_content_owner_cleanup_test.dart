import 'package:flutter_test/flutter_test.dart';
import 'package:plan_blind_box/mod_platform/runtime/mod_content_consumer.dart';
import 'package:plan_blind_box/mod_platform/runtime/mod_content_consumer_registry.dart';
import 'package:plan_blind_box/mod_platform/runtime/mod_content_manager.dart';

void main() {
  test('owner cleanup dispatches only to consumers implementing the hook',
      () async {
    final first = _ScopedConsumer('content:first');
    final legacy = _RecordingConsumer('content:legacy');
    final second = _ScopedConsumer('content:second');
    final manager = ModContentManager(
      ownerId: -1,
      consumerRegistry: ModContentConsumerRegistry(
        consumers: [first, legacy, second],
      ),
      loadPackage: (_) async => throw StateError('must not load package'),
    );

    await manager.deactivateOwner();
    await manager.deactivateOwner();
    expect(first.cleanedOwners, [-1, -1]);
    expect(second.cleanedOwners, [-1, -1]);
    expect(legacy.deactivatedOwners, isEmpty);

    // The existing installation-level path still supports old consumers.
    await manager.deactivateInstallation({'installationId': 'old-install'});
    expect(legacy.deactivatedOwners, [-1]);
    expect(first.deactivatedOwners, [-1]);
    expect(second.deactivatedOwners, [-1]);
  });

  test('owner cleanup continues after a consumer throws and reports failure',
      () async {
    final failing = _ScopedConsumer('content:failing', fail: true);
    final succeeding = _ScopedConsumer('content:succeeding');
    final registry = ModContentConsumerRegistry(
      consumers: [failing, succeeding],
    );

    await expectLater(
      registry.deactivateOwner(42),
      throwsA(isA<StateError>().having(
        (error) => error.toString(),
        'message',
        contains('cleanup failed'),
      )),
    );
    expect(failing.cleanedOwners, [42]);
    expect(succeeding.cleanedOwners, [42]);
  });
}

class _RecordingConsumer implements ModContentConsumer {
  _RecordingConsumer(this.handlerKey);

  @override
  final String handlerKey;
  final List<int> deactivatedOwners = [];

  @override
  Future<void> activate(ModContentActivationContext context) async {}

  @override
  Future<void> deactivate(ModContentDeactivationContext context) async {
    deactivatedOwners.add(context.ownerId);
  }
}

class _ScopedConsumer extends _RecordingConsumer
    implements ModContentOwnerScopedConsumer {
  _ScopedConsumer(super.handlerKey, {this.fail = false});

  final bool fail;
  final List<int> cleanedOwners = [];

  @override
  Future<void> deactivateOwner(int ownerId) async {
    cleanedOwners.add(ownerId);
    if (fail) throw StateError('cleanup failed');
  }
}
