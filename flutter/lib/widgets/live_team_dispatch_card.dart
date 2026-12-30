import 'dart:async';
import 'package:flutter/material.dart';
import '../services/live_location_service.dart';

/// Modern Fleet-Dispatch style card for Owner & Admin showing live status
/// and latest GPS coordinates for Sales, Delivery, and Warehouse staff.
class LiveTeamDispatchCard extends StatefulWidget {
  final String baseUrl;
  final Future<String?> Function() tokenProvider;

  const LiveTeamDispatchCard({
    super.key,
    required this.baseUrl,
    required this.tokenProvider,
  });

  @override
  State<LiveTeamDispatchCard> createState() => _LiveTeamDispatchCardState();
}

class _LiveTeamDispatchCardState extends State<LiveTeamDispatchCard> {
  List<TeamStaffStatus> _team = const [];
  bool _loading = true;
  Timer? _pollTimer;

  @override
  void initState() {
    super.initState();
    _load();
    _pollTimer = Timer.periodic(const Duration(seconds: 30), (_) => _load());
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final token = await widget.tokenProvider();
    final rows = await LiveLocationService.fetchTeamStatus(
      baseUrl: widget.baseUrl,
      token: token,
    );
    if (!mounted) return;
    setState(() {
      _team = rows;
      _loading = false;
    });
  }

  Color _roleColor(String shortRole) => switch (shortRole) {
        'Sales' => const Color(0xFFFF385C),
        'Delivery' => const Color(0xFF059669),
        'Warehouse' => const Color(0xFF2563EB),
        _ => const Color(0xFF64748B),
      };

  IconData _roleIcon(String shortRole) => switch (shortRole) {
        'Sales' => Icons.directions_walk_rounded,
        'Delivery' => Icons.local_shipping_rounded,
        'Warehouse' => Icons.warehouse_rounded,
        _ => Icons.person_outline,
      };

  @override
  Widget build(BuildContext context) {
    final liveCount = _team.where((m) => m.isLive).length;
    final onShiftCount = _team.where((m) => m.shiftStatus == 'ON_SHIFT').length;

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF0F172A).withValues(alpha: 0.05),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: const Color(0xFF0F172A),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(Icons.radar_rounded, color: Colors.white, size: 18),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Live Team Dispatch',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF0F172A),
                        letterSpacing: -0.3,
                      ),
                    ),
                    Text(
                      _loading
                          ? 'Syncing staff locations...'
                          : '$liveCount live GPS • $onShiftCount on shift • ${_team.length} staff',
                      style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B), fontWeight: FontWeight.w500),
                    ),
                  ],
                ),
              ),
              IconButton(
                onPressed: _load,
                tooltip: 'Refresh live team',
                icon: const Icon(Icons.refresh_rounded, size: 20, color: Color(0xFF334155)),
              ),
            ],
          ),
          const SizedBox(height: 12),

          if (_loading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 16),
              child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
            )
          else if (_team.isEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(14),
              ),
              child: const Text(
                'No active Sales, Delivery, or Warehouse staff found on server.',
                style: TextStyle(fontSize: 12.5, color: Color(0xFF64748B)),
              ),
            )
          else
            Column(
              children: _team.map((m) {
                final color = _roleColor(m.shortRole);
                final statusText = m.isLive
                    ? 'LIVE'
                    : m.shiftStatus == 'ON_SHIFT'
                        ? 'ON SHIFT'
                        : 'OFFLINE';
                final statusBg = m.isLive
                    ? const Color(0xFFDCFCE7)
                    : m.shiftStatus == 'ON_SHIFT'
                        ? const Color(0xFFFEF3C7)
                        : const Color(0xFFF1F5F9);
                final statusFg = m.isLive
                    ? const Color(0xFF166534)
                    : m.shiftStatus == 'ON_SHIFT'
                        ? const Color(0xFF92400E)
                        : const Color(0xFF475569);

                final locLabel = m.hasLocation
                    ? '${m.latitude!.toStringAsFixed(4)}, ${m.longitude!.toStringAsFixed(4)}'
                    : 'Waiting for GPS';

                return Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 38,
                        height: 38,
                        decoration: BoxDecoration(
                          color: color.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Icon(_roleIcon(m.shortRole), color: color, size: 20),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    m.fullName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w700,
                                      color: Color(0xFF0F172A),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: color.withValues(alpha: 0.1),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    m.shortRole,
                                    style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: color),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 3),
                            Row(
                              children: [
                                Icon(
                                  m.hasLocation ? Icons.location_on_rounded : Icons.location_off_outlined,
                                  size: 13,
                                  color: m.hasLocation ? const Color(0xFF059669) : const Color(0xFF94A3B8),
                                ),
                                const SizedBox(width: 4),
                                Expanded(
                                  child: Text(
                                    locLabel,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: statusBg,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          statusText,
                          style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: statusFg, letterSpacing: 0.3),
                        ),
                      ),
                    ],
                  ),
                );
              }).toList(),
            ),
        ],
      ),
    );
  }
}
