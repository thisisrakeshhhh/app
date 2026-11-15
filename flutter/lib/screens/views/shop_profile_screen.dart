import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import '../../models/models.dart';
import '../../services/api_service.dart';
import '../../theme/airbnb_theme.dart';

class ShopProfileScreen extends StatefulWidget {
  final ApiService api;
  final RetailerShop shop;
  final VoidCallback? onRepeatOrder;

  const ShopProfileScreen({
    super.key,
    required this.api,
    required this.shop,
    this.onRepeatOrder,
  });

  @override
  State<ShopProfileScreen> createState() => _ShopProfileScreenState();
}

class _ShopProfileScreenState extends State<ShopProfileScreen> {
  Color _getClassColor(String classType) {
    switch (classType.toUpperCase()) {
      case 'A':
        return const Color(0xFF27AE60); // Green
      case 'B':
        return const Color(0xFF2980B9); // Blue
      case 'C':
        return const Color(0xFFE67E22); // Orange
      case 'D':
        return const Color(0xFFE74C3C); // Red
      default:
        return Colors.grey;
    }
  }

  void _showCollectPaymentSheet() {
    final outstanding = widget.shop.outstandingRupees;
    final amtCtrl = TextEditingController(text: outstanding > 0 ? outstanding.toStringAsFixed(0) : '1000');
    final refCtrl = TextEditingController();
    final notesCtrl = TextEditingController();
    String selectedMode = 'CASH';

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            return Padding(
              padding: EdgeInsets.only(
                left: 18,
                right: 18,
                top: 18,
                bottom: MediaQuery.of(ctx).viewInsets.bottom + 24,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 44,
                      height: 4,
                      decoration: BoxDecoration(color: Colors.grey.shade300, borderRadius: BorderRadius.circular(2)),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('Collect Khata Payment', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                          Text(widget.shop.name, style: const TextStyle(fontSize: 11, color: AirbnbTheme.grey)),
                        ],
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(color: const Color(0xFFFEF2F2), borderRadius: BorderRadius.circular(6)),
                        child: Text(
                          'Due: ₹${widget.shop.outstandingRupees.toStringAsFixed(0)}',
                          style: const TextStyle(color: Color(0xFFDC2626), fontWeight: FontWeight.bold, fontSize: 11),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),

                  // Quick Amount Chips
                  Wrap(
                    spacing: 8,
                    children: [
                      if (outstanding > 0)
                        ActionChip(
                          label: Text('Full Due (₹${outstanding.toStringAsFixed(0)})', style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold)),
                          onPressed: () => setSheetState(() => amtCtrl.text = outstanding.toStringAsFixed(0)),
                        ),
                      ActionChip(
                        label: const Text('₹1,000', style: TextStyle(fontSize: 10.5)),
                        onPressed: () => setSheetState(() => amtCtrl.text = '1000'),
                      ),
                      ActionChip(
                        label: const Text('₹2,000', style: TextStyle(fontSize: 10.5)),
                        onPressed: () => setSheetState(() => amtCtrl.text = '2000'),
                      ),
                      ActionChip(
                        label: const Text('₹5,000', style: TextStyle(fontSize: 10.5)),
                        onPressed: () => setSheetState(() => amtCtrl.text = '5000'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),

                  // Amount Input
                  TextField(
                    controller: amtCtrl,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900),
                    decoration: InputDecoration(
                      labelText: 'Payment Amount (रुपये)',
                      prefixText: '₹ ',
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                  ),
                  const SizedBox(height: 12),

                  // Payment Mode Choice Chips
                  Row(
                    children: [
                      Expanded(
                        child: ChoiceChip(
                          label: const Center(child: Text('💵 Cash')),
                          selected: selectedMode == 'CASH',
                          onSelected: (_) => setSheetState(() => selectedMode = 'CASH'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: ChoiceChip(
                          label: const Center(child: Text('📱 UPI')),
                          selected: selectedMode == 'UPI',
                          onSelected: (_) => setSheetState(() => selectedMode = 'UPI'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: ChoiceChip(
                          label: const Center(child: Text('🏦 Cheque')),
                          selected: selectedMode == 'CHEQUE',
                          onSelected: (_) => setSheetState(() => selectedMode = 'CHEQUE'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),

                  // Reference / UTR Input
                  if (selectedMode != 'CASH')
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: TextField(
                        controller: refCtrl,
                        decoration: InputDecoration(
                          labelText: selectedMode == 'UPI' ? 'UPI UTR / Reference No.' : 'Cheque Number & Bank',
                          hintText: selectedMode == 'UPI' ? 'e.g. 402910849201' : 'e.g. 000421 - SBI Jodhpur',
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        ),
                      ),
                    ),

                  // Notes / Remarks Input
                  TextField(
                    controller: notesCtrl,
                    decoration: InputDecoration(
                      labelText: 'Collection Remarks (Optional)',
                      hintText: 'e.g. Cleared Diwali order balance',
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    ),
                  ),
                  const SizedBox(height: 18),

                  // Confirm Payment Button
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      icon: const Icon(Icons.check_circle_outline, size: 18),
                      label: const Text('CONFIRM PAYMENT & UPDATE KHATA', style: TextStyle(fontWeight: FontWeight.w800)),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF047857),
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                      onPressed: () {
                        final val = double.tryParse(amtCtrl.text.trim()) ?? 0.0;
                        if (val <= 0) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('Please enter a valid payment amount!'), backgroundColor: Colors.red),
                          );
                          return;
                        }

                        widget.api.recordRetailerPayment(
                          shopId: widget.shop.id,
                          amountRupees: val,
                          paymentMode: selectedMode,
                          referenceId: refCtrl.text.trim(),
                          notes: notesCtrl.text.trim(),
                        );

                        Navigator.pop(ctx);
                        setState(() {});

                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text('✓ Payment of ₹${val.toStringAsFixed(0)} received from ${widget.shop.name}! Khata updated.'),
                            backgroundColor: const Color(0xFF047857),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  void _showWhatsAppStatementDialog() {
    final statement = widget.api.generateWhatsAppKhataStatement(widget.shop);

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: const [
            Icon(Icons.receipt_long, color: Color(0xFF25D366)),
            SizedBox(width: 8),
            Text('WhatsApp Khata Statement', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
          ],
        ),
        content: Container(
          width: double.maxFinite,
          constraints: const BoxConstraints(maxHeight: 360),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: const Color(0xFFF8FAFC),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: Colors.grey.shade300),
          ),
          child: SingleChildScrollView(
            child: Text(
              statement,
              style: const TextStyle(fontFamily: 'Courier', fontSize: 11, height: 1.3),
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
          ElevatedButton.icon(
            icon: const Icon(Icons.share, size: 16),
            label: const Text('Share Statement'),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF25D366),
              foregroundColor: Colors.white,
            ),
            onPressed: () {
              Clipboard.setData(ClipboardData(text: statement));
              Navigator.pop(ctx);
              // ignore: deprecated_member_use
              Share.share(statement);
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Statement copied to clipboard! Ready to send on WhatsApp.'), backgroundColor: Color(0xFF047857)),
              );
            },
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final classColor = _getClassColor(widget.shop.classType);
    final lastOrder = widget.api.orders.cast<DistributorOrder?>().firstWhere(
          (o) => o?.shopId == widget.shop.id,
          orElse: () => null,
        );
    final ledger = widget.api.getShopKhataLedger(widget.shop.id);

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.shop.name, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
        backgroundColor: Colors.white,
        foregroundColor: AirbnbTheme.dark,
        elevation: 0.5,
      ),
      body: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Top Header Card
            Container(
              color: Colors.white,
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      CircleAvatar(
                        radius: 28,
                        backgroundColor: AirbnbTheme.coral.withValues(alpha: 0.1),
                        child: const Icon(Icons.storefront, color: AirbnbTheme.coral, size: 30),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              widget.shop.name,
                              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: AirbnbTheme.dark),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Prop. ${widget.shop.ownerName}',
                              style: const TextStyle(fontSize: 12, color: AirbnbTheme.grey, fontWeight: FontWeight.w600),
                            ),
                            const SizedBox(height: 6),
                            Row(
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: classColor.withValues(alpha: 0.15),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    'Class ${widget.shop.classType}',
                                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: classColor),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: AirbnbTheme.lightGrey,
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    widget.shop.shopType.replaceAll('_', ' '),
                                    style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: AirbnbTheme.grey),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),

                  const SizedBox(height: 16),
                  Text(
                    '📍 ${widget.shop.address}, ${widget.shop.area}',
                    style: const TextStyle(fontSize: 12, color: AirbnbTheme.dark, height: 1.3),
                  ),

                  const SizedBox(height: 16),
                  // Action Buttons: Call, Directions
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text('Dialing ${widget.shop.phone}...')),
                            );
                          },
                          icon: const Icon(Icons.call, size: 16, color: AirbnbTheme.dark),
                          label: const Text('Call', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AirbnbTheme.dark)),
                          style: OutlinedButton.styleFrom(
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                            padding: const EdgeInsets.symmetric(vertical: 10),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () {
                            if (widget.shop.latitude != null && widget.shop.longitude != null) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text('Navigating to (${widget.shop.latitude!.toStringAsFixed(4)}, ${widget.shop.longitude!.toStringAsFixed(4)})...')),
                              );
                            } else {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(content: Text('No GPS coordinates saved for this shop')),
                              );
                            }
                          },
                          icon: const Icon(Icons.navigation_outlined, size: 16, color: AirbnbTheme.jodhpurBlue),
                          label: const Text('Directions', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AirbnbTheme.dark)),
                          style: OutlinedButton.styleFrom(
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                            padding: const EdgeInsets.symmetric(vertical: 10),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),

            const SizedBox(height: 12),

            // Financial & Khata Ledger Hub Card
            Container(
              margin: const EdgeInsets.symmetric(horizontal: 16),
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: AirbnbTheme.border),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.03),
                    blurRadius: 8,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        children: const [
                          Icon(Icons.account_balance_wallet, size: 18, color: AirbnbTheme.dark),
                          SizedBox(width: 6),
                          Text('Khata & Credit Hub', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800)),
                        ],
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: widget.shop.classType == 'D' ? const Color(0xFFFEF2F2) : const Color(0xFFECFDF5),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          widget.shop.classType == 'D' ? 'Cash Only' : 'Credit Eligible',
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w800,
                            color: widget.shop.classType == 'D' ? Colors.red : const Color(0xFF047857),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const Divider(height: 20),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('Outstanding Khata (बकाया)', style: TextStyle(fontSize: 11, color: AirbnbTheme.grey)),
                          const SizedBox(height: 2),
                          Text('₹${widget.shop.outstandingRupees.toStringAsFixed(0)}',
                              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: AirbnbTheme.coral)),
                        ],
                      ),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          const Text('Credit Limit', style: TextStyle(fontSize: 11, color: AirbnbTheme.grey)),
                          const SizedBox(height: 2),
                          Text('₹${widget.shop.creditLimitRupees.toStringAsFixed(0)}', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                        ],
                      ),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          const Text('Available Credit', style: TextStyle(fontSize: 11, color: AirbnbTheme.grey)),
                          const SizedBox(height: 2),
                          Text('₹${widget.shop.availableCreditRupees.toStringAsFixed(0)}',
                              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: Color(0xFF047857))),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),

                  // Actions: Collect Payment & Send WhatsApp Statement
                  Row(
                    children: [
                      Expanded(
                        child: ElevatedButton.icon(
                          icon: const Icon(Icons.payments, size: 16),
                          label: const Text('Collect Payment', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold)),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF047857),
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                          onPressed: _showCollectPaymentSheet,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: ElevatedButton.icon(
                          icon: const Icon(Icons.share, size: 16),
                          label: const Text('WhatsApp Statement', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF25D366),
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                          onPressed: _showWhatsAppStatementDialog,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),

            const SizedBox(height: 14),

            // Khata Ledger Timeline Section
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('Khata Ledger History (खाता बही)', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800)),
                  Text('${ledger.length} entries', style: const TextStyle(fontSize: 11, color: AirbnbTheme.grey)),
                ],
              ),
            ),
            const SizedBox(height: 8),

            if (ledger.isEmpty)
              Container(
                margin: const EdgeInsets.symmetric(horizontal: 16),
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(color: AirbnbTheme.cardBg, borderRadius: BorderRadius.circular(12), border: Border.all(color: AirbnbTheme.border)),
                child: const Center(
                  child: Text('No ledger entries recorded. Khata is clear.', style: TextStyle(fontSize: 11.5, color: AirbnbTheme.grey)),
                ),
              )
            else
              ...ledger.map((e) {
                final isDebit = e.isDebit;
                final dt = '${e.date.day.toString().padLeft(2, '0')}/${e.date.month.toString().padLeft(2, '0')}/${e.date.year}';

                return Container(
                  margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AirbnbTheme.border),
                  ),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: isDebit ? const Color(0xFFFEF2F2) : const Color(0xFFECFDF5),
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          isDebit ? Icons.arrow_upward : Icons.arrow_downward,
                          size: 16,
                          color: isDebit ? const Color(0xFFDC2626) : const Color(0xFF047857),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(e.description, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5)),
                            const SizedBox(height: 2),
                            Text('$dt • ${e.paymentMode}', style: const TextStyle(fontSize: 10.5, color: AirbnbTheme.grey)),
                          ],
                        ),
                      ),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text(
                            '${isDebit ? "+" : "-"}₹${e.amountRupees.toStringAsFixed(0)}',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w900,
                              color: isDebit ? const Color(0xFFDC2626) : const Color(0xFF047857),
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text('Bal: ₹${e.runningBalanceRupees.toStringAsFixed(0)}', style: const TextStyle(fontSize: 10, color: Colors.grey)),
                        ],
                      ),
                    ],
                  ),
                );
              }),

            const SizedBox(height: 14),

            // Repeat Last Order Section
            if (lastOrder != null)
              Container(
                margin: const EdgeInsets.symmetric(horizontal: 16),
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: AirbnbTheme.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text('Last Order', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800)),
                        Text(lastOrder.orderNumber, style: const TextStyle(fontSize: 11, color: AirbnbTheme.grey, fontWeight: FontWeight.w700)),
                      ],
                    ),
                    const SizedBox(height: 8),
                    ...lastOrder.items.map((it) => Padding(
                          padding: const EdgeInsets.symmetric(vertical: 2),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text('${it.product.name} (${it.quantity} ${it.unit.shortCode})', style: const TextStyle(fontSize: 11)),
                              Text('₹${it.totalRupees.toStringAsFixed(0)}', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
                            ],
                          ),
                        )),
                    const Divider(height: 20),
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton.icon(
                        onPressed: widget.onRepeatOrder ?? () {
                          // Repeat order logic: add items to cart
                          for (final it in lastOrder.items) {
                            widget.api.addToCart(it.product, it.unit, it.quantity);
                          }
                          Navigator.pop(context);
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text('✓ Loaded ${lastOrder.items.length} items from ${lastOrder.orderNumber} into cart')),
                          );
                        },
                        icon: const Icon(Icons.replay, size: 18),
                        label: const Text('Repeat This Order', style: TextStyle(fontWeight: FontWeight.w800)),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AirbnbTheme.coral,
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                      ),
                    ),
                  ],
                ),
              ),

            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }
}
