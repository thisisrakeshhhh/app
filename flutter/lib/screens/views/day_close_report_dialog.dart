import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import '../../models/models.dart';
import '../../services/api_service.dart';

/// SFA Day-Close Performance Certificate & 58mm Thermal POS Dialog
class DayCloseReportDialog extends StatefulWidget {
  final ApiService api;

  const DayCloseReportDialog({super.key, required this.api});

  static void show(BuildContext context, ApiService api) {
    showDialog(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => DayCloseReportDialog(api: api),
    );
  }

  @override
  State<DayCloseReportDialog> createState() => _DayCloseReportDialogState();
}

class _DayCloseReportDialogState extends State<DayCloseReportDialog>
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

  @override
  Widget build(BuildContext context) {
    final report = widget.api.calculateDailyIncentiveReport();
    final thermalSlip = widget.api.generateDayClosePerformanceSlip();
    final target = widget.api.dailySalesTarget;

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
              decoration: const BoxDecoration(
                color: Color(0xFF1E293B),
                borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.verified, color: Color(0xFFF59E0B), size: 24),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'SFA Day-Close Beat Summary',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 15,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        Text(
                          '${report.tierBadge} • Overall Score: ${report.overallScorePercent.toStringAsFixed(1)}%',
                          style: const TextStyle(
                            color: Color(0xFF94A3B8),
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
              labelColor: const Color(0xFF1E293B),
              unselectedLabelColor: Colors.grey.shade600,
              indicatorColor: const Color(0xFFF59E0B),
              labelStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
              tabs: const [
                Tab(icon: Icon(Icons.analytics_outlined, size: 18), text: 'Performance Card'),
                Tab(icon: Icon(Icons.print_outlined, size: 18), text: '58mm Thermal POS'),
              ],
            ),

            // Tab Contents
            Expanded(
              child: TabBarView(
                controller: _tabController,
                children: [
                  _buildPerformanceTab(report, target),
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
                      icon: const Icon(Icons.share, size: 16),
                      label: const Text('WhatsApp Malik'),
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: thermalSlip));
                        // ignore: deprecated_member_use
                        Share.share(thermalSlip);
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('EOD Performance Report copied! Ready to share.')),
                        );
                      },
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFF047857),
                        side: const BorderSide(color: Color(0xFF047857)),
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
                        backgroundColor: const Color(0xFF1E293B),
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

  Widget _buildPerformanceTab(DailyIncentiveReport report, DailySalesTarget target) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Tier Achievement Banner
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: report.tier == IncentiveTierLevel.gold
                    ? [const Color(0xFFF59E0B), const Color(0xFFD97706)]
                    : (report.tier == IncentiveTierLevel.silver
                        ? [const Color(0xFF3B82F6), const Color(0xFF1D4ED8)]
                        : (report.tier == IncentiveTierLevel.bronze
                            ? [const Color(0xFFCD7F32), const Color(0xFF8B4513)]
                            : [const Color(0xFF64748B), const Color(0xFF475569)])),
              ),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.2),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.emoji_events, color: Colors.white, size: 30),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        report.tierName,
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                          fontSize: 15,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Total Day Payout: ₹${report.totalEarningsRupees.toStringAsFixed(0)} (Bata: ₹${report.dailyBataRupees.toStringAsFixed(0)} + Bonus: ₹${report.performanceBonusRupees.toStringAsFixed(0)})',
                        style: const TextStyle(color: Colors.white, fontSize: 11.5),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),

          // KPI Breakdown Table
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.grey.shade50,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.grey.shade200),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Daily FMCG Core KPI Achievement',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                ),
                const SizedBox(height: 10),
                _buildKpiProgressRow(
                  title: 'Turnover Value (टर्नओवर)',
                  achieved: '₹${report.achievedRevenueRupees.toStringAsFixed(0)}',
                  target: '₹${target.targetRevenueRupees.toStringAsFixed(0)}',
                  progress: (report.achievedRevenueRupees / (target.targetRevenueRupees > 0 ? target.targetRevenueRupees : 1)).clamp(0.0, 1.0),
                  color: const Color(0xFF10B981),
                ),
                const SizedBox(height: 8),
                _buildKpiProgressRow(
                  title: 'Product Lines Cut (वैरायटी)',
                  achieved: '${report.achievedLinesCut} SKUs',
                  target: '${target.targetLinesCut} SKUs',
                  progress: (report.achievedLinesCut / (target.targetLinesCut > 0 ? target.targetLinesCut : 1)).clamp(0.0, 1.0),
                  color: const Color(0xFF3B82F6),
                ),
                const SizedBox(height: 8),
                _buildKpiProgressRow(
                  title: 'Billed Outlets (ECO)',
                  achieved: '${report.achievedBilledOutlets} Shops',
                  target: '${target.targetBilledOutlets} Shops',
                  progress: (report.achievedBilledOutlets / (target.targetBilledOutlets > 0 ? target.targetBilledOutlets : 1)).clamp(0.0, 1.0),
                  color: const Color(0xFF8B5CF6),
                ),
                const SizedBox(height: 8),
                _buildKpiProgressRow(
                  title: 'Focus SKU (${target.focusSkuName})',
                  achieved: '${report.achievedFocusSkuUnits} Units',
                  target: '${target.targetFocusSkuUnits} Units',
                  progress: (report.achievedFocusSkuUnits / (target.targetFocusSkuUnits > 0 ? target.targetFocusSkuUnits : 1)).clamp(0.0, 1.0),
                  color: const Color(0xFFF59E0B),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),

          // Next Tier Milestone Banner
          if (report.rupeesToNextTier > 0)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: const Color(0xFFFEF3C7),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFFCD34D)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.trending_up, color: Color(0xFFB45309), size: 20),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Book ₹${report.rupeesToNextTier.toStringAsFixed(0)} more to unlock ${report.nextTierName}!',
                      style: const TextStyle(
                        color: Color(0xFF92400E),
                        fontWeight: FontWeight.w700,
                        fontSize: 11.5,
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildKpiProgressRow({
    required String title,
    required String achieved,
    required String target,
    required double progress,
    required Color color,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(title, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: Color(0xFF334155))),
            Text('$achieved / $target (${(progress * 100).toStringAsFixed(0)}%)',
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: color)),
          ],
        ),
        const SizedBox(height: 4),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(
            value: progress,
            minHeight: 6,
            backgroundColor: Colors.grey.shade200,
            valueColor: AlwaysStoppedAnimation<Color>(color),
          ),
        ),
      ],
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
}
