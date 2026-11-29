# Toon app (persoonlijk)

Flutter-app voor een **geroote Toon 2** op het lokale netwerk. Praat direct met
de HTTP-API van de Toon, zonder cloud of tussenserver.

## Wat er in zit

| Tab | Functie | API |
|---|---|---|
| Verwarming | Kamertemperatuur, brander-status, setpoint ±0,5 °C, standen (Comfort/Thuis/Slapen/Weg), volgende programmawissel | `happ_thermstat` ✅ |
| Verbruik | Stroom nu en gas vandaag in één oogopslag, stroom vandaag, gas laatste uur, grafiek stroomverbruik over 1, 6 of 24 uur (historie van de Toon per 5 minuten, plus live), meterstanden, ruwe meterlijst | `hdrv_zwave?action=getDevices.json` ✅, `hcb_rrd` (historie) ⚠️ |
| Kosten | Kosten van je verbruik in euro's per uur, dag, week, maand en jaar, te filteren op alles / stroom / gas; totaal van de lopende periode, lijst per periode; tarieven instelbaar | `hcb_rrd` (uur- en dagstanden) ⚠️ |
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

### Meterkanalen

Op nieuwere firmware heten de kanalen van de slimme meter `HAE_METER_v<n>_<kanaal>`:

| Kanaal | Betekenis |
|---|---|
| `_1` | gas |
| `_2` | stroom via analoge/optische sensor (NaN bij een P1-aansluiting) |
| `_3` | opbrengst zonnepanelen, als die op de Toon zijn aangesloten |
| `_4` / `_6` | afname van het net, normaal- / daltarief |
| `_5` / `_7` | teruglevering aan het net, normaal- / daltarief |

Bevestigd met een waterkokertest (verbruik stijgt op `_6` in het weekend, daltarief) en
gelijk aan de indeling in de app van
[Inversion-NL/Toon-Android](https://github.com/Inversion-NL/Toon-Android).

**Stroom nu** is wat je van het net afneemt. Zijn je zonnepanelen op de Toon aangesloten
(kanaal `_3`), dan is het je verbruik in huis: afname + opwek − teruglevering.

### Verbruik vandaag

"Gas vandaag" en "Stroom vandaag" (afname van het net) zijn de huidige meterstand min de
vroegste stand van vandaag uit de uur-historie van de Toon (`hcb_rrd`, loggers
`gas_quantity`, `elec_quantity_nt` en `elec_quantity_lt`):

- heeft de Toon een stand van 00:00, dan staat er **"vanaf 00:00"**;
- logt de Toon nog niet zo lang (bijv. net geïnstalleerd), dan telt de app vanaf het eerste
  uurpunt van vandaag en staat er bijv. **"sinds 14:00"**.

Geeft de Toon helemaal geen historie, dan onthoudt de app zelf de eerste meterstand die ze
op een dag ziet ("sinds HH:mm").

### Stroomgrafiek

De grafiek gebruikt de 5-minutenhistorie van de Toon (`hcb_rrd`, logger `elec_flow`,
`rra=5min`) over het laatste uur, 6 uur of 24 uur. Na het laatste Toon-punt vult de app het
live stuk aan met eigen metingen (elke 10 s, zolang de app open is). Het lopende
5-minutenblok, dat de Toon al met een eindtijd in de toekomst labelt, wordt overgeslagen.
Zonder Toon-historie toont de grafiek alleen de eigen metingen van het laatste uur.

### Kosten

De kosten gaan alleen over je **verbruik**: verbruik uit de meterstand-historie van de Toon
(`hcb_rrd`, uurstanden `5yrhours` voor uur/dag/week, dagstanden `10yrdays` voor maand/jaar)
maal de tarieven. Vaste kosten (leverings- en netbeheerkosten) rekent de app bewust niet mee.
Stroom wordt per tarief (normaal/dal) gerekend, zoals de Toon het meet. Met het filter
**Alles / Stroom / Gas** zie je één soort apart. Tarieven stel je in bij
**Instellingen → Tarieven** (standaard: Eneco 3 jaar vast). Teruglevering telt alleen mee
als je een vergoeding per kWh invult; de lognamen daarvoor
(`elec_quantity_nt_produ` / `elec_quantity_lt_produ`) zijn niet bevestigd — check ze met de
knoppen "Terug vandaag … (exp.)" in de API-verkenner.

De Toon heeft alleen historie vanaf het moment dat hij logt. Verbruik van een eerdere
(niet-geroote) Toon zit niet op deze Toon.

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
  today_usage.dart          verbruik vandaag (Toon-historie + eigen terugval)
  power_history.dart        bewaarde metingen voor de stroomgrafiek (laatste uur)
  energy_service.dart       meet elke 10 s zolang de app open is, op elk tabblad
  tariffs.dart              tarieven (opgeslagen op de telefoon)
  cost_history.dart         kosten per uur/dag/week/maand/jaar uit de Toon-historie
  widgets/common.dart       polling-mixin, kaarten, formatting
  screens/
    thermostat_screen.dart
    usage_screen.dart
    program_screen.dart
    costs_screen.dart
    tariffs_screen.dart
    settings_screen.dart
    explorer_screen.dart
assets/fonts/                Roboto Mono (monospace voor API-verkenner en ruwe meterdata)
```
