import 'package:flutter/material.dart';
import '../../../models/models.dart';
import '../../../services/api_service.dart';
import '../../../theme/airbnb_theme.dart';
import '../../../screens/views/day_close_report_dialog.dart';

/// Sales Role Earn Tab.
/// Advanced FMCG SFA Performance Hub:
/// 1. 4-Pillar Daily Target vs. Achievement Gauge (Turnover, Lines Cut, ECO, Focus SKU)
/// 2. Dynamic Tiered Incentive Calculator (Field Bata + Performance Bonus Slabs)
/// 3. Territory Beat Leaderboard (Peer rep competition)
/// 4. Day-Close Shift Report & 58mm POS Thermal Slip Generator
class SalesEarnView extends StatelessWidget {
  final ApiService api;

  const SalesEarnView({super.key, required this.api});

  @override
  Widget build(BuildContext context) {
    final report = api.calculateDailyIncentiveReport();
    final target = api.dailySalesTarget;
    final leaderboard = api.getSalesLeaderboard();

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Header Title and Overall Score
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: const [
                      Text(
                        'Target & Kamai (दैनिक कमाई)',
                        style: TextStyle(fontSize: 19, fontWeight: FontWeight.w900, color: AirbnbTheme.dark),
                      ),
                      SizedBox(height: 2),
                      Text(
                        'SFA Performance & Incentive Engine',
                        style: TextStyle(fontSize: 11.5, color: Color(0xFF64748B), fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: report.tier == IncentiveTierLevel.gold
                          ? const Color(0xFFFEF3C7)
                          : (report.tier == IncentiveTierLevel.silver
                              ? const Color(0xFFEFF6FF)
                              : const Color(0xFFF1F5F9)),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: report.tier == IncentiveTierLevel.gold
                            ? const Color(0xFFF59E0B)
                            : (report.tier == IncentiveTierLevel.silver
                                ? const Color(0xFF3B82F6)
                                : const Color(0xFFCBD5E1)),
                      ),
                    ),
                    child: Text(
                      report.tierBadge,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w900,
                        color: report.tier == IncentiveTierLevel.gold
                            ? const Color(0xFFB45309)
                            : (report.tier == IncentiveTierLevel.silver
                                ? const Color(0xFF1D4ED8)
                                : const Color(0xFF475569)),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),

              // 1. Daily Earnings & Incentive Card
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: report.tier == IncentiveTierLevel.gold
                        ? [const Color(0xFF92400E), const Color(0xFFB45309)]
                        : (report.tier == IncentiveTierLevel.silver
                            ? [const Color(0xFF1E3A8A), const Color(0xFF2563EB)]
                            : [const Color(0xFF1E293B), const Color(0xFF334155)]),
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(16),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.08),
                      blurRadius: 10,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'TODAY\'S ESTIMATED EARNING',
                          style: TextStyle(color: Colors.white70, fontSize: 11, fontWeight: FontWeight.bold, letterSpacing: 0.5),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.2),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            'Score: ${report.overallScorePercent.toStringAsFixed(0)}%',
                            style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w800),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '₹${report.totalEarningsRupees.toStringAsFixed(0)}',
                      style: const TextStyle(color: Colors.white, fontSize: 32, fontWeight: FontWeight.w900),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Field Bata: ₹${report.dailyBataRupees.toStringAsFixed(0)} + Performance Bonus: ₹${report.performanceBonusRupees.toStringAsFixed(0)}',
                      style: const TextStyle(color: Colors.white, fontSize: 12),
                    ),
                    const Divider(height: 20, color: Colors.white24),
                    Row(
                      children: [
                        const Icon(Icons.stars, color: Colors.amberAccent, size: 16),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            report.rupeesToNextTier > 0
                                ? 'Book ₹${report.rupeesToNextTier.toStringAsFixed(0)} more to unlock ${report.nextTierName}!'
                                : 'Maximum Incentive Tier Unlocked! Outstanding performance today.',
                            style: const TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w600),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 14),

              // 2. 4-Pillar Daily Target vs. Achievement Card
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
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
                        const Text(
                          'Daily Target Gauge (टारगेट मीटर)',
                          style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: AirbnbTheme.dark),
                        ),
                        Text(
                          'Beat Quota',
                          style: TextStyle(fontSize: 11, color: Colors.grey.shade600, fontWeight: FontWeight.w600),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),

                    // Pillar 1: Turnover
                    _buildTargetBar(
                      label: '1. Turnover Target (रुपये टर्नओवर)',
                      achievedStr: '₹${report.achievedRevenueRupees.toStringAsFixed(0)}',
                      targetStr: '₹${target.targetRevenueRupees.toStringAsFixed(0)}',
                      progress: (report.achievedRevenueRupees / (target.targetRevenueRupees > 0 ? target.targetRevenueRupees : 1)).clamp(0.0, 1.0),
                      color: const Color(0xFF10B981),
                    ),
                    const SizedBox(height: 12),

                    // Pillar 2: Lines Cut
                    _buildTargetBar(
                      label: '2. Lines Cut (SKU वैरायटी बिक्री)',
                      achievedStr: '${report.achievedLinesCut} lines',
                      targetStr: '${target.targetLinesCut} lines',
                      progress: (report.achievedLinesCut / (target.targetLinesCut > 0 ? target.targetLinesCut : 1)).clamp(0.0, 1.0),
                      color: const Color(0xFF3B82F6),
                    ),
                    const SizedBox(height: 12),

                    // Pillar 3: Billed Outlets (ECO)
                    _buildTargetBar(
                      label: '3. Billed Outlets (ECO दुकाने)',
                      achievedStr: '${report.achievedBilledOutlets} shops',
                      targetStr: '${target.targetBilledOutlets} shops',
                      progress: (report.achievedBilledOutlets / (target.targetBilledOutlets > 0 ? target.targetBilledOutlets : 1)).clamp(0.0, 1.0),
                      color: const Color(0xFF8B5CF6),
                    ),
                    const SizedBox(height: 12),

                    // Pillar 4: Focus SKU
                    _buildTargetBar(
                      label: '4. Focus SKU: ${target.focusSkuName}',
                      achievedStr: '${report.achievedFocusSkuUnits} units',
                      targetStr: '${target.targetFocusSkuUnits} units',
                      progress: (report.achievedFocusSkuUnits / (target.targetFocusSkuUnits > 0 ? target.targetFocusSkuUnits : 1)).clamp(0.0, 1.0),
                      color: const Color(0xFFF59E0B),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 14),

              // 3. Day-Close Shift Summary Action Button
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: const [
                        Icon(Icons.wb_twilight, color: Color(0xFFD97706), size: 20),
                        SizedBox(width: 8),
                        Text(
                          'Beat Day-Close Shift Summary',
                          style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, color: AirbnbTheme.dark),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      'Conclude field operations, lock today\'s orders, and generate official 58mm Thermal slip & WhatsApp summary for the distributor.',
                      style: TextStyle(fontSize: 11.5, color: Color(0xFF64748B), height: 1.35),
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      height: 44,
                      child: ElevatedButton.icon(
                        icon: const Icon(Icons.print, size: 16),
                        label: const Text(
                          'Generate Day-Close Performance Slip',
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF1E293B),
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                        onPressed: () {
                          DayCloseReportDialog.show(context, api);
                        },
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 14),

              // 4. Territory Sales Rep Leaderboard
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'Territory Sales Leaderboard',
                          style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: AirbnbTheme.dark),
                        ),
                        Text(
                          'Today\'s Beat',
                          style: TextStyle(fontSize: 11, color: Colors.grey.shade600, fontWeight: FontWeight.w600),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    ...leaderboard.asMap().entries.map((entry) {
                      final rank = entry.key + 1;
                      final rep = entry.value;
                      final isYou = rep.isCurrentRep;

                      return Container(
                        margin: const EdgeInsets.only(bottom: 8),
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                        decoration: BoxDecoration(
                          color: isYou ? const Color(0xFFEFF6FF) : const Color(0xFFF8FAFC),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: isYou ? const Color(0xFF3B82F6) : const Color(0xFFE2E8F0),
                            width: isYou ? 1.5 : 1.0,
                          ),
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 24,
                              height: 24,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: rank == 1
                                    ? const Color(0xFFF59E0B)
                                    : (rank == 2 ? const Color(0xFF94A3B8) : (rank == 3 ? const Color(0xFFCD7F32) : Colors.grey.shade300)),
                                shape: BoxShape.circle,
                              ),
                              child: Text(
                                '#$rank',
                                style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w900, color: Colors.white),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Text(
                                        rep.repName,
                                        style: TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: isYou ? FontWeight.w900 : FontWeight.w700,
                                          color: isYou ? const Color(0xFF1D4ED8) : AirbnbTheme.dark,
                                        ),
                                      ),
                                      if (rep.badge.isNotEmpty) ...[
                                        const SizedBox(width: 4),
                                        Text(
                                          rep.badge,
                                          style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.bold),
                                        ),
                                      ],
                                    ],
                                  ),
                                  Text(
                                    '${rep.beatName} • ${rep.ordersBooked} orders (${rep.visitsCompleted}/${rep.totalAssignedShops} visits)',
                                    style: const TextStyle(fontSize: 10.5, color: Color(0xFF64748B)),
                                  ),
                                ],
                              ),
                            ),
                            Text(
                              '₹${rep.salesRevenueRupees.toStringAsFixed(0)}',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w900,
                                color: isYou ? const Color(0xFF1D4ED8) : AirbnbTheme.dark,
                              ),
                            ),
                          ],
                        ),
                      );
                    }),
                  ],
                ),
              ),
              const SizedBox(height: 24),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTargetBar({
    required String label,
    required String achievedStr,
    required String targetStr,
    required double progress,
    required Color color,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Flexible(
              child: Text(
                label,
                style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Color(0xFF334155)),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            Text(
              '$achievedStr / $targetStr (${(progress * 100).toStringAsFixed(0)}%)',
              style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: color),
            ),
          ],
        ),
        const SizedBox(height: 4),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(
            value: progress,
            minHeight: 7,
            backgroundColor: const Color(0xFFF1F5F9),
            valueColor: AlwaysStoppedAnimation<Color>(color),
          ),
        ),
      ],
    );
  }
}
