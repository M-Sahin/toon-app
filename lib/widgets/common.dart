import 'dart:async';

import 'package:flutter/material.dart';

import '../toon_client.dart';

/// Pollt periodiek zolang het scherm zichtbaar is en de app op de voorgrond staat.
mixin Polling<T extends StatefulWidget> on State<T> {
  Timer? _timer;
  AppLifecycleListener? _lifecycle;

  Duration get pollInterval => const Duration(seconds: 10);
  Future<void> poll();

  void startPolling() {
    _lifecycle ??= AppLifecycleListener(
      onResume: () {
        if (!mounted) return;
        poll();
        _startTimer();
      },
      onPause: () => _timer?.cancel(),
    );
    // Eerste poll na de eerste frame, zodat context volledig beschikbaar is.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) poll();
    });
    _startTimer();
  }

  void _startTimer() {
    _timer?.cancel();
    _timer = Timer.periodic(pollInterval, (_) {
      if (mounted) poll();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _lifecycle?.dispose();
    super.dispose();
  }
}

// ---------------------------------------------------------------------------
// Kleuren en iconen
// ---------------------------------------------------------------------------

/// Vaste kleuren per energiesoort, in een lichte en donkere variant.
class EnergyColors {
  const EnergyColors._(this.power, this.solar, this.gas, this.ok);

  final Color power;
  final Color solar;
  final Color gas;
  final Color ok;

  static const _light = EnergyColors._(
      Color(0xFFC77800), Color(0xFF2E8B57), Color(0xFF2F6FD0), Color(0xFF2E8B57));
  static const _dark = EnergyColors._(
      Color(0xFFFFC14D), Color(0xFF6FD69A), Color(0xFF8AB4FF), Color(0xFF6FD69A));

  static EnergyColors of(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? _dark : _light;
}

extension ToonPresetUi on ToonPreset {
  IconData get icon => switch (this) {
        ToonPreset.comfort => Icons.weekend_outlined,
        ToonPreset.home => Icons.home_outlined,
        ToonPreset.sleep => Icons.bedtime_outlined,
        ToonPreset.away => Icons.directions_walk,
      };
}

const monoStyle = TextStyle(fontFamily: 'RobotoMono', fontSize: 12, height: 1.45);

// ---------------------------------------------------------------------------
// Bouwstenen
// ---------------------------------------------------------------------------

/// Grote titel bovenaan elk tabblad.
class ScreenHeader extends StatelessWidget {
  const ScreenHeader(this.title, {super.key, this.subtitle, this.trailing});
  final String title;
  final String? subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 8, 4, 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: t.headlineMedium?.copyWith(fontWeight: FontWeight.w600)),
                if (subtitle != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(subtitle!,
                        style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
                  ),
              ],
            ),
          ),
          if (trailing != null) trailing!,
        ],
      ),
    );
  }
}

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 24, 4, 10),
      child: Text(text,
          style: t.titleSmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.3)),
    );
  }
}

/// Rond icoon op een getinte achtergrond.
class IconBadge extends StatelessWidget {
  const IconBadge(this.icon, {super.key, this.color, this.size = 40});
  final IconData icon;
  final Color? color;
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = color ?? Theme.of(context).colorScheme.primary;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.14),
        shape: BoxShape.circle,
      ),
      child: Icon(icon, color: c, size: size * 0.52),
    );
  }
}

/// Klein label met gekleurde stip, bijv. "Live".
class StatusPill extends StatelessWidget {
  const StatusPill({super.key, required this.label, required this.color, this.icon});
  final String label;
  final Color color;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(100),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (icon != null)
          Icon(icon, size: 16, color: color)
        else
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
        const SizedBox(width: 6),
        Text(label,
            style: Theme.of(context)
                .textTheme
                .labelLarge
                ?.copyWith(color: color, fontWeight: FontWeight.w600)),
      ]),
    );
  }
}

class ErrorCard extends StatelessWidget {
  const ErrorCard(this.message, {super.key, this.onRetry});
  final String message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Card(
        color: cs.errorContainer,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 8, 14),
          child: Row(children: [
            Icon(Icons.wifi_off_rounded, color: cs.onErrorContainer),
            const SizedBox(width: 14),
            Expanded(
              child: Text(message, style: TextStyle(color: cs.onErrorContainer)),
            ),
            if (onRetry != null)
              IconButton(
                icon: Icon(Icons.refresh, color: cs.onErrorContainer),
                tooltip: 'Opnieuw',
                onPressed: onRetry,
              ),
          ]),
        ),
      ),
    );
  }
}

class LoadingView extends StatelessWidget {
  const LoadingView({super.key});

  @override
  Widget build(BuildContext context) => const Padding(
        padding: EdgeInsets.all(64),
        child: Center(child: CircularProgressIndicator()),
      );
}

class StatTile extends StatelessWidget {
  const StatTile({
    super.key,
    required this.label,
    required this.value,
    required this.icon,
    this.color,
    this.caption,
  });
  final String label;
  final String value;
  final IconData icon;
  final Color? color;

  /// Kleine regel onder de waarde, bijv. "sinds 08:12".
  final String? caption;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            IconBadge(icon, color: color, size: 34),
            const SizedBox(height: 12),
            Text(label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.labelMedium?.copyWith(color: cs.onSurfaceVariant)),
            const SizedBox(height: 2),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(value,
                  style: t.titleLarge?.copyWith(
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  )),
            ),
            if (caption != null)
              Text(caption!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
          ],
        ),
      ),
    );
  }
}

/// Zet tegels zonder lege plekken neer: 3 tegels → één rij van drie;
/// anders rijen van twee, met een oneven laatste tegel over de volle breedte.
class TileGrid extends StatelessWidget {
  const TileGrid({super.key, required this.children, this.spacing = 12});
  final List<Widget> children;
  final double spacing;

  @override
  Widget build(BuildContext context) {
    final rows = <List<Widget>>[];
    if (children.length == 3) {
      rows.add(children);
    } else {
      for (var i = 0; i < children.length; i += 2) {
        rows.add(children.sublist(i, (i + 2).clamp(0, children.length)));
      }
    }
    return Column(
      children: [
        for (var r = 0; r < rows.length; r++) ...[
          if (r > 0) SizedBox(height: spacing),
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < rows[r].length; i++) ...[
                  if (i > 0) SizedBox(width: spacing),
                  Expanded(child: rows[r][i]),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Opmaak
// ---------------------------------------------------------------------------

/// Getal in Nederlandse notatie: komma als decimaalteken, punt per duizendtal.
String fmt(double? v, {int digits = 1, String unit = ''}) {
  if (v == null) return '—';
  final s = v.abs().toStringAsFixed(digits);
  final parts = s.split('.');
  final whole = parts[0].replaceAllMapped(
      RegExp(r'(\d)(?=(\d{3})+$)'), (m) => '${m[1]}.');
  final dec = parts.length > 1 ? ',${parts[1]}' : '';
  return '${v < 0 ? '−' : ''}$whole$dec$unit';
}

String hhmm(DateTime t, {bool seconds = false}) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(t.hour)}:${two(t.minute)}${seconds ? ':${two(t.second)}' : ''}';
}

void showSnack(BuildContext context, String msg) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(msg)));
}
