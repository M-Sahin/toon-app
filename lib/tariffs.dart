import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Energietarieven, inclusief belastingen en btw zoals op het contractoverzicht.
///
/// Standaardwaarden: Eneco HollandseWind & Zon 3 jaar / Eneco Gas 3 jaar
/// (vaste leveringstarieven, dubbeltarief). Aan te passen in Instellingen → Tarieven.
@immutable
class Tariffs {
  const Tariffs({
    this.elecNormal = 0.29531,
    this.elecLow = 0.29217,
    this.gas = 1.72103,
    this.elecSupplyYear = 131.88,
    this.elecGridYear = 500.17,
    this.gasSupplyYear = 95.88,
    this.gasGridYear = 230.81,
    this.taxReductionYear = 0,
    this.feedInPerKwh,
  });

  /// € per kWh, normaaltarief en daltarief.
  final double elecNormal;
  final double elecLow;

  /// € per m³.
  final double gas;

  /// Vaste kosten per jaar (€): leveringskosten en systeembeheerkosten.
  final double elecSupplyYear;
  final double elecGridYear;
  final double gasSupplyYear;
  final double gasGridYear;

  /// Vermindering energiebelasting per jaar (€, positief getal; wordt afgetrokken).
  final double taxReductionYear;

  /// Vergoeding per teruggeleverde kWh (€). Null: teruglevering niet meerekenen.
  final double? feedInPerKwh;

  double get fixedPerYear =>
      elecSupplyYear + elecGridYear + gasSupplyYear + gasGridYear - taxReductionYear;
  double get fixedPerDay => fixedPerYear / 365.0;

  Map<String, dynamic> toJson() => {
        'elecNormal': elecNormal,
        'elecLow': elecLow,
        'gas': gas,
        'elecSupplyYear': elecSupplyYear,
        'elecGridYear': elecGridYear,
        'gasSupplyYear': gasSupplyYear,
        'gasGridYear': gasGridYear,
        'taxReductionYear': taxReductionYear,
        if (feedInPerKwh != null) 'feedInPerKwh': feedInPerKwh,
      };

  static Tariffs fromJson(Map<String, dynamic> j) {
    const d = Tariffs();
    double num_(String k, double def) => (j[k] as num?)?.toDouble() ?? def;
    return Tariffs(
      elecNormal: num_('elecNormal', d.elecNormal),
      elecLow: num_('elecLow', d.elecLow),
      gas: num_('gas', d.gas),
      elecSupplyYear: num_('elecSupplyYear', d.elecSupplyYear),
      elecGridYear: num_('elecGridYear', d.elecGridYear),
      gasSupplyYear: num_('gasSupplyYear', d.gasSupplyYear),
      gasGridYear: num_('gasGridYear', d.gasGridYear),
      taxReductionYear: num_('taxReductionYear', d.taxReductionYear),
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
