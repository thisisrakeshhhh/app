import 'package:flutter_test/flutter_test.dart';
import 'package:lala_distributor/models/models.dart';
import 'package:lala_distributor/services/api_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ApiService api;

  setUp(() {
    api = ApiService();
  });

  group('Salesman Daily Target & Incentive Meter Tests', () {
    test('Calculates SFA Daily Performance with Field Bata and Tier evaluation', () {
      final report = api.calculateDailyIncentiveReport();

      // Field bata is always guaranteed for active day
      expect(report.dailyBataRupees, 150.0);
      expect(report.totalEarningsRupees, equals(report.dailyBataRupees + report.performanceBonusRupees));
      expect([IncentiveTierLevel.none, IncentiveTierLevel.bronze, IncentiveTierLevel.silver, IncentiveTierLevel.gold].contains(report.tier), isTrue);
      expect(report.tierName.isNotEmpty, isTrue);
    });

    test('Computes 4-pillar achievements and unlocks tiers dynamically', () {
      final shops = api.retailers;
      expect(shops.length, greaterThanOrEqualTo(2));

      final p1 = api.products[0];
      final p2 = api.products[1];

      // Configure a manageable daily target
      api.updateDailySalesTarget(DailySalesTarget(
        targetRevenueRupees: 10000.0,
        targetLinesCut: 2,
        targetBilledOutlets: 2,
        focusSkuId: p1.id,
        focusSkuName: p1.name,
        targetFocusSkuUnits: 5,
      ));

      // Book orders to achieve 100%+ across all 4 pillars
      final shop1 = shops[0];
      final shop2 = shops[1];

      // Order 1 at shop 1
      api.clearCart();
      api.selectShop(shop1);
      // Add 6 units of focus SKU to exceed target of 5
      api.addToCart(p1, OrderUnit.piece, 6);
      final ord1 = api.placeOrder(shopId: shop1.id, paymentMode: 'COD');
      expect(ord1, isNotNull);

      // Order 2 at shop 2 with product 2
      api.clearCart();
      api.selectShop(shop2);
      api.addToCart(p2, OrderUnit.piece, 15);
      final ord2 = api.placeOrder(shopId: shop2.id, paymentMode: 'COD');
      expect(ord2, isNotNull);

      final report = api.calculateDailyIncentiveReport();

      // Verify pillars
      expect(report.achievedBilledOutlets, greaterThanOrEqualTo(2));
      expect(report.achievedLinesCut, greaterThanOrEqualTo(2));
      expect(report.achievedFocusSkuUnits, greaterThanOrEqualTo(6));
      expect(report.overallScorePercent, greaterThan(50.0));

      // Verify tier is assigned cleanly
      expect([IncentiveTierLevel.bronze, IncentiveTierLevel.silver, IncentiveTierLevel.gold].contains(report.tier), isTrue);
      expect(report.totalEarningsRupees, greaterThanOrEqualTo(350.0));
    });

    test('Generates valid 58mm ASCII thermal POS day-close report', () {
      final slip = api.generateDayClosePerformanceSlip();

      expect(slip.contains('ROUTIDROW FMCG DISTRIBUTION'), isTrue);
      expect(slip.contains('DAILY SFA BEAT CLOSE REPORT'), isTrue);
      expect(slip.contains('Sales Executive: Rakesh Kumar'), isTrue);
      expect(slip.contains('KPI METRICS'), isTrue);
      expect(slip.contains('Billed Outlets (ECO)'), isTrue);
      expect(slip.contains('Product Lines Cut'), isTrue);
      expect(slip.contains('DAILY BATA ALLOWANCE: Rs.150.00'), isTrue);
      expect(slip.contains('ROUTIDROW SFA CERTIFIED REPORT'), isTrue);
    });

    test('Customizing DailySalesTarget updates api instance and triggers notifyListeners', () {
      bool notified = false;
      api.addListener(() => notified = true);

      api.updateDailySalesTarget(const DailySalesTarget(
        targetRevenueRupees: 60000.0,
        targetLinesCut: 30,
        targetBilledOutlets: 10,
        focusSkuId: 'tata_tea_gold',
        focusSkuName: 'Tata Tea Gold',
        targetFocusSkuUnits: 20,
      ));

      expect(notified, isTrue);
      expect(api.dailySalesTarget.targetRevenueRupees, 60000.0);
      expect(api.dailySalesTarget.targetLinesCut, 30);
      expect(api.dailySalesTarget.targetBilledOutlets, 10);
      expect(api.dailySalesTarget.focusSkuId, 'tata_tea_gold');
    });
  });
}
