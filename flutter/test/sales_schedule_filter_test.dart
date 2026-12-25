import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lala_distributor/features/sales/routing/route_schedule_helper.dart';
import 'package:lala_distributor/models/models.dart';

RetailerShop _shop(String id, String name) => RetailerShop(
      id: id,
      name: name,
      ownerName: 'Owner',
      phone: '9999900000',
      area: 'Kurali',
      address: 'Main Market',
      creditLimitPaise: 0,
      outstandingPaise: 0,
    );

void main() {
  test('currentIstWeekdayCode uses Asia/Kolkata UTC+05:30 offset', () {
    // 2026-12-27 20:00 UTC is Monday 2026-12-28 01:30 IST
    final utcSundayLate = DateTime.utc(2026, 12, 27, 20, 0);
    expect(currentIstWeekdayCode(utcSundayLate), 'MON');

    // 2026-12-25 10:00 UTC is Friday 2026-12-25 15:30 IST
    final utcFriday = DateTime.utc(2026, 12, 25, 10, 0);
    expect(currentIstWeekdayCode(utcFriday), 'FRI');
  });

  test('isActiveRouteStatus excludes CANCELLED, ARCHIVED, DRAFT', () {
    expect(AssignedScheduleSnapshot.isActiveRouteStatus('PUBLISHED'), isTrue);
    expect(AssignedScheduleSnapshot.isActiveRouteStatus('ACTIVE'), isTrue);
    expect(AssignedScheduleSnapshot.isActiveRouteStatus('CANCELLED'), isFalse);
    expect(AssignedScheduleSnapshot.isActiveRouteStatus('ARCHIVED'), isFalse);
    expect(AssignedScheduleSnapshot.isActiveRouteStatus('DRAFT'), isFalse);
  });

  test('filterAndOrderShops supports multi-day, saved sequence, isolation & empty day', () {
    final shops = [
      _shop('s1', 'Shop 1'),
      _shop('s2', 'Shop 2'),
      _shop('s3', 'Shop 3'),
      _shop('other', 'Other Salesperson Shop'),
    ];
    final snap = AssignedScheduleSnapshot(
      retailerDays: {
        's1': {'MON', 'THU'},
        's2': {'MON'},
        's3': {'WED'},
      },
      retailerOrder: {
        's2': 0,
        's1': 1,
        's3': 2,
      },
      assignedRetailerIds: {'s1', 's2', 's3'},
      activeRouteCount: 1,
    );

    final mon = snap.filterAndOrderShops(shops, 'MON');
    expect(mon.map((s) => s.id).toList(), ['s2', 's1']); // saved stop sequence!

    final thu = snap.filterAndOrderShops(shops, 'THU');
    expect(thu.map((s) => s.id).toList(), ['s1']); // multi-day shop included!

    final sun = snap.filterAndOrderShops(shops, 'SUN');
    expect(sun, isEmpty); // empty state!

    final all = snap.filterAndOrderShops(shops, 'ALL');
    expect(all.map((s) => s.id).toList(), ['s2', 's1', 's3']); // 'other' excluded!
  });

  test('fetchActiveAssignedSchedules parses live Map schedulesByRetailer shape (RM-BUG-08)', () async {
    final mockClient = MockClient((req) async {
      final path = req.url.path;
      if (path == '/planned-routes') {
        return http.Response(
          jsonEncode({
            'routes': [
              {'id': 'r_active', 'name': 'Friday Live Beat', 'status': 'PUBLISHED'},
              {'id': 'r_arch', 'name': 'Archived Beat', 'status': 'CANCELLED'},
            ],
          }),
          200,
        );
      }
      if (path == '/planned-routes/r_active') {
        return http.Response(
          jsonEncode({
            'stops': [
              {'retailer_id': 'ret_1', 'retailer_name': 'Shop 1'},
              {'retailer_id': 'ret_2', 'retailer_name': 'Shop 2'},
              {'retailer_id': 'ret_3', 'retailer_name': 'Shop 3'},
            ],
          }),
          200,
        );
      }
      if (path == '/planned-routes/r_active/schedules') {
        // Exact live staging shape returned by routeflow-api-staging
        return http.Response(
          jsonEncode({
            'schedulesByRetailer': {
              'ret_1': {'days': ['FRI', 'MON'], 'frequency': 'WEEKLY'},
              'ret_2': {'days': ['FRI'], 'frequency': 'WEEKLY'},
              'ret_3': {'days': ['WED'], 'frequency': 'WEEKLY'},
            },
          }),
          200,
        );
      }
      return http.Response('Not Found', 404);
    });

    final snap = await fetchActiveAssignedSchedules(
      baseUrl: 'https://example.test',
      accessToken: 'fake-test-token',
      client: mockClient,
    );

    expect(snap.activeRouteCount, 1); // r_arch excluded
    final shops = [_shop('ret_1', 'Shop 1'), _shop('ret_2', 'Shop 2'), _shop('ret_3', 'Shop 3')];
    expect(snap.filterAndOrderShops(shops, 'FRI').map((s) => s.id).toList(), ['ret_1', 'ret_2']);
    expect(snap.filterAndOrderShops(shops, 'MON').map((s) => s.id).toList(), ['ret_1']);
    expect(snap.filterAndOrderShops(shops, 'WED').map((s) => s.id).toList(), ['ret_3']);
    expect(snap.filterAndOrderShops(shops, 'SUN'), isEmpty);
  });
}
