import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lala_distributor/data/auth/auth_repository.dart';
import 'package:lala_distributor/data/auth/secure_token_storage.dart';
import 'package:lala_distributor/domain/auth/tenant_boundary_gate.dart';
import 'package:lala_distributor/screens/role_shell.dart';
import 'package:lala_distributor/services/api_service.dart';
import 'package:lala_distributor/services/auth_service.dart';

void main() {
  const testBaseUrl = 'https://routeflow-api-staging.workers.dev';

  String makeJwt({required String role, required String name}) {
    final header = base64Url.encode(utf8.encode(jsonEncode({'alg': 'HS256', 'typ': 'JWT'})));
    final exp = (DateTime.now().millisecondsSinceEpoch ~/ 1000) + 3600;
    final payload = base64Url.encode(utf8.encode(jsonEncode({
      'sub': 'usr_audit',
      'name': name,
      'company_id': 'comp_jodhpur',
      'role': role,
      'exp': exp,
    })));
    return '$header.$payload.fake_sig';
  }

  AuthService createAuthWithRole(String role, String name) {
    final jwt = makeJwt(role: role, name: name);
    final mockClient = MockClient((request) async {
      return http.Response(
        jsonEncode({
          'access_token': jwt,
          'refresh_token': 'refresh_$role',
          'user': {'id': 'usr_$role', 'name': name, 'company_id': 'comp_jodhpur', 'role': role},
          'organizations': [{'id': 'comp_jodhpur', 'name': 'Jodhpur FMCG Depot', 'role': role}],
        }),
        200,
      );
    });
    return AuthService(
      repository: HttpAuthRepository(baseUrl: testBaseUrl, client: mockClient),
      secureStorage: InMemoryTokenStorage(),
      tenantBoundaryGate: TenantBoundaryGate.permissiveForTesting(),
    );
  }

  Future<List<String>> auditRoleTabs(
    WidgetTester tester,
    String role,
    String name,
    List<String> drawerLabels,
  ) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    String currentTab = 'Landing';
    final overflows = <String>[];
    final prevOnError = FlutterError.onError;
    FlutterError.onError = (details) {
      final full = details.toString();
      if (full.contains('overflowed') || full.contains('RenderFlex')) {
        final lines = full.split('\n');
        final summary = lines.firstWhere((l) => l.contains('overflowed'), orElse: () => details.exceptionAsString());
        final causeIdx = lines.indexWhere((l) => l.contains('relevant error-causing widget'));
        final cause = causeIdx != -1
            ? lines.sublist(causeIdx + 1, (causeIdx + 6).clamp(0, lines.length)).map((e) => e.trim()).join(' | ')
            : '';
        overflows.add('[$role][$currentTab] $summary -> $cause');
      } else {
        prevOnError?.call(details);
      }
    };

    try {
      final api = ApiService();
      final authService = createAuthWithRole(role, name);
      await authService.login('test_user', 'RouteFlow@2026!');

      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(size: Size(360, 640), textScaler: TextScaler.linear(1.05)),
          child: MaterialApp(
            home: RoleShell(api: api, authService: authService),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));

      for (final label in drawerLabels) {
        currentTab = label;
        final menuBtns = find.byTooltip('Open navigation menu');
        if (menuBtns.evaluate().isEmpty) continue;
        await tester.tap(menuBtns.last, warnIfMissed: false);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));

        var target = find.text(label);
        if (target.evaluate().isEmpty) {
          final drawer = find.byType(Drawer);
          if (drawer.evaluate().isNotEmpty) {
            await tester.drag(drawer.last, const Offset(0, -300), warnIfMissed: false);
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 250));
            target = find.text(label);
          }
        }
        if (target.evaluate().isNotEmpty) {
          final picked = target.last;
          await tester.ensureVisible(picked);
          await tester.pump();
          await tester.tap(picked, warnIfMissed: false);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 350));
        }
      }
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    } finally {
      FlutterError.onError = prevOnError;
    }

    return overflows;
  }

  testWidgets('Audit all 5 roles for RenderFlex overflows at 360x640', (tester) async {
    final allOverflows = <String>[];

    allOverflows.addAll(await auditRoleTabs(tester, 'SALES', 'Vikram Rathore', [
      'Today & Route Map',
      'New Order',
      'My Shops',
      'Products & Prices',
      'My Visits',
      'Earn & Target',
      'More & History',
    ]));

    allOverflows.addAll(await auditRoleTabs(tester, 'WAREHOUSE', 'Manoj Kumar', [
      'Godown Home',
      'Godown Stock',
      'Pick & Pack',
      'Load Van (Handover)',
    ]));

    allOverflows.addAll(await auditRoleTabs(tester, 'DELIVERY', 'Suresh Driver', [
      'Delivery Home',
      'Live Map',
      'Pending Trips',
      'Delivered',
      'Collect Cash',
    ]));

    allOverflows.addAll(await auditRoleTabs(tester, 'ADMIN', 'Admin Ops', [
      'Home',
      'All Orders',
      'Manage Routes',
      'Staff & Targets',
      'Shops & Credit',
      'Vehicles & Vans',
      'Reports',
    ]));

    allOverflows.addAll(await auditRoleTabs(tester, 'OWNER', 'Lala Owner', [
      'Home',
      'All Orders',
      'Manage Routes',
      'Staff & Targets',
      'Shops & Credit',
      'Vehicles & Vans',
      'Reports',
    ]));

    for (final o in allOverflows.toSet()) {
      // ignore: avoid_print
      print('OVERFLOW_FOUND: $o');
    }
    expect(allOverflows, isEmpty, reason: 'Found RenderFlex overflows:\n${allOverflows.toSet().join('\n')}');
  });
}
