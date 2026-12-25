'use client';

import { useState } from 'react';
import dynamic from 'next/dynamic';
import {
  OrderItem,
  RetailerItem,
  ProductItem,
  CashHandoverItem,
  TruckFleet
} from '@/lib/types';
import {
  Building,
  CheckCircle2,
  Clock,
  ShieldCheck,
  TrendingUp,
  AlertTriangle,
  Wallet,
  Check,
  X,
  Store,
  DollarSign,
  Route,
  Tag,
  Shuffle,
  Plus,
  MapPin,
  Layers,
  ArrowRight,
  UserCheck
} from 'lucide-react';

// Dynamic import of Leaflet Web Map (disabled during SSR)
const RouteFlowWebMap = dynamic(() => import('@/components/RouteFlowWebMap'), {
  ssr: false,
  loading: () => (
    <div className="h-[460px] w-full rounded-2xl bg-slate-100 flex items-center justify-center text-xs font-bold text-slate-500">
      Loading RouteFlow GPS Map & Beat Polylines...
    </div>
  ),
});

interface OwnerAdminViewProps {
  orders: OrderItem[];
  setOrders: React.Dispatch<React.SetStateAction<OrderItem[]>>;
  retailers: RetailerItem[];
  products: ProductItem[];
  handovers: CashHandoverItem[];
  setHandovers: React.Dispatch<React.SetStateAction<CashHandoverItem[]>>;
  fleet: TruckFleet[];
  activeSubTab?: 'pulse' | 'routes' | 'approvals' | 'schemes' | 'handovers' | 'reports';
  onSubTabChange?: (tab: 'pulse' | 'routes' | 'approvals' | 'schemes' | 'handovers' | 'reports') => void;
  onServerApprove?: (orderId: string) => Promise<void>;
  onServerReject?: (orderId: string, reason?: string) => Promise<void>;
  onServerAcceptHandover?: (handoverId: string) => Promise<void>;
}

interface SchemeItem {
  id: string;
  name: string;
  desc: string;
  type: string;
  active: boolean;
  tag: string;
}

interface RouteItem {
  id: string;
  name: string;
  code: string;
  day: string;
  rep: string;
  van: string;
  shops: number;
  status: 'PUBLISHED' | 'DRAFT';
}

export default function OwnerAdminView({
  orders,
  setOrders,
  retailers,
  products,
  handovers,
  setHandovers,
  fleet,
  activeSubTab = 'pulse',
  onSubTabChange,
  onServerApprove,
  onServerReject,
  onServerAcceptHandover,
}: OwnerAdminViewProps) {
  const [subTab, setSubTab] = useState<'pulse' | 'routes' | 'approvals' | 'schemes' | 'handovers' | 'reports'>(activeSubTab);

  const handleTabClick = (t: 'pulse' | 'routes' | 'approvals' | 'schemes' | 'handovers' | 'reports') => {
    setSubTab(t);
    if (onSubTabChange) onSubTabChange(t);
  };

  const pendingApprovals = orders.filter((o) => o.status === 'SUBMITTED');
  const deliveredOrders = orders.filter((o) => o.status === 'DELIVERED');
  const deliveredSalesTotal = deliveredOrders.reduce((sum, o) => sum + o.totalAmountRupees, 0);
  const totalReceivables = retailers.reduce((sum, r) => sum + r.outstandingBalanceRupees, 0);

  // Routes Management State
  const [routesList, setRoutesList] = useState<RouteItem[]>([
    { id: 'route_mandore_01', name: 'Mandore Circle Beat 01', code: 'JDH-MAN-01', day: 'Monday', rep: 'Rakesh Kumar', van: 'RJ-19-GA-1102', shops: 14, status: 'PUBLISHED' },
    { id: 'route_sojati_02', name: 'Sojati Gate & Old Bus Stand', code: 'JDH-SOJ-02', day: 'Tuesday', rep: 'Rakesh Kumar', van: 'RJ-19-GA-1102', shops: 8, status: 'PUBLISHED' },
    { id: 'route_paota_03', name: 'Paota & BJS Colony Hub', code: 'JDH-PAO-03', day: 'Wednesday', rep: 'Dinesh Sharma', van: 'RJ-19-UA-4401', shops: 11, status: 'DRAFT' },
    { id: 'route_ratanada_04', name: 'Ratanada Commercial Grid', code: 'JDH-RAT-04', day: 'Thursday', rep: 'Suresh Yadav', van: 'RJ-19-EA-9903', shops: 9, status: 'DRAFT' },
  ]);
  const [activeReassignRoute, setActiveReassignRoute] = useState<RouteItem | null>(null);
  const [selectedRep, setSelectedRep] = useState('Rakesh Kumar');

  // Wholesale Schemes Management State
  const [schemesList, setSchemesList] = useState<SchemeItem[]>([
    { id: 'sch_1', name: '3% Immediate Payment Cash Discount', desc: 'Automatic 3% instant wholesale deduction on COD, Cash, or spot UPI payments', type: 'Cash Discount', active: true, tag: 'Spot Cash / UPI' },
    { id: 'sch_2', name: 'Buy 10 Peti Get 1 Peti Free (Bikaneri Sev)', desc: 'Wholesale volume promotion: 1 Peti bonus stock added for every 10 Petis booked', type: 'Buy X Get Y Free', active: true, tag: 'Bulk Peti' },
    { id: 'sch_3', name: 'Wholesale Tier Break (Namkeen Pouches)', desc: 'Tier 1 (1-4 Peti) @ ₹1,530 • Tier 2 (5-9 Peti) @ ₹1,480 • Tier 3 (10+ Peti) @ ₹1,420', type: 'Volume Price Break', active: true, tag: 'Tier Pricing' },
    { id: 'sch_4', name: 'New Kirana Welcome Discount (5% Off)', desc: 'First order bonus for freshly onboarded CLASS NEW retailers in Jodhpur Beat', type: 'Flat Discount', active: true, tag: 'Onboarding' },
  ]);
  const [showAddSchemeModal, setShowAddSchemeModal] = useState(false);
  const [newSchemeName, setNewSchemeName] = useState('');
  const [newSchemeDesc, setNewSchemeDesc] = useState('');
  const [newSchemeType, setNewSchemeType] = useState('Buy X Get Y Free');
  const [newSchemeTag, setNewSchemeTag] = useState('Trade Promotion');

  const handleToggleScheme = (id: string) => {
    setSchemesList((prev) =>
      prev.map((s) => (s.id === id ? { ...s, active: !s.active } : s))
    );
  };

  const handleCreateScheme = (e: React.FormEvent) => {
    e.preventDefault();
    if (!newSchemeName.trim()) {
      alert('Please enter scheme title');
      return;
    }
    const created: SchemeItem = {
      id: `sch_${Date.now()}`,
      name: newSchemeName.trim(),
      desc: newSchemeDesc.trim() || 'Promotional distributor trade scheme',
      type: newSchemeType,
      active: true,
      tag: newSchemeTag.trim() || 'Trade Scheme',
    };
    setSchemesList((prev) => [created, ...prev]);
    setShowAddSchemeModal(false);
    setNewSchemeName('');
    setNewSchemeDesc('');
    alert(`Scheme "${created.name}" added locally (no backend /schemes endpoint connected yet).`);
  };

  const handleSaveRepReassign = () => {
    if (!activeReassignRoute) return;
    setRoutesList((prev) =>
      prev.map((r) => (r.id === activeReassignRoute.id ? { ...r, rep: selectedRep } : r))
    );
    alert(`Route ${activeReassignRoute.name} updated locally to ${selectedRep} (connect live route ID to persist via POST /planned-routes/:id/reassign).`);
    setActiveReassignRoute(null);
  };

  const handleApproveOrder = async (id: string) => {
    try {
      if (onServerApprove) {
        await onServerApprove(id);
      }
      setOrders((prev) =>
        prev.map((o) => (o.id === id ? { ...o, status: 'APPROVED' } : o))
      );
      alert(`Order ${id} approved for warehouse picking.`);
    } catch (err: any) {
      alert(`Failed to approve order ${id}: ${err?.message || 'Server error'}`);
    }
  };

  const handleRejectOrder = async (id: string) => {
    try {
      if (onServerReject) {
        await onServerReject(id, 'Rejected from Web Admin Console');
      }
      setOrders((prev) =>
        prev.map((o) => (o.id === id ? { ...o, status: 'REJECTED' } : o))
      );
      alert(`Order ${id} rejected.`);
    } catch (err: any) {
      alert(`Failed to reject order ${id}: ${err?.message || 'Server error'}`);
    }
  };

  const handleAcceptHandover = async (id: string) => {
    try {
      if (onServerAcceptHandover) {
        await onServerAcceptHandover(id);
      }
      setHandovers((prev) =>
        prev.map((h) => (h.id === id ? { ...h, status: 'ACCEPTED' } : h))
      );
      alert(`Handover ${id} accepted and settled into cash ledger.`);
    } catch (err: any) {
      alert(`Failed to accept handover ${id}: ${err?.message || 'Server error'}`);
    }
  };

  // Convert retailers and orders for RouteFlowWebMap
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
          onClick={() => handleTabClick('pulse')}
          className={`flex-1 min-w-[120px] py-2.5 px-3 rounded-xl text-xs font-bold transition flex items-center justify-center gap-1.5 cursor-pointer ${
            subTab === 'pulse'
              ? 'bg-purple-600 text-white shadow-xs'
              : 'text-slate-600 hover:bg-slate-100'
          }`}
        >
          <Building className="w-4 h-4" />
          <span>Operations Pulse</span>
        </button>

        <button
          onClick={() => handleTabClick('routes')}
          className={`flex-1 min-w-[120px] py-2.5 px-3 rounded-xl text-xs font-bold transition flex items-center justify-center gap-1.5 cursor-pointer ${
            subTab === 'routes'
              ? 'bg-purple-600 text-white shadow-xs'
              : 'text-slate-600 hover:bg-slate-100'
          }`}
        >
          <Route className="w-4 h-4" />
          <span>Routes & Map</span>
        </button>

        <button
          onClick={() => handleTabClick('approvals')}
          className={`flex-1 min-w-[120px] py-2.5 px-3 rounded-xl text-xs font-bold transition flex items-center justify-center gap-1.5 cursor-pointer ${
            subTab === 'approvals'
              ? 'bg-purple-600 text-white shadow-xs'
              : 'text-slate-600 hover:bg-slate-100'
          }`}
        >
          <ShieldCheck className="w-4 h-4" />
          <span>Approvals ({pendingApprovals.length})</span>
        </button>

        <button
          onClick={() => handleTabClick('schemes')}
          className={`flex-1 min-w-[120px] py-2.5 px-3 rounded-xl text-xs font-bold transition flex items-center justify-center gap-1.5 cursor-pointer ${
            subTab === 'schemes'
              ? 'bg-purple-600 text-white shadow-xs'
              : 'text-slate-600 hover:bg-slate-100'
          }`}
        >
          <Tag className="w-4 h-4" />
          <span>Trade Schemes ({schemesList.filter((s) => s.active).length})</span>
        </button>

        <button
          onClick={() => handleTabClick('handovers')}
          className={`flex-1 min-w-[120px] py-2.5 px-3 rounded-xl text-xs font-bold transition flex items-center justify-center gap-1.5 cursor-pointer ${
            subTab === 'handovers'
              ? 'bg-purple-600 text-white shadow-xs'
              : 'text-slate-600 hover:bg-slate-100'
          }`}
        >
          <Wallet className="w-4 h-4" />
          <span>Cash Settlements</span>
        </button>

        <button
          onClick={() => handleTabClick('reports')}
          className={`flex-1 min-w-[120px] py-2.5 px-3 rounded-xl text-xs font-bold transition flex items-center justify-center gap-1.5 cursor-pointer ${
            subTab === 'reports'
              ? 'bg-purple-600 text-white shadow-xs'
              : 'text-slate-600 hover:bg-slate-100'
          }`}
        >
          <DollarSign className="w-4 h-4" />
          <span>Khata Ledger</span>
        </button>
      </div>

      {/* 1. OPERATIONS PULSE VIEW */}
      {subTab === 'pulse' && (
        <div className="space-y-4">
          <div className="bg-gradient-to-r from-purple-900 to-indigo-950 rounded-2xl p-5 text-white shadow-sm space-y-4">
            <div className="flex items-center justify-between">
              <div>
                <span className="text-[10px] font-extrabold uppercase tracking-wide bg-purple-500/20 text-purple-300 px-2 py-0.5 rounded-full border border-purple-400/30">
                  Distributor Owner Control Room
                </span>
                <h3 className="text-xl font-black mt-1">Sovereign Daily Operations Pulse</h3>
              </div>
              <span className="text-xs text-purple-200">Live D1 Connected</span>
            </div>

            <div className="grid grid-cols-2 sm:grid-cols-4 gap-3 pt-1">
              <div className="bg-white/10 rounded-xl p-3 border border-white/10">
                <span className="text-[11px] text-purple-200 block">Delivered Sales</span>
                <span className="text-lg font-black text-white mt-0.5 block">
                  ₹{deliveredSalesTotal.toFixed(0)}
                </span>
              </div>
              <div className="bg-white/10 rounded-xl p-3 border border-white/10">
                <span className="text-[11px] text-purple-200 block">Pending Approvals</span>
                <span className="text-lg font-black text-amber-300 mt-0.5 block">
                  {pendingApprovals.length} Orders
                </span>
              </div>
              <div className="bg-white/10 rounded-xl p-3 border border-white/10">
                <span className="text-[11px] text-purple-200 block">Retailer Khata</span>
                <span className="text-lg font-black text-rose-300 mt-0.5 block">
                  ₹{totalReceivables.toFixed(0)}
                </span>
              </div>
              <div className="bg-white/10 rounded-xl p-3 border border-white/10">
                <span className="text-[11px] text-purple-200 block">Delivery Trucks</span>
                <span className="text-lg font-black text-emerald-300 mt-0.5 block">
                  {fleet.length} Active
                </span>
              </div>
            </div>
          </div>

          {/* Quick Approvals Card */}
          <div className="bg-white rounded-2xl border border-slate-200 p-4 shadow-xs">
            <h4 className="text-xs font-bold text-slate-900 uppercase tracking-wider mb-3">
              Orders Requiring Authorization ({pendingApprovals.length})
            </h4>

            {pendingApprovals.length === 0 ? (
              <p className="text-xs text-slate-400 py-3 text-center">
                All submitted orders are authorized.
              </p>
            ) : (
              <div className="divide-y divide-slate-100">
                {pendingApprovals.map((o) => (
                  <div key={o.id} className="py-3 flex items-center justify-between text-xs">
                    <div>
                      <span className="font-bold text-slate-900 block">{o.retailerName}</span>
                      <span className="text-slate-400">
                        {o.orderCode} • ₹{o.totalAmountRupees.toFixed(2)}
                      </span>
                    </div>
                    <div className="flex gap-2">
                      <button
                        onClick={() => handleRejectOrder(o.id)}
                        className="px-2.5 py-1 text-rose-600 bg-rose-50 hover:bg-rose-100 rounded-lg font-bold cursor-pointer"
                      >
                        Reject
                      </button>
                      <button
                        onClick={() => handleApproveOrder(o.id)}
                        className="px-3 py-1 text-white bg-purple-600 hover:bg-purple-700 rounded-lg font-bold cursor-pointer"
                      >
                        Authorize
                      </button>
                    </div>
                  </div>
                ))}
              </div>
            )}
          </div>
        </div>
      )}

      {/* 2. ROUTE & BEAT CONTROL WITH INTERACTIVE GPS MAP */}
      {subTab === 'routes' && (
        <div className="space-y-4">
          <div className="bg-white rounded-2xl border border-slate-200 p-5 shadow-xs space-y-4">
            <div className="flex flex-col sm:flex-row sm:items-center justify-between gap-3">
              <div>
                <h3 className="text-base font-black text-slate-900">Route & Beat Operational Control</h3>
                <p className="text-xs text-slate-500">
                  Interactive GPS map, salesperson beat reassignments, and store sequence optimization.
                </p>
              </div>
              <div className="flex items-center gap-2">
                <span className="text-xs font-bold text-slate-600 bg-slate-100 px-3 py-1.5 rounded-xl border border-slate-200">
                  {retailers.length} Shops Geocoded
                </span>
              </div>
            </div>

            {/* Embedded Live Leaflet Map */}
            <div className="pt-1">
              <RouteFlowWebMap
                retailers={webMapRetailers}
                orders={webMapOrders}
                height="460px"
                onSelectRetailer={(r) => {
                  alert(`Selected Retailer: ${r.name}\nBeat: ${r.beatId || 'Mandore'}\nOutstanding: ₹${((r.outstandingAmountPaise || 0) / 100).toFixed(2)}`);
                }}
              />
            </div>

            {/* Beat Route Cards */}
            <div className="grid grid-cols-1 md:grid-cols-2 gap-3 pt-2">
              {routesList.map((route) => (
                <div key={route.id} className="border border-slate-200 rounded-xl p-4 space-y-3 hover:border-purple-300 transition shadow-2xs">
                  <div className="flex items-start justify-between">
                    <div>
                      <span className="font-extrabold text-slate-900 text-sm block">{route.name}</span>
                      <span className="text-[11px] text-slate-400">{route.code} • Scheduled: {route.day}</span>
                    </div>
                    <span className={`px-2 py-0.5 rounded-full text-[10px] font-extrabold ${route.status === 'PUBLISHED' ? 'bg-emerald-100 text-emerald-800' : 'bg-slate-100 text-slate-700'}`}>
                      {route.status}
                    </span>
                  </div>

                  <div className="bg-slate-50 rounded-lg p-2.5 text-xs grid grid-cols-2 gap-2 text-slate-600">
                    <div><strong className="text-slate-800">Assigned Rep:</strong> {route.rep}</div>
                    <div><strong className="text-slate-800">Delivery Van:</strong> {route.van}</div>
                    <div><strong className="text-slate-800">Coverage:</strong> {route.shops} Retailers</div>
                    <div><strong className="text-slate-800">Road Distance:</strong> ~8.4 km</div>
                  </div>

                  <div className="flex gap-2 pt-1">
                    <button
                      onClick={() => {
                        setActiveReassignRoute(route);
                        setSelectedRep(route.rep);
                      }}
                      className="flex-1 py-1.5 px-2 bg-slate-100 hover:bg-slate-200 text-slate-800 rounded-lg text-xs font-bold flex items-center justify-center gap-1 cursor-pointer transition"
                    >
                      <Shuffle className="w-3.5 h-3.5 text-purple-600" />
                      <span>Reassign Rep</span>
                    </button>
                    <button
                      onClick={() => alert(`Route optimization is not connected to a live server route ID for ${route.name}. Use POST /planned-routes/:id/recalculate-geometry for saved server routes.`)}
                      className="flex-1 py-1.5 px-2 bg-purple-50 hover:bg-purple-100 text-purple-700 rounded-lg text-xs font-bold flex items-center justify-center gap-1 cursor-pointer transition"
                    >
                      <Route className="w-3.5 h-3.5" />
                      <span>Optimize Sequence</span>
                    </button>
                  </div>
                </div>
              ))}
            </div>
          </div>
        </div>
      )}

      {/* 3. WHOLESALE SCHEMES & VOLUME DISCOUNTS */}
      {subTab === 'schemes' && (
        <div className="bg-white rounded-2xl border border-slate-200 p-5 shadow-xs space-y-4">
          <div className="flex items-center justify-between">
            <div>
              <h3 className="text-base font-black text-slate-900">Wholesale Trade Schemes & Discounts</h3>
              <p className="text-xs text-slate-500">Configure promotional volume discounts (Buy 10 Peti Get 1 Free) and spot payment cash discounts.</p>
            </div>
            <button
              onClick={() => setShowAddSchemeModal(true)}
              className="px-3.5 py-2 bg-purple-600 hover:bg-purple-700 text-white rounded-xl text-xs font-bold transition flex items-center gap-1.5 cursor-pointer shadow-xs"
            >
              <Plus className="w-4 h-4" />
              <span>+ Add Scheme</span>
            </button>
          </div>

          <div className="grid grid-cols-1 sm:grid-cols-2 gap-3 pt-2">
            {schemesList.map((s) => (
              <div key={s.id} className="border border-slate-200 rounded-xl p-4 space-y-2 hover:border-purple-300 transition shadow-2xs">
                <div className="flex items-start justify-between">
                  <div className="flex items-center gap-2">
                    <span className="p-2 bg-purple-50 text-purple-600 rounded-lg">
                      <Tag className="w-4 h-4" />
                    </span>
                    <div>
                      <h4 className="font-bold text-slate-900 text-xs">{s.name}</h4>
                      <span className="text-[10px] text-purple-600 font-extrabold">{s.type}</span>
                    </div>
                  </div>
                  <span className={`px-2 py-0.5 rounded-full text-[10px] font-extrabold ${s.active ? 'bg-emerald-100 text-emerald-800' : 'bg-slate-100 text-slate-500'}`}>
                    {s.active ? 'Active' : 'Disabled'}
                  </span>
                </div>
                <p className="text-xs text-slate-500">{s.desc}</p>
                <div className="pt-2 flex items-center justify-between text-xs border-t border-slate-100">
                  <span className="text-slate-400 font-medium text-[11px]">Target: {s.tag}</span>
                  <button
                    onClick={() => handleToggleScheme(s.id)}
                    className={`text-xs font-bold cursor-pointer transition ${
                      s.active ? 'text-rose-600 hover:text-rose-800' : 'text-emerald-600 hover:text-emerald-800'
                    }`}
                  >
                    {s.active ? 'Deactivate' : 'Activate Scheme'}
                  </button>
                </div>
              </div>
            ))}
          </div>
        </div>
      )}

      {/* 4. APPROVALS INBOX */}
      {subTab === 'approvals' && (
        <div className="bg-white rounded-2xl border border-slate-200 p-5 shadow-xs space-y-3">
          <h3 className="text-base font-black text-slate-900">Approvals Inbox</h3>
          <div className="space-y-3">
            {orders.map((ord) => (
              <div key={ord.id} className="border border-slate-200 rounded-xl p-3.5 flex items-center justify-between text-xs">
                <div>
                  <div className="flex items-center gap-2">
                    <span className="font-extrabold text-blue-700">{ord.orderCode}</span>
                    <span className="px-2 py-0.5 rounded-full bg-slate-100 font-bold">{ord.status}</span>
                  </div>
                  <h4 className="font-bold text-slate-900 mt-1">{ord.retailerName}</h4>
                  <span className="text-slate-500">₹{ord.totalAmountRupees.toFixed(2)}</span>
                </div>

                {ord.status === 'SUBMITTED' && (
                  <div className="flex gap-2">
                    <button
                      onClick={() => handleRejectOrder(ord.id)}
                      className="px-3 py-1.5 text-rose-600 bg-rose-50 hover:bg-rose-100 rounded-lg font-bold cursor-pointer"
                    >
                      Reject
                    </button>
                    <button
                      onClick={() => handleApproveOrder(ord.id)}
                      className="px-3.5 py-1.5 text-white bg-purple-600 hover:bg-purple-700 rounded-lg font-bold cursor-pointer"
                    >
                      Approve
                    </button>
                  </div>
                )}
              </div>
            ))}
          </div>
        </div>
      )}

      {/* 5. CASH SETTLEMENTS */}
      {subTab === 'handovers' && (
        <div className="bg-white rounded-2xl border border-slate-200 p-5 shadow-xs space-y-3">
          <h3 className="text-base font-black text-slate-900">Cash Settlements & Reconciliation</h3>
          <div className="divide-y divide-slate-100 text-xs">
            {handovers.map((h) => (
              <div key={h.id} className="py-3 flex items-center justify-between">
                <div>
                  <span className="font-bold text-slate-900 block">{h.driverName} ({h.truckPlate})</span>
                  <span className="text-slate-400">{h.timestamp}</span>
                </div>
                <div className="flex items-center gap-3">
                  <span className="font-black text-emerald-700">₹{h.submittedRupees.toFixed(2)}</span>
                  {h.status === 'PENDING' ? (
                    <button
                      onClick={() => handleAcceptHandover(h.id)}
                      className="px-3 py-1.5 bg-emerald-600 hover:bg-emerald-700 text-white rounded-lg font-bold cursor-pointer"
                    >
                      Accept Cash
                    </button>
                  ) : (
                    <span className="text-emerald-700 font-bold bg-emerald-50 px-2 py-0.5 rounded">
                      Settled
                    </span>
                  )}
                </div>
              </div>
            ))}
          </div>
        </div>
      )}

      {/* 6. REPORTS & KHATA */}
      {subTab === 'reports' && (
        <div className="bg-white rounded-2xl border border-slate-200 p-5 shadow-xs space-y-3">
          <h3 className="text-base font-black text-slate-900">Retailer Khata Receivables Ledger</h3>
          <div className="divide-y divide-slate-100 text-xs">
            {retailers.map((r) => (
              <div key={r.id} className="py-2.5 flex items-center justify-between">
                <div>
                  <span className="font-bold text-slate-900 block">{r.name}</span>
                  <span className="text-slate-400">{r.beat}</span>
                </div>
                <div className="text-right">
                  <span className="font-black text-rose-600 block">₹{r.outstandingBalanceRupees.toFixed(2)}</span>
                  <span className="text-[10px] text-slate-400">Limit: ₹{r.creditLimitRupees}</span>
                </div>
              </div>
            ))}
          </div>
        </div>
      )}

      {/* MODAL: REASSIGN SALES REP */}
      {activeReassignRoute && (
        <div className="fixed inset-0 z-50 bg-black/60 backdrop-blur-xs flex items-center justify-center p-4">
          <div className="bg-white rounded-2xl max-w-md w-full p-5 shadow-xl border border-slate-200 space-y-4">
            <div className="flex items-center justify-between">
              <div>
                <h3 className="text-sm font-black text-slate-900">Reassign Beat Route Rep</h3>
                <p className="text-xs text-slate-500">{activeReassignRoute.name} ({activeReassignRoute.code})</p>
              </div>
              <button
                onClick={() => setActiveReassignRoute(null)}
                className="text-slate-400 hover:text-slate-600 p-1 font-bold cursor-pointer"
              >
                ✕
              </button>
            </div>

            <div className="space-y-3 text-xs">
              <div>
                <label className="font-bold text-slate-700 block mb-1">Select Field Sales Representative</label>
                <select
                  value={selectedRep}
                  onChange={(e) => setSelectedRep(e.target.value)}
                  className="w-full px-3 py-2 bg-slate-50 border border-slate-200 rounded-xl font-bold"
                >
                  <option value="Rakesh Kumar">Rakesh Kumar (Primary Beat Rep)</option>
                  <option value="Dinesh Sharma">Dinesh Sharma (Senior Sales)</option>
                  <option value="Suresh Yadav">Suresh Yadav (Van Sales)</option>
                  <option value="Manoj Kumar">Manoj Kumar (Area Executive)</option>
                </select>
              </div>

              <div className="p-3 bg-purple-50 rounded-xl text-purple-900 border border-purple-200 text-[11px]">
                Notice: Reassigning will transfer order booking permissions and morning beat sequence to the selected representative immediately.
              </div>

              <div className="flex items-center justify-end gap-2 pt-2 border-t border-slate-100">
                <button
                  type="button"
                  onClick={() => setActiveReassignRoute(null)}
                  className="px-4 py-2 text-slate-600 font-bold"
                >
                  Cancel
                </button>
                <button
                  type="button"
                  onClick={handleSaveRepReassign}
                  className="px-5 py-2 bg-purple-600 hover:bg-purple-700 text-white rounded-xl font-bold"
                >
                  Save Assignment
                </button>
              </div>
            </div>
          </div>
        </div>
      )}

      {/* MODAL: ADD WHOLESALE SCHEME */}
      {showAddSchemeModal && (
        <div className="fixed inset-0 z-50 bg-black/60 backdrop-blur-xs flex items-center justify-center p-4">
          <div className="bg-white rounded-2xl max-w-md w-full p-5 shadow-xl border border-slate-200 space-y-4">
            <div className="flex items-center justify-between">
              <div>
                <h3 className="text-sm font-black text-slate-900">Add Wholesale Trade Scheme</h3>
                <p className="text-xs text-slate-500">Configure promotional discount or volume break</p>
              </div>
              <button
                onClick={() => setShowAddSchemeModal(false)}
                className="text-slate-400 hover:text-slate-600 p-1 font-bold cursor-pointer"
              >
                ✕
              </button>
            </div>

            <form onSubmit={handleCreateScheme} className="space-y-3 text-xs">
              <div>
                <label className="font-bold text-slate-700 block mb-1">Scheme Name *</label>
                <input
                  type="text"
                  required
                  placeholder="e.g. Buy 12 Boxes Get 1 Box Free"
                  value={newSchemeName}
                  onChange={(e) => setNewSchemeName(e.target.value)}
                  className="w-full px-3 py-2 bg-slate-50 border border-slate-200 rounded-xl"
                />
              </div>

              <div>
                <label className="font-bold text-slate-700 block mb-1">Scheme Type *</label>
                <select
                  value={newSchemeType}
                  onChange={(e) => setNewSchemeType(e.target.value)}
                  className="w-full px-3 py-2 bg-slate-50 border border-slate-200 rounded-xl"
                >
                  <option value="Buy X Get Y Free">Buy X Get Y Free</option>
                  <option value="Cash Discount">Spot Cash / UPI Discount (%)</option>
                  <option value="Volume Price Break">Volume Slab Tier Break</option>
                  <option value="Flat Discount">Flat Value / Percentage Discount</option>
                </select>
              </div>

              <div>
                <label className="font-bold text-slate-700 block mb-1">Terms & Details</label>
                <textarea
                  rows={2}
                  placeholder="e.g. Applicable on all Namkeen Master Petis booked this week"
                  value={newSchemeDesc}
                  onChange={(e) => setNewSchemeDesc(e.target.value)}
                  className="w-full px-3 py-2 bg-slate-50 border border-slate-200 rounded-xl"
                />
              </div>

              <div>
                <label className="font-bold text-slate-700 block mb-1">Target Market Badge</label>
                <input
                  type="text"
                  placeholder="e.g. Mandore Beat or Spot Cash"
                  value={newSchemeTag}
                  onChange={(e) => setNewSchemeTag(e.target.value)}
                  className="w-full px-3 py-2 bg-slate-50 border border-slate-200 rounded-xl"
                />
              </div>

              <div className="flex items-center justify-end gap-2 pt-2 border-t border-slate-100">
                <button
                  type="button"
                  onClick={() => setShowAddSchemeModal(false)}
                  className="px-4 py-2 text-slate-600 font-bold"
                >
                  Cancel
                </button>
                <button
                  type="submit"
                  className="px-5 py-2 bg-purple-600 hover:bg-purple-700 text-white rounded-xl font-bold shadow-xs"
                >
                  Publish Scheme
                </button>
              </div>
            </form>
          </div>
        </div>
      )}
    </div>
  );
}
