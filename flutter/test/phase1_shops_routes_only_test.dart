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
      'sub': 'usr_$role',
      'name': name,
      'company_id': 'comp_phase1_test',
      'role': role,
      'exp': exp,
    })));
    return '$header.$payload.fake_sig';
  }

  Future<AuthService> loginAs(String role) async {
    final token = makeJwt(role: role, name: 'Test $role');
    final mockClient = MockClient((req) async {
      if (req.url.path == '/auth/login') {
        return http.Response(
          jsonEncode({
            'token': token,
            'access_token': token,
            'refresh_token': 'ref_$role',
            'expires_in': 3600,
            'user': {
              'id': 'usr_$role',
              'username': role.toLowerCase(),
              'fullName': 'Test $role',
              'role': role,
              'companyId': 'comp_phase1_test',
            },
            'organizations': [
              {
                'id': 'comp_phase1_test',
                'name': 'Phase 1 Test Org',
                'role': role,
              }
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.Response('{}', 200, headers: {'content-type': 'application/json'});
    });
    final repo = HttpAuthRepository(baseUrl: testBaseUrl, client: mockClient);
    final auth = AuthService(
      repository: repo,
      secureStorage: InMemoryTokenStorage(),
      tenantBoundaryGate: TenantBoundaryGate.permissiveForTesting(),
    );
    await auth.login(role.toLowerCase(), 'StrongPass@1');
    return auth;
  }

  Future<void> pumpPhase1Role(WidgetTester tester, String role) async {
    final api = ApiService();
    final auth = await loginAs(role);
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: RoleShell(
          api: api,
          authService: auth,
          phase1ShopsRoutesOnly: true,
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
  }

  testWidgets('OWNER hides order, billing, scheme, cash vault, staff, and khata in Phase 1', (tester) async {
    await pumpPhase1Role(tester, 'OWNER');
    expect(find.text('Cash Vault'), findsNothing);
    expect(find.text('Offers & Schemes'), findsNothing);
    expect(find.text('Sovereign Credit Limits'), findsNothing);
    expect(find.text('GST Reports'), findsNothing);
    expect(find.textContaining('Orders ('), findsNothing);
    expect(find.textContaining('Products ('), findsNothing);
    expect(find.byKey(const ValueKey('owner_approvals_inbox')), findsNothing);
    expect(find.text('Manage Routes'), findsOneWidget);
    final scaffoldState = tester.state<ScaffoldState>(find.byType(Scaffold).first);
    scaffoldState.openDrawer();
    await tester.pumpAndSettle();
    expect(find.text('Staff & Roles'), findsNothing);
    expect(find.text('Manage Routes'), findsWidgets);
    expect(find.text('Route Map'), findsOneWidget);
  });

  testWidgets('ADMIN hides order approval, van assignment, and staff in Phase 1', (tester) async {
    await pumpPhase1Role(tester, 'ADMIN');
    expect(find.text('Approve Orders'), findsNothing);
    expect(find.text('Assign Delivery Van'), findsNothing);
    expect(find.text('Staff & Shifts'), findsNothing);
    expect(find.text('Cash With Drivers'), findsNothing);
    expect(find.textContaining('Orders ('), findsNothing);
    expect(find.textContaining('Products ('), findsNothing);
    expect(find.byKey(const ValueKey('owner_approvals_inbox')), findsNothing);
    expect(find.text('Change / Reorder Route'), findsOneWidget);
    final scaffoldState = tester.state<ScaffoldState>(find.byType(Scaffold).first);
    scaffoldState.openDrawer();
    await tester.pumpAndSettle();
    expect(find.text('Staff & Roles'), findsNothing);
    expect(find.text('Manage Routes'), findsWidgets);
    expect(find.text('Route Map'), findsOneWidget);
  });

  testWidgets('WAREHOUSE shows Phase 1 shops & routes notice instead of stock/picking', (tester) async {
    await pumpPhase1Role(tester, 'WAREHOUSE');
    expect(find.text('Phase 1: Shops & Routes Only'), findsOneWidget);
    expect(find.text('Receive Stock (GRN)'), findsNothing);
  });

  testWidgets('DELIVERY hides cash collected, van stock, collections and handover in Phase 1', (tester) async {
    await pumpPhase1Role(tester, 'DELIVERY');
    expect(find.text('Cash Collected'), findsNothing);
    expect(find.text('Collections'), findsNothing);
    expect(find.text('Handover'), findsNothing);
    expect(find.textContaining('Van Stock on Board'), findsNothing);
    expect(find.text('My Trips'), findsOneWidget);
  });

  testWidgets('ROUTE_MANAGER opens routes & shops cleanly in Phase 1', (tester) async {
    await pumpPhase1Role(tester, 'ROUTE_MANAGER');
    expect(find.text('Cash Vault'), findsNothing);
    expect(find.text('Orders'), findsNothing);
  });

  testWidgets('SALES drawer hides order, products, earn, and van day in Phase 1', (tester) async {
    await pumpPhase1Role(tester, 'SALES');
    final scaffoldState = tester.state<ScaffoldState>(find.byType(Scaffold).first);
    scaffoldState.openDrawer();
    await tester.pumpAndSettle();
    expect(find.text('New Order'), findsNothing);
    expect(find.text('Products & Prices'), findsNothing);
    expect(find.text('Earn & Target'), findsNothing);
    expect(find.text('Van Day • वैन दिन'), findsNothing);
    expect(find.text('Add / Manage Routes'), findsNothing);
    expect(find.text('My Shops'), findsOneWidget);
    expect(find.text('My Visits'), findsWidgets);
  });
}
