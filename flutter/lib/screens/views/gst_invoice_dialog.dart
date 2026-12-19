import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../models/models.dart';
import '../../services/api_service.dart';
import '../../theme/airbnb_theme.dart';

/// Full-featured GST Tax Invoice & 58mm Thermal Delivery Challan Dialog.
/// Designed specifically for Indian FMCG Distributors with WhatsApp share and thermal slip preview.
class GstInvoiceChallanDialog extends StatefulWidget {
  final DistributorOrder order;
  final ApiService api;

  const GstInvoiceChallanDialog({
    super.key,
    required this.order,
    required this.api,
  });

  @override
  State<GstInvoiceChallanDialog> createState() => _GstInvoiceChallanDialogState();
}

class _GstInvoiceChallanDialogState extends State<GstInvoiceChallanDialog> with SingleTickerProviderStateMixin {
  late TabController _tabController;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  String _formatAmountInWords(double amount) {
    final intVal = amount.round();
    if (intVal <= 0) return 'Zero Rupees Only';
    return 'Rupees ${intVal.toString()} Only (INR)';
  }

  String _generateThermalText() {
    final o = widget.order;
    final buffer = StringBuffer();
    buffer.writeln('================================');
    buffer.writeln('    ROUTIDROW DISTRIBUTORS      ');
    buffer.writeln('   CENTRAL JODHPUR DEPOT        ');
    buffer.writeln('  GSTIN: 08AAACR8821B1ZM        ');
    buffer.writeln('  FSSAI: 12221026000412         ');
    buffer.writeln('--------------------------------');
    buffer.writeln('TAX INVOICE & DELIVERY CHALLAN  ');
    buffer.writeln('INV NO : INV-${o.orderNumber}');
    buffer.writeln('DATE   : ${o.createdAt.day.toString().padLeft(2, '0')}-${o.createdAt.month.toString().padLeft(2, '0')}-${o.createdAt.year} ${o.createdAt.hour.toString().padLeft(2, '0')}:${o.createdAt.minute.toString().padLeft(2, '0')}');
    buffer.writeln('VEHICLE: ${o.assignedCarNumber}');
    buffer.writeln('DRIVER : ${widget.api.activeTruck.driverName}');
    buffer.writeln('--------------------------------');
    buffer.writeln('CUSTOMER DETAILS (दुकानदार):');
    buffer.writeln('SHOP   : ${o.shopName}');
    buffer.writeln('ADDRESS: ${o.address.isNotEmpty ? o.address : "Sardarpura Beat, Jodhpur"}');
    buffer.writeln('PHONE  : ${o.shopPhone.isNotEmpty ? o.shopPhone : "+91 98290 11223"}');
    buffer.writeln('TERMS  : ${o.paymentMode.toUpperCase()}');
    buffer.writeln('--------------------------------');
    buffer.writeln('ITEMS                 QTY   TOTAL');
    for (final item in o.items) {
      final name = item.product.name.length > 20
          ? item.product.name.substring(0, 19)
          : item.product.name.padRight(20);
      final qtyStr = '${item.quantity} ${item.unit.name.toUpperCase()}'.padLeft(4);
      final lineTotal = '₹${item.totalRupees.toStringAsFixed(0)}'.padLeft(7);
      buffer.writeln('$name $qtyStr $lineTotal');
      if (item.freeQuantity > 0) {
        buffer.writeln('  + Free Scheme Bonus: ${item.freeQuantity} pcs');
      }
      if (item.discountPaise > 0) {
        buffer.writeln('  - Cash Disc: ₹${(item.discountPaise / 100).toStringAsFixed(2)}');
      }
    }
    buffer.writeln('--------------------------------');
    final double netTotal = o.totalRupees;
    final double taxable = netTotal / 1.18;
    final double gst = netTotal - taxable;
    buffer.writeln('TAXABLE VALUE      : ₹${taxable.toStringAsFixed(2)}');
    buffer.writeln('CGST (9.0%)        : ₹${(gst / 2).toStringAsFixed(2)}');
    buffer.writeln('SGST (9.0%)        : ₹${(gst / 2).toStringAsFixed(2)}');
    buffer.writeln('--------------------------------');
    buffer.writeln('NET AMOUNT PAYABLE : ₹${netTotal.toStringAsFixed(2)}');
    buffer.writeln('IN WORDS: ${_formatAmountInWords(netTotal)}');
    buffer.writeln('--------------------------------');
    buffer.writeln('Status : ${o.isPaid ? "PAID IN FULL" : "KHATA UDHAAR / PENDING"}');
    buffer.writeln('');
    buffer.writeln('Customer Signature: ____________');
    buffer.writeln('Authorized Sign   : ____________');
    buffer.writeln('  THANK YOU! VISIT AGAIN (धन्यवाद) ');
    buffer.writeln('================================');
    return buffer.toString();
  }

  void _shareViaWhatsApp() {
    final o = widget.order;
    final text = '''
🧾 *ROUTIDROW DISTRIBUTORS - TAX INVOICE*
*Invoice No:* INV-${o.orderNumber}
*Date:* ${o.createdAt.day}/${o.createdAt.month}/${o.createdAt.year}
*Retailer:* ${o.shopName}
*Vehicle:* ${o.assignedCarNumber} (Driver: ${widget.api.activeTruck.driverName})

📦 *Items Ordered:*
${o.items.map((i) => '• ${i.product.name} - ${i.quantity} ${i.unit.name.toUpperCase()}${i.freeQuantity > 0 ? " (+${i.freeQuantity} Free Scheme)" : ""} : ₹${i.totalRupees.toStringAsFixed(0)}').join('\n')}

💰 *Total Amount:* ₹${o.totalRupees.toStringAsFixed(2)}
💳 *Payment Mode:* ${o.paymentMode.toUpperCase()}
📍 *Status:* ${o.stage.label}

_Generated via Routidrow Distribution OS. Helpline: +91 98290 12345_
''';

    Clipboard.setData(ClipboardData(text: text));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: const Row(
          children: [
            Icon(Icons.check_circle, color: Colors.white, size: 20),
            SizedBox(width: 8),
            Expanded(child: Text('Invoice copied to clipboard! Ready to paste & send on WhatsApp.')),
          ],
        ),
        backgroundColor: const Color(0xFF10B981),
        duration: const Duration(seconds: 3),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final o = widget.order;
    final double netTotal = o.totalRupees;
    final double taxable = netTotal / 1.18;
    final double gst = netTotal - taxable;

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 580, maxHeight: 720),
        child: Scaffold(
          backgroundColor: Colors.white,
          appBar: AppBar(
            backgroundColor: const Color(0xFF1E293B),
            foregroundColor: Colors.white,
            elevation: 0,
            title: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Tax Invoice #${o.orderNumber}', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                Text(o.shopName, style: const TextStyle(fontSize: 11, color: Color(0xFF94A3B8))),
              ],
            ),
            bottom: TabBar(
              controller: _tabController,
              indicatorColor: AirbnbTheme.coral,
              labelColor: Colors.white,
              unselectedLabelColor: const Color(0xFF94A3B8),
              tabs: const [
                Tab(icon: Icon(Icons.description, size: 18), text: 'Formal GST Invoice'),
                Tab(icon: Icon(Icons.receipt, size: 18), text: '58mm Thermal Slip'),
              ],
            ),
            actions: [
              IconButton(
                icon: const Icon(Icons.close),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
          body: TabBarView(
            controller: _tabController,
            children: [
              // ─────────────────────────────────────────────────────────────
              // TAB 1: FORMAL GST TAX INVOICE
              // ─────────────────────────────────────────────────────────────
              SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Distributor Header
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0xFFE2E8F0)),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 48,
                            height: 48,
                            decoration: BoxDecoration(
                              color: AirbnbTheme.coral.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: const Icon(Icons.local_shipping, color: AirbnbTheme.coral, size: 28),
                          ),
                          const SizedBox(width: 12),
                          const Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('ROUTIDROW DISTRIBUTORS', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 13, color: Color(0xFF0F172A))),
                                Text('Basni Industrial Area Phase II, Jodhpur (Raj.) - 342005', style: TextStyle(fontSize: 10.5, color: Color(0xFF64748B))),
                                Text('GSTIN: 08AAACR8821B1ZM • FSSAI: 12221026000412', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: Color(0xFF0284C7))),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),

                    // Bill To & Invoice Meta
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: const Color(0xFFE2E8F0)),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text('BILL TO (दुकानदार):', style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: Color(0xFF64748B))),
                                const SizedBox(height: 2),
                                Text(o.shopName, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: Color(0xFF0F172A))),
                                Text(o.address.isNotEmpty ? o.address : 'Sardarpura Beat, Jodhpur', style: const TextStyle(fontSize: 10.5, color: Color(0xFF475569))),
                                Text('Ph: ${o.shopPhone.isNotEmpty ? o.shopPhone : "+91 98290 11223"}', style: const TextStyle(fontSize: 10.5, color: Color(0xFF475569))),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: const Color(0xFFE2E8F0)),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text('INVOICE META:', style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: Color(0xFF64748B))),
                                const SizedBox(height: 2),
                                Text('Inv: INV-${o.orderNumber}', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF0F172A))),
                                Text('Date: ${o.createdAt.day}/${o.createdAt.month}/${o.createdAt.year}', style: const TextStyle(fontSize: 10.5, color: Color(0xFF475569))),
                                Text('Vehicle: ${o.assignedCarNumber}', style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: Color(0xFF059669))),
                                Text('Payment: ${o.paymentMode.toUpperCase()}', style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: AirbnbTheme.coral)),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),

                    // Itemized Table
                    const Text('ORDER PARTICULARS (सामान की सूची)', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w900, color: Color(0xFF334155))),
                    const SizedBox(height: 6),
                    Container(
                      decoration: BoxDecoration(
                        border: Border.all(color: const Color(0xFFE2E8F0)),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Column(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                            decoration: const BoxDecoration(
                              color: Color(0xFFF1F5F9),
                              borderRadius: BorderRadius.vertical(top: Radius.circular(9)),
                            ),
                            child: const Row(
                              children: [
                                Expanded(flex: 4, child: Text('Item / SKU', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: Color(0xFF475569)))),
                                Expanded(flex: 2, child: Text('Qty', textAlign: TextAlign.center, style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: Color(0xFF475569)))),
                                Expanded(flex: 2, child: Text('Rate', textAlign: TextAlign.right, style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: Color(0xFF475569)))),
                                Expanded(flex: 2, child: Text('Total', textAlign: TextAlign.right, style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: Color(0xFF475569)))),
                              ],
                            ),
                          ),
                          ...o.items.map((item) {
                            final lineTotal = item.totalRupees;
                            return Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                              decoration: const BoxDecoration(
                                border: Border(top: BorderSide(color: Color(0xFFF1F5F9))),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        flex: 4,
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text(item.product.name, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF0F172A))),
                                            Text('HSN: 21069099 • ID: ${item.product.id}', style: const TextStyle(fontSize: 9, color: Color(0xFF94A3B8))),
                                          ],
                                        ),
                                      ),
                                      Expanded(
                                        flex: 2,
                                        child: Text('${item.quantity} ${item.unit.name.toUpperCase()}', textAlign: TextAlign.center, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
                                      ),
                                      Expanded(
                                        flex: 2,
                                        child: Text('₹${(item.unitPricePaise / 100).toStringAsFixed(0)}', textAlign: TextAlign.right, style: const TextStyle(fontSize: 11, color: Color(0xFF475569))),
                                      ),
                                      Expanded(
                                        flex: 2,
                                        child: Text('₹${lineTotal.toStringAsFixed(0)}', textAlign: TextAlign.right, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF0F172A))),
                                      ),
                                    ],
                                  ),
                                  if (item.freeQuantity > 0 || item.discountPaise > 0)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 4),
                                      child: Row(
                                        children: [
                                          const Icon(Icons.card_giftcard, size: 12, color: Color(0xFF059669)),
                                          const SizedBox(width: 4),
                                          Text(
                                            'Scheme: ${item.freeQuantity > 0 ? "+${item.freeQuantity} Free Unit(s) " : ""}${item.discountPaise > 0 ? "Disc -₹${(item.discountPaise / 100).toStringAsFixed(2)}" : ""}',
                                            style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w700, color: Color(0xFF059669)),
                                          ),
                                        ],
                                      ),
                                    ),
                                ],
                              ),
                            );
                          }),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),

                    // Financial Summary Breakdown
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: const Color(0xFFE2E8F0)),
                      ),
                      child: Column(
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const Text('Taxable Value', style: TextStyle(fontSize: 11, color: Color(0xFF64748B))),
                              Text('₹${taxable.toStringAsFixed(2)}', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600)),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const Text('CGST (9.0%)', style: TextStyle(fontSize: 11, color: Color(0xFF64748B))),
                              Text('₹${(gst / 2).toStringAsFixed(2)}', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600)),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const Text('SGST (9.0%)', style: TextStyle(fontSize: 11, color: Color(0xFF64748B))),
                              Text('₹${(gst / 2).toStringAsFixed(2)}', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600)),
                            ],
                          ),
                          const Divider(height: 16),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const Text('Net Invoice Total (कुल देय)', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w900, color: Color(0xFF0F172A))),
                              Text('₹${netTotal.toStringAsFixed(2)}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: Color(0xFF059669))),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: Text(_formatAmountInWords(netTotal), style: const TextStyle(fontSize: 9.5, fontStyle: FontStyle.italic, color: Color(0xFF64748B))),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),

                    // Signatures Stamp Box
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Container(
                          width: 140,
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          decoration: const BoxDecoration(
                            border: Border(top: BorderSide(color: Color(0xFF94A3B8), width: 1)),
                          ),
                          child: const Text('Receiver\'s Stamp & Sign\n(दुकानदार हस्ताक्षर)', textAlign: TextAlign.center, style: TextStyle(fontSize: 9, color: Color(0xFF64748B))),
                        ),
                        Container(
                          width: 140,
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          decoration: const BoxDecoration(
                            border: Border(top: BorderSide(color: Color(0xFF94A3B8), width: 1)),
                          ),
                          child: const Text('For Routidrow Distributor\n(Authorized Signatory)', textAlign: TextAlign.center, style: TextStyle(fontSize: 9, color: Color(0xFF64748B))),
                        ),
                      ],
                    ),
                  ],
                ),
              ),

              // ─────────────────────────────────────────────────────────────
              // TAB 2: 58MM THERMAL RECEIPT SLIP
              // ─────────────────────────────────────────────────────────────
              SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: [
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFBFBFB),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFFCBD5E1), style: BorderStyle.solid),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.04),
                            blurRadius: 8,
                            offset: const Offset(0, 2),
                          ),
                        ],
                      ),
                      child: Text(
                        _generateThermalText(),
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 10.5,
                          height: 1.35,
                          color: Color(0xFF1E293B),
                          letterSpacing: 0.2,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          bottomNavigationBar: Container(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
            decoration: const BoxDecoration(
              color: Colors.white,
              border: Border(top: BorderSide(color: Color(0xFFE2E8F0))),
            ),
            child: Row(
              children: [
                Expanded(
                  child: ElevatedButton.icon(
                    icon: const Icon(Icons.share, size: 16),
                    label: const Text('WhatsApp Share (व्हाट्सएप भेजें)', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF25D366),
                      foregroundColor: Colors.white,
                      elevation: 0,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      padding: const EdgeInsets.symmetric(vertical: 12),
                    ),
                    onPressed: _shareViaWhatsApp,
                  ),
                ),
                const SizedBox(width: 10),
                ElevatedButton.icon(
                  icon: const Icon(Icons.print, size: 16),
                  label: const Text('Print Slip', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF1E293B),
                    foregroundColor: Colors.white,
                    elevation: 0,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  ),
                  onPressed: () {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text('Challan sent to Van Bluetooth Printer: ${widget.order.assignedCarNumber}'),
                        backgroundColor: const Color(0xFF0F172A),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
