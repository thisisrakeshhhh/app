/// Pure-Dart 80mm (48-col) and 58mm (32-col) thermal receipt/bill/settlement formatter.
/// Produces clean UTF-8 lines + basic ESC/POS byte payload (init, align, bold, cut).
/// NOTE: Actual Bluetooth socket transmission to physical ESC/POS hardware is NOT VERIFIED
/// without a connected printer; Hindi glyph rendering requires image/raster mode on printers
/// lacking Devanagari codepages.
class ThermalReceiptFormatter {
  static const int width80mm = 48;
  static const int width58mm = 32;

  static String _rs(int paise) => 'Rs.${(paise / 100).toStringAsFixed(2)}';

  static String _lr(String left, String right, int width) {
    final maxLeft = (width - right.length - 1).clamp(1, width);
    final l = left.length > maxLeft ? left.substring(0, maxLeft) : left;
    final gap = (width - l.length - right.length).clamp(1, width);
    return '$l${' ' * gap}$right';
  }

  static String _center(String text, int width) {
    if (text.length >= width) return text.substring(0, width);
    final pad = (width - text.length) ~/ 2;
    return '${' ' * pad}$text';
  }

  static String formatGstBillText({
    required String sellerName,
    String? sellerGstin,
    required String invoiceNumber,
    required String dateStr,
    required String buyerName,
    String? buyerGstin,
    required List<Map<String, dynamic>> lines,
    required int taxablePaise,
    required int cgstPaise,
    required int sgstPaise,
    required int igstPaise,
    required int cessPaise,
    required int roundOffPaise,
    required int totalPaise,
    required int width,
  }) {
    final sep = '-' * width;
    final buf = StringBuffer()
      ..writeln(_center(sellerName, width));
    if (sellerGstin != null && sellerGstin.isNotEmpty) {
      buf.writeln(_center('GSTIN: $sellerGstin', width));
    }
    buf
      ..writeln(_center('TAX INVOICE / कर चालान', width))
      ..writeln(sep)
      ..writeln(_lr('Inv: $invoiceNumber', dateStr, width))
      ..writeln('Buyer: $buyerName');
    if (buyerGstin != null && buyerGstin.isNotEmpty) {
      buf.writeln('Buyer GSTIN: $buyerGstin');
    }
    buf
      ..writeln(sep)
      ..writeln(_lr('Item (HSN / GST%)', 'Amt', width))
      ..writeln(sep);

    for (final line in lines) {
      final name = (line['productName'] ?? '').toString();
      final hsn = (line['hsnCode'] ?? '').toString();
      final gstPct = (((line['gstRateBps'] as num?) ?? 0) / 100).toStringAsFixed(0);
      final qty = (line['quantity'] as num?)?.toInt() ?? 0;
      final freeQty = (line['freeQuantity'] as num?)?.toInt() ?? 0;
      final unit = (line['unitName'] ?? 'pcs').toString();
      final amt = (line['totalLinePaise'] ?? line['totalPaise'] ?? 0) as num;
      buf.writeln(name.length > width ? name.substring(0, width) : name);
      final qtyLabel = freeQty > 0 ? '$qty+$freeQty free $unit' : '$qty $unit';
      buf.writeln(_lr('  $qtyLabel | $hsn @$gstPct%', _rs(amt.toInt()), width));
    }

    buf
      ..writeln(sep)
      ..writeln(_lr('Taxable Value', _rs(taxablePaise), width));
    if (cgstPaise > 0 || sgstPaise > 0) {
      buf
        ..writeln(_lr('CGST', _rs(cgstPaise), width))
        ..writeln(_lr('SGST', _rs(sgstPaise), width));
    }
    if (igstPaise > 0) {
      buf.writeln(_lr('IGST', _rs(igstPaise), width));
    }
    if (cessPaise > 0) {
      buf.writeln(_lr('Cess', _rs(cessPaise), width));
    }
    if (roundOffPaise != 0) {
      buf.writeln(_lr('Round-Off', _rs(roundOffPaise), width));
    }
    buf
      ..writeln(sep)
      ..writeln(_lr('TOTAL', _rs(totalPaise), width))
      ..writeln(sep)
      ..writeln(_center('Thank You! / धन्यवाद!', width));
    return buf.toString();
  }

  static String formatSettlementText({
    required String salesman,
    required String dateStr,
    required int loadedQty,
    required int soldQty,
    required int returnedQty,
    required int damagedQty,
    required int shortageQty,
    required int cashExpectedPaise,
    required int cashHandedOverPaise,
    required int upiTotalPaise,
    required int udhaarTotalPaise,
    required String status,
    required int width,
  }) {
    final sep = '=' * width;
    return (StringBuffer()
          ..writeln(_center('EVENING SETTLEMENT / हिसाब', width))
          ..writeln(_lr(salesman, dateStr, width))
          ..writeln(sep)
          ..writeln(_lr('Loaded', '$loadedQty', width))
          ..writeln(_lr('Sold', '$soldQty', width))
          ..writeln(_lr('Returned', '$returnedQty', width))
          ..writeln(_lr('Damaged', '$damagedQty', width))
          ..writeln(_lr('Shortage', '$shortageQty', width))
          ..writeln(sep)
          ..writeln(_lr('Cash Expected', _rs(cashExpectedPaise), width))
          ..writeln(_lr('Cash Handed', _rs(cashHandedOverPaise), width))
          ..writeln(_lr('Cash Diff', _rs(cashHandedOverPaise - cashExpectedPaise), width))
          ..writeln(_lr('UPI Total', _rs(upiTotalPaise), width))
          ..writeln(_lr('Udhaar Total', _rs(udhaarTotalPaise), width))
          ..writeln(sep)
          ..writeln(_center('STATUS: $status', width)))
        .toString();
  }

  /// Wraps formatted receipt text in minimal ESC/POS control bytes (INIT + LF + partial cut).
  static List<int> toEscPosBytes(String text) {
    final out = <int>[
      0x1B, 0x40, // ESC @ initialize printer
      ...text.codeUnits.map((c) => c < 128 ? c : 0x3F), // ASCII safe fallback; Devanagari needs raster bitmap
      0x0A, 0x0A, 0x0A,
      0x1D, 0x56, 0x42, 0x00, // GS V B 0 partial cut
    ];
    return out;
  }
}
