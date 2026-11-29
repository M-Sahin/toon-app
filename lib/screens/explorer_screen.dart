import 'dart:convert';

import 'package:flutter/material.dart';

import '../app_state.dart';
import '../widgets/common.dart';

/// Ontwikkelaarstool: GET een willekeurig pad op de Toon en toon de response.
/// Alleen lees-endpoints in de presets; schrijfacties typ je bewust zelf.
class ExplorerScreen extends StatefulWidget {
  const ExplorerScreen({super.key});

  @override
  State<ExplorerScreen> createState() => _ExplorerScreenState();
}

class _ExplorerScreenState extends State<ExplorerScreen> {
  final _path = TextEditingController(text: '/happ_thermstat?action=getThermostatInfo');
  String _output = '';
  String? _status;
  bool _failed = false;
  bool _loading = false;

  /// Precies wat het verbruiksscherm opvraagt voor 'vandaag' (00:00 − 2 uur tot nu).
  static String _todayRrd(String logger) {
    final now = DateTime.now();
    final from = DateTime(now.year, now.month, now.day).subtract(const Duration(hours: 2));
    return '/hcb_rrd?action=getRrdData&loggerName=$logger&rra=5yrhours&readableTime=0&nullForNaN=1'
        '&from=${from.millisecondsSinceEpoch ~/ 1000}&to=${now.millisecondsSinceEpoch ~/ 1000}';
  }

  static final _presets = <String, String Function()>{
    'Thermostaat': () => '/happ_thermstat?action=getThermostatInfo',
    'Standen (exp.)': () => '/happ_thermstat?action=getThermostatStates',
    'Meters': () => '/hdrv_zwave?action=getDevices.json',
    'Gas vandaag (exp.)': () => _todayRrd('gas_quantity'),
    'Stroom vandaag normaal (exp.)': () => _todayRrd('elec_quantity_nt'),
    'Stroom vandaag dal (exp.)': () => _todayRrd('elec_quantity_lt'),
    'Terug vandaag normaal (exp.)': () => _todayRrd('elec_quantity_nt_produ'),
    'Terug vandaag dal (exp.)': () => _todayRrd('elec_quantity_lt_produ'),
    'Stroom laatste uur (exp.)': () {
      final now = DateTime.now();
      final from = now.subtract(const Duration(hours: 1));
      return '/hcb_rrd?action=getRrdData&loggerName=elec_flow&rra=5min&readableTime=0&nullForNaN=1'
          '&from=${from.millisecondsSinceEpoch ~/ 1000}&to=${now.millisecondsSinceEpoch ~/ 1000}';
    },
    'Huidig verbruik (exp.)': () => '/happ_pwrusage?action=GetCurrentUsage',
    'Gas per dag (exp.)': () =>
        '/hcb_rrd?action=getRrdData&loggerName=gas_quantity&rra=10yrdays&readableTime=1&nullForNaN=1',
    'Stroom per dag (exp.)': () =>
        '/hcb_rrd?action=getRrdData&loggerName=elec_quantity_nt&rra=10yrdays&readableTime=1&nullForNaN=1',
    'Kamertemp. (exp.)': () =>
        '/hcb_rrd?action=getRrdData&loggerName=thermstat_currentTemp&rra=5yrhours&readableTime=1&nullForNaN=1',
  };

  @override
  void dispose() {
    _path.dispose();
    super.dispose();
  }

  Future<void> _go() async {
    setState(() {
      _loading = true;
      _output = '';
      _status = null;
    });
    final sw = Stopwatch()..start();
    try {
      var p = _path.text.trim();
      if (!p.startsWith('/')) p = '/$p';
      final body = await AppScope.read(context).client.getRaw(p);
      String pretty;
      try {
        pretty = const JsonEncoder.withIndent('  ').convert(jsonDecode(body));
      } catch (_) {
        pretty = body;
      }
      _output = pretty;
      _failed = false;
      _status = 'OK · ${sw.elapsedMilliseconds} ms · ${utf8.encode(body).length} bytes';
    } catch (e) {
      _output = '$e';
      _failed = true;
      _status = 'Fout';
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final ec = EnergyColors.of(context);

    return Scaffold(
      appBar: AppBar(title: const Text('API-verkenner')),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: TextField(
              controller: _path,
              autocorrect: false,
              style: monoStyle.copyWith(fontSize: 13),
              decoration: InputDecoration(
                labelText: 'Pad',
                prefixIcon: const Icon(Icons.link),
                suffixIcon: Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: IconButton.filled(
                    // Expliciete kleur: het tekstveld kleurt suffix-iconen anders grijs.
                    icon: Icon(Icons.play_arrow, color: cs.onPrimary),
                    tooltip: 'Uitvoeren',
                    onPressed: _loading ? null : _go,
                  ),
                ),
              ),
              onSubmitted: (_) => _go(),
            ),
          ),
          SizedBox(
            height: 48,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              children: [
                for (final e in _presets.entries)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ActionChip(
                      label: Text(e.key),
                      onPressed: () {
                        _path.text = e.value();
                        _go();
                      },
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Card(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_loading) const LinearProgressIndicator(),
                    if (_status != null)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: StatusPill(
                              label: _status!, color: _failed ? cs.error : ec.ok),
                        ),
                      ),
                    Expanded(
                      child: _output.isEmpty && !_loading
                          ? Center(
                              child: Text('Kies een preset of druk op ▶',
                                  style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
                            )
                          : SingleChildScrollView(
                              padding: const EdgeInsets.all(16),
                              child: SelectableText(
                                _output,
                                textAlign: TextAlign.left,
                                style: monoStyle.copyWith(color: cs.onSurface),
                              ),
                            ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
