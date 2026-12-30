import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:http/http.dart' as http;
import 'package:lala_distributor/models/models.dart';
import 'polyline_decoder.dart';

/// Service providing verified road-following polyline geometry for all FMCG beat routes.
/// Ensures route lines on Google Maps follow actual roads and streets instead of straight lines.
class BeatRoadGeometryService {
  static final Map<String, List<LatLng>> _memoryCache = {};
  static final Map<String, List<LatLng>> _latestByRoute = {};
  static final Set<String> _inFlightKeys = {};

  /// Bumped whenever an async OSRM road geometry refresh succeeds, so maps rebuild cleanly.
  static final ValueNotifier<int> geometryRevision = ValueNotifier<int>(0);

  static String _signatureFor(String routeId, List<RetailerShop> shops) {
    final coords = shops
        .where((s) => s.latitude != null && s.longitude != null)
        .map((s) => '${s.latitude!.toStringAsFixed(4)},${s.longitude!.toStringAsFixed(4)}')
        .join(';');
    return '$routeId::$coords';
  }

  /// Clears cached geometry for a route so edited stops trigger a fresh OSRM lookup.
  static void invalidateRoute(String routeId) {
    _memoryCache.removeWhere((k, _) => k.startsWith('$routeId::'));
    _latestByRoute.remove(routeId);
    _inFlightKeys.removeWhere((k) => k.startsWith('$routeId::'));
  }

  // High-resolution verified OSRM driving polylines matching exact physical roads
  static const Map<String, String> _verifiedBaselines = {
    'route_sardarpura_02':
        r'mek_D_dr|LABOTu@TmDhAe@eB[qAAC[uASu@[gACI]sAOm@Qm@[mAQs@Qm@AC]kAa@sAa@{AOi@Og@YcAiC|@YJ}@\CGg@mBk@yBi@qBACsAf@YeAaA`@oAf@MFp@~BPl@MDi@gB[iA_@qAm@{BQi@Us@a@sAi@V',
    'route_nai_sadak_01':
        r'epm_Duwt|Lg@`@SRo@Rs@TiB`@Eq@[g@ASK}AAYASG[EUA{@I]CIGw@Mw@Kc@SeAKT[R_@\QJ]BgAD[@IDWPWJoA^WFCm@IsA@KHcA?IAc@uAJCU?@CBC@C?C?CACCUFIBw@NC@AB?FABA?Y@EcBAaAAG?i@Ak@aALa@HaANALCJGHIDIBK?ICIGEICK?K@KBIFGHEHAJ?HBFFDFlASVEDA|@QAk@E_BEuACm@OsCGkAc@O{@@[?i@H[@o@@}@?Y?S?u@?Y?YIc@KSKA?EZ?FA`AA`B',
    'route_mandore_01':
        r'mtr_Dgry|L?a@HwBp@@Z@Z@r@Bx@BP?DcADcAfBb@h@F^AJTTtALj@Px@Nh@r@fCHd@D^?b@IbBKdBG~@CxA?~BB^DNJNpFhE~@|@RN`AhAj@h@`Az@`A~@XT\Pd@Ph@Jn@FATYEe@Io@MYMYQyAuAiAaAm@m@gAaASM_CqBqDuCUO[Q_EkB{DuBkFoCqBaAg@Ui@UoAc@_AYOGSG}Bu@iDiAeBi@k@Mc@Ig@GUA]@G@GAGEEEi@Oq@Gi@Es@?o@DaAFaDb@kATgCh@uBZUBwBVkANs@J_@JOFMHWNgBnAcAt@IHKJGMGc@AICIIk@Ea@IgAGg@AGAGGMM[}@aBEGCKCEAEIWEIAECCAEACwEmDk@_@k@a@SOUMUMQIMAGCGCgAk@y@a@i@UIGG?I?ICOC}Cm@[EoCc@k@KC?c@Gw@M}BYa@EA`A?XAx@AnA?N?THhAHr@{@Tw@Ze@TwAx@qAv@YPa@ToBnAiBdAaBdAq@b@o@b@m@^c@VmAt@MJaBhA}@d@]NODQBi@FuANcARs@FYDcBVKEMA_@Ha@Bc@@O@UD_Bp@mAb@KDmAf@OFeA`@k@TUDkBb@e@L_AVi@NyAUQCASE?[CI@{A@c@RUDq@OiBs@w@m@SNUNS@yACe@?_ACK@I?OF{@K?Y@m@AEEEqCeBOQsAaBgAeBY]a@a@_@W{@UoA[i@I}Ac@g@WMQGFKHEDUz@AHSv@',
    'route_paota_01':
        r'}|n_Dggw|LEgApA@N?^Fj@FF@d@BnAD?iAD}ALuFCk@CS@QZuF\uGPu@GECEAGu@AyBDiAFyAB[?_BD_BDCpCu@@}@D_HTuBH?g@AkBaABm@Di@@A@C@C?C?AAA?c@?W@k@@_@@uENY@uADoADmBB{@DeCJ?[EgAAc@@gAAyAEBMBIK]GkANGE?MAQ?a@Ce@?e@D?C{@C_@Go@AMhAHR@F@',
    'route_basni_01':
        r'msc_Dyfq|LmJwAyApFWx@CLQGBMhBiGlAoEv@oCFSzAqFBIBIxAkFH[dCwIDMDS`AsDCGc@OQGGEIGw@Eu@GcGa@_DWg@CoEYkBQ}Io@yBOuDa@oB|E}AzDuGpPwDtJk@nBMl@YjA[v@_@j@SZk@fAmDzJ}DfKyChI_@lAdDxArCtAhAn@p@ZrEtBfD~AjA}C~DqKbCqGfCwGhB{E|CiId@kAh@}ArDsJ`BkE~@iCz@}Bv@oBJYMYUm@CQAQBMHG??LGL?F@p@RXu@v@uBkE_@}E]qE[qFe@IEyAhBiAfBeAvC_BhEa@lAoDrJ',
    'route_ratanada_01':
        r'azj_Dosw|LHNh@~@fAy@vCoBMQ_@e@IMIKIKQYUGQ?M?MBMDUAQAWEWOMIOEOE[GYEaBOsAKc@Cs@GuAKgAO{@MaB]WI{@S]K_AU_AU_Ck@SGk@O{A_@q@S_Cw@??w@Uc@Ke@I_@Gm@GoBQMAq@Ga@CiAI[AMAe@Ag@AY?]@CDG@G?ECECCG?G?EBGBEDAFAF@DBBD\?z@@r@DtBNlAHjCT~@L`@F`@JhA^|Bt@rBj@vBf@fAVzA`@rA`@nCn@l@LPBVD`@DXD`BNzAJbCTvALfBN\@h@Dn@@T?N?\C`@G\KjCkA`@On@UNCh@Mj@IRGZGBIBEHGBK@ODSJc@BKPu@H_@XqADUb@mBF_@He@Je@@GLk@d@oBXmAz@gEDOBO@WAs@CeACs@E[KYE@EAEAEEAEAE?G@E@EDEDADAD@D_@?SEqAEcAY}IC}A|A\rAVHBXDnAVNDb@Jt@NZFf@JaAzGdAI',
    'route_shastri_01':
        r'ymi_Dixq|LUgCUwBM}AvC_@m@cG?MA[@WVi@Xm@BG?KDQHHLJhA`AnDbDj@f@nAlAvArAKLuAsAqAmA}EiELOvAkBbA{A~@uAdAgB^\',
    'route_chopasni_01':
        r'ivf_Do_l|L`@|ApAjFpBo@`@rAv@zBIDo@Z_Ab@n@`BVr@Vx@Z~@Pd@Xp@FRRl@sB`AUNg@^_BnA}AhAc@Za@b@[j@Wl@Yl@}AdAq@qAUL}CbCaAv@cAt@q@h@uB`BIF_GkJKOqBaD}@wAq@eAwCuEMUmA`A]k@}@wAWa@u@j@^l@DF~BjDb@r@`@n@j@m@t@jAr@hAcA|@s@j@KHUP]PmBXSDsARgAPqAR}Dl@gAN?D?BABABC@C?C?CAACACiEp@w@Jm@LIBI@GDIDKBcANK@AO?CE]M_AIc@CSOy@SiAoBt@gAb@CK',
    'route_masuria_01':
        r'yek_Dcfq|LUSeAy@AACCCCHOJF`Az@v@n@`@^BAFAD@DBDBBD@D?DLJNLLJxC~BdDnCbAz@KNy@hAg@v@UZc@v@}@lAi@z@c@r@UZAB?@?@?@@Bx@p@c@`@k@j@{BrB[V\fBm@h@OJOHQDeATJd@ZxBHv@Bd@Bh@?j@A\C\Ml@UdArAlEBFTr@FLBLd@Nj@PFBp@Tv@TF@|@PVDZFL@H?BAZCTERSFCQj@s@zB',
    // Chandigarh & Mohali Routes
    'route_chd_mohali_01':
        r'_{rzDwussM??OYy@yA|BiBlA_AdDiCRODHnBrDhBFVUz@q@JKNMzGfMbCtErCpFV`@ZNH?DAJ@JBHFDDJNDT?P?JADABJh@Nb@vPl[R\h@bAHLOLWRKH{@p@QH]RQH{DbBAJ{@f@?DADT`@?J`@n@LVVXNNz@j@\HnARPDb@JnAVrBlAPZ~ArCpC`FsC|B_@Zg@CoDM',
    'route_chd_sec35_43':
        r'__ozDwensMLTxBeB|@bBl@g@z@~AfCvEn@jA~AzCXj@hAtBv@vAl@g@b@_@NMHPXf@HPDHhOhXj@dAJRRZRP^NV?TFNJLPHTBT?RCn@@VDNDLRf@FNR`@vAjCrFdKPZbAnBr@hAh@~@MPKJ{@p@iB|A',
    'route_chd_mohali':
        r'ualzDklfsMQNf@z@nCvEz@`BhEvH~CaC?\?|C@zABdA@h@Dt@BHBDFB|E@B?@?v@@RCHC`@WHGx@YJFFHFTHZFh@~AxCp@jAnEbIf@`AR\V^F?HJV^NXrA`CTb@h@~@Xh@p@e@n@pAz@q@`Aw@^YDE',
  };

  /// Returns synchronous road-following points for a route.
  /// Automatically deduplicates and triggers a background OSRM refresh when stops change.
  static List<LatLng> getRoadPoints(String routeId, [List<RetailerShop> shops = const []]) {
    final validShops = shops.where((s) => s.latitude != null && s.longitude != null).toList();
    final cacheKey = _signatureFor(routeId, validShops);

    final exactCached = _memoryCache[cacheKey];
    if (exactCached != null && exactCached.isNotEmpty) {
      return exactCached;
    }

    // Trigger at most one background OSRM refresh for this exact stop sequence
    if (validShops.length >= 2 && !_inFlightKeys.contains(cacheKey)) {
      refreshRoadGeometry(routeId, validShops);
    }

    // Return latest dynamic polyline for this route while refreshing, if available
    final latest = _latestByRoute[routeId];
    if (latest != null && latest.isNotEmpty) {
      return latest;
    }

    final baseline = _verifiedBaselines[routeId];
    if (baseline != null) {
      final decoded = PolylineDecoder.decode(baseline);
      if (decoded.isNotEmpty) {
        _latestByRoute[routeId] = decoded;
        return decoded;
      }
    }

    return validShops.map((s) => LatLng(s.latitude!, s.longitude!)).toList();
  }

  /// Dynamically queries OSRM to refresh the road-following geometry when shops are added/updated.
  static Future<List<LatLng>?> refreshRoadGeometry(String routeId, List<RetailerShop> shops) async {
    final located = shops.where((s) => s.latitude != null && s.longitude != null).toList();
    if (located.length < 2) return null;

    final cacheKey = _signatureFor(routeId, located);
    final exactCached = _memoryCache[cacheKey];
    if (exactCached != null && exactCached.isNotEmpty) {
      return exactCached;
    }
    if (_inFlightKeys.contains(cacheKey)) {
      return null;
    }
    _inFlightKeys.add(cacheKey);

    // OSRM public demo server supports up to ~100 coords; keep first..last evenly if huge
    final sampled = located.length <= 25 ? located : [
      located.first,
      ...located.skip(1).take(located.length - 2).where((_) => true).take(23),
      located.last,
    ];
    final coords = sampled.map((s) => '${s.longitude},${s.latitude}').join(';');
    final url = Uri.parse('https://router.project-osrm.org/route/v1/driving/$coords?overview=full&geometries=polyline');

    http.Client? client;
    try {
      client = http.Client();
      final res = await client.get(url).timeout(const Duration(seconds: 7));
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        final routes = data['routes'];
        if (data['code'] == 'Ok' && routes is List && routes.isNotEmpty) {
          final geom = routes[0]['geometry'] as String;
          final decoded = PolylineDecoder.decode(geom);
          if (decoded.isNotEmpty) {
            _memoryCache[cacheKey] = decoded;
            _latestByRoute[routeId] = decoded;
            geometryRevision.value++;
            return decoded;
          }
        }
      }
    } catch (e) {
      debugPrint('OSRM road refresh fallback for $routeId: $e');
    } finally {
      client?.close();
      _inFlightKeys.remove(cacheKey);
    }
    return null;
  }
}

/// Central authority for route palette and marker hues.
/// Guarantees that for any route, all polylines, guidance lines,
/// and shop markers share the exact same signature color.
class BeatRouteColors {
  static const Map<String, Color> palette = {
    // Sector 17 & 22 / Sardarpura Beat -> Rose Red
    'route_chd_mohali_01': Color(0xFFE11D48),
    'route_sardarpura_02': Color(0xFFE11D48),

    // Sector 35 & 43 / Nai Sadak Beat -> Royal Blue
    'route_chd_sec35_43': Color(0xFF2563EB),
    'route_nai_sadak_01': Color(0xFF2563EB),

    // Mohali Phase 3B2 & 7 / Mandore Mandi -> Emerald Green
    'route_chd_mohali': Color(0xFF059669),
    'route_mandore_01': Color(0xFF059669),

    // Paota Circle -> Amber Orange
    'route_paota_01': Color(0xFFD97706),

    // Basni Industrial -> Purple
    'route_basni_01': Color(0xFF7C3AED),

    // Ratanada Defense -> Sky Blue
    'route_ratanada_01': Color(0xFF0284C7),

    // Shastri Nagar -> Magenta Pink
    'route_shastri_01': Color(0xFFDB2777),

    // Chopasni & Pal -> Teal
    'route_chopasni_01': Color(0xFF0D9488),

    // Masuria Olympic -> Deep Orange
    'route_masuria_01': Color(0xFFEA580C),
  };

  static Color getColor(String routeId) {
    if (palette.containsKey(routeId)) return palette[routeId]!;
    final values = palette.values.toList();
    return values[routeId.hashCode.abs() % values.length];
  }

  static double getHue(String routeId) {
    final color = getColor(routeId);
    return HSLColor.fromColor(color).hue;
  }
}
