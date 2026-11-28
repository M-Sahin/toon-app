import 'package:flutter/material.dart';

import '../app_state.dart';
import '../toon_client.dart';
import '../widgets/common.dart';

/// Programma-beheer.
///
/// Wat via de bekende API kan: programma aan/uit, tijdelijke stand,
/// vakantiestand, en (experimenteel) de temperaturen per stand uitlezen.
/// Het weekschema zelf bewerken is nog niet geïmplementeerd: het endpoint
/// daarvoor is niet publiek gedocumenteerd. Zie README → "Weekschema".
class ProgramScreen extends StatefulWidget {
  const ProgramScreen({super.key});

  @override
  State<ProgramScreen> createState() => _ProgramScreenState();
}

class _ProgramScreenState extends State<ProgramScreen> with Polling<ProgramScreen> {
  ThermostatInfo? _info;
  Map<ToonPreset, double>? _presetTemps;
  bool _presetTempsLoaded = false;
  String? _error;
  bool _busy = false;

  @override
  Duration get pollInterval => const Duration(seconds: 20);

  @override
  void initState() {
    super.initState();
    startPolling();
  }

  @override
  Future<void> poll() async {
    try {
      final client = AppScope.read(context).client;
      final info = await client.getThermostatInfo();
      Map<ToonPreset, double>? temps = _presetTemps;
      if (!_presetTempsLoaded) {
        temps = await client.getPresetTemperatures();
      }
      if (!mounted) return;
      setState(() {
        _info = info;
        _presetTemps = temps;
        _presetTempsLoaded = true;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e.toString());
    }
  }

  Future<void> _run(Future<void> Function(ToonClient c) action, String ok) async {
    setState(() => _busy = true);
    try {
      await action(AppScope.read(context).client);
      if (mounted) showSnack(context, ok);
      await poll();
    } catch (e) {
      if (mounted) showSnack(context, 'Mislukt: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final info = _info;
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;

    return RefreshIndicator(
      onRefresh: poll,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          const ScreenHeader('Programma'),
          if (_error != null) ErrorCard(_error!, onRetry: poll),
          if (info == null && _error == null) const LoadingView(),
          if (info != null) ...[
            Card(
              child: SwitchListTile(
                secondary: IconBadge(Icons.calendar_month,
                    color: info.programOn ? cs.primary : cs.onSurfaceVariant),
                title: const Text('Weekprogramma'),
                subtitle: Text(info.programState == 2
                    ? 'Aan — tijdelijk overschreven tot volgend blok'
                    : info.programOn
                        ? 'Toon volgt het weekschema'
                        : 'Uit — temperatuur blijft staan'),
                value: info.programOn,
                onChanged: _busy || info.isVacation
                    ? null
                    : (v) => _run((c) => c.setProgram(v), v ? 'Programma aan' : 'Programma uit'),
              ),
            ),
            if (info.programState == 2) ...[
              const SizedBox(height: 12),
              Card(
                child: ListTile(
                  leading: const IconBadge(Icons.undo),
                  title: const Text('Terug naar programma'),
                  subtitle: const Text('Tijdelijke aanpassing annuleren'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: _busy ? null : () => _run((c) => c.setProgram(true), 'Programma hervat'),
                ),
              ),
            ],
            const SizedBox(height: 12),
            Card(
              child: ListTile(
                leading: IconBadge(
                    info.isVacation ? Icons.flight_land : Icons.flight_takeoff,
                    color: info.isVacation ? cs.tertiary : cs.primary),
                title: Text(info.isVacation ? 'Vakantiestand uitzetten' : 'Vakantiestand aanzetten'),
                subtitle: Text(info.isVacation
                    ? 'Nu actief — terug naar Thuis'
                    : 'Laat het huis op een lage temperatuur'),
                trailing: const Icon(Icons.chevron_right),
                onTap: _busy
                    ? null
                    : () => info.isVacation
                        ? _run((c) => c.leaveVacation(), 'Vakantiestand uit')
                        : _run((c) => c.setVacation(), 'Vakantiestand aan'),
              ),
            ),
            const SectionTitle('Temperatuur per stand'),
            Card(
              child: _presetTemps == null
                  ? const ListTile(
                      leading: IconBadge(Icons.help_outline),
                      title: Text('Niet uit te lezen'),
                      subtitle: Text(
                          'getThermostatStates gaf geen bruikbaar antwoord. Check het endpoint in de API-verkenner.'),
                    )
                  : Column(children: [
                      for (final p in ToonPreset.values) ...[
                        if (p != ToonPreset.values.first) const Divider(height: 1, indent: 72),
                        _PresetRow(
                          preset: p,
                          temp: _presetTemps![p],
                          active: info.preset == p,
                        ),
                      ],
                    ]),
            ),
            const SizedBox(height: 24),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: cs.outlineVariant),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.info_outline, color: cs.onSurfaceVariant),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Weekschema bewerken', style: t.titleSmall),
                        const SizedBox(height: 4),
                        Text(
                          'Nog niet in deze versie. Stel het schema voorlopig op de Toon zelf in; '
                          'zie de README voor hoe je het juiste endpoint op je Toon vindt.',
                          style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _PresetRow extends StatelessWidget {
  const _PresetRow({required this.preset, required this.temp, required this.active});
  final ToonPreset preset;
  final double? temp;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    return Container(
      color: active ? cs.primaryContainer.withValues(alpha: 0.55) : null,
      child: ListTile(
        leading: IconBadge(preset.icon, color: active ? cs.primary : cs.onSurfaceVariant),
        title: Text(preset.label,
            style: active ? const TextStyle(fontWeight: FontWeight.w600) : null),
        subtitle: active ? const Text('Actieve stand') : null,
        trailing: Text(fmt(temp, unit: ' °C'),
            style: t.titleMedium?.copyWith(
              fontWeight: FontWeight.w600,
              color: active ? cs.primary : null,
              fontFeatures: const [FontFeature.tabularFigures()],
            )),
      ),
    );
  }
}
