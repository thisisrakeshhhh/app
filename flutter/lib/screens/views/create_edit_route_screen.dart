import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:http/http.dart' as http;
import '../../models/models.dart';
import '../../services/api_service.dart';
import '../../services/auth_service.dart';
import '../../theme/airbnb_theme.dart';
import 'add_shop_sheet.dart';
import 'map_pin_picker_dialog.dart';

/// Lightweight salesperson entry returned by GET /employees (filtered to SALES role).
class RouteSalespersonOption {
  final String id;
  final String fullName;
  final String username;
  final bool isActive;
  final List<String> assignedBeats;

  const RouteSalespersonOption({
    required this.id,
    required this.fullName,
    required this.username,
    required this.isActive,
    this.assignedBeats = const [],
  });

  factory RouteSalespersonOption.fromJson(Map<String, dynamic> j) => RouteSalespersonOption(
        id: (j['id'] ?? '').toString(),
        fullName: (j['fullName'] ?? j['full_name'] ?? j['username'] ?? '').toString(),
        username: (j['username'] ?? '').toString(),
        isActive: j['isActive'] == true || j['is_active'] == 1,
        assignedBeats: ((j['assignedBeats'] as List?) ?? const []).map((e) => e.toString()).toList(),
      );
}

/// Complete Routidrow Route Creation / Editing screen featuring:
/// - Route name, optional description/area, route date, salesperson assignment
/// - Two synchronized shop selection modes: Map Mode (Visual) & List Mode (Traditional)
/// - Shared ordered selection state across mode switches
/// - Drag-and-drop & move up/down Stop Sequence editor
/// - Real backend integration (/employees, /retailers, /planned-routes, /reassign, /reorder-stops, /publish)
class CreateEditRouteScreen extends StatefulWidget {
  final ApiService api;
  final AuthService? authService;
  final Map<String, dynamic>? existingRoute;
  final List<String>? initialStopRetailerIds;
  final bool initialMapMode;
  final bool publishOnSave;

  const CreateEditRouteScreen({
    super.key,
    required this.api,
    this.authService,
    this.existingRoute,
    this.initialStopRetailerIds,
    this.initialMapMode = false,
    this.publishOnSave = true,
  });

  @override
  State<CreateEditRouteScreen> createState() => _CreateEditRouteScreenState();
}

class _CreateEditRouteScreenState extends State<CreateEditRouteScreen> {
  final _nameCtrl = TextEditingController();
  final _descCtrl = TextEditingController();
  final _searchCtrl = TextEditingController();
  final _salesSearchCtrl = TextEditingController();

  late DateTime _routeDate;
  int _activeTab = 0; // 0 = List Mode, 1 = Map Mode, 2 = Sequence
  bool _loading = true;
  bool _saving = false;
  bool _dirty = false;
  String? _error;
  String? _selectedSalespersonId;
  String _areaFilter = 'All';
  String _assignmentFilter = 'All'; // 'All' | 'Unassigned' | 'Assigned'

  List<RetailerShop> _allShops = [];
  List<RouteSalespersonOption> _salespeople = [];
  final List<String> _selectedShopIds = [];
  final Map<String, String> _shopCurrentRoute = {};
  final Map<String, Set<String>> _shopVisitDays = {};
  bool _schedulesTouched = false;
  static const List<String> _weekDays = ['MON', 'TUE', 'WED', 'THU', 'FRI', 'SAT', 'SUN'];

  bool get _isEdit => widget.existingRoute != null;

  String _formatDate(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  bool _hasValidCoords(RetailerShop s) =>
      s.latitude != null &&
      s.longitude != null &&
      !(s.latitude == 0 && s.longitude == 0) &&
      s.latitude!.abs() <= 90 &&
      s.longitude!.abs() <= 180;

  @override
  void initState() {
    super.initState();
    _activeTab = widget.initialMapMode ? 1 : 0;
    final ex = widget.existingRoute;
    _nameCtrl.text = (ex?['name'] ?? '').toString();
    _descCtrl.text = (ex?['description'] ?? '').toString();
    _selectedSalespersonId = ex?['salesperson_id']?.toString() ?? ex?['salespersonId']?.toString();
    final rawDate = ex?['route_date']?.toString() ?? ex?['routeDate']?.toString();
    _routeDate = (rawDate != null && DateTime.tryParse(rawDate) != null)
        ? DateTime.parse(rawDate)
        : DateTime.now();

    if (widget.initialStopRetailerIds != null) {
      for (final id in widget.initialStopRetailerIds!) {
        if (!_selectedShopIds.contains(id)) _selectedShopIds.add(id);
      }
    }

    _nameCtrl.addListener(() {
      _dirty = true;
      if (_error == 'Please enter a route name.' && _nameCtrl.text.trim().isNotEmpty && mounted) {
        setState(() => _error = null);
      }
    });
    _descCtrl.addListener(() => _dirty = true);
    _loadServerData();
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _descCtrl.dispose();
    _searchCtrl.dispose();
    _salesSearchCtrl.dispose();
    super.dispose();
  }

  Future<Map<String, String>> _authHeaders() async {
    String? token;
    try {
      token = await widget.authService?.getValidAccessToken();
    } catch (_) {}
    return {
      'Content-Type': 'application/json',
      if (token != null && token.isNotEmpty) 'Authorization': 'Bearer $token',
    };
  }

  Uri _uri(String path) => Uri.parse('${widget.api.cloudflareUrl}$path');

  Future<void> _loadServerData() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    // Always seed from current in-memory synced shops as baseline so offline/test widgets work seamlessly
    final localShops = List<RetailerShop>.from(widget.api.retailers);
    final routeMap = <String, String>{};
    for (final s in localShops) {
      if (s.routeId != null && s.routeId!.isNotEmpty) {
        routeMap[s.id] = s.routeId!;
      }
    }

    List<RouteSalespersonOption> loadedSales = [];
    String? loadErr;

    try {
      final headers = await _authHeaders();
      final hasToken = headers.containsKey('Authorization');
      if (hasToken) {
        // 1. Load real employees (SALES role, active, current organization)
        final empRes = await http.get(_uri('/employees'), headers: headers);
        if (empRes.statusCode == 200) {
          final raw = jsonDecode(empRes.body);
          final list = raw is List ? raw : ((raw as Map)['employees'] as List? ?? const []);
          loadedSales = list
              .whereType<Map<String, dynamic>>()
              .where((e) {
                final r = (e['role'] ?? '').toString().toUpperCase();
                final active = e['isActive'] == true || e['is_active'] == 1;
                return active && (r == 'SALES' || r == 'SALESPERSON' || r == 'SALES_REP' || r == 'SALES_EXECUTIVE');
              })
              .map(RouteSalespersonOption.fromJson)
              .toList();
        } else if (empRes.statusCode == 401) {
          loadErr = 'Demo/offline session active. Sign in with a real server account to load salespeople & save routes online.';
        } else {
          loadErr = 'Could not load salespeople (HTTP ${empRes.statusCode})';
        }

        // 2. Load real retailers if local list is empty
        final retRes = await http.get(_uri('/retailers'), headers: headers);
        if (retRes.statusCode == 200) {
          final raw = jsonDecode(retRes.body);
          final list = raw is List ? raw : ((raw as Map)['retailers'] as List? ?? const []);
          if (list.isNotEmpty) {
            final serverShops = list.whereType<Map<String, dynamic>>().map((r) {
              return RetailerShop(
                id: (r['id'] ?? '').toString(),
                name: (r['name'] ?? '').toString(),
                ownerName: (r['ownerName'] ?? r['owner_name'] ?? '').toString(),
                phone: (r['contactNumber'] ?? r['contact_number'] ?? r['phone'] ?? '').toString(),
                area: (r['beatId'] ?? r['beat_id'] ?? r['area'] ?? '').toString(),
                address: (r['address'] ?? '').toString(),
                latitude: (r['latitude'] as num?)?.toDouble(),
                longitude: (r['longitude'] as num?)?.toDouble(),
                routeId: (r['beatId'] ?? r['beat_id'])?.toString(),
                creditLimitPaise: (r['creditLimitPaise'] ?? r['credit_limit_paise'] as num?)?.toInt() ?? 0,
                outstandingPaise: (r['outstandingAmountPaise'] ?? r['outstanding_amount_paise'] as num?)?.toInt() ?? 0,
              );
            }).toList();
            localShops
              ..clear()
              ..addAll(serverShops);
            routeMap.clear();
            for (final s in serverShops) {
              if (s.routeId != null && s.routeId!.isNotEmpty) {
                routeMap[s.id] = s.routeId!;
              }
            }
          }
        }
        // 3. When editing an existing route, load existing weekly visit schedules
        final existingId = widget.existingRoute?['id']?.toString() ?? '';
        if (_isEdit && existingId.isNotEmpty) {
          final schedRes = await http.get(_uri('/planned-routes/$existingId/schedules'), headers: headers);
          if (schedRes.statusCode == 200) {
            final schedRaw = jsonDecode(schedRes.body);
            if (schedRaw is Map && schedRaw['schedulesByRetailer'] is Map) {
              final byRet = schedRaw['schedulesByRetailer'] as Map;
              _shopVisitDays.clear();
              byRet.forEach((k, v) {
                final List? rawDays = v is List ? v : (v is Map && v['days'] is List ? v['days'] as List : null);
                if (rawDays != null) {
                  final days = rawDays
                      .map((e) => e is Map ? (e['dayOfWeek'] ?? e['day_of_week'] ?? '').toString() : e.toString())
                      .where((d) => _weekDays.contains(d.toUpperCase()))
                      .map((d) => d.toUpperCase())
                      .toSet();
                  if (days.isNotEmpty) {
                    _shopVisitDays[k.toString()] = days;
                  }
                }
              });
            }
          }
        }
      }
    } catch (e) {
      loadErr = 'Offline or unreachable server: $e';
    }

    if (!mounted) return;
    setState(() {
      _allShops = localShops;
      _salespeople = loadedSales;
      _shopCurrentRoute
        ..clear()
        ..addAll(routeMap);
      if (_selectedSalespersonId == null && loadedSales.isNotEmpty) {
        _selectedSalespersonId = loadedSales.first.id;
      }
      _error = loadErr;
      _loading = false;
    });
  }

  String _normPhone10(String raw) {
    final digits = raw.replaceAll(RegExp(r'\D'), '');
    if (digits.length >= 10) return digits.substring(digits.length - 10);
    return digits;
  }

  /// Resolves provisional local retailer IDs (e.g. from offline/outbox creation)
  /// to their actual server retailer IDs via GET /retailers without creating duplicates.
  Future<Map<String, String>> _resolveServerRetailerIds(
    List<String> selectedIds,
    Map<String, String> headers,
  ) async {
    Future<List<Map<String, dynamic>>> fetchServerRetailers() async {
      final res = await http.get(_uri('/retailers'), headers: headers).timeout(const Duration(seconds: 15));
      if (res.statusCode != 200) return const [];
      final raw = jsonDecode(res.body);
      final list = raw is List ? raw : ((raw as Map)['retailers'] as List? ?? const []);
      return list.whereType<Map<String, dynamic>>().toList();
    }

    var serverList = await fetchServerRetailers();
    final serverIds = serverList.map((r) => (r['id'] ?? '').toString()).toSet();
    final unresolved = selectedIds.where((id) => !serverIds.contains(id)).toList();
    if (unresolved.isNotEmpty) {
      // Trigger outbox sync and retry fetch once before failing honestly
      widget.api.onOutboxMutationEnqueued?.call();
      await Future.delayed(const Duration(milliseconds: 2500));
      serverList = await fetchServerRetailers();
    }

    final byId = <String, Map<String, dynamic>>{};
    final byPhone = <String, String>{};
    final byName = <String, String>{};
    for (final r in serverList) {
      final sid = (r['id'] ?? '').toString();
      if (sid.isEmpty) continue;
      byId[sid] = r;
      final ph = _normPhone10((r['contactNumber'] ?? r['contact_number'] ?? r['phone'] ?? '').toString());
      if (ph.length == 10) byPhone.putIfAbsent(ph, () => sid);
      final nm = (r['name'] ?? '').toString().trim().toLowerCase();
      if (nm.isNotEmpty) byName.putIfAbsent(nm, () => sid);
    }

    final resolved = <String, String>{};
    for (final id in selectedIds) {
      if (byId.containsKey(id)) {
        resolved[id] = id;
        continue;
      }
      final local = _shopById(id);
      if (local != null) {
        final ph = _normPhone10(local.phone);
        final matchByPhone = ph.length == 10 ? byPhone[ph] : null;
        final matchByName = byName[local.name.trim().toLowerCase()];
        final sid = matchByPhone ?? matchByName;
        if (sid != null && sid.isNotEmpty) {
          resolved[id] = sid;
          continue;
        }
        throw Exception('Shop "${local.name}" has not synced to the server yet. Please wait for sync or check your internet and try again.');
      }
      throw Exception('Retailer $id has not synced to the server yet. Please refresh and try again.');
    }
    return resolved;
  }

  Future<void> _openAddNewShopToRoute() async {
    final created = await AddShopSheet.show(
      context,
      api: widget.api,
      defaultRouteId: widget.existingRoute?['id']?.toString(),
    );
    if (created == null || !mounted) return;

    // Best-effort resolve to server ID immediately so Set Location & Save use the real ID
    RetailerShop effectiveShop = created;
    try {
      final headers = await _authHeaders();
      if (headers.containsKey('Authorization')) {
        widget.api.onOutboxMutationEnqueued?.call();
        await Future.delayed(const Duration(milliseconds: 1800));
        final res = await http.get(_uri('/retailers'), headers: headers).timeout(const Duration(seconds: 12));
        if (res.statusCode == 200) {
          final raw = jsonDecode(res.body);
          final list = raw is List ? raw : ((raw as Map)['retailers'] as List? ?? const []);
          final targetPh = _normPhone10(created.phone);
          final targetNm = created.name.trim().toLowerCase();
          for (final item in list.whereType<Map<String, dynamic>>()) {
            final sid = (item['id'] ?? '').toString();
            final ph = _normPhone10((item['contactNumber'] ?? item['contact_number'] ?? item['phone'] ?? '').toString());
            final nm = (item['name'] ?? '').toString().trim().toLowerCase();
            if (sid == created.id || (targetPh.length == 10 && ph == targetPh) || (targetNm.isNotEmpty && nm == targetNm)) {
              effectiveShop = RetailerShop(
                id: sid,
                name: (item['name'] ?? created.name).toString(),
                ownerName: (item['ownerName'] ?? item['owner_name'] ?? created.ownerName).toString(),
                phone: (item['contactNumber'] ?? item['contact_number'] ?? created.phone).toString(),
                area: (item['beatId'] ?? item['beat_id'] ?? created.area).toString(),
                address: (item['address'] ?? created.address).toString(),
                routeId: (item['beatId'] ?? item['beat_id'] ?? created.routeId)?.toString(),
                latitude: (item['latitude'] as num?)?.toDouble(),
                longitude: (item['longitude'] as num?)?.toDouble(),
                creditLimitPaise: (item['creditLimitPaise'] ?? item['credit_limit_paise'] as num?)?.toInt() ?? 0,
                outstandingPaise: (item['outstandingAmountPaise'] ?? item['outstanding_amount_paise'] as num?)?.toInt() ?? 0,
              );
              break;
            }
          }
        }
      }
    } catch (_) {
      // Offline: keep local provisional shop; _saveRoute will sync/block honestly
    }

    if (!mounted) return;
    setState(() {
      _dirty = true;
      if (!_allShops.any((s) => s.id == effectiveShop.id)) {
        _allShops.insert(0, effectiveShop);
      }
      if (!_selectedShopIds.contains(effectiveShop.id)) {
        _selectedShopIds.add(effectiveShop.id);
      }
      if (effectiveShop.routeId != null && effectiveShop.routeId!.isNotEmpty) {
        _shopCurrentRoute[effectiveShop.id] = effectiveShop.routeId!;
      }
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('"${effectiveShop.name}" added to route as Stop #${_selectedShopIds.indexOf(effectiveShop.id) + 1}'),
        backgroundColor: const Color(0xFF059669),
      ),
    );
  }

  void _toggleShop(String shopId) {
    setState(() {
      _dirty = true;
      if (_selectedShopIds.contains(shopId)) {
        _selectedShopIds.remove(shopId);
        if (_shopVisitDays.remove(shopId)?.isNotEmpty == true) {
          _schedulesTouched = true;
        }
      } else {
        _selectedShopIds.add(shopId);
      }
    });
  }

  void _moveShop(int oldIndex, int newIndex) {
    setState(() {
      _dirty = true;
      if (newIndex > oldIndex) newIndex -= 1;
      final item = _selectedShopIds.removeAt(oldIndex);
      _selectedShopIds.insert(newIndex, item);
    });
  }

  RetailerShop? _shopById(String id) {
    for (final s in _allShops) {
      if (s.id == id) return s;
    }
    return null;
  }

  List<String> get _areas {
    final set = <String>{'All'};
    for (final s in _allShops) {
      if (s.area.trim().isNotEmpty) set.add(s.area.trim());
    }
    return set.toList();
  }

  List<RetailerShop> get _filteredShops {
    final q = _searchCtrl.text.trim().toLowerCase();
    return _allShops.where((s) {
      if (_areaFilter != 'All' && s.area.trim() != _areaFilter) return false;
      final assigned = _shopCurrentRoute.containsKey(s.id);
      if (_assignmentFilter == 'Assigned' && !assigned) return false;
      if (_assignmentFilter == 'Unassigned' && assigned) return false;
      if (q.isNotEmpty) {
        final match = s.name.toLowerCase().contains(q) ||
            s.phone.toLowerCase().contains(q) ||
            s.area.toLowerCase().contains(q) ||
            s.address.toLowerCase().contains(q);
        if (!match) return false;
      }
      return true;
    }).toList();
  }

  Future<bool> _confirmDiscard() async {
    if (!_dirty || _saving) return true;
    final res = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Discard unsaved route?'),
        content: const Text('You have unsaved changes to this route and selected shops.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Keep Editing')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Discard', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
    return res == true;
  }

  Future<void> _saveRoute() async {
    if (_saving) return; // Prevent double-tap duplicate submission
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Please enter a route name.');
      return;
    }
    if (_selectedSalespersonId == null || _selectedSalespersonId!.isEmpty) {
      setState(() => _error = 'Please select an active salesperson to assign this route.');
      return;
    }
    if (_selectedShopIds.isEmpty) {
      setState(() => _error = 'Please select at least 1 shop for this route.');
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });

    try {
      final headers = await _authHeaders();
      if (!headers.containsKey('Authorization')) {
        throw Exception('Please sign in to save this route to the server.');
      }

      // Resolve any provisional local shop IDs to their real server IDs before saving the route
      final idMap = await _resolveServerRetailerIds(_selectedShopIds, headers);
      if (mounted) {
        setState(() {
          for (int i = 0; i < _selectedShopIds.length; i++) {
            final oldId = _selectedShopIds[i];
            final newId = idMap[oldId] ?? oldId;
            if (newId != oldId) {
              _selectedShopIds[i] = newId;
              final shopIdx = _allShops.indexWhere((s) => s.id == oldId);
              if (shopIdx != -1) {
                final s = _allShops[shopIdx];
                _allShops[shopIdx] = RetailerShop(
                  id: newId,
                  name: s.name,
                  ownerName: s.ownerName,
                  phone: s.phone,
                  area: s.area,
                  address: s.address,
                  routeId: s.routeId,
                  latitude: s.latitude,
                  longitude: s.longitude,
                  creditLimitPaise: s.creditLimitPaise,
                  outstandingPaise: s.outstandingPaise,
                  visitedToday: s.visitedToday,
                );
              }
            }
          }
        });
      }

      final stops = <Map<String, dynamic>>[];
      for (int i = 0; i < _selectedShopIds.length; i++) {
        final origId = _selectedShopIds[i];
        stops.add({
          'retailerId': idMap[origId] ?? origId,
          'stopSequence': i + 1,
        });
      }

      final dateStr = _formatDate(_routeDate);
      String routeId;

      if (_isEdit) {
        routeId = widget.existingRoute!['id'].toString();
        final updRes = await http.put(
          _uri('/planned-routes/$routeId'),
          headers: headers,
          body: jsonEncode({
            'name': name,
            'routeDate': dateStr,
            'stops': stops,
          }),
        );
        if (updRes.statusCode != 200) {
          final d = jsonDecode(updRes.body) as Map<String, dynamic>;
          throw Exception(d['error']?.toString() ?? 'Update failed (${updRes.statusCode})');
        }

        // Reassign salesperson if changed
        final prevSalesId = widget.existingRoute!['salesperson_id']?.toString();
        if (prevSalesId != _selectedSalespersonId) {
          final reRes = await http.post(
            _uri('/planned-routes/$routeId/reassign'),
            headers: headers,
            body: jsonEncode({'salespersonId': _selectedSalespersonId}),
          );
          if (reRes.statusCode != 200) {
            final d = jsonDecode(reRes.body) as Map<String, dynamic>;
            throw Exception(d['error']?.toString() ?? 'Reassign failed (${reRes.statusCode})');
          }
        }
      } else {
        final createRes = await http.post(
          _uri('/planned-routes'),
          headers: headers,
          body: jsonEncode({
            'name': name,
            'routeDate': dateStr,
            'salespersonId': _selectedSalespersonId,
            'stops': stops,
          }),
        );
        final createData = jsonDecode(createRes.body) as Map<String, dynamic>;
        if (createRes.statusCode != 200 && createRes.statusCode != 201) {
          throw Exception(createData['error']?.toString() ?? 'Create failed (${createRes.statusCode})');
        }
        routeId = (createData['routeId'] ?? createData['id'] ?? createData['route']?['id'] ?? '').toString();
      }

      if (widget.publishOnSave && routeId.isNotEmpty) {
        final pubRes = await http.post(_uri('/planned-routes/$routeId/publish'), headers: headers);
        if (pubRes.statusCode >= 300) {
          throw Exception('Route saved, but publish failed (HTTP ${pubRes.statusCode}): ${pubRes.body}');
        }
      }

      // Persist weekly visit schedules whenever any days are set OR user modified/cleared them
      if (routeId.isNotEmpty && (_schedulesTouched || _shopVisitDays.values.any((s) => s.isNotEmpty))) {
        final assignments = _selectedShopIds
            .map((id) => {
                  'retailerId': id,
                  'days': (_shopVisitDays[id] ?? const <String>{}).toList(),
                  'frequency': 'WEEKLY',
                })
            .toList();
        final schedRes = await http.put(
          _uri('/planned-routes/$routeId/schedules'),
          headers: headers,
          body: jsonEncode({'assignments': assignments}),
        );
        if (schedRes.statusCode >= 300) {
          throw Exception('Route saved, but weekly visit schedule failed (HTTP ${schedRes.statusCode}): ${schedRes.body}');
        }
      }

      if (!mounted) return;
      _dirty = false;
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceFirst('Exception: ', '');
        _saving = false;
      });
    }
  }

  void _openShopMapSheet(RetailerShop shop) {
    final isSelected = _selectedShopIds.contains(shop.id);
    final seqIdx = _selectedShopIds.indexOf(shop.id);
    final existingRoute = _shopCurrentRoute[shop.id];

    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(shop.name, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                ),
                if (isSelected)
                  Chip(
                    backgroundColor: const Color(0xFFDCFCE7),
                    label: Text('Stop #${seqIdx + 1}', style: const TextStyle(color: Color(0xFF166534), fontWeight: FontWeight.w800)),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            if (shop.address.isNotEmpty) Text(shop.address, style: TextStyle(color: Colors.grey.shade700)),
            if (shop.area.isNotEmpty) Text('Area / Beat: ${shop.area}', style: TextStyle(color: Colors.grey.shade600, fontSize: 12)),
            if (existingRoute != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text('Current assignment: $existingRoute', style: const TextStyle(color: Color(0xFFD97706), fontSize: 12, fontWeight: FontWeight.w600)),
              ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: isSelected ? const Color(0xFFDC2626) : const Color(0xFF059669),
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                icon: Icon(isSelected ? Icons.remove_circle_outline : Icons.add_circle_outline),
                label: Text(
                  isSelected ? 'Remove Shop from Route' : 'Add Shop to Route',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                onPressed: () {
                  _toggleShop(shop.id);
                  Navigator.pop(ctx);
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildListMode() {
    final shops = _filteredShops;
    return Container(
      color: const Color(0xFFF8FAFC),
      child: Column(
        children: [
          Container(
            color: Colors.white,
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
            child: Column(
              children: [
                TextField(
                  controller: _searchCtrl,
                  decoration: InputDecoration(
                    hintText: 'Search shop name, phone, area...',
                    hintStyle: const TextStyle(fontSize: 13, color: Color(0xFF94A3B8)),
                    prefixIcon: const Icon(Icons.search_rounded, size: 20, color: Color(0xFF64748B)),
                    suffixIcon: _searchCtrl.text.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.close_rounded, size: 18),
                            onPressed: () {
                              _searchCtrl.clear();
                              setState(() {});
                            },
                          )
                        : null,
                    filled: true,
                    fillColor: const Color(0xFFF1F5F9),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide.none,
                    ),
                    isDense: true,
                  ),
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  height: 36,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    children: [
                      for (final f in ['All', 'Unassigned', 'Assigned'])
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: ChoiceChip(
                            label: Text(f, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: _assignmentFilter == f ? Colors.white : const Color(0xFF334155))),
                            selected: _assignmentFilter == f,
                            showCheckmark: false,
                            selectedColor: const Color(0xFF0F172A),
                            backgroundColor: const Color(0xFFF1F5F9),
                            side: BorderSide.none,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 0),
                            onSelected: (_) => setState(() => _assignmentFilter = f),
                          ),
                        ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF1F5F9),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: const Color(0xFFE2E8F0)),
                        ),
                        child: DropdownButtonHideUnderline(
                          child: DropdownButton<String>(
                            value: _areas.contains(_areaFilter) ? _areaFilter : 'All',
                            icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 16, color: Color(0xFF475569)),
                            isDense: true,
                            items: _areas
                                .map((a) => DropdownMenuItem(value: a, child: Text(a, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600))))
                                .toList(),
                            onChanged: (v) => setState(() => _areaFilter = v ?? 'All'),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 6),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      TextButton.icon(
                        style: TextButton.styleFrom(
                          foregroundColor: const Color(0xFF0284C7),
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        onPressed: shops.isEmpty
                            ? null
                            : () {
                                setState(() {
                                  _dirty = true;
                                  for (final s in shops) {
                                    if (!_selectedShopIds.contains(s.id)) _selectedShopIds.add(s.id);
                                  }
                                });
                              },
                        icon: const Icon(Icons.done_all_rounded, size: 15),
                        label: Text('Select all (${shops.length})', style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
                      ),
                      if (_selectedShopIds.isNotEmpty)
                        TextButton(
                          style: TextButton.styleFrom(
                            foregroundColor: const Color(0xFFDC2626),
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          onPressed: () => setState(() {
                            _dirty = true;
                            _selectedShopIds.clear();
                          }),
                          child: const Text('Clear', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
                        ),
                      TextButton.icon(
                        style: TextButton.styleFrom(
                          foregroundColor: const Color(0xFF059669),
                          backgroundColor: const Color(0xFFECFDF5),
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                        ),
                        onPressed: _openAddNewShopToRoute,
                        icon: const Icon(Icons.add_business_rounded, size: 14),
                        label: const Text('New Shop', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800)),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1, color: Color(0xFFE2E8F0)),
          Expanded(
            child: shops.isEmpty
                ? const Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.storefront_outlined, size: 42, color: Color(0xFF94A3B8)),
                        SizedBox(height: 8),
                        Text('No shops match your search or filters.', style: TextStyle(color: Color(0xFF475569), fontWeight: FontWeight.w600)),
                      ],
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(12, 10, 12, 16),
                    itemCount: shops.length,
                    itemBuilder: (ctx, i) {
                      final s = shops[i];
                      final selIdx = _selectedShopIds.indexOf(s.id);
                      final isSel = selIdx >= 0;
                      final hasGps = _hasValidCoords(s);
                      final curRoute = _shopCurrentRoute[s.id];

                      return Container(
                        margin: const EdgeInsets.only(bottom: 8),
                        decoration: BoxDecoration(
                          color: isSel ? const Color(0xFFFFF1F2) : Colors.white,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: isSel ? AirbnbTheme.coral.withValues(alpha: 0.45) : const Color(0xFFE2E8F0),
                            width: isSel ? 1.2 : 1,
                          ),
                        ),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(14),
                          onTap: () => _toggleShop(s.id),
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(8, 10, 12, 10),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Checkbox(
                                  value: isSel,
                                  activeColor: AirbnbTheme.coral,
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(5)),
                                  onChanged: (_) => _toggleShop(s.id),
                                ),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          if (isSel)
                                            Container(
                                              margin: const EdgeInsets.only(right: 6),
                                              width: 22,
                                              height: 22,
                                              alignment: Alignment.center,
                                              decoration: const BoxDecoration(
                                                color: AirbnbTheme.coral,
                                                shape: BoxShape.circle,
                                              ),
                                              child: Text(
                                                '${seqNumber(selIdx)}',
                                                style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w800),
                                              ),
                                            ),
                                          Expanded(
                                            child: Text(
                                              s.name,
                                              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14, color: Color(0xFF0F172A)),
                                              maxLines: 2,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ),
                                          if (!hasGps)
                                            Container(
                                              margin: const EdgeInsets.only(left: 6),
                                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                              decoration: BoxDecoration(
                                                color: const Color(0xFFFEF3C7),
                                                borderRadius: BorderRadius.circular(6),
                                              ),
                                              child: const Text(
                                                'No GPS',
                                                style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: Color(0xFF92400E)),
                                              ),
                                            ),
                                        ],
                                      ),
                                      if (s.address.isNotEmpty || s.area.isNotEmpty)
                                        Padding(
                                          padding: const EdgeInsets.only(top: 3),
                                          child: Text(
                                            [s.area, s.address].where((x) => x.isNotEmpty).join(' • '),
                                            style: const TextStyle(fontSize: 12, color: Color(0xFF475569)),
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                      const SizedBox(height: 4),
                                      Wrap(
                                        spacing: 8,
                                        runSpacing: 4,
                                        crossAxisAlignment: WrapCrossAlignment.center,
                                        children: [
                                          if (s.phone.isNotEmpty)
                                            Text(s.phone, style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B), fontWeight: FontWeight.w500)),
                                          if (curRoute != null)
                                            Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                              decoration: BoxDecoration(
                                                color: const Color(0xFFFFF7ED),
                                                borderRadius: BorderRadius.circular(6),
                                                border: Border.all(color: const Color(0xFFFED7AA)),
                                              ),
                                              child: Text(
                                                'Route: $curRoute',
                                                style: const TextStyle(fontSize: 10.5, color: Color(0xFFC2410C), fontWeight: FontWeight.w700),
                                              ),
                                            ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  int seqNumber(int zeroIdx) => zeroIdx + 1;

  Future<void> _openSetLocationForShop(RetailerShop shop) async {
    final pin = await MapPinPickerDialog.show(
      context,
      shopName: shop.name,
      initialArea: shop.area,
      targetRouteName: _nameCtrl.text.trim().isNotEmpty ? _nameCtrl.text.trim() : null,
      existingShops: _allShops.where(_hasValidCoords).toList(),
    );
    if (pin == null || !mounted) return;

    final headers = await _authHeaders();
    if (!headers.containsKey('Authorization')) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Session expired. Please sign in again.'), backgroundColor: Color(0xFFB91C1C)),
      );
      return;
    }

    try {
      final res = await http.put(
        _uri('/retailers/${shop.id}'),
        headers: headers,
        body: jsonEncode({
          'latitude': pin.latitude,
          'longitude': pin.longitude,
        }),
      );
      if (res.statusCode >= 200 && res.statusCode < 300) {
        if (!mounted) return;
        setState(() {
          final idx = _allShops.indexWhere((s) => s.id == shop.id);
          if (idx >= 0) {
            final cur = _allShops[idx];
            _allShops[idx] = RetailerShop(
              id: cur.id,
              name: cur.name,
              ownerName: cur.ownerName,
              phone: cur.phone,
              address: cur.address,
              area: cur.area,
              routeId: cur.routeId,
              shopType: cur.shopType,
              creditLimitPaise: cur.creditLimitPaise,
              outstandingPaise: cur.outstandingPaise,
              visitedToday: cur.visitedToday,
              latitude: pin.latitude,
              longitude: pin.longitude,
            );
          }
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Location saved for ${shop.name}.'), backgroundColor: const Color(0xFF047857)),
        );
      } else {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not save location (HTTP ${res.statusCode}).'), backgroundColor: const Color(0xFFB91C1C)),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to save location: $e'), backgroundColor: const Color(0xFFB91C1C)),
      );
    }
  }

  void _openMissingLocationsSheet(List<RetailerShop> missing) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => SafeArea(
        child: SizedBox(
          height: MediaQuery.of(ctx).size.height * 0.65,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                child: Row(
                  children: [
                    const Icon(Icons.location_off, color: Color(0xFF92400E)),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Set Location (${missing.length} without GPS)',
                        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                      ),
                    ),
                    IconButton(onPressed: () => Navigator.pop(ctx), icon: const Icon(Icons.close)),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: ListView.separated(
                  itemCount: missing.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (_, i) {
                    final s = missing[i];
                    return ListTile(
                      title: Text(s.name, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                      subtitle: Text(
                        [s.area, s.phone, s.address].where((x) => x.isNotEmpty).join(' • '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: ElevatedButton.icon(
                        onPressed: () {
                          Navigator.pop(ctx);
                          _openSetLocationForShop(s);
                        },
                        icon: const Icon(Icons.add_location_alt_outlined, size: 16),
                        label: const Text('Set'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF0284C7),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMapMode() {
    final located = _filteredShops.where(_hasValidCoords).toList();
    final missing = _filteredShops.where((s) => !_hasValidCoords(s)).toList();
    final missingCount = missing.length;

    final markers = <Marker>{};
    for (final s in located) {
      final selIdx = _selectedShopIds.indexOf(s.id);
      final isSel = selIdx >= 0;
      markers.add(
        Marker(
          markerId: MarkerId('route_shop_${s.id}'),
          position: LatLng(s.latitude!, s.longitude!),
          icon: BitmapDescriptor.defaultMarkerWithHue(isSel ? BitmapDescriptor.hueGreen : BitmapDescriptor.hueOrange),
          infoWindow: InfoWindow(
            title: isSel ? '${selIdx + 1}. ${s.name}' : s.name,
            snippet: isSel ? 'Selected stop • Tap to manage' : 'Tap to add to route',
          ),
          onTap: () => _openShopMapSheet(s),
        ),
      );
    }

    final polyPoints = <LatLng>[];
    for (final id in _selectedShopIds) {
      final s = _shopById(id);
      if (s != null && _hasValidCoords(s)) {
        polyPoints.add(LatLng(s.latitude!, s.longitude!));
      }
    }

    final polylines = <Polyline>{};
    if (polyPoints.length >= 2) {
      polylines.add(
        Polyline(
          polylineId: const PolylineId('route_preview_straight'),
          points: polyPoints,
          color: const Color(0xFF0284C7),
          width: 4,
          patterns: [PatternItem.dash(16), PatternItem.gap(8)],
        ),
      );
    }

    final initialCenter = located.isNotEmpty
        ? LatLng(located.first.latitude!, located.first.longitude!)
        : const LatLng(26.285, 73.025);

    return Column(
      children: [
        if (missingCount > 0)
          Container(
            width: double.infinity,
            color: const Color(0xFFFEF3C7),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              children: [
                const Icon(Icons.location_off, size: 16, color: Color(0xFF92400E)),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '$missingCount shop(s) have no GPS coordinates and cannot be shown on the map.',
                    style: const TextStyle(fontSize: 11.5, color: Color(0xFF92400E), fontWeight: FontWeight.w600),
                  ),
                ),
                TextButton(
                  onPressed: () => _openMissingLocationsSheet(missing),
                  child: const Text('Set Location', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: Color(0xFF0284C7))),
                ),
                TextButton(
                  onPressed: () => setState(() => _activeTab = 0),
                  child: const Text('List Mode', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
                ),
              ],
            ),
          ),
        if (polyPoints.length >= 2)
          Container(
            width: double.infinity,
            color: const Color(0xFFE0F2FE),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: const Text(
              'Preview line shown (straight-line order). Real road route calculates on server after saving.',
              style: TextStyle(fontSize: 11, color: Color(0xFF0369A1)),
            ),
          ),
        Expanded(
          child: located.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.map_outlined, size: 48, color: Colors.grey),
                        const SizedBox(height: 8),
                        const Text('No shops have GPS coordinates yet.', style: TextStyle(fontWeight: FontWeight.w700)),
                        const SizedBox(height: 8),
                        if (missing.isNotEmpty) ...[
                          ElevatedButton.icon(
                            onPressed: () => _openMissingLocationsSheet(missing),
                            icon: const Icon(Icons.add_location_alt_outlined, size: 18),
                            label: Text('Set Location (${missing.length})'),
                          ),
                          const SizedBox(height: 8),
                        ],
                        OutlinedButton(
                          onPressed: () => setState(() => _activeTab = 0),
                          child: const Text('Select Shops in List Mode'),
                        ),
                      ],
                    ),
                  ),
                )
              : GoogleMap(
                  initialCameraPosition: CameraPosition(target: initialCenter, zoom: 13),
                  markers: markers,
                  polylines: polylines,
                  gestureRecognizers: <Factory<OneSequenceGestureRecognizer>>{
                    Factory<OneSequenceGestureRecognizer>(() => EagerGestureRecognizer()),
                  },
                  myLocationButtonEnabled: false,
                  zoomControlsEnabled: true,
                ),
        ),
      ],
    );
  }

  Widget _buildSequenceMode() {
    if (_selectedShopIds.isEmpty) {
      return Container(
        color: const Color(0xFFF8FAFC),
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.format_list_numbered_rounded, size: 44, color: Color(0xFF94A3B8)),
                const SizedBox(height: 10),
                const Text('No shops selected yet.', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: Color(0xFF334155))),
                const SizedBox(height: 6),
                const Text('Pick shops in List or Map mode to build your route order.', style: TextStyle(fontSize: 12.5, color: Color(0xFF64748B))),
                const SizedBox(height: 14),
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF0F172A),
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  onPressed: () => setState(() => _activeTab = 0),
                  icon: const Icon(Icons.add_business_rounded, size: 18),
                  label: const Text('Add Shops'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Container(
      color: const Color(0xFFF8FAFC),
      child: Column(
        children: [
          Container(
            color: Colors.white,
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Bulk assign visit day to all stops:',
                  style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Color(0xFF475569)),
                ),
                const SizedBox(height: 6),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: _weekDays.map((day) {
                      final count = _selectedShopIds.where((id) => (_shopVisitDays[id]?.contains(day) ?? false)).length;
                      return Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ActionChip(
                          visualDensity: VisualDensity.compact,
                          backgroundColor: count > 0 ? const Color(0xFFFFF1F2) : const Color(0xFFF1F5F9),
                          side: BorderSide(color: count > 0 ? AirbnbTheme.coral.withValues(alpha: 0.4) : Colors.transparent),
                          label: Text(
                            count > 0 ? '$day ($count)' : day,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: count > 0 ? AirbnbTheme.coral : const Color(0xFF334155),
                            ),
                          ),
                          onPressed: () {
                            setState(() {
                              _dirty = true;
                              _schedulesTouched = true;
                              final allHave = _selectedShopIds.every((id) => _shopVisitDays[id]?.contains(day) ?? false);
                              for (final id in _selectedShopIds) {
                                final set = _shopVisitDays.putIfAbsent(id, () => <String>{});
                                if (allHave) {
                                  set.remove(day);
                                } else {
                                  set.add(day);
                                }
                              }
                            });
                          },
                        ),
                      );
                    }).toList(),
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1, color: Color(0xFFE2E8F0)),
          Expanded(
            child: ReorderableListView.builder(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 16),
              itemCount: _selectedShopIds.length,
              onReorder: _moveShop,
              itemBuilder: (ctx, i) {
                final id = _selectedShopIds[i];
                final s = _shopById(id);
                final sub = s == null ? id : [s.area, s.address].where((x) => x.isNotEmpty).join(' • ');
                final days = _shopVisitDays[id] ?? const <String>{};
                return Container(
                  key: ValueKey('seq_$id'),
                  margin: const EdgeInsets.only(bottom: 10),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                    boxShadow: const [
                      BoxShadow(color: Color(0x0A0F172A), blurRadius: 8, offset: Offset(0, 2)),
                    ],
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 12, 12, 6),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            CircleAvatar(
                              backgroundColor: AirbnbTheme.coral,
                              foregroundColor: Colors.white,
                              radius: 15,
                              child: Text('${i + 1}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5)),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    s?.name ?? id,
                                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5, color: Color(0xFF0F172A)),
                                  ),
                                  if (sub.isNotEmpty)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 3),
                                      child: Text(
                                        sub,
                                        style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 4),
                            const Icon(Icons.drag_indicator_rounded, color: Color(0xFF94A3B8), size: 20),
                          ],
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 2, 12, 8),
                        child: Wrap(
                          spacing: 5,
                          runSpacing: 4,
                          children: _weekDays.map((day) {
                            final active = days.contains(day);
                            return InkWell(
                              borderRadius: BorderRadius.circular(6),
                              onTap: () {
                                setState(() {
                                  _dirty = true;
                                  _schedulesTouched = true;
                                  final set = _shopVisitDays.putIfAbsent(id, () => <String>{});
                                  if (active) {
                                    set.remove(day);
                                  } else {
                                    set.add(day);
                                  }
                                });
                              },
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                                decoration: BoxDecoration(
                                  color: active ? const Color(0xFF0F172A) : const Color(0xFFF1F5F9),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  day,
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w800,
                                    color: active ? Colors.white : const Color(0xFF64748B),
                                  ),
                                ),
                              ),
                            );
                          }).toList(),
                        ),
                      ),
                      const Divider(height: 1, color: Color(0xFFF1F5F9)),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        child: Row(
                          children: [
                            TextButton.icon(
                              style: TextButton.styleFrom(
                                foregroundColor: const Color(0xFF334155),
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                minimumSize: Size.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              onPressed: i == 0 ? null : () => _moveShop(i, i - 1),
                              icon: const Icon(Icons.arrow_upward, size: 16),
                              label: const Text('Up', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                            ),
                            const SizedBox(width: 4),
                            TextButton.icon(
                              style: TextButton.styleFrom(
                                foregroundColor: const Color(0xFF334155),
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                minimumSize: Size.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              onPressed: i == _selectedShopIds.length - 1 ? null : () => _moveShop(i, i + 2),
                              icon: const Icon(Icons.arrow_downward, size: 16),
                              label: const Text('Down', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                            ),
                            const Spacer(),
                            TextButton.icon(
                              style: TextButton.styleFrom(
                                foregroundColor: const Color(0xFFDC2626),
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                minimumSize: Size.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              onPressed: () => _toggleShop(id),
                              icon: const Icon(Icons.close, size: 16),
                              label: const Text('Remove', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final salesQuery = _salesSearchCtrl.text.trim().toLowerCase();
    final filteredSales = _salespeople.where((p) {
      if (salesQuery.isEmpty) return true;
      return p.fullName.toLowerCase().contains(salesQuery) || p.username.toLowerCase().contains(salesQuery);
    }).toList();

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final ok = await _confirmDiscard();
        if (ok && context.mounted) Navigator.pop(context, false);
      },
      child: Scaffold(
        backgroundColor: const Color(0xFFF8FAFC),
        appBar: AppBar(
          backgroundColor: Colors.white,
          surfaceTintColor: Colors.white,
          elevation: 0,
          title: Text(
            _isEdit ? 'Edit Route' : 'Create New Route',
            style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 18, color: Color(0xFF0F172A)),
          ),
          actions: [
            TextButton(
              onPressed: () async {
                final ok = await _confirmDiscard();
                if (ok && context.mounted) Navigator.pop(context, false);
              },
              child: const Text('Cancel', style: TextStyle(fontWeight: FontWeight.w700, color: Color(0xFF64748B))),
            ),
          ],
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : LayoutBuilder(
                builder: (ctx, bodyBox) => SingleChildScrollView(
                  physics: bodyBox.maxHeight < 460
                      ? const AlwaysScrollableScrollPhysics()
                      : const NeverScrollableScrollPhysics(),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: bodyBox.maxHeight,
                      maxHeight: bodyBox.maxHeight < 460 ? 520 : bodyBox.maxHeight,
                    ),
                    child: Column(
                children: [
                  Container(
                    color: Colors.white,
                    padding: const EdgeInsets.fromLTRB(14, 4, 14, 10),
                    child: Column(
                      children: [
                        if (_error != null)
                          Container(
                            width: double.infinity,
                            margin: const EdgeInsets.only(bottom: 10),
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                            decoration: BoxDecoration(
                              color: const Color(0xFFFEF2F2),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: const Color(0xFFFECACA)),
                            ),
                            child: Row(
                              children: [
                                const Icon(Icons.error_outline_rounded, size: 17, color: Color(0xFFDC2626)),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    _error!,
                                    style: const TextStyle(color: Color(0xFF991B1B), fontSize: 12, fontWeight: FontWeight.w600),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        TextField(
                          controller: _nameCtrl,
                          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                          decoration: InputDecoration(
                            labelText: 'Route name *',
                            hintText: 'e.g. Ludhiana North Route',
                            prefixIcon: const Icon(Icons.alt_route_rounded, size: 20, color: Color(0xFF475569)),
                            filled: true,
                            fillColor: const Color(0xFFF8FAFC),
                            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: const BorderSide(color: AirbnbTheme.coral, width: 1.4),
                            ),
                            isDense: true,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: DropdownButtonFormField<String>(
                                initialValue: _salespeople.any((s) => s.id == _selectedSalespersonId)
                                    ? _selectedSalespersonId
                                    : null,
                                isExpanded: true,
                                decoration: InputDecoration(
                                  labelText: 'Salesperson *',
                                  prefixIcon: const Icon(Icons.person_outline_rounded, size: 19, color: Color(0xFF475569)),
                                  filled: true,
                                  fillColor: const Color(0xFFF8FAFC),
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                                  enabledBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(12),
                                    borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                                  ),
                                  focusedBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(12),
                                    borderSide: const BorderSide(color: AirbnbTheme.coral, width: 1.4),
                                  ),
                                  isDense: true,
                                ),
                                items: filteredSales
                                    .map((p) => DropdownMenuItem(value: p.id, child: Text('${p.fullName} (${p.username})', overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13))))
                                    .toList(),
                                onChanged: (v) => setState(() {
                                  _dirty = true;
                                  _selectedSalespersonId = v;
                                }),
                              ),
                            ),
                            const SizedBox(width: 8),
                            InkWell(
                              borderRadius: BorderRadius.circular(12),
                              onTap: () async {
                                final picked = await showDatePicker(
                                  context: context,
                                  initialDate: _routeDate,
                                  firstDate: DateTime.now().subtract(const Duration(days: 7)),
                                  lastDate: DateTime.now().add(const Duration(days: 90)),
                                );
                                if (picked != null) {
                                  setState(() {
                                    _dirty = true;
                                    _routeDate = picked;
                                  });
                                }
                              },
                              child: Container(
                                height: 46,
                                padding: const EdgeInsets.symmetric(horizontal: 11),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFF8FAFC),
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(color: const Color(0xFFE2E8F0)),
                                ),
                                child: Row(
                                  children: [
                                    const Icon(Icons.calendar_today_rounded, size: 15, color: AirbnbTheme.coral),
                                    const SizedBox(width: 6),
                                    Text(_formatDate(_routeDate), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF0F172A))),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Container(
                          padding: const EdgeInsets.all(4),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF1F5F9),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Row(
                            children: [
                              for (final tab in [
                                (0, Icons.list_rounded, 'List'),
                                (1, Icons.map_rounded, 'Map'),
                                (2, Icons.format_list_numbered_rounded, 'Stops (${_selectedShopIds.length})'),
                              ])
                                Expanded(
                                  child: InkWell(
                                    borderRadius: BorderRadius.circular(9),
                                    onTap: () => setState(() => _activeTab = tab.$1),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(vertical: 8),
                                      decoration: BoxDecoration(
                                        color: _activeTab == tab.$1 ? Colors.white : Colors.transparent,
                                        borderRadius: BorderRadius.circular(9),
                                        boxShadow: _activeTab == tab.$1
                                            ? const [BoxShadow(color: Color(0x140F172A), blurRadius: 4, offset: Offset(0, 1))]
                                            : null,
                                      ),
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(horizontal: 4),
                                        child: FittedBox(
                                          fit: BoxFit.scaleDown,
                                          child: Row(
                                            mainAxisAlignment: MainAxisAlignment.center,
                                            children: [
                                              Icon(
                                                tab.$2,
                                                size: 16,
                                                color: _activeTab == tab.$1 ? AirbnbTheme.coral : const Color(0xFF64748B),
                                              ),
                                              const SizedBox(width: 5),
                                              Text(
                                                tab.$3,
                                                maxLines: 1,
                                                softWrap: false,
                                                style: TextStyle(
                                                  fontSize: 12.5,
                                                  fontWeight: _activeTab == tab.$1 ? FontWeight.w800 : FontWeight.w600,
                                                  color: _activeTab == tab.$1 ? const Color(0xFF0F172A) : const Color(0xFF64748B),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const Divider(height: 1, color: Color(0xFFE2E8F0)),
                  Expanded(
                    child: LayoutBuilder(
                      builder: (ctx, constraints) {
                        if (constraints.maxHeight < 120) {
                          return const Center(
                            child: Padding(
                              padding: EdgeInsets.all(8),
                              child: Text(
                                'Rotate to portrait view to browse and reorder shops.',
                                style: TextStyle(fontSize: 12, color: Color(0xFF64748B), fontWeight: FontWeight.w600),
                              ),
                            ),
                          );
                        }
                        return IndexedStack(
                          index: _activeTab,
                          children: [
                            _buildListMode(),
                            _buildMapMode(),
                            _buildSequenceMode(),
                          ],
                        );
                      },
                    ),
                  ),
                  SafeArea(
                    child: Container(
                      padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
                      decoration: const BoxDecoration(
                        color: Colors.white,
                        boxShadow: [BoxShadow(color: Color(0x120F172A), blurRadius: 10, offset: Offset(0, -2))],
                      ),
                      child: SizedBox(
                        width: double.infinity,
                        height: 50,
                        child: ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AirbnbTheme.coral,
                            foregroundColor: Colors.white,
                            elevation: 0,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                          ),
                          onPressed: _saving ? null : _saveRoute,
                          icon: _saving
                              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                              : const Icon(Icons.check_circle_rounded, size: 20),
                          label: Text(
                            _saving
                                ? 'Saving...'
                                : 'Save & Assign Route (${_selectedShopIds.length} ${_selectedShopIds.length == 1 ? 'shop' : 'shops'})',
                            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
                  ),
                ),
              ),
      ),
    );
  }
}
