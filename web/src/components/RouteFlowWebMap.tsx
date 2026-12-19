'use client';

import React, { useEffect, useRef, useState, useMemo } from 'react';
import {
  MapPin,
  Navigation,
  ZoomIn,
  ZoomOut,
  Layers,
  Search,
  ShoppingCart,
  ArrowRight,
  TrendingUp,
  AlertTriangle,
  Truck,
  CheckCircle2,
  Store,
  RefreshCw,
} from 'lucide-react';

export interface WebMapRetailer {
  id: string;
  name: string;
  beat_id?: string;
  beatId?: string;
  address?: string;
  contact_number?: string;
  contactNumber?: string;
  latitude?: number | null;
  longitude?: number | null;
  credit_limit_paise?: number;
  creditLimitPaise?: number;
  outstanding_amount_paise?: number;
  outstandingAmountPaise?: number;
}

export interface WebMapOrder {
  id: string;
  retailer_id: string;
  retailer_name?: string;
  total_amount_paise?: number;
  total_amount?: number;
  status: string;
}

interface RouteFlowWebMapProps {
  retailers: WebMapRetailer[];
  orders?: WebMapOrder[];
  onSelectRetailer?: (retailer: WebMapRetailer) => void;
  onBookOrder?: (retailer: WebMapRetailer) => void;
  onView360?: (retailerId: string) => void;
  lang?: 'en' | 'hi';
  className?: string;
  height?: string;
}

// Sensible reference coordinates for unanchored demo stores
const DEFAULT_FALLBACK_COORDINATES = [
  { lat: 26.2804, lng: 73.0205, area: 'Mandore Road, Jodhpur' },
  { lat: 26.2915, lng: 73.0340, area: 'Sojati Gate, Jodhpur' },
  { lat: 26.3050, lng: 73.0420, area: 'Paota Sub-Market, Jodhpur' },
  { lat: 26.2680, lng: 73.0410, area: 'Ratanada Commercial, Jodhpur' },
  { lat: 26.2750, lng: 72.9980, area: 'Sardarpura Sector 12, Jodhpur' },
  { lat: 30.7398, lng: 76.7827, area: 'Sector 17-C, Chandigarh' },
];

export type MapProvider = 'google_streets' | 'google_satellite' | 'google_terrain' | 'osm';

const MAP_TILES: Record<MapProvider, { url: string; subdomains?: string[]; attribution: string; maxZoom: number }> = {
  google_streets: {
    url: 'https://mt{s}.google.com/vt/lyrs=m&x={x}&y={y}&z={z}',
    subdomains: ['0', '1', '2', '3'],
    attribution: '&copy; Google Maps',
    maxZoom: 20,
  },
  google_satellite: {
    url: 'https://mt{s}.google.com/vt/lyrs=y&x={x}&y={y}&z={z}',
    subdomains: ['0', '1', '2', '3'],
    attribution: '&copy; Google Maps Satellite Imagery',
    maxZoom: 20,
  },
  google_terrain: {
    url: 'https://mt{s}.google.com/vt/lyrs=p&x={x}&y={y}&z={z}',
    subdomains: ['0', '1', '2', '3'],
    attribution: '&copy; Google Maps Terrain',
    maxZoom: 20,
  },
  osm: {
    url: 'https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png',
    subdomains: ['a', 'b', 'c'],
    attribution: '&copy; OpenStreetMap contributors',
    maxZoom: 19,
  },
};

function decodePolyline(encoded: string): [number, number][] {
  const points: [number, number][] = [];
  let index = 0;
  const len = encoded.length;
  let lat = 0;
  let lng = 0;

  while (index < len) {
    let b: number;
    let shift = 0;
    let result = 0;
    do {
      b = encoded.charCodeAt(index++) - 63;
      result |= (b & 0x1f) << shift;
      shift += 5;
    } while (b >= 0x20);
    const dlat = ((result & 1) !== 0 ? ~(result >> 1) : (result >> 1));
    lat += dlat;

    shift = 0;
    result = 0;
    do {
      b = encoded.charCodeAt(index++) - 63;
      result |= (b & 0x1f) << shift;
      shift += 5;
    } while (b >= 0x20);
    const dlng = ((result & 1) !== 0 ? ~(result >> 1) : (result >> 1));
    lng += dlng;

    points.push([lat / 1e5, lng / 1e5]);
  }
  return points;
}

const VERIFIED_BEAT_BASELINES: Record<string, string> = {
  route_sardarpura_02: 'mek_D_dr|LABOTu@TmDhAe@eB[qAAC[uASu@[gACI]sAOm@Qm@[mAQs@Qm@AC]kAa@sAa@{AOi@Og@YcAiC|@YJ}@\\CGg@mBk@yBi@qBACsAf@YeAaA`@oAf@MFp@~BPl@MDi@gB[iA_@qAm@{BQi@Us@a@sAi@V',
  route_nai_sadak_01: 'epm_Duwt|Lg@`@SRo@Rs@TiB`@Eq@[g@ASK}AAYASG[EUA{@I]CIGw@Mw@Kc@SeAKT[R_@\\QJ]BgAD[@IDWPWJoA^WFCm@IsA@KHcA?IAc@uAJCU?@CBC@C?C?CACCUFIBw@NC@AB?FABA?Y@EcBAaAAG?i@Ak@aALa@HaANALCJGHIDIBK?ICIGEICK?K@KBIFGHEHAJ?HBFFDFlASVEDA|@QAk@E_BEuACm@OsCGkAc@O{@@[?i@H[@o@@}@?Y?S?u@?Y?YIc@KSKA?EZ?FA`AA`B',
  route_mandore_01: 'mtr_Dgry|L?a@HwBp@@Z@Z@r@Bx@BP?DcADcAfBb@h@F^AJTTtALj@Px@Nh@r@fCHd@D^?b@IbBKdBG~@CxA?~BB^DNJNpFhE~@|@RN`AhAj@h@`Az@`A~@XT\\Pd@Ph@Jn@FATYEe@Io@MYMYQyAuAiAaAm@m@gAaASM_CqBqDuCUO[Q_EkB{DuBkFoCqBaAg@Ui@UoAc@_AYOGSG}Bu@iDiAeBi@k@Mc@Ig@GUA]@G@GAGEEEi@Oq@Gi@Es@?o@DaAFaDb@kATgCh@uBZUBwBVkANs@J_@JOFMHWNgBnAcAt@IHKJGMGc@AICIIk@Ea@IgAGg@AGAGGMM[}@aBEGCKCEAEIWEIAECCAEACwEmDk@_@k@a@SOUMUMQIMAGCGCgAk@y@a@i@UIGG?I?ICOC}Cm@[EoCc@k@KC?c@Gw@M}BYa@EA`A?XAx@AnA?N?THhAHr@{@Tw@Ze@TwAx@qAv@YPa@ToBnAiBdAaBdAq@b@o@b@m@^c@VmAt@MJaBhA}@d@]NODQBi@FuANcARs@FYDcBVKEMA_@Ha@Bc@@O@UD_Bp@mAb@KDmAf@OFeA`@k@TUDkBb@e@L_AVi@NyAUQCASE?[CI@{A@c@RUDq@OiBs@w@m@SNUNS@yACe@?_ACK@I?OF{@K?Y@m@AEEEqCeBOQsAaBgAeBY]a@a@_@W{@UoA[i@I}Ac@g@WMQGFKHEDUz@AHSv@',
  route_paota_01: '}|n_Dggw|LEgApA@N?^Fj@FF@d@BnAD?iAD}ALuFCk@CS@QZuF\\uGPu@GECEAGu@AyBDiAFyAB[?_BD_BDCpCu@@}@D_HTuBH?g@AkBaABm@Di@@A@C@C?C?AAA?c@?W@k@@_@@uENY@uADoADmBB{@DeCJ?[EgAAc@@gAAyAEBMBIK]GkANGE?MAQ?a@Ce@?e@D?C{@C_@Go@AMhAHR@F@',
  route_basni_01: 'msc_Dyfq|LmJwAyApFWx@CLQGBMhBiGlAoEv@oCFSzAqFBIBIxAkFH[dCwIDMDS`AsDCGc@OQGGEIGw@Eu@GcGa@_DWg@CoEYkBQ}Io@yBOuDa@oB|E}AzDuGpPwDtJk@nBMl@YjA[v@_@j@SZk@fAmDzJ}DfKyChI_@lAdDxArCtAhAn@p@ZrEtBfD~AjA}C~DqKbCqGfCwGhB{E|CiId@kAh@}ArDsJ`BkE~@iCz@}Bv@oBJYMYUm@CQAQBMHG??LGL?F@p@RXu@v@uBkE_@}E]qE[qFe@IEyAhBiAfBeAvC_BhEa@lAoDrJ',
  route_ratanada_01: 'azj_Dosw|LHNh@~@fAy@vCoBMQ_@e@IMIKIKQYUGQ?M?MBMDUAQAWEWOMIOEOE[GYEaBOsAKc@Cs@GuAKgAO{@MaB]WI{@S]K_AU_AU_Ck@SGk@O{A_@q@S_Cw@??w@Uc@Ke@I_@Gm@GoBQMAq@Ga@CiAI[AMAe@Ag@AY?]@CDG@G?ECECCG?G?EBGBEDAFAF@DBBD\\?z@@r@DtBNlAHjCT~@L`@F`@JhA^|Bt@rBj@vBf@fAVzA`@rA`@nCn@l@LPBVD`@DXD`BNzAJbCTvALfBN\\@h@Dn@@T?N?\\C`@G\\KjCkA`@On@UNCh@Mj@IRGZGBIBEHGBK@ODSJc@BKPu@H_@XqADUb@mBF_@He@Je@@GLk@d@oBXmAz@gEDOBO@WAs@CeACs@E[KYE@EAEAEEAEAE?G@E@EDEDADAD@D_@?SEqAEcAY}IC}A|A\\rAVHBXDnAVNDb@Jt@NZFf@JaAzGdAI',
  route_shastri_01: 'ymi_Dixq|LUgCUwBM}AvC_@m@cG?MA[@WVi@Xm@BG?KDQHHLJhA`AnDbDj@f@nAlAvArAKLuAsAqAmA}EiELOvAkBbA{A~@uAdAgB^\\',
  route_chopasni_01: 'ivf_Do_l|L`@|ApAjFpBo@`@rAv@zBIDo@Z_Ab@n@`BVr@Vx@Z~@Pd@Xp@FRRl@sB`AUNg@^_BnA}AhAc@Za@b@[j@Wl@Yl@}AdAq@qAUL}CbCaAv@cAt@q@h@uB`BIF_GkJKOqBaD}@wAq@eAwCuEMUmA`A]k@}@wAWa@u@j@^l@DF~BjDb@r@`@n@j@m@t@jAr@hAcA|@s@j@KHUP]PmBXSDsARgAPqAR}Dl@gAN?D?BABABC@C?C?CAACACiEp@w@Jm@LIBI@GDIDKBcANK@AO?CE]M_AIc@CSOy@SiAoBt@gAb@CK',
  route_masuria_01: 'yek_Dcfq|LUSeAy@AACCCCHOJF`Az@v@n@`@^BAFAD@DBDBBD@D?DLJNLLJxC~BdDnCbAz@KNy@hAg@v@UZc@v@}@lAi@z@c@r@UZAB?@?@?@@Bx@p@c@`@k@j@{BrB[V\\fBm@h@OJOHQDeATJd@ZxBHv@Bd@Bh@?j@A\\C\\Ml@UdArAlEBFTr@FLBLd@Nj@PFBp@Tv@TF@|@PVDZFL@H?BAZCTERSFCQj@s@zB',
  route_chd_mohali_01: '_{rzDwussM??OYy@yA|BiBlA_AdDiCRODHnBrDhBFVUz@q@JKNMzGfMbCtErCpFV`@ZNH?DAJ@JBHFDDJNDT?P?JADABJh@Nb@vPl[R\\h@bAHLOLWRKH{@p@QH]RQH{DbBAJ{@f@?DADT`@?J`@n@LVVXNNz@j@\\HnARPDb@JnAVrBlAPZ~ArCpC`FsC|B_@Zg@CoDM',
  route_chd_sec35_43: '__ozDwensMLTxBeB|@bBl@g@z@~AfCvEn@jA~AzCXj@hAtBv@vAl@g@b@_@NMHPXf@HPDHhOhXj@dAJRRZRP^NV?TFNJLPHTBT?RCn@@VDNDLRf@FNR`@vAjCrFdKPZbAnBr@hAh@~@MPKJ{@p@iB|A',
  route_chd_mohali: 'ualzDklfsMQNf@z@nCvEz@`BhEvH~CaC?\\?|C@zABdA@h@Dt@BHBDFB|E@B?@?v@@RCHC`@WHGx@YJFFHFTHZFh@~AxCp@jAnEbIf@`AR\\V^F?HJV^NXrA`CTb@h@~@Xh@p@e@n@pAz@q@`Aw@^YDE',
};

export default function RouteFlowWebMap({
  retailers = [],
  orders = [],
  onSelectRetailer,
  onBookOrder,
  onView360,
  lang = 'en',
  className = '',
  height = '600px',
}: RouteFlowWebMapProps) {
  const mapContainerRef = useRef<HTMLDivElement>(null);
  const mapInstanceRef = useRef<any>(null);
  const tileLayerRef = useRef<any>(null);
  const markersLayerGroupRef = useRef<any>(null);
  const polylinesLayerGroupRef = useRef<any>(null);

  const [isClient, setIsClient] = useState(false);
  const [mapProvider, setMapProvider] = useState<MapProvider>('google_streets');
  const [filterMode, setFilterMode] = useState<'all' | 'delivery' | 'overdue'>('all');
  const [selectedRouteId, setSelectedRouteId] = useState<string>('all');
  const [searchQuery, setSearchQuery] = useState('');
  const [selectedRetailer, setSelectedRetailer] = useState<WebMapRetailer | null>(null);

  const BEAT_ROUTES = [
    { id: 'all', name: 'All Routes', code: 'JDH-ALL', color: '#0F172A' },
    { id: 'route_sardarpura_02', name: 'Sardarpura Beat', code: 'JDH-SAR-01', color: '#E11D48' },
    { id: 'route_nai_sadak_01', name: 'Nai Sadak & Sojati', code: 'JDH-NAI-01', color: '#2563EB' },
    { id: 'route_mandore_01', name: 'Mandore Mandi', code: 'JDH-MAN-01', color: '#059669' },
    { id: 'route_paota_01', name: 'Paota Circle', code: 'JDH-PAO-01', color: '#D97706' },
    { id: 'route_basni_01', name: 'Basni Industrial', code: 'JDH-BAS-01', color: '#7C3AED' },
    { id: 'route_ratanada_01', name: 'Ratanada Defense', code: 'JDH-RAT-01', color: '#0284C7' },
    { id: 'route_shastri_01', name: 'Shastri Nagar', code: 'JDH-SHA-01', color: '#DB2777' },
    { id: 'route_chopasni_01', name: 'Chopasni & Pal', code: 'JDH-PAL-01', color: '#0D9488' },
    { id: 'route_masuria_01', name: 'Masuria Olympic', code: 'JDH-MAS-01', color: '#EA580C' },
  ];

  function resolveShopRoute(r: WebMapRetailer): string {
    const text = `${r.name || ''} ${r.address || ''} ${r.beat_id || ''}`.toLowerCase();
    if (text.includes('mandore') || text.includes('mandi') || text.includes('bhadwasiya')) return 'route_mandore_01';
    if (text.includes('paota') || text.includes('court') || text.includes('mahamandir')) return 'route_paota_01';
    if (text.includes('ratanada') || text.includes('defense') || text.includes('air force')) return 'route_ratanada_01';
    if (text.includes('shastri') || text.includes('medical') || text.includes('hospital')) return 'route_shastri_01';
    if (text.includes('chopasni') || text.includes('pal road') || text.includes('housing board')) return 'route_chopasni_01';
    if (text.includes('masuria') || text.includes('olympic') || text.includes('balaji')) return 'route_masuria_01';
    if (text.includes('basni') || text.includes('heavy industrial')) return 'route_basni_01';
    if (text.includes('nai sadak') || text.includes('sojati') || text.includes('tripolia') || text.includes('ghanta')) return 'route_nai_sadak_01';
    if (text.includes('sardarpura') || text.includes('c-road') || text.includes('b-road') || text.includes('nehru')) return 'route_sardarpura_02';
    return 'route_sardarpura_02';
  }

  useEffect(() => {
    setIsClient(true);
  }, []);

  // Compute geocoded retailer items
  const geocodedRetailers = useMemo(() => {
    return retailers.map((r, index) => {
      const explicitLat = r.latitude != null && !isNaN(r.latitude) && r.latitude !== 0 ? r.latitude : null;
      const explicitLng = r.longitude != null && !isNaN(r.longitude) && r.longitude !== 0 ? r.longitude : null;

      if (explicitLat != null && explicitLng != null) {
        return { ...r, finalLat: explicitLat, finalLng: explicitLng, isEstimate: false };
      }

      // Hash-based deterministic distribution over beat area
      const fallback = DEFAULT_FALLBACK_COORDINATES[index % DEFAULT_FALLBACK_COORDINATES.length];
      return {
        ...r,
        finalLat: fallback.lat + ((index % 3) - 1) * 0.003,
        finalLng: fallback.lng + (((index + 1) % 3) - 1) * 0.003,
        isEstimate: true,
      };
    });
  }, [retailers]);

  // Delivery stops from active out-for-delivery orders
  const activeDeliveryStops = useMemo(() => {
    const deliveryOrders = orders.filter(
      (o) => o.status === 'OUT_FOR_DELIVERY' || o.status === 'ASSIGNED_TO_TRIP' || o.status === 'PACKED'
    );
    return deliveryOrders.map((order, idx) => {
      const match = geocodedRetailers.find((r) => r.id === order.retailer_id);
      return {
        order,
        retailer: match,
        stopSequence: idx + 1,
        lat: match ? match.finalLat : 26.2804,
        lng: match ? match.finalLng : 73.0205,
      };
    });
  }, [orders, geocodedRetailers]);

  // Filtered retailers based on tab, route, and search
  const filteredRetailers = useMemo(() => {
    return geocodedRetailers.filter((r) => {
      const matchesSearch =
        searchQuery.trim() === '' ||
        r.name.toLowerCase().includes(searchQuery.toLowerCase()) ||
        (r.address && r.address.toLowerCase().includes(searchQuery.toLowerCase())) ||
        (r.beat_id && r.beat_id.toLowerCase().includes(searchQuery.toLowerCase()));

      if (!matchesSearch) return false;

      if (selectedRouteId !== 'all') {
        if (resolveShopRoute(r) !== selectedRouteId) return false;
      }

      const outstanding = r.outstanding_amount_paise ?? r.outstandingAmountPaise ?? 0;
      const creditLimit = r.credit_limit_paise ?? r.creditLimitPaise ?? 0;

      if (filterMode === 'overdue') {
        return outstanding > 0 && (creditLimit > 0 ? outstanding > creditLimit : true);
      }
      if (filterMode === 'delivery') {
        return activeDeliveryStops.some((s) => s.retailer?.id === r.id);
      }
      return true;
    });
  }, [geocodedRetailers, searchQuery, filterMode, selectedRouteId, activeDeliveryStops]);

  // Initialize Leaflet Map
  useEffect(() => {
    if (!isClient || !mapContainerRef.current) return;

    let isMounted = true;

    async function initMap() {
      const L = (await import('leaflet')).default;
      // Inject Leaflet CSS dynamically if not present
      if (!document.getElementById('leaflet-css')) {
        const link = document.createElement('link');
        link.id = 'leaflet-css';
        link.rel = 'stylesheet';
        link.href = 'https://unpkg.com/leaflet@1.9.4/dist/leaflet.css';
        document.head.appendChild(link);
      }

      if (!isMounted || !mapContainerRef.current) return;

      // Clean up previous instance if any
      if (mapInstanceRef.current) {
        mapInstanceRef.current.remove();
        mapInstanceRef.current = null;
      }

      // Initial center at Jodhpur Hub
      const defaultCenter: [number, number] = [26.2804, 73.0205];
      const map = L.map(mapContainerRef.current, {
        center: defaultCenter,
        zoom: 13,
        zoomControl: false,
      });

      // High-performance Google Maps / selected raster street tiles
      const cfg = MAP_TILES[mapProvider];
      const initialTileLayer = L.tileLayer(cfg.url, {
        attribution: cfg.attribution,
        maxZoom: cfg.maxZoom,
        subdomains: cfg.subdomains || ['0', '1', '2', '3'],
      }).addTo(map);
      tileLayerRef.current = initialTileLayer;

      // Create Layer Groups
      const polylinesGroup = L.layerGroup().addTo(map);
      const markersGroup = L.layerGroup().addTo(map);

      mapInstanceRef.current = map;
      markersLayerGroupRef.current = markersGroup;
      polylinesLayerGroupRef.current = polylinesGroup;

      renderLayers(L);
    }

    initMap();

    return () => {
      isMounted = false;
      if (mapInstanceRef.current) {
        mapInstanceRef.current.remove();
        mapInstanceRef.current = null;
      }
    };
  }, [isClient]);

  // Switch tile layer whenever mapProvider changes
  useEffect(() => {
    if (!mapInstanceRef.current || !isClient) return;

    async function switchTiles() {
      const L = (await import('leaflet')).default;
      if (tileLayerRef.current && mapInstanceRef.current.hasLayer(tileLayerRef.current)) {
        mapInstanceRef.current.removeLayer(tileLayerRef.current);
      }
      const cfg = MAP_TILES[mapProvider];
      const newLayer = L.tileLayer(cfg.url, {
        attribution: cfg.attribution,
        maxZoom: cfg.maxZoom,
        subdomains: cfg.subdomains || ['0', '1', '2', '3'],
      }).addTo(mapInstanceRef.current);

      tileLayerRef.current = newLayer;

      if (newLayer.bringToBack) {
        newLayer.bringToBack();
      }
    }

    switchTiles();
  }, [mapProvider, isClient]);

  // Update markers and polylines when data or filters change
  useEffect(() => {
    if (!mapInstanceRef.current || !isClient) return;

    async function updateLayers() {
      const L = (await import('leaflet')).default;
      renderLayers(L);
    }

    updateLayers();
  }, [filteredRetailers, activeDeliveryStops, filterMode, selectedRouteId]);

  // Recenter map when beat route changes
  useEffect(() => {
    if (!mapInstanceRef.current || selectedRouteId === 'all') return;
    const beatShops = geocodedRetailers.filter((r) => resolveShopRoute(r) === selectedRouteId);
    if (beatShops.length > 0) {
      const bounds = beatShops.map((s) => [s.finalLat, s.finalLng] as [number, number]);
      mapInstanceRef.current.fitBounds(bounds, { padding: [50, 50], maxZoom: 16 });
    }
  }, [selectedRouteId, geocodedRetailers]);

  const renderLayers = (L: any) => {
    const map = mapInstanceRef.current;
    const markersGroup = markersLayerGroupRef.current;
    const polylinesGroup = polylinesLayerGroupRef.current;

    if (!map || !markersGroup || !polylinesGroup) return;

    markersGroup.clearLayers();
    polylinesGroup.clearLayers();

    const bounds: [number, number][] = [];

    // 1. Draw Multi-Route Polylines for Territory Beat Routes (Verified Road Geometry)
    BEAT_ROUTES.forEach((beat) => {
      if (beat.id === 'all') return;
      const isSelected = selectedRouteId === beat.id;
      // When a route is selected, sales rep works ONLY on that route
      if (selectedRouteId !== 'all' && !isSelected) return;
      const isDimmed = selectedRouteId !== 'all' && !isSelected;

      let linePoints: [number, number][];
      const encoded = VERIFIED_BEAT_BASELINES[beat.id];
      if (encoded) {
        linePoints = decodePolyline(encoded);
      } else {
        const beatShops = geocodedRetailers.filter((r) => resolveShopRoute(r) === beat.id);
        if (beatShops.length === 0) return;
        linePoints = beatShops.map((s) => [s.finalLat, s.finalLng]);
      }
      if (!linePoints || linePoints.length === 0) return;

      const polyline = L.polyline(linePoints, {
        color: beat.color,
        weight: isSelected ? 6 : (isDimmed ? 2 : 4),
        opacity: isSelected ? 0.95 : (isDimmed ? 0.22 : 0.8),
        dashArray: isDimmed ? '4, 4' : undefined,
      });

      polyline.on('click', () => {
        setSelectedRouteId(beat.id);
      });

      polylinesGroup.addLayer(polyline);
    });

    // 1b. Sales Representative Live Guidance Path (to next target shop)
    const salesRepCoords: [number, number] = [26.2845, 73.0162];
    bounds.push(salesRepCoords);
    const targetShop = filteredRetailers.length > 0 ? filteredRetailers[0] : null;
    if (targetShop) {
      const guidanceLine = L.polyline([salesRepCoords, [targetShop.finalLat, targetShop.finalLng]], {
        color: '#1A73E8',
        weight: 4,
        opacity: 0.9,
        dashArray: '6, 6',
      });
      polylinesGroup.addLayer(guidanceLine);
    }

    // 1c. Draw Route Polylines for Active Delivery Stops
    if (activeDeliveryStops.length > 1) {
      const linePoints: [number, number][] = activeDeliveryStops.map((s) => [s.lat, s.lng]);
      const routePolyline = L.polyline(linePoints, {
        color: '#059669',
        weight: 4,
        opacity: 0.85,
        dashArray: '8, 8',
      });
      polylinesGroup.addLayer(routePolyline);
    }

    // 1d. Central FMCG Godown & Depot Marker Pin
    const depotCoords: [number, number] = [26.2485, 73.0180];
    bounds.push(depotCoords);
    const depotHtml = `
      <div style="cursor: pointer; display: flex; flex-direction: column; align-items: center; transform: translate(-50%, -100%);">
        <div style="background: #D97706; color: #FFFFFF; font-size: 10.5px; font-weight: 800; padding: 2px 7px; border-radius: 6px; box-shadow: 0 4px 6px -1px rgba(0,0,0,0.2); white-space: nowrap; margin-bottom: 3px; border: 1px solid #B45309;">
          🏢 Central FMCG Godown & Depot
        </div>
        <div style="width: 28px; height: 28px; background: #D97706; border: 2.5px solid #FFFFFF; border-radius: 50%; box-shadow: 0 4px 10px rgba(217,119,6,0.5); display: flex; align-items: center; justify-content: center; color: white; font-size: 13px;">
          📦
        </div>
      </div>
    `;
    const depotIcon = L.divIcon({ className: 'routeflow-depot-pin', html: depotHtml, iconSize: [0, 0] });
    markersGroup.addLayer(L.marker(depotCoords, { icon: depotIcon, zIndexOffset: 800 }));

    // 1e. Live Sales Representative GPS Location Pin
    const salesRepHtml = `
      <div style="cursor: pointer; display: flex; flex-direction: column; align-items: center; transform: translate(-50%, -100%);">
        <div style="background: #1D4ED8; color: #FFFFFF; font-size: 11px; font-weight: 800; padding: 3px 8px; border-radius: 6px; box-shadow: 0 4px 10px rgba(29,78,216,0.4); white-space: nowrap; margin-bottom: 3px; border: 1.5px solid #60A5FA;">
          🚶 You (Rajesh Bhati - Sales Rep) • LIVE GPS
        </div>
        <div style="position: relative; width: 32px; height: 32px; background: #2563EB; border: 3px solid #FFFFFF; border-radius: 50%; box-shadow: 0 4px 12px rgba(37,99,235,0.6); display: flex; align-items: center; justify-content: center; color: white; font-size: 15px;">
          🚶
        </div>
      </div>
    `;
    const salesRepIcon = L.divIcon({ className: 'routeflow-salesrep-pin', html: salesRepHtml, iconSize: [0, 0] });
    markersGroup.addLayer(L.marker(salesRepCoords, { icon: salesRepIcon, zIndexOffset: 1000 }));

    // 1f. Live Delivery Personnel / Van Pin
    const deliveryVanCoords: [number, number] = [26.2750, 73.0250];
    bounds.push(deliveryVanCoords);
    const deliveryVanHtml = `
      <div style="cursor: pointer; display: flex; flex-direction: column; align-items: center; transform: translate(-50%, -100%);">
        <div style="background: #047857; color: #FFFFFF; font-size: 11px; font-weight: 800; padding: 3px 8px; border-radius: 6px; box-shadow: 0 4px 10px rgba(4,120,87,0.4); white-space: nowrap; margin-bottom: 3px; border: 1.5px solid #34D399;">
          🚚 Kailash (Delivery Van - RJ-19-GA-1234)
        </div>
        <div style="position: relative; width: 32px; height: 32px; background: #059669; border: 3px solid #FFFFFF; border-radius: 50%; box-shadow: 0 4px 12px rgba(5,150,105,0.6); display: flex; align-items: center; justify-content: center; color: white; font-size: 15px;">
          🚚
        </div>
      </div>
    `;
    const deliveryVanIcon = L.divIcon({ className: 'routeflow-deliveryvan-pin', html: deliveryVanHtml, iconSize: [0, 0] });
    markersGroup.addLayer(L.marker(deliveryVanCoords, { icon: deliveryVanIcon, zIndexOffset: 900 }));

    // 2. Render Delivery Stop Pins (with Stop Numbers)
    activeDeliveryStops.forEach((stop) => {
      bounds.push([stop.lat, stop.lng]);
      const stopHtml = `
        <div style="cursor: pointer; display: flex; flex-direction: column; align-items: center; transform: translate(-50%, -100%);">
          <div style="background: #1E293B; color: #FFFFFF; font-size: 11px; font-weight: 700; padding: 2px 8px; border-radius: 6px; box-shadow: 0 4px 6px -1px rgba(0,0,0,0.2); white-space: nowrap; margin-bottom: 3px; border: 1px solid #334155;">
            Stop #${stop.stopSequence} • ${stop.retailer?.name || 'Shop'}
          </div>
          <div style="width: 28px; height: 28px; background: #2563EB; border: 2.5px solid #FFFFFF; border-radius: 50%; box-shadow: 0 4px 10px rgba(37,99,235,0.5); display: flex; align-items: center; justify-content: center; color: white; font-size: 13px; font-weight: 800;">
            ${stop.stopSequence}
          </div>
        </div>
      `;

      const stopIcon = L.divIcon({
        className: 'routeflow-delivery-pin',
        html: stopHtml,
        iconSize: [0, 0],
      });

      const marker = L.marker([stop.lat, stop.lng], { icon: stopIcon });
      marker.on('click', () => {
        if (stop.retailer) {
          setSelectedRetailer(stop.retailer);
          if (onSelectRetailer) onSelectRetailer(stop.retailer);
        }
      });
      markersGroup.addLayer(marker);
    });

    // 3. Render Retailer Pins
    // In overview mode (selectedRouteId === 'all'): Clean map with road lines ONLY (no shop pins!)
    // When a specific route is selected: Reveal shop pins for that route!
    if (selectedRouteId !== 'all') {
      filteredRetailers.forEach((retailer) => {
        // If already shown as active delivery stop, skip duplicating base pin
        if (activeDeliveryStops.some((s) => s.retailer?.id === retailer.id)) {
          return;
        }

        bounds.push([retailer.finalLat, retailer.finalLng]);

        const outstanding = retailer.outstanding_amount_paise ?? retailer.outstandingAmountPaise ?? 0;
        const creditLimit = retailer.credit_limit_paise ?? retailer.creditLimitPaise ?? 0;
        const isOverdue = outstanding > 0 && creditLimit > 0 && outstanding > creditLimit;

        const shopRoute = resolveShopRoute(retailer);
        const beatColor = BEAT_ROUTES.find((b) => b.id === shopRoute)?.color || '#2563EB';
        const pinBg = isOverdue ? '#DC2626' : (selectedRouteId === 'all' ? beatColor : (outstanding > 0 ? '#F59E0B' : '#059669'));

        const retailerHtml = `
          <div style="cursor: pointer; display: flex; flex-direction: column; align-items: center; transform: translate(-50%, -100%);">
            <div style="background: #FFFFFF; color: #0F172A; font-size: 11px; font-weight: 700; padding: 2px 7px; border-radius: 6px; box-shadow: 0 3px 8px rgba(0,0,0,0.15); white-space: nowrap; margin-bottom: 3px; border: 1px solid #E2E8F0;">
              ${retailer.name}
            </div>
            <div style="width: 24px; height: 24px; background: ${pinBg}; border: 2px solid #FFFFFF; border-radius: 50%; box-shadow: 0 3px 8px rgba(0,0,0,0.25); display: flex; align-items: center; justify-content: center; color: white; font-size: 11px;">
              🏪
            </div>
          </div>
        `;

        const retailerIcon = L.divIcon({
          className: 'routeflow-retailer-pin',
          html: retailerHtml,
          iconSize: [0, 0],
        });

        const marker = L.marker([retailer.finalLat, retailer.finalLng], { icon: retailerIcon });
        marker.on('click', () => {
          const routeId = resolveShopRoute(retailer);
          if (selectedRouteId === 'all' || selectedRouteId !== routeId) {
            setSelectedRouteId(routeId);
          }
          setSelectedRetailer(retailer);
          if (onSelectRetailer) onSelectRetailer(retailer);
        });
        markersGroup.addLayer(marker);
      });
    }

    // Fit bounds if markers exist
    if (bounds.length > 0) {
      map.fitBounds(bounds, { padding: [50, 50], maxZoom: 15 });
    }
  };

  const handleZoomIn = () => {
    if (mapInstanceRef.current) mapInstanceRef.current.zoomIn();
  };

  const handleZoomOut = () => {
    if (mapInstanceRef.current) mapInstanceRef.current.zoomOut();
  };

  const handleRecenter = () => {
    if (mapInstanceRef.current) {
      mapInstanceRef.current.setView([26.2804, 73.0205], 13);
    }
  };

  return (
    <div className={`relative w-full rounded-2xl overflow-hidden border border-slate-200 shadow-sm bg-slate-50 flex flex-col ${className}`} style={{ height }}>
      {/* Top Map Action Deck */}
      <div className="absolute top-3 left-3 right-3 z-[1000] flex flex-col sm:flex-row items-stretch sm:items-center justify-between gap-2.5 pointer-events-none">
        {/* Search Input */}
        <div className="relative flex-1 max-w-sm pointer-events-auto">
          <Search className="w-4 h-4 text-slate-400 absolute left-3 top-1/2 -translate-y-1/2" />
          <input
            type="text"
            placeholder={lang === 'hi' ? 'दुकान या क्षेत्र खोजें...' : 'Search shop or area...'}
            value={searchQuery}
            onChange={(e) => setSearchQuery(e.target.value)}
            className="w-full pl-9 pr-3 py-2 bg-white/95 backdrop-blur-md border border-slate-200/90 rounded-xl text-xs font-medium text-slate-900 shadow-md focus:outline-none focus:ring-2 focus:ring-blue-500 transition"
          />
        </div>

        {/* Filter Pills */}
        <div className="flex items-center gap-1.5 bg-white/95 backdrop-blur-md p-1 rounded-xl border border-slate-200/90 shadow-md pointer-events-auto overflow-x-auto">
          <button
            onClick={() => setFilterMode('all')}
            className={`px-3 py-1.5 rounded-lg text-xs font-semibold transition cursor-pointer flex items-center gap-1.5 ${
              filterMode === 'all'
                ? 'bg-blue-600 text-white shadow-xs'
                : 'text-slate-600 hover:text-slate-900 hover:bg-slate-100'
            }`}
          >
            <Store className="w-3.5 h-3.5" />
            <span>{lang === 'hi' ? 'सभी दुकानें' : 'All Shops'} ({filteredRetailers.length})</span>
          </button>

          <button
            onClick={() => setFilterMode('delivery')}
            className={`px-3 py-1.5 rounded-lg text-xs font-semibold transition cursor-pointer flex items-center gap-1.5 ${
              filterMode === 'delivery'
                ? 'bg-blue-600 text-white shadow-xs'
                : 'text-slate-600 hover:text-slate-900 hover:bg-slate-100'
            }`}
          >
            <Truck className="w-3.5 h-3.5" />
            <span>{lang === 'hi' ? 'सक्रिय डिलीवरी' : 'Deliveries'} ({activeDeliveryStops.length})</span>
          </button>

          <button
            onClick={() => setFilterMode('overdue')}
            className={`px-3 py-1.5 rounded-lg text-xs font-semibold transition cursor-pointer flex items-center gap-1.5 ${
              filterMode === 'overdue'
                ? 'bg-red-600 text-white shadow-xs'
                : 'text-slate-600 hover:text-slate-900 hover:bg-slate-100'
            }`}
          >
            <AlertTriangle className="w-3.5 h-3.5" />
            <span>{lang === 'hi' ? 'उधार सतर्कता' : 'Overdue'}</span>
          </button>
        </div>

        {/* Map Layer Provider Switcher: Google Maps Roads / Satellite / OSM */}
        <div className="flex items-center gap-1 bg-white/95 backdrop-blur-md p-1 rounded-xl border border-slate-200/90 shadow-md pointer-events-auto shrink-0">
          <button
            type="button"
            onClick={() => setMapProvider('google_streets')}
            title="Google Maps Roadmap & Street Names"
            className={`px-2.5 py-1.5 rounded-lg text-xs font-semibold transition cursor-pointer flex items-center gap-1 ${
              mapProvider === 'google_streets'
                ? 'bg-blue-600 text-white shadow-xs'
                : 'text-slate-600 hover:text-slate-900 hover:bg-slate-100'
            }`}
          >
            <Layers className="w-3.5 h-3.5" />
            <span>Google Maps</span>
          </button>

          <button
            type="button"
            onClick={() => setMapProvider('google_satellite')}
            title="Google Maps Satellite Imagery with Labels"
            className={`px-2.5 py-1.5 rounded-lg text-xs font-semibold transition cursor-pointer flex items-center gap-1 ${
              mapProvider === 'google_satellite'
                ? 'bg-blue-600 text-white shadow-xs'
                : 'text-slate-600 hover:text-slate-900 hover:bg-slate-100'
            }`}
          >
            <span>🛰️ Satellite</span>
          </button>

          <button
            type="button"
            onClick={() => setMapProvider('osm')}
            title="OpenStreetMap Tiles"
            className={`px-2 py-1.5 rounded-lg text-xs font-semibold transition cursor-pointer flex items-center gap-1 ${
              mapProvider === 'osm'
                ? 'bg-blue-600 text-white shadow-xs'
                : 'text-slate-600 hover:text-slate-900 hover:bg-slate-100'
            }`}
          >
            <span>OSM</span>
          </button>
        </div>
      </div>

      {/* Route Selector Chips Bar */}
      <div className="absolute top-16 left-3 right-3 z-[999] flex items-center gap-1.5 overflow-x-auto pb-1 pointer-events-auto no-scrollbar">
        {BEAT_ROUTES.map((beat) => {
          const isSel = selectedRouteId === beat.id;
          const count = beat.id === 'all'
            ? geocodedRetailers.length
            : geocodedRetailers.filter((r) => resolveShopRoute(r) === beat.id).length;

          return (
            <button
              key={beat.id}
              onClick={() => setSelectedRouteId(beat.id)}
              className={`px-2.5 py-1 rounded-lg text-xs font-bold transition flex items-center gap-1.5 shrink-0 shadow-sm border ${
                isSel
                  ? 'text-white border-transparent'
                  : 'bg-white/95 backdrop-blur-md text-slate-700 border-slate-200/90 hover:bg-slate-50'
              }`}
              style={{
                backgroundColor: isSel ? beat.color : undefined,
              }}
            >
              <span
                className="w-2 h-2 rounded-full shrink-0"
                style={{ backgroundColor: isSel ? '#FFFFFF' : beat.color }}
              />
              <span>{beat.name}</span>
              <span
                className={`text-[10px] px-1.5 py-0.2 rounded-md font-extrabold ${
                  isSel ? 'bg-white/25 text-white' : 'bg-slate-100 text-slate-600'
                }`}
              >
                {count}
              </span>
            </button>
          );
        })}
      </div>

      {/* Map Canvas */}
      <div ref={mapContainerRef} className="w-full h-full z-0" />

      {/* Floating Tactical Controls */}
      <div className="absolute right-3 bottom-6 z-[1000] flex flex-col items-center gap-1.5">
        <button
          onClick={handleRecenter}
          title={lang === 'hi' ? 'पुनः केंद्रित करें' : 'Recenter to Tricity'}
          className="w-9 h-9 bg-white text-slate-700 hover:text-blue-600 hover:bg-slate-50 border border-slate-200 rounded-xl shadow-md flex items-center justify-center transition cursor-pointer"
        >
          <Navigation className="w-4 h-4 text-blue-600" />
        </button>
        <button
          onClick={handleZoomIn}
          title="Zoom In"
          className="w-9 h-9 bg-white text-slate-700 hover:text-blue-600 hover:bg-slate-50 border border-slate-200 rounded-xl shadow-md flex items-center justify-center transition cursor-pointer"
        >
          <ZoomIn className="w-4 h-4" />
        </button>
        <button
          onClick={handleZoomOut}
          title="Zoom Out"
          className="w-9 h-9 bg-white text-slate-700 hover:text-blue-600 hover:bg-slate-50 border border-slate-200 rounded-xl shadow-md flex items-center justify-center transition cursor-pointer"
        >
          <ZoomOut className="w-4 h-4" />
        </button>
      </div>

      {/* Selected Marker Detail Card */}
      {selectedRetailer && (
        <div className="absolute left-3 bottom-6 z-[1000] max-w-sm w-[calc(100%-4rem)] sm:w-80 bg-white/98 backdrop-blur-md border border-slate-200/90 rounded-2xl p-4 shadow-xl space-y-3 animate-in fade-in slide-in-from-bottom-2 duration-150">
          <div className="flex items-start justify-between">
            <div>
              <div className="text-sm font-bold text-slate-900">{selectedRetailer.name}</div>
              <div className="text-xs text-slate-500 mt-0.5">
                {selectedRetailer.beat_id || selectedRetailer.beatId || 'Territory Shop'} • {selectedRetailer.contact_number || selectedRetailer.contactNumber || 'No phone'}
              </div>
            </div>
            <button
              onClick={() => setSelectedRetailer(null)}
              className="text-slate-400 hover:text-slate-600 p-1 rounded-lg hover:bg-slate-100 transition cursor-pointer"
            >
              ✕
            </button>
          </div>

          {selectedRetailer.address && (
            <div className="text-xs text-slate-600 flex items-start gap-1.5 bg-slate-50 p-2 rounded-lg border border-slate-100">
              <MapPin className="w-3.5 h-3.5 text-blue-600 shrink-0 mt-0.5" />
              <span>{selectedRetailer.address}</span>
            </div>
          )}

          <div className="grid grid-cols-2 gap-2 text-xs pt-1 border-t border-slate-100">
            <div>
              <div className="text-slate-400">Outstanding Balance</div>
              <div className="text-sm font-bold text-slate-900 mt-0.5">
                ₹{(((selectedRetailer.outstanding_amount_paise ?? selectedRetailer.outstandingAmountPaise ?? 0)) / 100).toLocaleString('en-IN')}
              </div>
            </div>
            <div>
              <div className="text-slate-400">Credit Limit</div>
              <div className="text-sm font-bold text-slate-900 mt-0.5">
                ₹{(((selectedRetailer.credit_limit_paise ?? selectedRetailer.creditLimitPaise ?? 0)) / 100).toLocaleString('en-IN')}
              </div>
            </div>
          </div>

          <div className="flex items-center gap-1.5 pt-2 border-t border-slate-100 flex-wrap">
            {onBookOrder && (
              <button
                onClick={() => onBookOrder(selectedRetailer)}
                className="flex-1 py-1.5 px-3 bg-blue-600 hover:bg-blue-700 text-white font-semibold text-xs rounded-xl shadow-xs transition flex items-center justify-center gap-1.5 cursor-pointer"
              >
                <ShoppingCart className="w-3.5 h-3.5" />
                <span>{lang === 'hi' ? 'ऑर्डर बुक करें' : 'Book Order'}</span>
              </button>
            )}

            {/* Google Maps Turn-by-Turn Navigation */}
            <a
              href={`https://www.google.com/maps/dir/?api=1&destination=${selectedRetailer.latitude ?? (selectedRetailer as any).finalLat ?? 26.2804},${selectedRetailer.longitude ?? (selectedRetailer as any).finalLng ?? 73.0205}`}
              target="_blank"
              rel="noopener noreferrer"
              className="py-1.5 px-2.5 bg-slate-100 hover:bg-slate-200 text-slate-700 font-semibold text-xs rounded-xl transition flex items-center justify-center gap-1 cursor-pointer"
              title="Open Google Maps Turn-by-Turn Navigation"
            >
              <Navigation className="w-3.5 h-3.5 text-blue-600" />
              <span className="hidden sm:inline">Google Maps</span>
            </a>

            {onView360 && (
              <button
                onClick={() => onView360(selectedRetailer.id)}
                className="py-1.5 px-2.5 bg-slate-100 hover:bg-slate-200 text-slate-700 font-semibold text-xs rounded-xl transition flex items-center justify-center gap-1 cursor-pointer"
              >
                <span>360°</span>
                <ArrowRight className="w-3.5 h-3.5" />
              </button>
            )}
          </div>
        </div>
      )}

      {/* Territory Legend Attribution Badge */}
      <div className="absolute left-3 bottom-1.5 z-[999] text-[10px] text-slate-600 bg-white/90 backdrop-blur-xs px-2.5 py-0.5 rounded-md border border-slate-200/80 shadow-2xs pointer-events-none flex items-center gap-1.5">
        <span className="w-2 h-2 rounded-full bg-emerald-500"></span>
        <span>
          {mapProvider.startsWith('google') ? 'Google Maps™' : 'OpenStreetMap'} &bull; RouteFlow SFA
        </span>
      </div>
    </div>
  );
}
