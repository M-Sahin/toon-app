import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Energietarieven per eenheid, inclusief belastingen en btw zoals op het
/// contractoverzicht. Vaste kosten (leverings- en netbeheerkosten) rekent de
/// app bewust niet mee: de kosten gaan alleen over verbruik.
///
/// Standaardwaarden: Eneco HollandseWind & Zon 3 jaar / Eneco Gas 3 jaar
/// (vaste leveringstarieven, dubbeltarief). Aan te passen in Instellingen → Tarieven.
@immutable
class Tariffs {
  const Tariffs({
    this.elecNormal = 0.29531,
    this.elecLow = 0.29217,
    this.gas = 1.72103,
    this.feedInPerKwh,
  });

  /// € per kWh, normaaltarief en daltarief.
  final double elecNormal;
  final double elecLow;

  /// € per m³.
  final double gas;

  /// Vergoeding per teruggeleverde kWh (€). Null: teruglevering niet meerekenen.
  final double? feedInPerKwh;

  Map<String, dynamic> toJson() => {
        'elecNormal': elecNormal,
        'elecLow': elecLow,
        'gas': gas,
        if (feedInPerKwh != null) 'feedInPerKwh': feedInPerKwh,
      };

  static Tariffs fromJson(Map<String, dynamic> j) {
    const d = Tariffs();
    double num_(String k, double def) => (j[k] as num?)?.toDouble() ?? def;
    return Tariffs(
      elecNormal: num_('elecNormal', d.elecNormal),
      elecLow: num_('elecLow', d.elecLow),
      gas: num_('gas', d.gas),
      feedInPerKwh: (j['feedInPerKwh'] as num?)?.toDouble(),
    );
  }
}

/// Houdt de tarieven bij (opgeslagen op de telefoon) en meldt wijzigingen.
class TariffStore extends ValueNotifier<Tariffs> {
  TariffStore._() : super(const Tariffs());
  static final instance = TariffStore._();
  static const _key = 'tariffs';

  Future<void> load() async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(_key);
      if (raw != null) value = Tariffs.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      // Kapotte opslag: standaardtarieven houden.
    }
  }

  Future<void> save(Tariffs t) async {
    value = t;
    await (await SharedPreferences.getInstance()).setString(_key, jsonEncode(t.toJson()));
  }
}
