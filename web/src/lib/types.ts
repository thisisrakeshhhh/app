export type CanonicalDistributorRole =
  | 'DISTRIBUTOR_OWNER'
  | 'DISTRIBUTOR_ADMIN'
  | 'SALES'
  | 'INVENTORY'
  | 'DELIVERY';

/** Backwards-compatible role union covering canonical five roles, legacy aliases, and external RETAILER account. */
export type CanonicalRole =
  | CanonicalDistributorRole
  | 'OWNER'
  | 'ADMIN'
  | 'WAREHOUSE'
  | 'WAREHOUSE_MANAGER'
  | 'DELIVERY_EXECUTIVE'
  | 'SALESPERSON'
  | 'RETAILER';

export const ROLE_DISPLAY_NAMES: Record<string, string> = {
  DISTRIBUTOR_OWNER: 'Distributor Owner',
  OWNER: 'Distributor Owner',
  DISTRIBUTOR_ADMIN: 'Distributor Admin',
  ADMIN: 'Distributor Admin',
  SALES: 'Sales',
  SALESPERSON: 'Sales',
  INVENTORY: 'Inventory',
  WAREHOUSE: 'Inventory',
  WAREHOUSE_MANAGER: 'Inventory',
  DELIVERY: 'Delivery',
  DELIVERY_EXECUTIVE: 'Delivery',
  RETAILER: 'Retailer',
};

export function toCanonicalDistributorRole(role?: string | null): CanonicalDistributorRole | 'RETAILER' {
  const upper = (role || '').trim().toUpperCase();
  if (upper === 'OWNER' || upper === 'DISTRIBUTOR_OWNER') return 'DISTRIBUTOR_OWNER';
  if (upper === 'ADMIN' || upper === 'DISTRIBUTOR_ADMIN' || upper === 'SALES_MANAGER') return 'DISTRIBUTOR_ADMIN';
  if (upper === 'INVENTORY' || upper === 'INVENTORY_MANAGER' || upper === 'WAREHOUSE' || upper === 'WAREHOUSE_MANAGER') return 'INVENTORY';
  if (upper === 'DELIVERY' || upper === 'DELIVERY_EXECUTIVE' || upper === 'DRIVER') return 'DELIVERY';
  if (upper === 'RETAILER') return 'RETAILER';
  return 'SALES';
}

export type PackagingUnit = 'BOX' | 'STRIP' | 'PCS';

export interface ProductItem {
  id: string;
  name: string;
  hindiName: string;
  category: string;
  mrpRupees: number;
  piecePricePaise: number;
  stripQty: number; // e.g. 12 pieces in 1 strip / ladi
  boxQty: number; // e.g. 96 pieces in 1 master box
  gstRate: number;
  godownStockBoxes: number;
  carStockBoxes: number;
  badge?: string;
  batchNumber: string;
  expiryDate: string; // YYYY-MM-DD
  reorderLevelBoxes: number;
}

export interface RetailerItem {
  id: string;
  name: string;
  ownerName: string;
  phone: string;
  address: string;
  beat: string;
  outstandingBalanceRupees: number;
  creditLimitRupees: number;
  lastVisitDate?: string;
  visitStatus?: 'PENDING' | 'VISITED' | 'ORDERED';
  lastOrderAmountRupees?: number;
  latitude?: number;
  longitude?: number;
}

export interface OrderLineItem {
  productId: string;
  productName: string;
  unit: PackagingUnit;
  quantity: number;
  boxEquivalent: number;
  unitPriceRupees: number;
  totalPriceRupees: number;
}

export type OrderStatus =
  | 'SUBMITTED'
  | 'APPROVED'
  | 'PICKING'
  | 'PACKED'
  | 'OUT_FOR_DELIVERY'
  | 'DELIVERED'
  | 'REJECTED';

export interface OrderItem {
  id: string;
  orderCode: string;
  retailerId: string;
  retailerName: string;
  retailerPhone: string;
  retailerAddress: string;
  status: OrderStatus;
  totalAmountRupees: number;
  items: OrderLineItem[];
  assignedTruckPlate?: string;
  deliveryOtp?: string;
  createdAt: string;
}

export interface InwardReceipt {
  id: string;
  challanNumber: string;
  truckPlate: string;
  supplierName: string;
  productId: string;
  productName: string;
  boxesReceived: number;
  batchNumber: string;
  expiryDate: string;
  timestamp: string;
}

export interface TruckFleet {
  plateNumber: string;
  driverName: string;
  model: string;
  capacityBoxes: number;
  loadedBoxes: number;
  stockMap: Record<string, number>; // productId -> boxes loaded
}

export interface CashHandoverItem {
  id: string;
  driverName: string;
  truckPlate: string;
  collectedRupees: number;
  submittedRupees: number;
  status: 'PENDING' | 'ACCEPTED' | 'REJECTED';
  timestamp: string;
}

export type PaymentMode = 'CASH' | 'UPI' | 'CHEQUE' | 'BANK_TRANSFER';

export interface KhataLedgerEntry {
  id: string;
  retailerId: string;
  type: 'INVOICE_DEBIT' | 'PAYMENT_CREDIT' | 'RETURN_CREDIT';
  amountRupees: number;
  balanceAfterRupees: number;
  paymentMode?: PaymentMode;
  referenceNumber?: string;
  description: string;
  timestamp: string;
}

export type ReturnReason = 'EXPIRED' | 'DAMAGED' | 'SLOW_MOVING' | 'SHOP_CLOSED';

export interface ReturnLineItem {
  productId: string;
  productName: string;
  unit: PackagingUnit;
  quantity: number;
  batchNumber: string;
  expiryDate: string;
  reason: ReturnReason;
  rateRupees: number;
  amountRupees: number;
  taxCreditRupees: number;
}

export interface SalesReturnClaim {
  id: string;
  creditNoteNumber: string;
  retailerId: string;
  retailerName: string;
  items: ReturnLineItem[];
  subtotalRupees: number;
  gstCreditRupees: number;
  totalCreditRupees: number;
  status: 'GENERATED' | 'VERIFIED' | 'SETTLED';
  createdAt: string;
}

export type NoOrderReason =
  | 'STOCK_SUFFICIENT'
  | 'OWNER_ABSENT'
  | 'PAYMENT_DUE'
  | 'MARGIN_DISPUTE'
  | 'SHOP_CLOSED'
  | 'COMPETITOR_CHEAPER';

export type VisitOffsiteReason =
  | 'PHONE_ORDER'
  | 'MET_AT_GODOWN'
  | 'WEAK_GPS'
  | 'MANAGER_APPROVED';

export interface RetailerVisitLog {
  id: string;
  retailerId: string;
  retailerName: string;
  punchInTime: string;
  punchOutTime?: string;
  durationSeconds?: number;
  distanceMeters: number;
  inGeofence: boolean;
  offsiteReason?: VisitOffsiteReason;
  hasOrder: boolean;
  orderId?: string;
  orderAmountRupees?: number;
  noOrderReason?: NoOrderReason;
  noOrderNotes?: string;
}

export type IncentiveTierLevel = 'NONE' | 'BRONZE' | 'SILVER' | 'GOLD';

export interface DailySalesTarget {
  turnoverTargetRupees: number;
  turnoverAchievedRupees: number;
  linesCutTarget: number;
  linesCutAchieved: number;
  ecoTarget: number;
  ecoAchieved: number;
  focusSkuTargetUnits: number;
  focusSkuAchievedUnits: number;
}

