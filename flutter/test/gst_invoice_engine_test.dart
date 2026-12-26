import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:lala_distributor/domain/billing/gst_invoice_engine.dart';

void main() {
  final file = File('../shared/gst_test_vectors.json');
  final vectors = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;

  test('Shared GST line vectors match integer paise exactly', () {
    for (final raw in (vectors['lineCases'] as List)) {
      final tc = raw as Map<String, dynamic>;
      final inp = tc['input'] as Map<String, dynamic>;
      final exp = tc['expected'] as Map<String, dynamic>;
      final res = computeGstLine(
        GstLineInput(
          hsnCode: inp['hsnCode'] as String?,
          unitPricePaise: inp['unitPricePaise'] as int,
          quantity: inp['quantity'] as int,
          gstRateBps: inp['gstRateBps'] as int?,
          cessRateBps: (inp['cessRateBps'] as int?) ?? 0,
          pricesIncludeGst: inp['pricesIncludeGst'] as bool,
          isInterState: inp['isInterState'] as bool,
        ),
      );
      expect(res.taxablePaise, exp['taxablePaise'], reason: tc['name'] as String);
      expect(res.cgstPaise, exp['cgstPaise'], reason: tc['name'] as String);
      expect(res.sgstPaise, exp['sgstPaise'], reason: tc['name'] as String);
      expect(res.igstPaise, exp['igstPaise'], reason: tc['name'] as String);
      expect(res.cessPaise, exp['cessPaise'], reason: tc['name'] as String);
      expect(res.totalTaxPaise, exp['totalTaxPaise'], reason: tc['name'] as String);
      expect(res.totalLinePaise, exp['totalLinePaise'], reason: tc['name'] as String);
    }
  });

  test('Missing HSN or GST rate is rejected (NO silent default)', () {
    expect(
      () => computeGstLine(const GstLineInput(
        hsnCode: '',
        unitPricePaise: 1000,
        quantity: 1,
        gstRateBps: 500,
        pricesIncludeGst: true,
        isInterState: false,
      )),
      throwsStateError,
    );
    expect(
      () => computeGstLine(const GstLineInput(
        hsnCode: '21069099',
        unitPricePaise: 1000,
        quantity: 1,
        gstRateBps: null,
        pricesIncludeGst: true,
        isInterState: false,
      )),
      throwsStateError,
    );
  });

  test('Shared invoice numbering & round-off vectors', () {
    for (final raw in (vectors['invoiceNumberCases'] as List)) {
      final tc = raw as Map<String, dynamic>;
      final fy = getIndianFinancialYearCode(DateTime.parse(tc['isoDate'] as String));
      expect(fy, tc['expectedFy']);
      final num = formatInvoiceNumber(tc['deviceSeries'] as String, fy, tc['sequence'] as int);
      expect(num, tc['expectedNumber']);
      expect(num.length <= 16, isTrue);
    }
    for (final raw in (vectors['roundOffCases'] as List)) {
      final tc = raw as Map<String, dynamic>;
      final r = computeRoundOff(tc['rawTotalPaise'] as int);
      expect(r.roundOffPaise, tc['roundOffPaise']);
      expect(r.totalPaise, tc['totalPaise']);
    }
  });
}
