import 'package:flutter_test/flutter_test.dart';
import 'package:plan_blind_box/config/api_config.dart';
import 'package:plan_blind_box/config/local_account_identity.dart';
import 'package:plan_blind_box/data/local/local_plan_repository.dart';
import 'package:plan_blind_box/theme/theme_controller.dart';

void main() {
  group('LocalAccountIdentity', () {
    test('maps the guest local partition to the dedicated MOD owner', () {
      final localUserId = LocalAccountIdentity.localUserIdForAccount(null);

      expect(localUserId, ApiConfig.userId);
      expect(
        LocalAccountIdentity.modOwnerIdForLocalUser(localUserId),
        -1,
      );
      expect(LocalPlanRepository(userId: localUserId).modOwnerId, -1);
    });

    test('preserves the authenticated negative local partition as MOD owner',
        () {
      const accountId = 41;
      final localUserId =
          LocalAccountIdentity.localUserIdForAccount(accountId);

      expect(localUserId, -1000041);
      expect(
        LocalAccountIdentity.modOwnerIdForLocalUser(localUserId),
        -1000041,
      );
      expect(LocalPlanRepository(userId: localUserId).modOwnerId, -1000041);
    });

    test('switching guest and signed-in accounts selects isolated themes', () {
      final controller = ThemeController();
      addTearDown(controller.dispose);

      final guestLocalUserId =
          LocalAccountIdentity.localUserIdForAccount(null);
      final guestOwnerId =
          LocalAccountIdentity.modOwnerIdForLocalUser(guestLocalUserId);
      final accountLocalUserId =
          LocalAccountIdentity.localUserIdForAccount(41);
      final accountOwnerId =
          LocalAccountIdentity.modOwnerIdForLocalUser(accountLocalUserId);

      expect(guestOwnerId, -1);
      expect(accountOwnerId, -1000041);
      expect(guestOwnerId, isNot(accountOwnerId));

      controller.setActiveOwner(guestOwnerId);
      controller.activate(
        ownerId: guestOwnerId,
        installationId: 'guest-theme-installation',
        modId: 'com.example.guest-theme',
        version: '1.0.0',
        tokens: const {'forest': '#123456'},
      );
      expect(
        controller.activeTheme?.installationId,
        'guest-theme-installation',
      );

      controller.setActiveOwner(accountOwnerId);
      expect(controller.activeTheme, isNull);
      controller.activate(
        ownerId: accountOwnerId,
        installationId: 'account-theme-installation',
        modId: 'com.example.account-theme',
        version: '1.0.0',
        tokens: const {'forest': '#ABCDEF'},
      );
      expect(
        controller.activeTheme?.installationId,
        'account-theme-installation',
      );
      expect(controller.activeTheme?.tokens['forest'], '#ABCDEF');

      controller.setActiveOwner(guestOwnerId);
      expect(
        controller.activeTheme?.installationId,
        'guest-theme-installation',
      );
      expect(controller.activeTheme?.tokens['forest'], '#123456');
    });
  });
}
