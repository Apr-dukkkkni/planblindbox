import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:plan_blind_box/auth/auth_api.dart';
import 'package:plan_blind_box/auth/auth_session.dart';
import 'package:plan_blind_box/data/today_api.dart';
import 'package:plan_blind_box/mod_platform/mod_platform_services.dart';
import 'package:plan_blind_box/screens/mod_marketplace_page.dart';

void main() {
  testWidgets('市场和排行榜只允许旧模板直接安装，V1 打开说明且不产生下载', (tester) async {
    final rows = [
      for (final format in ['LEGACY', 'V1'])
        {
          'id': 'com.example.${format.toLowerCase()}',
          'latestVersion': '1.0.0',
          'manifestFormat': format,
          'description': '测试',
          'name': format,
          'downloads': 0,
        },
    ];
    final requests = <String>[];
    final client = MockClient((request) async {
      requests.add(request.method);
      final detail = request.url.path.endsWith('/com.example.v1');
      return http.Response.bytes(
        utf8.encode(jsonEncode(detail ? rows.last : rows)),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    final session = AuthSession(AuthApi(baseUrl: 'https://example.invalid'));
    addTearDown(session.dispose);
    await http.runWithClient(() async {
      await tester.pumpWidget(
        MaterialApp(
          home: ModMarketplacePage(
            api: TodayApi(baseUrl: 'local://sqlite', userId: 1),
            auth: session,
            packageServices: ModPlatformServices.standard(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('下载并安装'), findsOneWidget);
      await tester.tap(find.text('需 ZIP 包'));
      await tester.pumpAndSettle();
      expect(find.textContaining('完整的 V1 内容包'), findsOneWidget);
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('下载排行榜'));
      await tester.pumpAndSettle();
      expect(find.text('下载并安装'), findsOneWidget);
      expect(find.text('需 ZIP 包'), findsOneWidget);
      expect(requests, ['GET', 'GET', 'GET']);
    }, () => client);
  });
}
