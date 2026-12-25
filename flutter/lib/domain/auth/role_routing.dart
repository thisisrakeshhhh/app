/// RouteFlow Canonical Role Definitions, Legacy Normalization & Permission Fencing.
library;

/// Canonical roles supported by RouteFlow Mobile Distributor client.
enum CanonicalRole {
  owner,
  sales,
  warehouse,
  delivery,
  admin,
  routeManager;

  String get key => switch (this) {
        CanonicalRole.owner => 'OWNER',
        CanonicalRole.sales => 'SALES',
        CanonicalRole.warehouse => 'WAREHOUSE',
        CanonicalRole.delivery => 'DELIVERY',
        CanonicalRole.admin => 'ADMIN',
        CanonicalRole.routeManager => 'ROUTE_MANAGER',
      };

  String get displayName => switch (this) {
        CanonicalRole.owner => 'Distributor Owner',
        CanonicalRole.sales => 'Sales',
        CanonicalRole.warehouse => 'Inventory',
        CanonicalRole.delivery => 'Delivery',
        CanonicalRole.admin => 'Distributor Admin',
        CanonicalRole.routeManager => 'Route Manager',
      };

  String get badgeLabel => switch (this) {
        CanonicalRole.owner => 'DISTRIBUTOR OWNER',
        CanonicalRole.sales => 'SALES',
        CanonicalRole.warehouse => 'INVENTORY',
        CanonicalRole.delivery => 'DELIVERY',
        CanonicalRole.admin => 'DISTRIBUTOR ADMIN',
        CanonicalRole.routeManager => 'ROUTE MANAGER',
      };

  /// Normalizes server-provided role strings and legacy aliases into canonical roles.
  /// Fails closed (returns null) for any unrecognized, unauthenticated, or unsupported role.
  static CanonicalRole? fromString(String? roleStr) {
    if (roleStr == null) return null;
    final normalized = roleStr.trim().toUpperCase();
    return switch (normalized) {
      'OWNER' || 'DISTRIBUTOR_OWNER' => CanonicalRole.owner,
      'SALES' || 'SALESPERSON' || 'SALES_REP' || 'SALES_EXECUTIVE' =>
        CanonicalRole.sales,
      'WAREHOUSE' ||
      'WAREHOUSE_MANAGER' ||
      'INVENTORY' ||
      'INVENTORY_MGR' ||
      'INVENTORY_MANAGER' =>
        CanonicalRole.warehouse,
      'DELIVERY' ||
      'DELIVERY_EXECUTIVE' ||
      'LOGISTICS' ||
      'DRIVER' ||
      'DELIVERY_DRIVER' =>
        CanonicalRole.delivery,
      'ADMIN' || 'DISTRIBUTOR_ADMIN' || 'OPERATIONS_ADMIN' || 'SALES_MANAGER' =>
        CanonicalRole.admin,
      'ROUTE_MANAGER' || 'ROUTE' => CanonicalRole.routeManager,
      _ => null, // Unknown or unsupported roles must fail closed
    };
  }
}

/// Granular business permissions strictly enforced across role experiences.
enum RolePermission {
  // Sales permissions
  viewAssignedRetailers,
  createSalesOrders,
  viewOrderHistory,
  viewAssignedBeat,
  recordVisitCheckIn,

  // Warehouse permissions
  viewGodownStock,
  recordInwardStock,
  adjustGodownStock,
  pickAndPackOrders,
  vehicleStockLoading,

  // Delivery permissions
  viewAssignedTrips,
  viewDeliveryStops,
  verifyDeliveryOtp,
  recordCashCollection,
  recordCashHandover,

  // Admin permissions (Delegated Operations)
  viewOrgOverview,
  manageProducts,
  manageRetailers,
  manageEmployees,
  reviewOrderApprovals,
  viewReports,
  manageRoutes,
  routeView,
  routeCreate,
  routeEdit,
  routePublish,
  routeAssign,
  routeCancel,
  routeExecute,
  routeMonitor,
  reorderRouteStops,
  reassignRouteSalesperson,
  assignDeliveryVehicle,

  // Owner-Exclusive Governance Permissions
  modifyCreditLimits,
  settleDriverCash,
  viewFinancialProfitLedger,
  authorizeStockWriteOff,
  manageSchemes,
  managePackagingUnits,
  godModeRoleSwitch,
}

/// Authoritative permission check matrix.
bool roleHasPermission(CanonicalRole role, RolePermission permission) {
  switch (role) {
    case CanonicalRole.owner:
      // Owner possesses complete sovereign authority across all operations and finance
      return true;

    case CanonicalRole.sales:
      return permission == RolePermission.viewAssignedRetailers ||
          permission == RolePermission.createSalesOrders ||
          permission == RolePermission.viewOrderHistory ||
          permission == RolePermission.viewAssignedBeat ||
          permission == RolePermission.recordVisitCheckIn ||
          permission == RolePermission.routeView ||
          permission == RolePermission.routeExecute;

    case CanonicalRole.warehouse:
      return permission == RolePermission.viewGodownStock ||
          permission == RolePermission.recordInwardStock ||
          permission == RolePermission.adjustGodownStock ||
          permission == RolePermission.pickAndPackOrders ||
          permission == RolePermission.vehicleStockLoading;

    case CanonicalRole.delivery:
      return permission == RolePermission.viewAssignedTrips ||
          permission == RolePermission.viewDeliveryStops ||
          permission == RolePermission.verifyDeliveryOtp ||
          permission == RolePermission.recordCashCollection ||
          permission == RolePermission.recordCashHandover ||
          permission == RolePermission.routeView ||
          permission == RolePermission.routeExecute;

    case CanonicalRole.admin:
      // Admin has delegated operational oversight, routes & field dispatch, but NEVER financial sovereign control
      return permission == RolePermission.viewOrgOverview ||
          permission == RolePermission.manageProducts ||
          permission == RolePermission.manageRetailers ||
          permission == RolePermission.manageEmployees ||
          permission == RolePermission.reviewOrderApprovals ||
          permission == RolePermission.viewGodownStock ||
          permission == RolePermission.viewReports ||
          permission == RolePermission.viewOrderHistory ||
          permission == RolePermission.manageRoutes ||
          permission == RolePermission.routeView ||
          permission == RolePermission.routeCreate ||
          permission == RolePermission.routeEdit ||
          permission == RolePermission.routePublish ||
          permission == RolePermission.routeAssign ||
          permission == RolePermission.routeCancel ||
          permission == RolePermission.routeMonitor ||
          permission == RolePermission.reorderRouteStops ||
          permission == RolePermission.reassignRouteSalesperson ||
          permission == RolePermission.assignDeliveryVehicle;

    case CanonicalRole.routeManager:
      // Dedicated Route Manager role: ONLY route CRUD, stop ordering, publishing & assignment
      return permission == RolePermission.manageRoutes ||
          permission == RolePermission.routeView ||
          permission == RolePermission.routeCreate ||
          permission == RolePermission.routeEdit ||
          permission == RolePermission.routePublish ||
          permission == RolePermission.routeAssign ||
          permission == RolePermission.routeCancel ||
          permission == RolePermission.routeMonitor ||
          permission == RolePermission.reorderRouteStops ||
          permission == RolePermission.reassignRouteSalesperson ||
          permission == RolePermission.viewAssignedRetailers;
  }
}

/// Throws an authorization exception if the role lacks the required permission.
void assertRolePermission(CanonicalRole role, RolePermission permission) {
  if (!roleHasPermission(role, permission)) {
    throw RoleAuthorizationException(
      'Role ${role.key} is not authorized for permission ${permission.name}.',
    );
  }
}

/// Exception thrown when an action violates server-authoritative role permissions.
class RoleAuthorizationException implements Exception {
  final String message;
  const RoleAuthorizationException(this.message);

  @override
  String toString() => 'RoleAuthorizationException: $message';
}
