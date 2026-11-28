# Toon app (persoonlijk)

Flutter-app voor een **geroote Toon 2** op het lokale netwerk. Praat direct met
de HTTP-API van de Toon, zonder cloud of tussenserver.

## Wat er in zit

| Tab | Functie | API |
|---|---|---|
| Verwarming | Kamertemperatuur, brander-status, setpoint ±0,5 °C, standen (Comfort/Thuis/Slapen/Weg), volgende programmawissel | `happ_thermstat` ✅ |
| Verbruik | Stroom nu en gas vandaag in één oogopslag, stroom vandaag, gas laatste uur, live-grafiek stroomverbruik, meterstanden, ruwe meterlijst | `hdrv_zwave?action=getDevices.json` ✅, `happ_pwrusage?action=GetCurrentUsage` ⚠️ |
| Programma | Weekprogramma aan/uit, terug naar programma, vakantiestand, temperatuur per stand | `changeSchemeState` ✅, `getThermostatStates` ⚠️ |
| Instellingen | IP/poort, verbindingstest, **API-verkenner** | — |

✅ = gebruikt door de Home Assistant-integraties `toon_climate` / `toon_smartmeter`.
⚠️ = experimenteel, check op je eigen Toon met de API-verkenner.

## APK installeren (Android)

Bij elke push naar `main` of `add-flutter-app` bouwt GitHub Actions automatisch een APK
(workflow `.github/workflows/android-apk.yml`).

1. Open op je telefoon de **Releases** van deze repo en download `toon-app-<versie>.apk`.
2. Open het bestand en sta "installeren uit onbekende bronnen" toe voor je browser of
   bestandsbeheer als Android daarom vraagt.
3. Open de app, vul bij **Instellingen** het IP-adres en de poort van je Toon in en tik op
   **Test**.

De APK is ondertekend met een tijdelijke debug-sleutel die per build verschilt. Een nieuwe
versie installeren kan daardoor alleen na het verwijderen van de oude (je moet dan het
IP-adres opnieuw invullen).

Een nieuwe release maak je door `version:` in `pubspec.yaml` te verhogen. Bij dezelfde
versie wordt de APK in de bestaande release vervangen.

## Zelf bouwen

```bash
git clone https://github.com/M-Sahin/toon-app.git
cd toon-app
flutter pub get
flutter run                     # of: flutter build apk --release
```

Voor iOS maak je eerst de iOS-projectbestanden aan met
`flutter create . --org nl.prive --platforms ios` (laat `lib/` staan).

Lukt `pub get` niet door een versieconflict met `fl_chart`, zet dan de versie in
`pubspec.yaml` op wat `flutter pub outdated` als nieuwste toont.

### Android

De Toon praat alleen plain HTTP. Dit staat al goed in
`android/app/src/main/AndroidManifest.xml` in deze repo:

```xml
<manifest ...>
    <!-- Staat standaard alleen in de debug-manifest; zonder dit faalt een release-build -->
    <uses-permission android:name="android.permission.INTERNET"/>

    <application
        android:usesCleartextTraffic="true"
        ...>
```

### iOS — verplicht

Na het aanmaken van `ios/`, in `ios/Runner/Info.plist`:

```xml
<key>NSAppTransportSecurity</key>
<dict>
    <key>NSAllowsLocalNetworking</key>
    <true/>
</dict>
<key>NSLocalNetworkUsageDescription</key>
<string>Verbinden met je Toon-thermostaat op het thuisnetwerk.</string>
```

iOS vraagt bij de eerste verbinding om toestemming voor het lokale netwerk; weiger je
die, dan krijg je alleen timeouts.

### Verbruik vandaag

"Gas vandaag" en "Stroom vandaag" komen uit de dagtotalen die de Toon zelf bijhoudt
(`happ_pwrusage?action=GetCurrentUsage`, experimenteel). Geeft jouw Toon die niet, dan
onthoudt de app de eerste meterstand die ze op een dag ziet en toont ze het verbruik
**sinds dat tijdstip** (bijv. "sinds 08:12" in plaats van "vanaf 00:00"). Check met de
preset "Verbruik vandaag (exp.)" in de API-verkenner wat jouw Toon teruggeeft.

## Belangrijk: buiten de deur

De webserver van een geroote Toon heeft **geen authenticatie**. Iedereen die de poort
bereikt, kan je verwarming bedienen. Zet daarom **nooit** een port-forward op je router.

Wil je de app buitenshuis gebruiken: zet een VPN op je thuisnetwerk (WireGuard op de
router, of Tailscale op een Pi/NAS als *subnet router*). De app werkt dan ongewijzigd met
het lokale IP.

## Weekschema

Het weekschema bewerken zit er nog niet in, omdat het endpoint niet publiek gedocumenteerd
is. Zo vind je het op je eigen Toon (via SSH):

```bash
grep -rho "action=[A-Za-z]*" /qmf/www/ | sort -u
```

Zoek naar `happ_thermstat`-acties rond het programma, roep de lees-variant aan in de
API-verkenner, en voeg dan een methode toe aan `ToonClient`. Test schrijfacties eerst
met een kopie van het huidige schema bij de hand.

## Volgende stappen

- **Historie** — de presets "(exp.)" in de API-verkenner proberen `hcb_rrd` uit. Als
  die op jouw firmware data geven, is een dag/week/maand-grafiek een kleine stap.
- **Widget / snelknop** — "verwarming naar 21°" vanaf je homescreen (`home_widget`).
- **Thuiskomst-automatisering** — geofence die de Toon op Thuis zet; dit werkt alleen
  betrouwbaar via VPN of een lokale automatiseringsserver.

## Structuur

```
lib/
  main.dart                 app + navigatie
  app_state.dart            IP/poort (shared_preferences) + client
  toon_client.dart          alle API-calls en modellen
  day_baseline.dart         eigen schatting 'verbruik vandaag' als terugval
  widgets/common.dart       polling-mixin, kaarten, formatting
  screens/
    thermostat_screen.dart
    usage_screen.dart
    program_screen.dart
    settings_screen.dart
    explorer_screen.dart
assets/fonts/                Roboto Mono (monospace voor API-verkenner en ruwe meterdata)
```
