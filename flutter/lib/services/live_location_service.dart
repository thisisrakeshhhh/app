import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../features/sales/routing/device_location_helper.dart';

/// Server-reported status for a Sales, Delivery, or Warehouse employee
/// from `GET /team/status`.
class TeamStaffStatus {
  final String id;
  final String fullName;
  final String role;
  final String shiftStatus;
  final double? latitude;
  final double? longitude;
  final double? accuracy;
  final int? locationTimestampMs;
  final bool isStale;
  final int completedStops;
  final int totalStops;
  final int? lastSyncTimeMs;

  const TeamStaffStatus({
    required this.id,
    required this.fullName,
    required this.role,
    required this.shiftStatus,
    this.latitude,
    this.longitude,
    this.accuracy,
    this.locationTimestampMs,
    this.isStale = true,
    this.completedStops = 0,
    this.totalStops = 0,
    this.lastSyncTimeMs,
  });

  bool get hasLocation => latitude != null && longitude != null;
  bool get isLive => shiftStatus == 'ON_SHIFT' && hasLocation && !isStale;

  String get shortRole {
    switch (role.toUpperCase()) {
      case 'SALES':
      case 'SALESPERSON':
      case 'SALES_REP':
        return 'Sales';
      case 'DELIVERY':
      case 'DELIVERY_EXECUTIVE':
      case 'DRIVER':
        return 'Delivery';
      case 'WAREHOUSE':
      case 'INVENTORY':
      case 'WAREHOUSE_MANAGER':
        return 'Warehouse';
      default:
        return role;
    }
  }

  factory TeamStaffStatus.fromJson(Map<String, dynamic> j) {
    final loc = j['lastLocation'] as Map<String, dynamic>?;
    return TeamStaffStatus(
      id: (j['id'] ?? '').toString(),
      fullName: (j['fullName'] ?? 'Staff').toString(),
      role: (j['role'] ?? '').toString(),
      shiftStatus: (j['shiftStatus'] ?? 'OFF_SHIFT').toString(),
      latitude: (loc?['latitude'] as num?)?.toDouble(),
      longitude: (loc?['longitude'] as num?)?.toDouble(),
      accuracy: (loc?['accuracy'] as num?)?.toDouble(),
      locationTimestampMs: (loc?['timestamp'] as num?)?.toInt(),
      isStale: loc == null ? true : (loc['isStale'] == true),
      completedStops: (j['completedStops'] as num?)?.toInt() ?? 0,
      totalStops: (j['totalStops'] as num?)?.toInt() ?? 0,
      lastSyncTimeMs: (j['lastSyncTime'] as num?)?.toInt(),
    );
  }
}

/// Real-time staff location tracking backed by existing server endpoints:
/// - `GET /shifts/current`, `POST /shifts/start`, `POST /shifts/locations`
/// - `GET /team/status` (Owner / Admin)
///
/// Fails silently when offline or when Android Location Services is OFF
/// so it never crashes or blocks the user.
class LiveLocationService {
  static final LiveLocationService instance = LiveLocationService._();
  LiveLocationService._();

  Timer? _heartbeatTimer;
  String? _activeShiftId;
  String? _activeUserId;
  bool _sending = false;

  static bool isTrackedRole(String? role) {
    final r = (role ?? '').trim().toUpperCase();
    return const {
      'SALES',
      'SALESPERSON',
      'SALES_REP',
      'DELIVERY',
      'DELIVERY_EXECUTIVE',
      'DRIVER',
      'WAREHOUSE',
      'INVENTORY',
      'WAREHOUSE_MANAGER',
    }.contains(r);
  }

  /// Starts periodic location heartbeats for Sales, Delivery, and Warehouse.
  void startTracking({
    required String baseUrl,
    required Future<String?> Function() tokenProvider,
    required String? userId,
    required String? role,
  }) {
    if (!isTrackedRole(role) || userId == null || userId.isEmpty) {
      stopTracking();
      return;
    }
    if (_activeUserId == userId && _heartbeatTimer != null) return;
    stopTracking();
    _activeUserId = userId;

    // Send first point promptly after login (non-blocking)
    unawaited(_sendHeartbeat(baseUrl: baseUrl, tokenProvider: tokenProvider));
    _heartbeatTimer = Timer.periodic(
      const Duration(seconds: 60),
      (_) => unawaited(_sendHeartbeat(baseUrl: baseUrl, tokenProvider: tokenProvider)),
    );
  }

  void stopTracking() {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
    _activeShiftId = null;
    _activeUserId = null;
  }

  Future<void> _sendHeartbeat({
    required String baseUrl,
    required Future<String?> Function() tokenProvider,
  }) async {
    if (_sending) return;
    final token = await tokenProvider();
    if (token == null || token.isEmpty) return;

    _sending = true;
    final client = http.Client();
    try {
      // Never prompt aggressively during background heartbeat
      final posRes = await DeviceLocationHelper.fetchCurrentPosition(
        allowPrompt: false,
        preferFresh: true,
      );
      final pos = posRes.position;
      if (!posRes.isOk || pos == null) return;

      final headers = {
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $token',
      };

      // 1. Ensure an active shift exists on the server
      if (_activeShiftId == null) {
        final curRes = await client
            .get(Uri.parse('$baseUrl/shifts/current'), headers: headers)
            .timeout(const Duration(seconds: 10));
        if (curRes.statusCode == 200) {
          final data = jsonDecode(curRes.body) as Map<String, dynamic>;
          final shift = data['shift'] as Map<String, dynamic>?;
          if (shift != null && shift['id'] != null) {
            _activeShiftId = shift['id'].toString();
          }
        }
      }

      if (_activeShiftId == null) {
        final nowMs = DateTime.now().millisecondsSinceEpoch;
        final newShiftId = 'shf_${_activeUserId}_$nowMs';
        final startRes = await client
            .post(
              Uri.parse('$baseUrl/shifts/start'),
              headers: headers,
              body: jsonEncode({
                'shiftId': newShiftId,
                'idempotencyKey': 'idem_start_$newShiftId',
                'startTime': nowMs,
                'latitude': pos.latitude,
                'longitude': pos.longitude,
              }),
            )
            .timeout(const Duration(seconds: 10));
        if (startRes.statusCode == 200 || startRes.statusCode == 201) {
          _activeShiftId = newShiftId;
        } else {
          return;
        }
      }

      // 2. Post live GPS point
      final ts = DateTime.now().millisecondsSinceEpoch;
      final ptId = 'loc_${_activeUserId}_$ts';
      await client
          .post(
            Uri.parse('$baseUrl/shifts/locations'),
            headers: headers,
            body: jsonEncode({
              'shiftId': _activeShiftId,
              'points': [
                {
                  'id': ptId,
                  'latitude': pos.latitude,
                  'longitude': pos.longitude,
                  'accuracy': pos.accuracy >= 0 ? pos.accuracy : 15.0,
                  'timestamp': ts,
                }
              ],
            }),
          )
          .timeout(const Duration(seconds: 10));
    } catch (e) {
      debugPrint('LiveLocation heartbeat skipped: $e');
    } finally {
      client.close();
      _sending = false;
    }
  }

  /// Fetches live team status for Owner / Admin from `GET /team/status`.
  static Future<List<TeamStaffStatus>> fetchTeamStatus({
    required String baseUrl,
    required String? token,
    http.Client? client,
  }) async {
    if (token == null || token.isEmpty) return const [];
    final own = client == null ? http.Client() : null;
    try {
      final res = await (client ?? own!)
          .get(
            Uri.parse('$baseUrl/team/status'),
            headers: {'Authorization': 'Bearer $token'},
          )
          .timeout(const Duration(seconds: 12));
      if (res.statusCode != 200) return const [];
      final raw = jsonDecode(res.body);
      if (raw is! List) return const [];
      return raw
          .whereType<Map<String, dynamic>>()
          .map(TeamStaffStatus.fromJson)
          .toList();
    } catch (e) {
      debugPrint('fetchTeamStatus error: $e');
      return const [];
    } finally {
      own?.close();
    }
  }
}
