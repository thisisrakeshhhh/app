/// Single authoritative integer-paise Indian GST & offline-safe invoice numbering engine.
/// Mirrored identically in TypeScript: backend/src/gst-invoice.ts
/// Verified against shared/gst_test_vectors.json.
class GstLineInput {
  final String? hsnCode;
  final int unitPricePaise;
  final int quantity;
  final int? gstRateBps; // basis points: 500 = 5%, 1800 = 18%; null = REJECTED
  final int cessRateBps;
  final bool pricesIncludeGst;
  final bool isInterState;

  const GstLineInput({
    required this.hsnCode,
    required this.unitPricePaise,
    required this.quantity,
    required this.gstRateBps,
    this.cessRateBps = 0,
    required this.pricesIncludeGst,
    required this.isInterState,
  });
}

class GstLineResult {
  final int taxablePaise;
  final int cgstPaise;
  final int sgstPaise;
  final int igstPaise;
  final int cessPaise;
  final int totalTaxPaise;
  final int totalLinePaise;

  const GstLineResult({
    required this.taxablePaise,
    required this.cgstPaise,
    required this.sgstPaise,
    required this.igstPaise,
    required this.cessPaise,
    required this.totalTaxPaise,
    required this.totalLinePaise,
  });
}

int _divRoundHalfUp(int num, int den) {
  if (den <= 0) throw ArgumentError('Division by non-positive denominator');
  return (num + (den ~/ 2)) ~/ den;
}

/// Computes GST breakdown for one invoice line using integer paise only.
/// Throws explicitly if HSN or GST rate is missing (NO silent default rate).
GstLineResult computeGstLine(GstLineInput input) {
  final hsn = (input.hsnCode ?? '').trim();
  if (hsn.isEmpty) {
    throw StateError('MISSING_HSN: Product HSN code is required for billing');
  }
  final gstRateBps = input.gstRateBps;
  if (gstRateBps == null) {
    throw StateError('MISSING_GST_RATE: Product GST rate is required for billing (no silent default)');
  }
  if (gstRateBps < 0 || gstRateBps > 2800) {
    throw ArgumentError('INVALID_GST_RATE: gstRateBps $gstRateBps out of range 0..2800');
  }
  if (input.cessRateBps < 0 || input.cessRateBps > 5000) {
    throw ArgumentError('INVALID_CESS_RATE: cessRateBps ${input.cessRateBps} out of range 0..5000');
  }
  if (input.unitPricePaise < 0) {
    throw ArgumentError('INVALID_PRICE: unitPricePaise must be non-negative');
  }
  if (input.quantity <= 0) {
    throw ArgumentError('INVALID_QTY: quantity must be positive');
  }

  final gross = input.unitPricePaise * input.quantity;
  late final int taxablePaise;
  late final int gstTaxPaise;
  late final int cessPaise;
  late final int totalLinePaise;

  if (input.pricesIncludeGst) {
    final denom = 10000 + gstRateBps + input.cessRateBps;
    taxablePaise = _divRoundHalfUp(gross * 10000, denom);
    final totalTax = gross - taxablePaise;
    if (input.cessRateBps == 0) {
      gstTaxPaise = totalTax;
      cessPaise = 0;
    } else {
      cessPaise = _divRoundHalfUp(totalTax * input.cessRateBps, gstRateBps + input.cessRateBps);
      gstTaxPaise = totalTax - cessPaise;
    }
    totalLinePaise = gross;
  } else {
    taxablePaise = gross;
    gstTaxPaise = _divRoundHalfUp(taxablePaise * gstRateBps, 10000);
    cessPaise = _divRoundHalfUp(taxablePaise * input.cessRateBps, 10000);
    totalLinePaise = taxablePaise + gstTaxPaise + cessPaise;
  }

  int cgstPaise = 0;
  int sgstPaise = 0;
  int igstPaise = 0;
  if (input.isInterState) {
    igstPaise = gstTaxPaise;
  } else {
    // Exact integer split so cgst + sgst ALWAYS equals gstTaxPaise
    cgstPaise = gstTaxPaise ~/ 2;
    sgstPaise = gstTaxPaise - cgstPaise;
  }

  final totalTaxPaise = cgstPaise + sgstPaise + igstPaise + cessPaise;
  return GstLineResult(
    taxablePaise: taxablePaise,
    cgstPaise: cgstPaise,
    sgstPaise: sgstPaise,
    igstPaise: igstPaise,
    cessPaise: cessPaise,
    totalTaxPaise: totalTaxPaise,
    totalLinePaise: totalLinePaise,
  );
}

/// Rounds total paise to nearest whole rupee (100 paise), half-up.
({int roundOffPaise, int totalPaise}) computeRoundOff(int rawTotalPaise) {
  final remainder = ((rawTotalPaise % 100) + 100) % 100;
  final roundOffPaise = remainder >= 50 ? 100 - remainder : -remainder;
  return (roundOffPaise: roundOffPaise, totalPaise: rawTotalPaise + roundOffPaise);
}

/// Returns Indian financial year code (April 1 – March 31), e.g., 2026-12-26 -> "2627".
String getIndianFinancialYearCode(DateTime dateUtcOrIst) {
  final year = dateUtcOrIst.year;
  final month = dateUtcOrIst.month;
  final startYear = month >= 4 ? year : year - 1;
  final yy1 = (startYear % 100).toString().padLeft(2, '0');
  final yy2 = ((startYear + 1) % 100).toString().padLeft(2, '0');
  return '$yy1$yy2';
}

/// Formats an offline-safe, GST-compliant invoice number (max 16 chars).
/// Example: formatInvoiceNumber('A1', '2627', 123) => 'A1/2627/000123' (14 chars).
String formatInvoiceNumber(String deviceSeries, String financialYear, int sequence) {
  final series = deviceSeries.trim().toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
  if (series.isEmpty || series.length > 4) {
    throw ArgumentError('INVALID_SERIES: deviceSeries must be 1..4 alphanumeric chars');
  }
  if (!RegExp(r'^\d{4}$').hasMatch(financialYear)) {
    throw ArgumentError('INVALID_FY: financialYear must be 4 digits (e.g., 2627)');
  }
  if (sequence <= 0) {
    throw ArgumentError('INVALID_SEQ: sequence must be positive');
  }
  final num = '$series/$financialYear/${sequence.toString().padLeft(6, '0')}';
  if (num.length > 16) {
    throw StateError('INVOICE_NUMBER_TOO_LONG: "$num" exceeds 16 characters');
  }
  return num;
}
