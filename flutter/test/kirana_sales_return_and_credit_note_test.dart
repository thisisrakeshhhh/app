import 'package:flutter_test/flutter_test.dart';
import 'package:lala_distributor/models/models.dart';
import 'package:lala_distributor/services/api_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ApiService api;

  setUp(() {
    api = ApiService();
  });

  group('Kirana Sales Return & Credit Note Engine Tests', () {
    test('Records return claim, credits retailer Khata, and updates outstanding debt', () {
      final shops = api.retailers;
      expect(shops.isNotEmpty, isTrue);

      final shop = shops.first;
      // Set initial outstanding balance
      shop.outstandingPaise = 2500000; // ₹25,000.00
      expect(shop.outstandingRupees, 25000.0);

      final items = [
        const ReturnLineItem(
          skuId: 'parle_g_100g',
          productName: 'Parle-G 100g Gluco Biscuit',
          batchNumber: 'PG-9021',
          expiryDate: '10/11/2026',
          reason: ReturnReason.expired,
          quantityPieces: 20,
          unitPriceRupees: 25.0,
          totalClaimRupees: 500.0,
        ),
        const ReturnLineItem(
          skuId: 'tata_salt_1kg',
          productName: 'Tata Salt 1kg Refined Pouch',
          batchNumber: 'TS-4412',
          expiryDate: '24/12/2026',
          reason: ReturnReason.burstLeakage,
          quantityPieces: 10,
          unitPriceRupees: 28.0,
          totalClaimRupees: 280.0,
        ),
      ];

      final claim = api.recordKiranaReturnClaim(
        shopId: shop.id,
        shopName: shop.name,
        items: items,
        recordedByRole: 'Sales Supervisor',
        recordedByName: 'Rakesh Kumar',
        applyCreditToKhata: true,
        quarantineLocation: 'Depot Salvage Bin B-04',
        remarks: 'Kirana requested immediate credit note',
      );

      // Verify claim object
      expect(claim.id, startsWith('RET-2026-'));
      expect(claim.creditNoteNumber, startsWith('CN-2026-'));
      expect(claim.shopId, shop.id);
      expect(claim.totalClaimRupees, 780.0);
      expect(claim.creditNoteIssued, isTrue);
      expect(claim.status, ReturnClaimStatus.verifiedAndCredited);
      expect(claim.items.length, 2);

      // Verify outstanding balance reduced: ₹25,000 - ₹780 = ₹24,220
      expect(shop.outstandingRupees, 24220.0);

      // Verify Khata Ledger contains the Credit Note entry
      final ledger = api.getShopKhataLedger(shop.id);
      expect(ledger.isNotEmpty, isTrue);
      final latestEntry = ledger.first;
      expect(latestEntry.type, KhataEntryType.credit);
      expect(latestEntry.paymentMode, 'CREDIT_NOTE');
      expect(latestEntry.referenceId, claim.creditNoteNumber);
      expect(latestEntry.amountRupees, 780.0);
      expect(latestEntry.runningBalanceRupees, 24220.0);

      // Verify claim is persisted in API claims list
      final allClaims = api.salesReturnClaims;
      expect(allClaims.contains(claim), isTrue);
      final shopClaims = api.getShopReturnClaims(shop.id);
      expect(shopClaims.contains(claim), isTrue);
    });

    test('Generates valid 58mm ASCII thermal POS credit note receipt', () {
      final shops = api.retailers;
      final shop = shops.first;
      shop.outstandingPaise = 1000000; // ₹10,000

      final items = [
        const ReturnLineItem(
          skuId: 'britannia_good_day',
          productName: 'Britannia Good Day Butter',
          batchNumber: 'BG-3021',
          expiryDate: '01/10/2026',
          reason: ReturnReason.pestDamage,
          quantityPieces: 15,
          unitPriceRupees: 30.0,
          totalClaimRupees: 450.0,
        ),
      ];

      final claim = api.recordKiranaReturnClaim(
        shopId: shop.id,
        shopName: shop.name,
        items: items,
        recordedByRole: 'Delivery Incharge',
        recordedByName: 'Mukesh Sharma',
        applyCreditToKhata: true,
      );

      final slip = api.generateThermalCreditNoteSlip(claim, shop);

      // Verify essential sections of the thermal receipt
      expect(slip.contains('ROUTIDROW FMCG DISTRIBUTION'), isTrue);
      expect(slip.contains('GSTIN: 08AAACR8821B1ZM'), isTrue);
      expect(slip.contains('TAX CREDIT NOTE'), isTrue);
      expect(slip.contains(claim.creditNoteNumber), isTrue);
      expect(slip.contains(claim.shopName), isTrue);
      expect(slip.contains('PEST'), isTrue); // Reason code
      expect(slip.contains('TOTAL CLAIM CREDITED: Rs.450.00'), isTrue);
      expect(slip.contains('REVISED OUTSTANDING : Rs.9550.00'), isTrue);
      expect(slip.contains('APPLIED TO KHATA'), isTrue);
      expect(slip.contains('GOODS QUARANTINED NOT RESELLABLE'), isTrue);
    });

    test('Throws error when recording empty return items list', () {
      final shops = api.retailers;
      final shop = shops.first;

      expect(
        () => api.recordKiranaReturnClaim(
          shopId: shop.id,
          shopName: shop.name,
          items: [],
          recordedByRole: 'Sales',
          recordedByName: 'Tester',
        ),
        throwsArgumentError,
      );
    });
  });
}
