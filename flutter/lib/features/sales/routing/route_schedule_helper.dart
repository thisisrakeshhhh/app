import 'dart:convert';
import 'package:http/http.dart' as http;
import '../../../models/models.dart';

/// Canonical weekday codes ordered Monday..Sunday.
const List<String> kRouteWeekDays = ['MON', 'TUE', 'WED', 'THU', 'FRI', 'SAT', 'SUN'];

/// Returns current weekday code ('MON'..'SUN') in Asia/Kolkata (IST, UTC+05:30).
String currentIstWeekdayCode([DateTime? now]) {
  final utc = (now ?? DateTime.now()).toUtc();
  final ist = utc.add(const Duration(hours: 5, minutes: 30));
  return kRouteWeekDays[(ist.weekday - 1).clamp(0, 6)];
}

/// Snapshot of active, published assigned routes' weekly schedules for a salesperson.
class AssignedScheduleSnapshot {
  final Map<String, Set<String>> retailerDays;
  final Map<String, int> retailerOrder;
  final Set<String> assignedRetailerIds;
  final int activeRouteCount;

  const AssignedScheduleSnapshot({
    required this.retailerDays,
    required this.retailerOrder,
    required this.assignedRetailerIds,
    required this.activeRouteCount,
  });

  /// Returns true when the given route status should be visible to a salesperson.
  static bool isActiveRouteStatus(Object? status) {
    final st = (status ?? '').toString().toUpperCase();
    return st != 'CANCELLED' && st != 'ARCHIVED' && st != 'DRAFT';
  }

  /// Filters and orders [allShops] by [selectedDay] ('ALL' or 'MON'..'SUN')
  /// strictly inside active assigned routes and preserving saved stop sequence.
  List<RetailerShop> filterAndOrderShops(List<RetailerShop> allShops, String selectedDay) {
    final filtered = allShops.where((shop) {
      if (!assignedRetailerIds.contains(shop.id)) return false;
      if (selectedDay == 'ALL') return true;
      return retailerDays[shop.id]?.contains(selectedDay) ?? false;
    }).toList();
    filtered.sort((a, b) => (retailerOrder[a.id] ?? 999999).compareTo(retailerOrder[b.id] ?? 999999));
    return filtered;
  }
}

/// Fetches active published routes and their weekly visit schedules for the authenticated user.
Future<AssignedScheduleSnapshot> fetchActiveAssignedSchedules({
  required String baseUrl,
  required String accessToken,
  http.Client? client,
}) async {
  final httpClient = client ?? http.Client();
  final ownsClient = client == null;
  try {
    final headers = {'Content-Type': 'application/json', 'Authorization': 'Bearer $accessToken'};
    final rRes = await httpClient.get(Uri.parse('$baseUrl/planned-routes'), headers: headers);
    if (rRes.statusCode != 200) {
      throw Exception('Could not load assigned routes (HTTP ${rRes.statusCode})');
    }
    final raw = jsonDecode(rRes.body);
    final list = (raw is Map ? raw['routes'] : raw) as List? ?? const [];
    final activeRoutes = list
        .whereType<Map<String, dynamic>>()
        .where((r) => AssignedScheduleSnapshot.isActiveRouteStatus(r['status']))
        .toList();

    final retailerDays = <String, Set<String>>{};
    final retailerOrder = <String, int>{};
    final assignedRetailerIds = <String>{};
    int seq = 0;

    for (final route in activeRoutes) {
      final rid = (route['id'] ?? '').toString();
      if (rid.isEmpty) continue;

      final dRes = await httpClient.get(Uri.parse('$baseUrl/planned-routes/$rid'), headers: headers);
      if (dRes.statusCode == 200) {
        final dRaw = jsonDecode(dRes.body);
        final stops = ((dRaw is Map ? dRaw['stops'] : null) as List?) ?? const [];
        for (final stop in stops.whereType<Map<String, dynamic>>()) {
          final retId = (stop['retailer_id'] ?? stop['retailerId'] ?? '').toString();
          if (retId.isEmpty) continue;
          assignedRetailerIds.add(retId);
          retailerOrder.putIfAbsent(retId, () => seq++);
        }
      }

      final sRes = await httpClient.get(Uri.parse('$baseUrl/planned-routes/$rid/schedules'), headers: headers);
      if (sRes.statusCode == 200) {
        final sRaw = jsonDecode(sRes.body);
        final byRet = sRaw is Map ? sRaw['schedulesByRetailer'] : null;
        if (byRet is Map) {
          byRet.forEach((k, v) {
            final List? rawDays = v is List ? v : (v is Map && v['days'] is List ? v['days'] as List : null);
            if (rawDays != null) {
              final days = rawDays
                  .map((e) => e is Map ? (e['dayOfWeek'] ?? e['day_of_week'] ?? '').toString() : e.toString())
                  .map((d) => d.toUpperCase())
                  .where(kRouteWeekDays.contains)
                  .toSet();
              if (days.isNotEmpty) {
                retailerDays.putIfAbsent(k.toString(), () => <String>{}).addAll(days);
                assignedRetailerIds.add(k.toString());
              }
            }
          });
        }
      }
    }

    return AssignedScheduleSnapshot(
      retailerDays: retailerDays,
      retailerOrder: retailerOrder,
      assignedRetailerIds: assignedRetailerIds,
      activeRouteCount: activeRoutes.length,
    );
  } finally {
    if (ownsClient) httpClient.close();
  }
}
