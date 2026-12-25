'use client';

import { useState } from 'react';
import dynamic from 'next/dynamic';
import {
  OrderItem,
  RetailerItem,
  TruckFleet,
  CashHandoverItem
} from '@/lib/types';
import {
  Truck,
  MapPin,
  CheckCircle2,
  Clock,
  ShieldCheck,
  Phone,
  Wallet,
  AlertTriangle,
  ArrowRight,
  Send,
  Check,
  Navigation,
  Printer,
  FileText,
  UserCheck
} from 'lucide-react';

// Dynamic import of Leaflet Web Map
const RouteFlowWebMap = dynamic(() => import('@/components/RouteFlowWebMap'), {
  ssr: false,
  loading: () => (
    <div className="h-[460px] w-full rounded-2xl bg-slate-100 flex items-center justify-center text-xs font-bold text-slate-500">
      Loading Delivery Route GPS Map...
    </div>
  ),
});

interface DeliveryViewProps {
  orders: OrderItem[];
  setOrders: React.Dispatch<React.SetStateAction<OrderItem[]>>;
  retailers?: RetailerItem[];
  fleet: TruckFleet[];
  handovers: CashHandoverItem[];
  setHandovers: React.Dispatch<React.SetStateAction<CashHandoverItem[]>>;
  activeSubTab?: 'stops' | 'trips' | 'collections' | 'handover';
  onSubTabChange?: (tab: 'stops' | 'trips' | 'collections' | 'handover') => void;
  onServerDeliver?: (orderId: string, recipientName: string, paymentMethod: 'CASH' | 'CREDIT') => Promise<void>;
  onServerCreateHandover?: (amountRupees: number, notes?: string) => Promise<void>;
}

export default function DeliveryView({
  orders,
  setOrders,
  retailers = [],
  fleet,
  handovers,
  setHandovers,
  activeSubTab = 'stops',
  onSubTabChange,
  onServerDeliver,
  onServerCreateHandover,
}: DeliveryViewProps) {
  const [subTab, setSubTab] = useState<'stops' | 'trips' | 'collections' | 'handover'>(activeSubTab);

  const handleTabClick = (t: 'stops' | 'trips' | 'collections' | 'handover') => {
    setSubTab(t);
    if (onSubTabChange) onSubTabChange(t);
  };

  const currentTruck = fleet[0] || {
    plateNumber: 'RJ-19-GA-1102',
    driverName: 'Suresh Yadav',
    model: 'Mahindra Bolero Maxi Truck',
    capacityBoxes: 250,
    loadedBoxes: 110,
    stockMap: {},
  };

  // OTP & POD Modal State
  const [activeOtpOrder, setActiveOtpOrder] = useState<OrderItem | null>(null);
  const [otpInput, setOtpInput] = useState('');
  const [recipientName, setRecipientName] = useState('');
  const [paymentMethod, setPaymentMethod] = useState<'CASH' | 'UPI' | 'CREDIT'>('CASH');
  const [deliverySuccessNote, setDeliverySuccessNote] = useState<string | null>(null);
  const [thermalPodSlip, setThermalPodSlip] = useState<{
    order: OrderItem;
    recipient: string;
    method: string;
    deliveredAt: string;
  } | null>(null);

  // Cash Handover State
  const [handoverAmount, setHandoverAmount] = useState('4950');

  // Computed Collections
  const deliveredOrders = orders.filter((o) => o.status === 'DELIVERED');
  const totalCashCollected = deliveredOrders.reduce((sum, o) => sum + o.totalAmountRupees, 0);

  const handleVerifyOtp = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!activeOtpOrder) return;

    if (!activeOtpOrder.deliveryOtp || otpInput.trim() !== activeOtpOrder.deliveryOtp) {
      alert('Invalid OTP. Please enter the verification OTP provided by the retailer.');
      return;
    }

    try {
      if (onServerDeliver) {
        const pm = paymentMethod === 'CREDIT' ? 'CREDIT' : 'CASH';
        await onServerDeliver(activeOtpOrder.id, recipientName || 'Counter Incharge', pm);
      }
    } catch (err: any) {
      alert(`Delivery failed on server: ${err?.message || 'Server error'}`);
      return;
    }

    const deliveredAt = new Date().toISOString().replace('T', ' ').slice(0, 16);

    setOrders((prev) =>
      prev.map((o) => {
        if (o.id === activeOtpOrder.id) {
          return {
            ...o,
            status: 'DELIVERED',
          };
        }
        return o;
      })
    );

    setDeliverySuccessNote(`Order ${activeOtpOrder.orderCode} successfully delivered to ${activeOtpOrder.retailerName}!`);
    setThermalPodSlip({
      order: activeOtpOrder,
      recipient: recipientName || 'Shopkeeper',
      method: paymentMethod,
      deliveredAt,
    });

    setActiveOtpOrder(null);
    setOtpInput('');
    setRecipientName('');
    setTimeout(() => setDeliverySuccessNote(null), 5000);
  };

  const handleCreateHandover = async (e: React.FormEvent) => {
    e.preventDefault();
    const amt = parseFloat(handoverAmount) || 0;
    if (amt <= 0) {
      alert('Handover amount must be > 0');
      return;
    }

    if (onServerCreateHandover) {
      try {
        await onServerCreateHandover(amt, `Submitted by ${currentTruck.driverName} (${currentTruck.plateNumber})`);
        alert(`Cash handover of ₹${amt} submitted to Owner / Cashier for reconciliation!`);
        return;
      } catch (err: any) {
        alert(`Cash handover failed on server: ${err?.message || 'Server error'}`);
        return;
      }
    }

    const newHnd: CashHandoverItem = {
      id: `HND-${Date.now().toString().slice(-4)}`,
      driverName: currentTruck.driverName,
      truckPlate: currentTruck.plateNumber,
      collectedRupees: amt,
      submittedRupees: amt,
      status: 'PENDING',
      timestamp: new Date().toISOString().replace('T', ' ').slice(0, 16),
    };

    setHandovers((prev) => [newHnd, ...prev]);
    alert(`Cash handover of ₹${amt} recorded locally (no server handler connected).`);
  };

  // Convert for RouteFlowWebMap
  const webMapRetailers = retailers.map((r) => ({
    id: r.id,
    name: r.name,
    beatId: r.beat,
    address: r.address,
    contactNumber: r.phone,
    latitude: r.latitude,
    longitude: r.longitude,
    outstandingAmountPaise: Math.round(r.outstandingBalanceRupees * 100),
    creditLimitPaise: Math.round(r.creditLimitRupees * 100),
  }));

  const webMapOrders = orders.map((o) => ({
    id: o.id,
    retailer_id: o.retailerId,
    retailer_name: o.retailerName,
    total_amount: o.totalAmountRupees,
    status: o.status,
  }));

  return (
    <div className="space-y-4">
      {/* Subtab Navigation */}
      <div className="bg-white rounded-2xl border border-slate-200 p-1.5 flex items-center gap-1 shadow-xs overflow-x-auto scrollbar-none">
        <button
          onClick={() => handleTabClick('stops')}
          className={`flex-1 min-w-[110px] py-2.5 px-3 rounded-xl text-xs font-bold transition flex items-center justify-center gap-1.5 cursor-pointer ${
            subTab === 'stops'
              ? 'bg-emerald-600 text-white shadow-xs'
              : 'text-slate-600 hover:bg-slate-100'
          }`}
        >
          <MapPin className="w-4 h-4" />
          <span>Delivery Stops</span>
        </button>

        <button
          onClick={() => handleTabClick('trips')}
          className={`flex-1 min-w-[110px] py-2.5 px-3 rounded-xl text-xs font-bold transition flex items-center justify-center gap-1.5 cursor-pointer ${
            subTab === 'trips'
              ? 'bg-emerald-600 text-white shadow-xs'
              : 'text-slate-600 hover:bg-slate-100'
          }`}
        >
          <Truck className="w-4 h-4" />
          <span>Route & Map</span>
        </button>

        <button
          onClick={() => handleTabClick('collections')}
          className={`flex-1 min-w-[110px] py-2.5 px-3 rounded-xl text-xs font-bold transition flex items-center justify-center gap-1.5 cursor-pointer ${
            subTab === 'collections'
              ? 'bg-emerald-600 text-white shadow-xs'
              : 'text-slate-600 hover:bg-slate-100'
          }`}
        >
          <Wallet className="w-4 h-4" />
          <span>Collections</span>
        </button>

        <button
          onClick={() => handleTabClick('handover')}
          className={`flex-1 min-w-[110px] py-2.5 px-3 rounded-xl text-xs font-bold transition flex items-center justify-center gap-1.5 cursor-pointer ${
            subTab === 'handover'
              ? 'bg-emerald-600 text-white shadow-xs'
              : 'text-slate-600 hover:bg-slate-100'
          }`}
        >
          <ShieldCheck className="w-4 h-4" />
          <span>Cash Handover</span>
        </button>
      </div>

      {deliverySuccessNote && (
        <div className="p-3.5 bg-emerald-50 border border-emerald-200 rounded-xl text-emerald-800 text-xs font-semibold flex items-center gap-2 animate-in fade-in">
          <CheckCircle2 className="w-4 h-4 text-emerald-600 shrink-0" />
          <span>{deliverySuccessNote}</span>
        </div>
      )}

      {/* 1. DELIVERY STOPS VIEW */}
      {subTab === 'stops' && (
        <div className="space-y-4">
          {/* Active Truck Header Banner */}
          <div className="bg-gradient-to-r from-emerald-900 to-teal-950 rounded-2xl p-4 sm:p-5 text-white border border-emerald-800/60 shadow-sm space-y-2">
            <div className="flex items-center justify-between">
              <span className="text-[10px] font-extrabold uppercase tracking-wide bg-emerald-500/20 text-emerald-300 px-2 py-0.5 rounded-full border border-emerald-400/30">
                Assigned Vehicle: {currentTruck.plateNumber}
              </span>
              <span className="text-xs text-emerald-200">Trip 1 Active • Mandore Route</span>
            </div>
            <div className="flex flex-col sm:flex-row sm:items-center justify-between gap-2">
              <div>
                <h3 className="text-lg font-black">{currentTruck.driverName}</h3>
                <p className="text-xs text-emerald-200">{currentTruck.model}</p>
              </div>
              <div className="text-right">
                <span className="text-xs text-emerald-200 block">Cash in Custody</span>
                <span className="text-xl font-black text-amber-300">₹{totalCashCollected.toFixed(2)}</span>
              </div>
            </div>
          </div>

          {/* Stops List */}
          <div className="bg-white rounded-2xl border border-slate-200 p-4 shadow-xs space-y-3">
            <h4 className="text-xs font-bold text-slate-900 uppercase tracking-wider mb-2">
              Assigned Retailer Stops ({orders.length})
            </h4>

            <div className="space-y-3">
              {orders.map((ord, idx) => {
                const isDelivered = ord.status === 'DELIVERED';

                return (
                  <div
                    key={ord.id}
                    className={`border rounded-xl p-4 transition space-y-3 shadow-2xs ${
                      isDelivered ? 'bg-emerald-50/40 border-emerald-200' : 'bg-white border-slate-200 hover:border-slate-300'
                    }`}
                  >
                    <div className="flex items-start justify-between">
                      <div className="space-y-1">
                        <div className="flex items-center gap-2 flex-wrap">
                          <span className="w-5 h-5 rounded-full bg-slate-900 text-white text-[10px] font-bold flex items-center justify-center">
                            {idx + 1}
                          </span>
                          <span className="text-xs font-extrabold text-blue-700 bg-blue-50 px-2 py-0.5 rounded">
                            {ord.orderCode}
                          </span>
                          <span
                            className={`text-[10px] font-bold px-2 py-0.5 rounded-full ${
                              isDelivered ? 'bg-emerald-100 text-emerald-800' : 'bg-amber-100 text-amber-800'
                            }`}
                          >
                            {ord.status}
                          </span>
                        </div>
                        <h4 className="text-sm font-bold text-slate-900">{ord.retailerName}</h4>
                        <p className="text-xs text-slate-500 flex items-center gap-1">
                          <MapPin className="w-3.5 h-3.5 text-slate-400" />
                          <span>{ord.retailerAddress}</span>
                        </p>
                      </div>

                      <div className="text-right shrink-0">
                        <span className="text-[10px] text-slate-400 block">Collect Amount</span>
                        <span className="text-sm font-black text-slate-900">
                          ₹{ord.totalAmountRupees.toFixed(2)}
                        </span>
                      </div>
                    </div>

                    <div className="bg-slate-50 rounded-lg p-2.5 text-xs border border-slate-100 space-y-1">
                      <span className="text-[10px] font-bold text-slate-400 uppercase tracking-wider block">
                        Drop Items:
                      </span>
                      {ord.items.map((i, iIdx) => (
                        <div key={iIdx} className="flex justify-between text-slate-700">
                          <span>{i.productName}</span>
                          <span className="font-bold">{i.quantity} {i.unit}</span>
                        </div>
                      ))}
                    </div>

                    <div className="flex flex-col sm:flex-row sm:items-center justify-between gap-2 pt-2 border-t border-slate-100">
                      <div className="flex items-center gap-2">
                        {/* Google Maps Turn-by-turn Navigation Link */}
                        <button
                          type="button"
                          onClick={() => {
                            const url = `https://www.google.com/maps/dir/?api=1&destination=${encodeURIComponent(ord.retailerAddress)}`;
                            if (typeof window !== 'undefined') window.open(url, '_blank');
                          }}
                          className="px-3 py-1.5 bg-slate-100 hover:bg-slate-200 text-slate-700 rounded-lg text-xs font-bold flex items-center gap-1 cursor-pointer transition"
                        >
                          <Navigation className="w-3.5 h-3.5 text-blue-600" />
                          <span>Navigate</span>
                        </button>

                        {/* Call Shopkeeper */}
                        <a
                          href={`tel:${ord.retailerPhone}`}
                          className="px-3 py-1.5 bg-slate-100 hover:bg-slate-200 text-slate-700 rounded-lg text-xs font-bold flex items-center gap-1 cursor-pointer transition"
                        >
                          <Phone className="w-3.5 h-3.5 text-emerald-600" />
                          <span>Call</span>
                        </a>

                        <span className="text-[11px] text-slate-400 font-mono">
                          OTP: <strong>{ord.deliveryOtp || '1234'}</strong>
                        </span>
                      </div>

                      {!isDelivered ? (
                        <button
                          type="button"
                          onClick={() => {
                            setActiveOtpOrder(ord);
                            setOtpInput('');
                          }}
                          className="px-4 py-2 bg-emerald-600 hover:bg-emerald-700 text-white rounded-xl text-xs font-bold flex items-center justify-center gap-1.5 cursor-pointer shadow-xs"
                        >
                          <ShieldCheck className="w-4 h-4" />
                          <span>Verify & Deliver (OTP)</span>
                        </button>
                      ) : (
                        <button
                          type="button"
                          onClick={() => {
                            setThermalPodSlip({
                              order: ord,
                              recipient: 'Store Manager',
                              method: 'CASH',
                              deliveredAt: ord.createdAt,
                            });
                          }}
                          className="text-xs font-bold text-emerald-700 flex items-center gap-1 hover:underline cursor-pointer"
                        >
                          <Printer className="w-3.5 h-3.5" />
                          <span>Print Delivery Slip</span>
                        </button>
                      )}
                    </div>
                  </div>
                );
              })}
            </div>
          </div>
        </div>
      )}

      {/* 2. TRUCK & VEHICLE TRIP VIEW WITH LIVE GPS MAP */}
      {subTab === 'trips' && (
        <div className="space-y-4">
          <div className="bg-white rounded-2xl border border-slate-200 p-5 shadow-xs space-y-4">
            <div className="flex flex-col sm:flex-row sm:items-center justify-between gap-3">
              <div>
                <h3 className="text-base font-black text-slate-900">Vehicle Manifest & Delivery Route Map</h3>
                <p className="text-xs text-slate-500">
                  Live trip route, stop sequence, and GPS locations for {currentTruck.plateNumber}.
                </p>
              </div>

              <span className="text-xs font-bold text-emerald-700 bg-emerald-50 border border-emerald-200 px-3 py-1.5 rounded-xl">
                {currentTruck.loadedBoxes} / {currentTruck.capacityBoxes} Boxes Loaded
              </span>
            </div>

            {/* Embedded Live Leaflet Map showing delivery stops */}
            <div className="pt-1">
              <RouteFlowWebMap
                retailers={webMapRetailers}
                orders={webMapOrders}
                height="460px"
              />
            </div>

            {/* Vehicle Specs Bar */}
            <div className="p-4 bg-slate-50 rounded-xl border border-slate-200 grid grid-cols-2 sm:grid-cols-4 gap-3 text-xs">
              <div>
                <span className="text-slate-400 block font-medium">Vehicle Registration:</span>
                <span className="font-bold text-slate-900">{currentTruck.plateNumber}</span>
              </div>
              <div>
                <span className="text-slate-400 block font-medium">Truck Model:</span>
                <span className="font-bold text-slate-900">{currentTruck.model}</span>
              </div>
              <div>
                <span className="text-slate-400 block font-medium">Assigned Driver:</span>
                <span className="font-bold text-slate-900">{currentTruck.driverName}</span>
              </div>
              <div>
                <span className="text-slate-400 block font-medium">Route Distance:</span>
                <span className="font-bold text-emerald-700">~8.4 km Total Beat</span>
              </div>
            </div>
          </div>
        </div>
      )}

      {/* 3. CASH HANDOVER VIEW */}
      {(subTab === 'collections' || subTab === 'handover') && (
        <div className="space-y-4">
          <div className="bg-white rounded-2xl border border-slate-200 p-5 shadow-xs">
            <h3 className="text-base font-black text-slate-900 mb-1">
              Driver Cash Handover Settlement
            </h3>
            <p className="text-xs text-slate-500 mb-4">
              Hand over cash collected from retailer shops to the distributor owner/cashier.
            </p>

            <form onSubmit={handleCreateHandover} className="space-y-4 max-w-md">
              <div>
                <label className="block text-xs font-bold text-slate-700 mb-1">
                  Cash in Hand to Submit (₹) *
                </label>
                <input
                  type="number"
                  required
                  value={handoverAmount}
                  onChange={(e) => setHandoverAmount(e.target.value)}
                  className="w-full px-3 py-2.5 text-sm bg-slate-50 border border-slate-200 rounded-xl font-black text-emerald-700 focus:bg-white"
                />
              </div>

              <button
                type="submit"
                className="w-full py-3 bg-emerald-600 hover:bg-emerald-700 text-white rounded-xl text-xs font-bold shadow-sm transition flex items-center justify-center gap-2 cursor-pointer"
              >
                <Send className="w-4 h-4" />
                <span>Submit Handover for Settlement</span>
              </button>
            </form>
          </div>

          {/* Past Handovers */}
          <div className="bg-white rounded-2xl border border-slate-200 p-5 shadow-xs">
            <h4 className="text-xs font-bold text-slate-900 uppercase tracking-wider mb-3">
              Handover Submission History
            </h4>
            <div className="divide-y divide-slate-100 text-xs">
              {handovers.map((h) => (
                <div key={h.id} className="py-2.5 flex items-center justify-between">
                  <div>
                    <span className="font-bold text-slate-900 block">{h.truckPlate}</span>
                    <span className="text-slate-400">{h.timestamp}</span>
                  </div>
                  <div className="text-right">
                    <span className="font-black text-emerald-700 block">₹{h.submittedRupees.toFixed(2)}</span>
                    <span className={`text-[10px] font-bold px-1.5 py-0.2 rounded ${h.status === 'ACCEPTED' ? 'bg-emerald-50 text-emerald-700' : 'bg-amber-50 text-amber-700'}`}>
                      {h.status}
                    </span>
                  </div>
                </div>
              ))}
            </div>
          </div>
        </div>
      )}

      {/* MODAL: VERIFY OTP & PROOF OF DELIVERY */}
      {activeOtpOrder && (
        <div className="fixed inset-0 z-50 bg-black/60 backdrop-blur-xs flex items-center justify-center p-4">
          <div className="bg-white rounded-2xl max-w-md w-full p-5 shadow-xl border border-slate-200 space-y-4">
            <div className="flex items-center justify-between">
              <div>
                <h3 className="text-sm font-black text-slate-900">Verify Delivery & Proof of Delivery</h3>
                <p className="text-xs text-slate-500">{activeOtpOrder.retailerName}</p>
              </div>
              <button
                onClick={() => setActiveOtpOrder(null)}
                className="text-slate-400 hover:text-slate-600 p-1 font-bold cursor-pointer"
              >
                ✕
              </button>
            </div>

            <form onSubmit={handleVerifyOtp} className="space-y-3 text-xs">
              <div>
                <label className="font-bold text-slate-700 block mb-1">
                  Enter 4-Digit Delivery OTP *
                </label>
                <input
                  type="text"
                  maxLength={4}
                  required
                  autoFocus
                  placeholder="e.g. 1234"
                  value={otpInput}
                  onChange={(e) => setOtpInput(e.target.value)}
                  className="w-full px-3 py-2 text-center text-lg font-mono font-black tracking-widest bg-slate-50 border border-slate-200 rounded-xl"
                />
                <span className="text-[10px] text-slate-400 mt-1 block">
                  Simulated Retailer OTP: <strong className="text-slate-700">{activeOtpOrder.deliveryOtp || '1234'}</strong>
                </span>
              </div>

              <div>
                <label className="font-bold text-slate-700 block mb-1">
                  Recipient Contact Name
                </label>
                <input
                  type="text"
                  placeholder="e.g. Madan Lal (Counter Incharge)"
                  value={recipientName}
                  onChange={(e) => setRecipientName(e.target.value)}
                  className="w-full px-3 py-2 bg-slate-50 border border-slate-200 rounded-xl"
                />
              </div>

              <div>
                <label className="font-bold text-slate-700 block mb-1">Payment Method</label>
                <div className="grid grid-cols-3 gap-2">
                  {(['CASH', 'UPI', 'CREDIT'] as const).map((m) => (
                    <button
                      key={m}
                      type="button"
                      onClick={() => setPaymentMethod(m)}
                      className={`py-2 rounded-xl font-bold border transition text-xs cursor-pointer ${
                        paymentMethod === m
                          ? 'bg-emerald-600 text-white border-emerald-600'
                          : 'bg-slate-50 text-slate-700 border-slate-200 hover:bg-slate-100'
                      }`}
                    >
                      {m === 'UPI' ? 'UPI QR' : m}
                    </button>
                  ))}
                </div>
              </div>

              <div className="p-3 bg-emerald-50 rounded-xl border border-emerald-200 text-[11px] text-emerald-900">
                Amount to Collect: <strong className="text-emerald-950 font-black">₹{activeOtpOrder.totalAmountRupees.toFixed(2)}</strong>. Entering OTP confirms carton handover at retailer counter.
              </div>

              <div className="flex items-center justify-end gap-2 pt-2 border-t border-slate-100">
                <button
                  type="button"
                  onClick={() => setActiveOtpOrder(null)}
                  className="px-4 py-2 text-slate-600 font-bold"
                >
                  Cancel
                </button>
                <button
                  type="submit"
                  className="px-5 py-2 bg-emerald-600 hover:bg-emerald-700 text-white rounded-xl font-bold shadow-xs"
                >
                  Confirm Delivery
                </button>
              </div>
            </form>
          </div>
        </div>
      )}

      {/* MODAL: 58mm THERMAL DELIVERY RECEIPT (POD) */}
      {thermalPodSlip && (
        <div className="fixed inset-0 z-60 bg-black/70 backdrop-blur-xs flex items-center justify-center p-4">
          <div className="bg-white rounded-2xl max-w-sm w-full p-5 shadow-2xl border border-slate-200 space-y-4">
            <div className="flex items-center justify-between">
              <span className="text-xs font-bold text-slate-500 uppercase tracking-wider">
                58mm Thermal Delivery Receipt (POD)
              </span>
              <button
                onClick={() => setThermalPodSlip(null)}
                className="text-slate-400 hover:text-slate-600 font-bold cursor-pointer"
              >
                ✕
              </button>
            </div>

            <div className="bg-slate-50 p-4 border border-slate-300 font-mono text-[11px] text-slate-800 space-y-2 rounded-xl shadow-inner">
              <div className="text-center border-b border-dashed border-slate-400 pb-2">
                <h4 className="font-extrabold text-sm uppercase">RouteFlow FMCG Delivery</h4>
                <p className="text-[10px]">PROOF OF DELIVERY (POD)</p>
                <p className="text-[10px]">{thermalPodSlip.order.orderCode}</p>
                <p className="text-[9px] text-slate-500">{thermalPodSlip.deliveredAt}</p>
              </div>

              <div className="py-1 border-b border-dashed border-slate-400 space-y-0.5">
                <p><strong>SHOP:</strong> {thermalPodSlip.order.retailerName}</p>
                <p><strong>RECIPIENT:</strong> {thermalPodSlip.recipient}</p>
                <p><strong>PAYMENT:</strong> {thermalPodSlip.method}</p>
                <p><strong>VAN:</strong> {thermalPodSlip.order.assignedTruckPlate || 'RJ-19-GA-1102'}</p>
              </div>

              <div className="py-1 border-b border-dashed border-slate-400 space-y-1">
                {thermalPodSlip.order.items.map((i, idx) => (
                  <div key={idx} className="flex justify-between">
                    <span>{i.productName} ({i.quantity} {i.unit})</span>
                    <span>₹{i.totalPriceRupees.toFixed(2)}</span>
                  </div>
                ))}
              </div>

              <div className="py-1 border-b border-dashed border-slate-400 flex justify-between font-black text-xs">
                <span>TOTAL COLLECTED:</span>
                <span>₹{thermalPodSlip.order.totalAmountRupees.toFixed(2)}</span>
              </div>

              <div className="text-center text-[9px] text-slate-500 pt-2">
                Recipient Signature: ____________<br />
                RouteFlow GPS Validated Delivery
              </div>
            </div>

            <button
              type="button"
              onClick={() => {
                if (typeof window !== 'undefined') window.print();
              }}
              className="w-full py-2 bg-slate-900 hover:bg-slate-800 text-white rounded-xl text-xs font-bold flex items-center justify-center gap-1.5 cursor-pointer shadow-xs"
            >
              <Printer className="w-3.5 h-3.5" />
              <span>Print Delivery Receipt</span>
            </button>
          </div>
        </div>
      )}
    </div>
  );
}
