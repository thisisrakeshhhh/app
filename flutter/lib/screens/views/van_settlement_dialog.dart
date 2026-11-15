import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../models/models.dart';

/// Van Settlement Clearance Dialog:
/// Two-tab interactive modal presenting:
/// 1. Official Van Settlement Clearance Certificate & Depot Vault Deposit Voucher
/// 2. 58mm Thermal Receipt format for Bluetooth POS printers
class VanSettlementClearanceDialog extends StatefulWidget {
  final VanSettlementRecord record;

  const VanSettlementClearanceDialog({super.key, required this.record});

  static void show(BuildContext context, VanSettlementRecord record) {
    showDialog(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => VanSettlementClearanceDialog(record: record),
    );
  }

  @override
  State<VanSettlementClearanceDialog> createState() => _VanSettlementClearanceDialogState();
}

class _VanSettlementClearanceDialogState extends State<VanSettlementClearanceDialog>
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

  String _generateThermalAscii() {
    final r = widget.record;
    final dateStr = _formatDate(r.settledAt);
    final denomLines = <String>[];
    for (final note in [500, 200, 100, 50, 20, 10]) {
      final count = r.denominations[note] ?? 0;
      if (count > 0) {
        final total = note * count;
        denomLines.add('Rs.${note.toString().padRight(4)} x ${count.toString().padLeft(3)} = Rs.${total.toString().padLeft(6)}');
      }
    }
    if (r.coinsRupees > 0) {
      denomLines.add('Coins / Change    = Rs.${r.coinsRupees.toString().padLeft(6)}');
    }

    final diffStr = r.isExactMatch
        ? 'EXACT MATCH (FULL TALLY)'
        : (r.isShortage ? 'SHORTAGE: -Rs.${r.differenceRupees.abs().toStringAsFixed(2)}' : 'EXCESS: +Rs.${r.differenceRupees.toStringAsFixed(2)}');

    return '''
================================
  ROUTIDROW FMCG DISTRIBUTORS   
   CENTRAL JODHPUR DEPOT        
  GSTIN: 08AAACR8821B1ZM        
--------------------------------
VAN EOD CASH SETTLEMENT SLIP    
VOUCHER: ${r.voucherId}
DATE   : $dateStr
VEHICLE: ${r.carNumber}
DRIVER : ${r.driverName}
CASHIER: ${r.inchargeName}
--------------------------------
DENOMINATION BREAKDOWN (रोकड):
${denomLines.join('\n')}
--------------------------------
TOTAL CASH DEPOSITED: Rs.${r.settledAmountRupees.toStringAsFixed(2)}
EXPECTED COD CUSTODY: Rs.${r.expectedAmountRupees.toStringAsFixed(2)}
DISCREPANCY STATUS  : $diffStr
--------------------------------
VAULT STATUS: LOCKED IN SAFE
DEPOT CODE  : JOD-MAIN-01

Driver Signature : _____________
Cashier Signature: _____________
  DAY-END SETTLEMENT COMPLETE   
================================
''';
  }

  void _shareViaWhatsApp() {
    final ascii = _generateThermalAscii();
    Clipboard.setData(ClipboardData(text: ascii));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Voucher #${widget.record.voucherId} copied to clipboard! Ready to share via WhatsApp.'),
        backgroundColor: const Color(0xFF047857),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.record;

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 20),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(20),
        child: Container(
          width: double.infinity,
          constraints: const BoxConstraints(maxWidth: 580),
          color: Colors.white,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // HEADER
              Container(
                color: const Color(0xFF064E3B),
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
                child: Column(
                  children: [
                    Row(
                      children: [
                        IconButton(
                          icon: const Icon(Icons.arrow_back, color: Colors.white, size: 20),
                          onPressed: () => Navigator.pop(context),
                        ),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Voucher #${r.voucherId}',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w800,
                                  fontSize: 15,
                                ),
                              ),
                              Text(
                                'Van ${r.carNumber} • ${r.driverName}',
                                style: const TextStyle(color: Color(0xFFA7F3D0), fontSize: 11),
                              ),
                            ],
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            color: const Color(0xFF047857),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: const Color(0xFF34D399)),
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.lock, size: 12, color: Colors.white),
                              SizedBox(width: 4),
                              Text('VAULT INWARD', style: TextStyle(color: Colors.white, fontSize: 9.5, fontWeight: FontWeight.bold)),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    TabBar(
                      controller: _tabController,
                      indicatorColor: const Color(0xFF34D399),
                      indicatorWeight: 3,
                      labelColor: Colors.white,
                      unselectedLabelColor: const Color(0xFFA7F3D0),
                      labelStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12),
                      tabs: const [
                        Tab(text: 'Clearance Voucher', icon: Icon(Icons.receipt_long, size: 18)),
                        Tab(text: '58mm Thermal Slip', icon: Icon(Icons.print_outlined, size: 18)),
                      ],
                    ),
                  ],
                ),
              ),

              // TAB CONTENTS
              Flexible(
                child: SizedBox(
                  height: 480,
                  child: TabBarView(
                    controller: _tabController,
                    children: [
                      // TAB 1: FORMAL CLEARANCE SLIP
                      _buildFormalVoucherView(),
                      // TAB 2: 58MM THERMAL SLIP
                      _buildThermalSlipView(),
                    ],
                  ),
                ),
              ),

              // BOTTOM ACTIONS
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                decoration: BoxDecoration(
                  color: const Color(0xFFF8FAFC),
                  border: Border(top: BorderSide(color: Colors.grey.shade200)),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: ElevatedButton.icon(
                        icon: const Icon(Icons.share, size: 18),
                        label: const Text('WhatsApp Share (व्हाट्सएप भेजें)'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF25D366),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                        onPressed: _shareViaWhatsApp,
                      ),
                    ),
                    const SizedBox(width: 10),
                    OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Close'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFormalVoucherView() {
    final r = widget.record;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Distributor Header
          Center(
            child: Column(
              children: [
                const Text(
                  'ROUTIDROW FMCG DISTRIBUTOR',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900, letterSpacing: 0.8),
                ),
                const SizedBox(height: 2),
                Text(
                  'Central Jodhpur Godown & Depot • GSTIN: 08AAACR8821B1ZM',
                  style: TextStyle(fontSize: 10.5, color: Colors.grey.shade700),
                ),
                const SizedBox(height: 4),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                  decoration: BoxDecoration(
                    color: const Color(0xFFE0E7FF),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: const Text(
                    'DAILY TRIP CLOSURE & DRIVER CASH CLEARANCE VOUCHER',
                    style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.bold, color: Color(0xFF3730A3)),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // Metadata Grid
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFF1F5F9),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.grey.shade300),
            ),
            child: Column(
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('Voucher No: ${r.voucherId}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                    Text(_formatDate(r.settledAt), style: TextStyle(fontSize: 11, color: Colors.grey.shade700)),
                  ],
                ),
                const Divider(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('Vehicle Number:', style: TextStyle(fontSize: 10.5, color: Colors.grey)),
                          Text(r.carNumber, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                          const SizedBox(height: 6),
                          const Text('Delivery Driver:', style: TextStyle(fontSize: 10.5, color: Colors.grey)),
                          Text(r.driverName, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                        ],
                      ),
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('Trip ID:', style: TextStyle(fontSize: 10.5, color: Colors.grey)),
                          Text(r.tripId, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                          const SizedBox(height: 6),
                          const Text('Receiving Depot Incharge:', style: TextStyle(fontSize: 10.5, color: Colors.grey)),
                          Text(r.inchargeName, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),

          // Denominations Breakdown Table
          const Text('PHYSICAL CASH DENOMINATIONS (रोकड़ का ब्यौरा):',
              style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF0F172A))),
          const SizedBox(height: 6),
          Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.grey.shade300),
            ),
            child: Column(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  color: Colors.grey.shade100,
                  child: const Row(
                    children: [
                      Expanded(flex: 3, child: Text('Denomination', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold))),
                      Expanded(flex: 2, child: Text('Count (नोट)', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold))),
                      Expanded(flex: 3, child: Text('Subtotal', textAlign: TextAlign.right, style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold))),
                    ],
                  ),
                ),
                ...[500, 200, 100, 50, 20, 10].map((note) {
                  final count = r.denominations[note] ?? 0;
                  final total = note * count;
                  if (count == 0) return const SizedBox.shrink();
                  return Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    child: Row(
                      children: [
                        Expanded(flex: 3, child: Text('₹$note Note', style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600))),
                        Expanded(flex: 2, child: Text('$count pcs', style: const TextStyle(fontSize: 11.5))),
                        Expanded(flex: 3, child: Text('₹$total', textAlign: TextAlign.right, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700))),
                      ],
                    ),
                  );
                }),
                if (r.coinsRupees > 0)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    child: Row(
                      children: [
                        const Expanded(flex: 3, child: Text('Coins / Small Change', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600))),
                        const Expanded(flex: 2, child: Text('-', style: TextStyle(fontSize: 11.5))),
                        Expanded(flex: 3, child: Text('₹${r.coinsRupees}', textAlign: TextAlign.right, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700))),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 14),

          // Total & Reconciliation Summary Card
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFECFDF5),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFFA7F3D0)),
            ),
            child: Column(
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('Total Physical Cash Handed Over:', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                    Text('₹${r.settledAmountRupees.toStringAsFixed(2)}',
                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: Color(0xFF065F46))),
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('Expected Van COD Custody:', style: TextStyle(fontSize: 11, color: Colors.grey)),
                    Text('₹${r.expectedAmountRupees.toStringAsFixed(2)}',
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.grey)),
                  ],
                ),
                const Divider(height: 14),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('Discrepancy / Tally Status:', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
                    if (r.isExactMatch)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(color: const Color(0xFF059669), borderRadius: BorderRadius.circular(6)),
                        child: const Text('EXACT MATCH (पूर्ण मिलान)', style: TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.bold)),
                      )
                    else if (r.isShortage)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(color: const Color(0xFFDC2626), borderRadius: BorderRadius.circular(6)),
                        child: Text('SHORTAGE: -₹${r.differenceRupees.abs().toStringAsFixed(2)}', style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.bold)),
                      )
                    else
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(color: const Color(0xFF2563EB), borderRadius: BorderRadius.circular(6)),
                        child: Text('EXCESS: +₹${r.differenceRupees.toStringAsFixed(2)}', style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.bold)),
                      ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),

          // Digital Stamp & Signature Blocks
          Row(
            children: [
              Expanded(
                child: Container(
                  height: 60,
                  decoration: BoxDecoration(
                    border: Border.all(color: Colors.grey.shade400, style: BorderStyle.solid),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(r.driverName, style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold, fontStyle: FontStyle.italic)),
                      const Text('Delivery Driver Signature', style: TextStyle(fontSize: 9, color: Colors.grey)),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Container(
                  height: 60,
                  decoration: BoxDecoration(
                    border: Border.all(color: const Color(0xFF047857), width: 1.5),
                    borderRadius: BorderRadius.circular(8),
                    color: const Color(0xFFECFDF5),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: const [
                          Icon(Icons.verified, size: 13, color: Color(0xFF047857)),
                          SizedBox(width: 4),
                          Text('VAULT VERIFIED', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w900, color: Color(0xFF047857))),
                        ],
                      ),
                      Text(r.inchargeName, style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.bold)),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildThermalSlipView() {
    final ascii = _generateThermalAscii();

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Center(
        child: Container(
          width: 320,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: const Color(0xFFFAFAFA),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: Colors.grey.shade300),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.05),
                blurRadius: 8,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Text(
            ascii,
            style: const TextStyle(
              fontFamily: 'Courier',
              fontSize: 10.5,
              height: 1.3,
              color: Colors.black87,
            ),
          ),
        ),
      ),
    );
  }
}
