import 'dart:async';

import 'package:flutter/widgets.dart';

import 'app_state.dart';
import 'power_history.dart';
import 'today_usage.dart';
import 'toon_client.dart';

/// Meet het energieverbruik elke 10 seconden zolang de app op de voorgrond
/// staat, op welk tabblad je ook zit. Zo heeft de grafiek geen gaten bij
/// tabwissels. Het verbruiksscherm luistert alleen mee.
class EnergyService extends ChangeNotifier {
  EnergyService(this._app) {
    _app.addListener(_onConfigChanged);
    _lifecycle = AppLifecycleListener(onResume: start, onPause: stop);
    _onConfigChanged();
  }

  static const interval = Duration(seconds: 10);

  final AppState _app;
  late final AppLifecycleListener _lifecycle;
  final history = PowerHistory.instance;
  final _todayService = TodayUsageService();

  Timer? _timer;
  bool _busy = false;
  String? _host;

  EnergySnapshot? snapshot;
  TodayUsage? today;
  String? error;

  /// Verbruik uit de 5-minutengeschiedenis van de Toon (elec_flow) over
  /// [chartRange]: de basis van de grafiek. Leeg als de Toon dat niet geeft.
  List<RrdPoint> toonFlow = const [];
  DateTime? _flowFetched;

  /// Periode van de grafiek (1, 6 of 24 uur).
  Duration get chartRange => _chartRange;
  Duration _chartRange = const Duration(hours: 1);
  set chartRange(Duration r) {
    if (r == _chartRange) return;
    _chartRange = r;
    _flowFetched = null; // direct opnieuw ophalen voor de nieuwe periode
    notifyListeners();
    final c = _app.isConfigured ? _app.client : null;
    if (c != null) _maybeFetchToonFlow(c, DateTime.now()).then((_) => notifyListeners());
  }

  void _onConfigChanged() {
    final host = _app.isConfigured ? '${_app.host}:${_app.port}' : null;
    if (host == _host) return;
    _host = host;
    snapshot = null;
    today = null;
    error = null;
    toonFlow = const [];
    _flowFetched = null;
    if (host != null) history.load(host).then((_) => notifyListeners());
    notifyListeners();
    start();
  }

  void start() {
    _timer?.cancel();
    if (!_app.isConfigured) return;
    poll();
    _timer = Timer.periodic(interval, (_) => poll());
  }

  void stop() => _timer?.cancel();

  Future<void> poll() async {
    if (_busy || !_app.isConfigured) return;
    _busy = true;
    final host = _host;
    try {
      final client = _app.client;
      final snap = await client.getEnergy();
      final t = await _todayService.update(client, snap);
      if (host != _host) return; // intussen ander adres ingesteld
      final w = snap.houseW;
      if (w != null && host != null) {
        await history.load(host);
        await history.add(snap.time, w);
      }
      await _maybeFetchToonFlow(client, snap.time);
      snapshot = snap;
      today = t;
      error = null;
    } catch (e) {
      if (host == _host) error = e.toString();
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  /// Hooguit elke 2 minuten: de Toon schrijft maar elke 5 minuten een punt.
  Future<void> _maybeFetchToonFlow(ToonClient client, DateTime now) async {
    final last = _flowFetched;
    if (last != null && now.difference(last) < const Duration(minutes: 2)) return;
    _flowFetched = now;
    try {
      toonFlow = await client.getRrd('elec_flow', '5min',
          from: now.subtract(_chartRange), to: now);
    } catch (_) {
      toonFlow = const [];
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _lifecycle.dispose();
    _app.removeListener(_onConfigChanged);
    super.dispose();
  }
}

class EnergyScope extends InheritedNotifier<EnergyService> {
  const EnergyScope({super.key, required EnergyService service, required super.child})
      : super(notifier: service);

  static EnergyService of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<EnergyScope>()!.notifier!;

  /// Zonder te abonneren op wijzigingen (voor callbacks).
  static EnergyService read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<EnergyScope>()!.notifier!;
}
