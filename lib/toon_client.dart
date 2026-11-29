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
//   /hcb_rrd?action=getRrdData&loggerName=gas_quantity|elec_quantity_nt|elec_quantity_lt
//     (uur-historie; ook gebruikt door de Toon-Android-app van Inversion-NL)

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
///
/// Op nieuwere firmware heten de kanalen HAE_METER_v<n>_<kanaal>. Kanaalindeling
/// (bevestigd met een waterkokertest op een echte Toon; zelfde indeling als
/// de Toon-Android-app van Inversion-NL):
///
///   _1 gas
///   _2 stroom via analoge/optische sensor (NaN bij een P1-aansluiting)
///   _3 opbrengst zonnepanelen ("zon op Toon"), als die is aangesloten
///   _4 afname van het net, normaal tarief
///   _5 teruglevering aan het net, normaal tarief
///   _6 afname van het net, daltarief
///   _7 teruglevering aan het net, daltarief
///
/// Oudere firmware gebruikt namen als elec_delivered_nt / elec_received_lt
/// (delivered = afname, received = teruglevering) en elec_solar.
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

  static final _hae = RegExp(r'^HAE_METER_v\d+_(\d+)$');

  /// Kanaalnummer bij HAE_METER-types, anders null.
  int? get channel {
    final m = _hae.firstMatch(type);
    return m == null ? null : int.parse(m[1]!);
  }

  bool get isGas => channel == 1 || type == 'gas' || raw.containsKey('CurrentGasQuantity');
  bool get isAnalog => channel == 2;
  bool get isSolar => channel == 3 || type == 'elec_solar';
  bool get isImport => channel == 4 || channel == 6 || type.startsWith('elec_delivered');
  bool get isExport => channel == 5 || channel == 7 || type.startsWith('elec_received');
  bool get isLowTariff => channel == 6 || channel == 7 || type.endsWith('_lt');
}

class EnergySnapshot {
  EnergySnapshot(this.devices, this.time);

  final List<MeterDevice> devices;
  final DateTime time;

  static double? _sum(Iterable<double?> xs) {
    final vals = xs.whereType<double>().toList();
    if (vals.isEmpty) return null;
    return vals.fold<double>(0, (a, b) => a + b);
  }

  Iterable<MeterDevice> _where(bool Function(MeterDevice) f) => devices.where(f);

  /// Wat je nu van het net afneemt (W). Zonder P1-kanalen: de analoge sensor.
  double? get importW =>
      _sum(_where((d) => d.isImport).map((d) => d.elecFlowW)) ??
      _sum(_where((d) => d.isAnalog).map((d) => d.elecFlowW));

  /// Wat je nu aan het net teruglevert (W).
  double? get exportW => _sum(_where((d) => d.isExport).map((d) => d.elecFlowW));

  /// Wat je zonnepanelen nu opwekken (W), alleen als die op de Toon zijn aangesloten.
  double? get solarW => _sum(_where((d) => d.isSolar).map((d) => d.elecFlowW));

  /// Verbruik in huis (W). Met zonnepanelen op de Toon: afname + opwek −
  /// teruglevering. Anders weten we alleen de afname van het net.
  double? get houseW {
    final i = importW, s = solarW;
    if (s == null) return i;
    final v = (i ?? 0) + s - (exportW ?? 0);
    return v < 0 ? 0 : v;
  }

  /// Totale meterstanden (kWh).
  double? get importKwh => _sum(_where((d) => d.isImport).map((d) => d.elecKwh));
  double? get exportKwh => _sum(_where((d) => d.isExport).map((d) => d.elecKwh));

  /// Meterstand afname per tarief (kWh), voor 'stroom vandaag'.
  double? importKwhFor({required bool low}) =>
      _sum(_where((d) => d.isImport && d.isLowTariff == low).map((d) => d.elecKwh));

  /// Meterstand teruglevering per tarief (kWh).
  double? exportKwhFor({required bool low}) =>
      _sum(_where((d) => d.isExport && d.isLowTariff == low).map((d) => d.elecKwh));

  MeterDevice? get _gas {
    for (final d in devices) {
      if (d.isGas && d.gasM3 != null) return d;
    }
    return null;
  }

  double? get gasM3 => _gas?.gasM3;
  double? get gasLastHourM3 => _gas?.gasFlowM3h;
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

  /// EXPERIMENTEEL: historie uit de RRD-databases van Toon.
  /// loggerName bijv. 'gas_quantity', 'elec_quantity_nt', 'thermstat_currentTemp';
  /// rra bijv. '5yrhours', '10yrdays'. Controleer in de API-verkenner welke
  /// namen jouw Toon kent.
  Future<List<RrdPoint>> getRrd(String loggerName, String rra,
      {DateTime? from, DateTime? to}) async {
    final f = from == null ? '' : '&from=${from.millisecondsSinceEpoch ~/ 1000}';
    final t = to == null ? '' : '&to=${to.millisecondsSinceEpoch ~/ 1000}';
    final j = await _getJson(
        '/hcb_rrd?action=getRrdData&loggerName=$loggerName&rra=$rra&readableTime=0&nullForNaN=1$f$t');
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
