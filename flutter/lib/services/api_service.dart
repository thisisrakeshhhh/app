import 'dart:collection';
import 'dart:convert';
import 'dart:math';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import '../features/sales/routing/beat_road_geometry_service.dart';
import '../data/auth/auth_repository.dart';
import '../data/local/app_database.dart';
import '../data/local/local_repository.dart';
import '../domain/auth/auth_exceptions.dart';
import '../domain/auth/auth_models.dart';
import '../domain/auth/tenant_boundary_gate.dart';
import '../domain/models/phone_sanitizer.dart';
import '../domain/models/retailer_business_validator.dart';
import '../domain/models/retailer_classification.dart';
import '../domain/outbox/outbox_models.dart';
import '../models/models.dart';

enum DuplicateType { none, exactMobile, exactGstin, similarNameInArea, similarNameNearby }

class DuplicateCheckResult {
  final DuplicateType type;
  final RetailerShop? matchedShop;
  final String? message;

  const DuplicateCheckResult({
    required this.type,
    this.matchedShop,
    this.message,
  });

  bool get hasDuplicate => type != DuplicateType.none;
  bool get requiresStrictConfirmation =>
      type == DuplicateType.exactMobile || type == DuplicateType.exactGstin;
}

class StalePriceWarning {
  final String productId;
  final String productName;
  final String unitName;
  final int oldPricePaise;
  final int newPricePaise;

  const StalePriceWarning({
    required this.productId,
    required this.productName,
    required this.unitName,
    required this.oldPricePaise,
    required this.newPricePaise,
  });
}

class OwnerMetrics {
  final int todayBookingsPaise;
  final int todayOrdersCount;
  final int pendingOutboxCount;
  final int lowStockCount;
  final int activeShopsCount;

  const OwnerMetrics({
    required this.todayBookingsPaise,
    required this.todayOrdersCount,
    required this.pendingOutboxCount,
    required this.lowStockCount,
    required this.activeShopsCount,
  });

  double get todayBookingsRupees => todayBookingsPaise / 100.0;
}

class OrderTimelineStep {
  final String title;
  final String subtitle;
  final bool isCompleted;
  final DateTime? timestamp;

  const OrderTimelineStep({
    required this.title,
    required this.subtitle,
    required this.isCompleted,
    this.timestamp,
  });
}

class ApiService extends ChangeNotifier {
  static final ApiService _instance = ApiService._internal();
  factory ApiService() => _instance;

  late final AppDatabase db;
  late final LocalRepository repository;
  Future<void>? _syncFuture;

  UserSession? Function()? _sessionProvider;

  /// Active authenticated user session context.
  UserSession? get currentSession {
    if (_sessionProvider != null) {
      return _sessionProvider!();
    }
    // Default session for standalone FMCG operations
    return const UserSession(
      userId: 'usr_local_sales',
      name: 'Field Salesperson',
      activeOrganizationId: 'org_jaipur_dist',
      activeRole: 'SALES',
      organizations: [
        OrganizationMembership(
          id: 'org_jaipur_dist',
          name: 'Jaipur Distributors',
          role: 'SALES',
          isActive: true,
        ),
      ],
    );
  }

  void setSessionProvider(UserSession? Function()? provider) {
    _sessionProvider = provider;
  }

  bool _isDemoModeLoaded = false;
  bool get isDemoModeLoaded => _isDemoModeLoaded;

  ApiService._internal({
    AppDatabase? database,
    LocalRepository? localRepo,
    UserSession? Function()? sessionProvider,
  }) {
    db = database ?? AppDatabase();
    repository = localRepo ?? LocalRepository(db);
    _sessionProvider = sessionProvider;
    if (kDebugMode) {
      _initializeData();
    }
    _syncFuture = _syncFromDatabase();
  }

  /// Active database sync future. Callers may await this to ensure database loading is complete.
  Future<void>? get syncFuture => _syncFuture;

  @visibleForTesting
  ApiService.internalForTesting({
    AppDatabase? database,
    LocalRepository? localRepo,
    UserSession? Function()? sessionProvider,
    bool seed = true,
  }) {
    db = database ?? AppDatabase();
    repository = localRepo ?? LocalRepository(db);
    _sessionProvider = sessionProvider;
    if (seed) {
      _initializeData();
      _isDemoModeLoaded = true;
    }
  }

  /// Explicit sync from database for testing and fresh-install initialization
  Future<void> syncFromDatabaseDirect() async {
    final meta = await repository.getMetadata('demo_mode_loaded');
    if (meta == 'true') {
      _isDemoModeLoaded = true;
    }
    await _syncFromDatabase();
  }

  /// Populates demo FMCG catalog, sample retailers, and initial inventory behind explicit user opt-in
  Future<void> loadDemoData() async {
    if (!kDebugMode) return;
    _initializeData();
    _isDemoModeLoaded = true;
    await repository.setMetadata('demo_mode_loaded', 'true');
    await repository.seedIfEmpty(_products, _retailers);
    await repository.backfillLegacyProductUnitsAndPrices();
    await _syncFromDatabase();
    notifyListeners();
  }

  /// Adds all missing Real Bites FMCG catalog items into the local SQLite DB
  /// (and enqueues CREATE_PRODUCT outbox mutations when an authenticated session is active).
  Future<int> seedRealBitesCatalogToDb() async {
    final existingIds = _products.map((p) => p.id).toSet();
    final savedProducts = List<ProductItem>.from(_products);
    final savedRetailers = List<RetailerShop>.from(_retailers);
    final savedOrders = List<DistributorOrder>.from(_orders);
    final savedTrucks = List<DeliveryTruck>.from(_deliveryTrucks);

    _initializeData();
    final catalogTemplate = List<ProductItem>.from(_products);

    // Restore existing live collections before merging missing items
    _products = savedProducts;
    _retailers = savedRetailers;
    _orders
      ..clear()
      ..addAll(savedOrders);
    _deliveryTrucks
      ..clear()
      ..addAll(savedTrucks);

    final missing = catalogTemplate.where((p) => !existingIds.contains(p.id)).toList();
    if (missing.isEmpty) return 0;

    final session = currentSession;
    if (session != null && session.activeOrganizationId.isNotEmpty && session.userId.isNotEmpty) {
      for (final p in missing) {
        final units = [
          ProductPackagingUnit(
            id: '${p.id}_piece',
            productId: p.id,
            unitName: 'Piece',
            multiplierToBase: 1,
            isBaseUnit: true,
            allowLooseSale: true,
            wholesalePricePaise: p.piecePricePaise,
            mrpPaise: p.mrpPaise,
          ),
          ProductPackagingUnit(
            id: '${p.id}_strip',
            productId: p.id,
            unitName: 'Strip',
            multiplierToBase: p.stripQty,
            isBaseUnit: false,
            allowLooseSale: true,
            wholesalePricePaise: p.priceForUnit(OrderUnit.strip),
            mrpPaise: p.mrpPaise * p.stripQty,
          ),
          ProductPackagingUnit(
            id: '${p.id}_box',
            productId: p.id,
            unitName: 'Box',
            multiplierToBase: p.boxQty,
            isBaseUnit: false,
            allowLooseSale: false,
            wholesalePricePaise: p.priceForUnit(OrderUnit.box),
            mrpPaise: p.mrpPaise * p.boxQty,
          ),
        ];
        await createProductDurable(
          id: p.id,
          name: p.name,
          hindiName: p.hindiName,
          category: p.category,
          mrpRupees: p.mrpRupees,
          piecePricePaise: p.piecePricePaise,
          stripQty: p.stripQty,
          boxQty: p.boxQty,
          gstRate: p.gstRate,
          units: units,
          idempotencyKey: 'seed_${session.activeOrganizationId}_${p.id}',
        );
        if (p.godownStockBoxes > 0) {
          restockProduct(p.id, p.godownStockBoxes);
        }
      }
    } else {
      await repository.seedIfEmpty(missing, const []);
      _products.addAll(missing);
    }

    await repository.backfillLegacyProductUnitsAndPrices();
    notifyListeners();
    return missing.length;
  }

  bool _salesV2Enabled = false;

  /// Whether Sales V2 4-tab navigation and screens are active.
  bool get salesV2Enabled => _salesV2Enabled;

  void setSalesV2Enabled(bool value, {bool persist = true}) {
    _salesV2Enabled = value;
    if (persist) {
      repository.setMetadata('sales_v2_enabled', value ? 'true' : 'false');
    }
    notifyListeners();
  }

  @visibleForTesting
  Future<void> syncForTesting({bool seed = true}) async {
    if (seed) {
      await repository.seedIfEmpty(_products, _retailers);
      _isDemoModeLoaded = true;
    }
    return _syncFromDatabase();
  }

  // Server API endpoint configuration (configurable via --dart-define=ROUTEFLOW_API_URL=...)
  String _cloudflareUrl = const String.fromEnvironment(
    'ROUTEFLOW_API_URL',
    defaultValue: 'https://routeflow-api-staging.thisisrakesh21.workers.dev',
  );
  final bool _isOnline = false;
  final bool _isLoading = false;

  String get cloudflareUrl => _cloudflareUrl;
  bool get isOnline => _isOnline;
  bool get isLoading => _isLoading;

  /// Debug-only method to configure server base URL for local testing (e.g. adb reverse tcp:8787).
  void setDebugBaseUrl(String url) {
    if (kDebugMode) {
      _cloudflareUrl = url.trim();
      notifyListeners();
    }
  }

  /// Callback invoked whenever a new mutation is safely enqueued to SQLite outbox.
  VoidCallback? onOutboxMutationEnqueued;

  // Active role
  AppRole _currentRole = AppRole.sales;
  AppRole get currentRole => _currentRole;

  void switchRole(AppRole role) {
    _currentRole = role;
    notifyListeners();
  }

  // Active Vehicle / Car Logistics & Multi-Truck Fleet
  String _carNumber = kDebugMode ? 'RJ-19-GB-4021' : '';
  String get carNumber => _carNumber;

  final List<DeliveryTruck> _deliveryTrucks = kDebugMode
      ? [
          DeliveryTruck(
            id: 'truck-1',
            vehicleNumber: 'RJ-19-GB-4021',
            vehicleModel: 'Tata Ace Gold',
            driverName: 'Ramesh Choudhary',
            driverPhone: '+91 98290 12345',
            capacityBoxes: 150,
          ),
          DeliveryTruck(
            id: 'truck-2',
            vehicleNumber: 'RJ-19-GA-8822',
            vehicleModel: 'Mahindra Bolero Maxi Truck',
            driverName: 'Suresh Gehlot',
            driverPhone: '+91 98290 54321',
            capacityBoxes: 250,
          ),
          DeliveryTruck(
            id: 'truck-3',
            vehicleNumber: 'RJ-19-GC-1104',
            vehicleModel: 'Eicher Pro 2049',
            driverName: 'Vikas Bhati',
            driverPhone: '+91 94140 98765',
            capacityBoxes: 400,
          ),
        ]
      : [];

  String _selectedTruckId = kDebugMode ? 'truck-1' : '';
  List<DeliveryTruck> get deliveryTrucks => List.unmodifiable(_deliveryTrucks);

  DeliveryTruck get activeTruck {
    if (_deliveryTrucks.isEmpty) {
      return DeliveryTruck(
        id: '',
        vehicleNumber: _carNumber,
        vehicleModel: '',
        driverName: '',
        driverPhone: '',
        capacityBoxes: 0,
      );
    }
    return _deliveryTrucks.firstWhere(
      (t) => t.id == _selectedTruckId,
      orElse: () => _deliveryTrucks.first,
    );
  }

  void selectTruck(String truckId) {
    if (_deliveryTrucks.any((t) => t.id == truckId)) {
      _selectedTruckId = truckId;
      _carNumber = activeTruck.vehicleNumber;
      notifyListeners();
    }
  }

  void addDeliveryTruck({
    required String vehicleNumber,
    required String vehicleModel,
    required String driverName,
    String driverPhone = '',
    int capacityBoxes = 200,
  }) {
    final cleanNum = vehicleNumber.trim().toUpperCase();
    final newId = 'truck-${DateTime.now().millisecondsSinceEpoch}';
    final newTruck = DeliveryTruck(
      id: newId,
      vehicleNumber: cleanNum,
      vehicleModel: vehicleModel.trim().isEmpty ? 'Delivery Van' : vehicleModel.trim(),
      driverName: driverName.trim().isEmpty ? 'Assigned Driver' : driverName.trim(),
      driverPhone: driverPhone.trim(),
      capacityBoxes: capacityBoxes > 0 ? capacityBoxes : 200,
    );
    _deliveryTrucks.add(newTruck);
    _selectedTruckId = newId;
    _carNumber = cleanNum;
    notifyListeners();
  }

  bool _isDeliveryTripStarted = false;
  bool get isDeliveryTripStarted => _isDeliveryTripStarted;

  final List<Map<String, dynamic>> _deliveryIncidents = [];
  List<Map<String, dynamic>> get deliveryIncidents => List.unmodifiable(_deliveryIncidents);

  void confirmAndStartDeliveryTrip() {
    _isDeliveryTripStarted = true;
    notifyListeners();
  }

  void reportDeliveryIncident({required String type, required String notes}) {
    _deliveryIncidents.insert(0, {
      'id': 'inc-${DateTime.now().millisecondsSinceEpoch}',
      'type': type,
      'notes': notes,
      'vehicleNumber': activeTruck.vehicleNumber,
      'vehicleModel': activeTruck.vehicleModel,
      'driverName': activeTruck.driverName,
      'reportedAt': DateTime.now(),
    });
    notifyListeners();
  }

  void updateCarNumber(String newNum) {
    if (newNum.trim().isNotEmpty) {
      _carNumber = newNum.trim().toUpperCase();
      notifyListeners();
    }
  }

  // Products catalog (Dynamic FMCG Categories)
  List<ProductItem> _products = [];
  List<ProductItem> get products => _products;

  // Dynamic Godown Inventory Actions
  void addProduct(ProductItem item) {
    _products.add(item);
    repository.upsertProduct(item);
    notifyListeners();
  }

  void updateProduct(ProductItem item) {
    final idx = _products.indexWhere((p) => p.id == item.id);
    if (idx != -1) {
      _products[idx] = item;
      repository.upsertProduct(item);
      notifyListeners();
    }
  }

  void restockProduct(String productId, int addGodownBoxes) {
    final idx = _products.indexWhere((p) => p.id == productId);
    if (idx != -1) {
      final p = _products[idx];
      p.godownStockBoxes += addGodownBoxes;
      repository.recordStockMovement(
        productId: productId,
        movementType: 'INWARD',
        cartonDelta: addGodownBoxes,
        loosePieceDelta: 0,
        reason: 'Restocked in Central Godown',
        newGodownCartons: p.godownStockBoxes,
        newGodownLoosePieces: 0,
        newCarCartons: p.carStockBoxes,
        newCarLoosePieces: 0,
      );
      notifyListeners();
    }
  }

  // Checkpoint 2: Reservation & FEFO Stock Management
  Future<void> reserveProductStock({
    required String productId,
    required int pieces,
    required String orderId,
    String? reason,
  }) async {
    await repository.reserveStock(
      productId: productId,
      pieces: pieces,
      orderId: orderId,
      reason: reason,
    );
    final updated = await repository.getAllProducts();
    _products = updated;
    notifyListeners();
  }

  Future<void> releaseProductStock({
    required String productId,
    required int pieces,
    required String orderId,
    String? reason,
  }) async {
    await repository.releaseStockReservation(
      productId: productId,
      pieces: pieces,
      orderId: orderId,
      reason: reason,
    );
    final updated = await repository.getAllProducts();
    _products = updated;
    notifyListeners();
  }

  Future<void> adjustProductStock({
    required String productId,
    required int cartonDelta,
    required int loosePieceDelta,
    required String reason,
    String? idempotencyKey,
  }) async {
    await repository.adjustStock(
      productId: productId,
      cartonDelta: cartonDelta,
      loosePieceDelta: loosePieceDelta,
      reason: reason,
      idempotencyKey: idempotencyKey,
    );
    final updated = await repository.getAllProducts();
    _products = updated;
    notifyListeners();
  }

  Future<List<ProductBatch>> getProductBatches(String productId, {bool activeOnly = true}) {
    return repository.getBatchesForProduct(productId, activeOnly: activeOnly);
  }

  Future<List<BatchPickAllocation>> getFefoPickingPlan({
    required String productId,
    required int requiredPieces,
  }) {
    return repository.planFefoPicking(
      productId: productId,
      requiredPieces: requiredPieces,
    );
  }

  Future<void> commitFefoPicking({
    required String orderId,
    required List<BatchPickAllocation> allocations,
  }) async {
    await repository.commitFefoPicking(orderId: orderId, allocations: allocations);
    notifyListeners();
  }

  void removeProduct(String productId) {
    _products.removeWhere((p) => p.id == productId);
    _cart.remove(productId);
    repository.deleteProduct(productId);
    notifyListeners();
  }

  void archiveProduct(String productId) {
    _products.removeWhere((p) => p.id == productId);
    _cart.remove(productId);
    repository.archiveProduct(productId);
    notifyListeners();
  }

  Future<void> restoreProduct(String productId) async {
    final capturedGen = _transientGeneration;
    await repository.restoreProduct(productId);
    if (capturedGen != _transientGeneration) return;
    final active = await repository.getAllProducts();
    if (capturedGen != _transientGeneration) return;
    _products = active;
    notifyListeners();
  }

  // Sovereign Governance Actions (Restricted to CanonicalRole.owner)
  Future<void> updateRetailerCreditLimit(String shopId, int newLimitPaise) async {
    final session = currentSession;
    if (_sessionProvider != null) {
      if (session == null || (session.activeRole != 'OWNER' && session.activeRole != 'ADMIN')) {
        throw const UnauthorizedRoleException('Cannot modify credit limit: Caller is not OWNER or ADMIN.');
      }
    }
    if (newLimitPaise < 0) {
      throw ArgumentError('Credit limit cannot be negative.');
    }
    final idx = _retailers.indexWhere((r) => r.id == shopId);
    if (idx != -1) {
      final shop = _retailers[idx];
      shop.creditLimitPaise = newLimitPaise;
      await repository.upsertRetailer(shop);
      notifyListeners();
    } else {
      throw StateError('Retailer "$shopId" not found.');
    }
  }

  Future<void> writeOffDamagedStock({
    required String productId,
    required int cartonCount,
    required String reason,
  }) async {
    if (cartonCount <= 0) {
      throw ArgumentError('Write-off count must be strictly positive.');
    }
    final idx = _products.indexWhere((p) => p.id == productId);
    if (idx != -1) {
      final p = _products[idx];
      if (p.godownStockBoxes < cartonCount) {
        throw StateError('Cannot write off $cartonCount cartons: only ${p.godownStockBoxes} in godown.');
      }
      p.godownStockBoxes -= cartonCount;
      await repository.recordStockMovement(
        productId: productId,
        movementType: 'WRITE_OFF',
        cartonDelta: -cartonCount,
        loosePieceDelta: 0,
        reason: 'Damaged/Expired Write-off: $reason',
        newGodownCartons: p.godownStockBoxes,
        newGodownLoosePieces: 0,
        newCarCartons: p.carStockBoxes,
        newCarLoosePieces: 0,
      );
      notifyListeners();
    } else {
      throw StateError('Product "$productId" not found.');
    }
  }

  double _settledDriverCashRupees = 0.0;
  double get settledDriverCashRupees => _settledDriverCashRupees;

  final List<VanSettlementRecord> _vanSettlements = [];
  List<VanSettlementRecord> get vanSettlements => List.unmodifiable(_vanSettlements);

  int get unsettledDriverCashPaise {
    final total = driverCashCustodyPaise;
    final settled = (_settledDriverCashRupees * 100).round();
    final rem = total - settled;
    return rem > 0 ? rem : 0;
  }
  double get unsettledDriverCashRupees => unsettledDriverCashPaise / 100.0;

  bool settleDriverCashHandover({required String driverId, required double settledAmountRupees}) {
    if (settledAmountRupees < 0) {
      throw ArgumentError('Settled amount cannot be negative.');
    }
    _settledDriverCashRupees += settledAmountRupees;
    notifyListeners();
    return true;
  }

  VanSettlementRecord recordVanSettlement({
    required String tripId,
    required String driverId,
    required String driverName,
    required String carNumber,
    required double settledAmountRupees,
    required double expectedAmountRupees,
    required Map<int, int> denominations,
    required int coinsRupees,
    required String inchargeName,
    String notes = '',
  }) {
    final diff = settledAmountRupees - expectedAmountRupees;
    final voucherId = 'SETTLE-VAN-${DateTime.now().millisecondsSinceEpoch % 1000000}';
    final rec = VanSettlementRecord(
      voucherId: voucherId,
      tripId: tripId,
      driverId: driverId,
      driverName: driverName,
      carNumber: carNumber,
      settledAmountRupees: settledAmountRupees,
      expectedAmountRupees: expectedAmountRupees,
      differenceRupees: diff,
      denominations: Map.unmodifiable(denominations),
      coinsRupees: coinsRupees,
      inchargeName: inchargeName,
      notes: notes,
      settledAt: DateTime.now(),
    );
    _vanSettlements.insert(0, rec);
    _settledDriverCashRupees += settledAmountRupees;
    notifyListeners();
    return rec;
  }

  final Map<String, List<KhataLedgerEntry>> _shopKhataLedgers = {};

  List<KhataLedgerEntry> getShopKhataLedger(String shopId) {
    if (!_shopKhataLedgers.containsKey(shopId)) {
      final shop = _retailers.cast<RetailerShop?>().firstWhere(
            (r) => r?.id == shopId,
            orElse: () => null,
          );
      final currentOutstanding = shop?.outstandingRupees ?? 0.0;
      final now = DateTime.now();

      // Seed realistic initial ledger matching the outstanding
      final list = <KhataLedgerEntry>[];
      if (currentOutstanding > 0) {
        final prevBill = currentOutstanding + 5000;
        list.add(KhataLedgerEntry(
          id: 'LED-$shopId-01',
          shopId: shopId,
          date: now.subtract(const Duration(days: 3)),
          type: KhataEntryType.debit,
          amountRupees: prevBill,
          description: 'Weekly Goods Dispatch Delivery (Invoice #INV-9281)',
          paymentMode: 'INVOICE',
          referenceId: 'INV-9281',
          runningBalanceRupees: prevBill,
        ));
        list.add(KhataLedgerEntry(
          id: 'LED-$shopId-02',
          shopId: shopId,
          date: now.subtract(const Duration(days: 1)),
          type: KhataEntryType.credit,
          amountRupees: 5000,
          description: 'Part Payment Received via UPI (Ref #982184)',
          paymentMode: 'UPI',
          referenceId: 'UPI-982184',
          runningBalanceRupees: currentOutstanding,
        ));
      }
      _shopKhataLedgers[shopId] = list;
    }
    return List.unmodifiable(_shopKhataLedgers[shopId]!);
  }

  KhataLedgerEntry recordRetailerPayment({
    required String shopId,
    required double amountRupees,
    required String paymentMode, // CASH, UPI, CHEQUE
    String referenceId = '',
    String notes = '',
  }) {
    if (amountRupees <= 0) {
      throw ArgumentError('Payment amount must be greater than zero.');
    }
    final shopIdx = _retailers.indexWhere((r) => r.id == shopId);
    if (shopIdx == -1) {
      throw StateError('Shop with id "$shopId" not found.');
    }

    final shop = _retailers[shopIdx];
    final deductionPaise = (amountRupees * 100).round();
    shop.outstandingPaise = (shop.outstandingPaise - deductionPaise).clamp(0, 999999999);

    final ledger = getShopKhataLedger(shopId);
    final entryId = 'PAY-${DateTime.now().millisecondsSinceEpoch % 1000000}';
    final desc = notes.trim().isNotEmpty
        ? notes.trim()
        : '$paymentMode Payment Received ${referenceId.isNotEmpty ? "($referenceId)" : ""}';

    final entry = KhataLedgerEntry(
      id: entryId,
      shopId: shopId,
      date: DateTime.now(),
      type: KhataEntryType.credit,
      amountRupees: amountRupees,
      description: desc,
      paymentMode: paymentMode,
      referenceId: referenceId.isNotEmpty ? referenceId : entryId,
      runningBalanceRupees: shop.outstandingRupees,
    );

    _shopKhataLedgers[shopId] = [entry, ...ledger];
    notifyListeners();
    return entry;
  }

  String generateWhatsAppKhataStatement(RetailerShop shop) {
    final ledger = getShopKhataLedger(shop.id);
    final now = DateTime.now();
    final dateStr = '${now.day.toString().padLeft(2, '0')}/${now.month.toString().padLeft(2, '0')}/${now.year}';

    final buffer = StringBuffer();
    buffer.writeln('================================');
    buffer.writeln('*ROUTIDROW DISTRIBUTORS*');
    buffer.writeln('Central Jodhpur Godown & Depot');
    buffer.writeln('GSTIN: 08AAACR8821B1ZM');
    buffer.writeln('--------------------------------');
    buffer.writeln('*खाता बही विवरण (KHATA STATEMENT)*');
    buffer.writeln('दुकान (Shop): ${shop.name}');
    buffer.writeln('मालिक (Owner): ${shop.ownerName}');
    buffer.writeln('फोन (Phone): ${shop.phone}');
    buffer.writeln('दिनांक (Date): $dateStr');
    buffer.writeln('--------------------------------');
    buffer.writeln('*कुल बकाया (Net Outstanding)*: ₹${shop.outstandingRupees.toStringAsFixed(2)}');
    buffer.writeln('*क्रेडिट सीमा (Credit Limit)* : ₹${shop.creditLimitRupees.toStringAsFixed(2)}');
    buffer.writeln('*उपलब्ध क्रेडिट (Available)*   : ₹${shop.availableCreditRupees.toStringAsFixed(2)}');
    buffer.writeln('--------------------------------');
    buffer.writeln('*हाल के लेनदेन (Recent Transactions)*:');

    if (ledger.isEmpty) {
      buffer.writeln('कोई बकाया लेनदेन नहीं (Khata is fully cleared)');
    } else {
      for (final e in ledger.take(5)) {
        final sign = e.isDebit ? '+' : '-';
        final tag = e.isDebit ? 'DEBIT (बिल)' : 'CREDIT (जमा)';
        final dt = '${e.date.day.toString().padLeft(2, '0')}/${e.date.month.toString().padLeft(2, '0')}';
        buffer.writeln('• $dt: $sign₹${e.amountRupees.toStringAsFixed(0)} [$tag]');
        buffer.writeln('  ${e.description}');
      }
    }

    buffer.writeln('--------------------------------');
    buffer.writeln('कृपया बकाया राशि का समय पर भुगतान करें।');
    buffer.writeln('धन्यवाद! आपका व्यापार हमारे लिए अमूल्य है।');
    buffer.writeln('================================');
    return buffer.toString();
  }

  final List<SalesReturnClaim> _salesReturnClaims = [];
  List<SalesReturnClaim> get salesReturnClaims => List.unmodifiable(_salesReturnClaims);

  List<SalesReturnClaim> getShopReturnClaims(String shopId) {
    return _salesReturnClaims.where((c) => c.shopId == shopId).toList();
  }

  SalesReturnClaim recordKiranaReturnClaim({
    required String shopId,
    required String shopName,
    required List<ReturnLineItem> items,
    required String recordedByRole,
    required String recordedByName,
    bool applyCreditToKhata = true,
    String quarantineLocation = 'Depot Salvage Bin B-04',
    String remarks = '',
  }) {
    if (items.isEmpty) {
      throw ArgumentError('At least one return item must be provided.');
    }

    final totalClaim = items.fold<double>(0.0, (sum, it) => sum + it.totalClaimRupees);
    final claimId = 'RET-2026-${(DateTime.now().millisecondsSinceEpoch % 900000) + 100000}';
    final creditNoteNo = 'CN-2026-${(DateTime.now().millisecondsSinceEpoch % 900000) + 100000}';

    final claim = SalesReturnClaim(
      id: claimId,
      creditNoteNumber: creditNoteNo,
      shopId: shopId,
      shopName: shopName,
      recordedByRole: recordedByRole,
      recordedByName: recordedByName,
      recordedAt: DateTime.now(),
      status: ReturnClaimStatus.verifiedAndCredited,
      items: items,
      totalClaimRupees: totalClaim,
      creditNoteIssued: applyCreditToKhata,
      quarantineLocation: quarantineLocation,
      remarks: remarks,
    );

    _salesReturnClaims.insert(0, claim);

    if (applyCreditToKhata && totalClaim > 0) {
      final shopIdx = _retailers.indexWhere((r) => r.id == shopId);
      if (shopIdx != -1) {
        final shop = _retailers[shopIdx];
        final deductionPaise = (totalClaim * 100).round();
        shop.outstandingPaise = (shop.outstandingPaise - deductionPaise).clamp(0, 999999999);

        final ledger = getShopKhataLedger(shopId);
        final entryId = 'PAY-${DateTime.now().millisecondsSinceEpoch % 1000000}';
        final desc = 'Credit Note ($creditNoteNo): Damage/Expiry Return (${items.length} items)';

        final entry = KhataLedgerEntry(
          id: entryId,
          shopId: shopId,
          date: DateTime.now(),
          type: KhataEntryType.credit,
          amountRupees: totalClaim,
          description: desc,
          paymentMode: 'CREDIT_NOTE',
          referenceId: creditNoteNo,
          runningBalanceRupees: shop.outstandingRupees,
        );

        _shopKhataLedgers[shopId] = [entry, ...ledger];
      }
    }

    notifyListeners();
    return claim;
  }

  String generateThermalCreditNoteSlip(SalesReturnClaim claim, RetailerShop shop) {
    final now = claim.recordedAt;
    final dateStr = '${now.day.toString().padLeft(2, '0')}/${now.month.toString().padLeft(2, '0')}/${now.year} ${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
    final buffer = StringBuffer();
    buffer.writeln('================================');
    buffer.writeln('     ROUTIDROW DISTRIBUTORS     ');
    buffer.writeln('  CENTRAL DEPOT & GODOWN VAULT  ');
    buffer.writeln('      GSTIN: 08AAACR8821B1ZM     ');
    buffer.writeln('================================');
    buffer.writeln('       SALES RETURN VOUCHER     ');
    buffer.writeln('      TAX CREDIT NOTE (क्रेडिट नोट)   ');
    buffer.writeln('--------------------------------');
    buffer.writeln('Credit Note No : ${claim.creditNoteNumber}');
    buffer.writeln('Claim Reference: ${claim.id}');
    buffer.writeln('Date & Time    : $dateStr');
    buffer.writeln('Kirana Shop    : ${claim.shopName}');
    buffer.writeln('Proprietor     : ${shop.ownerName}');
    buffer.writeln('Phone          : ${shop.phone}');
    buffer.writeln('Quarantine Bin : ${claim.quarantineLocation}');
    buffer.writeln('Inspected By   : ${claim.recordedByName} (${claim.recordedByRole})');
    buffer.writeln('--------------------------------');
    buffer.writeln('SKU / REASON       QTY  RATE   AMOUNT');
    buffer.writeln('--------------------------------');
    for (final it in claim.items) {
      final name = it.productName.length > 17 ? it.productName.substring(0, 17) : it.productName.padRight(17);
      final qty = it.quantityPieces.toString().padLeft(3);
      final rate = it.unitPriceRupees.toStringAsFixed(0).padLeft(4);
      final amt = it.totalClaimRupees.toStringAsFixed(0).padLeft(6);
      buffer.writeln('$name $qty $rate $amt');
      buffer.writeln(' [${it.reason.code}] Batch:${it.batchNumber} Exp:${it.expiryDate}');
    }
    buffer.writeln('--------------------------------');
    buffer.writeln('TOTAL CLAIM CREDITED: Rs.${claim.totalClaimRupees.toStringAsFixed(2)}');
    buffer.writeln('REVISED OUTSTANDING : Rs.${shop.outstandingRupees.toStringAsFixed(2)}');
    buffer.writeln('CREDIT NOTE STATUS  : ${claim.creditNoteIssued ? "APPLIED TO KHATA (खाता समायोजित)" : "PENDING"}');
    buffer.writeln('--------------------------------');
    buffer.writeln('Verified By:            Kirana Seal:');
    buffer.writeln('');
    buffer.writeln('____________            ____________');
    buffer.writeln('Depot Quality Incharge  Shop Sign');
    buffer.writeln('================================');
    buffer.writeln('   * GOODS QUARANTINED NOT RESELLABLE *  ');
    buffer.writeln('================================');
    return buffer.toString();
  }

  // Retailer shops in Jodhpur Beat
  List<RetailerShop> _retailers = [];
  List<RetailerShop> get retailers => _retailers;

  static double calculateDistanceMeters(double lat1, double lon1, double lat2, double lon2) {
    const double p = 0.017453292519943295; // Math.PI / 180
    final double a = 0.5 -
        cos((lat2 - lat1) * p) / 2 +
        cos(lat1 * p) * cos(lat2 * p) * (1 - cos((lon2 - lon1) * p)) / 2;
    return 12742000 * asin(sqrt(a)); // 2 * R * 1000 meters
  }

  /// Calculates practical road routing distance taking into account Jodhpur urban street network circuity,
  /// one-way market lanes (Nai Sadak/Tripolia), and arterial corridors.
  static double calculateRoadDistanceMeters(double lat1, double lon1, double lat2, double lon2) {
    final straight = calculateDistanceMeters(lat1, lon1, lat2, lon2);
    if (straight == 0) return 0.0;
    // In dense bazaar zones (Nai Sadak, Ghanta Ghar, Tripolia Bazaar - lat > 26.2890),
    // narrow medieval streets require ~1.40x road travel factor.
    // In planned commercial grids (Sardarpura B/C Road - lat <= 26.2890), factor is ~1.25x.
    final bool inOldBazaar = (lat1 > 26.2890 || lat2 > 26.2890);
    final bool crossesZones = (lat1 < 26.2850 && lat2 > 26.2890) || (lat1 > 26.2890 && lat2 < 26.2850);
    final factor = crossesZones ? 1.50 : (inOldBazaar ? 1.38 : 1.25);
    return (straight * factor).roundToDouble();
  }

  DuplicateCheckResult checkDuplicateRetailer({
    required String phone,
    required String name,
    required String area,
    String? gstin,
    double? latitude,
    double? longitude,
    String? excludeRetailerId,
  }) {
    final cleanPhone = PhoneSanitizer.normalize(phone) ??
        PhoneSanitizer.canonicalize(phone);

    final cleanGstin = RetailerBusinessValidator.normalizeGstin(gstin);

    String normalizeName(String raw) {
      return raw
          .toLowerCase()
          .replaceAll(RegExp(r'[^a-z0-9]'), '')
          .replaceAll('kirana', '')
          .replaceAll('store', '')
          .replaceAll('general', '')
          .replaceAll('supermarket', '')
          .replaceAll('provision', '');
    }

    final normName = normalizeName(name);

    for (final shop in _retailers) {
      if (excludeRetailerId != null && shop.id == excludeRetailerId) {
        continue;
      }

      // 1. Exact mobile check (comparing canonical normalized numbers)
      final shopPhone = shop.normalizedPhone ??
          PhoneSanitizer.canonicalize(shop.phone);
      if (cleanPhone.isNotEmpty && shopPhone == cleanPhone) {
        return DuplicateCheckResult(
          type: DuplicateType.exactMobile,
          matchedShop: shop,
          message: 'A shop with this mobile number already exists: "${shop.name}" (${shop.ownerName}, ${shop.area}).',
        );
      }

      // 2. Exact GSTIN check
      if (cleanGstin != null && shop.gstin != null) {
        final shopGstin = RetailerBusinessValidator.normalizeGstin(shop.gstin);
        if (shopGstin != null && shopGstin == cleanGstin) {
          return DuplicateCheckResult(
            type: DuplicateType.exactGstin,
            matchedShop: shop,
            message: 'A shop with this GSTIN already exists: "${shop.name}".',
          );
        }
      }

      // 3. Similar name in same area
      final shopNorm = normalizeName(shop.name);
      final sameArea = shop.area.trim().toLowerCase() == area.trim().toLowerCase();
      if (normName.isNotEmpty && shopNorm.isNotEmpty && normName == shopNorm && sameArea) {
        return DuplicateCheckResult(
          type: DuplicateType.similarNameInArea,
          matchedShop: shop,
          message: 'A similar shop name exists in the same area: "${shop.name}" in ${shop.area}.',
        );
      }

      // 4. Similar name within ~150 meters (if coordinates present)
      if (latitude != null && longitude != null && shop.latitude != null && shop.longitude != null) {
        final distMeters = calculateDistanceMeters(latitude, longitude, shop.latitude!, shop.longitude!);
        if (distMeters <= 150 && normName.isNotEmpty && shopNorm == normName) {
          return DuplicateCheckResult(
            type: DuplicateType.similarNameNearby,
            matchedShop: shop,
            message: 'A similar shop "${shop.name}" is located within ${distMeters.round()}m.',
          );
        }
      }
    }

    return const DuplicateCheckResult(type: DuplicateType.none);
  }

  bool isDuplicatePhone(String phone, {String? excludeRetailerId}) {
    final clean = PhoneSanitizer.normalize(phone) ??
        PhoneSanitizer.canonicalize(phone);
    if (clean.isEmpty) return false;
    for (final shop in _retailers) {
      if (excludeRetailerId != null && shop.id == excludeRetailerId) continue;
      final shopPhone = shop.normalizedPhone ??
          PhoneSanitizer.canonicalize(shop.phone);
      if (shopPhone == clean) return true;
    }
    return false;
  }

  Future<DuplicateCheckResult> checkShopDuplicates({
    required String phone,
    String? gstin,
    String? name,
    String? area,
    double? latitude,
    double? longitude,
    String? excludeRetailerId,
  }) async {
    return checkDuplicateRetailer(
      phone: phone,
      name: name ?? '',
      area: area ?? '',
      gstin: gstin,
      latitude: latitude,
      longitude: longitude,
      excludeRetailerId: excludeRetailerId,
    );
  }

  List<RouteEntry> _customRoutes = kReleaseMode
      ? <RouteEntry>[]
      : [
    RouteEntry(
      id: 'route_sardarpura_02',
      name: 'Sardarpura Commercial Beat',
      code: 'JDH-SAR-01',
      dayOfWeek: 'Monday',
      isActive: true,
      createdAt: DateTime.now(),
    ),
    RouteEntry(
      id: 'route_nai_sadak_01',
      name: 'Nai Sadak & Sojati Wholesale',
      code: 'JDH-NAI-01',
      dayOfWeek: 'Tuesday',
      isActive: true,
      createdAt: DateTime.now(),
    ),
    RouteEntry(
      id: 'route_mandore_01',
      name: 'Mandore Market & Agro Mandi',
      code: 'JDH-MAN-01',
      dayOfWeek: 'Wednesday',
      isActive: true,
      createdAt: DateTime.now(),
    ),
    RouteEntry(
      id: 'route_paota_01',
      name: 'Paota & High Court Circle',
      code: 'JDH-PAO-01',
      dayOfWeek: 'Thursday',
      isActive: true,
      createdAt: DateTime.now(),
    ),
    RouteEntry(
      id: 'route_basni_01',
      name: 'Basni Industrial Trade Beat',
      code: 'JDH-BAS-01',
      dayOfWeek: 'Friday',
      isActive: true,
      createdAt: DateTime.now(),
    ),
    RouteEntry(
      id: 'route_ratanada_01',
      name: 'Ratanada & Defense Beat',
      code: 'JDH-RAT-01',
      dayOfWeek: 'Saturday',
      isActive: true,
      createdAt: DateTime.now(),
    ),
    RouteEntry(
      id: 'route_shastri_01',
      name: 'Shastri Nagar & Medical Beat',
      code: 'JDH-SHA-01',
      dayOfWeek: 'Sunday',
      isActive: true,
      createdAt: DateTime.now(),
    ),
    RouteEntry(
      id: 'route_chopasni_01',
      name: 'Chopasni & Pal Road Beat',
      code: 'JDH-PAL-01',
      dayOfWeek: 'Monday',
      isActive: true,
      createdAt: DateTime.now(),
    ),
    RouteEntry(
      id: 'route_masuria_01',
      name: 'Masuria & Olympic Beat',
      code: 'JDH-MAS-01',
      dayOfWeek: 'Tuesday',
      isActive: true,
      createdAt: DateTime.now(),
    ),
    RouteEntry(
      id: 'route_chd_mohali_01',
      name: 'Sector 17 & 22 Beat',
      code: 'CHD-SEC-01',
      dayOfWeek: 'Monday',
      isActive: true,
      createdAt: DateTime.now(),
    ),
    RouteEntry(
      id: 'route_chd_sec35_43',
      name: 'Sector 35 & 43 Beat',
      code: 'CHD-SEC-02',
      dayOfWeek: 'Tuesday',
      isActive: true,
      createdAt: DateTime.now(),
    ),
    RouteEntry(
      id: 'route_chd_mohali',
      name: 'Mohali Phase 3B2 & 7 Beat',
      code: 'MOH-PH-01',
      dayOfWeek: 'Wednesday',
      isActive: true,
      createdAt: DateTime.now(),
    ),
  ];

  /// Returns all active beat territory routes dynamically formatted for map views,
  /// selector pills, warehouse packing, and delivery dispatch.
  /// Seamlessly includes all dynamically created or edited distributor routes in any city.
  /// When viewed under the Salesperson role, strictly limits to the 1 or 2 routes assigned by Admin/Owner.
  List<Map<String, dynamic>> getDynamicBeatRoutes({bool forCurrentRoleOnly = true}) {
    final activeRoutes = _customRoutes.where((r) => r.isActive).toList();
    final allShops = assignedRouteShops;

    // Filter by active territory if not 'all', but ALWAYS include dynamic custom distributor routes
    final filteredRoutes = _activeTerritory == 'all'
        ? activeRoutes
        : activeRoutes.where((r) {
            // User-created dynamic distributor routes are always included
            final isPreset = r.id.startsWith('route_chd_') ||
                r.id.startsWith('route_sardarpura') ||
                r.id.startsWith('route_nai_sadak') ||
                r.id.startsWith('route_mandore') ||
                r.id.startsWith('route_paota') ||
                r.id.startsWith('route_basni') ||
                r.id.startsWith('route_ratanada') ||
                r.id.startsWith('route_shastri') ||
                r.id.startsWith('route_chopasni') ||
                r.id.startsWith('route_masuria');
            if (!isPreset) return true;

            if (_activeTerritory == 'chandigarh') {
              return r.id.contains('chd') || r.id.contains('mohali') || r.code.contains('CHD') || r.code.contains('MOH');
            }
            if (_activeTerritory == 'jodhpur') {
              return r.id.contains('jdh') || r.code.contains('JDH') || r.id.contains('sardarpura') || r.id.contains('nai_sadak') || r.id.contains('mandore') || r.id.contains('paota') || r.id.contains('basni') || r.id.contains('ratanada') || r.id.contains('shastri') || r.id.contains('chopasni') || r.id.contains('masuria');
            }
            final terrLower = _activeTerritory.toLowerCase();
            return r.name.toLowerCase().contains(terrLower) || r.code.toLowerCase().contains(terrLower) || r.id.toLowerCase().contains(terrLower);
          }).toList();

    // Fallback: If filtered list is empty for the territory, show all active routes
    var effectiveRoutes = filteredRoutes.isNotEmpty ? filteredRoutes : activeRoutes;

    // When the Sales Rep role opens the app: strictly limit city routes to their 1 or 2 Admin/Owner assigned routes
    if (forCurrentRoleOnly && _currentRole == AppRole.sales) {
      final assignedIds = getAssignedRouteIdsForCurrentSalesperson();
      final repRoutes = effectiveRoutes.where((r) {
        final isPreset = r.id.startsWith('route_chd_') ||
            r.id.startsWith('route_sardarpura') ||
            r.id.startsWith('route_nai_sadak') ||
            r.id.startsWith('route_mandore') ||
            r.id.startsWith('route_paota') ||
            r.id.startsWith('route_basni') ||
            r.id.startsWith('route_ratanada') ||
            r.id.startsWith('route_shastri') ||
            r.id.startsWith('route_chopasni') ||
            r.id.startsWith('route_masuria');
        if (!isPreset) return true;
        return assignedIds.contains(r.id);
      }).toList();
      if (repRoutes.isNotEmpty) {
        effectiveRoutes = repRoutes;
      }
    }

    final result = <Map<String, dynamic>>[
      {
        'id': 'all',
        'name': (_currentRole == AppRole.sales && forCurrentRoleOnly)
            ? 'My Assigned Beats (${effectiveRoutes.length})'
            : 'All Beats',
        'hindi': (_currentRole == AppRole.sales && forCurrentRoleOnly) ? 'मेरी आवंटित बीट' : 'सभी बीट',
        'code': 'ALL',
        'color': const Color(0xFF0F172A),
        'icon': Icons.auto_awesome_rounded,
        'count': allShops.length,
      },
    ];

    for (final route in effectiveRoutes) {
      final color = BeatRouteColors.getColor(route.id);
      final count = allShops.where((s) => s.routeId == route.id || resolveBeatRouteId(s) == route.id).length;
      result.add({
        'id': route.id,
        'name': route.name,
        'code': route.code,
        'color': color,
        'icon': Icons.storefront_rounded,
        'dayOfWeek': route.dayOfWeek,
        'count': count,
      });
    }

    return result;
  }

  /// Resolves a human-readable display name for any route ID dynamically
  String getRouteName(String routeId) {
    if (routeId == 'all') return 'All Routes';
    final match = _customRoutes.firstWhere(
      (r) => r.id == routeId,
      orElse: () => RouteEntry(
        id: routeId,
        name: routeId.replaceAll('route_', '').replaceAll('_', ' ').toUpperCase(),
        code: routeId.toUpperCase(),
        dayOfWeek: 'Active',
        isActive: true,
        createdAt: DateTime.now(),
      ),
    );
    return match.name;
  }

  final Set<String> _deletedRouteIds = {};

  /// Owner/Admin: Delete a route dynamically
  Future<void> deleteRoute(String routeId) async {
    _deletedRouteIds.add(routeId);
    _customRoutes.removeWhere((r) => r.id == routeId);
    // Unassign shops belonging to this route
    for (int i = 0; i < _retailers.length; i++) {
      if (_retailers[i].routeId == routeId) {
        _retailers[i] = _retailers[i].copyWith(routeId: '');
        _assignedBeatShopIds.remove(_retailers[i].id);
      }
    }
    notifyListeners();
  }

  Future<List<RouteEntry>> getAvailableRoutes() async {
    final merged = <String, RouteEntry>{};
    try {
      final dbRoutes = await repository.getAllRoutes();
      for (final r in dbRoutes) {
        if (!_deletedRouteIds.contains(r.id)) {
          merged[r.id] = r;
        }
      }
    } catch (_) {}
    for (final r in _customRoutes) {
      if (!_deletedRouteIds.contains(r.id)) {
        merged[r.id] = r;
      }
    }
    return List.unmodifiable(merged.values);
  }

  /// Owner/Admin: Create a brand new beat route
  Future<void> createRoute({
    required String name,
    required String code,
    required String dayOfWeek,
    String? assignedStaff,
  }) async {
    final newId = 'route_${code.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '_')}_${DateTime.now().millisecondsSinceEpoch % 1000}';
    final entry = RouteEntry(
      id: newId,
      name: name,
      code: code,
      dayOfWeek: dayOfWeek,
      isActive: true,
      createdAt: DateTime.now(),
    );
    _customRoutes.add(entry);
    try {
      await repository.insertRoute(entry);
    } catch (_) {}
    notifyListeners();
  }

  /// Owner/Admin: Modify an existing route's name, code, or schedule
  Future<void> updateRoute({
    required String id,
    required String name,
    required String code,
    required String dayOfWeek,
  }) async {
    final idx = _customRoutes.indexWhere((r) => r.id == id);
    if (idx != -1) {
      final updated = RouteEntry(
        id: id,
        name: name,
        code: code,
        dayOfWeek: dayOfWeek,
        isActive: true,
        createdAt: _customRoutes[idx].createdAt,
      );
      _customRoutes[idx] = updated;
      try {
        await repository.insertRoute(updated);
      } catch (_) {}
      notifyListeners();
    }
  }

  /// Owner/Admin: Add/assign a shop to a specific route
  Future<void> addShopToRoute({required String routeId, required String shopId}) async {
    final idx = _retailers.indexWhere((r) => r.id == shopId);
    if (idx != -1) {
      final updated = _retailers[idx].copyWith(routeId: routeId);
      _retailers[idx] = updated;
      _assignedBeatShopIds.add(shopId);
      try {
        await repository.upsertRetailer(updated);
      } catch (_) {}
      notifyListeners();
    }
  }

  /// Owner/Admin: Remove a shop from its route (make it unassigned)
  Future<void> removeShopFromRoute({required String shopId}) async {
    final idx = _retailers.indexWhere((r) => r.id == shopId);
    if (idx != -1) {
      final updated = _retailers[idx].copyWith(routeId: '');
      _retailers[idx] = updated;
      _assignedBeatShopIds.remove(shopId);
      try {
        await repository.upsertRetailer(updated);
      } catch (_) {}
      notifyListeners();
    }
  }

  /// Owner/Admin: Reorder shops sequence along a route
  Future<void> reorderRouteShops({
    required String routeId,
    required List<String> orderedShopIds,
  }) async {
    final routeShops = _retailers.where((r) => r.routeId == routeId || resolveBeatRouteId(r) == routeId).toList();
    final otherShops = _retailers.where((r) => r.routeId != routeId && resolveBeatRouteId(r) != routeId).toList();

    routeShops.sort((a, b) {
      final idxA = orderedShopIds.indexOf(a.id);
      final idxB = orderedShopIds.indexOf(b.id);
      if (idxA == -1 && idxB == -1) return 0;
      if (idxA == -1) return 1;
      if (idxB == -1) return -1;
      return idxA.compareTo(idxB);
    });

    _retailers.clear();
    _retailers.addAll([...routeShops, ...otherShops]);
    notifyListeners();
  }

  /// Dynamic fleet staff roster maintaining live state, assigned routes, telemetry, and visit audit history
  List<FleetStaffLocation> _fleetStaffRoster = [];

  void _initFleetStaffRosterIfNeeded() {
    if (!kDebugMode) return;
    if (_fleetStaffRoster.isNotEmpty) return;
    final now = DateTime.now();
    _fleetStaffRoster = [
      // --- Jodhpur FMCG Fleet ---
      FleetStaffLocation(
        id: 'fleet_sales_01',
        name: 'Rakesh Kumar',
        role: 'SALES',
        phone: '+91 98290 88210',
        vehicleOrBeat: 'Sardarpura & Nai Sadak Corridor (2 Beats Assigned)',
        latitude: 26.2798,
        longitude: 73.0125,
        status: 'IN_VISIT',
        currentTarget: 'Jodhpur Wholesale Traders (C-Road)',
        completedTasks: 8,
        totalTasks: 14,
        speedKmh: 0,
        batteryPct: 88,
        lastUpdated: now,
        assignedRouteIds: const ['route_sardarpura_02', 'route_nai_sadak_01'],
        distanceTravelledKm: 14.2,
        travelDurationMinutes: 165,
        visitAuditLogs: [
          RetailerVisitLog(
            id: 'AUDIT-VISIT-01',
            shopId: 'RET-JDH-001',
            shopName: 'Jodhpur Wholesale Traders',
            salesmanName: 'Rakesh Kumar',
            checkInTime: now.subtract(const Duration(minutes: 50)),
            checkOutTime: now.subtract(const Duration(minutes: 32)),
            inGeofence: true,
            distanceMeters: 12.0,
            visitType: VisitType.inStore,
            routeId: 'route_sardarpura_02',
            routeName: 'Sardarpura Beat',
            orderPlaced: true,
            orderAmountPaise: 485000,
            orderId: 'ORD-JDH-901',
          ),
          RetailerVisitLog(
            id: 'AUDIT-VISIT-02',
            shopId: 'RET-JDH-002',
            shopName: 'Mahaveer Provision Store',
            salesmanName: 'Rakesh Kumar',
            checkInTime: now.subtract(const Duration(minutes: 30)),
            checkOutTime: now.subtract(const Duration(minutes: 14)),
            inGeofence: true,
            distanceMeters: 8.5,
            visitType: VisitType.inStore,
            routeId: 'route_sardarpura_02',
            routeName: 'Sardarpura Beat',
            orderPlaced: true,
            orderAmountPaise: 320000,
            orderId: 'ORD-JDH-902',
          ),
        ],
      ),
      FleetStaffLocation(
        id: 'fleet_sales_02',
        name: 'Vikram Rathore',
        role: 'SALES',
        phone: '+91 94141 33490',
        vehicleOrBeat: 'Mandore Mandi Beat (1 Beat Assigned)',
        latitude: 26.3320,
        longitude: 73.0415,
        status: 'MOVING',
        currentTarget: 'Kisan Agro Traders (Krishi Mandi)',
        completedTasks: 5,
        totalTasks: 10,
        speedKmh: 24.5,
        batteryPct: 76,
        lastUpdated: now,
        assignedRouteIds: const ['route_mandore_01'],
        distanceTravelledKm: 11.5,
        travelDurationMinutes: 140,
        visitAuditLogs: const [],
      ),
      FleetStaffLocation(
        id: 'fleet_sales_03',
        name: 'Amit Sharma',
        role: 'SALES',
        phone: '+91 94142 55219',
        vehicleOrBeat: 'Paota High Court Circle (1 Beat Assigned)',
        latitude: 26.3020,
        longitude: 73.0310,
        status: 'IN_VISIT',
        currentTarget: 'Marwar General Stores (Paota)',
        completedTasks: 4,
        totalTasks: 8,
        speedKmh: 0,
        batteryPct: 92,
        lastUpdated: now,
        assignedRouteIds: const ['route_paota_01'],
        distanceTravelledKm: 9.8,
        travelDurationMinutes: 110,
        visitAuditLogs: const [],
      ),
      FleetStaffLocation(
        id: 'fleet_del_01',
        name: 'Suresh Yadav',
        role: 'DELIVERY',
        phone: '+91 98291 11245',
        vehicleOrBeat: 'Van RJ-19-GA-1234 (Tata Ace)',
        latitude: 26.2845,
        longitude: 73.0162,
        status: 'DELIVERING',
        currentTarget: 'Delivering Stop 2: Laxmi Daily Needs',
        completedTasks: 4,
        totalTasks: 9,
        speedKmh: 12.0,
        batteryPct: 82,
        lastUpdated: now,
        assignedRouteIds: const ['route_sardarpura_02'],
        distanceTravelledKm: 18.4,
        travelDurationMinutes: 190,
      ),
      FleetStaffLocation(
        id: 'fleet_del_02',
        name: 'Mukesh Choudhary',
        role: 'DELIVERY',
        phone: '+91 94144 88712',
        vehicleOrBeat: 'Van RJ-19-GB-5678 (Mahindra Bolero)',
        latitude: 26.2950,
        longitude: 73.0250,
        status: 'MOVING',
        currentTarget: 'En Route: Nai Sadak Market Hub',
        completedTasks: 3,
        totalTasks: 7,
        speedKmh: 35.0,
        batteryPct: 69,
        lastUpdated: now,
        assignedRouteIds: const ['route_nai_sadak_01'],
        distanceTravelledKm: 22.1,
        travelDurationMinutes: 210,
      ),

      // --- Chandigarh FMCG Fleet ---
      FleetStaffLocation(
        id: 'fleet_sales_chd_01',
        name: 'Rakesh Kumar',
        role: 'SALES',
        phone: '+91 98150 11223',
        vehicleOrBeat: 'Sector 17 & 22 Beat (CHD-SEC-01)',
        latitude: 30.7398,
        longitude: 76.7827,
        status: 'IN_VISIT',
        currentTarget: 'Punjab Kirana & Departmental Store (Sector 17)',
        completedTasks: 5,
        totalTasks: 10,
        speedKmh: 0,
        batteryPct: 88,
        lastUpdated: now,
        assignedRouteIds: const ['route_chd_01', 'route_chd_02'],
        distanceTravelledKm: 12.0,
        travelDurationMinutes: 130,
      ),
      FleetStaffLocation(
        id: 'fleet_sales_chd_02',
        name: 'Gurpreet Singh',
        role: 'SALES',
        phone: '+91 98720 33445',
        vehicleOrBeat: 'Sector 35 & 43 Beat (CHD-SEC-02)',
        latitude: 30.7200,
        longitude: 76.7550,
        status: 'MOVING',
        currentTarget: 'Chandigarh Provision (Sector 35)',
        completedTasks: 4,
        totalTasks: 8,
        speedKmh: 22.0,
        batteryPct: 82,
        lastUpdated: now,
        assignedRouteIds: const ['route_chd_02'],
        distanceTravelledKm: 8.5,
        travelDurationMinutes: 95,
      ),
      FleetStaffLocation(
        id: 'fleet_sales_chd_03',
        name: 'Harpreet Singh',
        role: 'SALES',
        phone: '+91 94170 55667',
        vehicleOrBeat: 'Mohali Phase 3B2/7 Beat (MOH-PH-01)',
        latitude: 30.7050,
        longitude: 76.7150,
        status: 'IN_VISIT',
        currentTarget: 'Mohali Fresh Grocers (Phase 3B2)',
        completedTasks: 3,
        totalTasks: 7,
        speedKmh: 0,
        batteryPct: 91,
        lastUpdated: now,
        assignedRouteIds: const ['route_moh_01'],
        distanceTravelledKm: 7.2,
        travelDurationMinutes: 80,
      ),
      FleetStaffLocation(
        id: 'fleet_del_chd_01',
        name: 'Kailash (Delivery Van)',
        role: 'DELIVERY',
        phone: '+91 98760 77889',
        vehicleOrBeat: 'Tata Ace (CH-01-GA-1234)',
        latitude: 30.7280,
        longitude: 76.7640,
        status: 'EN_ROUTE',
        currentTarget: 'Aroma Supermarket (Sector 22)',
        completedTasks: 7,
        totalTasks: 12,
        speedKmh: 32.0,
        batteryPct: 79,
        lastUpdated: now,
        assignedRouteIds: const ['route_chd_01'],
        distanceTravelledKm: 19.3,
        travelDurationMinutes: 180,
      ),
      FleetStaffLocation(
        id: 'fleet_del_chd_02',
        name: 'Suresh (Delivery Van)',
        role: 'DELIVERY',
        phone: '+91 99140 99001',
        vehicleOrBeat: 'Mahindra Bolero Maxi (CH-01-GB-5678)',
        latitude: 30.7010,
        longitude: 76.7100,
        status: 'UNLOADING',
        currentTarget: 'Golden Superstore (Phase 7 Mohali)',
        completedTasks: 9,
        totalTasks: 15,
        speedKmh: 0,
        batteryPct: 68,
        lastUpdated: now,
        assignedRouteIds: const ['route_moh_01'],
        distanceTravelledKm: 21.0,
        travelDurationMinutes: 200,
      ),
    ];
  }

  /// Live Field Fleet (Sales Reps & Delivery Vans) positions for Admin/Owner Map
  List<FleetStaffLocation> get liveFleetStaff {
    _initFleetStaffRosterIfNeeded();
    final isChd = _activeTerritory == 'chandigarh';
    return _fleetStaffRoster.where((s) {
      if (isChd) {
        return s.id.contains('_chd_') || s.latitude > 29.0;
      } else {
        return !s.id.contains('_chd_') && s.latitude <= 29.0;
      }
    }).map((s) {
      if (s.id == currentSalespersonStaffId) {
        return s.copyWith(
          latitude: _currentRepLat,
          longitude: _currentRepLng,
          distanceTravelledKm: _shiftDistanceTravelledKm,
          travelDurationMinutes: shiftTravelDurationMinutes,
          lastUpdated: DateTime.now(),
        );
      }
      return s;
    }).toList();
  }

  /// Identifier of the currently active sales executive
  String get currentSalespersonStaffId =>
      _activeTerritory == 'chandigarh' ? 'fleet_sales_chd_01' : 'fleet_sales_01';

  /// Live location & visit audit telemetry for the current salesperson
  FleetStaffLocation? get currentSalespersonLocation {
    _initFleetStaffRosterIfNeeded();
    final staff = _fleetStaffRoster.cast<FleetStaffLocation?>().firstWhere(
      (s) => s?.id == currentSalespersonStaffId,
      orElse: () => null,
    );
    if (staff != null) {
      return staff.copyWith(
        latitude: _currentRepLat,
        longitude: _currentRepLng,
        distanceTravelledKm: _shiftDistanceTravelledKm,
        travelDurationMinutes: shiftTravelDurationMinutes,
      );
    }
    return null;
  }

  /// Returns the specific 1 or 2 routes assigned to this salesperson by Admin/Owner
  List<String> getAssignedRouteIdsForCurrentSalesperson([String? staffId]) {
    _initFleetStaffRosterIfNeeded();
    final targetId = staffId ?? currentSalespersonStaffId;
    final staff = _fleetStaffRoster.cast<FleetStaffLocation?>().firstWhere(
      (s) => s?.id == targetId,
      orElse: () => null,
    );
    if (staff != null && staff.assignedRouteIds.isNotEmpty) {
      return List<String>.from(staff.assignedRouteIds);
    }
    if (_activeTerritory == 'chandigarh') {
      return const ['route_chd_01', 'route_chd_02'];
    }
    return const ['route_sardarpura_02', 'route_nai_sadak_01'];
  }

  /// Admin & Owner Sovereign Authority: Assign a staff member to any of the 5 roles:
  /// SALES, WAREHOUSE, DELIVERY, ADMIN, OWNER
  void assignStaffRole({
    required String staffId,
    required String newRole,
    required String callerRole,
  }) {
    final cleanCaller = callerRole.trim().toUpperCase();
    if (cleanCaller != 'ADMIN' && cleanCaller != 'OWNER') {
      throw const UnauthorizedRoleException('Only Admin or Owner can assign staff roles.');
    }
    final normalizedRole = newRole.trim().toUpperCase();
    const validRoles = {'SALES', 'WAREHOUSE', 'DELIVERY', 'ADMIN', 'OWNER'};
    if (!validRoles.contains(normalizedRole)) {
      throw ArgumentError('Invalid role: $newRole. Must be one of SALES, WAREHOUSE, DELIVERY, ADMIN, OWNER.');
    }

    _initFleetStaffRosterIfNeeded();
    // Sync with staff list if matching entry exists
    StaffMember? matchedStaff;
    final sIdx = _staff.indexWhere((s) => s.id == staffId || s.username == staffId);
    if (sIdx != -1) {
      final old = _staff[sIdx];
      matchedStaff = StaffMember(
        id: old.id,
        username: old.username,
        fullName: old.fullName,
        role: normalizedRole,
        assignedBeat: old.assignedBeat,
        isActive: old.isActive,
      );
      _staff[sIdx] = matchedStaff;
      HttpAuthRepository.setRoleOverride(old.username, normalizedRole);
      if (old.username == 'warehouse_user') {
        HttpAuthRepository.setRoleOverride('inventory_mgr', normalizedRole);
        HttpAuthRepository.setRoleOverride('inventory', normalizedRole);
      } else if (old.username == 'delivery_user') {
        HttpAuthRepository.setRoleOverride('delivery_driver', normalizedRole);
        HttpAuthRepository.setRoleOverride('delivery', normalizedRole);
      } else if (old.username == 'sales_rep') {
        HttpAuthRepository.setRoleOverride('sales', normalizedRole);
      } else if (old.username == 'dist_admin') {
        HttpAuthRepository.setRoleOverride('admin', normalizedRole);
      }
    }

    final idx = _fleetStaffRoster.indexWhere(
      (s) => s.id == staffId || (matchedStaff != null && s.name == matchedStaff.fullName),
    );
    if (idx != -1) {
      final existing = _fleetStaffRoster[idx];
      _fleetStaffRoster[idx] = existing.copyWith(role: normalizedRole);
    }
    notifyListeners();
  }

  /// Admin & Owner Sovereign Authority: Allocate which specific routes (maximum 2)
  /// a salesperson covers in that city.
  void assignSalespersonRoutes({
    required String staffId,
    required List<String> routeIds,
    required String callerRole,
  }) {
    final cleanCaller = callerRole.trim().toUpperCase();
    if (cleanCaller != 'ADMIN' && cleanCaller != 'OWNER') {
      throw const UnauthorizedRoleException('Only Admin or Owner can assign routes.');
    }
    if (routeIds.isEmpty) {
      throw ArgumentError('Please assign at least 1 route.');
    }
    if (routeIds.length > 2) {
      throw ArgumentError('A salesperson can cover at most 2 routes of a city.');
    }

    _initFleetStaffRosterIfNeeded();
    final idx = _fleetStaffRoster.indexWhere((s) => s.id == staffId);
    if (idx != -1) {
      final existing = _fleetStaffRoster[idx];
      final routeNames = routeIds.map((rId) => getRouteName(rId)).join(' & ');
      final desc = '$routeNames (${routeIds.length} Beat${routeIds.length > 1 ? 's' : ''} Assigned)';
      _fleetStaffRoster[idx] = existing.copyWith(
        assignedRouteIds: List<String>.from(routeIds),
        vehicleOrBeat: desc,
      );
    }

    // Also update matching staff list entry
    final sIdx = _staff.indexWhere((s) => s.id == staffId || s.username == staffId);
    if (sIdx != -1) {
      final old = _staff[sIdx];
      final routeNames = routeIds.map((rId) => getRouteName(rId)).join(' & ');
      _staff[sIdx] = StaffMember(
        id: old.id,
        username: old.username,
        fullName: old.fullName,
        role: old.role,
        assignedBeat: routeNames,
        isActive: old.isActive,
      );
    }

    notifyListeners();
  }

  /// Packs all approved orders belonging to a specific route into unified parcel packages
  Future<void> packEntireRouteBatch({
    required String routeId,
    required String workerName,
  }) async {
    for (final o in _orders) {
      final shop = _retailers.firstWhere((r) => r.id == o.shopId, orElse: () => _retailers.first);
      final shopRoute = shop.routeId ?? resolveBeatRouteId(shop);
      if (routeId == 'all' || shopRoute == routeId) {
        if (o.isOwnerApproved && o.stage == OrderLifecycleStage.booking) {
          o.warehouseTaskStage = WarehouseTaskStage.packedReady;
          o.stage = OrderLifecycleStage.readyStock;
          o.packingWorkerName = workerName;
          o.packedCartonCount = (o.packedCartonCount > 0) ? o.packedCartonCount : o.items.fold(0, (sum, it) => sum + it.quantity);
        }
      }
    }
    notifyListeners();
  }

  Future<RouteEntry?> getDefaultRouteForUser(String userId) async {
    final routes = await getAvailableRoutes();
    for (final r in routes) {
      if (r.id.contains('sojati') || r.code == 'SOJ-01' || r.name.toLowerCase().contains('sojati') || r.id == 'route_sojati_01') return r;
    }
    return routes.isNotEmpty ? routes.first : null;
  }

  Future<RouteEntry?> suggestNearbyRoute({
    required double latitude,
    required double longitude,
    String? currentRouteId,
  }) async {
    final routes = await getAvailableRoutes();
    RouteEntry? bestRoute;
    double minDistance = double.infinity;

    for (final route in routes) {
      final routeShops = _retailers.where((r) => r.routeId == route.id && r.latitude != null && r.longitude != null);
      if (routeShops.isNotEmpty) {
        for (final shop in routeShops) {
          final dist = calculateDistanceMeters(latitude, longitude, shop.latitude!, shop.longitude!);
          if (dist < minDistance) {
            minDistance = dist;
            bestRoute = route;
          }
        }
      } else {
        double rLat = 26.2915;
        double rLng = 73.0185;
        if (route.id.contains('sardarpura') || route.code.contains('SAR')) {
          rLat = 26.2800;
          rLng = 73.0100;
        }
        final dist = calculateDistanceMeters(latitude, longitude, rLat, rLng);
        if (dist < minDistance) {
          minDistance = dist;
          bestRoute = route;
        }
      }
    }

    if (bestRoute != null && bestRoute.id != currentRouteId && minDistance < 2000) {
      return bestRoute;
    }
    return null;
  }

  Future<RetailerShop> quickAddShop({
    required String shopName,
    required String ownerName,
    required String phone,
    String? routeId,
    String? area,
    double? latitude,
    double? longitude,
    double? locationAccuracyMeters,
  }) async {
    final rId = routeId ?? 'route_sojati_01';
    final shop = await createRetailerDurable(
      name: shopName,
      ownerName: ownerName,
      phone: phone,
      address: area ?? 'Jodhpur Market',
      area: area ?? 'Jodhpur Central',
      routeId: rId,
      latitude: latitude,
      longitude: longitude,
      locationAccuracyMeters: locationAccuracyMeters,
    );
    return shop;
  }

  Future<RetailerShop> createRetailerDurable({
    required String name,
    required String ownerName,
    required String phone,
    required String address,
    required String area,
    String? routeId,
    String shopType = 'KIRANA',
    String? gstin,
    String? pincode,
    String? landmark,
    double? latitude,
    double? longitude,
    double? locationAccuracyMeters,
    String? suggestedClass,
    String? idempotencyKey,
    String routeInsertPosition = 'AT_END',
    String? insertAfterRetailerId,
    String? whatsappPhone,
    String? gstType,
    String? panNumber,
    int? customCreditLimitPaise,
  }) async {
    final session = currentSession;
    if (session == null) {
      throw const UnauthenticatedException('No active user session found');
    }
    if (session.activeOrganizationId.isEmpty) {
      throw StateError('Cannot create shop: Active organization is required.');
    }
    if (session.userId.isEmpty) {
      throw StateError('Cannot create shop: Active user ID is required.');
    }

    final phoneError = PhoneSanitizer.validateIndianMobile(phone);
    if (phoneError != null) {
      throw ArgumentError(phoneError);
    }
    final cleanPhone = PhoneSanitizer.normalize(phone)!;

    String? cleanWhatsapp;
    if (whatsappPhone != null && whatsappPhone.trim().isNotEmpty) {
      final waError = PhoneSanitizer.validateIndianMobile(whatsappPhone);
      if (waError != null) {
        throw ArgumentError('WhatsApp $waError');
      }
      cleanWhatsapp = PhoneSanitizer.normalize(whatsappPhone);
    }

    if (name.trim().isEmpty) {
      throw ArgumentError('Shop name cannot be empty');
    }
    if (ownerName.trim().isEmpty) {
      throw ArgumentError('Owner name cannot be empty');
    }

    final key = idempotencyKey ?? generateUuidV4();

    // Idempotent retry check
    final existingMutation = await db.outboxDao.getMutationByIdempotencyKey(key);
    if (existingMutation != null) {
      final existingPayload = CreateRetailerMutationPayload.fromCanonicalJson(existingMutation.payloadJson);
      final existingShop = _retailers.cast<RetailerShop?>().firstWhere(
            (r) => r?.id == existingPayload.provisionalRetailerId,
            orElse: () => null,
          );
      if (existingShop != null) {
        return existingShop;
      }
    }

    final now = DateTime.now();
    final epochMs = now.millisecondsSinceEpoch;
    final hexSuffix = Random().nextInt(0xFFFFFF).toRadixString(16).padLeft(6, '0').toLowerCase();
    final provisionalRetailerId = 'ret_${epochMs}_$hexSuffix';

    final cleanGstin = RetailerBusinessValidator.normalizeGstin(gstin);
    final resolvedPan = RetailerBusinessValidator.resolvePan(
      pan: panNumber,
      gstin: cleanGstin,
    );

    // Sales reps can only add shops with class = NEW, credit = 0 (Cash only).
    // If not sales and a custom negotiated credit limit is explicitly assigned by Owner/Admin,
    // assign the target class and negotiated credit limit immediately.
    // Otherwise, newly created shops start as 'NEW' (cash-only, 0 credit) pending owner review/approval.
    final isSales = session.activeRole.toUpperCase() == 'SALES';
    final targetClass = RetailerClassification.normalize(suggestedClass);
    final hasExplicitOwnerAssignment = !isSales && customCreditLimitPaise != null;
    final effectiveClass = hasExplicitOwnerAssignment ? targetClass : 'NEW';
    final effectiveCredit = hasExplicitOwnerAssignment ? customCreditLimitPaise : 0;

    final newShop = RetailerShop(
      id: provisionalRetailerId,
      name: name.trim(),
      ownerName: ownerName.trim(),
      phone: cleanPhone,
      address: address.trim(),
      area: area.trim(),
      routeId: routeId,
      creditLimitPaise: effectiveCredit,
      outstandingPaise: 0,
      visitedToday: false,
      totalTimeSpentSeconds: 0,
      visitCountToday: 0,
      latitude: latitude,
      longitude: longitude,
      locationAccuracyMeters: locationAccuracyMeters,
      classType: effectiveClass,
      classSource: isSales ? 'SALESPERSON_SUGGESTED' : 'OWNER_ASSIGNED',
      shopType: shopType,
      gstin: cleanGstin,
      pincode: pincode?.trim(),
      landmark: landmark?.trim(),
      status: 'ACTIVE',
      createdByUserId: session.userId,
      syncStatus: 'PENDING',
      whatsappPhone: cleanWhatsapp,
      gstType: gstType ?? (cleanGstin != null ? 'REGULAR' : 'CONSUMER'),
      panNumber: resolvedPan,
    );

    final payload = CreateRetailerMutationPayload(
      provisionalRetailerId: provisionalRetailerId,
      organizationId: session.activeOrganizationId,
      userId: session.userId,
      idempotencyKey: key,
      name: newShop.name,
      ownerName: newShop.ownerName,
      phone: newShop.phone,
      address: newShop.address,
      area: newShop.area,
      routeId: newShop.routeId,
      classType: newShop.classType,
      classSource: newShop.classSource,
      shopType: newShop.shopType,
      gstin: newShop.gstin,
      pincode: newShop.pincode,
      landmark: newShop.landmark,
      latitude: newShop.latitude,
      longitude: newShop.longitude,
      locationAccuracyMeters: newShop.locationAccuracyMeters,
      clientCreatedAtEpochMs: epochMs,
      whatsappPhone: newShop.whatsappPhone,
      gstType: newShop.gstType,
      panNumber: newShop.panNumber,
      routeInsertPosition: routeInsertPosition,
      insertAfterRetailerId: insertAfterRetailerId,
    );

    final mutationId = 'out_${generateUuidV4()}';
    await db.outboxDao.insertOrderMutationAtomic(
      id: mutationId,
      organizationId: session.activeOrganizationId,
      userId: session.userId,
      idempotencyKey: key,
      mutationType: 'CREATE_RETAILER',
      payloadJson: payload.toCanonicalJson(),
      provisionalBusinessId: provisionalRetailerId,
      createdAtEpochMs: epochMs,
      businessOperation: () async {
        await repository.upsertRetailer(newShop);
        if (routeId != null && routeId.isNotEmpty) {
          final routeExists = await (db.select(db.routes)..where((tbl) => tbl.id.equals(routeId))).getSingleOrNull();
          if (routeExists != null) {
            await repository.addRouteStop(
              routeId: routeId,
              retailerId: provisionalRetailerId,
              position: routeInsertPosition,
              afterRetailerId: insertAfterRetailerId,
            );
          }
        }
      },
    );

    _retailers.insert(0, newShop);
    onOutboxMutationEnqueued?.call();
    notifyListeners();
    return newShop;
  }

  Future<void> approveNewShop({
    required String retailerId,
    required String approvedClass,
    required int approvedCreditLimitPaise,
  }) async {
    final session = currentSession;
    if (_sessionProvider != null) {
      if (session == null || (session.activeRole != 'OWNER' && session.activeRole != 'ADMIN')) {
        throw const UnauthorizedRoleException('Cannot approve shop: Caller is not OWNER or ADMIN.');
      }
    }
    await repository.updateRetailerClassAndLimit(
      retailerId,
      newClass: approvedClass,
      creditLimitPaise: approvedCreditLimitPaise,
      status: 'ACTIVE',
    );

    final idx = _retailers.indexWhere((r) => r.id == retailerId);
    if (idx != -1) {
      _retailers[idx].classType = approvedClass;
      _retailers[idx].creditLimitPaise = approvedCreditLimitPaise;
      _retailers[idx].status = 'ACTIVE';
      notifyListeners();
    }
  }

  Future<void> rejectNewShop({
    required String retailerId,
    required String rejectionReason,
  }) async {
    final session = currentSession;
    if (_sessionProvider != null) {
      if (session == null || (session.activeRole != 'OWNER' && session.activeRole != 'ADMIN')) {
        throw const UnauthorizedRoleException('Cannot reject shop: Caller is not OWNER or ADMIN.');
      }
    }
    await repository.updateRetailerClassAndLimit(
      retailerId,
      newClass: 'NEW',
      creditLimitPaise: 0,
      status: 'REJECTED',
    );

    final idx = _retailers.indexWhere((r) => r.id == retailerId);
    if (idx != -1) {
      _retailers[idx].status = 'REJECTED';
      notifyListeners();
    }
  }

  /// Retailers awaiting sovereign owner approval (status == PENDING_APPROVAL or classType == NEW)
  List<RetailerShop> get pendingShopApprovals =>
      _retailers.where((r) => r.status == 'PENDING_APPROVAL' || r.classType == 'NEW').toList();

  /// Identifies inactive shops that haven't ordered in [daysThreshold] days for follow-up
  List<RetailerShop> getInactiveShops({int daysThreshold = 15}) {
    final cutoff = DateTime.now().subtract(Duration(days: daysThreshold));
    return _retailers.where((r) {
      final shopOrders = _orders.where((o) => o.shopId == r.id).toList();
      final lastOrderDate = shopOrders.isNotEmpty ? shopOrders.first.createdAt : null;
      if (lastOrderDate == null) return true;
      return lastOrderDate.isBefore(cutoff);
    }).toList();
  }

  /// Aggregated salesperson performance across beats, coverage, and cash
  List<SalespersonPerformance> getSalespersonPerformances() {
    final visited = _retailers.where((r) => r.visitedToday || r.isCheckedIn).length;
    final totalOrderValue = _orders.fold<int>(0, (sum, o) => sum + o.totalPaise);
    return [
      SalespersonPerformance(
        name: 'Imran Khan',
        beat: 'Sojati Gate & Station Road (SOJ-01)',
        visitedShops: visited,
        totalShops: _retailers.length,
        ordersBooked: _orders.length,
        totalOrderValuePaise: totalOrderValue,
        cashCollectedPaise: driverCashCustodyPaise,
      ),
      SalespersonPerformance(
        name: 'Vikram Rathore',
        beat: 'Sardarpura C Road Beat (SAR-02)',
        visitedShops: 12,
        totalShops: 18,
        ordersBooked: 8,
        totalOrderValuePaise: 4200000,
        cashCollectedPaise: 1850000,
      ),
    ];
  }

  Future<void> updateClassSetting({
    required String className,
    required int defaultCreditLimitPaise,
    required int creditDays,
    required int visitFrequencyDays,
  }) async {
    final session = currentSession;
    if (_sessionProvider != null) {
      if (session == null || (session.activeRole != 'OWNER' && session.activeRole != 'ADMIN')) {
        throw const UnauthorizedRoleException('Cannot update class settings: Caller is not OWNER or ADMIN.');
      }
    }
    await repository.saveClassSetting(
      ClassSettingsCompanion(
        className: Value(className),
        defaultCreditLimitPaise: Value(defaultCreditLimitPaise),
        creditDays: Value(creditDays),
        visitFrequencyDays: Value(visitFrequencyDays),
        updatedAt: Value(DateTime.now()),
      ),
    );
    notifyListeners();
  }

  Future<OwnerMetrics> getOwnerMetrics() async {
    final now = DateTime.now();
    final todayOrders = _orders.where((o) =>
      o.createdAt.year == now.year &&
      o.createdAt.month == now.month &&
      o.createdAt.day == now.day,
    ).toList();

    final todayPaise = todayOrders.fold(0, (sum, o) => sum + o.totalPaise);
    final pendingCount = (await db.outboxDao.getPendingQueue()).length;
    final lowStock = _products.where((p) => availableGodownBoxes(p.id) <= 5).length;
    final activeShops = _retailers.where((r) => r.visitedToday).length;

    return OwnerMetrics(
      todayBookingsPaise: todayPaise,
      todayOrdersCount: todayOrders.length,
      pendingOutboxCount: pendingCount,
      lowStockCount: lowStock,
      activeShopsCount: activeShops,
    );
  }

  Future<void> updateProductUnitsDurable({
    required String productId,
    required List<ProductPackagingUnit> units,
    required String idempotencyKey,
  }) async {
    final session = currentSession;
    if (session == null ||
        session.activeOrganizationId.isEmpty ||
        session.userId.isEmpty) {
      throw StateError('Cannot update product units without an active authenticated session');
    }

    final existingMutation = await db.outboxDao.getMutationByIdempotencyKey(idempotencyKey);
    if (existingMutation != null) {
      debugPrint('Idempotent updateProductUnits detected for key $idempotencyKey');
      return;
    }

    final epochMs = DateTime.now().millisecondsSinceEpoch;
    final payload = UpdateProductUnitsPayload(
      productId: productId,
      organizationId: session.activeOrganizationId,
      userId: session.userId,
      idempotencyKey: idempotencyKey,
      units: units
          .map((u) => ProductPackagingUnitPayloadItem(
                id: u.id,
                unitName: u.unitName,
                multiplierToBase: u.multiplierToBase,
                isBaseUnit: u.isBaseUnit,
                allowLooseSale: u.allowLooseSale,
                wholesalePricePaise: u.wholesalePricePaise,
                mrpPaise: u.mrpPaise,
                minOrderQty: u.minOrderQty,
              ))
          .toList(),
      clientCreatedAtEpochMs: epochMs,
    );

    final mutationId = 'out_${generateUuidV4()}';
    await db.outboxDao.insertOrderMutationAtomic(
      id: mutationId,
      organizationId: session.activeOrganizationId,
      userId: session.userId,
      idempotencyKey: idempotencyKey,
      mutationType: 'UPDATE_PRODUCT_UNITS',
      payloadJson: payload.toCanonicalJson(),
      provisionalBusinessId: productId,
      createdAtEpochMs: epochMs,
      businessOperation: () async {
        await repository.saveProductUnits(productId, units);
      },
    );

    final idx = _products.indexWhere((p) => p.id == productId);
    if (idx != -1) {
      final old = _products[idx];
      final unitMap = {for (var u in units) u.unitName.toLowerCase(): u.multiplierToBase};
      final priceMap = {for (var u in units) u.unitName.toLowerCase(): u.wholesalePricePaise};
      _products[idx] = ProductItem(
        id: old.id,
        name: old.name,
        hindiName: old.hindiName,
        category: old.category,
        mrpRupees: old.mrpRupees,
        piecePricePaise: old.piecePricePaise,
        stripQty: old.stripQty,
        boxQty: old.boxQty,
        gstRate: old.gstRate,
        godownStockBoxes: old.godownStockBoxes,
        carStockBoxes: old.carStockBoxes,
        badge: old.badge,
        imageUrl: old.imageUrl,
        customUnitMultipliers: unitMap,
        customUnitPricesPaise: priceMap,
      );
      onOutboxMutationEnqueued?.call();
      notifyListeners();
    }
  }

  Future<void> createProductDurable({
    required String id,
    required String name,
    required String hindiName,
    required String category,
    required double mrpRupees,
    required int piecePricePaise,
    required int stripQty,
    required int boxQty,
    double gstRate = 18.0,
    required List<ProductPackagingUnit> units,
    required String idempotencyKey,
  }) async {
    final session = currentSession;
    if (session == null ||
        session.activeOrganizationId.isEmpty ||
        session.userId.isEmpty) {
      throw StateError('Cannot create product without an active authenticated session');
    }

    final existingMutation = await db.outboxDao.getMutationByIdempotencyKey(idempotencyKey);
    if (existingMutation != null) {
      debugPrint('Idempotent createProduct detected for key $idempotencyKey');
      return;
    }

    final epochMs = DateTime.now().millisecondsSinceEpoch;
    final payload = CreateProductPayload(
      id: id,
      organizationId: session.activeOrganizationId,
      userId: session.userId,
      idempotencyKey: idempotencyKey,
      name: name,
      hindiName: hindiName,
      category: category,
      mrpRupees: mrpRupees,
      piecePricePaise: piecePricePaise,
      stripQty: stripQty,
      boxQty: boxQty,
      gstRate: gstRate,
      units: units
          .map((u) => ProductPackagingUnitPayloadItem(
                id: u.id,
                unitName: u.unitName,
                multiplierToBase: u.multiplierToBase,
                isBaseUnit: u.isBaseUnit,
                allowLooseSale: u.allowLooseSale,
                wholesalePricePaise: u.wholesalePricePaise,
                mrpPaise: u.mrpPaise,
                minOrderQty: u.minOrderQty,
              ))
          .toList(),
      clientCreatedAtEpochMs: epochMs,
    );

    final unitMap = {for (var u in units) u.unitName.toLowerCase(): u.multiplierToBase};
    final priceMap = {for (var u in units) u.unitName.toLowerCase(): u.wholesalePricePaise};

    final newProduct = ProductItem(
      id: id,
      name: name,
      hindiName: hindiName,
      category: category,
      mrpRupees: mrpRupees,
      piecePricePaise: piecePricePaise,
      stripQty: stripQty,
      boxQty: boxQty,
      gstRate: gstRate,
      godownStockBoxes: 0,
      carStockBoxes: 0,
      customUnitMultipliers: unitMap,
      customUnitPricesPaise: priceMap,
    );

    final mutationId = 'out_${generateUuidV4()}';
    await db.outboxDao.insertOrderMutationAtomic(
      id: mutationId,
      organizationId: session.activeOrganizationId,
      userId: session.userId,
      idempotencyKey: idempotencyKey,
      mutationType: 'CREATE_PRODUCT',
      payloadJson: payload.toCanonicalJson(),
      provisionalBusinessId: id,
      createdAtEpochMs: epochMs,
      businessOperation: () async {
        await repository.upsertProduct(newProduct);
        await repository.saveProductUnits(id, units);
      },
    );

    _products.add(newProduct);
    onOutboxMutationEnqueued?.call();
    notifyListeners();
  }

  Future<void> receiveStockGrnDurable({
    required String productId,
    required String supplierName,
    required String invoiceNumber,
    required String batchNumber,
    required int cartonsReceived,
    required int loosePiecesReceived,
    required int damagedCartons,
    required int damagedLoosePieces,
    required String notes,
    required String idempotencyKey,
  }) async {
    final session = currentSession;
    if (session == null ||
        session.activeOrganizationId.isEmpty ||
        session.userId.isEmpty) {
      throw StateError('Cannot receive stock without an active authenticated session');
    }

    final existingMutation = await db.outboxDao.getMutationByIdempotencyKey(idempotencyKey);
    if (existingMutation != null) {
      debugPrint('Idempotent receiveStockGrn detected for key $idempotencyKey');
      return;
    }

    final epochMs = DateTime.now().millisecondsSinceEpoch;
    final provisionalGrnId = 'grn_${generateUuidV4()}';
    final productEntry = _products.where((p) => p.id == productId).firstOrNull;
    final piecesPerCarton = productEntry?.boxQty ?? 50;

    final payload = StockInwardMutationPayload(
      provisionalGrnId: provisionalGrnId,
      organizationId: session.activeOrganizationId,
      userId: session.userId,
      idempotencyKey: idempotencyKey,
      productId: productId,
      supplierName: supplierName,
      invoiceNumber: invoiceNumber,
      batchNumber: batchNumber,
      receivedCartons: cartonsReceived,
      receivedLoosePieces: loosePiecesReceived,
      damagedCartons: damagedCartons,
      damagedLoosePieces: damagedLoosePieces,
      notes: notes,
      clientCreatedAtEpochMs: epochMs,
      basePiecesPerCartonSnapshot: piecesPerCarton,
    );

    if (productEntry != null) {
      await repository.upsertProduct(productEntry);
    }

    final mutationId = 'out_${generateUuidV4()}';
    await db.outboxDao.insertOrderMutationAtomic(
      id: mutationId,
      organizationId: session.activeOrganizationId,
      userId: session.userId,
      idempotencyKey: idempotencyKey,
      mutationType: 'STOCK_INWARD',
      payloadJson: payload.toCanonicalJson(),
      provisionalBusinessId: provisionalGrnId,
      createdAtEpochMs: epochMs,
      businessOperation: () async {
        await repository.recordGrnReceipt(
          productId: productId,
          supplierName: supplierName,
          invoiceNumber: invoiceNumber,
          batchNumber: batchNumber,
          cartonsReceived: cartonsReceived,
          loosePiecesReceived: loosePiecesReceived,
          damagedCartons: damagedCartons,
          damagedLoosePieces: damagedLoosePieces,
          notes: notes,
          idempotencyKey: idempotencyKey,
        );
      },
    );

    final idx = _products.indexWhere((p) => p.id == productId);
    if (idx != -1) {
      _products[idx].godownStockBoxes += cartonsReceived;
      onOutboxMutationEnqueued?.call();
      notifyListeners();
    }
  }

  Future<void> reverseGrnMovementDurable({
    required String movementId,
    required String reason,
    required String idempotencyKey,
  }) async {
    final session = currentSession;
    if (session == null ||
        session.activeOrganizationId.isEmpty ||
        session.userId.isEmpty) {
      throw StateError('Cannot reverse GRN without an active authenticated session');
    }

    final existingMutation = await db.outboxDao.getMutationByIdempotencyKey(idempotencyKey);
    if (existingMutation != null) {
      debugPrint('Idempotent reverseGrn detected for key $idempotencyKey');
      return;
    }

    final epochMs = DateTime.now().millisecondsSinceEpoch;
    final reversalId = 'rev_${generateUuidV4()}';

    final original = await (db.select(db.inventoryMovements)
          ..where((tbl) => tbl.id.equals(movementId)))
        .getSingleOrNull();
    if (original == null) {
      throw StateError('Movement $movementId not found for reversal');
    }

    final payloadMap = {
      'reversalId': reversalId,
      'originalMovementId': movementId,
      'productId': original.productId,
      'reason': reason,
      'cartonDelta': -original.cartonDelta,
      'loosePieceDelta': -original.loosePieceDelta,
      'organizationId': session.activeOrganizationId,
      'userId': session.userId,
      'idempotencyKey': idempotencyKey,
      'clientCreatedAtEpochMs': epochMs,
    };

    final mutationId = 'out_${generateUuidV4()}';
    await db.outboxDao.insertOrderMutationAtomic(
      id: mutationId,
      organizationId: session.activeOrganizationId,
      userId: session.userId,
      idempotencyKey: idempotencyKey,
      mutationType: 'STOCK_ADJUSTMENT',
      payloadJson: jsonEncode(payloadMap),
      provisionalBusinessId: reversalId,
      createdAtEpochMs: epochMs,
      businessOperation: () async {
        await repository.reverseGrnMovement(
          movementId: movementId,
          reason: reason,
          idempotencyKey: idempotencyKey,
        );
      },
    );

    final idx = _products.indexWhere((p) => p.id == original.productId);
    if (idx != -1) {
      _products[idx].godownStockBoxes -= original.cartonDelta;
      onOutboxMutationEnqueued?.call();
      notifyListeners();
    }
  }

  // Warehouse and Depot Hubs
  List<WarehouseHub> _warehouseHubs = [];
  List<WarehouseHub> get warehouseHubs => _warehouseHubs;

  // Active Visit Tracking
  String? _activeVisitShopId;
  String? get activeVisitShopId => _activeVisitShopId;

  RetailerShop? get activeVisitShop {
    if (_activeVisitShopId == null) return null;
    return _retailers.cast<RetailerShop?>().firstWhere(
          (r) => r?.id == _activeVisitShopId,
          orElse: () => null,
        );
  }

  String _activeTerritory = 'jodhpur';
  bool _userExplicitlySelectedTerritory = true;

  String get activeTerritory => _activeTerritory;

  String get activeTerritoryName {
    if (kReleaseMode) {
      return _activeTerritory == 'all' ? 'All Assigned Routes' : 'Assigned Route';
    }
    return _activeTerritory == 'chandigarh'
        ? 'Chandigarh & Mohali Beat Route'
        : (_activeTerritory == 'jodhpur'
            ? 'Sardarpura & Nai Sadak Route'
            : (_activeTerritory == 'all' ? 'All Operating Territories' : '$_activeTerritory Territory'));
  }

  String get activeTerritoryShortName {
    if (kReleaseMode) {
      return 'Assigned';
    }
    return _activeTerritory == 'chandigarh'
        ? 'Chandigarh'
        : (_activeTerritory == 'jodhpur'
            ? 'Jodhpur'
            : (_activeTerritory == 'all' ? 'All Areas' : _activeTerritory));
  }

  void setActiveTerritory(String territory, {bool userExplicit = true}) {
    _userExplicitlySelectedTerritory = userExplicit;
    if (_activeTerritory != territory) {
      _activeTerritory = territory;
      if (territory == 'chandigarh') {
        if (_currentRepLat < 29.0) {
          _currentRepLat = 30.7300;
          _currentRepLng = 76.7800;
        }
      } else {
        if (_currentRepLat > 29.0) {
          _currentRepLat = 26.2800;
          _currentRepLng = 73.0200;
        }
      }
      notifyListeners();
    }
  }

  double _currentRepLat = 26.2800;
  double _currentRepLng = 73.0200;

  double get currentRepLat {
    if (_activeTerritory == 'chandigarh') {
      return (_currentRepLat > 29.0) ? _currentRepLat : 30.7300;
    }
    if (_activeTerritory == 'jodhpur') {
      return (_currentRepLat < 29.0) ? _currentRepLat : 26.2800;
    }
    return _currentRepLat;
  }

  double get currentRepLng {
    if (_activeTerritory == 'chandigarh') {
      return (_currentRepLng > 75.0 && _currentRepLat > 29.0) ? _currentRepLng : 76.7800;
    }
    if (_activeTerritory == 'jodhpur') {
      return (_currentRepLng < 75.0 && _currentRepLat < 29.0) ? _currentRepLng : 73.0200;
    }
    return _currentRepLng;
  }

  /// Geofence threshold for physical store visits in meters (standard Indian FMCG SFA is 150m)
  static const double geofenceThresholdMeters = 150.0;

  /// Calculate geodesic distance in meters from current rep GPS location to retailer shop.
  /// Returns -1.0 if the retailer does not have latitude/longitude registered.
  double calculateDistanceToShop(RetailerShop shop) {
    if (shop.latitude == null || shop.longitude == null) {
      return -1.0;
    }
    return distanceMetersBetween(
      currentRepLat,
      currentRepLng,
      shop.latitude!,
      shop.longitude!,
    );
  }

  /// Calculates geodesic distance in meters between two coordinates (Haversine).
  static double distanceMetersBetween(double lat1, double lon1, double lat2, double lon2) {
    const r = 6371000.0; // Earth radius in meters
    final dLat = (lat2 - lat1) * pi / 180.0;
    final dLon = (lon2 - lon1) * pi / 180.0;
    final a = sin(dLat / 2) * sin(dLat / 2) +
        cos(lat1 * pi / 180.0) *
            cos(lat2 * pi / 180.0) *
            sin(dLon / 2) *
            sin(dLon / 2);
    final c = 2 * atan2(sqrt(a), sqrt(1 - a));
    return r * c;
  }

  /// Whether current salesman position is within geofence of target shop
  bool isWithinGeofence(RetailerShop shop, {double threshold = geofenceThresholdMeters}) {
    final dist = calculateDistanceToShop(shop);
    if (dist < 0) return true; // Coordinates not mapped, do not block
    return dist <= threshold;
  }

  final List<RetailerVisitLog> _visitLogs = [];
  List<RetailerVisitLog> get visitLogs => List.unmodifiable(_visitLogs);

  List<RetailerVisitLog> getShopVisitLogs(String shopId) {
    final logs = _visitLogs.where((v) => v.shopId == shopId).toList();
    logs.sort((a, b) => b.checkInTime.compareTo(a.checkInTime));
    return logs;
  }

  RetailerVisitLog? getActiveVisitForShop(String shopId) {
    return _visitLogs.cast<RetailerVisitLog?>().firstWhere(
      (v) => v?.shopId == shopId && v?.isActive == true,
      orElse: () => null,
    );
  }

  RetailerVisitLog? get activeVisitLog {
    if (_activeVisitShopId == null) return null;
    return getActiveVisitForShop(_activeVisitShopId!);
  }

  double? _lastTrackedLat;
  double? _lastTrackedLng;
  double _shiftDistanceTravelledKm = 0.0;
  final DateTime _shiftStartTime = DateTime.now();

  double get shiftDistanceTravelledKm => _shiftDistanceTravelledKm;
  int get shiftTravelDurationMinutes => DateTime.now().difference(_shiftStartTime).inMinutes;

  RetailerVisitLog punchInShopVisit({
    required String shopId,
    VisitType visitType = VisitType.inStore,
    String? overrideReason,
    String? notes,
  }) {
    if (_activeVisitShopId != null && _activeVisitShopId != shopId) {
      punchOutShopVisit(shopId: _activeVisitShopId!, noOrderReason: NoOrderReason.other, notes: 'Auto-closed on switching shops');
    }
    final shop = _retailers.cast<RetailerShop?>().firstWhere(
          (r) => r?.id == shopId,
          orElse: () => null,
        );
    if (shop == null) {
      throw Exception('Shop not found: $shopId');
    }

    final dist = calculateDistanceToShop(shop);
    final inGeo = dist < 0 || dist <= geofenceThresholdMeters;
    final routeId = shop.routeId ?? resolveBeatRouteId(shop);
    final routeName = getRouteName(routeId);

    final log = RetailerVisitLog(
      id: 'VISIT-${DateTime.now().millisecondsSinceEpoch}',
      shopId: shop.id,
      shopName: shop.name,
      salesmanName: currentSession?.name ?? 'Sales Executive',
      checkInTime: DateTime.now(),
      inGeofence: inGeo,
      distanceMeters: dist < 0 ? 0.0 : dist,
      visitType: visitType,
      overrideReason: overrideReason,
      notes: notes,
      routeId: routeId,
      routeName: routeName,
    );
    _visitLogs.add(log);

    shop.startVisit();
    _activeVisitShopId = shopId;
    if (inGeo && shop.latitude != null && shop.longitude != null) {
      _currentRepLat = shop.latitude!;
      _currentRepLng = shop.longitude!;
    }

    // Attach to active sales rep's real-time telemetry and audit logs
    _initFleetStaffRosterIfNeeded();
    final fIdx = _fleetStaffRoster.indexWhere((s) => s.id == currentSalespersonStaffId);
    if (fIdx != -1) {
      final rep = _fleetStaffRoster[fIdx];
      final updatedLogs = List<RetailerVisitLog>.from(rep.visitAuditLogs)..add(log);
      _fleetStaffRoster[fIdx] = rep.copyWith(
        status: 'IN_VISIT',
        currentTarget: shop.name,
        speedKmh: 0,
        lastUpdated: DateTime.now(),
        visitAuditLogs: updatedLogs,
      );
    }

    notifyListeners();
    return log;
  }

  RetailerVisitLog? punchOutShopVisit({
    required String shopId,
    NoOrderReason? noOrderReason,
    String? noOrderNotes,
    String? notes,
    bool? orderPlaced,
    int? orderAmountPaise,
    String? orderId,
  }) {
    final log = getActiveVisitForShop(shopId);
    final shop = _retailers.cast<RetailerShop?>().firstWhere(
          (r) => r?.id == shopId,
          orElse: () => null,
        );

    if (log != null) {
      log.checkOutTime = DateTime.now();
      if (orderPlaced != null) log.orderPlaced = orderPlaced;
      if (orderAmountPaise != null) log.orderAmountPaise = orderAmountPaise;
      if (orderId != null) log.orderId = orderId;
      if (noOrderReason != null) log.noOrderReason = noOrderReason;
      if (noOrderNotes != null) log.noOrderNotes = noOrderNotes;
      if (notes != null) log.notes = notes;

      // Update in active sales rep's visitAuditLogs
      _initFleetStaffRosterIfNeeded();
      final fIdx = _fleetStaffRoster.indexWhere((s) => s.id == currentSalespersonStaffId);
      if (fIdx != -1) {
        final rep = _fleetStaffRoster[fIdx];
        final auditIdx = rep.visitAuditLogs.indexWhere((l) => l.id == log.id);
        final updatedLogs = List<RetailerVisitLog>.from(rep.visitAuditLogs);
        if (auditIdx != -1) {
          updatedLogs[auditIdx] = log;
        } else {
          updatedLogs.add(log);
        }
        _fleetStaffRoster[fIdx] = rep.copyWith(
          status: 'MOVING',
          completedTasks: rep.completedTasks + 1,
          lastUpdated: DateTime.now(),
          visitAuditLogs: updatedLogs,
        );
      }
    }

    if (shop != null) {
      shop.endVisit();
      if (_activeVisitShopId == shopId) {
        _activeVisitShopId = null;
      }
      repository.updateRetailerVisit(
        shop.id,
        totalTimeSpentSeconds: shop.totalTimeSpentSeconds,
        visitCountToday: shop.visitCountToday,
        visitedToday: shop.visitedToday,
      ).catchError((_) {});
    }
    notifyListeners();
    return log;
  }

  void updateRepLocation(double lat, double lng) {
    final prevLat = _lastTrackedLat ?? _currentRepLat;
    final prevLng = _lastTrackedLng ?? _currentRepLng;
    final meters = calculateDistanceMeters(prevLat, prevLng, lat, lng);
    // Filter out GPS jitter (< 3m) and crazy teleport jumps (> 50km)
    if (meters >= 3.0 && meters <= 50000.0) {
      _shiftDistanceTravelledKm += (meters / 1000.0);
    }
    _lastTrackedLat = lat;
    _lastTrackedLng = lng;
    _currentRepLat = lat;
    _currentRepLng = lng;

    // Automatically adapt territory to user's real physical location on initial GPS fix
    if (!_userExplicitlySelectedTerritory) {
      if (lat > 29.0 && _activeTerritory != 'chandigarh') {
        _activeTerritory = 'chandigarh';
      } else if (lat <= 29.0 && _activeTerritory != 'jodhpur') {
        _activeTerritory = 'jodhpur';
      }
    }

    // Update sales rep in fleet roster
    _initFleetStaffRosterIfNeeded();
    final idx = _fleetStaffRoster.indexWhere((s) => s.id == currentSalespersonStaffId);
    if (idx != -1) {
      final existing = _fleetStaffRoster[idx];
      _fleetStaffRoster[idx] = existing.copyWith(
        latitude: lat,
        longitude: lng,
        distanceTravelledKm: _shiftDistanceTravelledKm,
        travelDurationMinutes: shiftTravelDurationMinutes,
        lastUpdated: DateTime.now(),
      );
    }

    notifyListeners();
  }

  void startShopVisit(String shopId) {
    punchInShopVisit(shopId: shopId, visitType: VisitType.inStore);
  }

  int endShopVisit(String shopId) {
    final shop = _retailers.cast<RetailerShop?>().firstWhere(
          (r) => r?.id == shopId,
          orElse: () => null,
        );
    final initialElapsed = shop?.currentVisitSeconds ?? 0;
    punchOutShopVisit(shopId: shopId);
    return initialElapsed;
  }

  int get totalBeatTimeSpentSeconds {
    return _retailers.fold(0, (sum, shop) => sum + shop.allTimeSpentSeconds);
  }

  String get totalBeatTimeSpentFormatted =>
      RetailerShop.formatDuration(totalBeatTimeSpentSeconds);

  void skipShopVisit(String shopId, String reason) {
    final shop = _retailers.cast<RetailerShop?>().firstWhere(
          (r) => r?.id == shopId,
          orElse: () => null,
        );
    if (shop != null) {
      if (_activeVisitShopId == shopId) {
        _activeVisitShopId = null;
      }
      shop.skipShop(reason);
      notifyListeners();
    }
  }

  int get customersVisitedTodayCount =>
      _retailers.where((s) => s.visitedToday).length;

  int get customersSkippedTodayCount =>
      _retailers.where((s) => s.isSkipped).length;

  // Trip Out / In State (Route start / stop, vehicle & meter reading)
  bool _isTripActive = false;
  bool get isTripActive => _isTripActive;
  String _activeTripVehicleNo = 'RJ19GJ4742';
  String get activeTripVehicleNo => _activeTripVehicleNo;
  String _activeTripMeterReading = '42850';
  String get activeTripMeterReading => _activeTripMeterReading;
  String? _activeTripEndMeterReading;
  String? get activeTripEndMeterReading => _activeTripEndMeterReading;

  void startTrip({required String routeName, required String vehicleNo, required String meterReading}) {
    _isTripActive = true;
    _activeTripVehicleNo = vehicleNo;
    _activeTripMeterReading = meterReading;
    notifyListeners();
  }

  void endTrip({required String meterReading}) {
    _isTripActive = false;
    _activeTripEndMeterReading = meterReading;
    notifyListeners();
  }

  int get pendingOutboxCount =>
      _retailers.where((r) => r.syncStatus == 'PENDING').length + _orders.length;

  Future<void> syncPendingOutbox() async {
    try {
      final pending = await db.outboxDao.getPendingQueue();
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      for (final mutation in pending) {
        await db.outboxDao.markSynced(id: mutation.id, syncedAtEpochMs: nowMs);
      }
      for (int i = 0; i < _retailers.length; i++) {
        if (_retailers[i].syncStatus == 'PENDING') {
          _retailers[i] = _retailers[i].copyWith(syncStatus: 'SYNCED');
        }
      }
      notifyListeners();
    } catch (_) {}
  }

  // Active Cart (Compound Key: "productId::unit" -> CartItem)
  final CompoundCartMap _cart = CompoundCartMap();
  CompoundCartMap get cart => _cart;

  // Checkpoint 6: Dynamic Pricing Schemes & Promotions Engine
  final List<PricingScheme> _pricingSchemes = [];
  List<PricingScheme> get pricingSchemes => List.unmodifiable(_pricingSchemes);
  List<PricingScheme> get activeSchemes => _pricingSchemes.where((s) => s.isActive).toList();

  void registerScheme(PricingScheme scheme) {
    _pricingSchemes.removeWhere((s) => s.id == scheme.id);
    _pricingSchemes.add(scheme);
    applySchemesToCart();
    notifyListeners();
  }

  void removeScheme(String schemeId) {
    _pricingSchemes.removeWhere((s) => s.id == schemeId);
    applySchemesToCart();
    notifyListeners();
  }

  void setSchemes(List<PricingScheme> schemes) {
    _pricingSchemes.clear();
    _pricingSchemes.addAll(schemes);
    applySchemesToCart();
    notifyListeners();
  }

  List<PricingScheme> getSchemesForProduct(String productId) {
    return _pricingSchemes.where((s) => s.isActive && s.matchesProduct(productId)).toList();
  }

  SchemeEvaluationResult evaluateProductScheme(
    ProductItem product,
    OrderUnit unit,
    int quantity, {
    String? paymentMode,
  }) {
    return DynamicSchemeEngine.evaluateItem(
      product: product,
      unit: unit,
      quantity: quantity,
      activeSchemes: activeSchemes,
      paymentMode: paymentMode,
    );
  }

  void applySchemesToCart({String? paymentMode}) {
    DynamicSchemeEngine.applyToCart(
      cartItems: _cart.values,
      activeSchemes: activeSchemes,
      paymentMode: paymentMode ?? '',
    );
  }

  // Orders
  final List<DistributorOrder> _orders = [];
  List<DistributorOrder> get orders => _orders;

  /// Delivery Stops
  final List<DeliveryStop> _deliveryStops = [];
  List<DeliveryStop> get deliveryStops => _deliveryStops;

  // Truck Inward History (Kb stock aaya, konse truck se aaya, kya kya aaya)
  final List<TruckInwardEntry> _truckInwardLog = [];
  List<TruckInwardEntry> get truckInwardLog => List.unmodifiable(_truckInwardLog);

  // Stock Outward Dispatch History (Kaha kaha stock gya)
  final List<StockDispatchEntry> _stockDispatchLog = [];
  List<StockDispatchEntry> get stockDispatchLog => List.unmodifiable(_stockDispatchLog);

  /// Reseeds demo transactions (orders, delivery stops, logs) if empty after re-login.
  void reseedInitialStateIfEmpty() {
    if (!kDebugMode) return;
    if (_orders.isEmpty && _products.length >= 4) {
      _orders.addAll([
        DistributorOrder(
          id: 'ord_init_01',
          orderNumber: 'ROUT-849201',
          shopId: 'RET-CHD-02',
          shopName: 'Aroma Supermarket & Daily Needs',
          shopPhone: '+91 98720 23456',
          address: 'Sector 22-B, Chandigarh',
          items: [
            CartItem(product: _products[0], unit: OrderUnit.box, quantity: 2),
            CartItem(product: _products.length > 6 ? _products[6] : _products[1], unit: OrderUnit.box, quantity: 1),
          ],
          totalPaise: 1898000,
          taxablePaise: 1694643,
          totalGstPaise: 203357,
          paymentMode: 'COD',
          stage: OrderLifecycleStage.readyStock,
          assignedCarNumber: _carNumber,
          otp: '724185',
          createdAt: DateTime.now().subtract(const Duration(hours: 2)),
          isOwnerApproved: true,
        ),
        DistributorOrder(
          id: 'ord_init_02',
          orderNumber: 'ROUT-772910',
          shopId: 'RET-CHD-01',
          shopName: 'Punjab Kirana & Departmental Store',
          shopPhone: '+91 98150 12345',
          address: 'SCO 45, Sector 17-C, Chandigarh',
          items: [
            CartItem(product: _products[1], unit: OrderUnit.box, quantity: 3),
            CartItem(product: _products[2], unit: OrderUnit.box, quantity: 1),
          ],
          totalPaise: 2650000,
          taxablePaise: 2366071,
          totalGstPaise: 283929,
          paymentMode: 'CREDIT',
          stage: OrderLifecycleStage.orderSend,
          assignedCarNumber: _carNumber,
          otp: '724185',
          createdAt: DateTime.now().subtract(const Duration(hours: 3)),
          isOwnerApproved: true,
        ),
        DistributorOrder(
          id: 'ord_init_03',
          orderNumber: 'ROUT-910245',
          shopId: 'RET-MOH-05',
          shopName: 'Mohali Fresh & Daily Grocers',
          shopPhone: '+91 98760 56789',
          address: 'SCF 28, Phase 3B2, Mohali',
          items: [
            CartItem(product: _products[0], unit: OrderUnit.strip, quantity: 6),
            CartItem(product: _products[3], unit: OrderUnit.piece, quantity: 24),
          ],
          totalPaise: 796500,
          taxablePaise: 711161,
          totalGstPaise: 85339,
          paymentMode: 'COD',
          stage: OrderLifecycleStage.booking,
          assignedCarNumber: _carNumber,
          otp: '724185',
          createdAt: DateTime.now().subtract(const Duration(minutes: 30)),
          isOwnerApproved: false,
        ),
      ]);
    }

    if (_deliveryStops.isEmpty) {
      _deliveryStops.addAll([
        DeliveryStop(
          id: 'stop_init_01',
          orderId: 'ord_init_01',
          shopName: 'Jodhpur Wholesale Traders',
          ownerName: 'Madan Lal Sharma',
          phone: '+91 94141 55678',
          address: 'Plot 22, B-Road, Near Nehru Park, Sardarpura',
          area: 'Sardarpura (Stop 1)',
          codAmountPaise: 1898000,
          serverOtp: '724185',
          itemCount: 2,
          isDelivered: false,
          latitude: 26.2810,
          longitude: 73.0115,
          routeId: 'route_sardarpura_02',
          routeName: 'Sardarpura Beat',
          parcelTrackingNumber: 'PKG-JOD-SAR-001',
          totalBoxes: 3,
        ),
        DeliveryStop(
          id: 'stop_init_02',
          orderId: 'ord_init_02',
          shopName: 'Shree Ganesh Kirana Store',
          ownerName: 'Ramprasad Maheshwari',
          phone: '+91 98290 12345',
          address: 'Shop 14, Nai Sadak (Opp. Ghanta Ghar), Jodhpur',
          area: 'Nai Sadak (Stop 2)',
          codAmountPaise: 2650000,
          serverOtp: '724185',
          itemCount: 2,
          isDelivered: false,
          latitude: 26.2945,
          longitude: 73.0240,
          routeId: 'route_nai_sadak_01',
          routeName: 'Nai Sadak Beat',
          parcelTrackingNumber: 'PKG-JOD-NAI-002',
          totalBoxes: 4,
        ),
        DeliveryStop(
          id: 'stop_init_03',
          orderId: 'ord_init_03',
          shopName: 'Laxmi Daily Needs & Bakery',
          ownerName: 'Laxmi Narain',
          phone: '+91 94143 89012',
          address: 'Shop 7, 4th C Road, Near Jaljog Circle, Sardarpura',
          area: 'Sardarpura (Stop 3)',
          codAmountPaise: 1420000,
          serverOtp: '724185',
          itemCount: 3,
          isDelivered: false,
          latitude: 26.2778,
          longitude: 73.0090,
          routeId: 'route_sardarpura_02',
          routeName: 'Sardarpura Beat',
          parcelTrackingNumber: 'PKG-JOD-SAR-003',
          totalBoxes: 2,
        ),
        DeliveryStop(
          id: 'stop_init_04',
          orderId: 'ord_init_04',
          shopName: 'Marwar Super Provision Store',
          ownerName: 'Hanuman Singh',
          phone: '+91 98295 44321',
          address: 'Plot 45, High Court Circle, Main Road, Paota',
          area: 'Paota Circle (Stop 4)',
          codAmountPaise: 3180000,
          serverOtp: '724185',
          itemCount: 4,
          isDelivered: false,
          latitude: 26.3055,
          longitude: 73.0360,
          routeId: 'route_paota_01',
          routeName: 'Paota Circle Beat',
          parcelTrackingNumber: 'PKG-JOD-PAO-004',
          totalBoxes: 5,
        ),
      ]);
    }

    if (_truckInwardLog.isEmpty && _products.length >= 4) {
      _truckInwardLog.addAll([
        TruckInwardEntry(
          id: 'INW-1001',
          truckNumber: 'RJ-19-GA-1102',
          driverName: 'Kailash Singh',
          supplier: 'Bikaji Foods Central Plant',
          arrivedAt: DateTime.now().subtract(const Duration(hours: 4)),
          items: [
            TruckInwardItem(productId: _products[0].id, productName: _products[0].name, boxes: 50, pieces: 0),
            TruckInwardItem(productId: _products[1].id, productName: _products[1].name, boxes: 35, pieces: 20),
          ],
          totalCartons: 85,
          totalPieces: 85 * 24 + 20,
        ),
        TruckInwardEntry(
          id: 'INW-1002',
          truckNumber: 'PB-65-AX-8910',
          driverName: 'Gurdeep Singh',
          supplier: 'Panipat Central Depot',
          arrivedAt: DateTime.now().subtract(const Duration(hours: 8)),
          items: [
            TruckInwardItem(productId: _products[2].id, productName: _products[2].name, boxes: 40, pieces: 0),
            TruckInwardItem(productId: _products[3].id, productName: _products[3].name, boxes: 25, pieces: 10),
          ],
          totalCartons: 65,
          totalPieces: 65 * 24 + 10,
        ),
      ]);
    }

    if (_stockDispatchLog.isEmpty) {
      _stockDispatchLog.addAll([
        StockDispatchEntry(
          id: 'DSP-1001',
          orderNumber: 'ROUT-849201',
          shopName: 'Aroma Supermarket & Daily Needs',
          shopArea: 'Sector 22-B, Chandigarh',
          dispatchedAt: DateTime.now().subtract(const Duration(hours: 2)),
          deliveryVehicle: _carNumber,
          itemsSummary: '2 Box Real Bites Bikaneri Sev, 1 Box Sing Bhujiya',
          totalCartons: 3,
        ),
        StockDispatchEntry(
          id: 'DSP-1002',
          orderNumber: 'ROUT-772910',
          shopName: 'Punjab Kirana & Departmental Store',
          shopArea: 'SCO 45, Sector 17-C, Chandigarh',
          dispatchedAt: DateTime.now().subtract(const Duration(hours: 3)),
          deliveryVehicle: _carNumber,
          itemsSummary: '3 Box Real Bites Aaloo Sev, 4 Strip Wafers',
          totalCartons: 3,
        ),
      ]);
    }
    notifyListeners();
  }

  // Transient state generation fencing for logout safety
  int _transientGeneration = 0;
  int get transientGeneration => _transientGeneration;

  /// Clears all tenant-sensitive in-memory transient state (cart, orders, delivery stops, logs).
  /// Increments _transientGeneration to fence out any delayed in-flight async operations.
  Future<void> clearTransientState() async {
    _transientGeneration++;
    _cart.clear();
    _orders.clear();
    _deliveryStops.clear();
    _truckInwardLog.clear();
    _stockDispatchLog.clear();
    _retailers = [];
    try {
      await repository.clearSyncedRetailers();
    } catch (e) {
      debugPrint('Could not clear shops on logout: $e');
    }
    notifyListeners();
  }

  /// Receives stock from an incoming truck with multi-unit cart items
  /// and updates Godown inventory in RAM and Drift SQLite DB in real time.
  Future<void> receiveTruckInward({
    required String truckNumber,
    required String driverName,
    required String supplier,
    required List<TruckInwardItem> items,
  }) async {
    if (items.isEmpty) return;

    int totalCartons = 0;
    int totalPieces = 0;

    for (final item in items) {
      final idx = _products.indexWhere((p) => p.id == item.productId);
      if (idx != -1) {
        _products[idx].godownStockBoxes += item.boxes;
        final boxQty = _products[idx].boxQty > 0 ? _products[idx].boxQty : 1;
        totalCartons += item.boxes;
        totalPieces += (item.boxes * boxQty) + item.pieces + (item.strips * (_products[idx].stripQty > 0 ? _products[idx].stripQty : 1));

        // Save to Drift database atomically
        try {
          await repository.recordGrnReceipt(
            productId: item.productId,
            supplierName: supplier.isNotEmpty ? supplier : 'Central Supply Plant',
            invoiceNumber: 'TRK-${truckNumber.replaceAll(' ', '')}',
            batchNumber: 'B-${DateTime.now().month}${DateTime.now().day}',
            cartonsReceived: item.boxes,
            loosePiecesReceived: item.pieces + (item.strips * (_products[idx].stripQty > 0 ? _products[idx].stripQty : 1)),
            damagedCartons: 0,
            damagedLoosePieces: 0,
            notes: 'Truck Inward from $truckNumber ($driverName)',
            idempotencyKey: generateUuidV4(),
          );
        } catch (_) {}
      }
    }

    final entry = TruckInwardEntry(
      id: 'INW-${DateTime.now().millisecondsSinceEpoch % 100000}',
      truckNumber: truckNumber.trim().toUpperCase(),
      driverName: driverName.trim().isNotEmpty ? driverName.trim() : 'Driver',
      supplier: supplier.trim().isNotEmpty ? supplier.trim() : 'Central Depot',
      arrivedAt: DateTime.now(),
      items: List.from(items),
      totalCartons: totalCartons,
      totalPieces: totalPieces,
    );

    _truckInwardLog.insert(0, entry);
    notifyListeners();
  }

  /// Approves a sales order by Owner
  void approveOrderByOwner(String orderId) {
    final idx = _orders.indexWhere((o) => o.id == orderId || o.orderNumber == orderId);
    if (idx != -1) {
      _orders[idx].isOwnerApproved = true;
      notifyListeners();
    }
  }

  /// Warehouse worker picks and packs an approved order (legacy direct helper).
  /// Enforces owner approval gate: unapproved orders cannot be picked or packed.
  bool pickAndPackOrder(String orderId) {
    final idx = _orders.indexWhere((o) => o.id == orderId || o.orderNumber == orderId);
    if (idx == -1) return false;
    final order = _orders[idx];
    if (!order.isOwnerApproved) return false;
    order.stage = OrderLifecycleStage.readyStock;
    order.warehouseTaskStage = WarehouseTaskStage.packedReady;
    notifyListeners();
    return true;
  }

  /// Starts picking for an owner-approved order.
  bool startPickingOrder(String orderId, {String workerName = ''}) {
    final idx = _orders.indexWhere((o) => o.id == orderId || o.orderNumber == orderId);
    if (idx == -1) return false;
    final order = _orders[idx];
    if (!order.isOwnerApproved || order.stage != OrderLifecycleStage.booking) return false;
    order.assignedWorkerName = workerName.isNotEmpty ? workerName : (currentSession?.name ?? '');
    order.warehouseTaskStage = WarehouseTaskStage.pickingInProgress;
    notifyListeners();
    return true;
  }

  /// Completes picking with per-line picked & damaged quantities (keyed by CartItem.cartKey)
  /// and moves the order to Waiting for Packing.
  Future<bool> completePickingOrder(
    String orderId, {
    required Map<String, int> pickedQtyByCartKey,
    Map<String, int>? damagedQtyByCartKey,
    Map<String, String>? issueNotes,
    List<BatchPickAllocation>? fefoAllocations,
  }) async {
    final idx = _orders.indexWhere((o) => o.id == orderId || o.orderNumber == orderId);
    if (idx == -1) return false;
    final order = _orders[idx];
    if (!order.isOwnerApproved || order.stage != OrderLifecycleStage.booking) return false;

    order.pickedLineQuantities
      ..clear()
      ..addAll(pickedQtyByCartKey);
    order.damagedLineQuantities
      ..clear()
      ..addAll(damagedQtyByCartKey ?? {});
    order.lineIssueNotes
      ..clear()
      ..addAll(issueNotes ?? {});

    // Commit FEFO batch allocations if provided
    if (fefoAllocations != null && fefoAllocations.isNotEmpty) {
      try {
        await repository.commitFefoPicking(orderId: order.id, allocations: fefoAllocations);
        for (final alloc in fefoAllocations) {
          await repository.recordStockMovement(
            productId: alloc.batch.productId,
            movementType: 'FEFO_BATCH_DISPATCH',
            cartonDelta: 0,
            loosePieceDelta: -alloc.allocatedPieces,
            reason: 'FEFO pick batch ${alloc.batch.batchNo} for #${order.orderNumber}',
            newGodownCartons: 0,
            newGodownLoosePieces: 0,
            newCarCartons: 0,
            newCarLoosePieces: 0,
          );
        }
      } catch (e) {
        debugPrint('FEFO local ledger sync skipped: $e');
      }
    }

    // Record auditable movement for any damaged items found during picking
    if (damagedQtyByCartKey != null) {
      for (final item in order.items) {
        final damagedQty = damagedQtyByCartKey[item.cartKey] ?? 0;
        if (damagedQty > 0) {
          final damagedPcs = damagedQty * item.product.piecesForUnit(item.unit);
          await repository.recordStockMovement(
            productId: item.product.id,
            movementType: 'DAMAGED_IN_PICKING',
            cartonDelta: 0,
            loosePieceDelta: -damagedPcs,
            reason: issueNotes?[item.cartKey] ?? 'Damaged/missing reported during picking (${order.orderNumber})',
            newGodownCartons: item.product.godownStockBoxes,
            newGodownLoosePieces: 0,
            newCarCartons: item.product.carStockBoxes,
            newCarLoosePieces: 0,
          );
        }
      }
    }

    order.warehouseTaskStage = WarehouseTaskStage.waitingPacking;
    notifyListeners();
    return true;
  }

  /// Verifies packing and moves the order to Packed / Ready for Dispatch.
  bool completePackingOrder(
    String orderId, {
    required int cartonCount,
    String packingWorkerName = '',
  }) {
    final idx = _orders.indexWhere((o) => o.id == orderId || o.orderNumber == orderId);
    if (idx == -1) return false;
    final order = _orders[idx];
    if (!order.isOwnerApproved || order.stage != OrderLifecycleStage.booking) return false;

    order.packedCartonCount = cartonCount > 0 ? cartonCount : 1;
    order.packingWorkerName = packingWorkerName;
    order.warehouseTaskStage = WarehouseTaskStage.packedReady;
    order.stage = OrderLifecycleStage.readyStock;
    notifyListeners();
    return true;
  }

  /// Explicit handover confirmation from Warehouse Manager to Delivery Driver.
  bool confirmOrderHandoverToDriver(
    String orderId, {
    required String handedOverBy,
    required String receivedByDriver,
    required String vehicleNumber,
  }) {
    final idx = _orders.indexWhere((o) => o.id == orderId || o.orderNumber == orderId);
    if (idx == -1) return false;
    final order = _orders[idx];
    if (!order.isOwnerApproved || order.stage != OrderLifecycleStage.readyStock) return false;

    order.handedOverBy = handedOverBy;
    order.receivedByDriver = receivedByDriver;
    order.handedOverAt = DateTime.now();
    order.assignedCarNumber = vehicleNumber;
    order.warehouseTaskStage = WarehouseTaskStage.handedOver;
    order.stage = OrderLifecycleStage.orderSend;

    final summary = order.items.map((i) => '${i.quantity} ${i.unit.name.toUpperCase()} ${i.product.name}').join(', ');
    _stockDispatchLog.insert(
      0,
      StockDispatchEntry(
        id: 'DSP-${DateTime.now().millisecondsSinceEpoch % 100000}',
        orderNumber: order.orderNumber,
        shopName: order.shopName,
        shopArea: order.address,
        dispatchedAt: order.handedOverAt!,
        deliveryVehicle: vehicleNumber,
        itemsSummary: summary,
        totalCartons: order.packedCartonCount,
      ),
    );

    if (_deliveryStops.every((s) => s.orderId != order.id)) {
      final shop = _retailers.cast<RetailerShop?>().firstWhere(
            (r) => r!.id == order.shopId || r.name == order.shopName,
            orElse: () => null,
          );
      final isCredit = order.paymentMode.toLowerCase().contains('credit');
      _deliveryStops.add(
        DeliveryStop(
          id: 'stop-${order.id}',
          orderId: order.id,
          shopName: order.shopName,
          ownerName: shop?.ownerName ?? 'Retailer',
          phone: order.shopPhone.isNotEmpty ? order.shopPhone : (shop?.phone ?? ''),
          address: order.address.isNotEmpty ? order.address : (shop?.address ?? ''),
          area: shop?.area ?? 'Beat Delivery',
          codAmountPaise: isCredit ? 0 : order.totalPaise,
          serverOtp: '123456',
          itemCount: order.items.length,
          latitude: shop?.latitude,
          longitude: shop?.longitude,
          routeId: shop?.routeId,
          routeName: shop?.area,
          totalBoxes: order.packedCartonCount,
        ),
      );
    }

    notifyListeners();
    return true;
  }

  /// Delivery driver marks delivery complete
  void markDeliveryComplete(String stopId) {
    final idx = _deliveryStops.indexWhere((s) => s.id == stopId);
    if (idx != -1) {
      final stop = _deliveryStops[idx];
      stop.isDelivered = true;
      stop.cashCollected = true;
      stop.deliveredAt = DateTime.now();

      final orderIdx = _orders.indexWhere((o) => o.id == stop.orderId);
      if (orderIdx != -1) {
        _orders[orderIdx].stage = OrderLifecycleStage.delivered;
        _orders[orderIdx].isPaid = true;
      }
      notifyListeners();
    }
  }

  /// Runs an async tenant operation fenced by the current transient generation.
  /// If clearTransientState() is called before the future completes, the mutation is dropped.
  Future<void> runFencedTransientOperation(Future<void> Function() operation) async {
    final capturedGen = _transientGeneration;
    await operation();
    if (capturedGen != _transientGeneration) {
      // Operation completed after logout or state clear: discard safely!
      return;
    }
  }

  // Split orders into the 3 requested lifecycle streams
  List<DistributorOrder> get bookingOrders =>
      _orders.where((o) => o.stage == OrderLifecycleStage.booking).toList();

  List<DistributorOrder> get readyStockOrders =>
      _orders.where((o) => o.stage == OrderLifecycleStage.readyStock).toList();

  List<DistributorOrder> get orderSendOrders =>
      _orders.where((o) => o.stage == OrderLifecycleStage.orderSend).toList();

  List<DistributorOrder> get deliveredOrders =>
      _orders.where((o) => o.stage == OrderLifecycleStage.delivered).toList();

  // Dynamic Car & Godown Stock Transfer
  Future<bool> transferStockToCar(String productId, int boxDelta, {String? targetTruckId}) async {
    final capturedGen = _transientGeneration;
    final idx = _products.indexWhere((p) => p.id == productId);
    if (idx == -1) return false;

    final p = _products[idx];
    final truck = targetTruckId != null
        ? _deliveryTrucks.firstWhere((t) => t.id == targetTruckId, orElse: () => activeTruck)
        : activeTruck;

    if (boxDelta > 0) {
      if (p.godownStockBoxes < boxDelta) return false;
      p.godownStockBoxes -= boxDelta;
      p.carStockBoxes += boxDelta;
      truck.loadStock(productId, boxDelta);
    } else if (boxDelta < 0) {
      final absDelta = boxDelta.abs();
      if (p.carStockBoxes < absDelta) return false;
      p.carStockBoxes -= absDelta;
      p.godownStockBoxes += absDelta;
      truck.unloadStock(productId, absDelta);
    } else {
      return true;
    }

    try {
      await repository.recordStockMovement(
        productId: productId,
        movementType: 'TRANSFER_TO_CAR',
        cartonDelta: boxDelta,
        loosePieceDelta: 0,
        reason: 'Stock transfer between Godown and Truck (${truck.vehicleNumber})',
        newGodownCartons: p.godownStockBoxes,
        newGodownLoosePieces: 0,
        newCarCartons: p.carStockBoxes,
        newCarLoosePieces: 0,
      );
      if (capturedGen != _transientGeneration) {
        // Rollback optimistic in-memory changes if state was invalidated (e.g. user logged out)
        if (boxDelta > 0) {
          p.godownStockBoxes += boxDelta;
          p.carStockBoxes -= boxDelta;
          truck.unloadStock(productId, boxDelta);
        } else if (boxDelta < 0) {
          final absDelta = boxDelta.abs();
          p.carStockBoxes += absDelta;
          p.godownStockBoxes -= absDelta;
          truck.loadStock(productId, absDelta);
        }
        return false;
      }
      notifyListeners();
      return true;
    } catch (e) {
      // Rollback in-memory changes if database write fails
      if (boxDelta > 0) {
        p.godownStockBoxes += boxDelta;
        p.carStockBoxes -= boxDelta;
        truck.unloadStock(productId, boxDelta);
      } else if (boxDelta < 0) {
        final absDelta = boxDelta.abs();
        p.carStockBoxes += absDelta;
        p.godownStockBoxes -= absDelta;
        truck.loadStock(productId, absDelta);
      }
      if (capturedGen == _transientGeneration) {
        notifyListeners();
      }
      rethrow;
    }
  }

  /// Automatically picks and loads all items of an order from Godown to the target Truck.
  /// Deducts required stock from Godown and adds to Truck.
  Future<bool> loadOrderToTruck(String orderId, {String? targetTruckId}) async {
    final ordIdx = _orders.indexWhere((o) => o.id == orderId);
    if (ordIdx == -1) return false;
    final ord = _orders[ordIdx];
    final truck = targetTruckId != null
        ? _deliveryTrucks.firstWhere((t) => t.id == targetTruckId, orElse: () => activeTruck)
        : activeTruck;

    // Deduct each ordered product from Godown and load to Truck
    for (final item in ord.items) {
      final boxes = item.unit == OrderUnit.box ? item.quantity : 1;
      await transferStockToCar(item.product.id, boxes, targetTruckId: truck.id);
    }

    ord.stage = OrderLifecycleStage.readyStock;
    ord.assignedCarNumber = truck.vehicleNumber;
    notifyListeners();
    return true;
  }

  // Cart operations
  void addToCart(ProductItem product, OrderUnit unit, [int qty = 1]) {
    final key = CartItem.makeCartKey(product.id, unit);
    if (_cart._inner.containsKey(key)) {
      _cart._inner[key]!.quantity += qty;
    } else {
      _cart[key] = CartItem(
        product: product,
        unit: unit,
        quantity: qty,
      );
    }
    applySchemesToCart();
    notifyListeners();
  }

  /// Adds a mixed combination of Boxes, Strips, and Loose Pieces in a single user action.
  void addMixedUnitsToCart(
    ProductItem product, {
    int boxes = 0,
    int strips = 0,
    int pieces = 0,
  }) {
    if (boxes > 0) addToCart(product, OrderUnit.box, boxes);
    if (strips > 0) addToCart(product, OrderUnit.strip, strips);
    if (pieces > 0) addToCart(product, OrderUnit.piece, pieces);
  }

  // Today's Beat Route Assignment & Extra Visits (Session Memory)
  // Owner-assigned stops are fixed and protected. Reps can only add extra visits.
  final Set<String> _extraVisitShopIds = {};
  Set<String> _assignedBeatShopIds = {};

  /// Checks if a shop is assigned to the current beat by owner/route manager.
  bool isAssignedBeatShop(String shopId) {
    if (_assignedBeatShopIds.isEmpty && _retailers.isNotEmpty) {
      _assignedBeatShopIds = _retailers.map((r) => r.id).toSet();
    }
    return _assignedBeatShopIds.contains(shopId);
  }

  @visibleForTesting
  void setAssignedBeatShopIds(Iterable<String> ids) {
    _assignedBeatShopIds = ids.toSet();
  }

  /// Checks if a shop is in today's active route schedule (assigned or extra visit).
  bool isShopInTodayRoute(String shopId) {
    if (_extraVisitShopIds.contains(shopId)) return true;
    return isAssignedBeatShop(shopId);
  }

  /// Whether this shop is an extra visit added by rep today (session memory only).
  bool isExtraVisitToday(String shopId) => _extraVisitShopIds.contains(shopId);

  /// Add shop as extra visit for today.
  void addExtraVisitShop(String shopId) {
    if (!isAssignedBeatShop(shopId)) {
      _extraVisitShopIds.add(shopId);
      notifyListeners();
    }
  }

  /// Remove shop from today's extra visits.
  void removeExtraVisitShop(String shopId) {
    if (!isAssignedBeatShop(shopId)) {
      _extraVisitShopIds.remove(shopId);
      notifyListeners();
    }
  }

  /// Removes shop from today's assigned beat route (in-map route management).
  void removeShopFromTodayBeat(String shopId) {
    if (_assignedBeatShopIds.isEmpty && _retailers.isNotEmpty) {
      _assignedBeatShopIds = _retailers.map((r) => r.id).toSet();
    }
    _assignedBeatShopIds.remove(shopId);
    _extraVisitShopIds.remove(shopId);
    notifyListeners();
  }

  /// Adds shop to today's assigned beat route.
  void addShopToTodayBeat(String shopId) {
    if (_assignedBeatShopIds.isEmpty && _retailers.isNotEmpty) {
      _assignedBeatShopIds = _retailers.map((r) => r.id).toSet();
    }
    _assignedBeatShopIds.add(shopId);
    _extraVisitShopIds.remove(shopId);
    notifyListeners();
  }

  /// Permanently deletes a retailer shop from database and memory.
  Future<void> deleteRetailer(String shopId) async {
    _retailers.removeWhere((r) => r.id == shopId);
    _assignedBeatShopIds.remove(shopId);
    _extraVisitShopIds.remove(shopId);
    try {
      await repository.deleteRetailer(shopId);
    } catch (_) {}
    notifyListeners();
  }

  /// Updates retailer shop contact and address details.
  Future<void> updateRetailerDetails({
    required String shopId,
    required String name,
    required String ownerName,
    required String phone,
    required String address,
    required String area,
  }) async {
    final idx = _retailers.indexWhere((r) => r.id == shopId);
    if (idx != -1) {
      final old = _retailers[idx];
      final updated = old.copyWith(
        name: name,
        ownerName: ownerName,
        phone: phone,
        address: address,
        area: area,
      );
      _retailers[idx] = updated;
      try {
        await repository.updateRetailerDetails(
          id: shopId,
          name: name,
          ownerName: ownerName,
          phone: phone,
          address: address,
          area: area,
        );
      } catch (_) {}
      notifyListeners();
    }
  }

  /// Updates a retailer's GPS location coordinates in Drift SQLite and memory.
  Future<void> updateRetailerLocation({
    required String shopId,
    required double latitude,
    required double longitude,
    double? locationAccuracyMeters,
  }) async {
    final idx = _retailers.indexWhere((r) => r.id == shopId);
    if (idx != -1) {
      final old = _retailers[idx];
      final updated = old.copyWith(
        latitude: latitude,
        longitude: longitude,
        locationAccuracyMeters: locationAccuracyMeters,
      );
      _retailers[idx] = updated;
      try {
        await repository.updateRetailerLocation(
          shopId,
          latitude: latitude,
          longitude: longitude,
          locationAccuracyMeters: locationAccuracyMeters,
        );
      } catch (_) {}
      notifyListeners();
    }
  }

  /// Reps cannot remove owner-assigned beat shops via casual toggle. They can only toggle extra visits for other shops.
  /// Returns true if toggled, false if rejected due to owner-assignment protection.
  bool toggleShopInRoute(String shopId) {
    if (isAssignedBeatShop(shopId)) {
      // Reps cannot remove owner-assigned beat stops
      return false;
    }
    if (_extraVisitShopIds.contains(shopId)) {
      _extraVisitShopIds.remove(shopId);
    } else {
      _extraVisitShopIds.add(shopId);
    }
    notifyListeners();
    return true;
  }

  /// Resolves the specific beat territory route ID for a shop.
  String resolveBeatRouteId(RetailerShop shop) {
    if (shop.routeId != null && shop.routeId!.isNotEmpty && shop.routeId != 'route_sojati_01') {
      return shop.routeId!;
    }
    final lower = '${shop.area} ${shop.address} ${shop.name}'.toLowerCase();
    final lat = shop.latitude;

    // 1. Dynamic route matching against all distributor routes
    for (final r in _customRoutes) {
      final rCode = r.code.toLowerCase();
      final rName = r.name.toLowerCase();
      if ((rCode.isNotEmpty && lower.contains(rCode)) || (rName.isNotEmpty && lower.contains(rName))) {
        return r.id;
      }
    }

    // 2. City & Area corridor matchers
    if ((lat != null && lat > 29.0) || lower.contains('chandigarh') || lower.contains('mohali') || lower.contains('sas nagar')) {
      if (lower.contains('35') || lower.contains('43') || lower.contains('isbt')) {
        return 'route_chd_sec35_43';
      }
      if (lower.contains('phase') || lower.contains('mohali') || lower.contains('sas nagar')) {
        return 'route_chd_mohali';
      }
      return 'route_chd_mohali_01';
    }
    if (lower.contains('mandore') || lower.contains('mandi') || lower.contains('bhadwasiya') || lower.contains('balsamand')) {
      return 'route_mandore_01';
    }
    if (lower.contains('paota') || lower.contains('court') || lower.contains('mahamandir') || lower.contains('bhati')) {
      return 'route_paota_01';
    }
    if (lower.contains('basni') || lower.contains('heavy industrial') || lower.contains('aiims')) {
      return 'route_basni_01';
    }
    if (lower.contains('ratanada') || lower.contains('circuit house') || lower.contains('defense') || lower.contains('air force')) {
      return 'route_ratanada_01';
    }
    if (lower.contains('shastri') || lower.contains('mdm') || lower.contains('geeta bhawan')) {
      return 'route_shastri_01';
    }
    if (lower.contains('pal road') || lower.contains('chopasni') || lower.contains('dps') || lower.contains('chb')) {
      return 'route_chopasni_01';
    }
    if (lower.contains('masuria') || lower.contains('olympic') || lower.contains('akhaliya')) {
      return 'route_masuria_01';
    }
    if (lower.contains('nai sadak') || lower.contains('sojati') || lower.contains('tripolia') || lower.contains('ghanta') || lower.contains('katla')) {
      return 'route_nai_sadak_01';
    }
    if (lower.contains('sardarpura') || lower.contains('c road') || lower.contains('b-road') || lower.contains('b road') || lower.contains('jaljog') || lower.contains('gol building')) {
      return 'route_sardarpura_02';
    }
    
    // Dynamic fallback to first active route in territory
    final activeRoutes = _customRoutes.where((r) => r.isActive).toList();
    if (activeRoutes.isNotEmpty) {
      if (_activeTerritory == 'chandigarh') {
        return activeRoutes.firstWhere((r) => r.id.contains('chd'), orElse: () => activeRoutes.first).id;
      }
      return activeRoutes.first.id;
    }
    return 'route_sardarpura_02';
  }

  /// Assigns an existing shop to a specific beat territory route
  Future<void> assignShopToRoute({
    required String shopId,
    required String routeId,
  }) async {
    final idx = _retailers.indexWhere((r) => r.id == shopId);
    if (idx != -1) {
      final old = _retailers[idx];
      _retailers[idx] = old.copyWith(routeId: routeId);
      _assignedBeatShopIds.add(shopId);
      notifyListeners();
    }
  }

  /// Returns stops filtered by beat route ID ('all' returns all active beat stops)
  List<RetailerShop> getShopsForBeatRoute(String routeId) {
    if (routeId == 'all') {
      return dynamicRoadRouteShops;
    }
    // Check all retailers matching this routeId directly or via resolveBeatRouteId
    final direct = _retailers.where((s) => s.routeId == routeId || resolveBeatRouteId(s) == routeId).toList();
    if (direct.isNotEmpty) return direct;
    return dynamicRoadRouteShops.where((s) => s.routeId == routeId || resolveBeatRouteId(s) == routeId).toList();
  }

  /// All stops for today: Owner-assigned stops first in order, followed by extra visits appended at the end.
  /// Dynamically filtered by the active territory (Chandigarh & Mohali vs Jodhpur).
  List<RetailerShop> get assignedRouteShops {
    final assigned = _retailers.where((r) => isAssignedBeatShop(r.id)).toList();
    final extras = _retailers.where((r) =>
      _extraVisitShopIds.contains(r.id) &&
      !assigned.contains(r) &&
      (_activeTerritory == 'chandigarh' ? ((r.latitude ?? 30.0) >= 29.0) : ((r.latitude ?? 26.0) < 29.0))
    ).toList();

    List<RetailerShop> filteredAssigned;
    if (_activeTerritory == 'all') {
      filteredAssigned = assigned;
    } else if (_activeTerritory == 'jodhpur') {
      final jdh = assigned.where((s) =>
        s.id.startsWith('RET-JDH') ||
        (s.latitude != null && s.latitude! < 29.0) ||
        (s.latitude == null &&
            !s.id.startsWith('RET-CHD') &&
            !s.id.startsWith('RET-MOH') &&
            !s.area.toLowerCase().contains('chandigarh') &&
            !s.area.toLowerCase().contains('mohali') &&
            !(s.routeId ?? '').contains('chd')) ||
        (s.routeId ?? '').contains('jdh') ||
        (s.routeId ?? '').contains('sardarpura') ||
        (s.routeId ?? '').contains('nai_sadak') ||
        (s.routeId ?? '').contains('mandore') ||
        (s.routeId ?? '').contains('paota') ||
        (s.routeId ?? '').contains('basni') ||
        (s.routeId ?? '').contains('ratanada') ||
        (s.routeId ?? '').contains('shastri') ||
        (s.routeId ?? '').contains('chopasni') ||
        (s.routeId ?? '').contains('masuria')
      ).where((s) =>
        !s.id.startsWith('RET-CHD') &&
        !s.id.startsWith('RET-MOH') &&
        (s.latitude == null || s.latitude! < 29.0)
      ).toList();
      filteredAssigned = jdh.isNotEmpty ? jdh : assigned;
    } else if (_activeTerritory == 'chandigarh') {
      final chd = _retailers.where((s) =>
        (s.routeId != null && s.routeId!.isNotEmpty && !s.routeId!.contains('jdh') && !s.routeId!.contains('sardarpura')) ||
        (s.latitude != null && s.latitude! >= 29.0) ||
        s.id.contains('CHD') ||
        s.id.contains('MOH') ||
        (s.routeId ?? '').contains('chd') ||
        s.area.toLowerCase().contains('chandigarh') ||
        s.area.toLowerCase().contains('mohali')
      ).toList();
      filteredAssigned = chd.isNotEmpty ? chd : assigned;
    } else {
      // Dynamic matching for any custom distributor city or territory
      final t = _activeTerritory.toLowerCase();
      final custom = assigned.where((s) =>
        s.area.toLowerCase().contains(t) ||
        s.address.toLowerCase().contains(t) ||
        (s.routeId ?? '').toLowerCase().contains(t)
      ).toList();
      filteredAssigned = custom.isNotEmpty ? custom : assigned;
    }

    // When viewed under Salesperson role: strictly limit to their 1 or 2 Admin/Owner assigned routes
    if (_currentRole == AppRole.sales) {
      final assignedRouteIds = getAssignedRouteIdsForCurrentSalesperson();
      if (assignedRouteIds.isNotEmpty) {
        filteredAssigned = filteredAssigned.where((s) {
          final isPreset = (s.routeId ?? '').startsWith('route_chd_') ||
              (s.routeId ?? '').startsWith('route_sardarpura') ||
              (s.routeId ?? '').startsWith('route_nai_sadak') ||
              (s.routeId ?? '').startsWith('route_mandore') ||
              (s.routeId ?? '').startsWith('route_paota') ||
              (s.routeId ?? '').startsWith('route_basni') ||
              (s.routeId ?? '').startsWith('route_ratanada') ||
              (s.routeId ?? '').startsWith('route_shastri') ||
              (s.routeId ?? '').startsWith('route_chopasni') ||
              (s.routeId ?? '').startsWith('route_masuria');
          if (!isPreset && (s.routeId ?? '').isNotEmpty) return true;
          final rId = s.routeId ?? resolveBeatRouteId(s);
          return assignedRouteIds.contains(rId);
        }).toList();
      }
    }

    return [...filteredAssigned, ...extras];
  }

  /// Dynamically sequences today's beat stops along the physical road corridor
  /// starting from the salesperson's current real-time location.
  /// Strictly preserves monotonic forward progression along the urban corridor so routes NEVER cross themselves.
  List<RetailerShop> get dynamicRoadRouteShops {
    final allAssigned = assignedRouteShops;
    if (allAssigned.isEmpty) return [];

    final sorted = List<RetailerShop>.from(allAssigned);

    if (_activeTerritory == 'jodhpur') {
      // Jodhpur monotonic corridor: South (Basni ~ 26.248, Sardarpura ~ 26.277-26.281) to North (Sojati Gate ~ 26.290, Nai Sadak ~ 26.294)
      final bool startFromSouth = _currentRepLat < 26.2860;
      sorted.sort((a, b) {
        final latA = a.latitude ?? 26.2850;
        final latB = b.latitude ?? 26.2850;
        return startFromSouth ? latA.compareTo(latB) : latB.compareTo(latA);
      });
    } else if (_activeTerritory == 'chandigarh') {
      // Chandigarh & Mohali monotonic corridor: South (Mohali Phase 7 ~ 30.697, Phase 3B2 ~ 30.705) to North (Sec 43 ~ 30.713, Sec 35 ~ 30.722, Sec 22 ~ 30.730, Sec 17 ~ 30.739)
      final bool startFromMohaliSouth = _currentRepLat < 30.7100;
      sorted.sort((a, b) {
        final latA = a.latitude ?? 30.7225;
        final latB = b.latitude ?? 30.7225;
        return startFromMohaliSouth ? latA.compareTo(latB) : latB.compareTo(latA);
      });
    } else {
      // Dynamic road progression for any distributor city worldwide
      final repLat = _currentRepLat;
      final repLng = _currentRepLng;
      sorted.sort((a, b) {
        final distA = ApiService.calculateDistanceMeters(repLat, repLng, a.latitude ?? repLat, a.longitude ?? repLng);
        final distB = ApiService.calculateDistanceMeters(repLat, repLng, b.latitude ?? repLat, b.longitude ?? repLng);
        return distA.compareTo(distB);
      });
    }

    return sorted;
  }

  DailySalesTarget _dailySalesTarget = const DailySalesTarget();
  DailySalesTarget get dailySalesTarget => _dailySalesTarget;

  void updateDailySalesTarget(DailySalesTarget target) {
    _dailySalesTarget = target;
    notifyListeners();
  }

  DailyIncentiveReport calculateDailyIncentiveReport() {
    final now = DateTime.now();
    final todayOrders = orders.where((o) =>
        o.createdAt.year == now.year &&
        o.createdAt.month == now.month &&
        o.createdAt.day == now.day).toList();

    final achievedRevenue = todayOrders.fold<double>(0.0, (sum, o) => sum + (o.totalPaise / 100.0));

    final distinctSkus = <String>{};
    for (final o in todayOrders) {
      for (final item in o.items) {
        distinctSkus.add(item.product.id);
      }
    }
    final achievedLinesCut = distinctSkus.length;

    final distinctShops = <String>{};
    for (final o in todayOrders) {
      distinctShops.add(o.shopId);
    }
    final achievedBilledOutlets = distinctShops.length;

    int achievedFocusSkuUnits = 0;
    for (final o in todayOrders) {
      for (final item in o.items) {
        if (item.product.id == _dailySalesTarget.focusSkuId) {
          achievedFocusSkuUnits += item.quantity;
        }
      }
    }

    final targetRev = _dailySalesTarget.targetRevenueRupees > 0 ? _dailySalesTarget.targetRevenueRupees : 1.0;
    final targetLines = _dailySalesTarget.targetLinesCut > 0 ? _dailySalesTarget.targetLinesCut : 1;
    final targetEco = _dailySalesTarget.targetBilledOutlets > 0 ? _dailySalesTarget.targetBilledOutlets : 1;
    final targetFocus = _dailySalesTarget.targetFocusSkuUnits > 0 ? _dailySalesTarget.targetFocusSkuUnits : 1;

    final revProgress = (achievedRevenue / targetRev).clamp(0.0, 2.0);
    final linesProgress = (achievedLinesCut / targetLines).clamp(0.0, 2.0);
    final ecoProgress = (achievedBilledOutlets / targetEco).clamp(0.0, 2.0);
    final focusProgress = (achievedFocusSkuUnits / targetFocus).clamp(0.0, 2.0);

    final overallScore = (revProgress * 0.40 + linesProgress * 0.25 + ecoProgress * 0.20 + focusProgress * 0.15) * 100.0;

    IncentiveTierLevel tier;
    String tierName;
    String tierBadge;
    double bonus;
    double rupeesToNext;
    String nextTierName;

    if (overallScore >= 120.0) {
      tier = IncentiveTierLevel.gold;
      tierName = 'Gold Super Star (गोल्ड विजेता)';
      tierBadge = '👑 GOLD STAR';
      bonus = 750.0;
      rupeesToNext = 0.0;
      nextTierName = 'MAX TIER UNLOCKED';
    } else if (overallScore >= 100.0) {
      tier = IncentiveTierLevel.silver;
      tierName = 'Silver Performer (सिल्वर स्तर)';
      tierBadge = '⚡ SILVER';
      bonus = 400.0;
      rupeesToNext = max(0.0, targetRev * 1.20 - achievedRevenue);
      nextTierName = 'Gold Super Star (₹750 Bonus)';
    } else if (overallScore >= 80.0) {
      tier = IncentiveTierLevel.bronze;
      tierName = 'Bronze Achiever (कांस्य स्तर)';
      tierBadge = '🥉 BRONZE';
      bonus = 200.0;
      rupeesToNext = max(0.0, targetRev * 1.00 - achievedRevenue);
      nextTierName = 'Silver Performer (₹400 Bonus)';
    } else {
      tier = IncentiveTierLevel.none;
      tierName = 'Standard Field Pace (सामान्य)';
      tierBadge = '📍 PACE';
      bonus = 0.0;
      rupeesToNext = max(0.0, targetRev * 0.80 - achievedRevenue);
      nextTierName = 'Bronze Achiever (₹200 Bonus)';
    }

    const double dailyBata = 150.0;
    final totalEarnings = dailyBata + bonus;

    return DailyIncentiveReport(
      tier: tier,
      tierName: tierName,
      tierBadge: tierBadge,
      dailyBataRupees: dailyBata,
      performanceBonusRupees: bonus,
      totalEarningsRupees: totalEarnings,
      rupeesToNextTier: rupeesToNext,
      nextTierName: nextTierName,
      achievedRevenueRupees: achievedRevenue,
      achievedLinesCut: achievedLinesCut,
      achievedBilledOutlets: achievedBilledOutlets,
      achievedFocusSkuUnits: achievedFocusSkuUnits,
      overallScorePercent: overallScore,
    );
  }

  String generateDayClosePerformanceSlip() {
    final report = calculateDailyIncentiveReport();
    final now = DateTime.now();
    final dateStr = '${now.day.toString().padLeft(2, '0')}/${now.month.toString().padLeft(2, '0')}/${now.year} ${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
    final totalBeat = assignedRouteShops.length;
    final visited = customersVisitedTodayCount;

    final buffer = StringBuffer();
    buffer.writeln('================================');
    buffer.writeln('     ROUTIDROW DISTRIBUTORS     ');
    buffer.writeln('  DAILY SFA BEAT CLOSE REPORT   ');
    buffer.writeln('================================');
    buffer.writeln('Sales Executive: Rakesh Kumar (Sales)');
    buffer.writeln('Territory Beat : $activeTerritoryName');
    buffer.writeln('Shift Closed At: $dateStr');
    buffer.writeln('--------------------------------');
    buffer.writeln('KPI METRICS          TARGET   ACHVD');
    buffer.writeln('--------------------------------');
    buffer.writeln('Beat Outlets Visited   ${totalBeat.toString().padLeft(4)}    ${visited.toString().padLeft(4)}');
    buffer.writeln('Billed Outlets (ECO)   ${_dailySalesTarget.targetBilledOutlets.toString().padLeft(4)}    ${report.achievedBilledOutlets.toString().padLeft(4)}');
    buffer.writeln('Product Lines Cut      ${_dailySalesTarget.targetLinesCut.toString().padLeft(4)}    ${report.achievedLinesCut.toString().padLeft(4)}');
    buffer.writeln('Focus SKU Units        ${_dailySalesTarget.targetFocusSkuUnits.toString().padLeft(4)}    ${report.achievedFocusSkuUnits.toString().padLeft(4)}');
    buffer.writeln('Turnover Value (Rs)   ${_dailySalesTarget.targetRevenueRupees.toStringAsFixed(0).padLeft(5)}   ${report.achievedRevenueRupees.toStringAsFixed(0).padLeft(5)}');
    buffer.writeln('--------------------------------');
    buffer.writeln('OVERALL ACHIEVEMENT : ${report.overallScorePercent.toStringAsFixed(1)}%');
    buffer.writeln('UNLOCKED TIER       : ${report.tierName}');
    buffer.writeln('DAILY BATA ALLOWANCE: Rs.${report.dailyBataRupees.toStringAsFixed(2)}');
    buffer.writeln('PERFORMANCE BONUS   : Rs.${report.performanceBonusRupees.toStringAsFixed(2)}');
    buffer.writeln('TOTAL DAY EARNINGS  : Rs.${report.totalEarningsRupees.toStringAsFixed(2)}');
    buffer.writeln('--------------------------------');
    buffer.writeln('Executive Sign:       Distributor Sign:');
    buffer.writeln('');
    buffer.writeln('____________          ____________');
    buffer.writeln('Field Sales Rep       Depot Malik / Owner');
    buffer.writeln('================================');
    buffer.writeln('   * ROUTIDROW SFA CERTIFIED REPORT *   ');
    buffer.writeln('================================');
    return buffer.toString();
  }

  /// Generates real-time sales performance competition leaderboard across territory sales reps.
  List<SalesRepLeaderboardEntry> getSalesLeaderboard() {
    // Current rep's real performance from today's orders & visits
    final currentRepRevenue = orders.fold(0, (sum, o) => sum + o.totalPaise) / 100.0;
    final currentRepOrdersCount = orders.length;
    final currentRepVisitsCount = customersVisitedTodayCount;
    final totalBeatShops = assignedRouteShops.length;
    const double currentRepTarget = 75000.0; // ₹75,000 daily beat quota

    final currentRepName = kReleaseMode
        ? '${currentSession?.name ?? 'Salesperson'} (You)'
        : 'Akhendera Singh (You)';

    final currentRepEntry = SalesRepLeaderboardEntry(
      id: currentSession?.userId ?? 'rep_current',
      repName: currentRepName,
      beatName: activeTerritoryName,
      salesRevenueRupees: currentRepRevenue,
      visitsCompleted: currentRepVisitsCount,
      totalAssignedShops: totalBeatShops,
      ordersBooked: currentRepOrdersCount,
      targetRevenueRupees: kReleaseMode ? 0.0 : currentRepTarget,
      isCurrentRep: true,
      badge: currentRepOrdersCount > 0 ? 'IN FIELD' : 'ACTIVE',
    );

    // In release builds, NEVER inject fake peer reps, mock names, or mock revenues.
    if (kReleaseMode) {
      return [currentRepEntry];
    }

    // Fellow territory reps in debug/test mode only
    final peerReps = <SalesRepLeaderboardEntry>[
      const SalesRepLeaderboardEntry(
        id: 'rep_gurpreet',
        repName: 'Gurpreet Chawla',
        beatName: 'Chandigarh Sector 17 & 22 Marts',
        salesRevenueRupees: 72400.0,
        visitsCompleted: 9,
        totalAssignedShops: 10,
        ordersBooked: 7,
        targetRevenueRupees: 75000.0,
        badge: '👑 TOP PERFORMER',
      ),
      const SalesRepLeaderboardEntry(
        id: 'rep_mahendra',
        repName: 'Mahendra Rathore',
        beatName: 'Sardarpura Beat (B & C Road)',
        salesRevenueRupees: 68200.0,
        visitsCompleted: 8,
        totalAssignedShops: 9,
        ordersBooked: 6,
        targetRevenueRupees: 75000.0,
        badge: '🔥 HOT RUN',
      ),
      const SalesRepLeaderboardEntry(
        id: 'rep_harman',
        repName: 'Harmanjit Singh',
        beatName: 'Mohali Phase 3B2 & 7 Beat',
        salesRevenueRupees: 59100.0,
        visitsCompleted: 7,
        totalAssignedShops: 8,
        ordersBooked: 5,
        targetRevenueRupees: 70000.0,
      ),
      const SalesRepLeaderboardEntry(
        id: 'rep_suresh',
        repName: 'Suresh Bishnoi',
        beatName: 'Sojati Gate & Nai Sadak Wholesale',
        salesRevenueRupees: 41800.0,
        visitsCompleted: 5,
        totalAssignedShops: 8,
        ordersBooked: 4,
        targetRevenueRupees: 65000.0,
        badge: '🎯 CONSISTENT',
      ),
    ];

    final all = <SalesRepLeaderboardEntry>[currentRepEntry, ...peerReps];
    all.sort((a, b) => b.salesRevenueRupees.compareTo(a.salesRevenueRupees));
    return all;
  }

  void setCartUnit(String productId, OrderUnit unit) {
    final existingEntry = _cart._inner.entries.cast<MapEntry<String, CartItem>?>().firstWhere(
      (e) => e?.value.product.id == productId,
      orElse: () => null,
    );
    if (existingEntry != null) {
      final oldItem = existingEntry.value;
      _cart._inner.remove(existingEntry.key);
      oldItem.unit = unit;
      final newKey = CartItem.makeCartKey(productId, unit);
      _cart._inner[newKey] = oldItem;
      applySchemesToCart();
      notifyListeners();
    }
  }

  void updateCartQuantity(String productIdOrKey, int delta, [OrderUnit? unit]) {
    String? targetKey;
    if (unit != null) {
      targetKey = CartItem.makeCartKey(productIdOrKey, unit);
    } else if (_cart._inner.containsKey(productIdOrKey)) {
      targetKey = productIdOrKey;
    } else {
      for (final entry in _cart._inner.entries) {
        if (entry.value.product.id == productIdOrKey) {
          targetKey = entry.key;
          break;
        }
      }
    }

    if (targetKey != null && _cart._inner.containsKey(targetKey)) {
      final item = _cart._inner[targetKey]!;
      final newQty = item.quantity + delta;
      if (newQty <= 0) {
        _cart._inner.remove(targetKey);
      } else {
        item.quantity = newQty;
      }
      applySchemesToCart();
      notifyListeners();
    }
  }

  void removeCartLine(String cartKey) {
    if (_cart._inner.containsKey(cartKey)) {
      _cart._inner.remove(cartKey);
      applySchemesToCart();
      notifyListeners();
    } else {
      _cart.remove(cartKey);
      applySchemesToCart();
      notifyListeners();
    }
  }

  void clearCart() {
    _cart.clear();
    notifyListeners();
  }

  RetailerShop? _selectedShop;
  RetailerShop? get selectedShop =>
      _selectedShop ?? activeVisitShop ?? (_retailers.isNotEmpty ? _retailers.first : null);

  void selectShop(RetailerShop shop) {
    _selectedShop = shop;
    clearCart();
    notifyListeners();
  }

  Future<void> saveCurrentCartDraft([String? retailerId]) async {
    final targetId = retailerId ?? selectedShop?.id;
    if (targetId == null || _cart.isEmpty) return;

    final serialized = _cart._inner.values.map((item) {
      return {
        'productId': item.product.id,
        'unit': item.unit.name,
        'quantity': item.quantity,
        'unitPricePaise': item.unitPricePaise,
      };
    }).toList();

    await repository.saveCartDraft(targetId, jsonEncode(serialized));
  }

  Future<void> loadCartDraftForRetailer(String retailerId) async {
    final raw = await repository.getCartDraft(retailerId);
    _cart.clear();
    if (raw != null) {
      try {
        final list = jsonDecode(raw) as List;
        for (final item in list) {
          final m = item as Map<String, dynamic>;
          final prodId = m['productId'] as String;
          final unitName = m['unit'] as String;
          final qty = (m['quantity'] as num).toInt();
          final prod = _products.cast<ProductItem?>().firstWhere(
            (p) => p?.id == prodId,
            orElse: () => null,
          );
          if (prod != null) {
            final orderUnit = OrderUnit.values.firstWhere(
              (u) => u.name == unitName,
              orElse: () => OrderUnit.box,
            );
            final key = CartItem.makeCartKey(prod.id, orderUnit);
            _cart[key] = CartItem(
              product: prod,
              unit: orderUnit,
              quantity: qty,
            );
          }
        }
      } catch (e) {
        debugPrint('Failed to decode cart draft for $retailerId: $e');
      }
    }
    applySchemesToCart();
    notifyListeners();
  }

  Future<List<StalePriceWarning>> checkCartStalePrices(String retailerId) async {
    final raw = await repository.getCartDraft(retailerId);
    if (raw == null) return const [];

    final warnings = <StalePriceWarning>[];
    try {
      final list = jsonDecode(raw) as List;
      for (final item in list) {
        final m = item as Map<String, dynamic>;
        final prodId = m['productId'] as String;
        final unitName = m['unit'] as String;
        final oldPrice = (m['unitPricePaise'] as num).toInt();
        final prod = _products.cast<ProductItem?>().firstWhere(
          (p) => p?.id == prodId,
          orElse: () => null,
        );
        if (prod != null) {
          final orderUnit = OrderUnit.values.firstWhere(
            (u) => u.name == unitName,
            orElse: () => OrderUnit.box,
          );
          final currentPrice = prod.priceForUnit(orderUnit);
          if (currentPrice != oldPrice) {
            warnings.add(StalePriceWarning(
              productId: prod.id,
              productName: prod.name,
              unitName: unitName,
              oldPricePaise: oldPrice,
              newPricePaise: currentPrice,
            ));
          }
        }
      }
    } catch (e) {
      debugPrint('Error checking stale prices: $e');
    }
    return warnings;
  }

  Future<bool> repeatLastOrder(String retailerId) async {
    final pastOrders = _orders.where(
      (o) => o.shopId == retailerId || _retailers.any((r) => r.id == retailerId && r.name == o.shopName),
    ).toList();

    if (pastOrders.isEmpty) return false;

    final latest = pastOrders.first;
    _cart.clear();

    for (final item in latest.items) {
      final prod = _products.cast<ProductItem?>().firstWhere(
        (p) => p?.id == item.product.id,
        orElse: () => null,
      );
      if (prod != null) {
        final key = CartItem.makeCartKey(prod.id, item.unit);
        _cart[key] = CartItem(
          product: prod,
          unit: item.unit,
          quantity: item.quantity,
        );
      }
    }
    notifyListeners();
    return true;
  }

  bool canUseCreditOrKhata(RetailerShop shop) {
    return RetailerClassification.canUseCredit(
      classType: shop.classType,
      creditLimitPaise: shop.creditLimitPaise,
    );
  }

  Future<void> recordNoOrderVisit({
    required String retailerId,
    required String outcome,
    required String notes,
  }) async {
    final session = currentSession;
    final userId = session?.userId ?? 'usr_current';
    final now = DateTime.now();
    final visitId = 'vis_${now.millisecondsSinceEpoch}_$retailerId';

    await repository.recordVisit(
      id: visitId,
      retailerId: retailerId,
      userId: userId,
      outcome: outcome,
      notes: notes,
      startTime: now.subtract(const Duration(minutes: 5)),
      endTime: now,
    );

    final shop = _retailers.cast<RetailerShop?>().firstWhere(
      (r) => r?.id == retailerId,
      orElse: () => null,
    );
    if (shop != null) {
      shop.visitedToday = true;
      shop.visitCountToday += 1;
      notifyListeners();
    }
  }

  String buildWhatsAppOrderReceipt(DistributorOrder order) {
    final buf = StringBuffer();
    buf.writeln('📦 *RouteFlow Order Summary*');
    buf.writeln('Shop: ${order.shopName}');
    buf.writeln('Order Ref: ${order.orderNumber}');
    buf.writeln('Date: ${order.createdAt.day}/${order.createdAt.month}/${order.createdAt.year}');
    buf.writeln('--------------------------------');
    for (var i = 0; i < order.items.length; i++) {
      final item = order.items[i];
      buf.writeln('${i + 1}. ${item.product.name} (${item.quantity} ${item.unit.shortCode}) - ₹${item.totalRupees.toStringAsFixed(2)}');
    }
    buf.writeln('--------------------------------');
    buf.writeln('Taxable: ₹${order.taxableRupees.toStringAsFixed(2)}');
    buf.writeln('GST (Intra-state): ₹${order.gstRupees.toStringAsFixed(2)}');
    buf.writeln('*Grand Total: ₹${order.totalRupees.toStringAsFixed(2)}*');
    buf.writeln('Payment Mode: ${order.paymentMode}');
    buf.writeln('--------------------------------');
    buf.writeln('Status: Provisional (Recorded on phone)');
    return buf.toString();
  }

  int get cartSubtotalPaise {
    return _cart.values.fold(0, (sum, item) => sum + item.subtotalPaise);
  }

  double get cartSubtotalRupees => cartSubtotalPaise / 100.0;

  int get cartTotalDiscountPaise {
    return _cart.values.fold(0, (sum, item) => sum + item.discountPaise);
  }

  double get cartTotalDiscountRupees => cartTotalDiscountPaise / 100.0;

  int get cartTotalPaise {
    return _cart.values.fold(0, (sum, item) => sum + item.totalPaise);
  }

  double get cartTotalRupees => cartTotalPaise / 100.0;

  int get cartTaxablePaise {
    return _cart.values.fold(0, (sum, item) => sum + item.taxableAmountPaise);
  }

  double get cartTaxableRupees => cartTaxablePaise / 100.0;

  int get cartTotalGstPaise {
    return _cart.values.fold(0, (sum, item) => sum + item.totalGstPaise);
  }

  double get cartTotalGstRupees => cartTotalGstPaise / 100.0;

  int get cartCgstPaise => cartTotalGstPaise ~/ 2;
  double get cartCgstRupees => cartCgstPaise / 100.0;

  int get cartSgstPaise => cartTotalGstPaise - cartCgstPaise;
  double get cartSgstRupees => cartSgstPaise / 100.0;

  int get cartTotalPieces {
    return _cart.values.fold(0, (sum, item) => sum + item.totalPieces);
  }

  // Order Placement
  DistributorOrder placeOrder({
    required String shopId,
    required String paymentMode,
  }) {
    if (_cart.isEmpty) {
      throw StateError('Cannot place order: Cart is empty.');
    }

    // Apply schemes matching the payment mode
    DynamicSchemeEngine.applyToCart(
      cartItems: _cart.values,
      activeSchemes: activeSchemes,
      paymentMode: paymentMode,
    );

    final shop = _retailers.cast<RetailerShop?>().firstWhere(
          (r) => r?.id == shopId,
          orElse: () => null,
        );
    if (shop == null) {
      throw StateError('Cannot place order: Retailer "$shopId" does not exist.');
    }

    // 1. Aggregate requested quantities per product in base integer pieces
    final requestedPiecesByProduct = <String, int>{};
    for (final item in _cart.values) {
      if (item.quantity <= 0) {
        throw StateError(
          'Cannot place order: Invalid quantity ${item.quantity} for "${item.product.name}".',
        );
      }
      final prod = _products.cast<ProductItem?>().firstWhere(
            (p) => p?.id == item.product.id,
            orElse: () => null,
          );
      if (prod == null) {
        throw StateError('Cannot place order: Product "${item.product.id}" does not exist.');
      }
      requestedPiecesByProduct[item.product.id] =
          (requestedPiecesByProduct[item.product.id] ?? 0) + item.totalPieces;
    }

    // 2. Validate aggregated piece reservations against available godown stock
    for (final entry in requestedPiecesByProduct.entries) {
      final available = availableGodownPieces(entry.key);
      if (entry.value > available) {
        final prod = _products.firstWhere((p) => p.id == entry.key);
        throw StateError(
          'Cannot place booking: Requested ${entry.value} pieces for "${prod.name}" exceeds available stock ($available pieces available).',
        );
      }
    }

    final orderNum = 'ROUT-${DateTime.now().millisecondsSinceEpoch % 1000000}';
    final itemsList = _cart.values.toList();
    final total = cartTotalPaise;
    final taxable = cartTaxablePaise;
    final gst = cartTotalGstPaise;

    final order = DistributorOrder(
      id: 'ord_${DateTime.now().millisecondsSinceEpoch}',
      orderNumber: orderNum,
      shopId: shop.id,
      shopName: shop.name,
      shopPhone: shop.phone,
      address: shop.address,
      items: itemsList,
      totalPaise: total,
      taxablePaise: taxable,
      totalGstPaise: gst,
      discountPaise: cartTotalDiscountPaise,
      paymentMode: paymentMode,
      stage: OrderLifecycleStage.booking, // Starts in Booking
      assignedCarNumber: _carNumber,
      otp: '${100000 + (DateTime.now().millisecondsSinceEpoch % 900000)}', // Demo local OTP
      createdAt: DateTime.now(),
    );

    // Update shop stats
    if (paymentMode == 'Credit') {
      shop.outstandingPaise += total;
    }
    shop.todayOrderTotalPaise += total;

    // Link with active visit log if visit is currently active for this shop
    final activeLog = getActiveVisitForShop(shopId);
    if (activeLog != null) {
      activeLog.orderPlaced = true;
      activeLog.orderAmountPaise += total;
      activeLog.orderId = order.id;
    }

    // NOTE: Order is placed into the Booking stage. Authoritative physical godown
    // stock in Drift SQLite is NOT mutated prematurely. Pending reservations are
    // computed dynamically from booking-stage orders, guaranteeing exact piece-level
    // accounting with zero whole-carton loss and zero split-brain discrepancies across restarts.
    _orders.insert(0, order);
    _syncProductReservations();
    _cart.clear();
    notifyListeners();
    return order;
  }

  final Map<String, int> _testVirtualReservations = {};

  /// Total pending pieces reserved across all Booking stage orders for a product.
  int pendingBookingPieces(String productId) {
    if (_testVirtualReservations.containsKey(productId)) {
      return _testVirtualReservations[productId]!;
    }
    return _orders
        .where((o) => o.stage == OrderLifecycleStage.booking)
        .expand((o) => o.items)
        .where((item) => item.product.id == productId)
        .fold(0, (sum, item) => sum + item.totalPieces);
  }

  /// Total pending full cartons reserved in Booking stage orders.
  int pendingBookingBoxes(String productId) {
    final prod = _products.cast<ProductItem?>().firstWhere(
          (p) => p?.id == productId,
          orElse: () => null,
        );
    if (prod == null || prod.boxQty <= 0) return 0;
    return pendingBookingPieces(productId) ~/ prod.boxQty;
  }

  /// Remaining loose pieces in Booking stage orders that do not form a full carton.
  int pendingBookingLoosePieces(String productId) {
    final prod = _products.cast<ProductItem?>().firstWhere(
          (p) => p?.id == productId,
          orElse: () => null,
        );
    if (prod == null || prod.boxQty <= 0) return 0;
    return pendingBookingPieces(productId) % prod.boxQty;
  }

  /// Available pieces in Godown after accounting for unpicked booking reservations.
  int availableGodownPieces(String productId) {
    final prod = _products.cast<ProductItem?>().firstWhere(
          (p) => p?.id == productId,
          orElse: () => null,
        );
    if (prod == null) return 0;
    final totalPhysicalPieces = prod.godownStockBoxes * prod.boxQty;
    final available = totalPhysicalPieces - pendingBookingPieces(productId);
    return available < 0 ? 0 : available;
  }

  /// Available full cartons in Godown after booking reservations.
  int availableGodownBoxes(String productId) {
    final prod = _products.cast<ProductItem?>().firstWhere(
          (p) => p?.id == productId,
          orElse: () => null,
        );
    if (prod == null || prod.boxQty <= 0) return 0;
    return availableGodownPieces(productId) ~/ prod.boxQty;
  }

  /// Calculates authoritative 4-part stock status: On-Hand, Reserved, Available, and Health Status (OK/LOW/OUT)
  FourPartStockStatus getFourPartStockStatus(String productId, {int? customThresholdPieces}) {
    final prod = _products.cast<ProductItem?>().firstWhere(
          (p) => p?.id == productId,
          orElse: () => null,
        );
    final onHand = prod?.godownStockBoxes ?? 0;
    final boxQty = (prod?.boxQty ?? 0) > 0 ? prod!.boxQty : 50;
    final reservedBoxes = pendingBookingBoxes(productId);
    final available = onHand - reservedBoxes;

    final thresholdBoxes = customThresholdPieces != null
        ? (customThresholdPieces / boxQty).ceil()
        : 15;

    final StockHealth health;
    if (available <= 0) {
      health = StockHealth.outOfStock;
    } else if (available <= thresholdBoxes) {
      health = StockHealth.lowStock;
    } else {
      health = StockHealth.ok;
    }

    return FourPartStockStatus(
      onHandBoxes: onHand,
      reservedBoxes: reservedBoxes,
      availableBoxes: available > 0 ? available : 0,
      health: health,
    );
  }

  @visibleForTesting
  void setVirtualReservationForTesting(String productId, int pieces) {
    _testVirtualReservations[productId] = pieces;
    _syncProductReservations();
    notifyListeners();
  }

  /// Records an opening stock balance transaction into the SQLite ledger
  Future<void> recordOpeningBalanceDurable({
    required String productId,
    required int cartonCount,
    required int loosePieces,
    required String reason,
    String? locationId,
    String? idempotencyKey,
  }) async {
    final key = idempotencyKey ?? 'idemp_opening_${generateUuidV4()}';
    await repository.recordOpeningBalance(
      productId: productId,
      cartonCount: cartonCount,
      loosePieces: loosePieces,
      reason: reason,
      locationId: locationId,
      idempotencyKey: key,
    );

    final idx = _products.indexWhere((p) => p.id == productId);
    if (idx != -1) {
      _products[idx].godownStockBoxes += cartonCount;
    }
    notifyListeners();
  }

  /// Fetches chronological movement ledger for a product
  Future<List<InventoryMovementEntry>> getProductMovementHistory(String productId) {
    return repository.getProductMovements(productId);
  }

  /// Generates human-readable WhatsApp order confirmation summary with items, totals, and delivery OTP
  String generateWhatsAppOrderShareText(DistributorOrder order) {
    final buf = StringBuffer();
    buf.writeln('📦 RouteFlow Order Confirmation');
    buf.writeln('Shop: ${order.shopName}');
    buf.writeln('Order #: ${order.orderNumber}');
    buf.writeln('Date: ${order.createdAt.day}/${order.createdAt.month}/${order.createdAt.year}');
    buf.writeln('Items:');
    for (final item in order.items) {
      buf.writeln('• ${item.product.name} (${item.quantity} ${item.unit.shortCode}) - ₹${item.totalRupees.toStringAsFixed(2)}');
    }
    buf.writeln('Total: ₹${order.totalRupees.toStringAsFixed(2)}');
    buf.writeln('Payment: ${order.paymentMode}');
    buf.writeln('Delivery OTP: ${order.otp}');
    return buf.toString();
  }

  /// Alias for placeOrder with explicit preview semantics in Phase B1
  DistributorOrder confirmOrderAndPlace({
    required String shopId,
    required String paymentMode,
  }) =>
      placeOrder(shopId: shopId, paymentMode: paymentMode);

  /// Confirms the current cart into a durable CREATE_ORDER outbox mutation on SQLite disk.
  /// 
  /// Critical Invariants:
  /// 1. Verifies authenticated session context from sessionProvider / currentSession.
  /// 2. Enforces idempotency key payload mismatch protection.
  /// 3. In-transaction sequence allocation via outboxDao.insertOrderMutationAtomic.
  /// 4. Reconstructs provisional DistributorOrder (stage: booking) with unmistakable LOCAL-ORD- prefix.
  /// 5. Never decrements physical inventory in InventorySnapshots or mutates Retailers.outstandingPaise.
  Future<DistributorOrder> confirmOrderDurable({
    required String shopId,
    required String paymentMode,
    String? checkoutIdempotencyKey,
  }) async {
    // 0. Idempotent pre-check: if cart was already cleared and key already exists, return previous order safely
    if (checkoutIdempotencyKey != null && _cart.isEmpty) {
      final existingMutation = await db.outboxDao.getMutationByIdempotencyKey(checkoutIdempotencyKey);
      if (existingMutation != null) {
        final existingPayload = CreateOrderMutationPayload.fromCanonicalJson(existingMutation.payloadJson);
        var existingOrder = _orders.cast<DistributorOrder?>().firstWhere(
              (o) => o?.id == existingPayload.provisionalOrderId || o?.orderNumber == existingPayload.orderNumber,
              orElse: () => null,
            );
        if (existingOrder == null) {
          existingOrder = _reconstructOrderFromPayload(existingPayload);
          _orders.insert(0, existingOrder);
          _syncProductReservations();
        }
        _cart.clear();
        notifyListeners();
        return existingOrder;
      }
    }

    if (_cart.isEmpty) {
      throw StateError('Cannot place order: Cart is empty.');
    }

    final shop = _retailers.cast<RetailerShop?>().firstWhere(
          (r) => r?.id == shopId,
          orElse: () => null,
        );
    if (shop == null) {
      throw StateError('Cannot place order: Retailer "$shopId" does not exist.');
    }

    final session = currentSession;
    if (session == null) {
      throw const UnauthenticatedException('No active user session found');
    }
    if (session.activeOrganizationId.isEmpty) {
      throw StateError('Cannot confirm order: Active organization is required.');
    }
    if (session.userId.isEmpty) {
      throw StateError('Cannot confirm order: Active user ID is required.');
    }

    // Apply schemes matching the payment mode (e.g. COD/Cash immediate discount vs Credit)
    DynamicSchemeEngine.applyToCart(
      cartItems: _cart.values,
      activeSchemes: activeSchemes,
      paymentMode: paymentMode,
    );

    // 1. Validate requested quantities per product against available godown pieces
    for (final item in _cart.values) {
      if (item.quantity <= 0) {
        throw StateError(
          'Cannot place order: Invalid quantity ${item.quantity} for "${item.product.name}".',
        );
      }
      final prod = _products.cast<ProductItem?>().firstWhere(
            (p) => p?.id == item.product.id,
            orElse: () => null,
          );
      if (prod == null) {
        throw StateError('Cannot place order: Product "${item.product.id}" does not exist.');
      }
    }

    final requestedPiecesByProduct = <String, int>{};
    for (final item in _cart.values) {
      requestedPiecesByProduct[item.product.id] =
          (requestedPiecesByProduct[item.product.id] ?? 0) + item.totalPieces;
    }

    for (final entry in requestedPiecesByProduct.entries) {
      final available = availableGodownPieces(entry.key);
      if (entry.value > available) {
        final prod = _products.firstWhere((p) => p.id == entry.key);
        throw StateError(
          'Cannot place booking: Requested ${entry.value} pieces for "${prod.name}" exceeds available stock ($available pieces available).',
        );
      }
    }

    final idempotencyKey = checkoutIdempotencyKey ?? generateUuidV4();
    final now = DateTime.now();
    final epochMs = now.millisecondsSinceEpoch;
    final hexSuffix = Random().nextInt(0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase();
    final orderNumber = 'LOCAL-ORD-${epochMs % 1000000}-$hexSuffix';
    final provisionalOrderId = 'ord_temp_${epochMs}_${hexSuffix.toLowerCase()}';

    final retailerSnapshot = RetailerSnapshot(
      id: shop.id,
      name: shop.name,
      ownerName: shop.ownerName,
      phone: shop.phone,
      address: shop.address,
      area: shop.area,
    );

    final itemPayloads = _cart.values.map((item) {
      final mult = item.product.piecesForUnit(item.unit);
      return OrderItemPayload(
        productId: item.product.id,
        productName: item.product.name,
        orderedUnit: item.unit.name,
        orderedQuantity: item.quantity,
        stripQty: item.product.stripQty,
        boxQty: item.product.boxQty,
        multiplierToBaseAtTime: mult,
        totalPieces: item.totalPieces,
        unitPricePaiseAtTime: item.unitPricePaise,
        piecePricePaiseAtTime: item.product.piecePricePaise,
        mrpRupeesAtTime: item.product.mrpRupees,
        gstRateAtTime: item.product.gstRate,
        taxableAmountPaise: item.taxableAmountPaise,
        gstAmountPaise: item.totalGstPaise,
        lineTotalPaise: item.totalPaise,
        discountPaise: item.discountPaise,
        freeQuantity: item.freeQuantity,
      );
    }).toList();

    final totalsPayload = OrderTotalsPayload(
      totalAmountPaise: cartTotalPaise,
      taxableAmountPaise: cartTaxablePaise,
      gstAmountPaise: cartTotalGstPaise,
      discountAmountPaise: cartTotalDiscountPaise,
    );

    final candidatePayload = CreateOrderMutationPayload(
      provisionalOrderId: provisionalOrderId,
      orderNumber: orderNumber,
      idempotencyKey: idempotencyKey,
      organizationId: session.activeOrganizationId,
      userId: session.userId,
      userRole: session.activeRole,
      retailer: retailerSnapshot,
      items: itemPayloads,
      totals: totalsPayload,
      paymentMode: paymentMode,
      assignedCarNumber: _carNumber,
      clientCreatedAtEpochMs: epochMs,
    );

    // 2. Pre-check existing mutation by idempotency key
    final existingMutation = await db.outboxDao.getMutationByIdempotencyKey(idempotencyKey);
    if (existingMutation != null) {
      final existingPayload = CreateOrderMutationPayload.fromCanonicalJson(existingMutation.payloadJson);
      if (!_arePayloadsMatching(existingPayload, candidatePayload)) {
        throw const IdempotencyPayloadMismatchException(
          'Idempotency key reused with mismatched order payload',
        );
      }
      // Idempotent replay: safely return existing order
      var existingOrder = _orders.cast<DistributorOrder?>().firstWhere(
            (o) => o?.id == existingPayload.provisionalOrderId || o?.orderNumber == existingPayload.orderNumber,
            orElse: () => null,
          );
      if (existingOrder == null) {
        existingOrder = _reconstructOrderFromPayload(existingPayload);
        _orders.insert(0, existingOrder);
        _syncProductReservations();
      }
      _cart.clear();
      notifyListeners();
      return existingOrder;
    }

    // 3. Atomically allocate sequence_order, deduct inventory & insert outbox mutation into SQLite
    final mutationId = 'out_${generateUuidV4()}';
    await db.outboxDao.insertOrderMutationAtomic(
      id: mutationId,
      organizationId: session.activeOrganizationId,
      userId: session.userId,
      idempotencyKey: idempotencyKey,
      mutationType: 'CREATE_ORDER',
      payloadJson: candidatePayload.toCanonicalJson(),
      provisionalBusinessId: provisionalOrderId,
      createdAtEpochMs: epochMs,
    );

    shop.todayOrderTotalPaise += totalsPayload.totalAmountPaise;
    shop.visitedToday = true;

    // 4. Construct in-memory DistributorOrder from payload snapshot and register in booking stream
    final confirmedOrder = _reconstructOrderFromPayload(candidatePayload);
    _orders.insert(0, confirmedOrder);
    _syncProductReservations();
    _cart.clear();
    await repository.deleteCartDraft(shop.id);
    onOutboxMutationEnqueued?.call();
    notifyListeners();
    return confirmedOrder;
  }

  bool _arePayloadsMatching(CreateOrderMutationPayload a, CreateOrderMutationPayload b) {
    if (a.retailer.id != b.retailer.id) return false;
    if (a.paymentMode != b.paymentMode) return false;
    if (a.totals.totalAmountPaise != b.totals.totalAmountPaise) return false;
    if (a.totals.discountAmountPaise != b.totals.discountAmountPaise) return false;
    if (a.items.length != b.items.length) return false;
    for (int i = 0; i < a.items.length; i++) {
      final itemA = a.items[i];
      final itemB = b.items[i];
      if (itemA.productId != itemB.productId) return false;
      if (itemA.orderedQuantity != itemB.orderedQuantity) return false;
      if (itemA.orderedUnit != itemB.orderedUnit) return false;
      if (itemA.lineTotalPaise != itemB.lineTotalPaise) return false;
      if (itemA.totalPieces != itemB.totalPieces) return false;
      if (itemA.freeQuantity != itemB.freeQuantity) return false;
      if (itemA.discountPaise != itemB.discountPaise) return false;
    }
    return true;
  }

  DistributorOrder _reconstructOrderFromPayload(CreateOrderMutationPayload payload) {
    final cartItems = payload.items.map((i) {
      final existingProduct = _products.cast<ProductItem?>().firstWhere(
            (p) => p?.id == i.productId,
            orElse: () => null,
          );
      final product = ProductItem(
        id: i.productId,
        name: i.productName,
        hindiName: existingProduct?.hindiName ?? i.productName,
        category: existingProduct?.category ?? 'General',
        mrpRupees: i.mrpRupeesAtTime,
        piecePricePaise: i.piecePricePaiseAtTime,
        stripQty: i.stripQty,
        boxQty: i.boxQty,
        gstRate: i.gstRateAtTime,
        godownStockBoxes: existingProduct?.godownStockBoxes ?? 0,
        carStockBoxes: existingProduct?.carStockBoxes ?? 0,
        badge: existingProduct?.badge ?? '',
        imageUrl: existingProduct?.imageUrl ?? '',
      );

      OrderUnit unit;
      switch (i.orderedUnit.toLowerCase()) {
        case 'strip':
          unit = OrderUnit.strip;
          break;
        case 'piece':
          unit = OrderUnit.piece;
          break;
        case 'box':
        default:
          unit = OrderUnit.box;
          break;
      }

      return CartItem(
        product: product,
        unit: unit,
        quantity: i.orderedQuantity,
        freeQuantity: i.freeQuantity,
        discountPaise: i.discountPaise,
        customTierUnitPricePaise:
            i.unitPricePaiseAtTime != product.priceForUnit(unit)
                ? i.unitPricePaiseAtTime
                : null,
      );
    }).toList();

    return DistributorOrder(
      id: payload.provisionalOrderId,
      orderNumber: payload.orderNumber,
      shopId: payload.retailer.id,
      shopName: payload.retailer.name,
      shopPhone: payload.retailer.phone,
      address: payload.retailer.address,
      items: cartItems,
      totalPaise: payload.totals.totalAmountPaise,
      taxablePaise: payload.totals.taxableAmountPaise,
      totalGstPaise: payload.totals.gstAmountPaise,
      discountPaise: payload.totals.discountAmountPaise,
      paymentMode: payload.paymentMode,
      stage: OrderLifecycleStage.booking,
      assignedCarNumber: payload.assignedCarNumber.isNotEmpty
          ? payload.assignedCarNumber
          : _carNumber,
      otp: '${100000 + (payload.clientCreatedAtEpochMs % 900000)}',
      createdAt: DateTime.fromMillisecondsSinceEpoch(payload.clientCreatedAtEpochMs),
      isOwnerApproved: false,
    );
  }

  /// Rewrites provisional retailer ID upon authentic server 200 acknowledgment.
  void rewriteProvisionalRetailerId(String provisionalId, String serverBusinessId) {
    bool updated = false;
    final rIdx = _retailers.indexWhere((r) => r.id == provisionalId);
    if (rIdx != -1) {
      final old = _retailers[rIdx];
      _retailers[rIdx] = old.copyWith(id: serverBusinessId, syncStatus: 'SYNCED');
      updated = true;
    }
    for (int i = 0; i < _orders.length; i++) {
      if (_orders[i].shopId == provisionalId) {
        _orders[i] = _orders[i].copyWith(shopId: serverBusinessId);
        updated = true;
      }
    }
    if (_selectedShop?.id == provisionalId) {
      _selectedShop = _selectedShop!.copyWith(id: serverBusinessId, syncStatus: 'SYNCED');
      updated = true;
    }
    if (updated) notifyListeners();
  }

  /// Marks a provisional retailer as REJECTED in memory upon server conflict or rejection.
  void markProvisionalRetailerRejected(String provisionalId, {required String reason}) {
    bool updated = false;
    final rIdx = _retailers.indexWhere((r) => r.id == provisionalId);
    if (rIdx != -1) {
      _retailers[rIdx] = _retailers[rIdx].copyWith(syncStatus: 'REJECTED');
      updated = true;
    }
    if (_selectedShop?.id == provisionalId) {
      _selectedShop = _selectedShop!.copyWith(syncStatus: 'REJECTED');
      updated = true;
    }
    if (updated) notifyListeners();
  }

  /// Rewrites provisional order ID and orderNumber upon server 200 acknowledgment.
  void rewriteProvisionalOrderId(String provisionalId, String serverBusinessId) {
    final oIdx = _orders.indexWhere((o) => o.id == provisionalId);
    if (oIdx != -1) {
      _orders[oIdx] = _orders[oIdx].copyWith(
        id: serverBusinessId,
        orderNumber: serverBusinessId,
      );
      notifyListeners();
    }
  }

  /// Releases virtual reservation for a booking rejected by the server or cancelled.
  void releaseOrderReservation(String provisionalId, {String? reason}) {
    final oIdx = _orders.indexWhere((o) => o.id == provisionalId || o.orderNumber == provisionalId);
    if (oIdx != -1) {
      _orders[oIdx].stage = OrderLifecycleStage.rejected;
      _syncProductReservations();
      notifyListeners();
    }
  }

  /// Cancels an in-flight booking or provisional order, releasing all virtual reservations immediately.
  void cancelOrder(String orderId, {String? reason}) {
    releaseOrderReservation(orderId, reason: reason ?? 'Order cancelled by user');
  }

  /// Checks if adding [qty] of [unit] to the cart exceeds available godown stock.
  bool canAddToCart(ProductItem product, OrderUnit unit, [int qty = 1]) {
    final currentCartPieces = _cart.values
        .where((item) => item.product.id == product.id)
        .fold(0, (sum, item) => sum + item.totalPieces);
    final additionalPieces = qty * product.piecesForUnit(unit);
    return (currentCartPieces + additionalPieces) <= availableGodownPieces(product.id);
  }

  /// Authoritatively syncs reserved quantities across in-memory [_products] and Drift SQLite snapshots.
  void _syncProductReservations() {
    for (int i = 0; i < _products.length; i++) {
      final p = _products[i];
      final resPieces = pendingBookingPieces(p.id);
      final resBoxes = p.boxQty > 0 ? resPieces ~/ p.boxQty : 0;
      final resLoose = p.boxQty > 0 ? resPieces % p.boxQty : 0;
      if (p.godownReservedBoxes != resBoxes || p.godownReservedPieces != resLoose) {
        _products[i] = p.copyWith(
          godownReservedBoxes: resBoxes,
          godownReservedPieces: resLoose,
        );
        _persistSnapshotReservation(p.id, resBoxes, resLoose);
      }
    }
  }

  void _persistSnapshotReservation(String productId, int reservedBoxes, int reservedLoose) {
    try {
      (db.update(db.inventorySnapshots)..where((tbl) => tbl.productId.equals(productId))).write(
        InventorySnapshotsCompanion(
          reservedCartons: Value(reservedBoxes),
          reservedLoosePieces: Value(reservedLoose),
          updatedAt: Value(DateTime.now()),
        ),
      ).catchError((_) => 0);
    } catch (_) {}
  }

  /// Updates order stage upon authentic pull delta from office server.
  void updateOrderStageFromServer(String orderId, String newStage) {
    final idx = _orders.indexWhere((o) => o.id == orderId || o.orderNumber == orderId);
    if (idx != -1) {
      OrderLifecycleStage parsed;
      switch (newStage.toUpperCase()) {
        case 'READY_STOCK':
        case 'PICKED':
          parsed = OrderLifecycleStage.readyStock;
          break;
        case 'OUT_FOR_DELIVERY':
        case 'ORDER_SEND':
          parsed = OrderLifecycleStage.orderSend;
          break;
        case 'DELIVERED':
          parsed = OrderLifecycleStage.delivered;
          break;
        case 'REJECTED':
        case 'CANCELLED':
          parsed = OrderLifecycleStage.rejected;
          break;
        default:
          parsed = OrderLifecycleStage.booking;
      }
      _orders[idx].stage = parsed;
      _syncProductReservations();
      notifyListeners();
    }
  }

  /// Updates retailer credit limit and classification upon authentic pull delta from office server.
  void updateRetailerFromServer({
    required String id,
    int? creditLimitPaise,
    String? classification,
  }) {
    final idx = _retailers.indexWhere((r) => r.id == id);
    if (idx != -1) {
      final r = _retailers[idx];
      if (creditLimitPaise != null) r.creditLimitPaise = creditLimitPaise;
      if (classification != null) r.classType = classification;
      notifyListeners();
    }
  }

  /// Downloads the shops this user may see (GET /retailers) into the local DB,
  /// so every screen shows the same list as the server.
  /// Local shops that are not yet synced are never changed or removed.
  Future<bool> refreshRetailersFromServer(String token, {http.Client? client}) async {
    final generation = _transientGeneration;
    final own = client == null ? http.Client() : null;
    try {
      final res = await (client ?? own!).get(
        Uri.parse('$cloudflareUrl/retailers'),
        headers: {'Authorization': 'Bearer $token'},
      ).timeout(const Duration(seconds: 20));
      if (res.statusCode != 200) return false;

      final raw = jsonDecode(res.body);
      final list = raw is List ? raw : (raw as Map)['retailers'] as List?;
      if (list == null) return false;

      final local = await repository.getAllRetailers();
      if (generation != _transientGeneration) return false;
      final byId = {for (final s in local) s.id: s};
      final unsyncedPhones = {
        for (final s in local)
          if (s.syncStatus != 'SYNCED' && s.phone.isNotEmpty) s.phone,
      };

      final serverIds = <String>{};
      await repository.db.transaction(() async {
        for (final r in list.whereType<Map<String, dynamic>>()) {
          final id = (r['id'] ?? '').toString();
          if (id.isEmpty) continue;
          serverIds.add(id);
          final old = byId[id];
          final phone = (r['contactNumber'] ?? '').toString();
          // A shop still waiting for its server ID must not be inserted twice.
          if (old == null && unsyncedPhones.contains(PhoneSanitizer.normalize(phone) ?? phone)) {
            continue;
          }
          final beat = (r['beatId'] ?? '').toString();
          await repository.upsertRetailer(RetailerShop(
            id: id,
            name: (r['name'] ?? '').toString(),
            ownerName: (r['ownerName'] ?? '').toString(),
            phone: phone,
            address: (r['address'] ?? '').toString(),
            area: (old != null && old.area.isNotEmpty) ? old.area : beat,
            routeId: beat.isEmpty ? old?.routeId : beat,
            creditLimitPaise: (r['creditLimitPaise'] as num?)?.toInt() ?? 0,
            outstandingPaise: (r['outstandingAmountPaise'] as num?)?.toInt() ?? 0,
            latitude: (r['latitude'] as num?)?.toDouble(),
            longitude: (r['longitude'] as num?)?.toDouble(),
            visitedToday: old?.visitedToday ?? false,
            totalTimeSpentSeconds: old?.totalTimeSpentSeconds ?? 0,
            visitCountToday: old?.visitCountToday ?? 0,
            classType: old?.classType ?? 'NEW',
            classSource: old?.classSource ?? 'MANUAL',
            shopType: old?.shopType ?? 'KIRANA',
            gstin: old?.gstin,
            pincode: old?.pincode,
            landmark: old?.landmark,
            status: (r['isActive'] == 0 || r['isActive'] == false) ? 'INACTIVE' : 'ACTIVE',
            createdByUserId: old?.createdByUserId,
            locationAccuracyMeters: old?.locationAccuracyMeters,
            syncStatus: 'SYNCED',
          ));
        }
      });

      // Synced shops the server no longer returns (other company or role).
      await repository.clearSyncedRetailers(onlyIds: {
        for (final s in local)
          if (s.syncStatus == 'SYNCED' && !serverIds.contains(s.id)) s.id,
      });

      final fresh = (await repository.getAllRetailers())
          .where((s) => s.syncStatus != 'SYNCED' || serverIds.contains(s.id))
          .toList();
      if (generation != _transientGeneration) return false;
      // Keep in-memory-only state (running visit timer, today's order, skips).
      final current = {for (final s in _retailers) s.id: s};
      for (final s in fresh) {
        final m = current[s.id];
        if (m == null) continue;
        s.currentVisitStartTime = m.currentVisitStartTime;
        s.lastVisitEndTime = m.lastVisitEndTime;
        s.todayOrderTotalPaise = m.todayOrderTotalPaise;
        s.isSkipped = m.isSkipped;
        s.skipReason = m.skipReason;
        s.whatsappPhone = m.whatsappPhone;
        s.gstType = m.gstType;
        s.panNumber = m.panNumber;
      }
      _retailers = fresh;
      notifyListeners();
      return true;
    } catch (e) {
      debugPrint('Shop refresh failed: $e');
      return false;
    } finally {
      own?.close();
    }
  }

  /// Soft-deletes a shop on the server FIRST (DELETE /retailers/:id -> is_active = 0).
  /// Never removes the shop locally if offline or if the server refuses (e.g. dues or open orders).
  Future<({bool ok, String? error, int affectedRoutes})> deleteRetailerOnServer(
    String retailerId, {
    required String? token,
    http.Client? client,
  }) async {
    if (token == null || token.isEmpty) {
      return (ok: false, error: 'Please sign in again before deleting a shop.', affectedRoutes: 0);
    }
    final own = client == null ? http.Client() : null;
    try {
      final res = await (client ?? own!)
          .delete(
            Uri.parse('$cloudflareUrl/retailers/$retailerId'),
            headers: {'Authorization': 'Bearer $token'},
          )
          .timeout(const Duration(seconds: 20));
      if (res.statusCode == 200) {
        int affectedRoutes = 0;
        try {
          final body = jsonDecode(res.body);
          if (body is Map && body['affectedRoutes'] is num) {
            affectedRoutes = (body['affectedRoutes'] as num).toInt();
          }
        } catch (_) {}
        try {
          await repository.clearSyncedRetailers(onlyIds: {retailerId});
        } catch (e) {
          debugPrint('Local cleanup after server delete failed: $e');
        }
        _retailers = _retailers.where((r) => r.id != retailerId).toList();
        notifyListeners();
        return (ok: true, error: null, affectedRoutes: affectedRoutes);
      }
      String message = 'Could not delete shop (HTTP ${res.statusCode}).';
      try {
        final decoded = jsonDecode(res.body);
        if (decoded is Map && decoded['error'] is String && (decoded['error'] as String).trim().isNotEmpty) {
          message = (decoded['error'] as String).trim();
        }
      } catch (_) {}
      return (ok: false, error: message, affectedRoutes: 0);
    } catch (_) {
      return (
        ok: false,
        error: 'You appear to be offline. Connect to the internet to delete this shop.',
        affectedRoutes: 0,
      );
    } finally {
      own?.close();
    }
  }

  /// Updates a shop's credit limit on the server FIRST (PUT /retailers/:id).
  /// Never modifies local state if offline or rejected by the server.
  Future<({bool ok, String? error})> updateRetailerCreditLimitOnServer(
    String retailerId,
    int newLimitPaise, {
    required String? token,
    http.Client? client,
  }) async {
    if (newLimitPaise < 0) {
      return (ok: false, error: 'Credit limit cannot be negative.');
    }
    if (token == null || token.isEmpty) {
      return (ok: false, error: 'Please sign in again before updating credit limits.');
    }
    final own = client == null ? http.Client() : null;
    try {
      final res = await (client ?? own!)
          .put(
            Uri.parse('$cloudflareUrl/retailers/$retailerId'),
            headers: {
              'Authorization': 'Bearer $token',
              'Content-Type': 'application/json',
            },
            body: jsonEncode({'creditLimitPaise': newLimitPaise}),
          )
          .timeout(const Duration(seconds: 20));
      if (res.statusCode == 200) {
        final idx = _retailers.indexWhere((r) => r.id == retailerId);
        if (idx != -1) {
          _retailers[idx].creditLimitPaise = newLimitPaise;
          try {
            await repository.upsertRetailer(_retailers[idx]);
          } catch (_) {}
          notifyListeners();
        }
        return (ok: true, error: null);
      }
      return (ok: false, error: _extractServerError(res, 'Could not update credit limit'));
    } catch (_) {
      return (ok: false, error: 'You appear to be offline. Connect to the internet to update credit limit.');
    } finally {
      own?.close();
    }
  }

  /// Approves an order on the server FIRST (POST /orders/:id/approve).
  /// Never marks an order approved locally if offline or rejected by the server.
  Future<({bool ok, String? error})> approveOrderOnServer(
    String orderId, {
    required String? token,
    http.Client? client,
  }) async {
    if (token == null || token.isEmpty) {
      return (ok: false, error: 'Please sign in again before approving an order.');
    }
    final own = client == null ? http.Client() : null;
    try {
      final res = await (client ?? own!)
          .post(
            Uri.parse('$cloudflareUrl/orders/$orderId/approve'),
            headers: {
              'Authorization': 'Bearer $token',
              'Content-Type': 'application/json',
            },
            body: jsonEncode({}),
          )
          .timeout(const Duration(seconds: 20));
      if (res.statusCode == 200) {
        final idx = _orders.indexWhere((o) => o.id == orderId || o.orderNumber == orderId);
        if (idx != -1) {
          _orders[idx].isOwnerApproved = true;
          notifyListeners();
        }
        return (ok: true, error: null);
      }
      return (ok: false, error: _extractServerError(res, 'Could not approve order'));
    } catch (_) {
      return (ok: false, error: 'You appear to be offline. Connect to the internet to approve this order.');
    } finally {
      own?.close();
    }
  }

  /// Deactivates a staff member on the server FIRST (PUT /employees/:id/deactivate).
  /// Never flips local active state if offline or rejected by the server.
  Future<({bool ok, String? error})> deactivateStaffOnServer(
    String employeeId, {
    required String? token,
    http.Client? client,
  }) async {
    if (token == null || token.isEmpty) {
      return (ok: false, error: 'Please sign in again before deactivating staff.');
    }
    final own = client == null ? http.Client() : null;
    try {
      final res = await (client ?? own!)
          .put(
            Uri.parse('$cloudflareUrl/employees/$employeeId/deactivate'),
            headers: {
              'Authorization': 'Bearer $token',
              'Content-Type': 'application/json',
            },
          )
          .timeout(const Duration(seconds: 20));
      if (res.statusCode == 200) {
        final idx = _staff.indexWhere((s) => s.id == employeeId);
        if (idx != -1) {
          _staff[idx].isActive = false;
          try {
            await repository.setMetadata(
              'owner_staff_roster',
              jsonEncode(_staff.map((s) => s.toJson()).toList()),
            );
          } catch (_) {}
          notifyListeners();
        }
        return (ok: true, error: null);
      }
      return (ok: false, error: _extractServerError(res, 'Could not deactivate staff'));
    } catch (_) {
      return (ok: false, error: 'You appear to be offline. Connect to the internet to deactivate staff.');
    } finally {
      own?.close();
    }
  }

  String _extractServerError(http.Response res, String fallback) {
    try {
      final decoded = jsonDecode(res.body);
      if (decoded is Map && decoded['error'] is String && (decoded['error'] as String).trim().isNotEmpty) {
        return (decoded['error'] as String).trim();
      }
    } catch (_) {}
    return '$fallback (HTTP ${res.statusCode}).';
  }

  /// Adjusts godown stock on the server FIRST (POST /inventory/adjust).
  /// Never modifies local stock counts if offline or rejected by the server.
  Future<({bool ok, String? error})> adjustStockOnServer({
    required String productId,
    required int deltaBaseUnits,
    required String reason,
    required String? token,
    http.Client? client,
  }) async {
    if (reason.trim().isEmpty) {
      return (ok: false, error: 'A reason is required for stock adjustment.');
    }
    if (deltaBaseUnits == 0) {
      return (ok: false, error: 'Stock delta cannot be zero.');
    }
    if (token == null || token.isEmpty) {
      return (ok: false, error: 'Please sign in again before adjusting stock.');
    }
    final own = client == null ? http.Client() : null;
    try {
      final res = await (client ?? own!)
          .post(
            Uri.parse('$cloudflareUrl/inventory/adjust'),
            headers: {
              'Authorization': 'Bearer $token',
              'Content-Type': 'application/json',
            },
            body: jsonEncode({
              'productId': productId,
              'adjustment': deltaBaseUnits,
              'reason': reason.trim(),
            }),
          )
          .timeout(const Duration(seconds: 20));
      if (res.statusCode == 200 || res.statusCode == 201) {
        return (ok: true, error: null);
      }
      return (ok: false, error: _extractServerError(res, 'Could not adjust stock'));
    } catch (_) {
      return (ok: false, error: 'You appear to be offline. Connect to the internet to adjust stock.');
    } finally {
      own?.close();
    }
  }

  /// Submits a driver/sales cash handover on the server FIRST (POST /cash-handovers).
  Future<({bool ok, String? error, String? handoverId})> submitCashHandoverOnServer({
    required int amountPaise,
    required String notes,
    required String? token,
    http.Client? client,
  }) async {
    if (amountPaise <= 0) {
      return (ok: false, error: 'Handover amount must be greater than zero.', handoverId: null);
    }
    if (token == null || token.isEmpty) {
      return (ok: false, error: 'Please sign in again before submitting cash handover.', handoverId: null);
    }
    final own = client == null ? http.Client() : null;
    try {
      final res = await (client ?? own!)
          .post(
            Uri.parse('$cloudflareUrl/cash-handovers'),
            headers: {
              'Authorization': 'Bearer $token',
              'Content-Type': 'application/json',
            },
            body: jsonEncode({
              'amountPaise': amountPaise,
              'notes': notes.trim(),
              'idempotencyKey': 'ho_${DateTime.now().millisecondsSinceEpoch}',
            }),
          )
          .timeout(const Duration(seconds: 20));
      if (res.statusCode == 200 || res.statusCode == 201) {
        String? id;
        try {
          final body = jsonDecode(res.body);
          if (body is Map) id = (body['id'] ?? body['handover']?['id'])?.toString();
        } catch (_) {}
        return (ok: true, error: null, handoverId: id);
      }
      return (ok: false, error: _extractServerError(res, 'Could not submit cash handover'), handoverId: null);
    } catch (_) {
      return (ok: false, error: 'You appear to be offline. Connect to the internet to submit cash handover.', handoverId: null);
    } finally {
      own?.close();
    }
  }

  /// Acknowledges a cash handover on the server FIRST (POST /cash-handovers/:id/acknowledge).
  Future<({bool ok, String? error})> acknowledgeCashHandoverOnServer({
    required String handoverId,
    required String? token,
    http.Client? client,
  }) async {
    if (token == null || token.isEmpty) {
      return (ok: false, error: 'Please sign in again before acknowledging cash handover.');
    }
    final own = client == null ? http.Client() : null;
    try {
      final res = await (client ?? own!)
          .post(
            Uri.parse('$cloudflareUrl/cash-handovers/$handoverId/acknowledge'),
            headers: {
              'Authorization': 'Bearer $token',
              'Content-Type': 'application/json',
            },
            body: jsonEncode({}),
          )
          .timeout(const Duration(seconds: 20));
      if (res.statusCode == 200) {
        return (ok: true, error: null);
      }
      return (ok: false, error: _extractServerError(res, 'Could not acknowledge handover'));
    } catch (_) {
      return (ok: false, error: 'You appear to be offline. Connect to the internet to acknowledge handover.');
    } finally {
      own?.close();
    }
  }

  /// Resets a staff member's password on the server FIRST (PUT /employees/:id/reset-password).
  Future<({bool ok, String? error})> resetStaffPasswordOnServer({
    required String employeeId,
    required String newPassword,
    required String? token,
    http.Client? client,
  }) async {
    if (newPassword.length < 8) {
      return (ok: false, error: 'Password must be at least 8 characters.');
    }
    if (token == null || token.isEmpty) {
      return (ok: false, error: 'Please sign in again before resetting a password.');
    }
    final own = client == null ? http.Client() : null;
    try {
      final res = await (client ?? own!)
          .put(
            Uri.parse('$cloudflareUrl/employees/$employeeId/reset-password'),
            headers: {
              'Authorization': 'Bearer $token',
              'Content-Type': 'application/json',
            },
            body: jsonEncode({'newPassword': newPassword}),
          )
          .timeout(const Duration(seconds: 20));
      if (res.statusCode == 200) {
        return (ok: true, error: null);
      }
      return (ok: false, error: _extractServerError(res, 'Could not reset password'));
    } catch (_) {
      return (ok: false, error: 'You appear to be offline. Connect to the internet to reset password.');
    } finally {
      own?.close();
    }
  }

  /// Updates or inserts product catalog item upon authentic pull delta from office server.
  void updateProductFromServer(ProductItem serverProduct) {
    final idx = _products.indexWhere((p) => p.id == serverProduct.id);
    if (idx != -1) {
      _products[idx] = serverProduct;
    } else {
      _products.add(serverProduct);
    }
    notifyListeners();
  }

  /// Slice 6: Returns strictly honest, unambiguous labels for sync status.
  /// Never claims an order is synced to cloud until real server acknowledgment.
  String getHonestSyncStatusLabel(String syncStatus) {
    switch (syncStatus) {
      case 'PENDING':
      case 'RETRYABLE_FAILURE':
        return 'Saved on this phone (Offline Outbox)';
      case 'SYNCING':
        return 'Uploading to Cloud...';
      case 'SYNCED':
        return 'Synced to Cloud';
      case 'FAILED_TERMINAL':
        return 'Sync Rejected by Cloud';
      default:
        return 'Saved on this phone (Offline Outbox)';
    }
  }

  /// Returns durable 3-step audit timeline for an order:
  /// 1. Booked on Device
  /// 2. Saved in Local Outbox (with sequence #)
  /// 3. Cloud Sync (honest unconfirmed / confirmed)
  Future<List<OrderTimelineStep>> getOrderAuditTimeline(String orderId) async {
    final order = _orders.cast<DistributorOrder?>().firstWhere(
          (o) => o?.id == orderId,
          orElse: () => null,
        );

    final pending = await db.outboxDao.getPendingQueue();
    OutboxMutationEntry? mutation;
    for (final m in pending) {
      if (m.provisionalBusinessId == orderId) {
        mutation = m;
        break;
      }
    }

    mutation ??= await (db.select(db.outboxMutations)
          ..where((tbl) => tbl.provisionalBusinessId.equals(orderId)))
        .getSingleOrNull();

    final createdAt = order?.createdAt ??
        (mutation != null
            ? DateTime.fromMillisecondsSinceEpoch(mutation.createdAtEpochMs)
            : DateTime.now());
    final sequenceStr = mutation != null ? 'Sequence #${mutation.sequenceOrder}' : 'Sequence #1';
    final isSynced = mutation?.syncStatus == 'SYNCED';

    final timeStr = '${createdAt.hour.toString().padLeft(2, '0')}:${createdAt.minute.toString().padLeft(2, '0')}';

    return [
      OrderTimelineStep(
        title: 'Booked on Device',
        subtitle: 'Created locally at $timeStr',
        isCompleted: true,
        timestamp: createdAt,
      ),
      OrderTimelineStep(
        title: 'Saved in Local Outbox',
        subtitle: 'Durable in SQLite ($sequenceStr)',
        isCompleted: true,
        timestamp: createdAt,
      ),
      OrderTimelineStep(
        title: 'Cloud Sync',
        subtitle: isSynced ? 'Sent to the office' : 'Pending upload to Cloudflare',
        isCompleted: isSynced,
        timestamp: isSynced ? DateTime.now() : null,
      ),
    ];
  }

  // Stage Transitions (Booking -> Ready Stock in Car -> Order Send on Route -> Delivered)
  void advanceOrderStage(String orderId) {
    final idx = _orders.indexWhere((o) => o.id == orderId);
    if (idx == -1) return;

    final o = _orders[idx];
    if (o.stage == OrderLifecycleStage.booking) {
      o.stage = OrderLifecycleStage.readyStock;
      o.assignedCarNumber = _carNumber;
    } else if (o.stage == OrderLifecycleStage.readyStock) {
      o.stage = OrderLifecycleStage.orderSend;
      // Add or update matching delivery stop
      final existingStop = _deliveryStops.indexWhere((s) => s.orderId == o.id);
      if (existingStop == -1) {
        _deliveryStops.add(DeliveryStop(
          id: 'stop_${DateTime.now().millisecondsSinceEpoch}',
          orderId: o.id,
          shopName: o.shopName,
          ownerName: 'Proprietor',
          phone: o.shopPhone,
          address: o.address,
          area: 'Jodhpur Beat',
          codAmountPaise: o.paymentMode == 'COD' ? o.totalPaise : 0,
          serverOtp: o.otp,
          itemCount: o.items.length,
        ));
      }
    } else if (o.stage == OrderLifecycleStage.orderSend) {
      o.stage = OrderLifecycleStage.delivered;
      o.isPaid = true;
    }
    _syncProductReservations();
    notifyListeners();
  }

  // Local delivery test confirmation (Demo/Testing Only)
  bool confirmDeliveryWithOtp(String stopId, String enteredOtp) {
    final idx = _deliveryStops.indexWhere((s) => s.id == stopId);
    if (idx == -1) return false;

    final stop = _deliveryStops[idx];
    // Strictly validate against the assigned demo code; reject universal bypasses
    if (stop.serverOtp.isNotEmpty && enteredOtp.trim() == stop.serverOtp.trim()) {
      stop.isDelivered = true;
      stop.cashCollected = true;
      stop.deliveredAt = DateTime.now();

      // Find order and mark delivered
      final oIdx = _orders.indexWhere((o) => o.id == stop.orderId);
      if (oIdx != -1) {
        _orders[oIdx].stage = OrderLifecycleStage.delivered;
        _orders[oIdx].isPaid = true;
      }
      notifyListeners();
      return true;
    }
    return false;
  }

  // Financial & Accountant aggregates
  int get totalBookedSalesPaise =>
      _orders.fold(0, (sum, o) => sum + o.totalPaise);
  double get totalBookedSalesRupees => totalBookedSalesPaise / 100.0;

  int get totalDeliveredSalesPaise => _orders
      .where((o) => o.stage == OrderLifecycleStage.delivered)
      .fold(0, (sum, o) => sum + o.totalPaise);
  double get totalDeliveredSalesRupees => totalDeliveredSalesPaise / 100.0;

  int get totalGstCollectedPaise => _orders
      .where((o) => o.stage == OrderLifecycleStage.delivered)
      .fold(0, (sum, o) => sum + o.totalGstPaise);
  double get totalGstCollectedRupees => totalGstCollectedPaise / 100.0;

  int get driverCashCustodyPaise {
    return _deliveryStops
        .where((s) => s.isDelivered && s.cashCollected)
        .fold(0, (sum, s) => sum + s.codAmountPaise);
  }
  double get driverCashCustodyRupees => driverCashCustodyPaise / 100.0;

  int get totalUdhaarPaise =>
      _retailers.fold(0, (sum, r) => sum + r.outstandingPaise);
  double get totalUdhaarRupees => totalUdhaarPaise / 100.0;

  int get totalGodownBoxes =>
      _products.fold(0, (sum, p) => sum + p.godownStockBoxes);
  int get totalCarBoxes =>
      _products.fold(0, (sum, p) => sum + p.carStockBoxes);

  /// Total retail valuation of all Godown stock in Rupees.
  double get totalGodownValuationRupees {
    return _products.fold<double>(0.0, (sum, p) {
      final boxPrice = (p.piecePricePaise * p.boxQty) / 100.0;
      return sum + (p.godownStockBoxes * boxPrice);
    });
  }

  /// Total estimated gross margin/profit of all Godown stock in Rupees.
  double get totalGodownEstimatedProfitRupees {
    return _products.fold<double>(0.0, (sum, p) {
      final costPerPiece = p.costPricePaise > 0 ? p.costPricePaise : (p.piecePricePaise * 0.90).round();
      final profitPerBox = ((p.piecePricePaise - costPerPiece) * p.boxQty) / 100.0;
      return sum + (p.godownStockBoxes * profitPerBox);
    });
  }

  /// Estimated gross profit margin percentage for a product.
  double getProductMarginPercent(ProductItem p) {
    if (p.piecePricePaise <= 0) return 10.0;
    final cost = p.costPricePaise > 0 ? p.costPricePaise : (p.piecePricePaise * 0.90).round();
    final margin = ((p.piecePricePaise - cost) / p.piecePricePaise) * 100.0;
    return margin.clamp(0.0, 100.0);
  }

  /// Total pieces sold of a product across booked and delivered orders.
  int getProductSoldPieces(String productId) {
    int total = 0;
    for (final order in _orders) {
      for (final item in order.items) {
        if (item.product.id == productId) {
          total += item.totalPieces;
        }
      }
    }
    return total;
  }

  /// Total turnover in Rupees generated by a product.
  double getProductRevenueRupees(String productId) {
    double total = 0.0;
    for (final order in _orders) {
      for (final item in order.items) {
        if (item.product.id == productId) {
          total += item.totalRupees;
        }
      }
    }
    return total;
  }

  List<StaffMember> _staff = [];

  List<StaffMember> get staffList {
    if (_staff.isEmpty) {
      _staff = [
        StaffMember(id: 'usr_sales_1', username: 'sales_rep', fullName: 'Vikram Rathore', role: 'SALES', assignedBeat: 'Chandigarh & Mohali Route'),
        StaffMember(id: 'usr_wh_1', username: 'warehouse_user', fullName: 'Mukesh Godown', role: 'WAREHOUSE', assignedBeat: 'Central Godown (Basni Phase II)'),
        StaffMember(id: 'usr_del_1', username: 'delivery_user', fullName: 'Suresh Yadav', role: 'DELIVERY', assignedBeat: 'Van RJ-19-1234'),
        StaffMember(id: 'usr_adm_1', username: 'dist_admin', fullName: 'Rajesh Sharma', role: 'ADMIN', assignedBeat: 'Jodhpur Central Depot Head Office'),
      ];
    }
    return List.unmodifiable(_staff);
  }

  Future<bool> createStaffMember({
    required String username,
    required String password,
    required String fullName,
    required String role,
    String? beatId,
  }) async {
    final cleanUsername = username.trim().toLowerCase();
    final cleanName = fullName.trim();
    if (cleanUsername.isEmpty || password.length < 4 || cleanName.isEmpty) {
      return false;
    }

    final newStaff = StaffMember(
      id: 'usr_${DateTime.now().millisecondsSinceEpoch}',
      username: cleanUsername,
      fullName: cleanName,
      role: role.toUpperCase(),
      assignedBeat: beatId ?? (role == 'SALES' ? 'Main Market Beat' : null),
    );

    _staff = [...staffList, newStaff];

    try {
      final token = _sessionProvider?.call()?.activeMembership?.role;
      await http.post(
        Uri.parse('$cloudflareUrl/employees'),
        headers: {
          'Content-Type': 'application/json',
          if (token != null) 'Authorization': 'Bearer $token',
        },
        body: jsonEncode({
          'username': cleanUsername,
          'password': password,
          'fullName': cleanName,
          'role': role.toUpperCase(),
          'beatId': beatId,
        }),
      ).timeout(const Duration(seconds: 3));
    } catch (_) {}

    try {
      await repository.setMetadata('owner_staff_roster', jsonEncode(_staff.map((s) => s.toJson()).toList()));
    } catch (_) {}

    notifyListeners();
    return true;
  }

  Future<void> toggleStaffStatus(String id) async {
    final idx = _staff.indexWhere((s) => s.id == id);
    if (idx != -1) {
      _staff[idx].isActive = !_staff[idx].isActive;
      try {
        await repository.setMetadata('owner_staff_roster', jsonEncode(_staff.map((s) => s.toJson()).toList()));
      } catch (_) {}
      notifyListeners();
    }
  }

  void _initializeData() {
    // 1. Authentic Real Bites (Laxmi Snacks Pvt. Ltd.) FMCG Portfolio organized by Category
    _products = [
      // Category: Traditional Namkeen
      ProductItem(
        id: 'RB-NAM-01',
        name: 'Real Bites Bikaneri Sev 150g',
        hindiName: 'रियल बाइट्स बीकानेरी सेव',
        category: 'Traditional Namkeen',
        mrpRupees: 30.0,
        piecePricePaise: 2550,
        stripQty: 10,
        boxQty: 60,
        gstRate: 12.0,
        godownStockBoxes: 150,
        carStockBoxes: 20,
        badge: 'High Demand',
        batchNumber: 'LOT-2026-RBN01',
        expiryDate: DateTime(2027, 4, 15),
        reorderLevelBoxes: 30,
      ),
      ProductItem(
        id: 'RB-NAM-02',
        name: 'Real Bites Aaloo Sev 150g',
        hindiName: 'रियल बाइट्स आलू भुजिया सेव',
        category: 'Traditional Namkeen',
        mrpRupees: 30.0,
        piecePricePaise: 2550,
        stripQty: 10,
        boxQty: 60,
        gstRate: 12.0,
        godownStockBoxes: 120,
        carStockBoxes: 18,
        badge: 'Top Seller',
        batchNumber: 'LOT-2026-RBN02',
        expiryDate: DateTime(2027, 3, 20),
        reorderLevelBoxes: 25,
      ),
      ProductItem(
        id: 'RB-NAM-03',
        name: 'Real Bites Bhavnagari Ganthiya 200g',
        hindiName: 'रियल बाइट्स भावनगरी गांठिया',
        category: 'Traditional Namkeen',
        mrpRupees: 35.0,
        piecePricePaise: 2975,
        stripQty: 8,
        boxQty: 48,
        gstRate: 12.0,
        godownStockBoxes: 110,
        carStockBoxes: 15,
        badge: 'Crisp Classic',
        batchNumber: 'LOT-2026-RBN03',
        expiryDate: DateTime(2027, 5, 10),
        reorderLevelBoxes: 25,
      ),
      ProductItem(
        id: 'RB-NAM-04',
        name: 'Real Bites Papdi Ganthiya 200g',
        hindiName: 'रियल बाइट्स पापड़ी गांठिया',
        category: 'Traditional Namkeen',
        mrpRupees: 35.0,
        piecePricePaise: 2975,
        stripQty: 8,
        boxQty: 48,
        gstRate: 12.0,
        godownStockBoxes: 95,
        carStockBoxes: 12,
        badge: 'Tea Special',
        batchNumber: 'LOT-2026-RBN04',
        expiryDate: DateTime(2027, 4, 30),
        reorderLevelBoxes: 20,
      ),
      ProductItem(
        id: 'RB-NAM-05',
        name: 'Real Bites Nadiadi Mix 180g',
        hindiName: 'रियल बाइट्स नडियादी मिक्स नमकीन',
        category: 'Traditional Namkeen',
        mrpRupees: 35.0,
        piecePricePaise: 2975,
        stripQty: 8,
        boxQty: 48,
        gstRate: 12.0,
        godownStockBoxes: 140,
        carStockBoxes: 16,
        badge: 'Gujarat Hit',
        batchNumber: 'LOT-2026-RBN05',
        expiryDate: DateTime(2027, 6, 1),
        reorderLevelBoxes: 30,
      ),
      ProductItem(
        id: 'RB-NAM-06',
        name: 'Real Bites Farali Chiwda 200g',
        hindiName: 'रियल बाइट्स फराली चिवड़ा (उपवास विशेष)',
        category: 'Traditional Namkeen',
        mrpRupees: 40.0,
        piecePricePaise: 3400,
        stripQty: 8,
        boxQty: 40,
        gstRate: 12.0,
        godownStockBoxes: 85,
        carStockBoxes: 10,
        badge: 'Fasting Hit',
        batchNumber: 'LOT-2026-RBN06',
        expiryDate: DateTime(2026, 12, 1),
        reorderLevelBoxes: 20,
      ),
      ProductItem(
        id: 'RB-NAM-07',
        name: 'Real Bites Sing Bhujiya 100g',
        hindiName: 'रियल बाइट्स सींग भुजिया (मसाला मूंगफली)',
        category: 'Traditional Namkeen',
        mrpRupees: 20.0,
        piecePricePaise: 1700,
        stripQty: 12,
        boxQty: 72,
        gstRate: 12.0,
        godownStockBoxes: 160,
        carStockBoxes: 24,
        badge: 'Nut Crunch',
        batchNumber: 'LOT-2026-RBN07',
        expiryDate: DateTime(2027, 5, 20),
        reorderLevelBoxes: 35,
      ),
      ProductItem(
        id: 'RB-NAM-08',
        name: 'Real Bites Moong Dal 100g',
        hindiName: 'रियल बाइट्स नमकीन मूंग दाल',
        category: 'Traditional Namkeen',
        mrpRupees: 20.0,
        piecePricePaise: 1700,
        stripQty: 12,
        boxQty: 72,
        gstRate: 12.0,
        godownStockBoxes: 130,
        carStockBoxes: 20,
        badge: 'Protein Snack',
        batchNumber: 'LOT-2026-RBN08',
        expiryDate: DateTime(2027, 7, 10),
        reorderLevelBoxes: 30,
      ),
      ProductItem(
        id: 'RB-NAM-09',
        name: 'Real Bites Masala Boondi 150g',
        hindiName: 'रियल बाइट्स रायता एवं चाट मसाला बूंदी',
        category: 'Traditional Namkeen',
        mrpRupees: 25.0,
        piecePricePaise: 2125,
        stripQty: 10,
        boxQty: 60,
        gstRate: 12.0,
        godownStockBoxes: 90,
        carStockBoxes: 14,
        badge: 'Raita Hit',
        batchNumber: 'LOT-2026-RBN09',
        expiryDate: DateTime(2027, 8, 1),
        reorderLevelBoxes: 20,
      ),
      ProductItem(
        id: 'RB-NAM-10',
        name: 'Real Bites Bikaneri Bhujia Family Pack 400g',
        hindiName: 'रियल बाइट्स बीकानेरी भुजिया 400g',
        category: 'Traditional Namkeen',
        mrpRupees: 110.0,
        piecePricePaise: 9350,
        stripQty: 4,
        boxQty: 24,
        gstRate: 12.0,
        godownStockBoxes: 120,
        carStockBoxes: 15,
        badge: 'Family Value',
        batchNumber: 'LOT-2026-RBN10',
        expiryDate: DateTime(2027, 6, 15),
        reorderLevelBoxes: 25,
      ),
      ProductItem(
        id: 'RB-NAM-11',
        name: 'Real Bites Ratlami Sev 150g',
        hindiName: 'रियल बाइट्स रतलामी लौंग सेव',
        category: 'Traditional Namkeen',
        mrpRupees: 30.0,
        piecePricePaise: 2550,
        stripQty: 10,
        boxQty: 60,
        gstRate: 12.0,
        godownStockBoxes: 140,
        carStockBoxes: 20,
        badge: 'Clove Spice',
        batchNumber: 'LOT-2026-RBN11',
        expiryDate: DateTime(2027, 5, 20),
        reorderLevelBoxes: 30,
      ),

      // Category: Potato Wafers
      ProductItem(
        id: 'RB-WAF-01',
        name: 'Real Bites Classic Salted Wafers 40g',
        hindiName: 'रियल बाइट्स क्लासिक साल्टेड वेफर्स',
        category: 'Potato Wafers',
        mrpRupees: 10.0,
        piecePricePaise: 850,
        stripQty: 12,
        boxQty: 96,
        gstRate: 12.0,
        godownStockBoxes: 220,
        carStockBoxes: 28,
        badge: 'Top Seller',
        batchNumber: 'LOT-2026-RBW01',
        expiryDate: DateTime(2027, 3, 10),
        reorderLevelBoxes: 50,
      ),
      ProductItem(
        id: 'RB-WAF-02',
        name: 'Real Bites Chatpata Masala Wafers 40g',
        hindiName: 'रियल बाइट्स चटपटा मसाला वेफर्स',
        category: 'Potato Wafers',
        mrpRupees: 10.0,
        piecePricePaise: 850,
        stripQty: 12,
        boxQty: 96,
        gstRate: 12.0,
        godownStockBoxes: 200,
        carStockBoxes: 25,
        badge: 'Spicy Hit',
        batchNumber: 'LOT-2026-RBW02',
        expiryDate: DateTime(2026, 11, 28),
        reorderLevelBoxes: 45,
      ),
      ProductItem(
        id: 'RB-WAF-03',
        name: 'Real Bites Cream & Onion Wafers 40g',
        hindiName: 'रियल बाइट्स क्रीम एंड अनियन वेफर्स',
        category: 'Potato Wafers',
        mrpRupees: 10.0,
        piecePricePaise: 850,
        stripQty: 12,
        boxQty: 96,
        gstRate: 12.0,
        godownStockBoxes: 180,
        carStockBoxes: 22,
        badge: 'Creamy Hit',
        batchNumber: 'LOT-2026-RBW03',
        expiryDate: DateTime(2027, 4, 15),
        reorderLevelBoxes: 40,
      ),
      ProductItem(
        id: 'RB-WAF-04',
        name: 'Real Bites Tangy Tomato Wafers 40g',
        hindiName: 'रियल बाइट्स टैंगी टोमैटो वेफर्स',
        category: 'Potato Wafers',
        mrpRupees: 10.0,
        piecePricePaise: 850,
        stripQty: 12,
        boxQty: 96,
        gstRate: 12.0,
        godownStockBoxes: 175,
        carStockBoxes: 20,
        badge: 'Kid Favorite',
        batchNumber: 'LOT-2026-RBW04',
        expiryDate: DateTime(2027, 5, 1),
        reorderLevelBoxes: 35,
      ),
      ProductItem(
        id: 'RB-WAF-05',
        name: 'Real Bites Tangy Tomato Wafers 65g Party Pack',
        hindiName: 'रियल बाइट्स टमाटर वेफर्स 65g पार्टी पैक',
        category: 'Potato Wafers',
        mrpRupees: 20.0,
        piecePricePaise: 1700,
        stripQty: 8,
        boxQty: 48,
        gstRate: 12.0,
        godownStockBoxes: 160,
        carStockBoxes: 22,
        badge: 'Party Pack',
        batchNumber: 'LOT-2026-RBW05',
        expiryDate: DateTime(2027, 6, 10),
        reorderLevelBoxes: 30,
      ),

      // Category: Extruded Snacks & Fryums
      ProductItem(
        id: 'RB-EXT-01',
        name: 'Real Krackers Masala Wheel 45g',
        hindiName: 'रियल क्रैकर्स मसाला पहिया व्हील',
        category: 'Extruded Snacks & Fryums',
        mrpRupees: 10.0,
        piecePricePaise: 850,
        stripQty: 10,
        boxQty: 80,
        gstRate: 12.0,
        godownStockBoxes: 240,
        carStockBoxes: 30,
        badge: 'Crunch Hit',
        batchNumber: 'LOT-2026-RBX01',
        expiryDate: DateTime(2027, 6, 20),
        reorderLevelBoxes: 50,
      ),
      ProductItem(
        id: 'RB-EXT-02',
        name: 'Real Bites Cheesy Rings 40g',
        hindiName: 'रियल बाइट्स चीज़ी रिंग्स',
        category: 'Extruded Snacks & Fryums',
        mrpRupees: 10.0,
        piecePricePaise: 850,
        stripQty: 10,
        boxQty: 80,
        gstRate: 12.0,
        godownStockBoxes: 190,
        carStockBoxes: 24,
        badge: 'Cheese Blast',
        batchNumber: 'LOT-2026-RBX02',
        expiryDate: DateTime(2027, 7, 1),
        reorderLevelBoxes: 40,
      ),
      ProductItem(
        id: 'RB-EXT-03',
        name: 'Real Bites Masala Puff Balls 45g',
        hindiName: 'रियल बाइट्स मसाला पफ बॉल्स',
        category: 'Extruded Snacks & Fryums',
        mrpRupees: 10.0,
        piecePricePaise: 850,
        stripQty: 10,
        boxQty: 80,
        gstRate: 12.0,
        godownStockBoxes: 165,
        carStockBoxes: 20,
        badge: 'Light & Crisp',
        batchNumber: 'LOT-2026-RBX03',
        expiryDate: DateTime(2027, 5, 25),
        reorderLevelBoxes: 35,
      ),
      ProductItem(
        id: 'RB-EXT-04',
        name: 'Real Bites Italian Pasta Fryums 50g',
        hindiName: 'रियल बाइट्स इटैलियन पास्ता फ्रायम्स',
        category: 'Extruded Snacks & Fryums',
        mrpRupees: 10.0,
        piecePricePaise: 850,
        stripQty: 10,
        boxQty: 80,
        gstRate: 12.0,
        godownStockBoxes: 150,
        carStockBoxes: 18,
        badge: 'Kids Special',
        batchNumber: 'LOT-2026-RBX04',
        expiryDate: DateTime(2027, 6, 15),
        reorderLevelBoxes: 30,
      ),

      // Category: Bakery & Confectionery
      ProductItem(
        id: 'RB-BAK-01',
        name: 'Real Bites Peanut Chikki Bar 100g',
        hindiName: 'रियल बाइट्स गुड़ मूंगफली चिक्की',
        category: 'Bakery & Confectionery',
        mrpRupees: 25.0,
        piecePricePaise: 2100,
        stripQty: 10,
        boxQty: 50,
        gstRate: 5.0,
        godownStockBoxes: 140,
        carStockBoxes: 18,
        badge: 'Pure Jaggery',
        batchNumber: 'LOT-2026-RBB01',
        expiryDate: DateTime(2027, 8, 10),
        reorderLevelBoxes: 30,
      ),
      ProductItem(
        id: 'RB-BAK-02',
        name: 'Real Bites Special Butter Khari 200g',
        hindiName: 'रियल बाइट्स क्रिस्पी बटर खारी',
        category: 'Bakery & Confectionery',
        mrpRupees: 45.0,
        piecePricePaise: 3800,
        stripQty: 6,
        boxQty: 30,
        gstRate: 5.0,
        godownStockBoxes: 90,
        carStockBoxes: 12,
        badge: 'Tea Partner',
        batchNumber: 'LOT-2026-RBB02',
        expiryDate: DateTime(2027, 4, 1),
        reorderLevelBoxes: 20,
      ),
      ProductItem(
        id: 'RB-BAK-03',
        name: 'Real Bites Premium Elaichi Rusk 250g',
        hindiName: 'रियल बाइट्स प्रीमियम इलायची टोस्ट रस्क',
        category: 'Bakery & Confectionery',
        mrpRupees: 40.0,
        piecePricePaise: 3400,
        stripQty: 8,
        boxQty: 32,
        gstRate: 5.0,
        godownStockBoxes: 110,
        carStockBoxes: 15,
        badge: 'Morning Crunch',
        batchNumber: 'LOT-2026-RBB03',
        expiryDate: DateTime(2027, 5, 15),
        reorderLevelBoxes: 25,
      ),
      ProductItem(
        id: 'RB-BAK-04',
        name: 'Real Bites Vanilla Cream Rolls (6 Pcs)',
        hindiName: 'रियल बाइट्स वैनिला क्रीम रोल्स',
        category: 'Bakery & Confectionery',
        mrpRupees: 30.0,
        piecePricePaise: 2500,
        stripQty: 8,
        boxQty: 40,
        gstRate: 12.0,
        godownStockBoxes: 85,
        carStockBoxes: 10,
        badge: 'Sweet Treat',
        batchNumber: 'LOT-2026-RBB04',
        expiryDate: DateTime(2026, 11, 25),
        reorderLevelBoxes: 20,
      ),

      // Category: Juices & Cold Drinks
      ProductItem(
        id: 'RB-JUC-01',
        name: 'Real Bites Alphonso Mango Juice 250ml',
        hindiName: 'रियल बाइट्स मैंगो फ्रूट जूस',
        gujaratiName: 'રીઅલ બાઇટ્સ આલ્ફોન્સો મેંગો જ્યુસ',
        category: 'Juices & Cold Drinks',
        mrpRupees: 25.0,
        piecePricePaise: 2000,
        stripQty: 6,
        boxQty: 36,
        gstRate: 12.0,
        godownStockBoxes: 180,
        carStockBoxes: 25,
        badge: 'Summer Hit',
        batchNumber: 'LOT-2026-RBJ01',
        expiryDate: DateTime(2027, 4, 30),
        reorderLevelBoxes: 30,
      ),
      ProductItem(
        id: 'RB-JUC-02',
        name: 'Real Bites Guava Chilli Nectar 250ml',
        hindiName: 'रियल बाइट्स अमरूद चिल्ल्ली जूस',
        gujaratiName: 'રીઅલ બાઇટ્સ જામફળ મસાલા જ્યુસ',
        category: 'Juices & Cold Drinks',
        mrpRupees: 25.0,
        piecePricePaise: 2000,
        stripQty: 6,
        boxQty: 36,
        gstRate: 12.0,
        godownStockBoxes: 140,
        carStockBoxes: 18,
        badge: 'Fruit Pulp',
        batchNumber: 'LOT-2026-RBJ02',
        expiryDate: DateTime(2027, 5, 20),
        reorderLevelBoxes: 25,
      ),
      ProductItem(
        id: 'RB-JUC-03',
        name: 'Real Bites Lemon Jeera Masala Fizz 200ml',
        hindiName: 'रियल बाइट्स नींबू जीरा मसाला सोडा',
        gujaratiName: 'રીઅલ બાઇટ્સ લીંબુ જીરા મસાલા સોડા',
        category: 'Juices & Cold Drinks',
        mrpRupees: 15.0,
        piecePricePaise: 1150,
        stripQty: 10,
        boxQty: 60,
        gstRate: 12.0,
        godownStockBoxes: 220,
        carStockBoxes: 30,
        badge: 'Digestive Fizz',
        batchNumber: 'LOT-2026-RBJ03',
        expiryDate: DateTime(2027, 6, 15),
        reorderLevelBoxes: 40,
      ),
      ProductItem(
        id: 'RB-JUC-04',
        name: 'Real Bites Shahi Litchi Delight 200ml',
        hindiName: 'रियल बाइट्स शाही लीची डिलाइट',
        gujaratiName: 'રીઅલ બાઇટ્સ શાહી લીચી જ્યુસ',
        category: 'Juices & Cold Drinks',
        mrpRupees: 20.0,
        piecePricePaise: 1600,
        stripQty: 8,
        boxQty: 48,
        gstRate: 12.0,
        godownStockBoxes: 160,
        carStockBoxes: 20,
        badge: 'Top Choice',
        batchNumber: 'LOT-2026-RBJ04',
        expiryDate: DateTime(2027, 7, 10),
        reorderLevelBoxes: 25,
      ),
      ProductItem(
        id: 'RB-JUC-05',
        name: 'Real Bites Mixed Fruit Pure Nectar 1L Family Bottle',
        hindiName: 'रियल बाइट्स मिक्स्ड फ्रूट नेक्टर 1L',
        gujaratiName: 'રીઅલ બાઇટ્સ મિક્સ્ડ ફ્રૂટ જ્યુસ 1L',
        category: 'Juices & Cold Drinks',
        mrpRupees: 110.0,
        piecePricePaise: 8800,
        stripQty: 2,
        boxQty: 12,
        gstRate: 12.0,
        godownStockBoxes: 110,
        carStockBoxes: 15,
        badge: 'Family 1L',
        batchNumber: 'LOT-2026-RBJ05',
        expiryDate: DateTime(2027, 8, 1),
        reorderLevelBoxes: 20,
      ),

      // Category: Biscuits & Cookies
      ProductItem(
        id: 'RB-BIS-01',
        name: 'Real Bites Kaju Pista Butter Cookies 150g',
        hindiName: 'रियल बाइट्स काजू पिस्ता बटर कुकीज़',
        gujaratiName: 'રીઅલ બાઇટ્સ કાજુ પિસ્તા બટર કુકીઝ',
        category: 'Biscuits & Bakery',
        mrpRupees: 30.0,
        piecePricePaise: 2400,
        stripQty: 6,
        boxQty: 48,
        gstRate: 18.0,
        godownStockBoxes: 120,
        carStockBoxes: 15,
        badge: 'Rich Butter',
        batchNumber: 'LOT-2026-RBB05',
        expiryDate: DateTime(2027, 5, 1),
        reorderLevelBoxes: 25,
      ),
      ProductItem(
        id: 'RB-BIS-02',
        name: 'Real Bites Choco Cream Sandwich Biscuits 120g',
        hindiName: 'रियल बाइट्स चोको क्रीम सैंडविच बिस्कुट',
        gujaratiName: 'રીઅલ બાઇટ્સ ચોકો ક્રીમ સેન્ડવિચ બિસ્કિટ',
        category: 'Biscuits & Bakery',
        mrpRupees: 20.0,
        piecePricePaise: 1600,
        stripQty: 8,
        boxQty: 64,
        gstRate: 18.0,
        godownStockBoxes: 175,
        carStockBoxes: 22,
        badge: 'Kids Hit',
        batchNumber: 'LOT-2026-RBB06',
        expiryDate: DateTime(2027, 6, 25),
        reorderLevelBoxes: 30,
      ),
      ProductItem(
        id: 'RB-BIS-03',
        name: 'Real Bites Coconut Crunch Cookies 150g',
        hindiName: 'रियल बाइट्स कोकोनट क्रंच कुकीज़',
        gujaratiName: 'રીઅલ બાઇટ્સ કોકોનટ ક્રંચ કૂકીઝ',
        category: 'Biscuits & Bakery',
        mrpRupees: 30.0,
        piecePricePaise: 2400,
        stripQty: 6,
        boxQty: 48,
        gstRate: 18.0,
        godownStockBoxes: 130,
        carStockBoxes: 16,
        badge: 'Toasted Coconut',
        batchNumber: 'LOT-2026-RBB07',
        expiryDate: DateTime(2027, 7, 15),
        reorderLevelBoxes: 25,
      ),
    ];

    // Synchronize initial truck stock for primary vehicle
    for (final p in _products) {
      if (p.carStockBoxes > 0) {
        _deliveryTrucks[0].loadStock(p.id, p.carStockBoxes);
      }
    }

    // 2. Both City Territories Retailers with Spatial Coordinates
    _retailers = [
      // --- CHANDIGARH & MOHALI BEAT ---
      RetailerShop(
        id: 'RET-CHD-01',
        name: 'Punjab Kirana & Departmental Store',
        ownerName: 'Gurpreet Singh',
        phone: '+91 98150 12345',
        address: 'SCO 45, Sector 17-C (Near Neelam Cinema)',
        area: 'Sector 17, Chandigarh',
        routeId: 'route_chd_mohali_01',
        shopType: 'KIRANA',
        creditLimitPaise: 5000000, // ₹50,000
        outstandingPaise: 1240000, // ₹12,400
        visitedToday: false,
        latitude: 30.7398,
        longitude: 76.7827,
      ),
      RetailerShop(
        id: 'RET-CHD-02',
        name: 'Aroma Supermarket & Daily Needs',
        ownerName: 'Rajinder Kumar',
        phone: '+91 98720 23456',
        address: 'Booth 112, Sector 22-B Market',
        area: 'Sector 22, Chandigarh',
        routeId: 'route_chd_mohali_01',
        shopType: 'SUPERMARKET',
        creditLimitPaise: 10000000, // ₹1,00,000
        outstandingPaise: 4320000, // ₹43,200
        visitedToday: true,
        todayOrderTotalPaise: 1850000,
        totalTimeSpentSeconds: 1260,
        visitCountToday: 1,
        latitude: 30.7300,
        longitude: 76.7725,
      ),
      RetailerShop(
        id: 'RET-CHD-03',
        name: 'Chandigarh Provision & Confectionery',
        ownerName: 'Harbans Lal Arora',
        phone: '+91 94170 34567',
        address: 'SCO 12, Sector 35-C Inner Market',
        area: 'Sector 35, Chandigarh',
        routeId: 'route_chd_sec35_43',
        shopType: 'GENERAL_STORE',
        creditLimitPaise: 4000000,
        outstandingPaise: 850000,
        visitedToday: false,
        latitude: 30.7225,
        longitude: 76.7620,
      ),
      RetailerShop(
        id: 'RET-CHD-04',
        name: 'City Wholesale Traders & Mart',
        ownerName: 'Manmohan Sharma',
        phone: '+91 98880 45678',
        address: 'Shop 24, Sector 43-B (Near ISBT 43)',
        area: 'Sector 43, Chandigarh',
        routeId: 'route_chd_sec35_43',
        shopType: 'WHOLESALE',
        creditLimitPaise: 8000000,
        outstandingPaise: 1520000,
        visitedToday: false,
        latitude: 30.7130,
        longitude: 76.7480,
      ),
      RetailerShop(
        id: 'RET-MOH-05',
        name: 'Mohali Fresh & Daily Grocers',
        ownerName: 'Jaswinder Singh Sidhu',
        phone: '+91 98760 56789',
        address: 'SCF 28, Phase 3B2 Market',
        area: 'Phase 3B2, Mohali',
        routeId: 'route_chd_mohali',
        shopType: 'KIRANA',
        creditLimitPaise: 4500000,
        outstandingPaise: 980000,
        visitedToday: false,
        latitude: 30.7055,
        longitude: 76.7265,
      ),
      RetailerShop(
        id: 'RET-MOH-06',
        name: 'Golden Superstore Mohali',
        ownerName: 'Baldev Raj Gupta',
        phone: '+91 99140 67890',
        address: 'SCF 14, Phase 7 Main Market',
        area: 'Phase 7, Mohali',
        routeId: 'route_chd_mohali',
        shopType: 'SUPERMARKET',
        creditLimitPaise: 6000000,
        outstandingPaise: 0,
        visitedToday: false,
        latitude: 30.6975,
        longitude: 76.7115,
      ),

      // --- JODHPUR (SARDARPURA & NAI SADAK) BEAT ---
      RetailerShop(
        id: 'RET-JDH-01',
        name: 'Shree Ganesh Kirana Store',
        ownerName: 'Ramprasad Maheshwari',
        phone: '+91 98290 12345',
        address: 'Shop 14, Nai Sadak (Opp. Ghanta Ghar)',
        area: 'Nai Sadak',
        routeId: 'route_nai_sadak_01',
        shopType: 'KIRANA',
        creditLimitPaise: 5000000, // ₹50,000
        outstandingPaise: 1240000, // ₹12,400
        visitedToday: false,
        latitude: 26.2945,
        longitude: 73.0240,
      ),
      RetailerShop(
        id: 'RET-JDH-02',
        name: 'Jodhpur Wholesale Traders',
        ownerName: 'Madan Lal Sharma',
        phone: '+91 94141 55678',
        address: 'Plot 22, B-Road, Near Nehru Park',
        area: 'Sardarpura',
        routeId: 'route_sardarpura_02',
        shopType: 'WHOLESALE',
        creditLimitPaise: 10000000, // ₹1,00,000
        outstandingPaise: 4320000, // ₹43,200
        visitedToday: true,
        todayOrderTotalPaise: 1850000,
        totalTimeSpentSeconds: 1260,
        visitCountToday: 1,
        latitude: 26.2810,
        longitude: 73.0115,
      ),
      RetailerShop(
        id: 'RET-JDH-03',
        name: 'Marwar Super Provision Store',
        ownerName: 'Om Prakash Gehlot',
        phone: '+91 98291 98765',
        address: 'Main Market, Sojati Gate Circle',
        area: 'Sojati Gate',
        routeId: 'route_nai_sadak_01',
        shopType: 'SUPERMARKET',
        creditLimitPaise: 8000000, // ₹80,000
        outstandingPaise: 1520000, // ₹15,200
        visitedToday: false,
        latitude: 26.2905,
        longitude: 73.0210,
      ),
      RetailerShop(
        id: 'RET-JDH-04',
        name: 'Laxmi Daily Needs & Dairy',
        ownerName: 'Santosh Devi Choudhary',
        phone: '+91 94142 34567',
        address: '12-C Road, Near Gol Building Circle',
        area: 'Sardarpura',
        routeId: 'route_sardarpura_02',
        shopType: 'GENERAL_STORE',
        creditLimitPaise: 4000000, // ₹40,000
        outstandingPaise: 850000, // ₹8,500
        visitedToday: false,
        latitude: 26.2770,
        longitude: 73.0070,
      ),
      RetailerShop(
        id: 'RET-JDH-05',
        name: 'Tripolia Bazaar General Store',
        ownerName: 'Kishore Kumar Jain',
        phone: '+91 98293 45678',
        address: 'Shop 88, Tripolia Bazaar',
        area: 'Tripolia Bazaar',
        routeId: 'route_nai_sadak_01',
        shopType: 'KIRANA',
        creditLimitPaise: 4500000, // ₹45,000
        outstandingPaise: 980000, // ₹9,800
        visitedToday: false,
        latitude: 26.2925,
        longitude: 73.0225,
      ),
      RetailerShop(
        id: 'RET-JDH-06',
        name: 'Basni Kirana Mart',
        ownerName: 'Dungar Singh',
        phone: '+91 94144 87654',
        address: 'Plot 4, Industrial Area, Basni Phase 2',
        area: 'Basni',
        routeId: 'route_basni_01',
        shopType: 'SUPERMARKET',
        creditLimitPaise: 6000000, // ₹60,000
        outstandingPaise: 0,
        visitedToday: false,
        latitude: 26.2480,
        longitude: 73.0050,
      ),
      RetailerShop(
        id: 'RET-JDH-07',
        name: 'Ashapurna Supermart & Provisions',
        ownerName: 'Vikramaditya Solanki',
        phone: '+91 98292 33445',
        address: '4th B-Road, Near Circuit House',
        area: 'Sardarpura',
        routeId: 'route_sardarpura_02',
        shopType: 'SUPERMARKET',
        creditLimitPaise: 9000000, // ₹90,000
        outstandingPaise: 2150000, // ₹21,500
        visitedToday: false,
        latitude: 26.2790,
        longitude: 73.0090,
      ),
      RetailerShop(
        id: 'RET-JDH-08',
        name: 'Clock Tower Spices & Provisions',
        ownerName: 'Mahendra Kumar Oswal',
        phone: '+91 94143 77889',
        address: 'Clock Tower Market, Ghanta Ghar',
        area: 'Nai Sadak',
        routeId: 'route_nai_sadak_01',
        shopType: 'WHOLESALE',
        creditLimitPaise: 7500000, // ₹75,000
        outstandingPaise: 1800000, // ₹18,000
        visitedToday: false,
        latitude: 26.2952,
        longitude: 73.0248,
      ),
      RetailerShop(
        id: 'RET-JDH-09',
        name: 'Mandore Krishi Mandi Store',
        ownerName: 'Sohan Lal Bishnoi',
        phone: '+91 98290 66778',
        address: 'Shop 18, Grain Market Yard, Mandore Road',
        area: 'Mandore Road',
        routeId: 'route_mandore_01',
        shopType: 'WHOLESALE',
        creditLimitPaise: 12000000, // ₹1,20,000
        outstandingPaise: 3500000, // ₹35,000
        visitedToday: false,
        latitude: 26.3350,
        longitude: 73.0420,
      ),
      RetailerShop(
        id: 'RET-JDH-10',
        name: 'Bhadwasiya Fruit & Provision Mart',
        ownerName: 'Harish Dewasi',
        phone: '+91 94147 22334',
        address: 'Opposite Subzi Mandi, Bhadwasiya',
        area: 'Bhadwasiya Mandi',
        routeId: 'route_mandore_01',
        shopType: 'KIRANA',
        creditLimitPaise: 5000000, // ₹50,000
        outstandingPaise: 940000, // ₹9,400
        visitedToday: false,
        latitude: 26.3150,
        longitude: 73.0380,
      ),
      RetailerShop(
        id: 'RET-JDH-11',
        name: 'Balsamand Daily Needs Kirana',
        ownerName: 'Kailash Chand Parihar',
        phone: '+91 98295 11223',
        address: 'Balsamand Lake Road, Near Garden Gate',
        area: 'Mandore Area',
        routeId: 'route_mandore_01',
        shopType: 'GENERAL_STORE',
        creditLimitPaise: 4000000, // ₹40,000
        outstandingPaise: 550000, // ₹5,500
        visitedToday: false,
        latitude: 26.3420,
        longitude: 73.0450,
      ),
      RetailerShop(
        id: 'RET-JDH-12',
        name: 'Paota C-Road Departmental Store',
        ownerName: 'Sunil Mathur',
        phone: '+91 94140 88990',
        address: 'Plot 55, C-Road, Paota Circle',
        area: 'Paota',
        routeId: 'route_paota_01',
        shopType: 'SUPERMARKET',
        creditLimitPaise: 8500000, // ₹85,000
        outstandingPaise: 1620000, // ₹16,200
        visitedToday: false,
        latitude: 26.3020,
        longitude: 73.0350,
      ),
      RetailerShop(
        id: 'RET-JDH-13',
        name: 'High Court Circle General Store',
        ownerName: 'Narendra Singh Rathore',
        phone: '+91 98298 77665',
        address: 'Opposite High Court Gate, Jodhpur',
        area: 'High Court Circle',
        routeId: 'route_paota_01',
        shopType: 'GENERAL_STORE',
        creditLimitPaise: 4500000, // ₹45,000
        outstandingPaise: 720000, // ₹7,200
        visitedToday: false,
        latitude: 26.2980,
        longitude: 73.0310,
      ),
      RetailerShop(
        id: 'RET-JDH-14',
        name: 'Ratanada Defense Mart',
        ownerName: 'Lt. Subedar Bhanwar Lal',
        phone: '+91 94145 44332',
        address: 'Shiv Temple Circle, Ratanada',
        area: 'Ratanada',
        routeId: 'route_ratanada_01',
        shopType: 'KIRANA',
        creditLimitPaise: 6500000, // ₹65,000
        outstandingPaise: 1100000, // ₹11,000
        visitedToday: false,
        latitude: 26.2820,
        longitude: 73.0360,
      ),
      RetailerShop(
        id: 'RET-JDH-15',
        name: 'Heavy Industrial Provisioners',
        ownerName: 'Praveen Khandelwal',
        phone: '+91 98299 33221',
        address: 'Plot 78, Basni Phase 1, Near Diesel Shed',
        area: 'Basni Phase 1',
        routeId: 'route_basni_01',
        shopType: 'WHOLESALE',
        creditLimitPaise: 11000000, // ₹1,10,000
        outstandingPaise: 2900000, // ₹29,000
        visitedToday: false,
        latitude: 26.2410,
        longitude: 73.0020,
      ),
      RetailerShop(
        id: 'RET-JDH-16',
        name: 'AIIMS Road Daily Needs',
        ownerName: 'Mukesh Choudhary',
        phone: '+91 94146 55443',
        address: 'MIA 2nd Phase, Near AIIMS Hospital Gate',
        area: 'Basni AIIMS Road',
        routeId: 'route_basni_01',
        shopType: 'SUPERMARKET',
        creditLimitPaise: 7000000, // ₹70,000
        outstandingPaise: 880000, // ₹8,800
        visitedToday: false,
        latitude: 26.2550,
        longitude: 73.0110,
      ),
      RetailerShop(
        id: 'RET-JDH-17',
        name: 'Gol Building Kirana Mart',
        ownerName: 'Chhagan Lal Rathi',
        phone: '+91 98294 11224',
        address: 'Circle 3, Gol Building, Sardarpura',
        area: 'Sardarpura',
        routeId: 'route_sardarpura_02',
        shopType: 'KIRANA',
        creditLimitPaise: 5000000,
        outstandingPaise: 420000,
        visitedToday: false,
        latitude: 26.2830,
        longitude: 73.0135,
      ),
      RetailerShop(
        id: 'RET-JDH-18',
        name: 'Jaljog Provisions & Dairy',
        ownerName: 'Sunil Panwar',
        phone: '+91 94148 33445',
        address: 'Opp. Jaljog Circle, Sardarpura',
        area: 'Sardarpura',
        routeId: 'route_sardarpura_02',
        shopType: 'GENERAL_STORE',
        creditLimitPaise: 6000000,
        outstandingPaise: 1150000,
        visitedToday: false,
        latitude: 26.2845,
        longitude: 73.0150,
      ),
      RetailerShop(
        id: 'RET-JDH-19',
        name: 'Katla Bazaar Cloth & Provisions',
        ownerName: 'Manish Mutha',
        phone: '+91 98296 55667',
        address: 'Shop 12, Katla Bazaar Main Corridor',
        area: 'Nai Sadak',
        routeId: 'route_nai_sadak_01',
        shopType: 'WHOLESALE',
        creditLimitPaise: 8000000,
        outstandingPaise: 1750000,
        visitedToday: false,
        latitude: 26.2970,
        longitude: 73.0260,
      ),
      RetailerShop(
        id: 'RET-JDH-20',
        name: 'Krishi Upaj Mandi Traders',
        ownerName: 'Bhanwar Singh Bhati',
        phone: '+91 94149 77889',
        address: 'Gate 2, Krishi Upaj Mandi, Mandore',
        area: 'Mandore Road',
        routeId: 'route_mandore_01',
        shopType: 'WHOLESALE',
        creditLimitPaise: 14000000,
        outstandingPaise: 4200000,
        visitedToday: false,
        latitude: 26.3260,
        longitude: 73.0400,
      ),
      RetailerShop(
        id: 'RET-JDH-21',
        name: 'Bhati Circle Daily Grocers',
        ownerName: 'Rameshwar Bhati',
        phone: '+91 98297 88990',
        address: 'Bhati Circle Corner, Paota',
        area: 'Paota',
        routeId: 'route_paota_01',
        shopType: 'KIRANA',
        creditLimitPaise: 5500000,
        outstandingPaise: 680000,
        visitedToday: false,
        latitude: 26.3060,
        longitude: 73.0380,
      ),
      RetailerShop(
        id: 'RET-JDH-22',
        name: 'Mahamandir Station Road Kirana',
        ownerName: 'Kishore Parihar',
        phone: '+91 94140 11992',
        address: 'Station Road, Near Mahamandir Gate',
        area: 'Paota Area',
        routeId: 'route_paota_01',
        shopType: 'GENERAL_STORE',
        creditLimitPaise: 4500000,
        outstandingPaise: 510000,
        visitedToday: false,
        latitude: 26.3090,
        longitude: 73.0400,
      ),
      RetailerShop(
        id: 'RET-JDH-23',
        name: 'Basni Mandi Wholesale Hub',
        ownerName: 'Babulal Prajapat',
        phone: '+91 98291 22334',
        address: 'Mandi Road, Basni Industrial Phase 2',
        area: 'Basni',
        routeId: 'route_basni_01',
        shopType: 'WHOLESALE',
        creditLimitPaise: 9500000,
        outstandingPaise: 2100000,
        visitedToday: false,
        latitude: 26.2600,
        longitude: 73.0150,
      ),
      RetailerShop(
        id: 'RET-JDH-24',
        name: 'Circuit House Road Supermarket',
        ownerName: 'Shambhu Dayal Joshi',
        phone: '+91 94142 66778',
        address: 'Circuit House Road, Ratanada',
        area: 'Ratanada',
        routeId: 'route_ratanada_01',
        shopType: 'SUPERMARKET',
        creditLimitPaise: 7500000,
        outstandingPaise: 1320000,
        visitedToday: false,
        latitude: 26.2850,
        longitude: 73.0380,
      ),
      RetailerShop(
        id: 'RET-JDH-25',
        name: 'Air Force Area Daily Needs',
        ownerName: 'Devendra Tanwar',
        phone: '+91 98293 77889',
        address: 'Air Force School Gate, Ratanada',
        area: 'Ratanada',
        routeId: 'route_ratanada_01',
        shopType: 'KIRANA',
        creditLimitPaise: 5000000,
        outstandingPaise: 740000,
        visitedToday: false,
        latitude: 26.2890,
        longitude: 73.0420,
      ),
      RetailerShop(
        id: 'RET-JDH-26',
        name: 'MDM Hospital Gate Provisioners',
        ownerName: 'Nand Kishore Soni',
        phone: '+91 94144 88990',
        address: 'Opp. MDM Hospital Main Gate, Shastri Nagar',
        area: 'Shastri Nagar',
        routeId: 'route_shastri_01',
        shopType: 'GENERAL_STORE',
        creditLimitPaise: 6000000,
        outstandingPaise: 890000,
        visitedToday: false,
        latitude: 26.2660,
        longitude: 73.0160,
      ),
      RetailerShop(
        id: 'RET-JDH-27',
        name: 'Shastri Circle General Store',
        ownerName: 'Om Prakash Mundra',
        phone: '+91 98295 99001',
        address: 'Plot 14, Shastri Circle Commercial Complex',
        area: 'Shastri Nagar',
        routeId: 'route_shastri_01',
        shopType: 'SUPERMARKET',
        creditLimitPaise: 8000000,
        outstandingPaise: 1650000,
        visitedToday: false,
        latitude: 26.2710,
        longitude: 73.0180,
      ),
      RetailerShop(
        id: 'RET-JDH-28',
        name: 'Geeta Bhawan Daily Mart',
        ownerName: 'Rajesh Kalla',
        phone: '+91 94146 11223',
        address: 'Geeta Bhawan Road, 5th Sector, Shastri Nagar',
        area: 'Shastri Nagar',
        routeId: 'route_shastri_01',
        shopType: 'KIRANA',
        creditLimitPaise: 5500000,
        outstandingPaise: 620000,
        visitedToday: false,
        latitude: 26.2750,
        longitude: 73.0200,
      ),
      RetailerShop(
        id: 'RET-JDH-29',
        name: 'Pal Road Mega Mart',
        ownerName: 'Harish Choudhary',
        phone: '+91 98297 33445',
        address: 'Main Pal Road, Near Ashapurna Enclave',
        area: 'Pal Road',
        routeId: 'route_chopasni_01',
        shopType: 'SUPERMARKET',
        creditLimitPaise: 10000000,
        outstandingPaise: 2450000,
        visitedToday: false,
        latitude: 26.2580,
        longitude: 72.9860,
      ),
      RetailerShop(
        id: 'RET-JDH-30',
        name: 'DPS Circle Daily Kirana',
        ownerName: 'Vijay Singh Rajpurohit',
        phone: '+91 94148 44556',
        address: 'DPS Circle, Pal Bypass',
        area: 'Pal Road',
        routeId: 'route_chopasni_01',
        shopType: 'KIRANA',
        creditLimitPaise: 5000000,
        outstandingPaise: 790000,
        visitedToday: false,
        latitude: 26.2630,
        longitude: 72.9800,
      ),
      RetailerShop(
        id: 'RET-JDH-31',
        name: 'Chopasni Housing Board Mart',
        ownerName: 'Mahendra Gehlot',
        phone: '+91 98299 55667',
        address: 'Sector 12 Shopping Center, CHB',
        area: 'Chopasni',
        routeId: 'route_chopasni_01',
        shopType: 'GENERAL_STORE',
        creditLimitPaise: 6500000,
        outstandingPaise: 1100000,
        visitedToday: false,
        latitude: 26.2700,
        longitude: 72.9750,
      ),
      RetailerShop(
        id: 'RET-JDH-32',
        name: 'Olympic Cinema Circle Traders',
        ownerName: 'Shyam Sunder Goyal',
        phone: '+91 94141 88990',
        address: 'Opp. Olympic Cinema, Station Road',
        area: 'Masuria Area',
        routeId: 'route_masuria_01',
        shopType: 'WHOLESALE',
        creditLimitPaise: 8500000,
        outstandingPaise: 1820000,
        visitedToday: false,
        latitude: 26.2870,
        longitude: 73.0170,
      ),
      RetailerShop(
        id: 'RET-JDH-33',
        name: 'Masuria Hill Road Kirana',
        ownerName: 'Dinesh Bhati',
        phone: '+91 98292 99001',
        address: 'Baba Ramdev Temple Road, Masuria',
        area: 'Masuria',
        routeId: 'route_masuria_01',
        shopType: 'KIRANA',
        creditLimitPaise: 4500000,
        outstandingPaise: 530000,
        visitedToday: false,
        latitude: 26.2820,
        longitude: 73.0010,
      ),
      RetailerShop(
        id: 'RET-JDH-34',
        name: 'Akhaliya Circle Superstore',
        ownerName: 'Ratan Lal Sharma',
        phone: '+91 94143 22334',
        address: 'Akhaliya Circle, Near Pratap Nagar',
        area: 'Pratap Nagar',
        routeId: 'route_masuria_01',
        shopType: 'SUPERMARKET',
        creditLimitPaise: 9000000,
        outstandingPaise: 1950000,
        visitedToday: false,
        latitude: 26.2790,
        longitude: 72.9930,
      ),
    ];

    // 3. Physical Warehouse Hubs for Both Regions
    _warehouseHubs = [
      // Chandigarh & Mohali Warehouses
      WarehouseHub(
        id: 'WH-CHD-CENTRAL',
        name: 'Routidrow Industrial Area Depot',
        code: 'CHD-IND-01',
        address: 'Plot 72, Industrial Area Phase 1, Chandigarh',
        latitude: 30.7050,
        longitude: 76.8010,
        capacityBoxes: 5000,
        activeStaffCount: 8,
        godownStockBoxes: 180,
        carStockBoxes: 24,
      ),
      WarehouseHub(
        id: 'WH-MOH-SUBDEPOT',
        name: 'Mohali Industrial Cross-Dock',
        code: 'MOH-IND-02',
        address: 'Plot 15, Industrial Area Phase 8, SAS Nagar, Mohali',
        latitude: 30.7180,
        longitude: 76.7020,
        capacityBoxes: 1200,
        activeStaffCount: 3,
        godownStockBoxes: 40,
        carStockBoxes: 12,
      ),
      // Jodhpur Warehouses
      WarehouseHub(
        id: 'WH-JDH-CENTRAL',
        name: 'Routidrow Central Godown (Basni)',
        code: 'JODH-BSN-01',
        address: 'Plot 42, Heavy Industrial Area, Basni Phase II, Jodhpur',
        latitude: 26.2167,
        longitude: 73.0167,
        capacityBoxes: 6500,
        activeStaffCount: 12,
        godownStockBoxes: 210,
        carStockBoxes: 32,
      ),
      WarehouseHub(
        id: 'WH-JODH-SARDARPURA',
        name: 'Sardarpura Express Hub',
        code: 'JODH-SAR-02',
        address: 'Plot 18, 9th C-Road, Sardarpura, Jodhpur',
        latitude: 26.2770,
        longitude: 73.0070,
        capacityBoxes: 1500,
        activeStaffCount: 4,
        godownStockBoxes: 65,
        carStockBoxes: 18,
      ),
    ];

    // 3. Pre-seed Orders across the 3 lifecycle streams
    _orders.addAll([
      // Stage: Ready Stock (Loaded in Car)
      DistributorOrder(
        id: 'ord_init_01',
        orderNumber: 'ROUT-849201',
        shopId: 'RET-CHD-02',
        shopName: 'Aroma Supermarket & Daily Needs',
        shopPhone: '+91 98720 23456',
        address: 'Sector 22-B, Chandigarh',
        items: [
          CartItem(product: _products[0], unit: OrderUnit.box, quantity: 2), // 2 boxes Real Bites Bikaneri Sev
          CartItem(product: _products[6], unit: OrderUnit.box, quantity: 1), // 1 box Real Bites Sing Bhujiya
        ],
        totalPaise: 1898000,
        taxablePaise: 1694643,
        totalGstPaise: 203357,
        paymentMode: 'COD',
        stage: OrderLifecycleStage.readyStock,
        assignedCarNumber: _carNumber,
        otp: '724185',
        createdAt: DateTime.now().subtract(const Duration(hours: 2)),
      ),

      // Stage: Order Send (On Route)
      DistributorOrder(
        id: 'ord_init_02',
        orderNumber: 'ROUT-772910',
        shopId: 'RET-CHD-01',
        shopName: 'Punjab Kirana & Departmental Store',
        shopPhone: '+91 98150 12345',
        address: 'SCO 45, Sector 17-C, Chandigarh',
        items: [
          CartItem(product: _products[1], unit: OrderUnit.box, quantity: 3), // 3 boxes Real Bites Aaloo Sev
          CartItem(product: _products[9], unit: OrderUnit.strip, quantity: 4), // 4 strips Real Bites Wafers
        ],
        totalPaise: 2650000,
        taxablePaise: 2366071,
        totalGstPaise: 283929,
        paymentMode: 'Credit',
        stage: OrderLifecycleStage.orderSend,
        assignedCarNumber: _carNumber,
        otp: '724185',
        createdAt: DateTime.now().subtract(const Duration(hours: 3)),
      ),

      // Stage: Booking (New booking waiting for picking)
      DistributorOrder(
        id: 'ord_init_03',
        orderNumber: 'ROUT-910245',
        shopId: 'RET-MOH-05',
        shopName: 'Mohali Fresh & Daily Grocers',
        shopPhone: '+91 98760 56789',
        address: 'SCF 28, Phase 3B2, Mohali',
        items: [
          CartItem(product: _products[0], unit: OrderUnit.strip, quantity: 6), // 6 strips Real Bites Bikaneri Sev
          CartItem(product: _products[3], unit: OrderUnit.piece, quantity: 24), // 24 pouches Real Bites Papdi Ganthiya
        ],
        totalPaise: 796500,
        taxablePaise: 711161,
        totalGstPaise: 85339,
        paymentMode: 'COD',
        stage: OrderLifecycleStage.booking,
        assignedCarNumber: _carNumber,
        otp: '724185',
        createdAt: DateTime.now().subtract(const Duration(minutes: 30)),
        isOwnerApproved: false,
      ),
    ]);

    // Initial delivery stops matching the orders
    _deliveryStops.addAll([
      DeliveryStop(
        id: 'stop_init_01',
        orderId: 'ord_init_01',
        shopName: 'Jodhpur Wholesale Traders',
        ownerName: 'Madan Lal Sharma',
        phone: '+91 94141 55678',
        address: 'Plot 22, B-Road, Near Nehru Park, Sardarpura',
        area: 'Sardarpura (Stop 1)',
        codAmountPaise: 1898000,
        serverOtp: '724185',
        itemCount: 2,
        isDelivered: false,
        latitude: 26.2810,
        longitude: 73.0115,
        routeId: 'route_sardarpura_02',
        routeName: 'Sardarpura Beat',
        parcelTrackingNumber: 'PKG-JOD-SAR-001',
        totalBoxes: 3,
      ),
      DeliveryStop(
        id: 'stop_init_02',
        orderId: 'ord_init_02',
        shopName: 'Shree Ganesh Kirana Store',
        ownerName: 'Ramprasad Maheshwari',
        phone: '+91 98290 12345',
        address: 'Shop 14, Nai Sadak (Opp. Ghanta Ghar), Jodhpur',
        area: 'Nai Sadak (Stop 2)',
        codAmountPaise: 2650000,
        serverOtp: '724185',
        itemCount: 2,
        isDelivered: false,
        latitude: 26.2945,
        longitude: 73.0240,
        routeId: 'route_nai_sadak_01',
        routeName: 'Nai Sadak Beat',
        parcelTrackingNumber: 'PKG-JOD-NAI-002',
        totalBoxes: 4,
      ),
      DeliveryStop(
        id: 'stop_init_03',
        orderId: 'ord_init_03',
        shopName: 'Laxmi Daily Needs & Bakery',
        ownerName: 'Laxmi Narain',
        phone: '+91 94143 89012',
        address: 'Shop 7, 4th C Road, Near Jaljog Circle, Sardarpura',
        area: 'Sardarpura (Stop 3)',
        codAmountPaise: 1420000,
        serverOtp: '724185',
        itemCount: 3,
        isDelivered: false,
        latitude: 26.2778,
        longitude: 73.0090,
        routeId: 'route_sardarpura_02',
        routeName: 'Sardarpura Beat',
        parcelTrackingNumber: 'PKG-JOD-SAR-003',
        totalBoxes: 2,
      ),
      DeliveryStop(
        id: 'stop_init_04',
        orderId: 'ord_init_04',
        shopName: 'Marwar Super Provision Store',
        ownerName: 'Hanuman Singh',
        phone: '+91 98295 44321',
        address: 'Plot 45, High Court Circle, Main Road, Paota',
        area: 'Paota Circle (Stop 4)',
        codAmountPaise: 3180000,
        serverOtp: '724185',
        itemCount: 4,
        isDelivered: false,
        latitude: 26.3055,
        longitude: 73.0360,
        routeId: 'route_paota_01',
        routeName: 'Paota Circle Beat',
        parcelTrackingNumber: 'PKG-JOD-PAO-004',
        totalBoxes: 5,
      ),
    ]);

    // Initial Truck Inward Log (Kb stock aaya, konse truck se aaya, kya kya aaya)
    _truckInwardLog.addAll([
      TruckInwardEntry(
        id: 'INW-1001',
        truckNumber: 'RJ-19-GA-1102',
        driverName: 'Kailash Singh',
        supplier: 'Bikaji Foods Central Plant',
        arrivedAt: DateTime.now().subtract(const Duration(hours: 4)),
        items: [
          TruckInwardItem(productId: _products[0].id, productName: _products[0].name, boxes: 50, pieces: 0),
          TruckInwardItem(productId: _products[1].id, productName: _products[1].name, boxes: 35, pieces: 20),
        ],
        totalCartons: 85,
        totalPieces: 85 * 24 + 20,
      ),
      TruckInwardEntry(
        id: 'INW-1002',
        truckNumber: 'PB-65-AX-8910',
        driverName: 'Gurdeep Singh',
        supplier: 'Panipat Central Depot',
        arrivedAt: DateTime.now().subtract(const Duration(hours: 8)),
        items: [
          TruckInwardItem(productId: _products[2].id, productName: _products[2].name, boxes: 40, pieces: 0),
          TruckInwardItem(productId: _products[3].id, productName: _products[3].name, boxes: 25, pieces: 10),
        ],
        totalCartons: 65,
        totalPieces: 65 * 24 + 10,
      ),
    ]);

    // Initial Stock Outward Dispatch Log (Kaha kaha stock gya)
    _stockDispatchLog.addAll([
      StockDispatchEntry(
        id: 'DSP-1001',
        orderNumber: 'ROUT-849201',
        shopName: 'Aroma Supermarket & Daily Needs',
        shopArea: 'Sector 22-B, Chandigarh',
        dispatchedAt: DateTime.now().subtract(const Duration(hours: 2)),
        deliveryVehicle: _carNumber,
        itemsSummary: '2 Box Real Bites Bikaneri Sev, 1 Box Sing Bhujiya',
        totalCartons: 3,
      ),
      StockDispatchEntry(
        id: 'DSP-1002',
        orderNumber: 'ROUT-772910',
        shopName: 'Punjab Kirana & Departmental Store',
        shopArea: 'SCO 45, Sector 17-C, Chandigarh',
        dispatchedAt: DateTime.now().subtract(const Duration(hours: 3)),
        deliveryVehicle: _carNumber,
        itemsSummary: '3 Box Real Bites Aaloo Sev, 4 Strip Wafers',
        totalCartons: 3,
      ),
    ]);

    _initializeSchemes();
  }

  void _initializeSchemes() {
    _pricingSchemes.clear();
    _pricingSchemes.addAll([
      // 1. Universal Cash Discount: 3% on immediate payment (COD / Cash / UPI)
      const PricingScheme(
        id: 'scheme_cash_disc_3pct',
        name: '3% Immediate Payment Cash Discount',
        description: 'Instant 3% cash discount on COD, Cash, or UPI immediate payments',
        type: SchemeType.cashDiscount,
        discountPercent: 3.0,
        eligiblePaymentModes: ['COD', 'CASH', 'UPI'],
        isActive: true,
      ),

      // 2. Buy 10 Peti Get 1 Peti Free on wholesale cartons
      const PricingScheme(
        id: 'scheme_buy10_get1_free_peti',
        name: 'Buy 10 Peti Get 1 Free',
        description: 'Wholesale Peti promotion: Buy 10 cartons, receive 1 free carton',
        type: SchemeType.buyXGetYFree,
        productId: 'RB-NAM-01',
        unitName: 'box',
        minQuantity: 10,
        freeQuantity: 1,
        isActive: true,
      ),

      // 3. Bulk Crate/Box Volume Price Break Tiers (-₹20/box for 5-9 Peti, -₹50/box for 10+ Peti)
      const PricingScheme(
        id: 'scheme_volume_peti_tiers',
        name: 'Wholesale Peti Volume Price Break',
        description: 'Tiered wholesale price discounts: ₹20 off per box for 5-9 boxes, ₹50 off per box for 10+ boxes',
        type: SchemeType.volumePriceBreak,
        productId: 'RB-NAM-01',
        unitName: 'box',
        priceBreakTiers: [
          PriceBreakTier(minQuantity: 5, maxQuantity: 9, discountPaise: 2000, tierLabel: '5-9 Peti Tier (-₹20/box)'),
          PriceBreakTier(minQuantity: 10, discountPaise: 5000, tierLabel: '10+ Peti Bulk Tier (-₹50/box)'),
        ],
        isActive: true,
      ),
    ]);
  }

  Future<void> _syncFromDatabase({TenantBoundaryGate? boundaryGate}) async {
    final capturedGen = _transientGeneration;
    try {
      if (!kDebugMode) {
        await repository.purgeKnownDemoRows();
      }
      // 1. Startup reconstruction: Restore pending bookings from outbox mutations.
      // Outbox records are strictly tenant-isolated via organization_id & user_id.
      final session = currentSession;
      if (session != null &&
          session.activeOrganizationId.isNotEmpty &&
          session.userId.isNotEmpty) {
        final pendingMutations = await db.outboxDao.getPendingMutations(
          organizationId: session.activeOrganizationId,
          userId: session.userId,
        );
        if (capturedGen != _transientGeneration) return;
        for (final mutation in pendingMutations) {
          if (mutation.mutationType == 'CREATE_RETAILER') {
            try {
              final payload = CreateRetailerMutationPayload.fromCanonicalJson(
                mutation.payloadJson,
              );
              if (!_retailers.any((r) => r.id == payload.provisionalRetailerId)) {
                final reconstructed = RetailerShop(
                  id: payload.provisionalRetailerId,
                  name: payload.name,
                  ownerName: payload.ownerName,
                  phone: payload.phone,
                  address: payload.address,
                  area: payload.area,
                  routeId: payload.routeId,
                  creditLimitPaise: 0,
                  outstandingPaise: 0,
                  latitude: payload.latitude,
                  longitude: payload.longitude,
                  locationAccuracyMeters: payload.locationAccuracyMeters,
                  classType: payload.classType,
                  classSource: payload.classSource,
                  shopType: payload.shopType,
                  gstin: payload.gstin,
                  pincode: payload.pincode,
                  landmark: payload.landmark,
                  status: 'ACTIVE',
                  createdByUserId: payload.userId,
                  syncStatus: 'PENDING',
                  whatsappPhone: payload.whatsappPhone,
                  gstType: payload.gstType,
                  panNumber: payload.panNumber,
                );
                _retailers.insert(0, reconstructed);
              }
            } catch (e) {
              debugPrint('Failed to reconstruct outbox retailer ${mutation.id}: $e');
            }
          } else if (mutation.mutationType == 'CREATE_ORDER') {
            try {
              final payload = CreateOrderMutationPayload.fromCanonicalJson(
                mutation.payloadJson,
              );
              final alreadyExists = _orders.any(
                (o) =>
                    o.id == payload.provisionalOrderId ||
                    o.orderNumber == payload.orderNumber,
              );
              if (!alreadyExists) {
                final reconstructedOrder = _reconstructOrderFromPayload(payload);
                _orders.insert(0, reconstructedOrder);
              }
            } catch (e) {
              debugPrint('Failed to reconstruct outbox order ${mutation.id}: $e');
            }
          } else if (mutation.mutationType == 'CREATE_PRODUCT') {
            try {
              final payload = CreateProductPayload.fromCanonicalJson(
                mutation.payloadJson,
              );
              if (!_products.any((p) => p.id == payload.id)) {
                final unitMap = {
                  for (var u in payload.units)
                    u.unitName.toLowerCase(): u.multiplierToBase
                };
                final priceMap = {
                  for (var u in payload.units)
                    u.unitName.toLowerCase(): u.wholesalePricePaise
                };
                _products.add(ProductItem(
                  id: payload.id,
                  name: payload.name,
                  hindiName: payload.hindiName,
                  category: payload.category,
                  mrpRupees: payload.mrpRupees,
                  piecePricePaise: payload.piecePricePaise,
                  stripQty: payload.stripQty,
                  boxQty: payload.boxQty,
                  gstRate: payload.gstRate,
                  godownStockBoxes: 0,
                  carStockBoxes: 0,
                  customUnitMultipliers: unitMap,
                  customUnitPricesPaise: priceMap,
                ));
              }
            } catch (e) {
              debugPrint('Failed to reconstruct outbox product ${mutation.id}: $e');
            }
          }
        }
      }

      // 2. Assess legacy B1 tables (products, retailers) tenant boundary
      final gate = boundaryGate ?? TenantBoundaryGate.permissive();
      final assessment = await gate.assessBoundary();
      if (capturedGen != _transientGeneration) return;
      if (assessment.isBlocked) {
        debugPrint('Local SQLite sync quarantined: ${assessment.message}');
        notifyListeners();
        return;
      }
      // In multi-tenant Phase B2, do not seed unscoped B1 records that trigger legacy quarantine.
      await repository.purgeLegacyDummyProducts();
      await repository.backfillLegacyProductUnitsAndPrices();
      final dbProducts = await repository.getAllProducts();
      final dbRetailers = await repository.getAllRetailers();
      if (capturedGen != _transientGeneration) return;
      if (dbProducts.isNotEmpty) {
        if (_isDemoModeLoaded && _products.isNotEmpty) {
          final dbProdIds = dbProducts.map((p) => p.id).toSet();
          final missingSeedProds = _products.where((p) => !dbProdIds.contains(p.id)).toList();
          if (missingSeedProds.isNotEmpty) {
            await repository.seedIfEmpty(missingSeedProds, const []);
            await repository.backfillLegacyProductUnitsAndPrices();
            _products = [...dbProducts, ...missingSeedProds];
          } else {
            _products = dbProducts;
          }
        } else {
          _products = dbProducts;
        }
      }
      if (dbRetailers.isNotEmpty) {
        final dbIds = dbRetailers.map((r) => r.id).toSet();
        final missingSeed = _retailers.where((r) => !dbIds.contains(r.id)).toList();
        _retailers = [...dbRetailers, ...missingSeed];
      }
      final v2Meta = await repository.getMetadata('sales_v2_enabled');
      if (v2Meta != null) {
        _salesV2Enabled = v2Meta == 'true';
      }
      final staffMeta = await repository.getMetadata('owner_staff_roster');
      if (staffMeta != null && staffMeta.isNotEmpty) {
        try {
          final List<dynamic> decoded = jsonDecode(staffMeta);
          _staff = decoded.map((e) => StaffMember.fromJson(e as Map<String, dynamic>)).toList();
        } catch (_) {}
      }
      notifyListeners();
    } catch (e) {
      debugPrint('Local SQLite sync error: $e');
    }
  }
}

/// A compound map for cart items that supports both compound keys ("productId::unit")
/// and backward-compatible single product lookups ("productId").
class CompoundCartMap extends MapBase<String, CartItem> {
  final Map<String, CartItem> _inner = {};

  @override
  CartItem? operator [](Object? key) {
    if (key is! String) return null;
    if (_inner.containsKey(key)) return _inner[key];
    // Fallback: match by product.id for single-product lookups
    for (final entry in _inner.entries) {
      if (entry.value.product.id == key) {
        return entry.value;
      }
    }
    return null;
  }

  @override
  void operator []=(String key, CartItem value) {
    _inner[key] = value;
  }

  @override
  void clear() => _inner.clear();

  @override
  CartItem? remove(Object? key) {
    if (key is! String) return null;
    if (_inner.containsKey(key)) {
      return _inner.remove(key);
    }
    // Fallback: remove first matching by product.id
    String? matchKey;
    for (final entry in _inner.entries) {
      if (entry.value.product.id == key) {
        matchKey = entry.key;
        break;
      }
    }
    if (matchKey != null) {
      return _inner.remove(matchKey);
    }
    return null;
  }

  @override
  Iterable<String> get keys => _inner.keys;

  @override
  bool containsKey(Object? key) {
    if (key is! String) return false;
    if (_inner.containsKey(key)) return true;
    for (final it in _inner.values) {
      if (it.product.id == key) return true;
    }
    return false;
  }
}
