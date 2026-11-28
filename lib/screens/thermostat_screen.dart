import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../app_state.dart';
import '../toon_client.dart';
import '../widgets/common.dart';

class ThermostatScreen extends StatefulWidget {
  const ThermostatScreen({super.key});

  @override
  State<ThermostatScreen> createState() => _ThermostatScreenState();
}

class _ThermostatScreenState extends State<ThermostatScreen> with Polling<ThermostatScreen> {
  ThermostatInfo? _info;
  String? _error;
  double? _pending; // setpoint dat nog verstuurd wordt
  Timer? _debounce;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    startPolling();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  @override
  Future<void> poll() async {
    try {
      final info = await AppScope.read(context).client.getThermostatInfo();
      if (!mounted) return;
      setState(() {
        _info = info;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e.toString());
    }
  }

  void _nudge(double delta) {
    final base = _pending ?? _info?.currentSetpoint ?? 20.0;
    final next = ((base + delta) * 2).round() / 2; // stappen van 0,5
    setState(() => _pending = next.clamp(6.0, 30.0));
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 900), _sendSetpoint);
  }

  Future<void> _sendSetpoint() async {
    final target = _pending;
    if (target == null) return;
    await _run(() => AppScope.read(context).client.setSetpoint(target),
        ok: 'Ingesteld op ${fmt(target, unit: ' °C')}');
    if (mounted) setState(() => _pending = null);
  }

  Future<void> _run(Future<void> Function() action, {required String ok}) async {
    setState(() => _busy = true);
    try {
      await action();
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
    final setpoint = _pending ?? info?.currentSetpoint;

    return RefreshIndicator(
      onRefresh: poll,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          ScreenHeader(
            'Verwarming',
            trailing: info == null
                ? null
                : StatusPill(
                    label: info.burnerLabel,
                    icon: info.isHeating
                        ? Icons.local_fire_department
                        : Icons.local_fire_department_outlined,
                    color: info.isHeating ? _flameColor : cs.onSurfaceVariant,
                  ),
          ),
          if (_error != null) ErrorCard(_error!, onRetry: poll),
          if (info == null && _error == null) const LoadingView(),
          if (info != null) ...[
            Card(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 24, 16, 20),
                child: Column(children: [
                  _Dial(
                    current: info.currentTemp,
                    setpoint: setpoint,
                    heating: info.isHeating,
                  ),
                  const SizedBox(height: 8),
                  _SetpointControl(
                    setpoint: setpoint,
                    pending: _pending != null,
                    enabled: !_busy,
                    onChange: _nudge,
                  ),
                ]),
              ),
            ),
            const SectionTitle('Stand'),
            Row(children: [
              for (final p in ToonPreset.values) ...[
                if (p != ToonPreset.values.first) const SizedBox(width: 10),
                Expanded(
                  child: _PresetButton(
                    preset: p,
                    selected: info.preset == p,
                    onTap: _busy
                        ? null
                        : () => _run(() => AppScope.read(context).client.setPreset(p),
                            ok: 'Stand: ${p.label}'),
                  ),
                ),
              ],
            ]),
            const SectionTitle('Programma'),
            _ProgramSummary(info: info),
          ],
        ],
      ),
    );
  }
}

const _flameColor = Color(0xFFE8692A);

/// Rond dial: de boog loopt tot het ingestelde punt, de stip markeert de
/// actuele kamertemperatuur.
class _Dial extends StatelessWidget {
  const _Dial({required this.current, required this.setpoint, required this.heating});
  final double? current;
  final double? setpoint;
  final bool heating;

  static const min = 10.0, max = 30.0;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;

    return SizedBox(
      width: 260,
      height: 236,
      child: TweenAnimationBuilder<double>(
        tween: Tween(end: setpoint ?? min),
        duration: const Duration(milliseconds: 450),
        curve: Curves.easeOutCubic,
        builder: (context, animatedSetpoint, _) => CustomPaint(
          painter: _DialPainter(
            setpoint: animatedSetpoint,
            current: current,
            track: cs.surfaceContainerHighest,
            tick: cs.outlineVariant,
            colors: heating
                ? const [Color(0xFFFFB547), _flameColor, Color(0xFFD2452B)]
                : [cs.primary.withValues(alpha: 0.35), cs.primary],
            marker: cs.onSurface,
            markerFill: cs.surfaceContainerLow,
          ),
          child: Padding(
            padding: const EdgeInsets.only(top: 18),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text('Binnen', style: t.titleSmall?.copyWith(color: cs.onSurfaceVariant)),
                Text(
                  fmt(current, unit: '°'),
                  style: t.displayLarge?.copyWith(
                    fontWeight: FontWeight.w300,
                    fontSize: 68,
                    height: 1.1,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DialPainter extends CustomPainter {
  _DialPainter({
    required this.setpoint,
    required this.current,
    required this.track,
    required this.tick,
    required this.colors,
    required this.marker,
    required this.markerFill,
  });

  final double setpoint;
  final double? current;
  final Color track, tick, marker, markerFill;
  final List<Color> colors;

  static const _start = math.pi * 0.75; // linksonder
  static const _sweep = math.pi * 1.5; // 270°
  static const _capPad = 0.2;

  double _frac(double v) =>
      ((v - _Dial.min) / (_Dial.max - _Dial.min)).clamp(0.0, 1.0);

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = 16.0;
    final center = Offset(size.width / 2, size.width / 2);
    final radius = size.width / 2 - stroke;
    final rect = Rect.fromCircle(center: center, radius: radius);

    // Schaalstreepjes binnen de ring, per graad; elke 5° langer.
    final tickPaint = Paint()
      ..color = tick
      ..strokeCap = StrokeCap.round;
    for (var d = _Dial.min; d <= _Dial.max; d++) {
      final major = d % 5 == 0;
      final a = _start + _sweep * _frac(d);
      final r1 = radius - stroke - 4;
      final r2 = r1 - (major ? 10 : 5);
      tickPaint.strokeWidth = major ? 2 : 1.2;
      canvas.drawLine(center + Offset(math.cos(a), math.sin(a)) * r1,
          center + Offset(math.cos(a), math.sin(a)) * r2, tickPaint);
    }

    // Achtergrondring
    canvas.drawArc(
        rect,
        _start,
        _sweep,
        false,
        Paint()
          ..color = track
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke
          ..strokeCap = StrokeCap.round);

    // Boog tot het setpoint
    final sweep = _sweep * _frac(setpoint);
    if (sweep > 0.001) {
      canvas.drawArc(
          rect,
          _start,
          sweep,
          false,
          Paint()
            // Gradient begint iets vóór de boog: anders valt de ronde kap
            // aan het begin net 'voor' hoek 0 en krijgt die de eindkleur.
            ..shader = SweepGradient(
              colors: colors,
              endAngle: _sweep + _capPad,
              transform: const GradientRotation(_start - _capPad),
            ).createShader(rect)
            ..style = PaintingStyle.stroke
            ..strokeWidth = stroke
            ..strokeCap = StrokeCap.round);
    }

    // Stip voor de actuele temperatuur
    final c = current;
    if (c != null) {
      final a = _start + _sweep * _frac(c);
      final p = center + Offset(math.cos(a), math.sin(a)) * radius;
      canvas.drawCircle(p, 9, Paint()..color = markerFill);
      canvas.drawCircle(
          p,
          9,
          Paint()
            ..color = marker
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3);
    }
  }

  @override
  bool shouldRepaint(_DialPainter old) =>
      old.setpoint != setpoint ||
      old.current != current ||
      old.colors != colors ||
      old.track != track;
}

class _SetpointControl extends StatelessWidget {
  const _SetpointControl({
    required this.setpoint,
    required this.pending,
    required this.enabled,
    required this.onChange,
  });
  final double? setpoint;
  final bool pending;
  final bool enabled;
  final void Function(double delta) onChange;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        IconButton.filledTonal(
          iconSize: 30,
          style: IconButton.styleFrom(fixedSize: const Size(60, 60)),
          tooltip: '0,5° lager',
          onPressed: enabled ? () => onChange(-0.5) : null,
          icon: const Icon(Icons.remove),
        ),
        Column(children: [
          Text(pending ? 'Versturen…' : 'Ingesteld',
              style: t.labelLarge?.copyWith(color: cs.onSurfaceVariant)),
          Text(fmt(setpoint, unit: ' °C'),
              style: t.headlineMedium?.copyWith(
                fontWeight: FontWeight.w600,
                color: pending ? cs.primary : null,
                fontFeatures: const [FontFeature.tabularFigures()],
              )),
        ]),
        IconButton.filled(
          iconSize: 30,
          style: IconButton.styleFrom(fixedSize: const Size(60, 60)),
          tooltip: '0,5° hoger',
          onPressed: enabled ? () => onChange(0.5) : null,
          icon: const Icon(Icons.add),
        ),
      ],
    );
  }
}

class _PresetButton extends StatelessWidget {
  const _PresetButton({required this.preset, required this.selected, this.onTap});
  final ToonPreset preset;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final fg = selected ? cs.onPrimaryContainer : cs.onSurfaceVariant;
    return Material(
      color: selected ? cs.primaryContainer : cs.surfaceContainerLow,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Column(children: [
            Icon(preset.icon, color: fg),
            const SizedBox(height: 6),
            Text(preset.label,
                style: Theme.of(context).textTheme.labelLarge?.copyWith(
                    color: fg, fontWeight: selected ? FontWeight.w700 : FontWeight.w500)),
          ]),
        ),
      ),
    );
  }
}

class _ProgramSummary extends StatelessWidget {
  const _ProgramSummary({required this.info});
  final ThermostatInfo info;

  @override
  Widget build(BuildContext context) {
    final String status;
    if (info.isVacation) {
      status = 'Vakantiestand';
    } else if (info.programState == 2) {
      status = 'Programma aan · tijdelijk aangepast';
    } else if (info.programOn) {
      status = 'Programma aan';
    } else {
      status = 'Programma uit (handmatig)';
    }

    String? next;
    final nextPreset = ToonPreset.fromId(info.nextState);
    if (info.programOn && info.nextTime != null) {
      next = 'Om ${hhmm(info.nextTime!)} → ${nextPreset?.label ?? 'volgende stand'}'
          '${info.nextSetpoint != null ? ' (${fmt(info.nextSetpoint, unit: ' °C')})' : ''}';
    }

    return Card(
      child: ListTile(
        leading: IconBadge(
          info.isVacation
              ? Icons.flight_takeoff
              : info.programOn
                  ? (nextPreset?.icon ?? Icons.schedule)
                  : Icons.pan_tool_alt_outlined,
        ),
        title: Text(status),
        subtitle: next == null ? null : Text(next),
      ),
    );
  }
}
