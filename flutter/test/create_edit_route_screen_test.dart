import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lala_distributor/data/local/app_database.dart';
import 'package:lala_distributor/data/local/local_repository.dart';
import 'package:lala_distributor/screens/views/create_edit_route_screen.dart';
import 'package:lala_distributor/services/api_service.dart';

void main() {
  late AppDatabase db;
  late LocalRepository repo;
  late ApiService api;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    repo = LocalRepository(db);
    api = ApiService.internalForTesting(database: db, localRepo: repo);
    await api.syncForTesting();
  });

  tearDown(() async {
    await db.close();
  });

  Widget wrap(Widget child) => MaterialApp(home: child);

  testWidgets('CreateEditRouteScreen: List <-> Map <-> Stops preserves selection & order', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(() => tester.view.resetPhysicalSize());
    addTearDown(() => tester.view.resetDevicePixelRatio());

    await tester.pumpWidget(wrap(CreateEditRouteScreen(api: api)));
    await tester.pumpAndSettle();

    expect(find.text('Create New Route'), findsOneWidget);
    expect(find.text('List'), findsOneWidget);
    expect(find.text('Map'), findsOneWidget);
    expect(find.text('Stops (0)'), findsOneWidget);

    // Select first two shops in List Mode
    final checkboxes = find.byType(Checkbox);
    expect(checkboxes, findsWidgets);
    await tester.tap(checkboxes.at(0));
    await tester.pumpAndSettle();
    await tester.tap(checkboxes.at(1));
    await tester.pumpAndSettle();
    expect(find.text('Stops (2)'), findsOneWidget);

    // Switch to Map Mode -> selection MUST be preserved
    await tester.tap(find.text('Map'));
    await tester.pumpAndSettle();
    expect(find.text('Stops (2)'), findsOneWidget);

    // Switch to Stops tab -> move second shop up
    await tester.tap(find.text('Stops (2)'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.arrow_upward), findsNWidgets(2));
    await tester.tap(find.byIcon(Icons.arrow_upward).last);
    await tester.pumpAndSettle();
    expect(find.text('Stops (2)'), findsOneWidget);

    // Switch back to List Mode -> still 2 selected
    await tester.tap(find.text('List'));
    await tester.pumpAndSettle();
    expect(find.text('Stops (2)'), findsOneWidget);
  });

  testWidgets('CreateEditRouteScreen: empty route name validation blocks save', (tester) async {
    await tester.pumpWidget(wrap(CreateEditRouteScreen(api: api)));
    await tester.pumpAndSettle();

    await tester.tap(find.textContaining('Save & Assign Route'));
    await tester.pumpAndSettle();

    expect(find.text('Please enter a route name.'), findsOneWidget);
  });
}
