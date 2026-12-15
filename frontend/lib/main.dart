import 'package:flutter/material.dart';

import 'package:plan_blind_box/auth/planblindbox_auth.dart';
import 'package:plan_blind_box/config/api_config.dart';
import 'package:plan_blind_box/config/local_account_identity.dart';
import 'package:plan_blind_box/data/local/local_database.dart';
import 'package:plan_blind_box/data/mod_market_api.dart';
import 'package:plan_blind_box/data/today_api.dart';
import 'package:plan_blind_box/mod_platform/mod_platform_services.dart';
import 'package:plan_blind_box/rewards/reward_rules_controller.dart';
import 'package:plan_blind_box/screens/app_shell.dart';
import 'package:plan_blind_box/services/app_preferences.dart';
import 'package:plan_blind_box/services/cloud_archive_service.dart';
import 'package:plan_blind_box/services/core_auto_sync.dart';
import 'package:plan_blind_box/services/opaque_client/opaque_client.dart';
import 'package:plan_blind_box/theme/app_theme.dart';
import 'package:plan_blind_box/theme/theme_controller.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await LocalDatabase.instance.initialize();
  await AppPreferences.instance.load();
  runApp(const PlanBlindBoxApp());
}

class PlanBlindBoxApp extends StatefulWidget {
  const PlanBlindBoxApp({super.key});

  @override
  State<PlanBlindBoxApp> createState() => _PlanBlindBoxAppState();
}

class _PlanBlindBoxAppState extends State<PlanBlindBoxApp>
    with WidgetsBindingObserver {
  late final AuthSession _auth = AuthSession(
    AuthApi(baseUrl: ModMarketApi.baseUrl),
  );
  late final ThemeController _themeController = ThemeController();
  late final RewardRulesController _rewardRulesController =
      RewardRulesController();
  late final ModPlatformServices _modPackageServices =
      ModPlatformServices.standard(
        themeController: _themeController,
        rewardRulesController: _rewardRulesController,
      );
  bool _firstLoginScreen = true;
  late TodayApi _api = _newApi(ApiConfig.userId);
  int _activeLocalUserId = ApiConfig.userId;
  int? _pendingModOwnerId;

  TodayApi _newApi(int localId) => TodayApi(
    baseUrl: ApiConfig.baseUrl,
    userId: localId,
    rewardPolicyProvider: _rewardRulesController,
  );

  void _selectLocalAccount() {
    // 保留旧版 user_id=1 作为游客/旧数据分区；不自动绑定到登录账号。
    // 新账号使用负数分区，避免与历史本地 ID 冲突。
    final int? accountId = _auth.localAccountUserId;
    // Keep the local partition ID for TodayApi/CoreAutoSync. MOD consumers
    // use the separately mapped owner ID so the guest partition (1) resolves
    // to its historical MOD owner (-1).
    final int target = LocalAccountIdentity.localUserIdForAccount(accountId);
    final int targetModOwnerId =
        LocalAccountIdentity.modOwnerIdForLocalUser(target);
    // ThemeController notifies presentation listeners. Defer owner changes
    // until after this Auth ListenableBuilder finishes building.
    if ((_themeController.activeOwnerId != targetModOwnerId ||
            _rewardRulesController.activeOwnerId != targetModOwnerId) &&
        _pendingModOwnerId != targetModOwnerId) {
      _pendingModOwnerId = targetModOwnerId;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _pendingModOwnerId = null;
        if (!mounted) return;
        final currentLocalUserId = LocalAccountIdentity.localUserIdForAccount(
          _auth.localAccountUserId,
        );
        final currentModOwnerId =
            LocalAccountIdentity.modOwnerIdForLocalUser(currentLocalUserId);
        _themeController.setActiveOwner(currentModOwnerId);
        _rewardRulesController.setActiveOwner(currentModOwnerId);
      });
    }
    // 登录成功或重新联网后绑定后台同步；游客/离线状态不会上传。
    CoreAutoSync.instance.bind(
      localUserId: target,
      token: _auth.token,
      baseUrl: _auth.api.baseUrl,
    );
    if (target == _activeLocalUserId) return;
    _api.dispose();
    _api = _newApi(target);
    _activeLocalUserId = target;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _auth.restore();
  }

  late final CloudArchiveController _archive = CloudArchiveController(
    currentOwner: () => _api.userId,
    bridge: ArchiveDataBridge(
      exportJson: () async {
        return await _api.repository.exportBackupJson();
      },

      restoreJson: (backupJson) async {
        await _api.repository.restoreBackupJson(backupJson);
      },
    ),
  );

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) CoreAutoSync.instance.syncNow();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    CoreAutoSync.instance.stop();
    _api.dispose();
    _auth.dispose();
    _auth.api.dispose();
    _themeController.dispose();
    _rewardRulesController.dispose();
    super.dispose();
    _archive.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _themeController,
      builder: (context, _) {
        return MaterialApp(
          title: 'PlanBlindBox · 每天一点成长',
          debugShowCheckedModeBanner: false,
          theme: buildTheme(themeTokens: _themeController.activeTheme?.tokens),
          builder: (context, child) => Stack(
            children: [
              if (child != null) child,
              Positioned(left: 0, top: 0, child: buildOpaqueRuntimeHost()),
            ],
          ),
          home: LayoutBuilder(
            builder: (context, constraints) {
              final colors = context.appThemeColors;
              final isDesktop = constraints.maxWidth > 600;
              final appHeight = constraints.maxHeight > 860
                  ? 860.0
                  : constraints.maxHeight;

              return ColoredBox(
                color: isDesktop ? colors.canvas : colors.surface,
                child: Center(
                  child: Container(
                    width: isDesktop ? 430 : constraints.maxWidth,
                    height: isDesktop ? appHeight : constraints.maxHeight,
                    clipBehavior: Clip.antiAlias,
                    decoration: BoxDecoration(
                      color: colors.surface,
                      borderRadius: BorderRadius.circular(isDesktop ? 24 : 0),
                      boxShadow: isDesktop
                          ? const [
                              BoxShadow(
                                color: Color(0x22000000),
                                blurRadius: 24,
                                offset: Offset(0, 8),
                              ),
                            ]
                          : const [],
                    ),
                    child: ListenableBuilder(
                      listenable: _auth,
                      builder: (context, _) {
                        if (_auth.state == LoginState.loading) {
                          return const Scaffold(
                            body: Center(child: CircularProgressIndicator()),
                          );
                        }
                        _selectLocalAccount();
                        if (_firstLoginScreen &&
                            !_auth.isSignedIn &&
                            _auth.localAccountUserId == null) {
                          return LoginPage(
                            session: _auth,
                            onGuest: () =>
                                setState(() => _firstLoginScreen = false),
                            onLoggedIn: () =>
                                setState(() => _firstLoginScreen = false),
                          );
                        }
                        return AppShell(
                          key: ValueKey('account-$_activeLocalUserId'),
                          api: _api,
                          auth: _auth,
                          archiveController: _archive,
                          packageServices: _modPackageServices,
                        );
                      },
                    ),
                  ),
                ),
              );
            },
          ),
        );
      },
    );
  }
}
