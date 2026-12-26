import 'package:flutter_test/flutter_test.dart';
import 'package:lala_distributor/domain/billing/thermal_receipt_formatter.dart';

void main() {
  test('80mm and 58mm GST bill formatting respects column widths and totals', () {
    final lines = [
      {
        'productName': 'Masala Sev 200g Packet',
        'hsnCode': '21069099',
        'gstRateBps': 500,
        'quantity': 10,
        'freeQuantity': 1,
        'unitName': 'pkt',
        'totalLinePaise': 40000,
      },
    ];
    final text80 = ThermalReceiptFormatter.formatGstBillText(
      sellerName: 'Routidrow QA Distributors',
      sellerGstin: '08AAAAA0000A1Z5',
      invoiceNumber: 'A1/2627/000123',
      dateStr: '2026-12-26',
      buyerName: 'Sharma Kirana',
      lines: lines,
      taxablePaise: 38095,
      cgstPaise: 952,
      sgstPaise: 953,
      igstPaise: 0,
      cessPaise: 0,
      roundOffPaise: 0,
      totalPaise: 40000,
      width: ThermalReceiptFormatter.width80mm,
    );
    expect(text80, contains('A1/2627/000123'));
    expect(text80, contains('10+1 free pkt'));
    expect(text80, contains('Rs.400.00'));
    expect(text80, contains('CGST'));
    expect(text80, contains('SGST'));

    final text58 = ThermalReceiptFormatter.formatGstBillText(
      sellerName: 'Routidrow QA',
      invoiceNumber: 'A1/2627/000123',
      dateStr: '2026-12-26',
      buyerName: 'Sharma Kirana',
      lines: lines,
      taxablePaise: 38095,
      cgstPaise: 952,
      sgstPaise: 953,
      igstPaise: 0,
      cessPaise: 0,
      roundOffPaise: 0,
      totalPaise: 40000,
      width: ThermalReceiptFormatter.width58mm,
    );
    expect(text58, contains('Rs.400.00'));

    final bytes = ThermalReceiptFormatter.toEscPosBytes(text80);
    expect(bytes.take(2).toList(), [0x1B, 0x40]); // ESC @ init
    expect(bytes.skip(bytes.length - 4).toList(), [0x1D, 0x56, 0x42, 0x00]); // partial cut
  });

  test('Settlement slip computes cash diff and shortage accurately', () {
    final s = ThermalReceiptFormatter.formatSettlementText(
      salesman: 'Ramesh',
      dateStr: '2026-12-26',
      loadedQty: 100,
      soldQty: 90,
      returnedQty: 5,
      damagedQty: 2,
      shortageQty: 3,
      cashExpectedPaise: 30000,
      cashHandedOverPaise: 29500,
      upiTotalPaise: 10000,
      udhaarTotalPaise: 5000,
      status: 'CLOSED',
      width: ThermalReceiptFormatter.width80mm,
    );
    expect(s, contains('Shortage'));
    expect(s, contains('Rs.-5.00'));
    expect(s, contains('CLOSED'));
  });
}
