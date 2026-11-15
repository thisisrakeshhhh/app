import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../models/models.dart';
import '../../services/api_service.dart';

/// Tax Credit Note & Salvage Quarantine Voucher Modal:
/// 1. Formal GST Credit Note Voucher with Depot Quality Stamp
/// 2. 58mm Thermal Receipt format for Bluetooth POS Printers
class CreditNoteClearanceDialog extends StatefulWidget {
  final SalesReturnClaim claim;
  final RetailerShop shop;
  final ApiService api;

  const CreditNoteClearanceDialog({
    super.key,
    required this.claim,
    required this.shop,
    required this.api,
  });

  static void show(
    BuildContext context, {
    required SalesReturnClaim claim,
    required RetailerShop shop,
    required ApiService api,
  }) {
    showDialog(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => CreditNoteClearanceDialog(
        claim: claim,
        shop: shop,
        api: api,
      ),
    );
  }

  @override
  State<CreditNoteClearanceDialog> createState() => _CreditNoteClearanceDialogState();
}

class _CreditNoteClearanceDialogState extends State<CreditNoteClearanceDialog>
    with SingleTickerProviderStateMixin {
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

  String _formatDate(DateTime dt) {
    final d = dt.day.toString().padLeft(2, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final y = dt.year;
    final h = dt.hour.toString().padLeft(2, '0');
    final min = dt.minute.toString().padLeft(2, '0');
    return '$d/$m/$y $h:$min';
  }

  @override
  Widget build(BuildContext context) {
    final claim = widget.claim;
    final thermalSlip = widget.api.generateThermalCreditNoteSlip(claim, widget.shop);

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      backgroundColor: Colors.white,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 500, maxHeight: 680),
        child: Column(
          children: [
            // Header Bar
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                color: Colors.red.shade900,
                borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.assignment_return_outlined, color: Colors.white, size: 24),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Credit Note: ${claim.creditNoteNumber}',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 15,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        Text(
                          'Damage & Expiry Salvage Voucher',
                          style: TextStyle(
                            color: Colors.red.shade100,
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, color: Colors.white, size: 20),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),

            // Tab Header
            TabBar(
              controller: _tabController,
              labelColor: Colors.red.shade900,
              unselectedLabelColor: Colors.grey.shade600,
              indicatorColor: Colors.red.shade900,
              labelStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
              tabs: const [
                Tab(icon: Icon(Icons.verified_outlined, size: 18), text: 'Credit Certificate'),
                Tab(icon: Icon(Icons.print_outlined, size: 18), text: '58mm Thermal POS'),
              ],
            ),

            // Tab Contents
            Expanded(
              child: TabBarView(
                controller: _tabController,
                children: [
                  _buildCertificateTab(claim),
                  _buildThermalTab(thermalSlip),
                ],
              ),
            ),

            // Action Buttons
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                color: Colors.grey.shade100,
                borderRadius: const BorderRadius.vertical(bottom: Radius.circular(16)),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.copy, size: 16),
                      label: const Text('Copy Slip Text'),
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: thermalSlip));
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Credit Note thermal receipt copied to clipboard!')),
                        );
                      },
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.grey.shade800,
                        side: BorderSide(color: Colors.grey.shade400),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: ElevatedButton.icon(
                      icon: const Icon(Icons.check, size: 16),
                      label: const Text('Done'),
                      onPressed: () => Navigator.pop(context),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.red.shade900,
                        foregroundColor: Colors.white,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCertificateTab(SalesReturnClaim claim) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Seal / Stamp Header
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.red.shade50,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.red.shade200),
            ),
            child: Row(
              children: [
                Icon(Icons.security, color: Colors.red.shade800, size: 30),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'TAX CREDIT NOTE (धारा 34 GST कानून)',
                        style: TextStyle(
                          color: Colors.red.shade900,
                          fontWeight: FontWeight.bold,
                          fontSize: 13,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Issued by Routidrow FMCG Central Godown & Depot • GSTIN: 08AAACR8821B1ZM',
                        style: TextStyle(color: Colors.red.shade700, fontSize: 11),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),

          // Metadata Grid
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.grey.shade50,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.grey.shade200),
            ),
            child: Column(
              children: [
                _buildMetaRow('Kirana Retailer', claim.shopName),
                _buildMetaRow('Proprietor', widget.shop.ownerName),
                _buildMetaRow('Claim Reference', claim.id),
                _buildMetaRow('Credit Note No', claim.creditNoteNumber),
                _buildMetaRow('Inspection Date', _formatDate(claim.recordedAt)),
                _buildMetaRow('Audited By', '${claim.recordedByName} (${claim.recordedByRole})'),
                _buildMetaRow('Quarantine Bin', claim.quarantineLocation),
                _buildMetaRow('Khata Impact', claim.creditNoteIssued ? 'DEDUCTED FROM OUTSTANDING' : 'PENDING'),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // Items Table Header
          Text(
            'Damaged & Expired SKU Breakdown (${claim.items.length} lines)',
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
          ),
          const SizedBox(height: 8),

          // Items List
          ...claim.items.map((it) => Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.grey.shade200),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                      decoration: BoxDecoration(
                        color: Colors.red.shade100,
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        it.reason.code,
                        style: TextStyle(
                          color: Colors.red.shade900,
                          fontSize: 10,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            it.productName,
                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Reason: ${it.reason.labelHi} (${it.reason.labelEn})',
                            style: TextStyle(color: Colors.grey.shade700, fontSize: 11),
                          ),
                          Text(
                            'Batch: ${it.batchNumber} • Expiry: ${it.expiryDate}',
                            style: TextStyle(color: Colors.grey.shade600, fontSize: 10.5),
                          ),
                        ],
                      ),
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          '₹${it.totalClaimRupees.toStringAsFixed(0)}',
                          style: TextStyle(
                            color: Colors.red.shade900,
                            fontWeight: FontWeight.w900,
                            fontSize: 14,
                          ),
                        ),
                        Text(
                          '${it.quantityPieces} pcs @ ₹${it.unitPriceRupees.toStringAsFixed(0)}',
                          style: TextStyle(color: Colors.grey.shade600, fontSize: 10.5),
                        ),
                      ],
                    ),
                  ],
                ),
              )),
          const SizedBox(height: 12),

          // Total Claim Banner
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.red.shade900,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'TOTAL CREDIT NOTE VALUE',
                  style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
                ),
                Text(
                  '₹${claim.totalClaimRupees.toStringAsFixed(2)}',
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w900,
                    fontSize: 18,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),

          // Revised Outstanding
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: Colors.green.shade50,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: Colors.green.shade300),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Revised Kirana Outstanding Balance:',
                  style: TextStyle(color: Colors.green.shade900, fontWeight: FontWeight.w600, fontSize: 12),
                ),
                Text(
                  '₹${widget.shop.outstandingRupees.toStringAsFixed(2)}',
                  style: TextStyle(
                    color: Colors.green.shade900,
                    fontWeight: FontWeight.w900,
                    fontSize: 14,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildThermalTab(String text) {
    return Container(
      color: Colors.grey.shade100,
      padding: const EdgeInsets.all(12),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(8),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.06),
              blurRadius: 4,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: SingleChildScrollView(
          child: SelectableText(
            text,
            style: const TextStyle(
              fontFamily: 'monospace',
              fontSize: 11,
              height: 1.35,
              color: Colors.black87,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildMetaRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 120,
            child: Text(
              label,
              style: TextStyle(color: Colors.grey.shade600, fontSize: 11.5),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(
                color: Colors.black87,
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
