// Client voor de lokale (onbeveiligde) HTTP-API van een geroote Toon.
//
// Geverifieerde endpoints (gebruikt door de Home Assistant-integraties
// toon_climate en toon_smartmeter):
//   /happ_thermstat?action=getThermostatInfo
//   /happ_thermstat?action=setSetpoint&Setpoint=<temp*100>
//   /happ_thermstat?action=changeSchemeState&state=<s>&temperatureState=<t>
//   /hdrv_zwave?action=getDevices.json
//
// Experimenteel (niet geverifieerd, kan per firmware verschillen):
//   /happ_thermstat?action=getThermostatStates
//   /happ_pwrusage?action=GetCurrentUsage
//   /hcb_rrd?action=getRrdData&...

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

class ToonException implements Exception {
  ToonException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Leest een getal uit Toon-JSON. Toon stuurt vaak strings ("2034"),
/// soms "NaN" of lege waarden.
double? parseNum(dynamic v) {
  if (v == null) return null;
  if (v is num) return v.isFinite ? v.toDouble() : null;
  final d = double.tryParse(v.toString().trim());
  if (d == null || d.isNaN || d.isInfinite) return null;
  return d;
}

int? parseInt(dynamic v) => parseNum(v)?.round();

/// Thermostaatstanden zoals Toon ze nummert.
enum ToonPreset {
  comfort(0, 'Comfort'),
  home(1, 'Thuis'),
  sleep(2, 'Slapen'),
  away(3, 'Weg');

  const ToonPreset(this.id, this.label);
  final int id;
  final String label;

  static ToonPreset? fromId(int? id) {
    for (final p in values) {
      if (p.id == id) return p;
    }
    return null;
  }
}

class ThermostatInfo {
  ThermostatInfo({
    required this.currentTemp,
    required this.currentSetpoint,
    required this.programState,
    required this.activeState,
    required this.burnerInfo,
    this.nextState,
    this.nextTime,
    this.nextSetpoint,
    this.modulationLevel,
    required this.raw,
  });

  final double? currentTemp;
  final double? currentSetpoint;

  /// 0 = programma uit, 1 = programma aan, 2 = tijdelijk afwijkend
  /// (programma aan, maar handmatig overschreven tot het volgende blok).
  final int? programState;

  /// -1 = handmatig, 0 comfort, 1 thuis, 2 slapen, 3 weg, 4 vakantie.
  final int? activeState;

  /// 0 = brander uit, 1 = verwarmen, 2 = warm water, 3 = voorverwarmen.
  final int? burnerInfo;

  final int? nextState;
  final DateTime? nextTime;
  final double? nextSetpoint;
  final int? modulationLevel;
  final Map<String, dynamic> raw;

  bool get programOn => programState == 1 || programState == 2;
  bool get isVacation => activeState == 4;
  bool get isHeating => burnerInfo == 1 || burnerInfo == 3;
  ToonPreset? get preset => ToonPreset.fromId(activeState);

  String get burnerLabel => switch (burnerInfo) {
        0 => 'Brander uit',
        1 => 'Verwarmt',
        2 => 'Warm water',
        3 => 'Voorverwarmen',
        _ => 'Onbekend',
      };

  factory ThermostatInfo.fromJson(Map<String, dynamic> j) {
    double? temp(String k) {
      final v = parseNum(j[k]);
      return v == null ? null : v / 100.0;
    }

    DateTime? nextTime;
    final nt = parseInt(j['nextTime']);
    if (nt != null && nt > 0) {
      nextTime = DateTime.fromMillisecondsSinceEpoch(nt * 1000);
    }

    return ThermostatInfo(
      currentTemp: temp('currentTemp'),
      currentSetpoint: temp('currentSetpoint'),
      programState: parseInt(j['programState']),
      activeState: parseInt(j['activeState']),
      burnerInfo: parseInt(j['burnerInfo']),
      nextState: parseInt(j['nextState']),
      nextTime: nextTime,
      nextSetpoint: temp('nextSetpoint'),
      modulationLevel: parseInt(j['currentModulationLevel']),
      raw: j,
    );
  }
}

/// Eén meter uit hdrv_zwave?action=getDevices.json.
class MeterDevice {
  MeterDevice({
    required this.key,
    required this.type,
    required this.name,
    required this.raw,
  });

  final String key;
  final String type;
  final String name;
  final Map<String, dynamic> raw;

  double? get elecFlowW => parseNum(raw['CurrentElectricityFlow']);
  double? get elecKwh {
    final v = parseNum(raw['CurrentElectricityQuantity']);
    return v == null ? null : v / 1000.0;
  }

  double? get gasM3 {
    final v = parseNum(raw['CurrentGasQuantity']);
    return v == null ? null : v / 1000.0;
  }

  /// m³ in het afgelopen uur.
  double? get gasFlowM3h {
    final v = parseNum(raw['CurrentGasFlow']);
    return v == null ? null : v / 1000.0;
  }

  static const _gasTypes = {
    'gas',
    'HAE_METER_v2_1',
    'HAE_METER_v3_1',
    'HAE_METER_v4_1',
  };
  static const _solarTypes = {'elec_solar', 'HAE_METER_v3_3', 'HAE_METER_v4_3'};

  bool get isGas => _gasTypes.contains(type) || raw.containsKey('CurrentGasQuantity');
  bool get isSolar => _solarTypes.contains(type);

  // Op oudere firmware heten P1-kanalen expliciet elec_delivered_* /
  // elec_received_*. Op nieuwere firmware zijn het HAE_METER_vX_N-types;
  // de nummering hieronder is een aanname — controleer in 'Alle meters'.
  bool get isDelivered =>
      type.contains('delivered') ||
      RegExp(r'^HAE_METER_v[34]_[45]$').hasMatch(type);
  bool get isReceived =>
      type.contains('received') ||
      RegExp(r'^HAE_METER_v[34]_[67]$').hasMatch(type);
}

class EnergySnapshot {
  EnergySnapshot(this.devices, this.time);

  final List<MeterDevice> devices;
  final DateTime time;

  double? _sum(Iterable<double?> xs) {
    final vals = xs.whereType<double>().toList();
    if (vals.isEmpty) return null;
    return vals.fold<double>(0, (a, b) => a + b);
  }

  double? get powerUseW => _sum(devices.where((d) => d.isDelivered).map((d) => d.elecFlowW));
  double? get powerProdW => _sum(devices.where((d) => d.isReceived).map((d) => d.elecFlowW));
  double? get solarW => _sum(devices.where((d) => d.isSolar).map((d) => d.elecFlowW));
  double? get elecUseKwh => _sum(devices.where((d) => d.isDelivered).map((d) => d.elecKwh));
  double? get elecProdKwh => _sum(devices.where((d) => d.isReceived).map((d) => d.elecKwh));

  MeterDevice? get _gas {
    for (final d in devices) {
      if (d.isGas && d.gasM3 != null) return d;
    }
    return null;
  }

  double? get gasM3 => _gas?.gasM3;
  double? get gasLastHourM3 => _gas?.gasFlowM3h;

  /// Netto vermogen (verbruik − teruglevering), handig voor één grafieklijn.
  double? get netPowerW {
    final u = powerUseW, p = powerProdW;
    if (u == null && p == null) return null;
    return (u ?? 0) - (p ?? 0);
  }
}

/// Dagtotalen zoals de Toon ze zelf bijhoudt (vanaf middernacht).
///
/// EXPERIMENTEEL: komt uit /happ_pwrusage?action=GetCurrentUsage, dat niet
/// officieel gedocumenteerd is. Stroom staat daar in Wh (normaal + dal),
/// gas in dm³ (= liter). Controleer de ruwe waarden in de API-verkenner.
class DayUsage {
  DayUsage({this.elecKwh, this.gasM3});

  final double? elecKwh;
  final double? gasM3;

  /// Geeft null als het antwoord geen bruikbare dagtotalen bevat.
  static DayUsage? fromJson(dynamic j) {
    if (j is! Map) return null;
    final power = j['powerUsage'];
    final gas = j['gasUsage'];

    double? elec;
    if (power is Map) {
      final normal = parseNum(power['dayUsage']);
      final low = parseNum(power['dayLowUsage']);
      if (normal != null || low != null) elec = ((normal ?? 0) + (low ?? 0)) / 1000.0;
    }

    double? gasM3;
    if (gas is Map) {
      final v = parseNum(gas['dayUsage']);
      if (v != null) gasM3 = v / 1000.0;
    }

    if (elec == null && gasM3 == null) return null;
    return DayUsage(elecKwh: elec, gasM3: gasM3);
  }
}

class RrdPoint {
  RrdPoint(this.time, this.value);
  final DateTime time;
  final double value;
}

class ToonClient {
  ToonClient({required this.host, this.port = 80, http.Client? httpClient})
      : _http = httpClient ?? http.Client();

  final String host;
  final int port;
  final http.Client _http;
  static const _timeout = Duration(seconds: 6);

  Uri uri(String pathAndQuery) => Uri.parse('http://$host:$port$pathAndQuery');

  /// Ruwe GET; geeft de body als tekst terug. Ook gebruikt door de API-verkenner.
  Future<String> getRaw(String pathAndQuery) async {
    final res = await _send(pathAndQuery);
    if (res.statusCode != 200) {
      throw ToonException('HTTP ${res.statusCode} op $pathAndQuery');
    }
    return utf8.decode(res.bodyBytes, allowMalformed: true);
  }

  Future<http.Response> _send(String pathAndQuery) async {
    try {
      return await _http
          // Toon heeft moeite met gecomprimeerde responses.
          .get(uri(pathAndQuery), headers: const {'Accept-Encoding': 'identity'})
          .timeout(_timeout);
    } on TimeoutException {
      throw ToonException('Geen antwoord van $host:$port (timeout). Zit je op het thuisnetwerk?');
    } catch (e) {
      throw ToonException('Kan $host:$port niet bereiken: $e');
    }
  }

  Future<dynamic> _getJson(String pathAndQuery) async {
    final body = await getRaw(pathAndQuery);
    try {
      return jsonDecode(body);
    } on FormatException {
      throw ToonException('Geen geldige JSON van $pathAndQuery');
    }
  }

  Future<void> _command(String pathAndQuery) async {
    final j = await _getJson(pathAndQuery);
    if (j is Map && j['result'] != null && j['result'].toString().toLowerCase() != 'ok') {
      throw ToonException('Toon weigerde opdracht: ${j['result']}');
    }
  }

  // ---------------- Thermostaat ----------------

  Future<ThermostatInfo> getThermostatInfo() async {
    final j = await _getJson('/happ_thermstat?action=getThermostatInfo');
    if (j is! Map<String, dynamic>) throw ToonException('Onverwacht antwoord van getThermostatInfo');
    return ThermostatInfo.fromJson(j);
  }

  /// Zet een handmatige temperatuur. Bij een actief programma geldt die
  /// tot het volgende programmablok (programState wordt dan 2).
  Future<void> setSetpoint(double celsius) {
    final c = celsius.clamp(6.0, 30.0);
    final v = (c * 100).round();
    return _command('/happ_thermstat?action=setSetpoint&Setpoint=$v');
  }

  /// Zet een stand (comfort/thuis/slapen/weg) tot het volgende programmablok.
  Future<void> setPreset(ToonPreset p) => _command(
      '/happ_thermstat?action=changeSchemeState&state=2&temperatureState=${p.id}');

  Future<void> setProgram(bool on) =>
      _command('/happ_thermstat?action=changeSchemeState&state=${on ? 1 : 0}');

  /// Vakantiestand aan.
  Future<void> setVacation() =>
      _command('/happ_thermstat?action=changeSchemeState&state=8&temperatureState=4');

  /// Vakantiestand uit → handmatig op 'Thuis'.
  Future<void> leaveVacation() =>
      _command('/happ_thermstat?action=changeSchemeState&state=0&temperatureState=1');

  /// EXPERIMENTEEL: de temperaturen per stand. Formaat kan per firmware
  /// verschillen; geeft null terug als het niet lukt.
  Future<Map<ToonPreset, double>?> getPresetTemperatures() async {
    try {
      final j = await _getJson('/happ_thermstat?action=getThermostatStates');
      final result = <ToonPreset, double>{};
      void scan(dynamic node) {
        if (node is Map) {
          final id = parseInt(node['id']);
          final t = parseNum(node['tempValue']);
          final p = ToonPreset.fromId(id);
          if (p != null && t != null) result[p] = t / 100.0;
          node.values.forEach(scan);
        } else if (node is List) {
          node.forEach(scan);
        }
      }

      scan(j);
      return result.isEmpty ? null : result;
    } catch (_) {
      return null;
    }
  }

  // ---------------- Energie ----------------

  Future<EnergySnapshot> getEnergy() async {
    final j = await _getJson('/hdrv_zwave?action=getDevices.json');
    if (j is! Map) throw ToonException('Onverwacht antwoord van getDevices.json');
    final devices = <MeterDevice>[];
    j.forEach((key, value) {
      if (value is Map<String, dynamic>) {
        devices.add(MeterDevice(
          key: key.toString(),
          type: (value['type'] ?? '').toString(),
          name: (value['name'] ?? value['DeviceName'] ?? key).toString(),
          raw: value,
        ));
      }
    });
    devices.sort((a, b) => a.key.compareTo(b.key));
    return EnergySnapshot(devices, DateTime.now());
  }

  /// EXPERIMENTEEL: dagtotalen stroom en gas. Geeft null als het endpoint
  /// niet bestaat of geen bruikbaar antwoord geeft; de app valt dan terug
  /// op een eigen schatting (zie DayBaselineStore).
  Future<DayUsage?> getDayUsage() async {
    try {
      return DayUsage.fromJson(await _getJson('/happ_pwrusage?action=GetCurrentUsage'));
    } catch (_) {
      return null;
    }
  }

  /// EXPERIMENTEEL: historie uit de RRD-databases van Toon.
  /// loggerName bijv. 'gas_quantity', 'elec_quantity_nt', 'thermstat_currentTemp';
  /// rra bijv. '5yrhours', '10yrdays'. Controleer in de API-verkenner welke
  /// namen jouw Toon kent.
  Future<List<RrdPoint>> getRrd(String loggerName, String rra, {DateTime? from}) async {
    final f = from == null ? '' : '&from=${from.millisecondsSinceEpoch ~/ 1000}';
    final j = await _getJson(
        '/hcb_rrd?action=getRrdData&loggerName=$loggerName&rra=$rra&readableTime=0&nullForNaN=1$f');
    final points = <RrdPoint>[];
    if (j is Map) {
      j.forEach((k, v) {
        final ts = int.tryParse(k.toString());
        final val = parseNum(v);
        if (ts != null && val != null) {
          points.add(RrdPoint(DateTime.fromMillisecondsSinceEpoch(ts * 1000), val));
        }
      });
    }
    points.sort((a, b) => a.time.compareTo(b.time));
    return points;
  }

  void close() => _http.close();
}
