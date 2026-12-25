'use client';

import { useState, useEffect, useMemo } from 'react';
import {
  ProductItem,
  RetailerItem,
  OrderItem,
  OrderLineItem,
  PackagingUnit,
  KhataLedgerEntry,
  PaymentMode,
  ReturnReason,
  ReturnLineItem,
  SalesReturnClaim,
  NoOrderReason,
  VisitOffsiteReason,
  RetailerVisitLog,
  IncentiveTierLevel,
} from '@/lib/types';
import {
  INITIAL_KHATA_LEDGERS,
  INITIAL_SALES_RETURNS,
} from '@/lib/seed-data';
import {
  Store,
  ShoppingCart,
  Package,
  Search,
  Plus,
  Minus,
  CheckCircle2,
  Phone,
  MapPin,
  Clock,
  TrendingUp,
  Warehouse,
  Truck,
  Check,
  AlertCircle,
  ArrowRight,
  ShieldAlert,
  CreditCard,
  QrCode,
  Receipt,
  FileText,
  Printer,
  Share2,
  RotateCcw,
  Navigation,
  Award,
  Flame,
  X,
  ChevronRight,
  BadgePercent,
  CheckCheck,
  Timer,
  AlertTriangle,
} from 'lucide-react';

import dynamic from 'next/dynamic';

const RouteFlowWebMap = dynamic(() => import('@/components/RouteFlowWebMap'), {
  ssr: false,
  loading: () => (
    <div className="h-[480px] w-full rounded-2xl bg-slate-100 flex items-center justify-center text-xs font-bold text-slate-500">
      Loading Beat & Shop GPS Map...
    </div>
  ),
});

interface SalesViewProps {
  products: ProductItem[];
  retailers: RetailerItem[];
  setRetailers: React.Dispatch<React.SetStateAction<RetailerItem[]>>;
  orders: OrderItem[];
  setOrders: React.Dispatch<React.SetStateAction<OrderItem[]>>;
  activeSubTab?: 'dash' | 'retailers' | 'products' | 'new_order' | 'returns' | 'map';
  onSubTabChange?: (tab: 'dash' | 'retailers' | 'products' | 'new_order' | 'returns' | 'map') => void;
  onServerCreateOrder?: (retailerId: string, totalRupees: number, items: OrderLineItem[]) => Promise<void>;
  onServerCreateRetailer?: (data: any) => Promise<void>;
  onUpdateRetailerLocation?: (retailerId: string, latitude: number, longitude: number) => Promise<void>;
}

// Haversine Distance Calculator (meters)
function calculateHaversineDistanceMeters(lat1: number, lon1: number, lat2: number, lon2: number): number {
  const R = 6371000;
  const dLat = (lat2 - lat1) * (Math.PI / 180);
  const dLon = (lon2 - lon1) * (Math.PI / 180);
  const a =
    Math.sin(dLat / 2) * Math.sin(dLat / 2) +
    Math.cos(lat1 * (Math.PI / 180)) *
      Math.cos(lat2 * (Math.PI / 180)) *
      Math.sin(dLon / 2) *
      Math.sin(dLon / 2);
  const c = 2 * Math.atan2(Math.sqrt(a), Math.sqrt(1 - a));
  return Math.round(R * c);
}

export default function SalesView({
  products,
  retailers,
  setRetailers,
  orders,
  setOrders,
  activeSubTab = 'dash',
  onSubTabChange,
  onServerCreateOrder,
  onServerCreateRetailer,
  onUpdateRetailerLocation,
}: SalesViewProps) {
  const [subTab, setSubTab] = useState<'dash' | 'retailers' | 'products' | 'new_order' | 'returns' | 'map'>(activeSubTab);

  useEffect(() => {
    if (activeSubTab) {
      setSubTab(activeSubTab);
    }
  }, [activeSubTab]);

  const handleTabClick = (t: 'dash' | 'retailers' | 'products' | 'new_order' | 'returns' | 'map') => {
    setSubTab(t);
    if (onSubTabChange) onSubTabChange(t);
  };

  const [searchQuery, setSearchQuery] = useState('');
  const [orderSubmittedBanner, setOrderSubmittedBanner] = useState<string | null>(null);

  // Sales rep base GPS location (Jodhpur Mandore Route Hub or live browser GPS)
  const [repLocation, setRepLocation] = useState<{ lat: number; lng: number }>({
    lat: 26.2800,
    lng: 73.0200,
  });

  // Beat Map Filter State
  const [selectedBeatFilter, setSelectedBeatFilter] = useState<string>('ALL');

  const webMapRetailers = useMemo(() => {
    return retailers.map((r) => ({
      id: r.id,
      name: r.name,
      beatId: r.beat,
      address: r.address,
      contactNumber: r.phone,
      latitude: r.latitude,
      longitude: r.longitude,
      creditLimitPaise: Math.round(r.creditLimitRupees * 100),
      outstandingAmountPaise: Math.round(r.outstandingBalanceRupees * 100),
    }));
  }, [retailers]);

  const webMapOrders = useMemo(() => {
    return orders.map((o) => ({
      id: o.id,
      retailer_id: o.retailerId,
      retailer_name: o.retailerName,
      total_amount_paise: Math.round(o.totalAmountRupees * 100),
      status: o.status,
    }));
  }, [orders]);

  const filteredMapRetailers = useMemo(() => {
    if (selectedBeatFilter === 'ALL') return webMapRetailers;
    return webMapRetailers.filter((r) =>
      (r.beatId || '').toLowerCase().includes(selectedBeatFilter.toLowerCase())
    );
  }, [webMapRetailers, selectedBeatFilter]);

  // ==========================================
  // 1. SFA 4-PILLAR TARGETS & INCENTIVE STATE
  // ==========================================
  const TURNOVER_TARGET = 25000;
  const LINES_CUT_TARGET = 15;
  const ECO_TARGET = 5;
  const FOCUS_SKU_TARGET = 8;
  const FOCUS_SKU_ID = 'RB-NAM-01'; // Real Bites Bikaneri Sev 150g

  const turnoverAchieved = useMemo(
    () => orders.reduce((sum, o) => sum + o.totalAmountRupees, 0),
    [orders]
  );

  const linesCutAchieved = useMemo(() => {
    const skuSet = new Set<string>();
    orders.forEach((o) => {
      o.items.forEach((item) => skuSet.add(item.productId));
    });
    return skuSet.size;
  }, [orders]);

  const ecoAchieved = useMemo(() => {
    const retSet = new Set<string>();
    orders.forEach((o) => retSet.add(o.retailerId));
    return retSet.size;
  }, [orders]);

  const focusSkuAchieved = useMemo(() => {
    let count = 0;
    orders.forEach((o) => {
      o.items.forEach((item) => {
        if (item.productId === FOCUS_SKU_ID || item.productId === 'RB-NAM-02') {
          count += item.quantity;
        }
      });
    });
    return count;
  }, [orders]);

  const turnoverProgressPct = Math.min(100, Math.round((turnoverAchieved / TURNOVER_TARGET) * 100));

  const incentiveTier: IncentiveTierLevel = useMemo(() => {
    if (turnoverProgressPct >= 100) return 'GOLD';
    if (turnoverProgressPct >= 90) return 'SILVER';
    if (turnoverProgressPct >= 75) return 'BRONZE';
    return 'NONE';
  }, [turnoverProgressPct]);

  const incentiveAmount = useMemo(() => {
    const baseDA = 150;
    if (incentiveTier === 'GOLD') return { baseDA, bonus: 750, total: 900 };
    if (incentiveTier === 'SILVER') return { baseDA, bonus: 400, total: 550 };
    if (incentiveTier === 'BRONZE') return { baseDA, bonus: 200, total: 350 };
    return { baseDA, bonus: 0, total: 150 };
  }, [incentiveTier]);

  const [showDayCloseModal, setShowDayCloseModal] = useState(false);
  const [thermalDayCloseMode, setThermalDayCloseMode] = useState(false);

  // ==========================================
  // 2. STORE VISIT & GEOFENCE PUNCH-IN STATE
  // ==========================================
  const [activeVisit, setActiveVisit] = useState<{
    retailer: RetailerItem;
    punchInTime: string;
    punchInDate: Date;
    distanceMeters: number;
    inGeofence: boolean;
    offsiteReason?: VisitOffsiteReason;
    ordersBookedCount: number;
  } | null>(null);

  const [visitDurationSeconds, setVisitDurationSeconds] = useState(0);
  const [visitLogs, setVisitLogs] = useState<RetailerVisitLog[]>([]);

  // Timer tick for active visit stopwatch
  useEffect(() => {
    if (!activeVisit) {
      setVisitDurationSeconds(0);
      return;
    }
    const interval = setInterval(() => {
      const elapsed = Math.floor((Date.now() - activeVisit.punchInDate.getTime()) / 1000);
      setVisitDurationSeconds(elapsed);
    }, 1000);
    return () => clearInterval(interval);
  }, [activeVisit]);

  // Modals for Visit Punch-In & Checkout
  const [pendingOffsiteRetailer, setPendingOffsiteRetailer] = useState<{
    retailer: RetailerItem;
    distanceMeters: number;
  } | null>(null);
  const [selectedOffsiteReason, setSelectedOffsiteReason] = useState<VisitOffsiteReason>('PHONE_ORDER');

  const [showCheckoutModal, setShowCheckoutModal] = useState(false);
  const [selectedNoOrderReason, setSelectedNoOrderReason] = useState<NoOrderReason>('STOCK_SUFFICIENT');
  const [noOrderNotes, setNoOrderNotes] = useState('');

  // Handle punch-in trigger
  const handleInitiatePunchIn = (ret: RetailerItem) => {
    const lat = ret.latitude ?? 26.2804;
    const lng = ret.longitude ?? 73.0205;
    const dist = calculateHaversineDistanceMeters(repLocation.lat, repLocation.lng, lat, lng);
    const inGeofence = dist <= 150;

    if (inGeofence) {
      // In geofence direct punch-in
      const now = new Date();
      setActiveVisit({
        retailer: ret,
        punchInTime: now.toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' }),
        punchInDate: now,
        distanceMeters: dist,
        inGeofence: true,
        ordersBookedCount: 0,
      });
      alert(`Punched In at ${ret.name} (${dist}m away - In Geofence)!`);
    } else {
      // Out of geofence -> require offsite authorization
      setPendingOffsiteRetailer({ retailer: ret, distanceMeters: dist });
    }
  };

  const handleConfirmOffsitePunchIn = () => {
    if (!pendingOffsiteRetailer) return;
    const now = new Date();
    setActiveVisit({
      retailer: pendingOffsiteRetailer.retailer,
      punchInTime: now.toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' }),
      punchInDate: now,
      distanceMeters: pendingOffsiteRetailer.distanceMeters,
      inGeofence: false,
      offsiteReason: selectedOffsiteReason,
      ordersBookedCount: 0,
    });
    setPendingOffsiteRetailer(null);
  };

  const handleOpenCheckout = () => {
    if (!activeVisit) return;
    setShowCheckoutModal(true);
  };

  const handleConfirmCheckout = () => {
    if (!activeVisit) return;

    const hasOrder = activeVisit.ordersBookedCount > 0;
    const log: RetailerVisitLog = {
      id: `VISIT-${Date.now()}`,
      retailerId: activeVisit.retailer.id,
      retailerName: activeVisit.retailer.name,
      punchInTime: activeVisit.punchInTime,
      punchOutTime: new Date().toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' }),
      durationSeconds: visitDurationSeconds,
      distanceMeters: activeVisit.distanceMeters,
      inGeofence: activeVisit.inGeofence,
      offsiteReason: activeVisit.offsiteReason,
      hasOrder,
      noOrderReason: !hasOrder ? selectedNoOrderReason : undefined,
      noOrderNotes: !hasOrder ? noOrderNotes : undefined,
    };

    setVisitLogs((prev) => [log, ...prev]);

    // Update retailer visit status
    setRetailers((prev) =>
      prev.map((r) =>
        r.id === activeVisit.retailer.id
          ? {
              ...r,
              visitStatus: hasOrder ? 'ORDERED' : 'VISITED',
              lastVisitDate: new Date().toISOString().slice(0, 10),
            }
          : r
      )
    );

    setActiveVisit(null);
    setShowCheckoutModal(false);
    setNoOrderNotes('');
  };

  // ==========================================
  // 3. KIRANA 360 KHATA & PAYMENT HUB STATE
  // ==========================================
  const [selectedKhataRetailer, setSelectedKhataRetailer] = useState<RetailerItem | null>(null);
  const [khataTab, setKhataTab] = useState<'collect' | 'ledger' | 'returns' | 'location'>('collect');
  const [khataLedgers, setKhataLedgers] = useState<Record<string, KhataLedgerEntry[]>>(INITIAL_KHATA_LEDGERS);

  // Payment Collection State
  const [paymentAmountStr, setPaymentAmountStr] = useState('2000');
  const [selectedPaymentMode, setSelectedPaymentMode] = useState<PaymentMode>('UPI');
  const [paymentReference, setPaymentReference] = useState('');
  const [paymentSuccessReceipt, setPaymentSuccessReceipt] = useState<{
    id: string;
    amount: number;
    mode: PaymentMode;
    shopName: string;
    time: string;
    balanceAfter: number;
  } | null>(null);

  // Sales Returns & Claims State
  const [salesReturns, setSalesReturns] = useState<SalesReturnClaim[]>(INITIAL_SALES_RETURNS);
  const [showFileReturnModal, setShowFileReturnModal] = useState(false);
  const [returnProductId, setReturnProductId] = useState(products[0]?.id || 'RB-NAM-01');
  const [returnUnit, setReturnUnit] = useState<PackagingUnit>('BOX');
  const [returnQty, setReturnQty] = useState(1);
  const [returnBatchNumber, setReturnBatchNumber] = useState('LOT-2026-RBN01');
  const [returnExpiryDate, setReturnExpiryDate] = useState('2026-11-20');
  const [returnReason, setReturnReason] = useState<ReturnReason>('EXPIRED');
  const [thermalCreditNotePreview, setThermalCreditNotePreview] = useState<SalesReturnClaim | null>(null);

  // Store Location Pin Update State
  const [pinLatitudeStr, setPinLatitudeStr] = useState('');
  const [pinLongitudeStr, setPinLongitudeStr] = useState('');
  const [pinUpdating, setPinUpdating] = useState(false);

  // Open Khata 360 Drawer
  const handleOpenKhata = (ret: RetailerItem, defaultTab: 'collect' | 'ledger' | 'returns' | 'location' = 'collect') => {
    setSelectedKhataRetailer(ret);
    setKhataTab(defaultTab);
    setPaymentSuccessReceipt(null);
    setPinLatitudeStr((ret.latitude ?? 26.2804).toString());
    setPinLongitudeStr((ret.longitude ?? 73.0205).toString());
    setPaymentAmountStr(ret.outstandingBalanceRupees > 0 ? ret.outstandingBalanceRupees.toString() : '2000');
  };

  // Process on-the-spot payment
  const handleCollectPayment = (e: React.FormEvent) => {
    e.preventDefault();
    if (!selectedKhataRetailer) return;

    const amount = parseFloat(paymentAmountStr);
    if (isNaN(amount) || amount <= 0) {
      alert('Please enter a valid payment collection amount');
      return;
    }

    const currentBal = selectedKhataRetailer.outstandingBalanceRupees;
    const newBal = Math.max(0, currentBal - amount);

    const newLedgerEntry: KhataLedgerEntry = {
      id: `LED-${Date.now()}`,
      retailerId: selectedKhataRetailer.id,
      type: 'PAYMENT_CREDIT',
      amountRupees: amount,
      balanceAfterRupees: newBal,
      paymentMode: selectedPaymentMode,
      referenceNumber: paymentReference.trim() || `${selectedPaymentMode}-TXN-${Math.floor(100000 + Math.random() * 900000)}`,
      description: `Payment received via ${selectedPaymentMode} from counter`,
      timestamp: new Date().toISOString().replace('T', ' ').slice(0, 16),
    };

    // Update ledgers
    setKhataLedgers((prev) => ({
      ...prev,
      [selectedKhataRetailer.id]: [newLedgerEntry, ...(prev[selectedKhataRetailer.id] || [])],
    }));

    // Update retailer balance
    setRetailers((prev) =>
      prev.map((r) => (r.id === selectedKhataRetailer.id ? { ...r, outstandingBalanceRupees: newBal } : r))
    );

    const receipt = {
      id: newLedgerEntry.id,
      amount,
      mode: selectedPaymentMode,
      shopName: selectedKhataRetailer.name,
      time: newLedgerEntry.timestamp,
      balanceAfter: newBal,
    };

    setPaymentSuccessReceipt(receipt);
    setSelectedKhataRetailer({ ...selectedKhataRetailer, outstandingBalanceRupees: newBal });
  };

  // Submit Sales Return Claim
  const handleGenerateReturnClaim = (e: React.FormEvent) => {
    e.preventDefault();
    if (!selectedKhataRetailer) return;

    const prod = products.find((p) => p.id === returnProductId) || products[0];
    const piecePrice = prod.piecePricePaise / 100;
    let unitRate = 0;
    if (returnUnit === 'BOX') unitRate = piecePrice * prod.boxQty;
    else if (returnUnit === 'STRIP') unitRate = piecePrice * prod.stripQty;
    else unitRate = piecePrice;

    const lineTotal = unitRate * returnQty;
    const gstRate = prod.gstRate || 12;
    const taxCredit = (lineTotal * gstRate) / 100;
    const totalCredit = lineTotal + taxCredit;

    const creditNoteNum = `CN-2026-${Math.floor(1000 + Math.random() * 9000)}`;
    const lineItem: ReturnLineItem = {
      productId: prod.id,
      productName: prod.name,
      unit: returnUnit,
      quantity: returnQty,
      batchNumber: returnBatchNumber,
      expiryDate: returnExpiryDate,
      reason: returnReason,
      rateRupees: unitRate,
      amountRupees: lineTotal,
      taxCreditRupees: taxCredit,
    };

    const newClaim: SalesReturnClaim = {
      id: `CLAIM-${Date.now()}`,
      creditNoteNumber: creditNoteNum,
      retailerId: selectedKhataRetailer.id,
      retailerName: selectedKhataRetailer.name,
      items: [lineItem],
      subtotalRupees: lineTotal,
      gstCreditRupees: taxCredit,
      totalCreditRupees: totalCredit,
      status: 'VERIFIED',
      createdAt: new Date().toISOString().replace('T', ' ').slice(0, 16),
    };

    setSalesReturns((prev) => [newClaim, ...prev]);

    // Apply credit to Khata balance
    const currentBal = selectedKhataRetailer.outstandingBalanceRupees;
    const newBal = Math.max(0, currentBal - totalCredit);

    const ledgerEntry: KhataLedgerEntry = {
      id: `LED-${Date.now()}`,
      retailerId: selectedKhataRetailer.id,
      type: 'RETURN_CREDIT',
      amountRupees: totalCredit,
      balanceAfterRupees: newBal,
      referenceNumber: creditNoteNum,
      description: `Tax Credit Note: Return of ${prod.name} (${returnReason})`,
      timestamp: newClaim.createdAt,
    };

    setKhataLedgers((prev) => ({
      ...prev,
      [selectedKhataRetailer.id]: [ledgerEntry, ...(prev[selectedKhataRetailer.id] || [])],
    }));

    setRetailers((prev) =>
      prev.map((r) => (r.id === selectedKhataRetailer.id ? { ...r, outstandingBalanceRupees: newBal } : r))
    );

    setSelectedKhataRetailer({ ...selectedKhataRetailer, outstandingBalanceRupees: newBal });
    setShowFileReturnModal(false);
    setThermalCreditNotePreview(newClaim);
  };

  // Update Store GPS Location
  const handleSavePinLocation = async () => {
    if (!selectedKhataRetailer) return;
    const lat = parseFloat(pinLatitudeStr);
    const lng = parseFloat(pinLongitudeStr);

    if (isNaN(lat) || isNaN(lng)) {
      alert('Please enter valid Latitude and Longitude values');
      return;
    }

    setPinUpdating(true);
    try {
      if (onUpdateRetailerLocation) {
        await onUpdateRetailerLocation(selectedKhataRetailer.id, lat, lng);
      }
      setRetailers((prev) =>
        prev.map((r) => (r.id === selectedKhataRetailer.id ? { ...r, latitude: lat, longitude: lng } : r))
      );
      setSelectedKhataRetailer({ ...selectedKhataRetailer, latitude: lat, longitude: lng });
      alert(`Location GPS Pin updated for ${selectedKhataRetailer.name}: (${lat.toFixed(5)}, ${lng.toFixed(5)})`);
    } catch (e: any) {
      alert(`Location update error: ${e.message}`);
    } finally {
      setPinUpdating(false);
    }
  };

  const handleCaptureCurrentGps = () => {
    if (typeof window !== 'undefined' && 'geolocation' in navigator) {
      navigator.geolocation.getCurrentPosition(
        (pos) => {
          setPinLatitudeStr(pos.coords.latitude.toFixed(6));
          setPinLongitudeStr(pos.coords.longitude.toFixed(6));
        },
        (err) => {
          // Fallback to rep coordinates
          setPinLatitudeStr(repLocation.lat.toFixed(6));
          setPinLongitudeStr(repLocation.lng.toFixed(6));
          alert('GPS permission not granted. Set to current beat hub coordinates.');
        }
      );
    } else {
      setPinLatitudeStr(repLocation.lat.toFixed(6));
      setPinLongitudeStr(repLocation.lng.toFixed(6));
    }
  };

  const handleSendWhatsAppStatement = (ret: RetailerItem) => {
    const message = `Namaste ${ret.ownerName || ret.name} ji, RouteFlow Namkeen & FMCG Distribution se aapka kirana khata balance: ₹${ret.outstandingBalanceRupees.toFixed(2)}. Credit Limit: ₹${ret.creditLimitRupees.toFixed(2)}. UPI Payment: routeflow@upi. Shubh Labh!`;
    const cleanPhone = ret.phone.replace(/[^0-9]/g, '');
    const url = `https://wa.me/${cleanPhone.length === 10 ? '91' + cleanPhone : cleanPhone}?text=${encodeURIComponent(message)}`;
    if (typeof window !== 'undefined') {
      window.open(url, '_blank');
    }
  };

  // ==========================================
  // 4. NEW ORDER BOOKING STATE & LOGIC
  // ==========================================
  const [selectedRetailerId, setSelectedRetailerId] = useState<string>(retailers[0]?.id || '');
  const [orderItemsMap, setOrderItemsMap] = useState<
    Record<string, { unit: PackagingUnit; qty: number }>
  >({});

  // Computed Godown Totals
  const totalGodownBoxes = products.reduce((acc, p) => acc + p.godownStockBoxes, 0);
  const totalVanBoxes = products.reduce((acc, p) => acc + p.carStockBoxes, 0);

  const calculateCartTotal = () => {
    let total = 0;
    Object.entries(orderItemsMap).forEach(([prodId, selection]) => {
      if (selection.qty <= 0) return;
      const prod = products.find((p) => p.id === prodId);
      if (!prod) return;

      const piecePrice = prod.piecePricePaise / 100;
      let unitPrice = 0;
      if (selection.unit === 'BOX') unitPrice = piecePrice * prod.boxQty;
      else if (selection.unit === 'STRIP') unitPrice = piecePrice * prod.stripQty;
      else unitPrice = piecePrice;

      total += unitPrice * selection.qty;
    });
    return total;
  };

  const cartTotalAmount = calculateCartTotal();
  const cartItemCount = Object.values(orderItemsMap).filter((s) => s.qty > 0).length;

  const handleUpdateItemQty = (prodId: string, unit: PackagingUnit, delta: number) => {
    setOrderItemsMap((prev) => {
      const cur = prev[prodId] || { unit, qty: 0 };
      const newQty = Math.max(0, cur.qty + delta);
      return {
        ...prev,
        [prodId]: { unit, qty: newQty },
      };
    });
  };

  const handleSetItemUnit = (prodId: string, unit: PackagingUnit) => {
    setOrderItemsMap((prev) => {
      const cur = prev[prodId] || { unit: 'BOX', qty: 0 };
      return {
        ...prev,
        [prodId]: { ...cur, unit },
      };
    });
  };

  const handleSubmitOrder = async (e: React.FormEvent) => {
    e.preventDefault();
    if (cartItemCount === 0) {
      alert('Please add at least 1 item to the order');
      return;
    }

    const ret = retailers.find((r) => r.id === selectedRetailerId) || retailers[0];
    const lineItems: OrderLineItem[] = [];

    Object.entries(orderItemsMap).forEach(([prodId, selection]) => {
      if (selection.qty <= 0) return;
      const prod = products.find((p) => p.id === prodId);
      if (!prod) return;

      const piecePrice = prod.piecePricePaise / 100;
      let unitPrice = 0;
      let boxEq = 0;

      if (selection.unit === 'BOX') {
        unitPrice = piecePrice * prod.boxQty;
        boxEq = selection.qty;
      } else if (selection.unit === 'STRIP') {
        unitPrice = piecePrice * prod.stripQty;
        boxEq = (selection.qty * prod.stripQty) / prod.boxQty;
      } else {
        unitPrice = piecePrice;
        boxEq = selection.qty / prod.boxQty;
      }

      lineItems.push({
        productId: prod.id,
        productName: prod.name,
        unit: selection.unit,
        quantity: selection.qty,
        boxEquivalent: boxEq,
        unitPriceRupees: unitPrice,
        totalPriceRupees: unitPrice * selection.qty,
      });
    });

    const newOrder: OrderItem = {
      id: `ORD-2026-${Math.floor(1000 + Math.random() * 9000)}`,
      orderCode: `RF-ORD-0${Math.floor(100 + Math.random() * 900)}`,
      retailerId: ret.id,
      retailerName: ret.name,
      retailerPhone: ret.phone,
      retailerAddress: ret.address,
      status: 'SUBMITTED',
      totalAmountRupees: cartTotalAmount,
      items: lineItems,
      assignedTruckPlate: 'RJ-19-GA-1102',
      deliveryOtp: `${Math.floor(1000 + Math.random() * 9000)}`,
      createdAt: new Date().toISOString().replace('T', ' ').slice(0, 16),
    };

    if (onServerCreateOrder) {
      try {
        await onServerCreateOrder(ret.id, cartTotalAmount, lineItems);
      } catch (err: any) {
        alert(`Failed to submit order: ${err?.message || 'Server error'}`);
        return;
      }
    }

    setOrders((prev) => [newOrder, ...prev]);

    // If an active visit is open for this retailer, increment booked count
    if (activeVisit && activeVisit.retailer.id === ret.id) {
      setActiveVisit((prev) => prev ? { ...prev, ordersBookedCount: prev.ordersBookedCount + 1 } : null);
    }

    setOrderItemsMap({});
    setOrderSubmittedBanner(`Order ${newOrder.orderCode} submitted for ${ret.name} (₹${cartTotalAmount.toFixed(2)})! Sent to Owner for Approval.`);
    handleTabClick('dash');
    setTimeout(() => setOrderSubmittedBanner(null), 5000);
  };

  // Add Retailer Modal
  const [showAddRetailerModal, setShowAddRetailerModal] = useState(false);
  const [newRetailerName, setNewRetailerName] = useState('');
  const [newRetailerOwner, setNewRetailerOwner] = useState('');
  const [newRetailerPhone, setNewRetailerPhone] = useState('');
  const [newRetailerAddress, setNewRetailerAddress] = useState('');
  const [newRetailerBeat, setNewRetailerBeat] = useState('Beat-01 Mandore Circle');
  const [newRetailerCreditLimit, setNewRetailerCreditLimit] = useState('15000');

  const handleCreateRetailer = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!newRetailerName.trim() || !newRetailerPhone.trim()) {
      alert('Please enter Shop Name and Contact Number');
      return;
    }

    const created: RetailerItem = {
      id: `RET-${Math.floor(100 + Math.random() * 900)}`,
      name: newRetailerName.trim(),
      ownerName: newRetailerOwner.trim() || newRetailerName.trim(),
      phone: newRetailerPhone.trim(),
      address: newRetailerAddress.trim() || 'Jodhpur Beat Market',
      beat: newRetailerBeat,
      outstandingBalanceRupees: 0.0,
      creditLimitRupees: parseFloat(newRetailerCreditLimit) || 15000,
      lastVisitDate: new Date().toISOString().slice(0, 10),
      latitude: 26.2800 + (Math.random() - 0.5) * 0.01,
      longitude: 73.0200 + (Math.random() - 0.5) * 0.01,
    };

    if (onServerCreateRetailer) {
      try {
        await onServerCreateRetailer({
          name: created.name,
          contactNumber: created.phone,
          address: created.address,
          beatId: created.beat,
          creditLimitRupees: created.creditLimitRupees,
        });
      } catch (err: any) {
        alert(`Failed to create shop: ${err?.message || 'Server error'}`);
        return;
      }
    } else {
      setRetailers((prev) => [created, ...prev]);
    }
    setShowAddRetailerModal(false);
    setSelectedRetailerId(created.id);
    alert(`Shop ${created.name} added to ${created.beat}!`);
  };

  return (
    <div className="space-y-4">
      {/* ACTIVE VISIT STICKY NOTIFICATION BAR */}
      {activeVisit && (
        <div className="bg-gradient-to-r from-emerald-600 via-teal-700 to-emerald-800 text-white rounded-2xl p-4 shadow-lg flex flex-col sm:flex-row sm:items-center justify-between gap-3 animate-in slide-in-from-top-2">
          <div className="flex items-center gap-3">
            <div className="w-10 h-10 rounded-xl bg-white/20 backdrop-blur-xs flex items-center justify-center shrink-0">
              <Timer className="w-5 h-5 text-white animate-spin-slow" />
            </div>
            <div>
              <div className="flex items-center gap-2">
                <span className="text-xs font-black uppercase tracking-wider text-emerald-200">
                  Active Store Visit In Progress
                </span>
                <span className="px-2 py-0.5 rounded-full text-[10px] font-extrabold bg-white/20 text-white">
                  {activeVisit.inGeofence ? 'In Geofence' : 'Off-Site Auth'}
                </span>
              </div>
              <h4 className="text-sm font-black text-white">{activeVisit.retailer.name}</h4>
              <p className="text-[11px] text-emerald-100 flex items-center gap-2">
                <span>Start: {activeVisit.punchInTime}</span>
                <span>•</span>
                <span className="font-mono font-bold text-amber-300">
                  Elapsed: {Math.floor(visitDurationSeconds / 60)}m {visitDurationSeconds % 60}s
                </span>
                <span>•</span>
                <span>Orders: {activeVisit.ordersBookedCount}</span>
              </p>
            </div>
          </div>

          <div className="flex items-center gap-2">
            <button
              onClick={() => {
                setSelectedRetailerId(activeVisit.retailer.id);
                handleTabClick('new_order');
              }}
              className="px-3 py-2 bg-white text-emerald-800 hover:bg-emerald-50 rounded-xl text-xs font-bold transition flex items-center gap-1.5 cursor-pointer shadow-xs"
            >
              <ShoppingCart className="w-3.5 h-3.5" />
              <span>Book Order</span>
            </button>

            <button
              onClick={() => handleOpenKhata(activeVisit.retailer)}
              className="px-3 py-2 bg-emerald-500 hover:bg-emerald-400 text-white rounded-xl text-xs font-bold transition flex items-center gap-1.5 cursor-pointer shadow-xs"
            >
              <Receipt className="w-3.5 h-3.5" />
              <span>Khata 360</span>
            </button>

            <button
              onClick={handleOpenCheckout}
              className="px-3 py-2 bg-rose-600 hover:bg-rose-700 text-white rounded-xl text-xs font-bold transition flex items-center gap-1.5 cursor-pointer shadow-xs"
            >
              <CheckCircle2 className="w-3.5 h-3.5" />
              <span>End Visit</span>
            </button>
          </div>
        </div>
      )}

      {/* Subtab Navigation Pills */}
      <div className="bg-white rounded-2xl border border-slate-200 p-1.5 flex items-center gap-1 shadow-xs overflow-x-auto scrollbar-none">
        <button
          onClick={() => handleTabClick('dash')}
          className={`flex-1 min-w-[110px] py-2.5 px-3 rounded-xl text-xs font-bold transition flex items-center justify-center gap-1.5 cursor-pointer ${
            subTab === 'dash'
              ? 'bg-rose-600 text-white shadow-xs'
              : 'text-slate-600 hover:bg-slate-100'
          }`}
        >
          <TrendingUp className="w-4 h-4" />
          <span>Sales Home</span>
        </button>

        <button
          onClick={() => handleTabClick('new_order')}
          className={`flex-1 min-w-[120px] py-2.5 px-3 rounded-xl text-xs font-bold transition flex items-center justify-center gap-1.5 cursor-pointer ${
            subTab === 'new_order'
              ? 'bg-rose-600 text-white shadow-xs'
              : 'text-slate-600 hover:bg-slate-100'
          }`}
        >
          <ShoppingCart className="w-4 h-4" />
          <span>Naya Order</span>
          {cartItemCount > 0 && (
            <span className="px-1.5 py-0.2 rounded-full text-[10px] bg-white text-rose-700 font-extrabold">
              {cartItemCount}
            </span>
          )}
        </button>

        <button
          onClick={() => handleTabClick('retailers')}
          className={`flex-1 min-w-[110px] py-2.5 px-3 rounded-xl text-xs font-bold transition flex items-center justify-center gap-1.5 cursor-pointer ${
            subTab === 'retailers'
              ? 'bg-rose-600 text-white shadow-xs'
              : 'text-slate-600 hover:bg-slate-100'
          }`}
        >
          <Store className="w-4 h-4" />
          <span>Retailers</span>
          <span className="text-[10px] bg-slate-100 text-slate-600 px-1.5 py-0.2 rounded-full font-bold">
            {retailers.length}
          </span>
        </button>

        <button
          onClick={() => handleTabClick('map')}
          className={`flex-1 min-w-[110px] py-2.5 px-3 rounded-xl text-xs font-bold transition flex items-center justify-center gap-1.5 cursor-pointer ${
            subTab === 'map'
              ? 'bg-rose-600 text-white shadow-xs'
              : 'text-slate-600 hover:bg-slate-100'
          }`}
        >
          <MapPin className="w-4 h-4" />
          <span>Beat Map</span>
        </button>

        <button
          onClick={() => handleTabClick('returns')}
          className={`flex-1 min-w-[110px] py-2.5 px-3 rounded-xl text-xs font-bold transition flex items-center justify-center gap-1.5 cursor-pointer ${
            subTab === 'returns'
              ? 'bg-rose-600 text-white shadow-xs'
              : 'text-slate-600 hover:bg-slate-100'
          }`}
        >
          <RotateCcw className="w-4 h-4" />
          <span>Returns & Khata</span>
          <span className="text-[10px] bg-rose-100 text-rose-700 px-1.5 py-0.2 rounded-full font-bold">
            {salesReturns.length}
          </span>
        </button>

        <button
          onClick={() => handleTabClick('products')}
          className={`flex-1 min-w-[110px] py-2.5 px-3 rounded-xl text-xs font-bold transition flex items-center justify-center gap-1.5 cursor-pointer ${
            subTab === 'products'
              ? 'bg-rose-600 text-white shadow-xs'
              : 'text-slate-600 hover:bg-slate-100'
          }`}
        >
          <Package className="w-4 h-4" />
          <span>Items Catalog</span>
        </button>
      </div>

      {orderSubmittedBanner && (
        <div className="p-3.5 bg-emerald-50 border border-emerald-200 rounded-xl text-emerald-800 text-xs font-semibold flex items-center gap-2 animate-in fade-in">
          <CheckCircle2 className="w-4 h-4 text-emerald-600 shrink-0" />
          <span>{orderSubmittedBanner}</span>
        </div>
      )}

      {/* 1. SALES DASHBOARD VIEW (SFA TARGET GAUGE & LIVE INVENTORY) */}
      {subTab === 'dash' && (
        <div className="space-y-4">
          {/* SFA 4-PILLAR DAILY TARGET GAUGE & TIERED INCENTIVE METER */}
          <div className="bg-gradient-to-br from-slate-900 via-rose-950 to-indigo-950 rounded-2xl p-4 sm:p-5 text-white border border-rose-900/40 shadow-md space-y-4">
            <div className="flex flex-col sm:flex-row sm:items-center justify-between gap-2">
              <div className="flex items-center gap-2.5">
                <div className="w-9 h-9 rounded-xl bg-rose-500/20 border border-rose-400/30 flex items-center justify-center text-rose-400">
                  <Award className="w-5 h-5" />
                </div>
                <div>
                  <div className="flex items-center gap-2">
                    <span className="text-xs font-black uppercase tracking-wider text-rose-300">
                      SFA Daily Target & Tiered Incentive Meter
                    </span>
                    <span
                      className={`px-2 py-0.5 rounded-full text-[10px] font-extrabold ${
                        incentiveTier === 'GOLD'
                          ? 'bg-amber-400 text-amber-950'
                          : incentiveTier === 'SILVER'
                          ? 'bg-slate-200 text-slate-900'
                          : incentiveTier === 'BRONZE'
                          ? 'bg-amber-700 text-white'
                          : 'bg-rose-900/60 text-rose-200 border border-rose-700/50'
                      }`}
                    >
                      {incentiveTier === 'GOLD'
                        ? '★ Gold Tier Achieved'
                        : incentiveTier === 'SILVER'
                        ? '★ Silver Tier Achieved'
                        : incentiveTier === 'BRONZE'
                        ? '★ Bronze Tier Achieved'
                        : 'Base Tier (In Progress)'}
                    </span>
                  </div>
                  <p className="text-xs text-slate-300 mt-0.5">
                    Day-Close Incentive Earnings: <strong className="text-emerald-400 font-black text-sm">₹{incentiveAmount.total}</strong>{' '}
                    <span className="text-[11px] text-slate-400">
                      (Base DA ₹{incentiveAmount.baseDA} + Performance Bonus ₹{incentiveAmount.bonus})
                    </span>
                  </p>
                </div>
              </div>

              <button
                onClick={() => setShowDayCloseModal(true)}
                className="px-3.5 py-2 bg-rose-600 hover:bg-rose-500 text-white rounded-xl text-xs font-extrabold flex items-center justify-center gap-1.5 shadow-xs cursor-pointer transition"
              >
                <Receipt className="w-3.5 h-3.5" />
                <span>Day-Close Beat Slip</span>
              </button>
            </div>

            {/* Turnover Main Progress Gauge */}
            <div className="space-y-1.5 bg-white/5 rounded-xl p-3 border border-white/10">
              <div className="flex items-center justify-between text-xs">
                <span className="text-slate-300 font-semibold">
                  Turnover Pillar Target: ₹{turnoverAchieved.toFixed(0)} / ₹{TURNOVER_TARGET.toLocaleString()}
                </span>
                <span className="font-extrabold text-amber-400">{turnoverProgressPct}%</span>
              </div>
              <div className="w-full bg-slate-800 rounded-full h-2.5 overflow-hidden">
                <div
                  className="bg-gradient-to-r from-amber-500 via-rose-500 to-emerald-400 h-2.5 rounded-full transition-all duration-500"
                  style={{ width: `${turnoverProgressPct}%` }}
                ></div>
              </div>
              <div className="flex justify-between text-[10px] text-slate-400 font-mono pt-0.5">
                <span>₹0</span>
                <span>Bronze: ₹18,750 (75%)</span>
                <span>Silver: ₹22,500 (90%)</span>
                <span>Gold: ₹25,000 (100%)</span>
              </div>
            </div>

            {/* 4 Pillars Grid */}
            <div className="grid grid-cols-2 sm:grid-cols-4 gap-2.5">
              <div className="bg-white/10 backdrop-blur-xs rounded-xl p-3 border border-white/10">
                <span className="text-[10px] text-rose-200 block font-medium">1. Turnover</span>
                <span className="text-base font-black text-white mt-0.5 block">
                  ₹{turnoverAchieved.toFixed(0)}
                </span>
                <span className="text-[10px] text-slate-300">Target ₹25,000</span>
              </div>

              <div className="bg-white/10 backdrop-blur-xs rounded-xl p-3 border border-white/10">
                <span className="text-[10px] text-rose-200 block font-medium">2. Lines Cut (SKUs)</span>
                <span className="text-base font-black text-amber-300 mt-0.5 block">
                  {linesCutAchieved} <span className="text-xs font-normal text-slate-300">/ {LINES_CUT_TARGET}</span>
                </span>
                <span className="text-[10px] text-slate-300">
                  {linesCutAchieved >= LINES_CUT_TARGET ? 'Target Met!' : `${LINES_CUT_TARGET - linesCutAchieved} more`}
                </span>
              </div>

              <div className="bg-white/10 backdrop-blur-xs rounded-xl p-3 border border-white/10">
                <span className="text-[10px] text-rose-200 block font-medium">3. ECO (Productive Shops)</span>
                <span className="text-base font-black text-emerald-300 mt-0.5 block">
                  {ecoAchieved} <span className="text-xs font-normal text-slate-300">/ {ECO_TARGET}</span>
                </span>
                <span className="text-[10px] text-slate-300">
                  {ecoAchieved >= ECO_TARGET ? 'Target Met!' : `${ECO_TARGET - ecoAchieved} more`}
                </span>
              </div>

              <div className="bg-white/10 backdrop-blur-xs rounded-xl p-3 border border-white/10">
                <span className="text-[10px] text-rose-200 block font-medium">4. Focus SKU (Bikaneri)</span>
                <span className="text-base font-black text-rose-300 mt-0.5 block">
                  {focusSkuAchieved} <span className="text-xs font-normal text-slate-300">/ {FOCUS_SKU_TARGET}</span>
                </span>
                <span className="text-[10px] text-slate-300">Units booked</span>
              </div>
            </div>
          </div>

          {/* Live Inventory Availability Banner */}
          <div className="bg-gradient-to-r from-blue-900 to-indigo-950 rounded-2xl p-4 sm:p-5 text-white border border-blue-800/60 shadow-xs space-y-3">
            <div className="flex items-center justify-between">
              <div className="flex items-center gap-2">
                <span className="w-2 h-2 rounded-full bg-emerald-400 animate-pulse"></span>
                <span className="text-xs font-extrabold uppercase tracking-wider text-blue-200">
                  Live Inventory Availability (गोदाम स्टॉक)
                </span>
              </div>
              <button
                onClick={() => handleTabClick('products')}
                className="text-[11px] font-bold text-blue-300 hover:text-white flex items-center gap-1 cursor-pointer"
              >
                <span>View Full Catalog</span>
                <ArrowRight className="w-3.5 h-3.5" />
              </button>
            </div>

            <div className="grid grid-cols-3 gap-2 pt-1">
              <div className="bg-white/10 backdrop-blur-xs rounded-xl p-3 border border-white/10">
                <span className="text-[10px] sm:text-xs text-blue-200 block font-medium">Central Godown</span>
                <span className="text-base sm:text-xl font-black text-white mt-0.5 block">
                  {totalGodownBoxes} <span className="text-xs font-normal text-blue-300">Bxs</span>
                </span>
              </div>

              <div className="bg-white/10 backdrop-blur-xs rounded-xl p-3 border border-white/10">
                <span className="text-[10px] sm:text-xs text-blue-200 block font-medium">Active SKUs</span>
                <span className="text-base sm:text-xl font-black text-amber-300 mt-0.5 block">
                  {products.length} <span className="text-xs font-normal text-blue-300">SKUs</span>
                </span>
              </div>

              <div className="bg-white/10 backdrop-blur-xs rounded-xl p-3 border border-white/10">
                <span className="text-[10px] sm:text-xs text-blue-200 block font-medium">Van Fleet Stock</span>
                <span className="text-base sm:text-xl font-black text-emerald-300 mt-0.5 block">
                  {totalVanBoxes} <span className="text-xs font-normal text-blue-300">Bxs</span>
                </span>
              </div>
            </div>
          </div>

          {/* KPI Summary Cards */}
          <div className="grid grid-cols-3 gap-3">
            <div className="bg-white rounded-xl border border-slate-200 p-3.5 shadow-2xs">
              <span className="text-[11px] text-slate-500 font-medium block">Today's Orders</span>
              <span className="text-lg font-black text-slate-900 mt-0.5 block">
                {orders.length}
              </span>
            </div>

            <div className="bg-white rounded-xl border border-slate-200 p-3.5 shadow-2xs">
              <span className="text-[11px] text-slate-500 font-medium block">Retailers on Beat</span>
              <span className="text-lg font-black text-slate-900 mt-0.5 block">
                {retailers.length} Shops
              </span>
            </div>

            <div className="bg-white rounded-xl border border-slate-200 p-3.5 shadow-2xs">
              <span className="text-[11px] text-slate-500 font-medium block">Total Bookings</span>
              <span className="text-lg font-black text-rose-600 mt-0.5 block">
                ₹{orders.reduce((acc, o) => acc + o.totalAmountRupees, 0).toFixed(0)}
              </span>
            </div>
          </div>

          {/* Quick Action Shortcuts */}
          <div className="grid grid-cols-1 sm:grid-cols-3 gap-3">
            <button
              onClick={() => handleTabClick('new_order')}
              className="p-4 bg-rose-600 hover:bg-rose-700 text-white rounded-2xl shadow-sm transition text-left flex items-center justify-between cursor-pointer"
            >
              <div>
                <span className="text-xs text-rose-200 block font-semibold">Immediate Booking</span>
                <span className="text-sm font-bold block mt-0.5">+ Naya Order Book Karein</span>
              </div>
              <ShoppingCart className="w-5 h-5 text-white/80" />
            </button>

            <button
              onClick={() => handleTabClick('retailers')}
              className="p-4 bg-slate-900 hover:bg-slate-800 text-white rounded-2xl shadow-sm transition text-left flex items-center justify-between cursor-pointer"
            >
              <div>
                <span className="text-xs text-slate-400 block font-semibold">Field Operations</span>
                <span className="text-sm font-bold block mt-0.5">Beat Visits & Geofence</span>
              </div>
              <Store className="w-5 h-5 text-white/80" />
            </button>

            <button
              onClick={() => handleTabClick('returns')}
              className="p-4 bg-amber-600 hover:bg-amber-700 text-white rounded-2xl shadow-sm transition text-left flex items-center justify-between cursor-pointer"
            >
              <div>
                <span className="text-xs text-amber-200 block font-semibold">Expiry & Damaged Claims</span>
                <span className="text-sm font-bold block mt-0.5">Kirana Returns & Khata</span>
              </div>
              <RotateCcw className="w-5 h-5 text-white/80" />
            </button>
          </div>

          {/* Recent Orders List */}
          <div className="bg-white rounded-2xl border border-slate-200 p-4 shadow-xs">
            <h4 className="text-xs font-bold text-slate-900 uppercase tracking-wider mb-3">
              Recent Booked Orders
            </h4>
            <div className="divide-y divide-slate-100">
              {orders.slice(0, 5).map((ord) => (
                <div key={ord.id} className="py-2.5 flex items-center justify-between text-xs">
                  <div>
                    <span className="font-bold text-slate-900 block">{ord.retailerName}</span>
                    <span className="text-[11px] text-slate-400">
                      {ord.orderCode} • {ord.items.length} items
                    </span>
                  </div>
                  <div className="text-right">
                    <span className="font-bold text-rose-700 block">
                      ₹{ord.totalAmountRupees.toFixed(2)}
                    </span>
                    <span className="text-[10px] px-2 py-0.5 rounded-full bg-slate-100 text-slate-600 font-bold">
                      {ord.status}
                    </span>
                  </div>
                </div>
              ))}
            </div>
          </div>
        </div>
      )}

      {/* 2. NEW ORDER BOOKING (NAYA ORDER) */}
      {subTab === 'new_order' && (
        <div className="space-y-4">
          <div className="bg-white rounded-2xl border border-slate-200 p-4 sm:p-5 shadow-xs space-y-4">
            <div>
              <h3 className="text-base font-black text-slate-900">Naya Order Booking (ऑर्डर बुकिंग)</h3>
              <p className="text-xs text-slate-500">
                Live Godown Stock check with Packaging Unit Selection (Box / Strip / Pcs).
              </p>
            </div>

            {/* Step 1: Select Retailer */}
            <div>
              <label className="block text-xs font-bold text-slate-700 mb-1.5">
                Select Retailer / Shop *
              </label>
              <select
                value={selectedRetailerId}
                onChange={(e) => setSelectedRetailerId(e.target.value)}
                className="w-full px-3 py-2.5 text-xs bg-slate-50 border border-slate-200 rounded-xl focus:bg-white focus:outline-none focus:ring-1 focus:ring-rose-500 font-semibold"
              >
                {retailers.map((r) => (
                  <option key={r.id} value={r.id}>
                    {r.name} - Outstanding: ₹{r.outstandingBalanceRupees} ({r.beat})
                  </option>
                ))}
              </select>
            </div>

            {/* Step 2: Line Items with Unit Chips & Live Stock Checks */}
            <div className="space-y-3">
              <label className="block text-xs font-bold text-slate-700">
                Select FMCG Products & Quantities
              </label>
              <div className="grid grid-cols-1 md:grid-cols-2 gap-3 max-h-[500px] overflow-y-auto pr-1">
                {products.map((prod) => {
                  const sel = orderItemsMap[prod.id] || { unit: 'BOX', qty: 0 };
                  const piecePrice = prod.piecePricePaise / 100;
                  let unitPrice = 0;
                  if (sel.unit === 'BOX') unitPrice = piecePrice * prod.boxQty;
                  else if (sel.unit === 'STRIP') unitPrice = piecePrice * prod.stripQty;
                  else unitPrice = piecePrice;

                  return (
                    <div
                      key={prod.id}
                      className={`p-3.5 rounded-xl border transition ${
                        sel.qty > 0
                          ? 'border-rose-300 bg-rose-50/40'
                          : 'border-slate-200 bg-white hover:border-slate-300'
                      }`}
                    >
                      <div className="flex items-start justify-between gap-2">
                        <div>
                          <span className="text-[10px] font-bold text-slate-400">{prod.id}</span>
                          <h4 className="text-xs font-bold text-slate-900">{prod.name}</h4>
                          <span className="text-[11px] text-slate-500">{prod.hindiName}</span>
                        </div>
                        <div className="text-right shrink-0">
                          <span className="text-xs font-extrabold text-rose-700 block">
                            ₹{unitPrice.toFixed(2)}
                          </span>
                          <span className="text-[10px] text-slate-400">
                            Godown: {prod.godownStockBoxes} Bxs
                          </span>
                        </div>
                      </div>

                      {/* Packaging Unit Switcher Chips */}
                      <div className="flex items-center gap-1.5 mt-2.5">
                        <button
                          type="button"
                          onClick={() => handleSetItemUnit(prod.id, 'BOX')}
                          className={`px-2.5 py-1 rounded-lg text-[10px] font-bold transition cursor-pointer ${
                            sel.unit === 'BOX'
                              ? 'bg-rose-600 text-white'
                              : 'bg-slate-100 text-slate-600 hover:bg-slate-200'
                          }`}
                        >
                          Box ({prod.boxQty} Pcs)
                        </button>
                        <button
                          type="button"
                          onClick={() => handleSetItemUnit(prod.id, 'STRIP')}
                          className={`px-2.5 py-1 rounded-lg text-[10px] font-bold transition cursor-pointer ${
                            sel.unit === 'STRIP'
                              ? 'bg-rose-600 text-white'
                              : 'bg-slate-100 text-slate-600 hover:bg-slate-200'
                          }`}
                        >
                          Strip ({prod.stripQty} Pcs)
                        </button>
                        <button
                          type="button"
                          onClick={() => handleSetItemUnit(prod.id, 'PCS')}
                          className={`px-2.5 py-1 rounded-lg text-[10px] font-bold transition cursor-pointer ${
                            sel.unit === 'PCS'
                              ? 'bg-rose-600 text-white'
                              : 'bg-slate-100 text-slate-600 hover:bg-slate-200'
                          }`}
                        >
                          Pcs
                        </button>
                      </div>

                      {/* Quantity Stepper */}
                      <div className="flex items-center justify-between mt-3 pt-2 border-t border-slate-100">
                        <span className="text-xs text-slate-500 font-medium">Quantity:</span>
                        <div className="flex items-center gap-2">
                          <button
                            type="button"
                            onClick={() => handleUpdateItemQty(prod.id, sel.unit, -1)}
                            disabled={sel.qty <= 0}
                            className="w-7 h-7 rounded-lg bg-slate-100 hover:bg-slate-200 disabled:opacity-40 flex items-center justify-center font-bold text-slate-700 cursor-pointer"
                          >
                            <Minus className="w-3.5 h-3.5" />
                          </button>
                          <span className="w-8 text-center text-xs font-black text-slate-900">
                            {sel.qty}
                          </span>
                          <button
                            type="button"
                            onClick={() => handleUpdateItemQty(prod.id, sel.unit, 1)}
                            className="w-7 h-7 rounded-lg bg-rose-600 hover:bg-rose-700 text-white flex items-center justify-center font-bold cursor-pointer"
                          >
                            <Plus className="w-3.5 h-3.5" />
                          </button>
                        </div>
                      </div>
                    </div>
                  );
                })}
              </div>
            </div>

            {/* Step 3: Order Summary & Confirmation Bar */}
            <div className="p-4 bg-slate-50 rounded-xl border border-slate-200 space-y-3">
              <div className="flex items-center justify-between text-xs">
                <span className="text-slate-600">Items Selected:</span>
                <span className="font-bold text-slate-900">{cartItemCount} SKUs</span>
              </div>
              <div className="flex items-center justify-between text-xs">
                <span className="text-slate-600">Delivery Van:</span>
                <span className="font-semibold text-slate-800">RJ-19-GA-1102 (Trip 1)</span>
              </div>
              <div className="flex items-center justify-between text-sm font-extrabold border-t border-slate-200 pt-2">
                <span className="text-slate-900">Grand Total (₹):</span>
                <span className="text-rose-700 text-base">₹{cartTotalAmount.toFixed(2)}</span>
              </div>

              <button
                type="button"
                onClick={handleSubmitOrder}
                disabled={cartItemCount === 0}
                className="w-full py-3 bg-rose-600 hover:bg-rose-700 disabled:bg-slate-300 text-white rounded-xl text-xs font-bold shadow-sm transition flex items-center justify-center gap-2 cursor-pointer"
              >
                <CheckCircle2 className="w-4 h-4" />
                <span>Confirm & Submit Order to Warehouse</span>
              </button>
            </div>
          </div>
        </div>
      )}

      {/* 3. RETAILERS DIRECTORY & GEOFENCE VISITS */}
      {subTab === 'retailers' && (
        <div className="space-y-4">
          <div className="bg-white rounded-2xl border border-slate-200 p-4 sm:p-5 shadow-xs space-y-4">
            <div className="flex flex-col sm:flex-row sm:items-center justify-between gap-3">
              <div>
                <h3 className="text-base font-black text-slate-900">
                  Retailer Beat, Geofence Visits & Khata 360
                </h3>
                <p className="text-xs text-slate-500">
                  Real-time distance radius check (150m geofence), off-site visit authorization, and Khata profile.
                </p>
              </div>

              <div className="flex items-center gap-2">
                <button
                  onClick={() => setShowAddRetailerModal(true)}
                  className="px-3 py-1.5 bg-rose-600 hover:bg-rose-700 text-white rounded-xl text-xs font-bold flex items-center gap-1 cursor-pointer"
                >
                  <Plus className="w-4 h-4" />
                  <span>+ Add Shop</span>
                </button>
              </div>
            </div>

            {/* Rep GPS Indicator Bar */}
            <div className="p-3 bg-slate-50 rounded-xl border border-slate-200 flex flex-col sm:flex-row sm:items-center justify-between gap-2 text-xs">
              <div className="flex items-center gap-2 text-slate-700">
                <Navigation className="w-4 h-4 text-rose-600 animate-pulse" />
                <span>
                  Sales Rep Live Coordinates:{' '}
                  <strong className="font-mono text-slate-900">
                    {repLocation.lat.toFixed(4)}, {repLocation.lng.toFixed(4)}
                  </strong>{' '}
                  (Jodhpur Mandore Beat)
                </span>
              </div>
              <button
                onClick={() => {
                  if (typeof window !== 'undefined' && 'geolocation' in navigator) {
                    navigator.geolocation.getCurrentPosition((pos) => {
                      setRepLocation({ lat: pos.coords.latitude, lng: pos.coords.longitude });
                      alert('Updated sales rep position from browser GPS!');
                    });
                  }
                }}
                className="text-[11px] text-rose-600 font-bold hover:underline cursor-pointer"
              >
                Refresh My GPS
              </button>
            </div>

            {/* Retailer Cards */}
            <div className="grid grid-cols-1 md:grid-cols-2 gap-3">
              {retailers.map((ret) => {
                const lat = ret.latitude ?? 26.2804;
                const lng = ret.longitude ?? 73.0205;
                const distanceM = calculateHaversineDistanceMeters(repLocation.lat, repLocation.lng, lat, lng);
                const inGeofence = distanceM <= 150;
                const isCurrentlyVisited = activeVisit?.retailer.id === ret.id;

                return (
                  <div
                    key={ret.id}
                    className={`border rounded-xl p-4 bg-white transition space-y-3 shadow-2xs ${
                      isCurrentlyVisited
                        ? 'border-emerald-500 ring-2 ring-emerald-100'
                        : 'border-slate-200 hover:border-slate-300'
                    }`}
                  >
                    <div className="flex items-start justify-between">
                      <div>
                        <div className="flex items-center gap-1.5 flex-wrap">
                          <span className="text-[10px] font-bold px-2 py-0.5 rounded bg-slate-100 text-slate-600">
                            {ret.beat}
                          </span>
                          {/* Geofence Status Badge */}
                          <span
                            className={`text-[10px] font-extrabold px-2 py-0.5 rounded-full flex items-center gap-1 ${
                              inGeofence
                                ? 'bg-emerald-100 text-emerald-800'
                                : 'bg-amber-100 text-amber-800'
                            }`}
                          >
                            <MapPin className="w-3 h-3" />
                            <span>
                              {inGeofence
                                ? `In Geofence (${distanceM}m)`
                                : `Out of Geofence (${distanceM > 1000 ? (distanceM / 1000).toFixed(1) + 'km' : distanceM + 'm'})`}
                            </span>
                          </span>
                        </div>
                        <h4 className="text-sm font-bold text-slate-900 mt-1">{ret.name}</h4>
                        <p className="text-xs text-slate-600 font-medium">{ret.ownerName}</p>
                      </div>

                      <div className="text-right">
                        <span className="text-[10px] text-slate-400 block">Khata Outstanding</span>
                        <span className="text-sm font-black text-rose-600">
                          ₹{ret.outstandingBalanceRupees.toFixed(2)}
                        </span>
                        <span className="text-[10px] text-slate-400 block">
                          Limit: ₹{ret.creditLimitRupees.toFixed(0)}
                        </span>
                      </div>
                    </div>

                    <div className="text-[11px] text-slate-500 space-y-1">
                      <p className="flex items-center gap-1.5">
                        <Phone className="w-3.5 h-3.5 text-slate-400" />
                        <span>{ret.phone}</span>
                      </p>
                      <p className="flex items-center gap-1.5">
                        <MapPin className="w-3.5 h-3.5 text-slate-400" />
                        <span>{ret.address}</span>
                      </p>
                    </div>

                    {/* Action Buttons: Punch In, Book Order, Khata 360 */}
                    <div className="grid grid-cols-3 gap-2 pt-2 border-t border-slate-100">
                      <button
                        type="button"
                        onClick={() => {
                          if (isCurrentlyVisited) {
                            handleOpenCheckout();
                          } else {
                            handleInitiatePunchIn(ret);
                          }
                        }}
                        className={`py-2 rounded-xl text-xs font-bold transition flex items-center justify-center gap-1 cursor-pointer ${
                          isCurrentlyVisited
                            ? 'bg-rose-100 hover:bg-rose-200 text-rose-800'
                            : inGeofence
                            ? 'bg-emerald-600 hover:bg-emerald-700 text-white'
                            : 'bg-amber-600 hover:bg-amber-700 text-white'
                        }`}
                      >
                        <Clock className="w-3.5 h-3.5" />
                        <span>{isCurrentlyVisited ? 'End Visit' : 'Punch In'}</span>
                      </button>

                      <button
                        type="button"
                        onClick={() => {
                          setSelectedRetailerId(ret.id);
                          handleTabClick('new_order');
                        }}
                        className="py-2 bg-slate-900 hover:bg-slate-800 text-white rounded-xl text-xs font-bold flex items-center justify-center gap-1 cursor-pointer"
                      >
                        <ShoppingCart className="w-3.5 h-3.5" />
                        <span>Book</span>
                      </button>

                      <button
                        type="button"
                        onClick={() => handleOpenKhata(ret)}
                        className="py-2 bg-rose-50 hover:bg-rose-100 text-rose-700 border border-rose-200 rounded-xl text-xs font-bold flex items-center justify-center gap-1 cursor-pointer"
                      >
                        <Receipt className="w-3.5 h-3.5" />
                        <span>Khata 360</span>
                      </button>
                    </div>
                  </div>
                );
              })}
            </div>
          </div>
        </div>
      )}

      {/* 4. RETURNS & KHATA OVERVIEW TAB */}
      {subTab === 'returns' && (
        <div className="space-y-4">
          <div className="bg-white rounded-2xl border border-slate-200 p-4 sm:p-5 shadow-xs space-y-4">
            <div className="flex flex-col sm:flex-row sm:items-center justify-between gap-3">
              <div>
                <h3 className="text-base font-black text-slate-900">
                  Kirana Returns, Expiry Claims & Tax Credit Notes
                </h3>
                <p className="text-xs text-slate-500">
                  Manage line-level expiry/damage claims, GST credit note vouchers (#CN-2026-XXXX), and 58mm thermal receipts.
                </p>
              </div>

              <button
                onClick={() => {
                  if (retailers.length > 0) {
                    handleOpenKhata(retailers[0], 'returns');
                  }
                }}
                className="px-3.5 py-2 bg-rose-600 hover:bg-rose-700 text-white rounded-xl text-xs font-bold flex items-center gap-1.5 cursor-pointer shadow-xs"
              >
                <Plus className="w-4 h-4" />
                <span>+ File New Return Claim</span>
              </button>
            </div>

            {/* Claims Table / Cards */}
            <div className="divide-y divide-slate-100 border border-slate-200 rounded-xl overflow-hidden bg-white">
              {salesReturns.map((claim) => (
                <div key={claim.id} className="p-4 flex flex-col sm:flex-row sm:items-center justify-between gap-3 text-xs">
                  <div>
                    <div className="flex items-center gap-2">
                      <span className="font-mono font-bold text-rose-700 bg-rose-50 px-2 py-0.5 rounded">
                        {claim.creditNoteNumber}
                      </span>
                      <span className="font-bold text-slate-900 text-sm">{claim.retailerName}</span>
                      <span className="px-2 py-0.5 rounded-full text-[10px] font-extrabold bg-emerald-100 text-emerald-800">
                        {claim.status}
                      </span>
                    </div>
                    <p className="text-slate-500 mt-1">
                      {claim.items.map((i) => `${i.productName} (${i.quantity} ${i.unit} - ${i.reason})`).join(', ')}
                    </p>
                    <span className="text-[11px] text-slate-400 mt-0.5 block">{claim.createdAt}</span>
                  </div>

                  <div className="flex items-center gap-4 justify-between sm:justify-end">
                    <div className="text-right">
                      <span className="text-slate-400 text-[10px] block">Credit Value (Incl. GST)</span>
                      <span className="text-sm font-black text-rose-700">
                        ₹{claim.totalCreditRupees.toFixed(2)}
                      </span>
                    </div>

                    <button
                      onClick={() => setThermalCreditNotePreview(claim)}
                      className="px-3 py-1.5 bg-slate-100 hover:bg-slate-200 text-slate-800 rounded-lg text-xs font-bold flex items-center gap-1 cursor-pointer"
                    >
                      <Printer className="w-3.5 h-3.5" />
                      <span>58mm Slip</span>
                    </button>
                  </div>
                </div>
              ))}
            </div>
          </div>
        </div>
      )}

      {/* 5. PRODUCTS CATALOG */}
      {subTab === 'products' && (
        <div className="space-y-4">
          <div className="bg-white rounded-2xl border border-slate-200 p-4 sm:p-5 shadow-xs">
            <div className="flex flex-col sm:flex-row sm:items-center justify-between gap-3 mb-4">
              <div>
                <h3 className="text-base font-black text-slate-900">
                  Products & Stock Availability
                </h3>
                <p className="text-xs text-slate-500">
                  Available quantities in Central Godown and assigned delivery vans.
                </p>
              </div>

              <div className="relative min-w-[200px]">
                <Search className="w-4 h-4 absolute left-3 top-2.5 text-slate-400" />
                <input
                  type="text"
                  placeholder="Search products..."
                  value={searchQuery}
                  onChange={(e) => setSearchQuery(e.target.value)}
                  className="w-full pl-9 pr-3 py-1.5 text-xs bg-slate-50 border border-slate-200 rounded-xl"
                />
              </div>
            </div>

            <div className="grid grid-cols-1 md:grid-cols-2 lg:grid-cols-3 gap-3">
              {products
                .filter((p) => p.name.toLowerCase().includes(searchQuery.toLowerCase()))
                .map((p) => {
                  const piecePrice = p.piecePricePaise / 100;
                  const boxPrice = piecePrice * p.boxQty;
                  const stripPrice = piecePrice * p.stripQty;

                  return (
                    <div
                      key={p.id}
                      className="border border-slate-200 rounded-xl p-4 bg-white hover:border-slate-300 transition space-y-2.5 shadow-2xs"
                    >
                      <div className="flex items-start justify-between">
                        <div>
                          <span className="text-[10px] font-extrabold text-blue-700 bg-blue-50 px-1.5 py-0.5 rounded">
                            {p.id}
                          </span>
                          <h4 className="text-xs font-bold text-slate-900 mt-0.5">{p.name}</h4>
                          <span className="text-[11px] text-slate-500">{p.hindiName}</span>
                        </div>

                        <div className="text-right">
                          <span className="text-[10px] font-extrabold px-2 py-0.5 rounded bg-blue-100 text-blue-800 block">
                            Godown: {p.godownStockBoxes} Bxs
                          </span>
                          <span className="text-[10px] text-slate-400 mt-0.5 block">
                            Van: {p.carStockBoxes} Bxs
                          </span>
                        </div>
                      </div>

                      <div className="bg-slate-50 rounded-lg p-2 text-[11px] grid grid-cols-3 gap-1 border border-slate-100">
                        <div>
                          <span className="text-slate-400 block">Box</span>
                          <span className="font-bold text-slate-800">₹{boxPrice.toFixed(0)}</span>
                        </div>
                        <div>
                          <span className="text-slate-400 block">Strip</span>
                          <span className="font-bold text-slate-800">₹{stripPrice.toFixed(0)}</span>
                        </div>
                        <div>
                          <span className="text-slate-400 block">Piece</span>
                          <span className="font-bold text-emerald-700">₹{piecePrice.toFixed(2)}</span>
                        </div>
                      </div>

                      <button
                        type="button"
                        onClick={() => {
                          setOrderItemsMap((prev) => ({
                            ...prev,
                            [p.id]: { unit: 'BOX', qty: (prev[p.id]?.qty || 0) + 1 },
                          }));
                          handleTabClick('new_order');
                        }}
                        className="w-full py-1.5 bg-rose-50 hover:bg-rose-100 text-rose-700 text-xs font-bold rounded-lg transition text-center cursor-pointer"
                      >
                        + Add to Order
                      </button>
                    </div>
                  );
                })}
            </div>
          </div>
        </div>
      )}

      {/* 6. BEAT & SHOP GPS MAP */}
      {subTab === 'map' && (
        <div className="space-y-4">
          {/* Active Store Visit in Progress Alert */}
          {activeVisit && (
            <div className="bg-gradient-to-r from-emerald-900 to-teal-950 rounded-2xl p-4 text-white border border-emerald-800 shadow-sm flex flex-col sm:flex-row sm:items-center justify-between gap-3 animate-in fade-in">
              <div className="flex items-center gap-3">
                <div className="w-10 h-10 rounded-xl bg-emerald-500/20 text-emerald-300 flex items-center justify-center shrink-0 border border-emerald-400/30">
                  <span className="w-2.5 h-2.5 rounded-full bg-emerald-400 animate-ping"></span>
                </div>
                <div>
                  <div className="flex items-center gap-2">
                    <span className="text-[10px] font-extrabold uppercase tracking-wide bg-emerald-500/30 text-emerald-200 px-2 py-0.5 rounded-full">
                      Store Visit Active
                    </span>
                    <span className="text-xs font-mono text-emerald-300">
                      {Math.floor(visitDurationSeconds / 60)}m {visitDurationSeconds % 60}s
                    </span>
                  </div>
                  <h4 className="text-sm font-black text-white mt-0.5">{activeVisit.retailer.name}</h4>
                  <p className="text-xs text-emerald-200/80">
                    {activeVisit.inGeofence ? '✓ Geofence Verified (<150m)' : `Offsite: ${activeVisit.offsiteReason}`} • {activeVisit.ordersBookedCount} Order(s) Booked
                  </p>
                </div>
              </div>

              <div className="flex items-center gap-2 shrink-0">
                <button
                  type="button"
                  onClick={() => {
                    setSelectedRetailerId(activeVisit.retailer.id);
                    handleTabClick('new_order');
                  }}
                  className="px-3.5 py-1.5 bg-emerald-500 hover:bg-emerald-600 text-white rounded-xl text-xs font-bold flex items-center gap-1.5 cursor-pointer shadow-xs transition"
                >
                  <ShoppingCart className="w-3.5 h-3.5" />
                  <span>Book Order</span>
                </button>
                <button
                  type="button"
                  onClick={() => setShowCheckoutModal(true)}
                  className="px-3.5 py-1.5 bg-rose-600 hover:bg-rose-700 text-white rounded-xl text-xs font-bold flex items-center gap-1.5 cursor-pointer shadow-xs transition"
                >
                  <CheckCircle2 className="w-3.5 h-3.5" />
                  <span>Punch Out</span>
                </button>
              </div>
            </div>
          )}

          {/* Map Controls Header */}
          <div className="bg-white rounded-2xl border border-slate-200 p-4 sm:p-5 shadow-xs space-y-3">
            <div className="flex flex-col sm:flex-row sm:items-center justify-between gap-3">
              <div>
                <div className="flex items-center gap-2">
                  <h3 className="text-base font-black text-slate-900">Beat & Shop GPS Territory Map</h3>
                  <span className="px-2 py-0.5 rounded-full bg-rose-100 text-rose-700 text-[10px] font-extrabold uppercase">
                    Field SFA
                  </span>
                </div>
                <p className="text-xs text-slate-500 mt-0.5">
                  Live geofence verification, one-click shop punch-in, order booking & Khata 360.
                </p>
              </div>

              {/* Live GPS Coordinates pill */}
              <div className="flex items-center gap-2 text-xs bg-slate-50 px-3 py-1.5 rounded-xl border border-slate-200 text-slate-700 shrink-0">
                <MapPin className="w-4 h-4 text-rose-600 shrink-0 animate-bounce" />
                <span className="font-mono text-[11px]">
                  Rep GPS: <strong>{repLocation.lat.toFixed(4)}, {repLocation.lng.toFixed(4)}</strong> (Jodhpur Hub)
                </span>
                <span className="w-2 h-2 rounded-full bg-emerald-500"></span>
              </div>
            </div>

            {/* Beat Filter Pills */}
            <div className="flex items-center gap-1.5 overflow-x-auto scrollbar-none pt-1 border-t border-slate-100">
              <span className="text-xs font-bold text-slate-400 mr-1 shrink-0">Filter Beat:</span>
              {[
                { id: 'ALL', label: 'All Beats' },
                { id: 'Mandore', label: 'Mandore Beat' },
                { id: 'Paota', label: 'Paota Beat' },
                { id: 'Sojati Gate', label: 'Sojati Gate' },
                { id: 'Ratanada', label: 'Ratanada' },
              ].map((beat) => {
                const isSelected = selectedBeatFilter === beat.id;
                const count =
                  beat.id === 'ALL'
                    ? retailers.length
                    : retailers.filter((r) => r.beat.toLowerCase().includes(beat.id.toLowerCase())).length;

                return (
                  <button
                    key={beat.id}
                    onClick={() => setSelectedBeatFilter(beat.id)}
                    className={`py-1.5 px-3 rounded-xl text-xs font-bold shrink-0 transition flex items-center gap-1.5 cursor-pointer ${
                      isSelected
                        ? 'bg-rose-600 text-white shadow-xs'
                        : 'bg-slate-100 text-slate-600 hover:bg-slate-200'
                    }`}
                  >
                    <span>{beat.label}</span>
                    <span
                      className={`text-[10px] px-1.5 py-0.2 rounded-full font-extrabold ${
                        isSelected ? 'bg-white text-rose-700' : 'bg-slate-200 text-slate-700'
                      }`}
                    >
                      {count}
                    </span>
                  </button>
                );
              })}
            </div>

            {/* Embedded Live Leaflet Map */}
            <div className="pt-2">
              <RouteFlowWebMap
                retailers={filteredMapRetailers}
                orders={webMapOrders}
                height="480px"
                onSelectRetailer={(ret) => {
                  const r = retailers.find((x) => x.id === ret.id) || retailers[0];
                  handleInitiatePunchIn(r);
                }}
                onBookOrder={(ret) => {
                  const r = retailers.find((x) => x.id === ret.id) || retailers[0];
                  handleInitiatePunchIn(r);
                  setSelectedRetailerId(ret.id);
                  handleTabClick('new_order');
                }}
                onView360={(retId) => {
                  const r = retailers.find((x) => x.id === retId) || retailers[0];
                  handleOpenKhata(r);
                }}
              />
            </div>
          </div>

          {/* Beat Retailers Distance & Quick Actions Directory */}
          <div className="bg-white rounded-2xl border border-slate-200 p-4 sm:p-5 shadow-xs space-y-3">
            <div className="flex items-center justify-between">
              <div>
                <h4 className="text-xs font-bold text-slate-900 uppercase tracking-wider">
                  Shops on {selectedBeatFilter === 'ALL' ? 'Current Route' : selectedBeatFilter} ({filteredMapRetailers.length})
                </h4>
                <p className="text-[11px] text-slate-400">
                  Standard FMCG geofence threshold: 150m. Punch in to log store visit time.
                </p>
              </div>
              <span className="text-xs text-rose-600 font-bold">Live Geofence Active</span>
            </div>

            <div className="grid grid-cols-1 md:grid-cols-2 gap-3">
              {retailers
                .filter((r) => {
                  if (selectedBeatFilter === 'ALL') return true;
                  return r.beat.toLowerCase().includes(selectedBeatFilter.toLowerCase());
                })
                .map((r) => {
                  const lat = r.latitude ?? 26.2804;
                  const lng = r.longitude ?? 73.0205;
                  const dist = calculateHaversineDistanceMeters(repLocation.lat, repLocation.lng, lat, lng);
                  const isNear = dist <= 150;
                  const isCurrentActive = activeVisit?.retailer.id === r.id;

                  return (
                    <div
                      key={r.id}
                      className={`border rounded-xl p-3.5 space-y-2.5 transition ${
                        isCurrentActive
                          ? 'bg-emerald-50/50 border-emerald-300 ring-2 ring-emerald-400/20'
                          : 'bg-white border-slate-200 hover:border-slate-300'
                      }`}
                    >
                      <div className="flex items-start justify-between">
                        <div>
                          <div className="flex items-center gap-1.5">
                            <h5 className="text-xs font-bold text-slate-900">{r.name}</h5>
                            {isCurrentActive && (
                              <span className="px-1.5 py-0.2 rounded-full text-[9px] font-extrabold bg-emerald-100 text-emerald-800">
                                ACTIVE
                              </span>
                            )}
                          </div>
                          <p className="text-[11px] text-slate-500 flex items-center gap-1 mt-0.5">
                            <MapPin className="w-3 h-3 text-slate-400 shrink-0" />
                            <span>{r.address}</span>
                          </p>
                          <span className="text-[10px] text-slate-400 font-semibold">
                            Beat: {r.beat} • Owner: {r.ownerName}
                          </span>
                        </div>

                        <div className="text-right shrink-0">
                          <span
                            className={`inline-flex items-center gap-1 px-2 py-0.5 rounded-full text-[10px] font-extrabold ${
                              isNear ? 'bg-emerald-100 text-emerald-800' : 'bg-amber-100 text-amber-800'
                            }`}
                          >
                            {isNear ? '✓ <150m (Inside)' : `${dist > 1000 ? (dist / 1000).toFixed(1) + ' km' : dist + 'm'}`}
                          </span>
                          <span className="block text-[11px] font-mono text-slate-500 mt-1">
                            Khata: <strong>₹{r.outstandingBalanceRupees.toLocaleString('en-IN')}</strong>
                          </span>
                        </div>
                      </div>

                      {/* Action Buttons: Punch In, Book Order, Khata 360, Navigate */}
                      <div className="flex items-center gap-1.5 pt-2 border-t border-slate-100 flex-wrap">
                        {isCurrentActive ? (
                          <button
                            type="button"
                            onClick={() => setShowCheckoutModal(true)}
                            className="flex-1 py-1.5 px-2.5 bg-rose-600 hover:bg-rose-700 text-white rounded-lg text-xs font-bold flex items-center justify-center gap-1 cursor-pointer transition"
                          >
                            <CheckCircle2 className="w-3.5 h-3.5" />
                            <span>Punch Out</span>
                          </button>
                        ) : (
                          <button
                            type="button"
                            onClick={() => handleInitiatePunchIn(r)}
                            className={`flex-1 py-1.5 px-2.5 rounded-lg text-xs font-bold flex items-center justify-center gap-1 cursor-pointer transition ${
                              isNear
                                ? 'bg-emerald-600 hover:bg-emerald-700 text-white'
                                : 'bg-amber-50 hover:bg-amber-100 text-amber-900 border border-amber-200'
                            }`}
                          >
                            <Check className="w-3.5 h-3.5" />
                            <span>{isNear ? 'Punch In' : 'Off-Site Visit'}</span>
                          </button>
                        )}

                        <button
                          type="button"
                          onClick={() => {
                            if (!isCurrentActive) handleInitiatePunchIn(r);
                            setSelectedRetailerId(r.id);
                            handleTabClick('new_order');
                          }}
                          className="flex-1 py-1.5 px-2.5 bg-rose-50 hover:bg-rose-100 text-rose-700 rounded-lg text-xs font-bold flex items-center justify-center gap-1 cursor-pointer transition border border-rose-200"
                        >
                          <ShoppingCart className="w-3.5 h-3.5" />
                          <span>Book Order</span>
                        </button>

                        <button
                          type="button"
                          onClick={() => handleOpenKhata(r)}
                          className="py-1.5 px-2 bg-slate-100 hover:bg-slate-200 text-slate-700 rounded-lg text-xs font-bold flex items-center justify-center gap-1 cursor-pointer transition"
                        >
                          <span>360°</span>
                        </button>

                        <button
                          type="button"
                          onClick={() => {
                            const url = `https://www.google.com/maps/dir/?api=1&destination=${lat},${lng}`;
                            if (typeof window !== 'undefined') window.open(url, '_blank');
                          }}
                          className="py-1.5 px-2 bg-slate-100 hover:bg-slate-200 text-slate-600 rounded-lg text-xs font-bold flex items-center justify-center cursor-pointer transition"
                          title="Navigate via Google Maps"
                        >
                          <Navigation className="w-3.5 h-3.5 text-blue-600" />
                        </button>
                      </div>
                    </div>
                  );
                })}
            </div>
          </div>
        </div>
      )}

      {/* ========================================== */}
      {/* MODAL 1: OFF-SITE VISIT AUTHORIZATION      */}
      {/* ========================================== */}
      {pendingOffsiteRetailer && (
        <div className="fixed inset-0 z-50 bg-black/60 backdrop-blur-xs flex items-center justify-center p-4">
          <div className="bg-white rounded-2xl max-w-md w-full p-5 shadow-xl border border-slate-200 space-y-4">
            <div className="flex items-center gap-3">
              <div className="w-10 h-10 rounded-xl bg-amber-100 text-amber-700 flex items-center justify-center shrink-0">
                <AlertTriangle className="w-5 h-5" />
              </div>
              <div>
                <h3 className="text-sm font-black text-slate-900">
                  Out-of-Geofence Authorization Required
                </h3>
                <p className="text-xs text-slate-500">
                  You are {pendingOffsiteRetailer.distanceMeters > 1000 ? (pendingOffsiteRetailer.distanceMeters / 1000).toFixed(1) + ' km' : pendingOffsiteRetailer.distanceMeters + 'm'} away from {pendingOffsiteRetailer.retailer.name}.
                </p>
              </div>
            </div>

            <div className="space-y-2">
              <label className="text-xs font-bold text-slate-700 block">
                Select FMCG Field Authorization Reason:
              </label>
              <div className="space-y-2 text-xs">
                {[
                  { id: 'PHONE_ORDER', label: 'Phone Order / WhatsApp Booking (फोन/व्हाट्सएप ऑर्डर)' },
                  { id: 'MET_AT_GODOWN', label: 'Met Owner at Godown / Mandi (गोदाम/मंडी में मिले)' },
                  { id: 'WEAK_GPS', label: 'Weak GPS / Dense Market Alley (जीपीएस कमजोर / संकरी गली)' },
                  { id: 'MANAGER_APPROVED', label: 'Manager Pre-Approved Off-Site (मैनेजर पूर्व-स्वीकृत)' },
                ].map((reason) => (
                  <label
                    key={reason.id}
                    className={`flex items-center gap-2 p-2.5 rounded-xl border cursor-pointer transition ${
                      selectedOffsiteReason === reason.id
                        ? 'border-amber-500 bg-amber-50/50 font-bold text-amber-950'
                        : 'border-slate-200 hover:bg-slate-50 text-slate-700'
                    }`}
                  >
                    <input
                      type="radio"
                      name="offsiteReason"
                      checked={selectedOffsiteReason === reason.id}
                      onChange={() => setSelectedOffsiteReason(reason.id as VisitOffsiteReason)}
                      className="text-amber-600 focus:ring-amber-500"
                    />
                    <span>{reason.label}</span>
                  </label>
                ))}
              </div>
            </div>

            <div className="flex items-center justify-end gap-2 pt-2 border-t border-slate-100">
              <button
                type="button"
                onClick={() => setPendingOffsiteRetailer(null)}
                className="px-4 py-2 text-slate-600 font-bold text-xs"
              >
                Cancel
              </button>
              <button
                type="button"
                onClick={handleConfirmOffsitePunchIn}
                className="px-5 py-2 bg-amber-600 hover:bg-amber-700 text-white rounded-xl font-bold text-xs shadow-xs"
              >
                Authorize & Punch In
              </button>
            </div>
          </div>
        </div>
      )}

      {/* ========================================== */}
      {/* MODAL 2: CHECK-OUT WITH NO-ORDER REASONS   */}
      {/* ========================================== */}
      {showCheckoutModal && activeVisit && (
        <div className="fixed inset-0 z-50 bg-black/60 backdrop-blur-xs flex items-center justify-center p-4">
          <div className="bg-white rounded-2xl max-w-md w-full p-5 shadow-xl border border-slate-200 space-y-4">
            <div className="flex items-center justify-between">
              <div>
                <h3 className="text-sm font-black text-slate-900">
                  Check Out: {activeVisit.retailer.name}
                </h3>
                <p className="text-xs text-slate-500">
                  Visit Duration: {Math.floor(visitDurationSeconds / 60)}m {visitDurationSeconds % 60}s
                </p>
              </div>
              <button
                onClick={() => setShowCheckoutModal(false)}
                className="text-slate-400 hover:text-slate-600 p-1 cursor-pointer font-bold"
              >
                ✕
              </button>
            </div>

            {activeVisit.ordersBookedCount > 0 ? (
              <div className="p-3 bg-emerald-50 border border-emerald-200 rounded-xl text-emerald-800 text-xs font-semibold flex items-center gap-2">
                <CheckCircle2 className="w-4 h-4 text-emerald-600 shrink-0" />
                <span>
                  Productive Visit! {activeVisit.ordersBookedCount} order(s) booked successfully.
                </span>
              </div>
            ) : (
              <div className="space-y-3">
                <div className="p-3 bg-rose-50 border border-rose-200 rounded-xl text-rose-800 text-xs font-semibold flex items-center gap-2">
                  <AlertCircle className="w-4 h-4 text-rose-600 shrink-0" />
                  <span>No order booked during this visit. Please specify FMCG reason:</span>
                </div>

                <div className="space-y-1.5 text-xs">
                  {[
                    { id: 'STOCK_SUFFICIENT', label: 'Stock Sufficient (स्टॉक पर्याप्त है)' },
                    { id: 'OWNER_ABSENT', label: 'Owner Absent / Counter Closed (मालिक उपलब्ध नहीं)' },
                    { id: 'PAYMENT_DUE', label: 'Previous Payment Dispute / Overdue Khata (बकाया विवाद)' },
                    { id: 'MARGIN_DISPUTE', label: 'Margin / Scheme Dispute (मार्जिन/स्कीम असंतोष)' },
                    { id: 'SHOP_CLOSED', label: 'Shop Closed / Weekly Holiday (दुकान बंद)' },
                    { id: 'COMPETITOR_CHEAPER', label: 'Competitor Cheaper Rate (प्रतिस्पर्धी का माल लिया)' },
                  ].map((r) => (
                    <label
                      key={r.id}
                      className={`flex items-center gap-2 p-2 rounded-xl border cursor-pointer transition ${
                        selectedNoOrderReason === r.id
                          ? 'border-rose-500 bg-rose-50/50 font-bold text-rose-950'
                          : 'border-slate-200 hover:bg-slate-50 text-slate-700'
                      }`}
                    >
                      <input
                        type="radio"
                        name="noOrderReason"
                        checked={selectedNoOrderReason === r.id}
                        onChange={() => setSelectedNoOrderReason(r.id as NoOrderReason)}
                        className="text-rose-600 focus:ring-rose-500"
                      />
                      <span>{r.label}</span>
                    </label>
                  ))}
                </div>

                <div>
                  <label className="text-[11px] font-bold text-slate-700 block mb-1">
                    Remark / Field Note (Optional)
                  </label>
                  <input
                    type="text"
                    value={noOrderNotes}
                    onChange={(e) => setNoOrderNotes(e.target.value)}
                    placeholder="e.g. Will order next Tuesday after clearing ₹4k"
                    className="w-full px-3 py-1.5 text-xs bg-slate-50 border border-slate-200 rounded-xl"
                  />
                </div>
              </div>
            )}

            <div className="flex items-center justify-end gap-2 pt-2 border-t border-slate-100">
              <button
                type="button"
                onClick={() => setShowCheckoutModal(false)}
                className="px-4 py-2 text-slate-600 font-bold text-xs"
              >
                Keep Active
              </button>
              <button
                type="button"
                onClick={handleConfirmCheckout}
                className="px-5 py-2 bg-rose-600 hover:bg-rose-700 text-white rounded-xl font-bold text-xs shadow-xs"
              >
                Complete & End Visit
              </button>
            </div>
          </div>
        </div>
      )}

      {/* ========================================== */}
      {/* MODAL 3: KIRANA 360 KHATA & PAYMENT DRAWER */}
      {/* ========================================== */}
      {selectedKhataRetailer && (
        <div className="fixed inset-0 z-50 bg-black/60 backdrop-blur-xs flex items-center justify-center p-3 sm:p-4">
          <div className="bg-white rounded-3xl max-w-2xl w-full max-h-[92vh] overflow-y-auto shadow-2xl border border-slate-200 flex flex-col">
            {/* Header */}
            <div className="p-4 sm:p-5 border-b border-slate-200 bg-slate-50/80 sticky top-0 backdrop-blur-xs z-10 flex items-start justify-between">
              <div>
                <span className="text-[10px] font-extrabold px-2 py-0.5 rounded bg-rose-100 text-rose-800">
                  {selectedKhataRetailer.beat}
                </span>
                <h3 className="text-base font-black text-slate-900 mt-1">
                  {selectedKhataRetailer.name}
                </h3>
                <p className="text-xs text-slate-500">
                  Owner: <strong>{selectedKhataRetailer.ownerName}</strong> • {selectedKhataRetailer.phone}
                </p>
              </div>

              <div className="flex items-center gap-1.5">
                <button
                  type="button"
                  onClick={() => handleSendWhatsAppStatement(selectedKhataRetailer)}
                  className="px-3 py-1.5 bg-emerald-600 hover:bg-emerald-700 text-white rounded-xl text-xs font-bold flex items-center gap-1 cursor-pointer shadow-xs"
                >
                  <Share2 className="w-3.5 h-3.5" />
                  <span>WhatsApp Statement</span>
                </button>
                <button
                  type="button"
                  onClick={() => setSelectedKhataRetailer(null)}
                  className="p-1.5 text-slate-400 hover:text-slate-600 rounded-lg cursor-pointer"
                >
                  <X className="w-5 h-5" />
                </button>
              </div>
            </div>

            {/* Khata Balance Overview Bar */}
            <div className="p-4 bg-gradient-to-r from-slate-900 to-indigo-950 text-white grid grid-cols-3 gap-2">
              <div>
                <span className="text-[10px] text-slate-400 block font-medium">Khata Outstanding</span>
                <span className="text-base sm:text-lg font-black text-rose-400">
                  ₹{selectedKhataRetailer.outstandingBalanceRupees.toFixed(2)}
                </span>
              </div>
              <div>
                <span className="text-[10px] text-slate-400 block font-medium">Credit Limit</span>
                <span className="text-base sm:text-lg font-black text-white">
                  ₹{selectedKhataRetailer.creditLimitRupees.toFixed(0)}
                </span>
              </div>
              <div>
                <span className="text-[10px] text-slate-400 block font-medium">Available Credit</span>
                <span className="text-base sm:text-lg font-black text-emerald-400">
                  ₹{Math.max(0, selectedKhataRetailer.creditLimitRupees - selectedKhataRetailer.outstandingBalanceRupees).toFixed(0)}
                </span>
              </div>
            </div>

            {/* Inner Tabs: Collect Payment | Ledger | Returns & Claims | GPS Pin */}
            <div className="flex items-center border-b border-slate-200 px-4 bg-slate-50 text-xs font-bold">
              <button
                onClick={() => setKhataTab('collect')}
                className={`py-3 px-3 border-b-2 cursor-pointer transition ${
                  khataTab === 'collect'
                    ? 'border-rose-600 text-rose-600 font-black'
                    : 'border-transparent text-slate-500 hover:text-slate-800'
                }`}
              >
                Collect Payment
              </button>
              <button
                onClick={() => setKhataTab('ledger')}
                className={`py-3 px-3 border-b-2 cursor-pointer transition ${
                  khataTab === 'ledger'
                    ? 'border-rose-600 text-rose-600 font-black'
                    : 'border-transparent text-slate-500 hover:text-slate-800'
                }`}
              >
                Khata Ledger History
              </button>
              <button
                onClick={() => setKhataTab('returns')}
                className={`py-3 px-3 border-b-2 cursor-pointer transition ${
                  khataTab === 'returns'
                    ? 'border-rose-600 text-rose-600 font-black'
                    : 'border-transparent text-slate-500 hover:text-slate-800'
                }`}
              >
                Returns & Claims ({salesReturns.filter((c) => c.retailerId === selectedKhataRetailer.id).length})
              </button>
              <button
                onClick={() => setKhataTab('location')}
                className={`py-3 px-3 border-b-2 cursor-pointer transition ${
                  khataTab === 'location'
                    ? 'border-rose-600 text-rose-600 font-black'
                    : 'border-transparent text-slate-500 hover:text-slate-800'
                }`}
              >
                Update Pin
              </button>
            </div>

            {/* TAB CONTENT: 1. COLLECT PAYMENT */}
            {khataTab === 'collect' && (
              <div className="p-4 sm:p-5 space-y-4">
                {paymentSuccessReceipt ? (
                  <div className="p-4 bg-emerald-50 border border-emerald-200 rounded-2xl space-y-3 animate-in fade-in">
                    <div className="flex items-center gap-2 text-emerald-800">
                      <CheckCircle2 className="w-5 h-5 text-emerald-600" />
                      <h4 className="text-sm font-black">Payment Collected Successfully!</h4>
                    </div>
                    <div className="text-xs text-emerald-900 grid grid-cols-2 gap-2 bg-white/70 p-3 rounded-xl border border-emerald-200">
                      <div>
                        <span className="text-slate-500 block">Receipt ID:</span>
                        <span className="font-mono font-bold">{paymentSuccessReceipt.id}</span>
                      </div>
                      <div>
                        <span className="text-slate-500 block">Amount Collected:</span>
                        <span className="font-bold text-emerald-700 text-sm">₹{paymentSuccessReceipt.amount.toFixed(2)}</span>
                      </div>
                      <div>
                        <span className="text-slate-500 block">Mode:</span>
                        <span className="font-bold">{paymentSuccessReceipt.mode}</span>
                      </div>
                      <div>
                        <span className="text-slate-500 block">Updated Balance:</span>
                        <span className="font-bold text-rose-700">₹{paymentSuccessReceipt.balanceAfter.toFixed(2)}</span>
                      </div>
                    </div>
                    <button
                      onClick={() => setPaymentSuccessReceipt(null)}
                      className="w-full py-2 bg-emerald-700 hover:bg-emerald-800 text-white rounded-xl text-xs font-bold cursor-pointer"
                    >
                      Collect Another Payment
                    </button>
                  </div>
                ) : (
                  <form onSubmit={handleCollectPayment} className="space-y-4 text-xs">
                    {/* Quick Amount Chips */}
                    <div>
                      <label className="font-bold text-slate-700 block mb-1.5">Quick Payment Chips</label>
                      <div className="grid grid-cols-4 gap-2">
                        {[1000, 2000, 5000].map((amt) => (
                          <button
                            key={amt}
                            type="button"
                            onClick={() => setPaymentAmountStr(amt.toString())}
                            className={`py-2 rounded-xl font-bold border transition cursor-pointer ${
                              paymentAmountStr === amt.toString()
                                ? 'bg-rose-600 text-white border-rose-600'
                                : 'bg-slate-50 text-slate-700 border-slate-200 hover:bg-slate-100'
                            }`}
                          >
                            ₹{amt.toLocaleString()}
                          </button>
                        ))}
                        <button
                          type="button"
                          onClick={() => setPaymentAmountStr(selectedKhataRetailer.outstandingBalanceRupees.toString())}
                          className={`py-2 rounded-xl font-bold border transition cursor-pointer ${
                            paymentAmountStr === selectedKhataRetailer.outstandingBalanceRupees.toString()
                              ? 'bg-rose-600 text-white border-rose-600'
                              : 'bg-slate-50 text-slate-700 border-slate-200 hover:bg-slate-100'
                          }`}
                        >
                          Full Due
                        </button>
                      </div>
                    </div>

                    {/* Amount Input */}
                    <div>
                      <label className="font-bold text-slate-700 block mb-1">
                        Amount to Collect (₹) *
                      </label>
                      <input
                        type="number"
                        step="0.01"
                        required
                        value={paymentAmountStr}
                        onChange={(e) => setPaymentAmountStr(e.target.value)}
                        className="w-full px-3 py-2 bg-slate-50 border border-slate-200 rounded-xl font-bold text-slate-900 text-sm"
                      />
                    </div>

                    {/* Payment Mode Selector */}
                    <div>
                      <label className="font-bold text-slate-700 block mb-1.5">Payment Mode *</label>
                      <div className="grid grid-cols-4 gap-2">
                        {(['UPI', 'CASH', 'CHEQUE', 'BANK_TRANSFER'] as PaymentMode[]).map((mode) => (
                          <button
                            key={mode}
                            type="button"
                            onClick={() => setSelectedPaymentMode(mode)}
                            className={`py-2 rounded-xl font-bold border transition text-[11px] cursor-pointer ${
                              selectedPaymentMode === mode
                                ? 'bg-slate-900 text-white border-slate-900'
                                : 'bg-slate-50 text-slate-700 border-slate-200 hover:bg-slate-100'
                            }`}
                          >
                            {mode === 'UPI' ? 'UPI QR' : mode}
                          </button>
                        ))}
                      </div>
                    </div>

                    {/* UPI QR Display */}
                    {selectedPaymentMode === 'UPI' && (
                      <div className="p-3.5 bg-indigo-50 border border-indigo-200 rounded-2xl flex items-center gap-4">
                        <div className="w-20 h-20 bg-white p-1 rounded-xl border border-indigo-200 shrink-0 flex items-center justify-center">
                          <QrCode className="w-16 h-16 text-indigo-900" />
                        </div>
                        <div>
                          <span className="text-[10px] font-bold text-indigo-600 uppercase tracking-wider block">
                            Live Dynamic UPI QR
                          </span>
                          <span className="text-xs font-black text-indigo-950 block">
                            routeflow.fmcg@icici
                          </span>
                          <span className="text-[11px] text-slate-600 mt-0.5 block">
                            Amount: <strong>₹{paymentAmountStr}</strong> for {selectedKhataRetailer.name}
                          </span>
                        </div>
                      </div>
                    )}

                    {/* Reference # */}
                    <div>
                      <label className="font-bold text-slate-700 block mb-1">
                        Reference # / Cheque No. / Transaction ID (Optional)
                      </label>
                      <input
                        type="text"
                        value={paymentReference}
                        onChange={(e) => setPaymentReference(e.target.value)}
                        placeholder="e.g. UPI/2839182390 or SBI Cheque #492810"
                        className="w-full px-3 py-2 bg-slate-50 border border-slate-200 rounded-xl"
                      />
                    </div>

                    <button
                      type="submit"
                      className="w-full py-3 bg-emerald-600 hover:bg-emerald-700 text-white rounded-xl font-bold text-xs shadow-md transition flex items-center justify-center gap-2 cursor-pointer"
                    >
                      <CheckCircle2 className="w-4 h-4" />
                      <span>Record Payment & Update Khata</span>
                    </button>
                  </form>
                )}
              </div>
            )}

            {/* TAB CONTENT: 2. KHATA LEDGER */}
            {khataTab === 'ledger' && (
              <div className="p-4 sm:p-5 space-y-3">
                <div className="flex items-center justify-between text-xs">
                  <span className="font-bold text-slate-700">Durable Khata Ledger Entries</span>
                  <span className="text-slate-400">
                    {(khataLedgers[selectedKhataRetailer.id] || []).length} transactions
                  </span>
                </div>

                <div className="divide-y divide-slate-100 border border-slate-200 rounded-xl overflow-hidden bg-white">
                  {(khataLedgers[selectedKhataRetailer.id] || []).map((entry) => (
                    <div key={entry.id} className="p-3 flex items-center justify-between text-xs">
                      <div>
                        <div className="flex items-center gap-1.5">
                          <span
                            className={`px-1.5 py-0.2 rounded text-[10px] font-black ${
                              entry.type === 'INVOICE_DEBIT'
                                ? 'bg-rose-100 text-rose-800'
                                : entry.type === 'PAYMENT_CREDIT'
                                ? 'bg-emerald-100 text-emerald-800'
                                : 'bg-amber-100 text-amber-800'
                            }`}
                          >
                            {entry.type === 'INVOICE_DEBIT' ? 'BILL DEBIT' : entry.type === 'PAYMENT_CREDIT' ? 'PAYMENT CREDIT' : 'RETURN CREDIT'}
                          </span>
                          <span className="font-mono text-slate-500 text-[11px]">{entry.referenceNumber}</span>
                        </div>
                        <p className="text-slate-700 font-medium mt-0.5">{entry.description}</p>
                        <span className="text-[10px] text-slate-400">{entry.timestamp}</span>
                      </div>

                      <div className="text-right">
                        <span
                          className={`font-black text-sm block ${
                            entry.type === 'INVOICE_DEBIT' ? 'text-rose-600' : 'text-emerald-600'
                          }`}
                        >
                          {entry.type === 'INVOICE_DEBIT' ? `+ ₹${entry.amountRupees.toFixed(2)}` : `- ₹${entry.amountRupees.toFixed(2)}`}
                        </span>
                        <span className="text-[10px] text-slate-400">
                          Bal: ₹{entry.balanceAfterRupees.toFixed(2)}
                        </span>
                      </div>
                    </div>
                  ))}
                  {(!khataLedgers[selectedKhataRetailer.id] || khataLedgers[selectedKhataRetailer.id].length === 0) && (
                    <div className="p-4 text-center text-slate-400 text-xs">No ledger transactions yet.</div>
                  )}
                </div>
              </div>
            )}

            {/* TAB CONTENT: 3. RETURNS & CLAIMS */}
            {khataTab === 'returns' && (
              <div className="p-4 sm:p-5 space-y-4">
                <div className="flex items-center justify-between">
                  <div>
                    <h4 className="text-xs font-bold text-slate-900">Expiry & Damage Claims</h4>
                    <p className="text-[11px] text-slate-500">
                      Returns filed for {selectedKhataRetailer.name}
                    </p>
                  </div>
                  <button
                    onClick={() => setShowFileReturnModal(true)}
                    className="px-3 py-1.5 bg-rose-600 hover:bg-rose-700 text-white rounded-xl text-xs font-bold flex items-center gap-1 cursor-pointer"
                  >
                    <Plus className="w-3.5 h-3.5" />
                    <span>File Return Claim</span>
                  </button>
                </div>

                <div className="divide-y divide-slate-100 border border-slate-200 rounded-xl overflow-hidden bg-white">
                  {salesReturns
                    .filter((c) => c.retailerId === selectedKhataRetailer.id)
                    .map((claim) => (
                      <div key={claim.id} className="p-3 flex items-center justify-between text-xs">
                        <div>
                          <div className="flex items-center gap-1.5">
                            <span className="font-mono font-bold text-rose-700 bg-rose-50 px-1.5 py-0.2 rounded">
                              {claim.creditNoteNumber}
                            </span>
                            <span className="font-bold text-slate-900">{claim.items[0]?.productName}</span>
                          </div>
                          <span className="text-[11px] text-slate-500 block mt-0.5">
                            Qty: {claim.items[0]?.quantity} {claim.items[0]?.unit} • Reason: {claim.items[0]?.reason} • Batch: {claim.items[0]?.batchNumber}
                          </span>
                        </div>

                        <div className="flex items-center gap-2">
                          <span className="font-black text-rose-700 text-sm">
                            ₹{claim.totalCreditRupees.toFixed(2)}
                          </span>
                          <button
                            onClick={() => setThermalCreditNotePreview(claim)}
                            className="p-1.5 bg-slate-100 hover:bg-slate-200 text-slate-700 rounded-lg cursor-pointer"
                          >
                            <Printer className="w-3.5 h-3.5" />
                          </button>
                        </div>
                      </div>
                    ))}
                  {salesReturns.filter((c) => c.retailerId === selectedKhataRetailer.id).length === 0 && (
                    <div className="p-4 text-center text-slate-400 text-xs">No returns filed for this shop.</div>
                  )}
                </div>
              </div>
            )}

            {/* TAB CONTENT: 4. UPDATE STORE LOCATION PIN */}
            {khataTab === 'location' && (
              <div className="p-4 sm:p-5 space-y-4 text-xs">
                <div>
                  <h4 className="font-bold text-slate-900">Store GPS Coordinates Pin</h4>
                  <p className="text-slate-500">
                    Update geofence target coordinates for {selectedKhataRetailer.name}.
                  </p>
                </div>

                <div className="grid grid-cols-2 gap-3">
                  <div>
                    <label className="font-bold text-slate-700 block mb-1">Latitude</label>
                    <input
                      type="number"
                      step="0.000001"
                      value={pinLatitudeStr}
                      onChange={(e) => setPinLatitudeStr(e.target.value)}
                      className="w-full px-3 py-2 bg-slate-50 border border-slate-200 rounded-xl font-mono"
                    />
                  </div>
                  <div>
                    <label className="font-bold text-slate-700 block mb-1">Longitude</label>
                    <input
                      type="number"
                      step="0.000001"
                      value={pinLongitudeStr}
                      onChange={(e) => setPinLongitudeStr(e.target.value)}
                      className="w-full px-3 py-2 bg-slate-50 border border-slate-200 rounded-xl font-mono"
                    />
                  </div>
                </div>

                <div className="flex items-center gap-2">
                  <button
                    type="button"
                    onClick={handleCaptureCurrentGps}
                    className="flex-1 py-2 bg-slate-100 hover:bg-slate-200 text-slate-700 rounded-xl font-bold flex items-center justify-center gap-1.5 cursor-pointer"
                  >
                    <Navigation className="w-3.5 h-3.5 text-rose-600" />
                    <span>Capture My Current GPS</span>
                  </button>

                  <button
                    type="button"
                    disabled={pinUpdating}
                    onClick={handleSavePinLocation}
                    className="flex-1 py-2 bg-rose-600 hover:bg-rose-700 text-white rounded-xl font-bold flex items-center justify-center gap-1.5 cursor-pointer disabled:opacity-50"
                  >
                    <Check className="w-3.5 h-3.5" />
                    <span>{pinUpdating ? 'Saving...' : 'Save Location Pin'}</span>
                  </button>
                </div>
              </div>
            )}
          </div>
        </div>
      )}

      {/* ========================================== */}
      {/* MODAL 4: FILE SALES RETURN CLAIM FORM      */}
      {/* ========================================== */}
      {showFileReturnModal && selectedKhataRetailer && (
        <div className="fixed inset-0 z-60 bg-black/70 backdrop-blur-xs flex items-center justify-center p-4">
          <div className="bg-white rounded-2xl max-w-md w-full p-5 shadow-2xl border border-slate-200 space-y-4">
            <div className="flex items-center justify-between">
              <div>
                <h3 className="text-sm font-black text-slate-900">
                  File Sales Return / Expiry Claim
                </h3>
                <p className="text-xs text-slate-500">{selectedKhataRetailer.name}</p>
              </div>
              <button
                onClick={() => setShowFileReturnModal(false)}
                className="text-slate-400 hover:text-slate-600 p-1 cursor-pointer font-bold"
              >
                ✕
              </button>
            </div>

            <form onSubmit={handleGenerateReturnClaim} className="space-y-3 text-xs">
              <div>
                <label className="font-bold text-slate-700 block mb-1">Select Product *</label>
                <select
                  value={returnProductId}
                  onChange={(e) => setReturnProductId(e.target.value)}
                  className="w-full px-3 py-2 bg-slate-50 border border-slate-200 rounded-xl"
                >
                  {products.map((p) => (
                    <option key={p.id} value={p.id}>
                      {p.name} ({p.hindiName})
                    </option>
                  ))}
                </select>
              </div>

              <div className="grid grid-cols-2 gap-3">
                <div>
                  <label className="font-bold text-slate-700 block mb-1">Unit *</label>
                  <select
                    value={returnUnit}
                    onChange={(e) => setReturnUnit(e.target.value as PackagingUnit)}
                    className="w-full px-3 py-2 bg-slate-50 border border-slate-200 rounded-xl"
                  >
                    <option value="BOX">Master Box</option>
                    <option value="STRIP">Strip / Ladi</option>
                    <option value="PCS">Individual Pcs</option>
                  </select>
                </div>
                <div>
                  <label className="font-bold text-slate-700 block mb-1">Quantity *</label>
                  <input
                    type="number"
                    min="1"
                    required
                    value={returnQty}
                    onChange={(e) => setReturnQty(parseInt(e.target.value) || 1)}
                    className="w-full px-3 py-2 bg-slate-50 border border-slate-200 rounded-xl"
                  />
                </div>
              </div>

              <div className="grid grid-cols-2 gap-3">
                <div>
                  <label className="font-bold text-slate-700 block mb-1">Batch Number *</label>
                  <input
                    type="text"
                    required
                    value={returnBatchNumber}
                    onChange={(e) => setReturnBatchNumber(e.target.value)}
                    placeholder="LOT-2026-XXXX"
                    className="w-full px-3 py-2 bg-slate-50 border border-slate-200 rounded-xl"
                  />
                </div>
                <div>
                  <label className="font-bold text-slate-700 block mb-1">Expiry Date *</label>
                  <input
                    type="date"
                    required
                    value={returnExpiryDate}
                    onChange={(e) => setReturnExpiryDate(e.target.value)}
                    className="w-full px-3 py-2 bg-slate-50 border border-slate-200 rounded-xl"
                  />
                </div>
              </div>

              <div>
                <label className="font-bold text-slate-700 block mb-1">Return Reason *</label>
                <select
                  value={returnReason}
                  onChange={(e) => setReturnReason(e.target.value as ReturnReason)}
                  className="w-full px-3 py-2 bg-slate-50 border border-slate-200 rounded-xl"
                >
                  <option value="EXPIRED">Expired Stock (एक्सपायर्ड माल)</option>
                  <option value="DAMAGED">Transit / Packaging Damage (डैमेज्ड माल)</option>
                  <option value="SLOW_MOVING">Slow Moving Rotation (स्लो मूविंग)</option>
                  <option value="SHOP_CLOSED">Shop Closure / Settlement (दुकान बंद)</option>
                </select>
              </div>

              <div className="p-3 bg-amber-50 rounded-xl border border-amber-200 text-[11px] text-amber-900">
                Notice: Filing this claim will generate a GST Tax Credit Note (#CN-2026-XXXX) and automatically deduct the value from the retailer's outstanding balance.
              </div>

              <div className="flex items-center justify-end gap-2 pt-2 border-t border-slate-100">
                <button
                  type="button"
                  onClick={() => setShowFileReturnModal(false)}
                  className="px-4 py-2 text-slate-600 font-bold"
                >
                  Cancel
                </button>
                <button
                  type="submit"
                  className="px-5 py-2 bg-rose-600 hover:bg-rose-700 text-white rounded-xl font-bold shadow-xs"
                >
                  Issue Credit Note
                </button>
              </div>
            </form>
          </div>
        </div>
      )}

      {/* ========================================== */}
      {/* MODAL 5: 58mm THERMAL CREDIT NOTE PREVIEW  */}
      {/* ========================================== */}
      {thermalCreditNotePreview && (
        <div className="fixed inset-0 z-60 bg-black/70 backdrop-blur-xs flex items-center justify-center p-4">
          <div className="bg-white rounded-2xl max-w-sm w-full p-5 shadow-2xl border border-slate-200 space-y-4">
            <div className="flex items-center justify-between">
              <span className="text-xs font-bold text-slate-500 uppercase tracking-wider">
                58mm POS Thermal Credit Slip
              </span>
              <button
                onClick={() => setThermalCreditNotePreview(null)}
                className="text-slate-400 hover:text-slate-600 font-bold cursor-pointer"
              >
                ✕
              </button>
            </div>

            {/* Thermal POS Styled Container */}
            <div className="bg-slate-50 p-4 border border-slate-300 font-mono text-[11px] text-slate-800 space-y-2 rounded-xl shadow-inner">
              <div className="text-center border-b border-dashed border-slate-400 pb-2">
                <h4 className="font-extrabold text-sm uppercase">RouteFlow FMCG Dist.</h4>
                <p className="text-[10px]">TAX CREDIT NOTE VOUCHER</p>
                <p className="text-[10px]">{thermalCreditNotePreview.creditNoteNumber}</p>
                <p className="text-[9px] text-slate-500">{thermalCreditNotePreview.createdAt}</p>
              </div>

              <div className="py-1 border-b border-dashed border-slate-400">
                <p><strong>RETAILER:</strong> {thermalCreditNotePreview.retailerName}</p>
                <p><strong>STATUS:</strong> {thermalCreditNotePreview.status}</p>
              </div>

              <div className="py-1 border-b border-dashed border-slate-400 space-y-1">
                {thermalCreditNotePreview.items.map((i, idx) => (
                  <div key={idx} className="flex justify-between">
                    <span>
                      {i.productName} ({i.quantity} {i.unit})
                    </span>
                    <span>₹{i.amountRupees.toFixed(2)}</span>
                  </div>
                ))}
              </div>

              <div className="py-1 border-b border-dashed border-slate-400 space-y-0.5">
                <div className="flex justify-between">
                  <span>Subtotal:</span>
                  <span>₹{thermalCreditNotePreview.subtotalRupees.toFixed(2)}</span>
                </div>
                <div className="flex justify-between">
                  <span>GST Tax Credit (12%):</span>
                  <span>₹{thermalCreditNotePreview.gstCreditRupees.toFixed(2)}</span>
                </div>
                <div className="flex justify-between font-black text-xs pt-1 border-t border-slate-300">
                  <span>TOTAL REFUND CREDIT:</span>
                  <span>₹{thermalCreditNotePreview.totalCreditRupees.toFixed(2)}</span>
                </div>
              </div>

              <div className="text-center text-[9px] text-slate-500 pt-1">
                Adjusted against Kirana Khata balance.<br />
                RouteFlow B2B Distribution • Jodhpur
              </div>
            </div>

            <div className="flex items-center justify-end gap-2">
              <button
                type="button"
                onClick={() => {
                  if (typeof window !== 'undefined') window.print();
                }}
                className="w-full py-2 bg-slate-900 hover:bg-slate-800 text-white rounded-xl text-xs font-bold flex items-center justify-center gap-1.5 cursor-pointer"
              >
                <Printer className="w-3.5 h-3.5" />
                <span>Print Thermal Receipt</span>
              </button>
            </div>
          </div>
        </div>
      )}

      {/* ========================================== */}
      {/* MODAL 6: DAY-CLOSE BEAT SUMMARY & THERMAL  */}
      {/* ========================================== */}
      {showDayCloseModal && (
        <div className="fixed inset-0 z-50 bg-black/60 backdrop-blur-xs flex items-center justify-center p-4">
          <div className="bg-white rounded-2xl max-w-md w-full p-5 shadow-2xl border border-slate-200 space-y-4">
            <div className="flex items-center justify-between">
              <div>
                <h3 className="text-sm font-black text-slate-900">
                  Day-Close Beat Performance Summary
                </h3>
                <p className="text-xs text-slate-500">
                  Jodhpur Mandore Route • {new Date().toISOString().slice(0, 10)}
                </p>
              </div>
              <button
                onClick={() => setShowDayCloseModal(false)}
                className="text-slate-400 hover:text-slate-600 font-bold p-1 cursor-pointer"
              >
                ✕
              </button>
            </div>

            {/* Toggle format: Dashboard Summary vs 58mm POS Thermal Slip */}
            <div className="flex items-center bg-slate-100 p-1 rounded-xl text-xs font-bold">
              <button
                onClick={() => setThermalDayCloseMode(false)}
                className={`flex-1 py-1.5 rounded-lg transition cursor-pointer ${
                  !thermalDayCloseMode ? 'bg-white text-slate-900 shadow-2xs' : 'text-slate-600'
                }`}
              >
                Executive KPI Cards
              </button>
              <button
                onClick={() => setThermalDayCloseMode(true)}
                className={`flex-1 py-1.5 rounded-lg transition cursor-pointer ${
                  thermalDayCloseMode ? 'bg-white text-slate-900 shadow-2xs' : 'text-slate-600'
                }`}
              >
                58mm Thermal Slip
              </button>
            </div>

            {!thermalDayCloseMode ? (
              <div className="space-y-3 text-xs">
                <div className="p-3 bg-gradient-to-r from-rose-600 to-indigo-700 text-white rounded-xl space-y-1">
                  <span className="text-[10px] text-rose-200 uppercase tracking-wider font-extrabold block">
                    Day-Close Incentive Achieved
                  </span>
                  <div className="flex items-baseline justify-between">
                    <span className="text-2xl font-black">₹{incentiveAmount.total}</span>
                    <span className="text-xs font-extrabold px-2 py-0.5 rounded-full bg-white/20">
                      {incentiveTier} Tier
                    </span>
                  </div>
                  <p className="text-[11px] text-rose-100">
                    Base DA ₹{incentiveAmount.baseDA} + Target Bonus ₹{incentiveAmount.bonus}
                  </p>
                </div>

                <div className="grid grid-cols-2 gap-2">
                  <div className="p-2.5 bg-slate-50 border border-slate-200 rounded-xl">
                    <span className="text-[10px] text-slate-400 block font-medium">Turnover Booked</span>
                    <span className="text-sm font-black text-slate-900">₹{turnoverAchieved.toFixed(0)}</span>
                  </div>
                  <div className="p-2.5 bg-slate-50 border border-slate-200 rounded-xl">
                    <span className="text-[10px] text-slate-400 block font-medium">Total Orders</span>
                    <span className="text-sm font-black text-slate-900">{orders.length} Orders</span>
                  </div>
                  <div className="p-2.5 bg-slate-50 border border-slate-200 rounded-xl">
                    <span className="text-[10px] text-slate-400 block font-medium">Lines Cut (SKUs)</span>
                    <span className="text-sm font-black text-slate-900">{linesCutAchieved} / 15 SKUs</span>
                  </div>
                  <div className="p-2.5 bg-slate-50 border border-slate-200 rounded-xl">
                    <span className="text-[10px] text-slate-400 block font-medium">ECO (Productive Shops)</span>
                    <span className="text-sm font-black text-slate-900">{ecoAchieved} / 5 Shops</span>
                  </div>
                </div>
              </div>
            ) : (
              /* 58mm Thermal Slip View */
              <div className="bg-slate-50 p-4 border border-slate-300 font-mono text-[11px] text-slate-800 space-y-2 rounded-xl shadow-inner">
                <div className="text-center border-b border-dashed border-slate-400 pb-2">
                  <h4 className="font-extrabold text-sm uppercase">RouteFlow FMCG</h4>
                  <p className="text-[10px]">DAILY BEAT CLOSE SUMMARY</p>
                  <p className="text-[10px]">BEAT: Mandore Circle 01</p>
                  <p className="text-[9px] text-slate-500">{new Date().toISOString().replace('T', ' ').slice(0, 16)}</p>
                </div>

                <div className="py-1 border-b border-dashed border-slate-400 space-y-0.5">
                  <div className="flex justify-between">
                    <span>Turnover:</span>
                    <span className="font-bold">₹{turnoverAchieved.toFixed(2)}</span>
                  </div>
                  <div className="flex justify-between">
                    <span>Orders Booked:</span>
                    <span>{orders.length}</span>
                  </div>
                  <div className="flex justify-between">
                    <span>Lines Cut:</span>
                    <span>{linesCutAchieved} SKUs</span>
                  </div>
                  <div className="flex justify-between">
                    <span>ECO Outlets:</span>
                    <span>{ecoAchieved} Shops</span>
                  </div>
                  <div className="flex justify-between">
                    <span>Focus SKU (Bikaneri):</span>
                    <span>{focusSkuAchieved} Units</span>
                  </div>
                </div>

                <div className="py-1 border-b border-dashed border-slate-400 space-y-0.5">
                  <div className="flex justify-between">
                    <span>Base DA:</span>
                    <span>₹{incentiveAmount.baseDA}</span>
                  </div>
                  <div className="flex justify-between">
                    <span>Target Bonus ({incentiveTier}):</span>
                    <span>₹{incentiveAmount.bonus}</span>
                  </div>
                  <div className="flex justify-between font-black text-xs pt-1 border-t border-slate-300">
                    <span>TOTAL INCENTIVE:</span>
                    <span>₹{incentiveAmount.total}</span>
                  </div>
                </div>

                <div className="text-center text-[9px] text-slate-500 pt-1">
                  Sales Rep Signature: ____________<br />
                  RouteFlow SFA Auto Audit Verified
                </div>
              </div>
            )}

            <div className="flex items-center justify-end gap-2 pt-2 border-t border-slate-100">
              <button
                type="button"
                onClick={() => {
                  if (typeof window !== 'undefined') window.print();
                }}
                className="w-full py-2.5 bg-slate-900 hover:bg-slate-800 text-white rounded-xl text-xs font-bold flex items-center justify-center gap-1.5 cursor-pointer shadow-xs"
              >
                <Printer className="w-4 h-4" />
                <span>Print Day-Close Slip</span>
              </button>
            </div>
          </div>
        </div>
      )}

      {/* ========================================== */}
      {/* MODAL 7: ADD RETAILER                      */}
      {/* ========================================== */}
      {showAddRetailerModal && (
        <div className="fixed inset-0 z-50 bg-black/60 backdrop-blur-xs flex items-center justify-center p-4">
          <div className="bg-white rounded-2xl max-w-md w-full p-5 shadow-xl border border-slate-200">
            <div className="flex items-center justify-between mb-3">
              <h3 className="text-sm font-bold text-slate-900">Add New Retailer to Beat</h3>
              <button
                onClick={() => setShowAddRetailerModal(false)}
                className="text-slate-400 hover:text-slate-600 font-bold p-1 cursor-pointer"
              >
                ✕
              </button>
            </div>

            <form onSubmit={handleCreateRetailer} className="space-y-3 text-xs">
              <div>
                <label className="font-bold text-slate-700 block mb-1">Shop Name *</label>
                <input
                  type="text"
                  required
                  placeholder="e.g. Rameshwar Provision Store"
                  value={newRetailerName}
                  onChange={(e) => setNewRetailerName(e.target.value)}
                  className="w-full px-3 py-2 bg-slate-50 border border-slate-200 rounded-xl"
                />
              </div>

              <div>
                <label className="font-bold text-slate-700 block mb-1">Owner Contact Name</label>
                <input
                  type="text"
                  placeholder="e.g. Rameshwar Lal"
                  value={newRetailerOwner}
                  onChange={(e) => setNewRetailerOwner(e.target.value)}
                  className="w-full px-3 py-2 bg-slate-50 border border-slate-200 rounded-xl"
                />
              </div>

              <div className="grid grid-cols-2 gap-3">
                <div>
                  <label className="font-bold text-slate-700 block mb-1">Phone Number *</label>
                  <input
                    type="tel"
                    required
                    placeholder="+91 98290 00000"
                    value={newRetailerPhone}
                    onChange={(e) => setNewRetailerPhone(e.target.value)}
                    className="w-full px-3 py-2 bg-slate-50 border border-slate-200 rounded-xl"
                  />
                </div>
                <div>
                  <label className="font-bold text-slate-700 block mb-1">Beat Route</label>
                  <select
                    value={newRetailerBeat}
                    onChange={(e) => setNewRetailerBeat(e.target.value)}
                    className="w-full px-3 py-2 bg-slate-50 border border-slate-200 rounded-xl"
                  >
                    <option value="Beat-01 Mandore Circle">Beat-01 Mandore</option>
                    <option value="Beat-02 Sojati Gate Hub">Beat-02 Sojati Gate</option>
                    <option value="Beat-03 Paota Sub-Market">Beat-03 Paota</option>
                    <option value="Beat-04 Sardarpura Commercial">Beat-04 Sardarpura</option>
                  </select>
                </div>
              </div>

              <div>
                <label className="font-bold text-slate-700 block mb-1">Address / Landmark</label>
                <input
                  type="text"
                  placeholder="Main Market Road"
                  value={newRetailerAddress}
                  onChange={(e) => setNewRetailerAddress(e.target.value)}
                  className="w-full px-3 py-2 bg-slate-50 border border-slate-200 rounded-xl"
                />
              </div>

              <div className="flex items-center justify-end gap-2 pt-2 border-t border-slate-100">
                <button
                  type="button"
                  onClick={() => setShowAddRetailerModal(false)}
                  className="px-4 py-2 text-slate-600 font-bold"
                >
                  Cancel
                </button>
                <button
                  type="submit"
                  className="px-5 py-2 bg-rose-600 hover:bg-rose-700 text-white rounded-xl font-bold"
                >
                  Save Retailer
                </button>
              </div>
            </form>
          </div>
        </div>
      )}
    </div>
  );
}
