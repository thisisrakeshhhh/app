import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import '../../features/sales/routing/device_location_helper.dart';
import '../../models/models.dart';
import '../../services/api_service.dart';
import '../../theme/airbnb_theme.dart';
import 'credit_note_dialog.dart';
import 'map_pin_picker_dialog.dart';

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

  void _showReturnClaimSheet() {
    final products = widget.api.products;
    if (products.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No catalog products found to return.')),
      );
      return;
    }

    ProductItem selectedProduct = products.first;
    ReturnReason selectedReason = ReturnReason.expired;
    int returnQty = 5;
    final batchCtrl = TextEditingController(text: selectedProduct.batchNumber.isNotEmpty ? selectedProduct.batchNumber : 'B-9281');
    final expCtrl = TextEditingController(text: selectedProduct.expiryDate != null ? '${selectedProduct.expiryDate!.day}/${selectedProduct.expiryDate!.month}/${selectedProduct.expiryDate!.year}' : '25/12/2026');
    final remarksCtrl = TextEditingController();
    bool applyToKhata = true;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            final unitPrice = selectedProduct.piecePricePaise / 100.0;
            final totalClaim = returnQty * unitPrice;

            return Padding(
              padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom, left: 20, right: 20, top: 20),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('Claim Return / Credit Note', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900)),
                            Text(widget.shop.name, style: const TextStyle(fontSize: 12, color: AirbnbTheme.grey)),
                          ],
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(color: Colors.red.shade50, borderRadius: BorderRadius.circular(8)),
                          child: Text('Claim: ₹${totalClaim.toStringAsFixed(0)}', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w900, color: Colors.red.shade900)),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),

                    // SKU Selector
                    const Text('Select Damaged/Expired SKU', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                    const SizedBox(height: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                      decoration: BoxDecoration(
                        border: Border.all(color: AirbnbTheme.border),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<ProductItem>(
                          isExpanded: true,
                          value: selectedProduct,
                          items: products.map((p) => DropdownMenuItem(
                            value: p,
                            child: Text(
                              '${p.name} (₹${(p.piecePricePaise / 100.0).toStringAsFixed(0)}/pc)',
                              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                              overflow: TextOverflow.ellipsis,
                            ),
                          )).toList(),
                          onChanged: (p) {
                            if (p != null) {
                              setModalState(() {
                                selectedProduct = p;
                                batchCtrl.text = p.batchNumber.isNotEmpty ? p.batchNumber : 'B-9281';
                                if (p.expiryDate != null) {
                                  expCtrl.text = '${p.expiryDate!.day}/${p.expiryDate!.month}/${p.expiryDate!.year}';
                                }
                              });
                            }
                          },
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),

                    // Return Reason Selector
                    const Text('Return Reason (वापसी का कारण)', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                    const SizedBox(height: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                      decoration: BoxDecoration(
                        border: Border.all(color: AirbnbTheme.border),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<ReturnReason>(
                          isExpanded: true,
                          value: selectedReason,
                          items: ReturnReason.values.map((r) => DropdownMenuItem(
                            value: r,
                            child: Row(
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                  decoration: BoxDecoration(color: Colors.red.shade100, borderRadius: BorderRadius.circular(4)),
                                  child: Text(r.code, style: TextStyle(color: Colors.red.shade900, fontSize: 10, fontWeight: FontWeight.w900)),
                                ),
                                const SizedBox(width: 8),
                                Expanded(child: Text('${r.labelHi} • ${r.labelEn}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600), overflow: TextOverflow.ellipsis)),
                              ],
                            ),
                          )).toList(),
                          onChanged: (r) {
                            if (r != null) {
                              setModalState(() => selectedReason = r);
                            }
                          },
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),

                    // Quantity Stepper
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('Quantity (Pieces)', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                              const SizedBox(height: 6),
                              Row(
                                children: [
                                  IconButton.outlined(
                                    icon: const Icon(Icons.remove, size: 16),
                                    onPressed: returnQty > 1 ? () => setModalState(() => returnQty--) : null,
                                  ),
                                  const SizedBox(width: 8),
                                  Text('$returnQty pcs', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900)),
                                  const SizedBox(width: 8),
                                  IconButton.outlined(
                                    icon: const Icon(Icons.add, size: 16),
                                    onPressed: () => setModalState(() => returnQty++),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('Batch Number', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                              const SizedBox(height: 6),
                              TextField(
                                controller: batchCtrl,
                                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                                decoration: InputDecoration(
                                  isDense: true,
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),

                    // Expiry Date & Remarks
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('Expiry Date', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                              const SizedBox(height: 6),
                              TextField(
                                controller: expCtrl,
                                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                                decoration: InputDecoration(
                                  isDense: true,
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('Remarks / Note', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                              const SizedBox(height: 6),
                              TextField(
                                controller: remarksCtrl,
                                style: const TextStyle(fontSize: 13),
                                decoration: InputDecoration(
                                  isDense: true,
                                  hintText: 'e.g. Seal burst',
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),

                    // Apply to Khata Switch
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Apply Instant Credit Note to Khata', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
                      subtitle: const Text('Deducts claim amount from outstanding balance', style: TextStyle(fontSize: 11, color: AirbnbTheme.grey)),
                      value: applyToKhata,
                      activeThumbColor: Colors.red.shade900,
                      onChanged: (val) => setModalState(() => applyToKhata = val),
                    ),
                    const SizedBox(height: 14),

                    // Confirm Button
                    SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: ElevatedButton.icon(
                        icon: const Icon(Icons.assignment_turned_in, size: 18),
                        label: Text('CONFIRM RETURN & ISSUE CREDIT NOTE (₹${totalClaim.toStringAsFixed(0)})', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w900)),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.red.shade900,
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                        onPressed: () {
                          final lineItem = ReturnLineItem(
                            skuId: selectedProduct.id,
                            productName: selectedProduct.name,
                            batchNumber: batchCtrl.text.trim().isNotEmpty ? batchCtrl.text.trim() : 'B-9281',
                            expiryDate: expCtrl.text.trim().isNotEmpty ? expCtrl.text.trim() : '25/12/2026',
                            reason: selectedReason,
                            quantityPieces: returnQty,
                            unitPriceRupees: unitPrice,
                            totalClaimRupees: totalClaim,
                          );

                          final claim = widget.api.recordKiranaReturnClaim(
                            shopId: widget.shop.id,
                            shopName: widget.shop.name,
                            items: [lineItem],
                            recordedByRole: 'Sales / Admin',
                            recordedByName: widget.api.currentSession?.name ?? '',
                            applyCreditToKhata: applyToKhata,
                            remarks: remarksCtrl.text.trim(),
                          );

                          Navigator.pop(ctx);
                          setState(() {});

                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              backgroundColor: Colors.red.shade900,
                              content: Text('✓ Credit Note ${claim.creditNoteNumber} issued! ₹${totalClaim.toStringAsFixed(0)} credited to ${widget.shop.name}\'s Khata.'),
                            ),
                          );

                          CreditNoteClearanceDialog.show(
                            context,
                            claim: claim,
                            shop: widget.shop,
                            api: widget.api,
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 24),
                  ],
                ),
              ),
            );
          },
        );
      },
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
                  // Action Buttons: Call, Directions, Update Location
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text('Dialing ${widget.shop.phone}...')),
                            );
                          },
                          icon: const Icon(Icons.call, size: 15, color: AirbnbTheme.dark),
                          label: const Text('Call', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: AirbnbTheme.dark)),
                          style: OutlinedButton.styleFrom(
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                            padding: const EdgeInsets.symmetric(vertical: 10),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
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
                          icon: const Icon(Icons.navigation_outlined, size: 15, color: AirbnbTheme.jodhpurBlue),
                          label: const Text('Directions', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: AirbnbTheme.dark)),
                          style: OutlinedButton.styleFrom(
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                            padding: const EdgeInsets.symmetric(vertical: 10),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () => _showUpdateLocationSheet(context),
                          icon: const Icon(Icons.edit_location_alt_outlined, size: 15, color: Color(0xFF2563EB)),
                          label: const Text('Update Pin', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Color(0xFF2563EB))),
                          style: OutlinedButton.styleFrom(
                            side: const BorderSide(color: Color(0xFF93C5FD)),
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

            // Store Visit & Geofence Verification Bar (दुकान हाजिरी)
            _buildVisitPunchInCard(context, widget.shop, classColor),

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
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          icon: const Icon(Icons.assignment_return_outlined, size: 16, color: Color(0xFFB91C1C)),
                          label: const Text('Claim Return / Credit Note (वापसी)', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold, color: Color(0xFFB91C1C))),
                          style: OutlinedButton.styleFrom(
                            side: const BorderSide(color: Color(0xFFFCA5A5)),
                            backgroundColor: const Color(0xFFFEF2F2),
                            padding: const EdgeInsets.symmetric(vertical: 11),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                          onPressed: _showReturnClaimSheet,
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
                final isCreditNote = e.paymentMode == 'CREDIT_NOTE';
                final dt = '${e.date.day.toString().padLeft(2, '0')}/${e.date.month.toString().padLeft(2, '0')}/${e.date.year}';

                return InkWell(
                  onTap: isCreditNote
                      ? () {
                          final claim = widget.api.salesReturnClaims.firstWhere(
                            (c) => c.creditNoteNumber == e.referenceId,
                            orElse: () => SalesReturnClaim(
                              id: 'RET-CLAIM',
                              creditNoteNumber: e.referenceId,
                              shopId: widget.shop.id,
                              shopName: widget.shop.name,
                              recordedByRole: 'Sales / Admin',
                              recordedByName: widget.api.currentSession?.name ?? '',
                              recordedAt: e.date,
                              status: ReturnClaimStatus.verifiedAndCredited,
                              items: [
                                ReturnLineItem(
                                  skuId: 'SKU-RET',
                                  productName: 'Damaged Goods / Expiry Return',
                                  batchNumber: 'B-9281',
                                  expiryDate: 'N/A',
                                  reason: ReturnReason.expired,
                                  quantityPieces: 1,
                                  unitPriceRupees: e.amountRupees,
                                  totalClaimRupees: e.amountRupees,
                                ),
                              ],
                              totalClaimRupees: e.amountRupees,
                              creditNoteIssued: true,
                              quarantineLocation: 'Depot Salvage Bin B-04',
                              remarks: e.description,
                            ),
                          );
                          CreditNoteClearanceDialog.show(
                            context,
                            claim: claim,
                            shop: widget.shop,
                            api: widget.api,
                          );
                        }
                      : null,
                  borderRadius: BorderRadius.circular(12),
                  child: Container(
                    margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: isCreditNote ? const Color(0xFFFFF1F2) : Colors.white,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: isCreditNote ? const Color(0xFFFECDD3) : AirbnbTheme.border),
                    ),
                    child: Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: isCreditNote
                                ? const Color(0xFFFFE4E6)
                                : (isDebit ? const Color(0xFFFEF2F2) : const Color(0xFFECFDF5)),
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            isCreditNote
                                ? Icons.assignment_return_outlined
                                : (isDebit ? Icons.arrow_upward : Icons.arrow_downward),
                            size: 16,
                            color: isCreditNote
                                ? const Color(0xFFE11D48)
                                : (isDebit ? const Color(0xFFDC2626) : const Color(0xFF047857)),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(e.description, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5)),
                              const SizedBox(height: 2),
                              Row(
                                children: [
                                  Text('$dt • ${e.paymentMode}', style: const TextStyle(fontSize: 10.5, color: AirbnbTheme.grey)),
                                  if (isCreditNote) ...[
                                    const SizedBox(width: 6),
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFFE11D48).withValues(alpha: 0.12),
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                      child: const Text('View Slip', style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: Color(0xFFE11D48))),
                                    ),
                                  ],
                                ],
                              ),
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
                                color: isCreditNote
                                    ? const Color(0xFFE11D48)
                                    : (isDebit ? const Color(0xFFDC2626) : const Color(0xFF047857)),
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text('Bal: ₹${e.runningBalanceRupees.toStringAsFixed(0)}', style: const TextStyle(fontSize: 10, color: Colors.grey)),
                          ],
                        ),
                      ],
                    ),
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

            const SizedBox(height: 16),

            // Today's Visit History Card
            _buildVisitHistoryCard(context, widget.shop),

            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }

  Widget _buildVisitPunchInCard(BuildContext context, RetailerShop shop, Color classColor) {
    final activeVisit = widget.api.getActiveVisitForShop(shop.id);
    final isCheckedIn = shop.isCheckedIn || activeVisit != null;
    final dist = widget.api.calculateDistanceToShop(shop);
    final inGeofence = widget.api.isWithinGeofence(shop);

    if (isCheckedIn) {
      final startTime = shop.currentVisitStartTime ?? activeVisit?.checkInTime ?? DateTime.now();
      final timeStr = '${startTime.hour.toString().padLeft(2, '0')}:${startTime.minute.toString().padLeft(2, '0')}';
      final visitTypeStr = activeVisit?.visitType.displayName ?? 'In-Store Physical Visit';
      final visitEmoji = activeVisit?.visitType.iconEmoji ?? '📍';

      return Container(
        margin: const EdgeInsets.symmetric(horizontal: 16),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: const Color(0xFFF0FDF4),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: const Color(0xFF86EFAC), width: 1.5),
          boxShadow: [
            BoxShadow(
              color: const Color(0xFF16A34A).withValues(alpha: 0.08),
              blurRadius: 10,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: const Color(0xFF16A34A),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(Icons.store, color: Colors.white, size: 20),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 8,
                            height: 8,
                            decoration: const BoxDecoration(
                              color: Color(0xFF16A34A),
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 6),
                          const Text(
                            'ACTIVE STORE VISIT (हाजिरी चालू)',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w900,
                              color: Color(0xFF15803D),
                              letterSpacing: 0.5,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '$visitEmoji $visitTypeStr • Started $timeStr',
                        style: const TextStyle(fontSize: 11, color: Color(0xFF166534), fontWeight: FontWeight.w600),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFF86EFAC)),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.timer_outlined, size: 14, color: Color(0xFF15803D)),
                      const SizedBox(width: 4),
                      Text(
                        shop.activeVisitFormatted,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w900,
                          color: Color(0xFF15803D),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: ElevatedButton.icon(
                    onPressed: () => _showCheckOutDialog(context, shop),
                    icon: const Icon(Icons.stop_circle_outlined, size: 16),
                    label: const Text('End Visit (हाजिरी समाप्त)', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFFDC2626),
                      foregroundColor: Colors.white,
                      elevation: 0,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      padding: const EdgeInsets.symmetric(vertical: 10),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: ElevatedButton.icon(
                    onPressed: () {
                      if (widget.onRepeatOrder != null) {
                        widget.onRepeatOrder!();
                      } else {
                        Navigator.pop(context);
                      }
                    },
                    icon: const Icon(Icons.add_shopping_cart, size: 16),
                    label: const Text('Book Order (ऑर्डर)', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF16A34A),
                      foregroundColor: Colors.white,
                      elevation: 0,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      padding: const EdgeInsets.symmetric(vertical: 10),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    }

    // When NOT Checked In
    final distFormatted = dist < 0
        ? 'Location Unregistered'
        : dist >= 1000
            ? '${(dist / 1000).toStringAsFixed(1)} km away'
            : '${dist.toStringAsFixed(0)} m away';

    return Container(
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
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: inGeofence ? const Color(0xFFEFF6FF) : const Color(0xFFFFFBEB),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  inGeofence ? Icons.near_me : Icons.location_off,
                  color: inGeofence ? const Color(0xFF2563EB) : const Color(0xFFD97706),
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Store Visit Punch-In (दुकान हाजिरी)',
                      style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: AirbnbTheme.dark),
                    ),
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: inGeofence ? const Color(0xFFDCFCE7) : const Color(0xFFFEF3C7),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            inGeofence ? '✅ In Geofence' : '⚠️ Out of Geofence',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                              color: inGeofence ? const Color(0xFF15803D) : const Color(0xFFB45309),
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          distFormatted,
                          style: const TextStyle(fontSize: 11, color: AirbnbTheme.grey, fontWeight: FontWeight.w600),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            inGeofence
                ? 'Sales rep is verified inside the retailer store perimeter (<= 150m).'
                : 'Sales rep is outside the 150m perimeter. Off-site authorization reason required to punch in.',
            style: const TextStyle(fontSize: 11.5, color: AirbnbTheme.grey, height: 1.3),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                flex: 3,
                child: ElevatedButton.icon(
                  onPressed: () {
                    if (inGeofence) {
                      widget.api.punchInShopVisit(
                        shopId: shop.id,
                        visitType: VisitType.inStore,
                      );
                      setState(() {});
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text('🟢 Checked into ${shop.name}! Geofence verified ($distFormatted).'),
                          backgroundColor: const Color(0xFF00897B),
                        ),
                      );
                    } else {
                      _showOffSitePunchInSheet(context, shop, dist);
                    }
                  },
                  icon: Icon(inGeofence ? Icons.check_circle_outline : Icons.warning_amber_rounded, size: 16),
                  label: Text(
                    inGeofence ? 'Punch-In Visit (हाजिरी लगाएं)' : 'Punch-In (Off-Site)',
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: inGeofence ? const Color(0xFF00897B) : const Color(0xFFD97706),
                    foregroundColor: Colors.white,
                    elevation: 0,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    padding: const EdgeInsets.symmetric(vertical: 10),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 2,
                child: OutlinedButton.icon(
                  onPressed: () {
                    widget.api.punchInShopVisit(
                      shopId: shop.id,
                      visitType: VisitType.phoneOrder,
                      overrideReason: 'Phone Order / Telephonic Inquiry',
                    );
                    setState(() {});
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text('📞 Phone Order Visit logged for ${shop.name}!'),
                        backgroundColor: const Color(0xFF2563EB),
                      ),
                    );
                  },
                  icon: const Icon(Icons.phone_in_talk, size: 14, color: Color(0xFF2563EB)),
                  label: const Text('Phone Order', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF2563EB))),
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: Color(0xFF93C5FD)),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    padding: const EdgeInsets.symmetric(vertical: 10),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  void _showOffSitePunchInSheet(BuildContext context, RetailerShop shop, double dist) {
    VisitType selectedType = VisitType.phoneOrder;
    final notesCtrl = TextEditingController();

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final distStr = dist >= 1000 ? '${(dist / 1000).toStringAsFixed(1)} km' : '${dist.toStringAsFixed(0)} m';
          return Container(
            decoration: const BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
            ),
            padding: EdgeInsets.only(
              left: 20,
              right: 20,
              top: 20,
              bottom: MediaQuery.of(ctx).viewInsets.bottom + 20,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(color: Colors.grey.shade300, borderRadius: BorderRadius.circular(2)),
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFEF3C7),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(Icons.warning_amber_rounded, color: Color(0xFFD97706), size: 24),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Out-of-Geofence Punch-In',
                            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AirbnbTheme.dark),
                          ),
                          Text(
                            'You are $distStr away from ${shop.name}',
                            style: const TextStyle(fontSize: 12, color: Color(0xFFB45309), fontWeight: FontWeight.bold),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                const Text(
                  'Field distribution audit requires selecting a verified off-site reason to authorize this visit:',
                  style: TextStyle(fontSize: 12, color: AirbnbTheme.grey, height: 1.3),
                ),
                const SizedBox(height: 14),

                // Choice tiles
                ...VisitType.values.where((t) => t != VisitType.inStore).map((type) {
                  final isSel = selectedType == type;
                  return Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    decoration: BoxDecoration(
                      color: isSel ? const Color(0xFFEFF6FF) : Colors.grey.shade50,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: isSel ? const Color(0xFF3B82F6) : Colors.grey.shade200,
                        width: isSel ? 1.5 : 1,
                      ),
                    ),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(10),
                      onTap: () => setSheetState(() => selectedType = type),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        child: Row(
                          children: [
                            Text(type.iconEmoji, style: const TextStyle(fontSize: 18)),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                type.displayName,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: isSel ? FontWeight.w800 : FontWeight.w600,
                                  color: isSel ? const Color(0xFF1D4ED8) : AirbnbTheme.dark,
                                ),
                              ),
                            ),
                            Icon(
                              isSel ? Icons.radio_button_checked : Icons.radio_button_off,
                              color: isSel ? const Color(0xFF2563EB) : Colors.grey.shade400,
                              size: 20,
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                }),

                const SizedBox(height: 8),
                TextField(
                  controller: notesCtrl,
                  decoration: InputDecoration(
                    labelText: 'Field Remarks / Note (वैकल्पिक टिप्पणी)',
                    hintText: 'e.g. Retailer called on phone for urgent biscuit stock',
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  ),
                  style: const TextStyle(fontSize: 12),
                ),
                const SizedBox(height: 16),

                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: () {
                      widget.api.punchInShopVisit(
                        shopId: shop.id,
                        visitType: selectedType,
                        overrideReason: selectedType.displayName,
                        notes: notesCtrl.text.trim().isEmpty ? null : notesCtrl.text.trim(),
                      );
                      Navigator.pop(ctx);
                      setState(() {});
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text('✓ Off-Site Visit recorded: ${selectedType.shortLabel} ($distStr away)'),
                          backgroundColor: const Color(0xFF00897B),
                        ),
                      );
                    },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF00897B),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    child: const Text('Authorize & Confirm Punch-In (हाजिरी दर्ज करें)', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  void _showCheckOutDialog(BuildContext context, RetailerShop shop) {
    final activeVisit = widget.api.getActiveVisitForShop(shop.id);
    final durationStr = shop.activeVisitFormatted;
    final orderPlacedToday = (activeVisit?.orderPlaced ?? false) || shop.todayOrderTotalPaise > 0;
    NoOrderReason selectedReason = NoOrderReason.stockSufficient;
    final notesCtrl = TextEditingController();

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => Container(
          decoration: const BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
          ),
          padding: EdgeInsets.only(
            left: 20,
            right: 20,
            top: 20,
            bottom: MediaQuery.of(ctx).viewInsets.bottom + 20,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(color: Colors.grey.shade300, borderRadius: BorderRadius.circular(2)),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFEE2E2),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(Icons.logout, color: Color(0xFFDC2626), size: 22),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'End Store Visit / Check-Out',
                          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AirbnbTheme.dark),
                        ),
                        Text(
                          '${shop.name} • Time Spent: $durationStr',
                          style: const TextStyle(fontSize: 12, color: AirbnbTheme.grey, fontWeight: FontWeight.w600),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),

              if (orderPlacedToday)
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF0FDF4),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFF86EFAC)),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.check_circle, color: Color(0xFF16A34A), size: 20),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Productive Call (ऑर्डर दर्ज हुआ)',
                              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: Color(0xFF15803D)),
                            ),
                            Text(
                              'Today\'s Order: ₹${(shop.todayOrderTotalPaise / 100.0).toStringAsFixed(0)}',
                              style: const TextStyle(fontSize: 11, color: Color(0xFF166534)),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                )
              else ...[
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFFBEB),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFFFDE68A)),
                  ),
                  child: const Row(
                    children: [
                      Icon(Icons.info_outline, color: Color(0xFFD97706), size: 18),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'No order was booked during this visit. Select reason:',
                          style: TextStyle(fontSize: 11.5, color: Color(0xFF92400E), fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: NoOrderReason.values.map((reason) {
                    final isSel = selectedReason == reason;
                    return ChoiceChip(
                      label: Text('${reason.emoji} ${reason.displayName}', style: TextStyle(fontSize: 11, fontWeight: isSel ? FontWeight.w800 : FontWeight.w500)),
                      selected: isSel,
                      selectedColor: const Color(0xFFFEF3C7),
                      onSelected: (val) {
                        if (val) setSheetState(() => selectedReason = reason);
                      },
                    );
                  }).toList(),
                ),
              ],

              const SizedBox(height: 12),
              TextField(
                controller: notesCtrl,
                decoration: InputDecoration(
                  labelText: 'Visit Notes / Remarks (टिप्पणी)',
                  hintText: 'e.g. Next visit scheduled for Tuesday morning',
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                ),
                style: const TextStyle(fontSize: 12),
              ),
              const SizedBox(height: 16),

              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: () {
                    widget.api.punchOutShopVisit(
                      shopId: shop.id,
                      noOrderReason: orderPlacedToday ? null : selectedReason,
                      notes: notesCtrl.text.trim().isEmpty ? null : notesCtrl.text.trim(),
                      orderPlaced: orderPlacedToday,
                    );
                    Navigator.pop(ctx);
                    setState(() {});
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text('🏁 Checked out from ${shop.name} (Duration: $durationStr)'),
                        backgroundColor: const Color(0xFF00897B),
                      ),
                    );
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFFDC2626),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  child: const Text('Confirm Check-Out (हाजिरी समाप्त)', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildVisitHistoryCard(BuildContext context, RetailerShop shop) {
    final logs = widget.api.getShopVisitLogs(shop.id);
    return Container(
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
              Row(
                children: const [
                  Icon(Icons.history_toggle_off, size: 18, color: AirbnbTheme.dark),
                  SizedBox(width: 8),
                  Text('Today\'s Visit Logs (विज़िट इतिहास)', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800)),
                ],
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: AirbnbTheme.lightGrey,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  '${logs.length} ${logs.length == 1 ? 'Visit' : 'Visits'}',
                  style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: AirbnbTheme.dark),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (logs.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                'No visits recorded for this store today yet.',
                style: TextStyle(fontSize: 11.5, color: Colors.grey.shade600, fontStyle: FontStyle.italic),
              ),
            )
          else
            ...logs.map((log) {
              final inTime = '${log.checkInTime.hour.toString().padLeft(2, '0')}:${log.checkInTime.minute.toString().padLeft(2, '0')}';
              final outTime = log.checkOutTime != null
                  ? '${log.checkOutTime!.hour.toString().padLeft(2, '0')}:${log.checkOutTime!.minute.toString().padLeft(2, '0')}'
                  : 'In Progress';
              return Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: log.isActive ? const Color(0xFFF0FDF4) : AirbnbTheme.lightGrey,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: log.isActive ? const Color(0xFF86EFAC) : AirbnbTheme.border,
                  ),
                ),
                child: Row(
                  children: [
                    Text(log.visitType.iconEmoji, style: const TextStyle(fontSize: 20)),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Text(
                                log.visitType.shortLabel,
                                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
                              ),
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                                decoration: BoxDecoration(
                                  color: log.inGeofence ? const Color(0xFFDCFCE7) : const Color(0xFFFEF3C7),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Text(
                                  log.inGeofence ? 'In-Geo' : 'Off-Site',
                                  style: TextStyle(
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.bold,
                                    color: log.inGeofence ? const Color(0xFF15803D) : const Color(0xFFB45309),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '$inTime → $outTime (${log.durationFormatted})',
                            style: const TextStyle(fontSize: 11, color: AirbnbTheme.grey),
                          ),
                          if (log.noOrderReason != null)
                            Text(
                              'Reason: ${log.noOrderReason!.displayName}',
                              style: const TextStyle(fontSize: 10.5, color: Color(0xFFB45309), fontWeight: FontWeight.w600),
                            ),
                        ],
                      ),
                    ),
                    if (log.orderPlaced || log.orderAmountPaise > 0)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: const Color(0xFFDCFCE7),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          '₹${log.orderAmountRupees.toStringAsFixed(0)}',
                          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w900, color: Color(0xFF15803D)),
                        ),
                      ),
                  ],
                ),
              );
            }),
        ],
      ),
    );
  }

  void _showUpdateLocationSheet(BuildContext context) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Material(
        color: Colors.white,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(color: Colors.grey.shade300, borderRadius: BorderRadius.circular(2)),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: const Color(0xFFEFF6FF),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(Icons.edit_location_alt, color: Color(0xFF2563EB), size: 24),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Update Store Location (लोकेशन बदलें)',
                          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AirbnbTheme.dark),
                        ),
                        Text(
                          widget.shop.latitude != null
                              ? 'Current: ${widget.shop.latitude!.toStringAsFixed(4)}° N, ${widget.shop.longitude!.toStringAsFixed(4)}° E'
                              : 'Current: No GPS location set',
                          style: const TextStyle(fontSize: 11.5, color: AirbnbTheme.grey),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              const Text(
                'Updating location updates the local Drift SQLite database and triggers cloud sync:',
                style: TextStyle(fontSize: 12, color: AirbnbTheme.grey, height: 1.3),
              ),
              const SizedBox(height: 16),

              // Option 1: Use Current GPS
              ListTile(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: BorderSide(color: Colors.grey.shade200),
                ),
                tileColor: Colors.grey.shade50,
                leading: const CircleAvatar(
                  backgroundColor: Color(0xFFDCFCE7),
                  child: Icon(Icons.my_location, color: Color(0xFF15803D), size: 20),
                ),
                title: const Text('Use Current Device Location (वर्तमान GPS)', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
                subtitle: const Text(
                  'Capture real device GPS right now',
                  style: TextStyle(fontSize: 11),
                ),
                onTap: () async {
                  Navigator.pop(ctx);
                  final res = await DeviceLocationHelper.fetchCurrentPosition(allowPrompt: true, preferFresh: true);
                  if (!res.isOk || res.position == null) {
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(res.message ?? 'Could not capture GPS location.'),
                          backgroundColor: const Color(0xFFB45309),
                        ),
                      );
                    }
                    return;
                  }
                  final lat = res.position!.latitude;
                  final lng = res.position!.longitude;
                  await widget.api.updateRetailerLocation(
                    shopId: widget.shop.id,
                    latitude: lat,
                    longitude: lng,
                    locationAccuracyMeters: res.position!.accuracy,
                  );
                  setState(() {});
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text('✅ Location updated to ${lat.toStringAsFixed(4)}, ${lng.toStringAsFixed(4)} (Saved in Drift SQLite)!'),
                        backgroundColor: const Color(0xFF00897B),
                      ),
                    );
                  }
                },
              ),
              const SizedBox(height: 10),

              // Option 2: Pick on Map
              ListTile(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: BorderSide(color: Colors.grey.shade200),
                ),
                tileColor: Colors.grey.shade50,
                leading: const CircleAvatar(
                  backgroundColor: Color(0xFFEFF6FF),
                  child: Icon(Icons.map_outlined, color: Color(0xFF2563EB), size: 20),
                ),
                title: const Text('Pick Precise Pin on Map (नक्शे पर पिन लगाएं)', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
                subtitle: const Text('Open interactive map to drag and pinpoint entrance', style: TextStyle(fontSize: 11)),
                onTap: () async {
                  Navigator.pop(ctx);
                  final result = await MapPinPickerDialog.show(
                    context,
                    initialLatitude: widget.shop.latitude ?? widget.api.currentRepLat,
                    initialLongitude: widget.shop.longitude ?? widget.api.currentRepLng,
                    shopName: widget.shop.name,
                    initialArea: widget.shop.area,
                  );
                  if (result != null) {
                    await widget.api.updateRetailerLocation(
                      shopId: widget.shop.id,
                      latitude: result.latitude,
                      longitude: result.longitude,
                      locationAccuracyMeters: result.accuracyMeters,
                    );
                    setState(() {});
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text('📍 Map pin updated: ${result.latitude.toStringAsFixed(4)}, ${result.longitude.toStringAsFixed(4)} (Saved in Drift SQLite)!'),
                          backgroundColor: const Color(0xFF00897B),
                        ),
                      );
                    }
                  }
                },
              ),
              const SizedBox(height: 12),
            ],
          ),
        ),
      ),
    );
  }
}
